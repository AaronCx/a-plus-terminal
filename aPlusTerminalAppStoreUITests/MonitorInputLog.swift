import XCTest

// Compiled into BOTH UI test targets (project.yml): the Monitor's input is the
// same in the beta app and in the App Store candidate, and the tests of both
// read it the same way.

/// What the Monitor's Debug probe reports while the recording backend is in
/// use (`APLUSTERMINAL_TEST_VNC_RECORDER=1`): the accessibility value of the
/// one-point element `monitor.inputLog`. It is the probe's fields
/// (`name=value`, separated by spaces), a bar, and one word for every call
/// the backend received, in order: `K+ffe1` and `K-ffe1` (a key down and up,
/// the keysym in hexadecimal), `P640,400,1` (the pointer's position and the
/// buttons that are down, as their bits) and `S640,400,0,1` (the wheel:
/// position, then the horizontal and the vertical steps).
struct MonitorInputLog: Equatable {
    static let identifier = "monitor.inputLog"

    var fields: [String: String] = [:]
    var words: [String] = []

    init(value: String) {
        let halves = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        for field in (halves.first ?? "").split(separator: " ") {
            let pair = field.split(separator: "=", maxSplits: 1)
            if pair.count == 2 {
                fields[String(pair[0])] = String(pair[1])
            }
        }
        if halves.count == 2 {
            words = halves[1].split(separator: " ").map(String.init)
        }
    }

    /// The probe as it reads now. Nil when the Monitor is not on screen, or
    /// the launch did not ask for the recording backend.
    static func read(from app: XCUIApplication) -> MonitorInputLog? {
        let probe = app.descendants(matching: .any)[identifier].firstMatch
        guard probe.exists, let value = probe.value as? String else { return nil }
        return MonitorInputLog(value: value)
    }

    /// "visible" or "resting".
    var pill: String? { fields["pill"] }

    /// How often the pill woke from its rest since the Monitor appeared.
    var wakes: Int? { fields["wakes"].flatMap { Int($0) } }

    /// Which key view has the keys: "none", "hardwareKeys" (the view that
    /// takes hardware keys and raises no keyboard) or "systemKeyboard".
    var focus: String? { fields["focus"] }

    /// The iPhone Duo laptop pose: "under" or "beside" (where the trackpad is
    /// beside the drawn keys), or "none", the Standard layout.
    var pose: String? { fields["pose"] }

    /// How many connections the app started this launch.
    var connections: Int? { fields["connections"].flatMap { Int($0) } }

    // MARK: - Words

    struct Key: Equatable {
        var keysym: UInt32
        var down: Bool
    }

    struct Pointer: Equatable {
        var x: Int
        var y: Int
        /// Bit 1 is the left button, 2 the middle one, 4 the right one.
        var buttons: Int
    }

    var keys: [Key] {
        words.compactMap { word in
            guard word.hasPrefix("K+") || word.hasPrefix("K-"),
                  let keysym = UInt32(word.dropFirst(2), radix: 16) else { return nil }
            return Key(keysym: keysym, down: word.hasPrefix("K+"))
        }
    }

    var pointers: [Pointer] {
        words.compactMap { word in
            guard word.hasPrefix("P") else { return nil }
            let numbers = word.dropFirst().split(separator: ",").compactMap { Int($0) }
            guard numbers.count == 3 else { return nil }
            return Pointer(x: numbers[0], y: numbers[1], buttons: numbers[2])
        }
    }

    /// The keysyms that went down and have not come up, in the order they
    /// went down. Empty is what every test wants to see at its end.
    var keysLeftDown: [UInt32] {
        var down: [UInt32] = []
        for key in keys {
            if key.down {
                down.append(key.keysym)
            } else if let index = down.lastIndex(of: key.keysym) {
                down.remove(at: index)
            }
        }
        return down
    }

    // MARK: - What was typed

