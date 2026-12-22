import XCTest

/// LIVE: the Monitor's keyboard through its real controls against a real VNC
/// server. The pill, the key bar, text typed into the app and taps on the
/// canvas go through the running app, PlusRFB and a TCP
/// connection to the key recorder (`scripts/vnc-perf`, role `keys`), and the
/// test then asks the recorder what an X program on the host received and
/// what is still down. Scenarios L1, L3, L4 and L10 of
/// `RemoteKeysLiveTests`, which drives the session itself, once more from
/// where the user's fingers are; and, in the iPhone Duo laptop pose that the
/// fold seam brings on any simulator, L18's walk over the drawn keyboard
/// (LU3) and a held drawn key (LU4).
///
/// The host is our own container on this machine's loopback; nothing here
/// says anything about a Mac, about Windows or about a device.
///
/// Skipped unless `APLUSTERMINAL_LIVE_QA=1` and a seed with the recorder's
/// control port are given; CI never runs it. Once opted in, a server that
/// does not answer is a failure, not a skip:
///
///     scripts/vnc-perf/serve.sh start --role keys --name aplus-vnc-keys --port 5902 --geometry 1280x800
///     xcodebuild test ... -only-testing:aPlusTerminalUITests/RemoteKeysLiveUITests \
///       APLUSTERMINAL_LIVE_QA=1 \
///       APLUSTERMINAL_TEST_VNC_SERVER='{"name":"keys-5902","host":"127.0.0.1","port":5902,"username":"","keysControlPort":6902}'
///     scripts/vnc-perf/serve.sh stop --name aplus-vnc-keys
///
/// Start a fresh instance for each run. The monitor is seeded under a name
/// of its own and signs in as a Mac's would, so its Command key sends Super
/// whatever the seed says.
final class RemoteKeysLiveUITests: XCTestCase {
    private var app: XCUIApplication!
    private var recorder: KeyRecorderClient!
    /// The seed as the run gave it.
    private var seed: [String: Any] = [:]

