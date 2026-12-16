import XCTest
@testable import RemoteCore

/// A held fn: a drawn key with `RemoteKeyPress.functionKeyUsage` turns the fn
/// layer on while it is down, as an armed or locked fn of a key bar does.
/// Nothing is sent for the key itself, and a key stays what it went down as.
/// Group FK.
final class RemoteFunctionKeyTests: RemoteKeyboardTestCase {
    private let fn = drawnKey(RemoteKeyPress.functionKeyUsage)
    private let left = drawnKey(0x50)

    private func fnUp(at time: TimeInterval) -> String {
        drawnKeyUp(RemoteKeyPress.functionKeyUsage, at: time)
    }

    /// FK1. fn down and up send nothing and set no deadline.
    func testADrawnFnKeySendsNothingAndNeverRepeats() {
        XCTAssertEqual(keyDown(fn, at: 0), "")
        XCTAssertNil(keyboard.nextDeadline, "nothing to repeat")
        XCTAssertEqual(advance(to: 5), "")
        XCTAssertEqual(fnUp(at: 6), "")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(held, "")
    }

    /// FK2. Under a held fn the arrows are Home, End, Page Up and Page Down,
    /// and delete is forward Delete. Each repeats as what it went down as.
    func testUnderAHeldFnTheArrowsAndDeleteAreTheNavigationKeys() {
        let keys: [(usage: Int, name: String)] = [
            (0x50, "Home"), (0x4F, "End"), (0x52, "PageUp"), (0x51, "PageDown"), (0x2A, "0xFFFF"),
        ]
        for key in keys {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(keyDown(fn, at: 0), "")
            XCTAssertEqual(keyDown(drawnKey(key.usage), at: 1), "\(key.name)↓")
            XCTAssertEqual(advance(to: 1.4), "\(key.name)↑ \(key.name)↓", "repeats as \(key.name)")
            XCTAssertEqual(drawnKeyUp(key.usage, at: 1.45), "\(key.name)↑")
        }
    }

    /// FK3. The digit row and the two keys after it are F1 to F12, and each
    /// repeats as that. F5, esc, return, tab, a letter and forward delete are
    /// what they always are.
    func testUnderAHeldFnTheDigitRowIsF1ToF12AndOtherKeysAreUnchanged() {
        var keys: [(usage: Int, name: String)] = (0x1E...0x27).map { ($0, "F\($0 - 0x1E + 1)") }
        keys += [(0x2D, "F11"), (0x2E, "F12")]
        keys += [(0x3E, "F5"), (0x29, "Escape"), (0x28, "Return"), (0x2B, "Tab"), (0x08, "e"), (0x4C, "0xFFFF")]
        for key in keys {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(keyDown(fn, at: 0), "")
            XCTAssertEqual(keyDown(drawnKey(key.usage), at: 1), "\(key.name)↓")
            XCTAssertEqual(advance(to: 1.4), "\(key.name)↑ \(key.name)↓", "repeats as \(key.name)")
            XCTAssertEqual(drawnKeyUp(key.usage, at: 1.45), "\(key.name)↑")
        }
    }

    /// FK4. fn coming up under a held arrow: the arrow goes on, and comes up,
    /// as Home. The next press of it is Left.
    func testAnArrowStaysWhatItWentDownAsWhenFnComesUp() {
        XCTAssertEqual(keyDown(fn, at: 0), "")
        XCTAssertEqual(keyDown(left, at: 1), "Home↓")
        XCTAssertEqual(fnUp(at: 1.2), "")
        XCTAssertEqual(advance(to: 1.4), "Home↑ Home↓", "still Home")
        XCTAssertEqual(drawnKeyUp(0x50, at: 1.45), "Home↑")
        XCTAssertEqual(keyDown(left, at: 2), "Left↓")
        XCTAssertEqual(drawnKeyUp(0x50, at: 2.1), "Left↑")
    }

