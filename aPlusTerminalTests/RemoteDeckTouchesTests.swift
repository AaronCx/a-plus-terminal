import XCTest
@testable import aPlusTerminal

/// The drawn keyboard's touch tracker (`RemoteDeckTouches`): fingers in, key
/// effects out. Every rule of the design's section 4.2, one test each, and
/// the invariant that no key stays down. Keys are indices; touches are
/// numbers. Group T.
final class RemoteDeckTouchesTests: XCTestCase {
    private typealias Landing = RemoteDeckTouches.Landing

    private func key(_ touch: Int, on key: Int) -> Landing { Landing(touch: touch, key: key, kind: .key) }
    private func modifier(_ touch: Int, on key: Int) -> Landing { Landing(touch: touch, key: key, kind: .modifier) }
    private func action(_ touch: Int, on key: Int) -> Landing { Landing(touch: touch, key: key, kind: .action) }

    /// T1. A real key goes down when its finger lands and comes up when it
    /// lifts.
    func testARealKeyGoesDownWhenItsFingerLandsAndUpWhenItLifts() {
        var touches = RemoteDeckTouches()
        XCTAssertEqual(touches.began([key(1, on: 10)]), [.down(key: 10)])
        XCTAssertEqual(touches.held, [10])
        XCTAssertEqual(touches.ended([1]), [.up(key: 10, cancelled: false)])
        XCTAssertEqual(touches.held, [])
        XCTAssertEqual(touches.ended([1]), [], "a finger that lifted is gone")
    }

    /// T2. Two fingers on one key are one press: down with the first, up with
    /// the last, as a space bar under two thumbs.
    func testTwoFingersOnOneKeyAreOnePress() {
        var touches = RemoteDeckTouches()
        XCTAssertEqual(touches.began([key(1, on: 60)]), [.down(key: 60)])
        XCTAssertEqual(touches.began([key(2, on: 60)]), [], "already down")
        XCTAssertEqual(touches.ended([1]), [], "the other finger is still on it")
        XCTAssertEqual(touches.held, [60])
        XCTAssertEqual(touches.ended([2]), [.up(key: 60, cancelled: false)])
        // Both in one event.
        XCTAssertEqual(touches.began([key(3, on: 60), key(4, on: 60)]), [.down(key: 60)])
        XCTAssertEqual(touches.ended([3, 4]), [.up(key: 60, cancelled: false)], "one up")
    }

    /// T3. A finger belongs to the key it landed on until it lifts: sliding
    /// presses nothing and lets go of nothing, and the lift ends that key.
    func testAFingerBelongsToItsKeyUntilItLifts() {
        var touches = RemoteDeckTouches()
        XCTAssertEqual(touches.began([modifier(1, on: 50)]), [.down(key: 50)])
        touches.moved(1, inside: false)
        XCTAssertEqual(touches.key(of: 1), 50, "still Shift's")
        XCTAssertEqual(touches.held, [50], "a thumb that drifts off Shift holds it")
        XCTAssertEqual(touches.began([key(2, on: 20)]), [.down(key: 20)])
        XCTAssertEqual(touches.ended([2]), [.up(key: 20, cancelled: false)])
        XCTAssertEqual(touches.ended([1]), [.up(key: 50, cancelled: false)])
        XCTAssertNil(touches.key(of: 1))
    }

    /// T4. A key that acts on lifting (a shortcut, the Windows key, Dictate,
    /// the row switch) acts once, when its finger lifts inside it; slid off
    /// it does nothing, and back on it acts again. It is never held.
    func testAKeyThatActsOnLiftingActsOnlyWhenLiftedInside() {
        var touches = RemoteDeckTouches()
        XCTAssertEqual(touches.began([action(1, on: 3)]), [], "nothing on landing")
        XCTAssertEqual(touches.held, [], "an action is never held")
        XCTAssertEqual(touches.pressed, [3], "but drawn as pressed")
        XCTAssertEqual(touches.ended([1]), [.perform(key: 3)])

        XCTAssertEqual(touches.began([action(2, on: 3)]), [])
        touches.moved(2, inside: false)
        XCTAssertEqual(touches.pressed, [], "slid off: no longer drawn as pressed")
        XCTAssertEqual(touches.ended([2]), [], "slid off: taken back")

        XCTAssertEqual(touches.began([action(3, on: 3)]), [])
        touches.moved(3, inside: false)
        touches.moved(3, inside: true)
        XCTAssertEqual(touches.ended([3]), [.perform(key: 3)], "slid back on")
    }

    /// T5. A finger the system takes comes up as cancelled, and a key that
    /// acts on lifting does nothing.
    func testACancelledFingerComesUpAndActsOnNothing() {
        var touches = RemoteDeckTouches()
        _ = touches.began([key(1, on: 20), action(2, on: 3), modifier(3, on: 50)])
        XCTAssertEqual(touches.cancelled([1, 2, 3]), [.up(key: 20, cancelled: true), .up(key: 50, cancelled: true)])
        XCTAssertEqual(touches.held, [])
        XCTAssertEqual(touches.ended([1, 2, 3]), [], "their late lifts are nothing")
    }

    /// T6. Of the fingers that lift in one event, modifiers come up after
    /// the other keys, whatever order the set has; among each kind, in the
    /// order the fingers landed.
    func testOfFingersThatLiftTogetherModifiersComeUpLast() {
        var touches = RemoteDeckTouches()
        _ = touches.began([modifier(1, on: 50), modifier(2, on: 70)])
        _ = touches.began([key(3, on: 22), key(4, on: 30)])
        XCTAssertEqual(touches.ended([4, 2, 3, 1]), [
            .up(key: 22, cancelled: false), .up(key: 30, cancelled: false),
            .up(key: 50, cancelled: false), .up(key: 70, cancelled: false),
        ])
        _ = touches.began([modifier(5, on: 50), key(6, on: 22), action(7, on: 3)])
        XCTAssertEqual(touches.cancelled([5, 6, 7]), [.up(key: 22, cancelled: true), .up(key: 50, cancelled: true)])
    }