    private static let monitorName = "keys-live-ui"

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["APLUSTERMINAL_LIVE_QA"] == "1", "live QA disabled (set APLUSTERMINAL_LIVE_QA=1)")
        let json = env["APLUSTERMINAL_TEST_VNC_SERVER"] ?? ""
        try XCTSkipUnless(!json.isEmpty, "no VNC host seeded")
        var seed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                                 "the seed is not a JSON object")
        guard seed["backend"] == nil else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Remove the backend field."))
        }
        self.seed = seed
        guard let controlPort = seed["keysControlPort"] as? Int else {
            throw XCTSkip("the seeded VNC host has no key recorder (no keysControlPort in the seed)")
        }
        continueAfterFailure = false
        recorder = KeyRecorderClient(port: controlPort)
        // A US layout on the host, whatever an earlier run left.
        try recorder.send("LAYOUT us")

        // The app's own seed: this monitor, under its own name, with a Mac's
        // input defaults (Command sends Super).
        seed = seed.filter { ["host", "port", "username"].contains($0.key) }
        seed["name"] = Self.monitorName
        let appSeed = String(decoding: try JSONSerialization.data(withJSONObject: seed), as: UTF8.self)
        app = XCUIApplication()
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_SERVER"] = appSeed
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_AUTOOPEN_MS"] = "1500"
        // As in MonitorInputUITests: two synthesized taps may be handled
        // further apart than 0.35 seconds on a busy machine.
        app.launchEnvironment["APLUSTERMINAL_TEST_DOUBLE_TAP_WINDOW"] = "1.0"
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_TELEMETRY"] = "0"
        app.launchArguments = ["-monitorPillCorner", "topTrailing"]
    }

    // MARK: - The app

    private var pill: XCUIElement { app.descendants(matching: .any)["monitor.pill"].firstMatch }
    private var keyboardItem: XCUIElement { app.buttons["monitor.pill.keyboard"].firstMatch }
    private var pointerItem: XCUIElement { app.buttons["monitor.pill.pointer"].firstMatch }
    private var canvas: XCUIElement { app.descendants(matching: .any)["monitor.canvas"].firstMatch }
    private var bar: MonitorKeyBar { MonitorKeyBar(app: app) }

    /// Launches, waits for the monitor to connect, switches Control on and
    /// raises the keyboard. Then one tap of Shift, locked and let go: the
    /// very first key a freshly started server gets arrives with no keysym
    /// when its layout lacks it, and any key event before it cures that
    /// (the recorder's README).
    private func openMonitorWithTheKeyboardUp() throws {
        app.launch()
        if !pill.waitForExistence(timeout: 15) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the Monitor never opened")
        XCTAssertTrue(pointerItem.waitForExistence(timeout: 60),
                      "the monitor never connected: is the key recorder up on the seeded port?")
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 5), "Control did not come on")
        keyboardItem.tap()
        XCTAssertTrue(bar.bar.waitForExistence(timeout: 5), "no key bar")
        usleep(800_000)
        XCTAssertTrue(bar.lock(bar.key("shift")), "Shift did not lock: \(String(describing: bar.key("shift").value))")
        bar.key("shift").tap()
        try settle()
    }

    // MARK: - The recorder

    /// One entry of the recorder's record.
    private struct Entry {
        let kind: String
        let name: String?
        let keysym: UInt32?
        let text: String
        let button: Int?
        let state: Int

        init(_ object: [String: Any]) {
            kind = object["ev"] as? String ?? ""
            name = object["name"] as? String
            keysym = (object["keysym"] as? String).flatMap { UInt32($0.dropFirst(2), radix: 16) }
            text = object["text"] as? String ?? ""
            button = object["button"] as? Int
            state = object["state"] as? Int ?? 0
        }

        var isKey: Bool { kind == "KeyPress" || kind == "KeyRelease" }
        var isButton: Bool { kind == "ButtonPress" || kind == "ButtonRelease" }

        /// A key event as the Monitor's probe writes it: `K+61`, `K-61`.
        var word: String? {
            guard isKey, let keysym else { return nil }
            return (kind == "KeyPress" ? "K+" : "K-") + String(keysym, radix: 16)
        }

        /// `Shift_L↓`, `H↑`, `B1↓`: a key by the name the host's X library
        /// gives it, a button by its number.
        var label: String {
            let arrow = kind == "KeyPress" || kind == "ButtonPress" ? "↓" : "↑"
            if let button { return "B\(button)\(arrow)" }
            return (name ?? "?") + arrow
        }
    }

    private func line(_ events: [Entry]) -> String {
        events.map(\.label).joined(separator: " ")
    }

    /// What is down on the host now, as the X server reports it.
    private func down() throws -> (keys: [Int], buttons: [Int], lock: Bool, events: Int) {
        let object = try XCTUnwrap(try recorder.send("STATE").last)
        let pointer = object["pointer"] as? [String: Any] ?? [:]
        return (object["keys_down"] as? [Int] ?? [], pointer["buttons"] as? [Int] ?? [],
                object["lock"] as? Bool ?? false, object["events"] as? Int ?? 0)
    }

    /// Waits until the record has stopped growing: everything the app sent
    /// has arrived.
    private func settle() throws {
        var last = -1
        var quiet = 0
        let deadline = Date().addingTimeInterval(20)
        while quiet < 6 {
            XCTAssertLessThan(Date(), deadline, "the recorder's record never settled")
            guard Date() < deadline else { return }
            let count = try down().events
            quiet = count == last ? quiet + 1 : 0
            last = count
            usleep(120_000)
        }
    }

    /// One step: marks the record, runs `body`, waits for the record to
    /// settle, and returns the key and button events that arrived since the
    /// mark, in order. Pointer motion is left out.
    private func record(_ step: String, _ body: () throws -> Void) throws -> [Entry] {
        try recorder.send("MARK \(step)")
        try body()
        try settle()
        let all = try recorder.send("DUMP").dropLast().map(Entry.init)
        let mark = try XCTUnwrap(all.lastIndex { $0.kind == "Mark" && $0.text == step }, "the mark is gone")
        return all[(mark + 1)...].filter { $0.isKey || $0.isButton }
    }

    private func assertNothingIsDown(_ what: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let state = try down()
        XCTAssertEqual(state.keys, [], "\(what): keys are still down on the host", file: file, line: line)
        XCTAssertEqual(state.buttons, [], "\(what): buttons are still down on the host", file: file, line: line)
        XCTAssertFalse(state.lock, "\(what): the host's lock bit is set", file: file, line: line)
    }

    // MARK: - Scenarios

    /// L1, L3 and L4 through the keyboard, the bar and the canvas.
    func testTextAnArmedCommandAndAClickUnderALockedCommandArriveOnTheHost() throws {
        try recorder.send("RESET")
        try openMonitorWithTheKeyboardUp()

        // L1: text typed on the phone's keyboard.
        let text = try record("L1 Hello, World!") {
            app.typeText("Hello, World!")
        }
        XCTAssertEqual(line(text), """
            Shift_L↓ H↓ H↑ Shift_L↑ e↓ e↑ l↓ l↑ l↓ l↑ o↓ o↑ comma↓ comma↑ space↓ space↑ \
            Shift_L↓ W↓ W↑ Shift_L↑ o↓ o↑ r↓ r↑ l↓ l↑ d↓ d↑ Shift_L↓ exclam↓ exclam↑ Shift_L↑
            """, "exactly what was typed: no key of the server's own, no Caps Lock")
        XCTAssertEqual(text.filter { $0.kind == "KeyPress" }.map(\.text).joined(), "Hello, World!")
        try assertNothingIsDown("L1")

        // L3: Command armed on the bar, then one character.
        let armed = try record("L3 armed Command, then c") {
            bar.key("command").tap()
            XCTAssertEqual(bar.key("command").value as? String, "on for the next key")
            app.typeText("c")
        }
        XCTAssertEqual(line(armed), "Super_L↓ c↓ c↑ Super_L↑")
        XCTAssertEqual(bar.key("command").value as? String, "off", "used up")
        try assertNothingIsDown("L3")

        // L4: Command locked on the bar, a tap on the canvas, unlocked.
        let click = try record("L4 locked Command, a click, unlocked") {
            XCTAssertTrue(bar.lock(bar.key("command")))
            // The canvas's centre is on the remote picture.
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            bar.key("command").tap()
        }
        XCTAssertEqual(line(click), "Super_L↓ B1↓ B1↑ Super_L↑")
        // Which bit of an event's state Command is, is learned and not
        // assumed: its own release carries it.
        let bit = try XCTUnwrap(click.last?.state)
        XCTAssertNotEqual(bit, 0, "the modifier's release carries no modifier bit")
        for event in click where event.isButton {
            XCTAssertEqual(event.state & bit, bit, "\(event.label) does not carry Command")
        }
        try assertNothingIsDown("L4")
    }

    /// L10 through the real controls: a modifier locked on the bar comes up
    /// on the host when Control is switched off, when the keyboard is put
    /// away, and when the app stops being active. The connection stays up
    /// each time, so only the app can have released it.
    func testALockedModifierIsReleasedOnEveryWayOut() throws {
        try recorder.send("RESET")
        try openMonitorWithTheKeyboardUp()

        func lockShift() throws -> [Entry] {
            try record("locked Shift") {
                XCTAssertTrue(bar.lock(bar.key("shift")))
            }
        }

        // The keyboard is put away with the bar's own hide key.
        XCTAssertEqual(line(try lockShift()), "Shift_L↓")
        XCTAssertEqual(try down().keys.count, 1, "the lock is down on the host")
        let hidden = try record("the keyboard is hidden") {
            let hide = bar.key("hideKeyboard")
            bar.bringIntoView(hide)
            hide.tap()
        }
        XCTAssertEqual(line(hidden), "Shift_L↑")
        try assertNothingIsDown("the keyboard hidden")
        XCTAssertTrue(pointerItem.exists, "the monitor stayed connected")

        // Control off (View Only), from the pill's pointer menu.
        keyboardItem.tap()
        XCTAssertTrue(bar.bar.waitForExistence(timeout: 5))
        usleep(800_000)
        XCTAssertEqual(line(try lockShift()), "Shift_L↓")
        let viewOnly = try record("Control off") {
            pointerItem.tap()
            let entry = app.buttons["View Only"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 5), "the pointer menu")
            entry.tap()
        }
        XCTAssertEqual(line(viewOnly), "Shift_L↑")
        try assertNothingIsDown("Control off")
        XCTAssertTrue(pointerItem.waitForExistence(timeout: 5), "the monitor stayed connected")
        XCTAssertEqual(pointerItem.label, "Enable Control")

        // The app stops being active.
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 5))
        keyboardItem.tap()
        XCTAssertTrue(bar.bar.waitForExistence(timeout: 5))
        usleep(800_000)
        XCTAssertEqual(line(try lockShift()), "Shift_L↓")
        let left = try record("the app leaves the foreground") {
            XCUIDevice.shared.press(.home)
        }
        XCTAssertEqual(line(left), "Shift_L↑")
        try assertNothingIsDown("the app left")
        app.activate()
        XCTAssertTrue(pill.waitForExistence(timeout: 10))
    }

    // MARK: - The laptop pose

    /// Launches in the laptop pose (the fold seam), waits for the monitor to
    /// connect and switches Control on below the fold. `pc`: the monitor
    /// signs in as a host that is not a Mac, so its Command keys send
    /// Control. Then left Shift, held: the very first key a freshly started
    /// server gets arrives with no keysym when its layout lacks it.
    private func openMonitorInThePose(pc: Bool = false) throws {
        var seed = self.seed.filter { ["host", "port", "username"].contains($0.key) }
        // A name of its own for each port: the seed changes nothing of the
        // address of a monitor that an earlier run saved under its name.
        seed["name"] = "\(Self.monitorName)-\(seed["port"].map { "\($0)" } ?? "")" + (pc ? "-pc" : "")
        if pc { seed["auth"] = "none" }
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_SERVER"] =
            String(decoding: try JSONSerialization.data(withJSONObject: seed), as: UTF8.self)
        app.launchEnvironment["APLUSTERMINAL_TEST_DUO_FOLD"] = "laptop"
        app.launch()
        if !pill.waitForExistence(timeout: 15) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the Monitor never opened")
        XCTAssertTrue(pointerItem.waitForExistence(timeout: 60),
                      "the monitor never connected: is the key recorder up on the seeded port?")
        let deck = MonitorDeck(app: app)
        XCTAssertTrue(deck.enableControl.waitForExistence(timeout: 5), "no Turn On Control below the fold")
        deck.enableControl.tap()
        XCTAssertTrue(deck.trackpad.waitForExistence(timeout: 5), "Control on shows the trackpad")
        usleep(800_000)
        deck.press("key.leftShift", in: deck.frames(), for: MonitorDeck.modifierHold)
        try settle()
    }

    /// LU3. U12's walk through the running app against the X server: every
    /// cap but Dictate, for a Mac the whole shortcuts page and the top row of
    /// the function page, and for a host that is not a Mac the top and the
    /// bottom rows. Each row arrives exactly as the table says, repeats taken
    /// out. Caps Lock and fn reach the host nowhere, the lock bit is clear,
    /// and nothing is left down.
    func testEveryCapOfTheDrawnKeyboardArrivesOnTheHostAsTheTableSays() throws {
        for pc in [false, true] {
            let what = pc ? "a PC" : "a Mac"
            if pc { app.terminate() }
            try recorder.send("RESET")
            try openMonitorInThePose(pc: pc)
            let deck = MonitorDeck(app: app)
            var walks: [(String, [[MonitorDeckCaps.Cap]])] = []
            if pc {
                let rows = MonitorDeckCaps.rows(pc: true, functionPage: false)
                walks = [("top and bottom rows", [rows[0], rows[5]])]
            } else {
                walks = [("shortcuts", MonitorDeckCaps.rows(pc: false, functionPage: false)),
                         ("F1 to F12", [MonitorDeckCaps.rows(pc: false, functionPage: true)[0]])]
            }
            var everything: [Entry] = []
            for (page, rows) in walks {
                if page == "F1 to F12" {
                    deck.tap("key.rowSwitch", in: deck.frames())
                    XCTAssertTrue(deck.cap("key.f1").waitForExistence(timeout: 5), "the row switch did not turn the page")
                }
                let frames = deck.frames()
                for (index, row) in rows.enumerated() {
                    var expected: [String] = []
                    let events = try record("LU3 \(what), \(page), row \(index)") {
                        expected = deck.press(row: row, in: frames)
                    }
                    everything += events
                    let words = MonitorDeckCaps.withoutRepeats(events.compactMap(\.word))
                    XCTAssertEqual(words, expected, "\(what), \(page), row \(index): \(line(events))")
                    XCTAssertEqual(events.filter(\.isKey).count, events.compactMap(\.word).count,
                                   "a key with no keysym: \(line(events))")
                }
            }
            XCTAssertFalse(everything.contains { $0.name == "Caps_Lock" }, "\(what): Caps Lock reached the host")
            XCTAssertFalse(everything.contains(where: \.isButton), "\(what): a click")
            try assertNothingIsDown("LU3 \(what)")
        }
    }

    /// LU4. A held for 1.5 seconds on the drawn keys, then the Home button:
    /// as many releases as presses, and nothing down on the host after the
    /// app has left the foreground.
    func testAHeldDrawnKeyAndLeavingTheAppLeaveNothingDown() throws {
        try recorder.send("RESET")
        try openMonitorInThePose()
        let deck = MonitorDeck(app: app)
        let held = try record("LU4 A held") {
            deck.press("key.a", in: deck.frames(), for: 1.5)
        }
        let presses = held.filter { $0.kind == "KeyPress" }
        let releases = held.filter { $0.kind == "KeyRelease" }
        XCTAssertEqual(presses.count, releases.count, line(held))
        XCTAssertGreaterThan(presses.count, 1, "a held key repeats: \(line(held))")
        XCTAssertEqual(Set(held.compactMap(\.keysym)), [0x61], line(held))
        XCTAssertEqual(held.last?.label, "a↑", line(held))
        let left = try record("LU4 the app leaves the foreground") {
            XCUIDevice.shared.press(.home)
        }
        XCTAssertEqual(left.filter(\.isKey).count, 0, "leaving sent keys: \(line(left))")
        try assertNothingIsDown("LU4 after leaving")
        app.activate()
        XCTAssertTrue(pill.waitForExistence(timeout: 10))
    }
}