    /// The text the key events type on a host with a US keyboard, whatever
    /// way it was sent: every character key that goes down types its
    /// character, or the other half of its US pair while a Shift is down.
    /// Return is a line feed and Tab a tab; every other key types nothing.
    var typedText: String {
        var text = ""
        var shifts: Set<UInt32> = []
        for key in keys {
            if Self.shiftKeysyms.contains(key.keysym) {
                if key.down { shifts.insert(key.keysym) } else { shifts.remove(key.keysym) }
                continue
            }
            guard key.down, let character = Self.character(for: key.keysym) else { continue }
            if !shifts.isEmpty, let shifted = Self.shiftedByPlain[character] {
                text.append(shifted)
            } else {
                text.append(character)
            }
        }
        return text
    }

    private static let shiftKeysyms: Set<UInt32> = [0xFFE1, 0xFFE2]

    /// The character a keysym stands for: itself for printable ASCII and for
    /// U+00A0 to U+00FF, and the scalar after 0x01000000 for the rest.
    private static func character(for keysym: UInt32) -> Character? {
        switch keysym {
        case 0x20...0x7E, 0xA0...0xFF:
            return Unicode.Scalar(keysym).map(Character.init)
        case 0x0100_0000...0x0110_FFFF:
            return Unicode.Scalar(keysym - 0x0100_0000).map(Character.init)
        case 0xFF0D:
            return "\n"
        case 0xFF09:
            return "\t"
        default:
            return nil
        }
    }

    /// The US keyboard's pairs: what each key types plain and with Shift.
    private static let shiftedByPlain: [Character: Character] = {
        var pairs: [Character: Character] = [:]
        for (plain, shifted) in zip("abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ") {
            pairs[plain] = shifted
        }
        for (plain, shifted) in zip("`1234567890-=[]\\;',./", "~!@#$%^&*()_+{}|:\"<>?") {
            pairs[plain] = shifted
        }
        return pairs
    }()
}

/// The Monitor's key bar as a UI test finds it: the bar above the system
/// keyboard, its keys by their identifiers, and the drag that pages its
/// strip.
struct MonitorKeyBar {
    let app: XCUIApplication

    /// The bar's container, backdrop included.
    var bar: XCUIElement { app.descendants(matching: .any)["monitor.keybar"].firstMatch }

    /// A key by its id: `esc`, `tab`, `control`, `option`, `command`,
    /// `windows`, `shift`, `left`, `down`, `up`, `right`, `fn`, `f1` to
    /// `f12`, `forwardDelete`, `home`, `end`, `pageUp`, `pageDown`,
    /// `secureTyping`, `dictate`, `hideKeyboard`.
    func key(_ id: String) -> XCUIElement { app.buttons["monitor.key.\(id)"].firstMatch }

    /// A shortcut by its name: `copy`, `paste`, `cut`, `undo`, `selectAll`,
    /// `spotlight`, `appSwitcher`, `quit`, `missionControl`, `screenshot`,
    /// `altTab`, `altF4`, `start`, `ctrlAltDel`.
    func shortcut(_ name: String) -> XCUIElement { app.buttons["monitor.shortcut.\(name)"].firstMatch }

    /// The page of the strip that the dots show and how many there are, as
    /// VoiceOver says it: "3 of 7".
    var page: String? { app.descendants(matching: .any)["monitor.keybar.page"].firstMatch.value as? String }