    /// T7. Letting go while fingers are down (the keys moved or changed
    /// under them, or the session let go of everything): their keys come up
    /// once, and the fingers are nobody's until they lift. `where` lets go
    /// of some keys only (the twelve keys of a page that turned).
    func testLettingGoLeavesTheFingersNobodys() {
        var touches = RemoteDeckTouches()
        _ = touches.began([modifier(1, on: 50), key(2, on: 5), action(3, on: 3)])
        XCTAssertEqual(touches.cancelAll(where: { $0 < 14 }), [.up(key: 5, cancelled: true)], "the top row only")
        XCTAssertEqual(touches.held, [50], "Shift goes on")
        XCTAssertNil(touches.key(of: 2), "nobody's")
        XCTAssertEqual(touches.ended([2, 3]), [], "their lifts send nothing and act on nothing")
        XCTAssertEqual(touches.began([key(2, on: 5)]), [.down(key: 5)], "a finger that lands again works")
        XCTAssertEqual(touches.cancelAll(), [.up(key: 5, cancelled: true), .up(key: 50, cancelled: true)])
        XCTAssertEqual(touches.held, [])
        XCTAssertEqual(touches.cancelAll(), [], "nothing twice")
        XCTAssertEqual(touches.ended([1, 2]), [])
    }

    /// T8. A finger that is already on a key is not counted twice: a second
    /// landing of the same touch changes nothing.
    func testAFingerThatLandsTwiceIsCountedOnce() {
        var touches = RemoteDeckTouches()
        XCTAssertEqual(touches.began([key(1, on: 10)]), [.down(key: 10)])
        XCTAssertEqual(touches.began([key(1, on: 11)]), [], "the same touch")
        XCTAssertEqual(touches.key(of: 1), 10)
        XCTAssertEqual(touches.ended([1]), [.up(key: 10, cancelled: false)])
        XCTAssertEqual(touches.held, [])
    }

    /// T9. The invariant no key stays down rests on, over 2,000 seeded random
    /// sequences of landings, slides, lifts, cancels and letting go: every
    /// `down` is followed by exactly one `up` for the same key, at the latest
    /// when everything is let go of; no key goes down while it is down; and
    /// `held` is exactly the keys that are down.
    func testTwoThousandRandomSequencesBringEveryKeyThatWentDownUpOnce() {
        var failures = 0
        var downs = 0
        for sequence in 0..<2000 {
            var random = TouchesGenerator(state: 0x70C4_0000_0000_0000 &+ UInt64(sequence))
            var touches = RemoteDeckTouches()
            var down: Set<Int> = []
            var fingers: [Int] = []
            var log: [String] = []
            var problem: String?
            func apply(_ effects: [RemoteDeckTouches.Effect]) {
                for effect in effects {
                    switch effect {
                    case .down(let key):
                        downs += 1
                        if !down.insert(key).inserted { problem = problem ?? "key \(key) went down twice" }
                    case .up(let key, _):
                        if down.remove(key) == nil { problem = problem ?? "key \(key) came up while it was up" }
                    case .perform:
                        break
                    }
                }
            }
            for _ in 0..<60 {
                switch random.below(10) {
                case 0..<4:
                    let count = 1 + random.below(3)
                    var landings: [Landing] = []
                    for _ in 0..<count {
                        let touch = 1 + random.below(8)
                        let kinds: [RemoteDeckTouches.Kind] = [.key, .key, .modifier, .action]
                        landings.append(Landing(touch: touch, key: random.below(12), kind: kinds[random.below(4)]))
                        if !fingers.contains(touch) { fingers.append(touch) }
                    }
                    log.append("land \(landings.map { "\($0.touch)→\($0.key) \($0.kind)" })")
                    apply(touches.began(landings))
                case 4:
                    if let touch = fingers.randomElement(using: &random) {
                        touches.moved(touch, inside: random.below(2) == 0)
                    }
                case 5..<8:
                    let lifting = Set(fingers.filter { _ in random.below(2) == 0 })
                    fingers.removeAll { lifting.contains($0) }
                    log.append("lift \(lifting.sorted())")
                    apply(touches.ended(lifting))
                case 8:
                    let taken = Set(fingers.filter { _ in random.below(2) == 0 })
                    fingers.removeAll { taken.contains($0) }
                    log.append("cancel \(taken.sorted())")
                    apply(touches.cancelled(taken))
                default:
                    let limit = random.below(12)
                    log.append("let go of keys below \(limit)")
                    apply(touches.cancelAll(where: { $0 < limit }))
                }
                if problem == nil, touches.held != down {
                    problem = "held \(touches.held.sorted()), down \(down.sorted())"
                }
                if problem != nil { break }
            }
            if problem == nil {
                apply(touches.cancelAll())
                if !down.isEmpty { problem = "left down after letting go of everything: \(down.sorted())" }
                apply(touches.ended(Set(1...8)))
            }
            if let problem {
                failures += 1
                XCTFail("sequence \(sequence): \(problem)\n" + log.suffix(10).joined(separator: "\n"))
                if failures >= 5 { return }
            }
        }
        XCTAssertGreaterThan(downs, 20_000, "the sequences press keys")
    }
}

/// SplitMix64, for these sequences alone.
private struct TouchesGenerator: RandomNumberGenerator {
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