    /// FK5. fn going down under a held arrow: the arrow stays Left until it is
    /// pressed again.
    func testAnArrowStaysWhatItWentDownAsWhenFnGoesDown() {
        XCTAssertEqual(keyDown(left, at: 0), "Left↓")
        XCTAssertEqual(keyDown(fn, at: 0.1), "")
        XCTAssertEqual(advance(to: 0.4), "Left↑ Left↓", "still Left")
        XCTAssertEqual(drawnKeyUp(0x50, at: 0.45), "Left↑")
        XCTAssertEqual(keyDown(left, at: 1), "Home↓", "pressed again under fn")
        XCTAssertEqual(drawnKeyUp(0x50, at: 1.1), "Home↑")
    }

    /// FK6. fn locked on a key bar and a drawn fn held: each ends on its own.
    func testALockedFnAndAHeldFnEachEndOnTheirOwn() {
        XCTAssertEqual(lock(.function), "", "fn sends nothing when it locks")
        XCTAssertEqual(keyDown(fn, at: 1), "")
        XCTAssertEqual(fnUp(at: 2), "")
        XCTAssertEqual(keyboard.state(of: .function), .locked, "the held key leaves the lock alone")
        XCTAssertEqual(keyDown(left, at: 3), "Home↓", "the lock outlives the held key")
        XCTAssertEqual(drawnKeyUp(0x50, at: 3.1), "Home↑")
        XCTAssertEqual(tapModifier(.function, at: 4), "")
        XCTAssertEqual(keyboard.state(of: .function), .off)
        XCTAssertEqual(keyDown(left, at: 5), "Left↓", "and ends with its own tap")
        XCTAssertEqual(drawnKeyUp(0x50, at: 5.1), "Left↑")

        XCTAssertEqual(keyDown(fn, at: 6), "")
        XCTAssertEqual(lock(.function, at: 7), "")
        XCTAssertEqual(tapModifier(.function, at: 8), "", "the lock ends")
        XCTAssertEqual(keyDown(left, at: 9), "Home↓", "the held key goes on")
        XCTAssertEqual(drawnKeyUp(0x50, at: 9.1), "Home↑")
        XCTAssertEqual(fnUp(at: 10), "")
        XCTAssertEqual(keyDown(left, at: 11), "Left↓")
    }

    /// FK7. A held fn is no key that an armed modifier is for: the next key
    /// takes both.
    func testAHeldFnUsesNoArmedModifierUp() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(keyDown(fn, at: 1), "")
        XCTAssertEqual(keyboard.state(of: .command), .armed, "fn used nothing up")
        XCTAssertEqual(keyDown(left, at: 2), "Super_L↓ Home↓")
        XCTAssertEqual(drawnKeyUp(0x50, at: 2.1), "Home↑ Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
    }