    /// Whether the system's own keyboard is on screen under the bar. With a
    /// hardware keyboard connected to the simulator it is not, and the bar
    /// is alone at the bottom.
    var softwareKeyboardShown: Bool {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return false }
        return keyboard.frame.intersects(app.windows.firstMatch.frame)
    }

    /// The first keyboard on a new iPhone, and on every new simulator, comes
    /// up under a tip of iOS's own, "Speed up your typing by sliding your
    /// finger across the letters", with a Continue button. It lies over the
    /// key bar too, so until it is gone no touch reaches the bar.
    func dismissKeyboardTip() {
        let button = app.buttons["Continue"].firstMatch
        guard button.exists else { return }
        button.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: button)
        _ = XCTWaiter.wait(for: [gone], timeout: 5)
    }

    /// Pages the strip one page on (or back): a slow drag across it.
    func pageStrip(back: Bool = false) {
        dismissKeyboardTip()
        let frame = bar.frame
        let twoRows = frame.height > 80
        // The strip's middle line, below the page dots.
        let y = frame.minY + (twoRows ? 28 : 31)
        // Two rows: the strip is as wide as the bar. One row: it starts
        // after the ten fixed keys and ends where they began, mirrored.
        let leading = twoRows ? frame.minX : key("right").frame.maxX
        let trailing = twoRows ? frame.maxX : frame.maxX - (key("esc").frame.minX - frame.minX)
        let near = leading + (trailing - leading) * 0.15
        let far = leading + (trailing - leading) * 0.85
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: back ? near : far, dy: y))
        let to = origin.withOffset(CGVector(dx: back ? far : near, dy: y))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        // The page settles.
        usleep(700_000)
    }

    /// Locks a modifier of the bar: two taps close together. A double tap
    /// that the simulator delivers too slowly only arms the modifier and
    /// lets it go again, which sends nothing, so it is simply made again.
    /// True when the key reads "locked".
    @discardableResult
    func lock(_ modifier: XCUIElement) -> Bool {
        dismissKeyboardTip()
        // A key of the bar is disabled while the monitor is not connected, as
        // for a moment after it is opened again; a tap then does nothing.
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: modifier)
        guard XCTWaiter.wait(for: [enabled], timeout: 10) == .completed else { return false }
        for _ in 0..<4 {
            if modifier.value as? String == "locked" { return true }
            if modifier.value as? String == "on for the next key" {
                // Armed by a tap that got no partner: one more tap lets go.
                modifier.tap()
                usleep(500_000)
            }
            modifier.doubleTap()
            usleep(200_000)
        }
        return modifier.value as? String == "locked"
    }

    /// Pages the strip until `element` is on screen, four pages at most.
    func bringIntoView(_ element: XCUIElement) {
        let window = app.windows.firstMatch.frame
        for _ in 0..<4 where !(element.exists && window.contains(element.frame)) {
            pageStrip()
        }
    }
}

/// The iPhone Duo laptop pose's drawn keyboard as a UI test finds it: below
/// the fold, `monitor.deck`, with one element per cap
/// (`monitor.deck.key.<name>`, `monitor.deck.shortcut.<name>`) and the
/// trackpad (`monitorTrackpad`). Every cap's frame comes from one snapshot,
/// because 78 queries would take a tree each, and a cap is pressed at a
/// coordinate. The caps' ids here are without `monitor.deck.`, as in
/// `MonitorDeckCaps`.
struct MonitorDeck {
    let app: XCUIApplication

    /// The record keeps the newest 400 words (`DebugMonitorInputLog.limit`):
    /// a test that reads "since the last row" by position goes wrong once the
    /// oldest fall out.
    static let recordLimit = 400
    /// How long a modifier is held, so that it is a hold and not a tap
    /// (`RemoteDrawnModifiers.holdThreshold` is 0.3 seconds).
    static let modifierHold: TimeInterval = 0.6

    var deck: XCUIElement { app.descendants(matching: .any)["monitor.deck"].firstMatch }
    var trackpad: XCUIElement { app.descendants(matching: .any)["monitorTrackpad"].firstMatch }
    /// In the trackpad's place while nothing can be sent.
    var enableControl: XCUIElement { app.buttons["monitor.deck.enableControl"].firstMatch }

    /// One cap, by its id without `monitor.deck.`: `key.a`, `shortcut.copy`.
    func cap(_ id: String) -> XCUIElement { app.descendants(matching: .any)["monitor.deck.\(id)"].firstMatch }

    /// Every cap's frame on the screen, by its id without `monitor.deck.`,
    /// from one snapshot. Empty when the deck is not on screen.
    func frames() -> [String: CGRect] {
        guard deck.exists, let root = try? deck.snapshot() else { return [:] }
        var frames: [String: CGRect] = [:]
        var stack = [root]
        while let node = stack.popLast() {
            if node.identifier.hasPrefix("monitor.deck.key.") || node.identifier.hasPrefix("monitor.deck.shortcut.") {
                frames[String(node.identifier.dropFirst("monitor.deck.".count))] = node.frame
            }
            stack += node.children
        }
        return frames
    }

