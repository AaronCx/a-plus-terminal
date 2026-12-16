import XCTest
@testable import RemoteCore

/// `releaseStickyModifiers(at:)`: what showed the sticky modifiers has left
/// the screen, so none of them may stay on. A locked one comes up, an armed
/// one was never sent, and a tap that still waits behind text is forgotten.
/// One that a held key or a click is using goes off with that key or click.
/// Text and keys that are down are not touched. Group SM.
final class RemoteStickyReleaseTests: RemoteKeyboardTestCase {
    private func releaseSticky(at time: TimeInterval) -> String {
        keyText(keyboard.releaseStickyModifiers(at: time))
    }

    private var everyModifierIsOff: Bool {
        RemoteModifier.allCases.allSatisfy { keyboard.state(of: $0) == .off }
    }

    /// The text that is still waiting, typed to its end: what it sent.
    private func drain(from time: TimeInterval) -> String {
        var sent: [String] = []
        var now = time
        while let due = keyboard.nextDeadline, now < 60 {
            now = due
            sent.append(advance(to: due))
        }
        return sent.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// SM1. Armed: nothing is sent, and it is off. Locked: its up. Every
    /// modifier is off afterwards, fn too, and the next key is plain. With
    /// nothing on, nothing is sent.
    func testArmedModifiersGoOffAndLockedOnesComeUp() {
        XCTAssertEqual(tapModifier(.command, at: 1), "")
        XCTAssertEqual(releaseSticky(at: 2), "", "an armed modifier never reached the host")
        XCTAssertEqual(keyboard.state(of: .command), .off)

        XCTAssertEqual(lock(.command, at: 3), "Super_L↓")
        XCTAssertEqual(lock(.option, at: 4), "Alt_L↓")
        XCTAssertEqual(lock(.function, at: 5), "")
        XCTAssertEqual(tapModifier(.shift, at: 6), "")
        XCTAssertEqual(tapModifier(.windows, at: 6.5), "")
        XCTAssertEqual(releaseSticky(at: 7), "Alt_L↑ Super_L↑", "the locked ones come up, the armed ones send nothing")
        XCTAssertTrue(everyModifierIsOff, "fn and the Windows key too")
        XCTAssertEqual(held, "")

        XCTAssertEqual(keyDown(drawnKey(0x50), at: 8), "Left↓", "no fn layer, no modifier")
        XCTAssertEqual(drawnKeyUp(0x50, at: 8.1), "Left↑")
        XCTAssertEqual(insert("c", at: 9), "c↓ c↑")
        XCTAssertEqual(releaseSticky(at: 10), "", "nothing on, nothing sent")
    }

    /// SM2. The Windows key tapped twice behind 100 characters: both taps are
    /// forgotten, all 100 characters arrive, and no lone tap of the Windows
    /// key follows them.
    func testTapsThatWaitBehindTextAreForgotten() {
        var sent = insert(String(repeating: "x", count: 100), at: 0)
        XCTAssertEqual(tapModifier(.windows, at: 0.001), "", "behind the text")
        XCTAssertEqual(tapModifier(.windows, at: 0.002), "")
        let waiting = keyboard.pendingTextCount
        XCTAssertGreaterThan(waiting, 0)
        XCTAssertEqual(releaseSticky(at: 0.003), "")
        XCTAssertEqual(keyboard.pendingTextCount, waiting, "the text waits on")
        sent += " " + drain(from: 0.003)
        XCTAssertEqual(sent.components(separatedBy: "x↓").count - 1, 100, "all of it is typed")
        XCTAssertFalse(sent.contains("Super"), "no Windows key, alone or around a character")
        XCTAssertEqual(keyboard.state(of: .windows), .off)
        XCTAssertEqual(held, "")
    }

    /// SM3. Locked while text is being typed: it is up for the text already,
    /// nothing is sent, and it does not come back after the text.
    func testALockThatIsUpForTextDoesNotComeBack() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        let first = insert(String(repeating: "x", count: 40), at: 1)
        XCTAssertTrue(first.hasPrefix("Super_L↑ x↓"), first)
        XCTAssertEqual(releaseSticky(at: 1.001), "", "it is up already")
        XCTAssertEqual(keyboard.state(of: .command), .off)
        let rest = drain(from: 1.001)
        XCTAssertEqual((first + " " + rest).components(separatedBy: "x↓").count - 1, 40)
        XCTAssertFalse(rest.contains("Super"), "and it does not come back")
        XCTAssertEqual(held, "")
    }

    /// SM4. An armed modifier that a held key is using goes off with that
    /// key, and one that a click is using with the click.
    func testAModifierInUseGoesOffWithItsKeyOrClick() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c"), at: 1), "Super_L↓ c↓")
        XCTAssertEqual(releaseSticky(at: 1.1), "", "a key is using it")
        XCTAssertEqual(keyUp(0x06, at: 1.2), "c↑ Super_L↑", "it goes with that key")
        XCTAssertEqual(keyboard.state(of: .command), .off)

