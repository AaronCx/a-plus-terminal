import XCTest
@testable import RemoteCore

/// What must hold whatever is done to a keyboard, in whatever order. 500
/// sequences of 40 calls each, from a fixed seed, over every call a source
/// can make, with times that only grow, each followed by `releaseAll`.
///
/// The test folds the events into the set of keysyms that are down on the
/// host and checks, after every call:
/// - no key went down while it was down, or came up while it was up;
/// - the folded set is exactly `heldKeysyms`;
/// - whenever a letter's keysym went down, Shift was down exactly if the
///   letter is a capital;
/// - after `releaseKeys(from:)`, what is still down belongs to somebody
///   else: with no key of the other source down, only modifiers the bar has
///   armed or locked;
/// - a hardware letter after an Option accent, which the host composes, is
///   never typed as the composed letter as well.
/// After `releaseAll` nothing is down.
///
/// It is the test for a stuck key or a flipped Caps Lock that no written
/// vector thought of.
final class RemoteKeyboardInvariantTests: XCTestCase {
    func testFiveHundredRandomSequencesLeaveTheHostConsistent() {
        var failures = 0
        for sequence in 0..<500 {
            var session = Session(seed: 0x5EED_0000_0000_0000 &+ UInt64(sequence))
            if let problem = session.run(calls: 40) {
                failures += 1
                XCTFail("sequence \(sequence): \(problem)\nthe calls so far:\n" + session.log.suffix(14).joined(separator: "\n"))
                if failures == 5 { return }
            }
        }
    }

    /// The generator really produces the cases the vectors care most about,
    /// so that "500 sequences passed" means something: literal text with a
    /// capital while Shift is locked or held, hardware shortcuts with and
    /// without Shift, paced text, a repeat, a click under an armed modifier.
    func testTheSequencesCoverTheCasesThatMatter() {
        var seen = Coverage()
        for sequence in 0..<500 {
            var session = Session(seed: 0x5EED_0000_0000_0000 &+ UInt64(sequence))
            _ = session.run(calls: 40)
            seen.add(session.coverage)
        }
        XCTAssertGreaterThan(seen.capitalInLiteralTextUnderShift, 20)
        XCTAssertGreaterThan(seen.hardwareShortcutWithShift, 20)
        XCTAssertGreaterThan(seen.hardwareShortcutWithoutShift, 20)
        XCTAssertGreaterThan(seen.pacedText, 20)
        XCTAssertGreaterThan(seen.repeats, 20)
        XCTAssertGreaterThan(seen.clicksUnderAnArmedModifier, 20)
        XCTAssertGreaterThan(seen.sourcesReleasedAlone, 20)
        XCTAssertGreaterThan(seen.optionAccents, 20)
        XCTAssertGreaterThan(seen.eventsChecked, 20_000)
    }
}

/// SplitMix64: small, and the same numbers on every platform.
private struct Generator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func chance(_ percent: Int) -> Bool {
        below(100) < percent
    }

    mutating func pick<Element>(_ items: [Element]) -> Element {
        items[below(items.count)]
    }
}

private struct Coverage {
    var capitalInLiteralTextUnderShift = 0
    var hardwareShortcutWithShift = 0
    var hardwareShortcutWithoutShift = 0
    var pacedText = 0
    var repeats = 0
    var clicksUnderAnArmedModifier = 0
    /// `releaseKeys` let something go while the other source had no key
    /// down, so that what was left could be checked.
    var sourcesReleasedAlone = 0
    /// A letter went down straight after an Option accent.
    var optionAccents = 0
    var eventsChecked = 0

    mutating func add(_ other: Coverage) {
        capitalInLiteralTextUnderShift += other.capitalInLiteralTextUnderShift
        hardwareShortcutWithShift += other.hardwareShortcutWithShift
        hardwareShortcutWithoutShift += other.hardwareShortcutWithoutShift
        pacedText += other.pacedText
        repeats += other.repeats
        clicksUnderAnArmedModifier += other.clicksUnderAnArmedModifier
        sourcesReleasedAlone += other.sourcesReleasedAlone
        optionAccents += other.optionAccents
        eventsChecked += other.eventsChecked
    }
}