    /// The middle of `frame`, as a place to touch. From the window's corner:
    /// on the iPhone Duo simulator a coordinate taken from the application's
    /// own corner reached nothing in the app, while one from the window's
    /// did (iOS 27.2).
    func at(_ frame: CGRect) -> XCUICoordinate {
        let window = app.windows.firstMatch
        let origin = window.frame.origin
        return window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y))
    }

    func tap(_ id: String, in frames: [String: CGRect], file: StaticString = #filePath, line: UInt = #line) {
        guard let frame = frames[id] else {
            XCTFail("MonitorDeck: no cap \(id) on the deck", file: file, line: line)
            return
        }
        at(frame).tap()
    }

    func press(_ id: String, in frames: [String: CGRect], for duration: TimeInterval,
               file: StaticString = #filePath, line: UInt = #line) {
        guard let frame = frames[id] else {
            XCTFail("MonitorDeck: no cap \(id) on the deck", file: file, line: line)
            return
        }
        at(frame).press(forDuration: duration)
    }

    /// Locks a modifier of the deck: two taps close together. A double tap
    /// that a busy machine stretches past the double-tap window only arms the
    /// modifier. One tap more then locks it, if it comes within the window
    /// (which UI tests widen), or lets it go, which sends nothing; so the
    /// value is read again before anything else is tapped. True when the cap
    /// reads "locked". Not for a lock that folds the app: its cap is gone
    /// then (U19 reads the record instead).
    @discardableResult
    func lock(_ id: String) -> Bool {
        let modifier = cap(id)
        for _ in 0..<8 {
            guard modifier.exists else { return false }
            let value = modifier.value as? String
            if value == "locked" { return true }
            if value == "on for the next key" {
                at(modifier.frame).tap()
                usleep(500_000)
                continue
            }
            at(modifier.frame).doubleTap()
            usleep(300_000)
        }
        return modifier.exists && modifier.value as? String == "locked"
    }

    /// Taps a modifier of the deck until it reads `value`, three taps at
    /// most. A tap that a busy machine stretches past the hold threshold
    /// (0.3 seconds, measured when the app handles each touch) is a hold:
    /// it arms nothing, and on a locked modifier it leaves the lock on.
    @discardableResult
    func tap(_ id: String, until value: String, in frames: [String: CGRect]) -> Bool {
        let modifier = cap(id)
        for _ in 0..<3 where modifier.value as? String != value {
            tap(id, in: frames)
        }
        return modifier.value as? String == value
    }

    /// What one cap sends, in the record's words: its keysyms down in order
    /// and up in the reverse one.
    static func words(_ cap: MonitorDeckCaps.Cap) -> [String] {
        cap.sends.map { "K+" + String($0, radix: 16) } + cap.sends.reversed().map { "K-" + String($0, radix: 16) }
    }

    /// Presses every cap of `row` that acts on the host, in order: a modifier
    /// for `modifierHold`, every other cap with a tap. Dictate and the row
    /// switch act inside the app and are left out. Caps Lock is pressed
    /// twice, and `capsLock` is told its value in between, so that the rest
    /// of the walk is as the table says. The Windows key, which only arms,
    /// is followed by D. Returns the words the row must send, in order.
    func press(row: [MonitorDeckCaps.Cap], in frames: [String: CGRect],
               capsLock: (String?) -> Void = { _ in }) -> [String] {
        var expected: [String] = []
        for cap in row where !cap.isLocal {
            if cap.isModifier {
                press(cap.id, in: frames, for: Self.modifierHold)
            } else {
                tap(cap.id, in: frames)
            }
            expected += Self.words(cap)
            if cap.id == "key.capsLock" {
                capsLock(self.cap(cap.id).value as? String)
                tap(cap.id, in: frames)
            }
            if cap.id == "key.windows" {
                tap("key.d", in: frames)
                expected += ["K+ffeb", "K+64", "K-64", "K-ffeb"]
            }
        }
        return expected
    }

    /// Fails by this helper's name when the probe's record is full: from
    /// then on its words cannot be read by position.
    static func assertRoom(in log: MonitorInputLog, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(log.words.count, recordLimit,
                          "MonitorDeck: the probe's record is full, so words have fallen out of it", file: file, line: line)
    }
}