        XCTAssertEqual(tapModifier(.command, at: 2), "")
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 2.1)), "Super_L↓")
        XCTAssertEqual(releaseSticky(at: 2.2), "", "a click is using it")
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 2.3)), "Super_L↑", "it goes with the click")
        XCTAssertTrue(everyModifierIsOff)
    }

    /// SM5. A locked Shift that a finger, or a hardware keyboard, holds as
    /// well stays down for whoever holds it.
    func testAShiftThatIsHeldAsWellStaysDown() {
        XCTAssertEqual(lock(.shift), "Shift_L↓")
        XCTAssertEqual(keyDown(drawnKey(0xE1), at: 1), "")
        XCTAssertEqual(releaseSticky(at: 2), "", "a finger holds it")
        XCTAssertEqual(keyboard.state(of: .shift), .off)
        XCTAssertEqual(held, "Shift_L")
        XCTAssertEqual(drawnKeyUp(0xE1, at: 3), "Shift_L↑", "until the finger lifts")

        XCTAssertEqual(lock(.shift, at: 4), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", .shift), at: 5), "")
        XCTAssertEqual(releaseSticky(at: 6), "", "a hardware keyboard holds it")
        XCTAssertEqual(held, "Shift_L")
        XCTAssertEqual(keyUp(0xE1, at: 7), "Shift_L↑")
    }

    /// SM6. 500 random sequences with the call among the others. After every
    /// call the keysyms that went down and did not come up are those the
    /// keyboard holds, and no key goes down twice or up twice. With no key
    /// and no button held, no modifier is on after the call. After
    /// `releaseAll` nothing is down. Its own generator, so the seeds of
    /// `RemoteKeyboardInvariantTests` do not move.
    func testFiveHundredRandomSequencesWithTheCallLeaveNothingOn() {
        let usages = [0x50, 0x04, 0xE1, 0xE3]
        var failures = 0
        var callsWithSomethingOn = 0
        for sequence in 0..<500 {
            var random = StickyReleaseGenerator(state: 0x57_1C_0000_0000_0000 &+ UInt64(sequence))
            var fresh = RemoteKeyboard()
            var host = StickyReleaseHost()
            var keys: Set<Int> = []
            var clicking = false
            var time: TimeInterval = 0
            var log: [String] = []
            for _ in 0..<40 {
                time += Double(random.below(301)) / 1000
                let usage = usages[random.below(usages.count)]
                let events: [RemoteKeyEvent]
                var checkAllOff = false
                switch random.below(12) {
                case 0..<3:
                    keys.insert(usage)
                    events = fresh.keyDown(drawnKey(usage), at: time)
                    log.append("\(time) down \(String(usage, radix: 16))")
                case 3..<5:
                    keys.remove(usage)
                    events = fresh.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage), at: time)
                    log.append("\(time) up \(String(usage, radix: 16))")
                case 5..<8:
                    let modifier = RemoteModifier.allCases[random.below(RemoteModifier.allCases.count)]
                    events = fresh.tapModifier(modifier, at: time)
                    log.append("\(time) tap \(modifier)")
                case 8:
                    let count = 1 + random.below(40)
                    events = fresh.insertText(String(repeating: "y", count: count), at: time)
                    log.append("\(time) text of \(count)")
                case 9:
                    clicking.toggle()
                    events = clicking ? fresh.pointerButtonsWillGoDown(at: time) : fresh.pointerButtonsDidGoUp(at: time)
                    log.append("\(time) button \(clicking ? "down" : "up")")
                case 10:
                    events = fresh.advance(to: time)
                    log.append("\(time) advance")
                default:
                    if RemoteModifier.allCases.contains(where: { fresh.state(of: $0) != .off }) {
                        callsWithSomethingOn += 1
                    }
                    events = fresh.releaseStickyModifiers(at: time)
                    checkAllOff = keys.isEmpty && !clicking
                    log.append("\(time) releaseStickyModifiers")
                }
                log[log.count - 1] += ": " + keyText(events)
                host.apply(events)
                var problem = host.problem ?? host.differs(from: fresh.heldKeysyms)
                if problem == nil, checkAllOff,
                   let on = RemoteModifier.allCases.first(where: { fresh.state(of: $0) != .off }) {
                    problem = "\(on) is \(fresh.state(of: on)) with nothing to show it"
                }
                if let problem {
                    failures += 1
                    XCTFail("sequence \(sequence): \(problem)\n" + log.suffix(12).joined(separator: "\n"))
                    break
                }
            }
            host.apply(fresh.releaseAll(at: time + 1))
            if let problem = host.problem ?? (host.down.isEmpty ? nil : "left down: \(host.down)") {
                failures += 1
                XCTFail("sequence \(sequence) after releaseAll: \(problem)\n" + log.suffix(12).joined(separator: "\n"))
            }
            if failures >= 5 { return }
        }
        XCTAssertGreaterThan(callsWithSomethingOn, 300, "the call meets modifiers that are on")
    }
}

/// The keysyms down on the host, folded from the events sent to it.
private struct StickyReleaseHost {
    private(set) var down: [UInt32] = []
    private(set) var problem: String?

    mutating func apply(_ events: [RemoteKeyEvent]) {
        for event in events {
            let keysym = event.keysym.rawValue
            if event.down {
                if down.contains(keysym) { problem = problem ?? "\(keyName(event.keysym)) went down twice" }
                down.append(keysym)
            } else if let index = down.firstIndex(of: keysym) {
                down.remove(at: index)
            } else {
                problem = problem ?? "\(keyName(event.keysym)) came up while it was up"
            }
        }
    }

    func differs(from held: [RemoteKeysym]) -> String? {
        Set(down) == Set(held.map(\.rawValue)) ? nil : "the host has \(down), the keyboard holds \(held.map(\.rawValue))"
    }
}

/// SplitMix64, for these sequences alone.
private struct StickyReleaseGenerator {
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
}