/// One call a source can make. A step of a sequence is one of these.
private enum Call {
    case insert(String)
    case tap(RemoteKey)
    case tapModifier(RemoteModifier)
    case hardwareDown(Int, lost: Bool)
    case hardwareUp(Int, lost: Bool)
    case drawnDown(Int)
    case drawnUp(Int)
    case perform(RemoteShortcut)
    case pointerDown
    case pointerUp
    case advance(TimeInterval)
    case releaseKeys(RemoteKeyPress.Source)
    case toggleCommandSendsControl
}

private struct Session {
    var keyboard = RemoteKeyboard()
    var random: Generator
    var time: TimeInterval = 0
    /// The host's view: what the events so far leave down, in order.
    var down: [RemoteKeysym] = []
    /// The model's hardware keyboard: the keys a person is holding. It is
    /// the truth the flags of every press are made from, also for a
    /// modifier whose press or release the keyboard never heard of.
    var physical: Set<Int> = []
    var capsLockLight = false
    var drawn: Set<Int> = []
    /// The hardware keys whose press the keyboard was told of and whose
    /// release it was not: what it may still hold for that source.
    var told: Set<Int> = []
    /// The phone's side of an Option accent: the next letter is reported
    /// composed.
    var accentWaits = false
    /// The host's side: the accent key went out, so the host composes. Not
    /// when that key was down already, as far as the keyboard knows: a
    /// second down changes nothing and sends nothing.
    var hostHasAccent = false
    /// Calls that a step has already decided on, to run before a new pick.
    var script: [Call] = []
    var log: [String] = []
    var coverage = Coverage()

    init(seed: UInt64) {
        random = Generator(state: seed)
    }

    // The alphabet: ASCII letters and digits, the 42 characters of the 21
    // US pairs, and one letter outside ASCII.
    static let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let alphabet: [Character] = letters + Array("0123456789")
        + RemoteKeyLayout.shiftPairs.flatMap { [$0.plain, $0.shifted] } + ["é"]
    static let namedKeys: [RemoteNamedKey] = [.escape, .tab, .return, .backspace, .leftArrow, .rightArrow, .upArrow, .f5]
    static let characterUsages: [Int] = Array(0x04...0x27) + Array(0x2D...0x31) + Array(0x33...0x38)
    static let namedUsages: [Int] = [0x28, 0x29, 0x2A, 0x2B, 0x4F, 0x50, 0x51, 0x52, 0x3A, 0x4C]
    static let modifierUsages: [Int] = Array(0xE0...0xE7)
    static let chordUsages: [Int] = [0xE0, 0xE2, 0xE3, 0xE4, 0xE6, 0xE7]

    // MARK: Running

    mutating func run(calls: Int) -> String? {
        for _ in 0..<calls {
            let call = script.isEmpty ? pickCall() : script.removeFirst()
            time += random.pick([0, 0, 0.001, 0.01, 0.05, 0.2, 0.5])
            if let problem = make(call) { return problem }
        }
        log.append("releaseAll")
        if let problem = check(keyboard.releaseAll(at: time)) { return problem }
        if !down.isEmpty { return "after releaseAll the host still has \(down.map(keyName)) down" }
        if keyboard.pendingTextCount != 0 || keyboard.nextDeadline != nil {
            return "after releaseAll something is still pending"
        }
        return nil
    }