    /// FK8. Releasing the drawn keys forgets a held fn: the layer is off.
    func testReleasingTheDrawnKeysTurnsTheLayerOff() {
        XCTAssertEqual(keyDown(fn, at: 0), "")
        XCTAssertEqual(keyDown(left, at: 1), "Home↓")
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .drawn, at: 2)), "Home↑")
        XCTAssertEqual(fnUp(at: 3), "", "its own late up sends nothing")
        XCTAssertEqual(keyDown(left, at: 4), "Left↓", "no layer")
    }

    /// FK9. Releasing everything, and a reset, turn the layer off too.
    func testReleaseAllAndResetTurnTheLayerOff() {
        XCTAssertEqual(keyDown(fn, at: 0), "")
        XCTAssertEqual(keyDown(drawnKey(0x2A), at: 1), "0xFFFF↓")
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 2)), "0xFFFF↑")
        XCTAssertEqual(keyDown(left, at: 3), "Left↓", "after releaseAll")
        XCTAssertEqual(drawnKeyUp(0x50, at: 3.1), "Left↑")

        XCTAssertEqual(keyDown(fn, at: 4), "")
        keyboard.reset()
        XCTAssertEqual(keyDown(left, at: 5), "Left↓", "after reset")
    }

    /// FK10. The number is above every USB key number, and a hardware key
    /// that reports it is not fn: it sends nothing and changes nothing.
    func testAHardwareKeyWithTheNumberIsNotFn() {
        XCTAssertGreaterThan(RemoteKeyPress.functionKeyUsage, 0xFFFF)
        let impostor = RemoteKeyPress(source: .hardware, usage: RemoteKeyPress.functionKeyUsage)
        XCTAssertEqual(keyDown(impostor, at: 0), "")
        XCTAssertEqual(keyDown(left, at: 1), "Left↓", "no layer")
        XCTAssertEqual(drawnKeyUp(0x50, at: 1.1), "Left↑")
        XCTAssertEqual(keyUp(RemoteKeyPress.functionKeyUsage, at: 2), "")
        XCTAssertEqual(held, "")
    }

    /// FK11. A shortcut with a named key under a held fn: Mission Control
    /// (Control and Up) is Control and Page Up, as under a key bar's fn.
    func testAShortcutWithANamedKeyGoesThroughTheLayer() {
        XCTAssertEqual(keyDown(fn, at: 0), "")
        XCTAssertEqual(perform([.control], .named(.upArrow), at: 1), "Control_L↓ PageUp↓ PageUp↑ Control_L↑")
        XCTAssertEqual(perform([.command], .character("c"), at: 2), "Super_L↓ c↓ c↑ Super_L↑", "a character is a character")
    }

    /// FK12. 500 random sequences with fn among the keys. After every call
    /// the keysyms that went down and did not come up are exactly those the
    /// keyboard holds, no key goes down twice or up twice, and after
    /// `releaseAll` nothing is down and the layer is off. Its own generator,
    /// so the seeds of `RemoteKeyboardInvariantTests` do not move.
    func testFiveHundredRandomSequencesWithFnLeaveNothingDown() {
        let usages = [RemoteKeyPress.functionKeyUsage, 0x50, 0x2A, 0x1E, 0x04, 0xE1, 0xE3, 0x39, 0x3E]
        let modifiers: [RemoteModifier] = [.shift, .command, .function]
        var failures = 0
        var fnHeldUnderAnotherKey = 0
        for sequence in 0..<500 {
            var random = FunctionKeyGenerator(state: 0xF00D_0000_0000_0000 &+ UInt64(sequence))
            var fresh = RemoteKeyboard()
            var host = HostKeys()
            var time: TimeInterval = 0
            var log: [String] = []
            var fnDown = false
            for _ in 0..<40 {
                time += Double(random.below(301)) / 1000
                let usage = usages[random.below(usages.count)]
                let events: [RemoteKeyEvent]
                switch random.below(12) {
                case 0..<5:
                    if usage == RemoteKeyPress.functionKeyUsage {
                        fnDown = true
                    } else if fnDown {
                        fnHeldUnderAnotherKey += 1
                    }
                    events = fresh.keyDown(drawnKey(usage), at: time)
                    log.append("\(time) down \(String(usage, radix: 16))")
                case 5..<8:
                    if usage == RemoteKeyPress.functionKeyUsage { fnDown = false }
                    events = fresh.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage), at: time)
                    log.append("\(time) up \(String(usage, radix: 16))")
                case 8:
                    events = fresh.advance(to: time)
                    log.append("\(time) advance")
                case 9:
                    let modifier = modifiers[random.below(modifiers.count)]
                    events = fresh.tapModifier(modifier, at: time)
                    log.append("\(time) tap \(modifier)")
                case 10:
                    events = fresh.pointerButtonsWillGoDown(at: time) + fresh.pointerButtonsDidGoUp(at: time)
                    log.append("\(time) click")
                default:
                    fnDown = false
                    events = fresh.releaseKeys(from: .drawn, at: time)
                    log.append("\(time) release the drawn keys")
                }
                log[log.count - 1] += ": " + keyText(events)
                host.apply(events)
                if let problem = host.problem ?? host.differs(from: fresh.heldKeysyms) {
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
            XCTAssertEqual(keyText(fresh.keyDown(left, at: time + 2)), "Left↓", "sequence \(sequence): no layer after releaseAll")
            if failures >= 5 { return }
        }
        XCTAssertGreaterThan(fnHeldUnderAnotherKey, 500, "the sequences press keys under a held fn")
    }
}

/// The keysyms down on the host, folded from the events sent to it.
private struct HostKeys {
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
private struct FunctionKeyGenerator {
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