    private mutating func pickCall() -> Call {
        switch random.below(100) {
        case 0..<10:
            return .insert(String(random.pick(Self.alphabet)))
        case 10..<18:
            return .insert(text(length: 2 + random.below(5)))
        case 18..<21:
            return .insert(text(length: 18 + random.below(20)))
        case 21..<27:
            return .tap(random.chance(50) ? .named(random.pick(Self.namedKeys)) : .character(random.pick(Self.alphabet)))
        case 27..<36:
            return .tapModifier(random.pick(RemoteModifier.allCases))
        case 36..<40:
            // Lock a modifier: two taps close together.
            let modifier = random.pick(RemoteModifier.allCases)
            script = [.tapModifier(modifier)] + script
            return .tapModifier(modifier)
        case 40..<46:
            // Shift locked on a bar, or held on the hardware keyboard, and
            // then literal text with capitals in it.
            let capitals = String(random.pick(Self.letters)).uppercased() + text(length: 1 + random.below(4)) + "Q"
            if random.chance(50) {
                script = [.tapModifier(.shift), .insert(capitals)] + script
                return .tapModifier(.shift)
            }
            script = [.insert(capitals)] + script
            return .hardwareDown(random.pick([0xE1, 0xE5]), lost: false)
        case 46..<48:
            // Option and E, an accent, and then a key to put it on.
            let key = random.chance(50) ? 0x08 : random.pick(Self.characterUsages)
            script = [.hardwareDown(0x08, lost: false), .hardwareUp(0x08, lost: false), .hardwareUp(0xE2, lost: false),
                      .hardwareDown(key, lost: false), .hardwareUp(key, lost: false)] + script
            return .hardwareDown(0xE2, lost: random.chance(10))
        case 48..<54:
            // A hardware shortcut: a chord modifier, sometimes Shift, a key.
            var steps: [Call] = []
            if random.chance(50) { steps.append(.hardwareDown(random.pick([0xE1, 0xE5]), lost: random.chance(10))) }
            let key = random.pick(Self.characterUsages)
            steps.append(.hardwareDown(key, lost: false))
            if random.chance(70) { steps.append(.hardwareUp(key, lost: false)) }
            script = steps + script
            return .hardwareDown(random.pick(Self.chordUsages), lost: random.chance(10))
        case 54..<64:
            let pool = random.chance(70) ? Self.characterUsages : (random.chance(50) ? Self.namedUsages : Self.modifierUsages + [0x39])
            let usage = random.pick(pool)
            return .hardwareDown(usage, lost: Self.modifierUsages.contains(usage) && random.chance(10))
        case 64..<74:
            let usage = physical.isEmpty || random.chance(10) ? random.pick(Self.characterUsages) : random.pick(physical.sorted())
            return .hardwareUp(usage, lost: Self.modifierUsages.contains(usage) && random.chance(10))
        case 74..<79:
            return .drawnDown(random.pick(Self.characterUsages + Self.namedUsages + Self.modifierUsages + [0x39]))
        case 79..<84:
            return .drawnUp(drawn.isEmpty || random.chance(10) ? random.pick(Self.characterUsages) : random.pick(drawn.sorted()))
        case 84..<88:
            var modifiers: [RemoteModifier] = []
            for modifier in [RemoteModifier.control, .option, .shift, .command, .windows] where random.chance(30) {
                modifiers.append(modifier)
            }
            let key: RemoteKey? = random.chance(10) ? nil
                : (random.chance(30) ? .named(random.pick(Self.namedKeys)) : .character(random.pick(Self.alphabet)))
            return .perform(RemoteShortcut(modifiers, key))
        case 88..<91:
            return .pointerDown
        case 91..<94:
            return .pointerUp
        case 94..<98:
            return .advance(random.pick([0.016, 0.016, 0.05, 0.1, 0.4, 0.5, 1.0]))
        case 98:
            return .releaseKeys(random.chance(50) ? .hardware : .drawn)
        default:
            return .toggleCommandSendsControl
        }
    }

    private mutating func text(length: Int) -> String {
        String((0..<length).map { _ in random.pick(Self.alphabet) })
    }

    // MARK: One call

    private mutating func make(_ call: Call) -> String? {
        let events: [RemoteKeyEvent]
        switch call {
        case .insert(let text):
            log.append("insertText(\(text.debugDescription), \(time))")
            let shiftWasDown = down.contains(.shiftLeft) || down.contains(.shiftRight)
            if text.count > 1, shiftWasDown, text.contains(where: \.isUppercase) {
                coverage.capitalInLiteralTextUnderShift += 1
            }
            events = keyboard.insertText(text, at: time)
            if keyboard.pendingTextCount > 0 { coverage.pacedText += 1 }
        case .tap(let key):
            log.append("tap(\(key), \(time))")
            events = keyboard.tap(key, at: time)
        case .tapModifier(let modifier):
            log.append("tapModifier(.\(modifier.rawValue), \(time))")
            events = keyboard.tapModifier(modifier, at: time)
        case .hardwareDown(let usage, let lost):
            if usage == 0x39 { capsLockLight.toggle() }
            physical.insert(usage)
            if lost {
                log.append("(the hardware key 0x\(String(usage, radix: 16)) goes down and its press is lost)")
                return nil
            }
            let isNew = told.insert(usage).inserted
            // The host has the accent already: it must not be typed as well.
            let accentIsTheHosts = accentWaits && hostHasAccent && keyboard.pendingTextCount == 0
            let press = hardwarePress(usage)
            if usage == 0x08 { hostHasAccent = accentWaits && isNew }
            log.append("keyDown(hardware 0x\(String(usage, radix: 16)), \(press.characters.debugDescription), "
                + "\(press.charactersIgnoringModifiers.debugDescription), flags \(press.modifiers.rawValue), \(time))")
            events = keyboard.keyDown(press, at: time)
            noteShortcut(usage, press, events)
            if accentIsTheHosts, Self.characterUsages.contains(usage) {
                coverage.optionAccents += 1
                if events.contains(where: { $0.down && [0xE9, 0xC9, 0xB4].contains($0.keysym.rawValue) }) {
                    return "an accent the host composes was typed again (\(keyText(events)))"
                }
            }
        case .hardwareUp(let usage, let lost):
            physical.remove(usage)
            if !lost { told.remove(usage) }
            if lost {
                log.append("(the hardware key 0x\(String(usage, radix: 16)) comes up and its release is lost)")
                return nil
            }
            log.append("keyUp(hardware 0x\(String(usage, radix: 16)), \(time))")
            events = keyboard.keyUp(RemoteKeyPress.ID(source: .hardware, usage: usage), at: time)
        case .drawnDown(let usage):
            drawn.insert(usage)
            log.append("keyDown(drawn 0x\(String(usage, radix: 16)), \(time))")
            events = keyboard.keyDown(RemoteKeyPress(source: .drawn, usage: usage), at: time)
        case .drawnUp(let usage):
            drawn.remove(usage)
            log.append("keyUp(drawn 0x\(String(usage, radix: 16)), \(time))")
            events = keyboard.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage), at: time)
        case .perform(let shortcut):
            log.append("perform(\(shortcut.modifiers.map(\.rawValue)), \(String(describing: shortcut.key)), \(time))")
            events = keyboard.perform(shortcut, at: time)
        case .pointerDown:
            log.append("pointerButtonsWillGoDown(\(time))")
            let armed = RemoteModifier.allCases.contains { keyboard.state(of: $0) == .armed }
            events = keyboard.pointerButtonsWillGoDown(at: time)
            if armed, !events.isEmpty { coverage.clicksUnderAnArmedModifier += 1 }
        case .pointerUp:
            log.append("pointerButtonsDidGoUp(\(time))")
            events = keyboard.pointerButtonsDidGoUp(at: time)
        case .advance(let interval):
            time += interval
            log.append("advance(\(time))")
            let textWasPending = keyboard.pendingTextCount > 0
            events = keyboard.advance(to: time)
            if !textWasPending, !events.isEmpty { coverage.repeats += 1 }
        case .releaseKeys(let source):
            log.append("releaseKeys(.\(source), \(time))")
            if source == .drawn { drawn.removeAll() } else { (told, accentWaits) = ([], false) }
            events = keyboard.releaseKeys(from: source, at: time)
            if let problem = check(events) { return problem }
            return checkWhatIsLeft(after: source, released: !events.isEmpty)
        case .toggleCommandSendsControl:
            var configuration = keyboard.configuration
            configuration.commandSendsControl.toggle()
            log.append("setConfiguration(commandSendsControl: \(configuration.commandSendsControl), \(time))")
            events = keyboard.setConfiguration(configuration, at: time)
            // It released everything, so every key can go down again.
            told.removeAll()
        }
        return check(events)
    }

    /// One source has let go. With no key of the other one down, the host
    /// has nothing down but modifiers the bar is using. Not asked while text
    /// is pending: a release of the other source may be waiting behind it.
    private mutating func checkWhatIsLeft(after source: RemoteKeyPress.Source, released: Bool) -> String? {
        guard keyboard.pendingTextCount == 0, source == .hardware ? drawn.isEmpty : told.isEmpty else { return nil }
        if released { coverage.sourcesReleasedAlone += 1 }
        let sends: [RemoteKeysym: [RemoteModifier]] = [
            .shiftLeft: [.shift], .altLeft: [.option], .controlLeft: [.control, .command], .superLeft: [.command, .windows],
        ]
        for keysym in down where !(sends[keysym] ?? []).contains(where: { keyboard.state(of: $0) != .off }) {
            return "after releaseKeys(.\(source)) nobody holds \(keyName(keysym)) and it is down"
        }
        return nil
    }

    /// A key of the model's US hardware keyboard, as the system reports it:
    /// the flags are what is physically held, `charactersIgnoringModifiers`
    /// is the plain character of the position, and `characters` is that
    /// character under Shift and Caps Lock (and nothing usable under
    /// Control or Option, where the system reports a control character or
    /// a composed symbol). Option and E is an accent, as on a real US
    /// layout: it reports nothing, and the next key reports "é" for an "e"
    /// and the accent with its own character for any other.
    private mutating func hardwarePress(_ usage: Int) -> RemoteKeyPress {
        var flags: RemoteModifierFlags = []
        if physical.contains(0xE1) || physical.contains(0xE5) { flags.insert(.shift) }
        if physical.contains(0xE0) || physical.contains(0xE4) { flags.insert(.control) }
        if physical.contains(0xE2) || physical.contains(0xE6) { flags.insert(.option) }
        if physical.contains(0xE3) || physical.contains(0xE7) { flags.insert(.command) }
        if capsLockLight { flags.insert(.capsLock) }
        guard Self.characterUsages.contains(usage), let plain = RemoteKeyLayout.plainCharacter(forUsage: usage) else {
            if Self.namedUsages.contains(usage) { accentWaits = false }
            return RemoteKeyPress(source: .hardware, usage: usage, modifiers: flags)
        }
        var reported = ""
        if !flags.contains(.control), !flags.contains(.option) {
            var character = plain
            if flags.contains(.shift) { character = RemoteKeyLayout.shifted(character) }
            if flags.contains(.capsLock) { character = RemoteKeyLayout.capital(character) }
            reported = String(character)
            if accentWaits {
                reported = character == "e" ? "é" : (character == "E" ? "É" : "´" + reported)
            }
        }
        accentWaits = flags.isDisjoint(with: [.control, .command]) && flags.contains(.option) && plain == "e"
        return RemoteKeyPress(
            source: .hardware, usage: usage, characters: reported,
            charactersIgnoringModifiers: String(plain), modifiers: flags
        )
    }

    /// Counts a hardware key that went down as part of a shortcut.
    private mutating func noteShortcut(_ usage: Int, _ press: RemoteKeyPress, _ events: [RemoteKeyEvent]) {
        guard Self.characterUsages.contains(usage) else { return }
        let chords: [RemoteKeysym] = [.controlLeft, .controlRight, .altLeft, .altRight, .superLeft, .superRight]
        var held = Set(down)
        var chordWasDown = false
        for event in events {
            if event.down {
                if Self.isCapital(event.keysym) != nil, chords.contains(where: held.contains) {
                    chordWasDown = true
                }
                held.insert(event.keysym)
            } else {
                held.remove(event.keysym)
            }
        }
        if chordWasDown {
            if held.contains(.shiftLeft) || held.contains(.shiftRight) {
                coverage.hardwareShortcutWithShift += 1
            } else {
                coverage.hardwareShortcutWithoutShift += 1
            }
        }
    }

    // MARK: The invariants

    /// True for a capital letter's keysym, false for a small letter's, nil
    /// for anything else. The letters are the alphabet's: ASCII and "é".
    static func isCapital(_ keysym: RemoteKeysym) -> Bool? {
        switch keysym.rawValue {
        case 0x41...0x5A, 0xC9: return true
        case 0x61...0x7A, 0xE9: return false
        default: return nil
        }
    }

    /// Folds `events` into `down` and checks the invariants.
    private mutating func check(_ events: [RemoteKeyEvent]) -> String? {
        for event in events {
            coverage.eventsChecked += 1
            let name = keyName(event.keysym)
            if event.down {
                if down.contains(event.keysym) { return "\(name) went down while it was down (\(keyText(events)))" }
                // A letter goes down under the Shift of its case, from every
                // source, a hardware key in a shortcut and its repeats
                // included.
                if let capital = Self.isCapital(event.keysym) {
                    let shift = down.contains(.shiftLeft) || down.contains(.shiftRight)
                    if shift != capital {
                        return "\(name) went down with Shift \(shift ? "down" : "up") (\(keyText(events)))"
                    }
                }
                down.append(event.keysym)
            } else {
                guard let index = down.firstIndex(of: event.keysym) else {
                    return "\(name) came up while it was up (\(keyText(events)))"
                }
                down.remove(at: index)
            }
        }
        let held = keyboard.heldKeysyms
        if Set(held).count != held.count { return "heldKeysyms lists a key twice: \(held.map(keyName))" }
        if Set(held) != Set(down) {
            return "the host has \(down.map(keyName)) down and heldKeysyms says \(held.map(keyName)) (\(keyText(events)))"
        }
        return nil
    }
}
