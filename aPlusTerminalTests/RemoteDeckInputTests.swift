import CoreGraphics
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The drawn keyboard's input (`RemoteDeckInput`): fingers at points in, the
/// session's calls out, through the real tracker, the real session and its
/// engine into a recording backend, on a clock set by hand. A unit test
/// cannot make a `UITouch`, so these call the entry points the view's four
/// touch overrides call, and nothing else. Group I of the design's section
/// 9.3.
@MainActor
final class RemoteDeckInputTests: XCTestCase {
    private var benches: [DeckBench] = []

    override func tearDown() async throws {
        benches.forEach { $0.close() }
        benches = []
        try await super.tearDown()
    }

    private func bench(pc: Bool = false, topRow: RemoteDeckTopRow = .shortcuts) -> DeckBench {
        let bench = DeckBench(pc: pc, topRow: topRow)
        benches.append(bench)
        return bench
    }

    // MARK: Every cap

    /// I1. All 312 caps (78, two pages, two kinds of host), each pressed by a
    /// finger that lands off the middle of its cell, against the hand-written
    /// table: what goes down, in order, and comes up in the reverse order.
    /// Modifiers are held past the hold threshold. One haptic each. Dictate
    /// and the row switch call their owner and send nothing.
    func testI01EveryCapOfBothPagesForBothHostsSendsWhatTheTableSays() {
        var caps = 0
        for pc in [false, true] {
            for functionPage in [false, true] {
                let table = Array(MonitorDeckCaps.rows(pc: pc, functionPage: functionPage).joined())
                for (index, cap) in table.enumerated() {
                    let deck = DeckBench(pc: pc, topRow: functionPage ? .function : .shortcuts)
                    defer { deck.close() }
                    let name = "\(pc ? "a PC" : "a Mac"), \(functionPage ? "F1 to F12" : "shortcuts"): \(cap.id)"
                    XCTAssertEqual(deck.input.keys[index].id, "monitor.deck." + cap.id, name)
                    let cell = deck.input.places[index].cell
                    // Not the very middle: a finger anywhere in the cell is the key.
                    let point = CGPoint(x: cell.minX + cell.width * 0.2, y: cell.minY + cell.height * 0.8)
                    deck.input.landed([(touch: 1, point: point)])
                    deck.run(cap.isModifier ? 0.35 : 0.05)
                    deck.input.lifted([1])
                    deck.run(2)
                    let downs = cap.sends.map { RecordingBackend.Event.key(RemoteKeysym(rawValue: $0), down: true) }
                    let ups = cap.sends.reversed().map { RecordingBackend.Event.key(RemoteKeysym(rawValue: $0), down: false) }
                    XCTAssertEqual(deck.take(), inputText(downs + ups), name)
                    XCTAssertEqual(deck.haptics, [.key], "one haptic: \(name)")
                    XCTAssertEqual(deck.dictations, cap.id == "key.dictate" ? 1 : 0, name)
                    if cap.id == "key.rowSwitch" {
                        XCTAssertEqual(deck.input.model?.topRow, functionPage ? .shortcuts : .function, "the page turned")
                    }
                    caps += 1
                }
            }
        }
        XCTAssertEqual(caps, 312)
    }

    /// I2. The 47 character keys type the three strings of the caps table:
    /// plain, under a held right Shift, and with Caps Lock on.
    func testI02TheFortySevenCharacterKeysPlainUnderShiftAndWithCapsLock() {
        let cases: [(text: String, how: String)] = [
            (MonitorDeckCaps.plain, "plain"),
            (MonitorDeckCaps.shifted, "under a held right Shift"),
            (MonitorDeckCaps.capsLock, "with Caps Lock"),
        ]
        for (text, how) in cases {
            let deck = bench()
            if how == cases[1].how {
                deck.down("rightShift", 50)
                deck.run(0.35)
            }
            if how == cases[2].how {
                deck.tap("capsLock")
                XCTAssertTrue(deck.session.capsLockOn, "the Caps Lock light")
                XCTAssertTrue(deck.look("capsLock").light)
            }
            _ = deck.take()
            let characterKeys = deck.input.keys.filter { key in
                guard case .key(let usage) = key.action, (0x04...0x38).contains(usage) else { return false }
                return !(0x28...0x2C).contains(usage)
            }
            XCTAssertEqual(characterKeys.count, 47)
            var typed = ""
            for key in characterKeys {
                deck.tap(DeckBench.name(of: key))
                deck.run(0.1)
                for event in deck.backend.events {
                    guard case .key(let keysym, true) = event, keysym.rawValue < 0xFF00,
                          let scalar = Unicode.Scalar(keysym.rawValue) else { continue }
                    typed.append(Character(scalar))
                }
                _ = deck.take()
            }
            XCTAssertEqual(typed, text, how)
        }
    }

    // MARK: Fingers

    /// I3. Two letters that overlap go down and up in the fingers' order.
    func testI03TwoLettersThatOverlap() {
        let deck = bench()
        deck.down("a", 1)
        deck.wait(0.05)
        deck.down("s", 2)
        deck.wait(0.05)
        deck.up(1)
        deck.wait(0.05)
        deck.up(2)
        XCTAssertEqual(deck.take(), "a↓ s↓ a↑ s↑")
    }

    /// I4. Shift held by one finger while another types two keys. A Shift
    /// that was used is not sticky.
    func testI04ShiftHeldWhileTwoKeysAreTyped() {
        let deck = bench()
        deck.down("leftShift", 1)
        deck.wait(0.08)
        deck.down("a", 2)
        deck.wait(0.05)
        deck.up(2)
        deck.wait(0.05)
        deck.tap("1")
        deck.wait(0.05)
        deck.up(1)
        XCTAssertEqual(deck.take(), "Shift_L↓ A↓ A↑ !↓ !↑ Shift_L↑")
        XCTAssertEqual(deck.state(.shift), .off)
    }

    /// I5. Shift and a letter land and lift in one event, whatever order
    /// UIKit gives them in: the modifier goes down first and comes up last.
    func testI05ShiftAndALetterInOneEventInEitherOrder() {
        for letterFirst in [true, false] {
            let deck = bench()
            let shift = (touch: 1, point: deck.middle("leftShift"))
            let letter = (touch: 2, point: deck.middle("a"))
            deck.input.landed(letterFirst ? [letter, shift] : [shift, letter])
            deck.wait(0.05)
            deck.input.lifted([1, 2])
            XCTAssertEqual(deck.take(), "Shift_L↓ A↓ A↑ Shift_L↑", "the letter first in the event: \(letterFirst)")
        }
    }

    /// I6. Three fingers, ⇧, the right ⌘ and 5, then the system takes all
    /// three: the keys come up, then the modifiers, and nothing is armed.
    /// The same for five fingers on letters, which a sixth would make the
    /// system cancel: every key comes up.
    func testI06AChordThatTheSystemTakesAndFiveFingersCancelled() {
        let deck = bench()
        deck.down("leftShift", 1)
        deck.wait(0.02)
        deck.down("rightCommand", 2)
        deck.wait(0.02)
        deck.down("5", 3)
        XCTAssertEqual(deck.take(), "Shift_L↓ Super_R↓ %↓")
        deck.input.cancelled([1, 2, 3])
        XCTAssertEqual(deck.take(), "%↑ Shift_L↑ Super_R↑")
        XCTAssertEqual(deck.session.modifierStates, [:], "a cancel arms nothing")

        deck.run(1)
        for (finger, name) in ["a", "s", "d", "f", "g"].enumerated() {
            deck.down(name, finger + 1)
            deck.wait(0.05)
        }
        XCTAssertEqual(deck.take(), "a↓ s↓ d↓ f↓ g↓")
        deck.input.cancelled([1, 2, 3, 4, 5])
        deck.run(2)
        XCTAssertEqual(deck.take(), "a↑ s↑ d↑ f↑ g↑", "every key comes up, and nothing repeats")
    }

    /// I7. A finger that slides off its letter, over other keys and off the
    /// keyboard sends nothing until it lifts, and then that letter's up. A
    /// finger that lands on no key (the far half of the gap above the
    /// trackpad) is nobody's.
    func testI07ASlideSendsNothingAndTheLiftEndsTheKeyItLandedOn() {
        let deck = bench()
        deck.down("g", 1)
        for x in stride(from: CGFloat(300), through: 600, by: 20) {
            deck.input.moved(1, to: CGPoint(x: x, y: 150))
        }
        deck.input.moved(1, to: CGPoint(x: 300, y: 350))
        XCTAssertEqual(deck.take(), "g↓")
        deck.up(1)
        XCTAssertEqual(deck.take(), "g↑")

        let gap = CGPoint(x: 400, y: DeckBench.duo.keys.maxY + RemoteDeckLayout.gap * 0.75)
        XCTAssertNil(DeckBench.duo.key(at: gap, in: deck.input.places))
        deck.input.landed([(touch: 2, point: gap)])
        deck.up(2)
        XCTAssertEqual(deck.take(), "", "nobody's")
        XCTAssertEqual(deck.haptics, [.key], "only the letter")
    }

    /// I8. A thumb that holds Shift drifts off it: Shift stays down.
    func testI08AThumbThatHoldsShiftDrifts() {
        let deck = bench()
        deck.down("leftShift", 1)
        deck.wait(0.05)
        deck.tap("q")
        deck.input.moved(1, to: CGPoint(x: 250, y: 180))
        deck.tap("w")
        deck.up(1)
        XCTAssertEqual(deck.take(), "Shift_L↓ Q↓ Q↑ W↓ W↑ Shift_L↑")
    }

    /// I9. A letter held: a repeat 0.4 seconds after the down and then every
    /// 0.1, and nothing after the lift. One haptic, none for a repeat.
    func testI09ALetterHeldRepeatsAndStopsAtTheLift() {
        let deck = bench()
        deck.down("x", 1)
        deck.run(0.75)
        XCTAssertEqual(deck.take(), "x↓ x↑ x↓ x↑ x↓ x↑ x↓ x↑ x↓", "the down and four repeats")
        deck.up(1)
        deck.run(2)
        XCTAssertEqual(deck.take(), "x↑")
        XCTAssertEqual(deck.haptics, [.key])
    }

    /// I10. Two thumbs on the space bar are one press, up with the last.
    func testI10TwoThumbsOnTheSpaceBar() {
        let deck = bench()
        deck.down("space", 1)
        deck.wait(0.05)
        deck.down("space", 2)
        deck.wait(0.05)
        deck.up(1)
        deck.wait(0.05)
        XCTAssertEqual(deck.take(), "0x20↓")
        deck.up(2)
        XCTAssertEqual(deck.take(), "0x20↑")
    }

    /// I11. A shortcut acts when its finger lifts inside it, ten points
    /// around the key included; slid further off, or taken by the system, it
    /// does nothing.
    func testI11AShortcutActsOnALiftInsideOnly() {
        let deck = bench()
        deck.down("quit", 1)
        XCTAssertEqual(deck.take(), "", "nothing on landing")
        deck.up(1)
        XCTAssertEqual(deck.take(), "Super_L↓ q↓ q↑ Super_L↑")

        let cell = deck.input.places[deck.index("quit")].cell
        deck.down("quit", 2)
        deck.input.moved(2, to: CGPoint(x: cell.maxX + 9, y: cell.midY))
        XCTAssertTrue(deck.look("quit").pressed, "nine points off: still inside")
        deck.up(2)
        XCTAssertEqual(deck.take(), "Super_L↓ q↓ q↑ Super_L↑")

        deck.down("quit", 3)
        deck.input.moved(3, to: CGPoint(x: cell.maxX + 11, y: cell.midY))
        XCTAssertFalse(deck.look("quit").pressed, "eleven points off: outside")
        deck.up(3)
        XCTAssertEqual(deck.take(), "", "slid off: taken back")

        deck.down("quit", 4)
        deck.input.moved(4, to: CGPoint(x: 300, y: 200))
        deck.input.moved(4, to: deck.middle("quit"))
        deck.up(4)
        XCTAssertEqual(deck.take(), "Super_L↓ q↓ q↑ Super_L↑", "slid back on before the lift")

        deck.down("quit", 5)
        deck.input.cancelled([5])
        XCTAssertEqual(deck.take(), "", "taken by the system: nothing")
    }

    /// I12. ⌘Z from the top row under a held Shift is Redo.
    func testI12UndoUnderAHeldShift() {
        let deck = bench()
        deck.down("leftShift", 1)
        deck.wait(0.05)
        deck.tap("undo")
        deck.up(1)
        XCTAssertEqual(deck.take(), "Shift_L↓ Super_L↓ Z↓ Z↑ Super_L↑ Shift_L↑")
    }

    /// I13. The row switch and Dictate act on the phone only. The page turns
    /// under a held Shift and a held F5: F5 comes up, its finger is nobody's,
    /// and Shift goes on.
    func testI13ThePageTurnsUnderAHeldShiftAndAHeldF5() {
        let deck = bench()
        deck.tap("dictate")
        XCTAssertEqual(deck.dictations, 1)
        deck.tap("rowSwitch")
        XCTAssertEqual(deck.input.model?.topRow, .function)
        XCTAssertTrue(deck.look("rowSwitch").highlighted, "lit while F1 to F12 show")
        XCTAssertEqual(deck.take(), "", "nothing for the host")
        deck.tap("f5")
        XCTAssertEqual(deck.take(), "F5↓ F5↑")
        deck.tap("rowSwitch")
        XCTAssertEqual(deck.input.keys[1].label, "Copy")
        XCTAssertFalse(deck.look("rowSwitch").highlighted)

        deck.tap("rowSwitch")
        deck.down("rightShift", 1)
        deck.wait(0.05)
        deck.down("f5", 2)
        XCTAssertEqual(deck.take(), "Shift_R↓ F5↓")
        deck.tap("rowSwitch")
        XCTAssertEqual(deck.take(), "F5↑", "F5's place is another key now")
        deck.up(2)
        XCTAssertEqual(deck.take(), "", "its finger is nobody's")
        deck.tap("e")
        deck.up(1)
        XCTAssertEqual(deck.take(), "E↓ E↑ Shift_R↑", "Shift went on")
    }

    /// I14. The row switch and F9 lift in one event, the switch first in it:
    /// F9 comes up as F9, although its place shows another key by then.
    func testI14TheRowSwitchAndF9LiftInOneEvent() {
        let deck = bench()
        deck.tap("rowSwitch")
        deck.down("rowSwitch", 1)
        deck.wait(0.02)
        deck.down("f9", 2)
        XCTAssertEqual(deck.take(), "F9↓")
        deck.input.lifted([1, 2])
        deck.run(1)
        XCTAssertEqual(deck.take(), "F9↑")
        XCTAssertEqual(deck.input.keys[9].label, "Mission Control", "the page turned")
        deck.run(2)
        XCTAssertEqual(deck.take(), "", "nothing repeats")
    }

    // MARK: Without a finger, and fn

    /// I15. VoiceOver's activations: a modifier is one tap, so a chord takes
    /// one activation at a time; a key is a press and a release. "Lock"
    /// locks from off and from an old arm.
    func testI15ActivationsAndLock() {
        let deck = bench()
        XCTAssertTrue(deck.input.activate(deck.index("leftShift")))
        XCTAssertTrue(deck.input.activate(deck.index("a")))
        XCTAssertEqual(deck.take(), "Shift_L↓ A↓ A↑ Shift_L↑", "a capital with two activations")
        XCTAssertTrue(deck.input.lock(deck.index("leftCommand")))
        XCTAssertEqual(deck.state(.command), .locked, "from off")
        XCTAssertEqual(deck.haptics.last, .modifierLocked)
        deck.wait(1)
        _ = deck.input.activate(deck.index("leftCommand"))
        XCTAssertEqual(deck.state(.command), .off)
        deck.wait(1)
        _ = deck.input.activate(deck.index("leftCommand"))
        deck.wait(5)
        _ = deck.input.lock(deck.index("leftCommand"))
        XCTAssertEqual(deck.state(.command), .locked, "from an old arm")
        XCTAssertFalse(deck.input.lock(deck.index("a")), "a letter has no lock")
        _ = deck.input.activate(deck.index("leftCommand"))
        _ = deck.take()
        XCTAssertTrue(deck.input.activate(deck.index("quit")))
        XCTAssertEqual(deck.take(), "Super_L↓ q↓ q↑ Super_L↑", "a shortcut's action")
        XCTAssertTrue(deck.input.activate(deck.index("dictate")))
        XCTAssertEqual(deck.dictations, 1)
    }

    /// I15, "Lock" while text is still being typed (review finding,
    /// 2026-12-16). A tap then waits behind the text and cannot be read
    /// back, and three of them, run later, lock and let go again: a lone
    /// press of the Windows key on a PC. So nothing is sent and nothing
    /// locks, there is no lock haptic, and the action says it failed. Once
    /// the text is typed, "Lock" locks. The key bar's "Lock" is the same
    /// call of the session, shown here with a Mac's Command.
    func testI15LockWhileTextIsBeingTypedSendsNothing() {
        let deck = bench(pc: true)
        XCTAssertEqual(deck.session.typeText(String(repeating: "x", count: 300)), .typed)
        XCTAssertGreaterThan(deck.session.pendingTextCount, 0)
        let haptics = deck.haptics.count
        XCTAssertFalse(deck.input.lock(deck.index("windows")), "the action fails while text is typed")
        XCTAssertEqual(deck.haptics.count, haptics, "no lock haptic")
        deck.run(2)
        XCTAssertEqual(deck.session.pendingTextCount, 0)
        let line = deck.take()
        XCTAssertEqual(deck.typedCount(line), 300)
        XCTAssertFalse(line.contains("Super"), "no lone press of the Windows key: \(line)")
        XCTAssertEqual(deck.state(.windows), .off)
        XCTAssertTrue(deck.input.lock(deck.index("windows")), "after the text")
        XCTAssertEqual(deck.take(), "Super_L↓")
        XCTAssertEqual(deck.state(.windows), .locked)
        XCTAssertEqual(deck.haptics.last, .modifierLocked)

        let mac = bench()
        mac.session.typeText(String(repeating: "x", count: 300))
        XCTAssertFalse(mac.session.lockModifier(.command), "the key bar's Lock")
        mac.run(2)
        XCTAssertFalse(mac.take().contains("Super"))
        XCTAssertEqual(mac.state(.command), .off)
        XCTAssertTrue(mac.session.lockModifier(.command))
        XCTAssertEqual(mac.take(), "Super_L↓")

        // Locked already, and text on its way: there is nothing to do, and
        // the answer is that it is locked.
        mac.session.typeText(String(repeating: "x", count: 300))
        _ = mac.take()
        XCTAssertGreaterThan(mac.session.pendingTextCount, 0)
        XCTAssertTrue(mac.session.lockModifier(.command), "it is locked")
        XCTAssertEqual(mac.take(), "", "and nothing was sent for it")
        mac.run(2)
        XCTAssertEqual(mac.state(.command), .locked)
    }

    /// I15, typing while text is still being typed (review finding,
    /// 2026-12-16). A tap that turns a locked modifier off then waits behind
    /// the text, so until the text is typed the session still shows the
    /// modifier on. A key pressed after that tap is typing all the same: it
    /// reaches the host without the modifier, and a ⌘ or ⌥ brushed 0.1
    /// seconds later is a miss. With fn going off, 5 is a 5 and not F5, and
    /// what follows is q and not ⌘Q; with ⌘ going off, a is an a.
    func testI15AKeyTypedBehindTextIsTypingWhateverTheModifiersSay() {
        let cases = [(on: "fn", modifier: RemoteModifier.function, key: "5", brushed: "leftCommand"),
                     (on: "leftCommand", modifier: .command, key: "a", brushed: "leftOption")]
        for (on, modifier, key, brushed) in cases {
            let deck = bench()
            XCTAssertTrue(deck.session.lockModifier(modifier))
            deck.run(1)
            XCTAssertEqual(deck.session.typeText(String(repeating: "x", count: 400)), .typed)
            deck.tap(on)
            XCTAssertEqual(deck.state(modifier), .locked, "the tap waits behind the text")
            _ = deck.take()
            deck.wait(0.1)
            deck.tap(key)
            deck.wait(0.1)
            deck.tap(brushed)
            deck.wait(0.1)
            deck.tap("q")
            XCTAssertGreaterThan(deck.session.pendingTextCount, 0, "the text was still being typed")
            deck.run(3)
            XCTAssertEqual(deck.session.pendingTextCount, 0)
            let line = deck.take()
            XCTAssertTrue(line.hasSuffix("\(key)↓ \(key)↑ q↓ q↑"), "\(on) off, \(key), \(brushed) brushed, q: \(line.suffix(80))")
            XCTAssertEqual(deck.session.modifierStates, [:], "nothing was armed")
        }
    }

    /// I16. fn held: the layer, its legends and the top row at once; what
    /// the keys it changes send; back when it lifts. fn lifting before the
    /// key it changed; fn tapped; fn with an armed ⌘ and a held ⇧; a
    /// hardware key with fn's number.
    func testI16FnHeldTappedAndLetGoOfFirst() {
        let held = bench()
        held.down("fn", 1)
        XCTAssertEqual(held.input.keys[1].label, "F1", "the top row at once")
        XCTAssertEqual(held.look("left").label, "Home")
        XCTAssertEqual(held.look("left").face, .text("home"))
        XCTAssertEqual(held.look("delete").label, "Forward Delete")
        XCTAssertTrue(held.look("fn").highlighted, "fn shows that it is on")
        for name in ["left", "right", "up", "down", "delete", "1", "0", "minus", "equals", "f5", "e"] {
            held.tap(name)
            held.wait(0.1)
        }
        XCTAssertEqual(held.take(), """
            Home↓ Home↑ End↓ End↑ PageUp↓ PageUp↑ PageDown↓ PageDown↑ Delete↓ Delete↑ \
            F1↓ F1↑ F10↓ F10↑ F11↓ F11↑ F12↓ F12↑ F5↓ F5↑ e↓ e↑
            """)
        held.up(1)
        XCTAssertEqual(held.input.keys[1].label, "Copy", "the shortcuts are back")
        XCTAssertEqual(held.state(.function), .off, "used: not sticky")
        XCTAssertEqual(held.look("left").label, "Left Arrow")
        held.tap("left")
        XCTAssertEqual(held.take(), "Left↓ Left↑")

        let first = bench()
        first.down("fn", 1)
        first.run(0.35)
        first.down("left", 2)
        first.run(0.45)
        first.up(1)
        first.run(0.1)
        XCTAssertEqual(first.take(), "Home↓ Home↑ Home↓ Home↑ Home↓", "Home goes on as Home")
        first.up(2)
        XCTAssertEqual(first.take(), "Home↑")
        XCTAssertEqual(first.session.modifierStates, [:])

        let tapped = bench()
        tapped.tap("fn")
        XCTAssertEqual(tapped.state(.function), .armed)
        XCTAssertEqual(tapped.input.keys[3].label, "F3", "F1 to F12 show")
        tapped.tap("f3")
        XCTAssertEqual(tapped.take(), "F3↓ F3↑")
        XCTAssertEqual(tapped.input.keys[3].label, "Cut", "the shortcuts are back")

        let both = bench()
        both.tap("leftCommand")
        both.wait(1)
        both.down("fn", 1)
        both.run(0.35)
        XCTAssertEqual(both.state(.command), .armed, "fn uses nothing up")
        both.tap("left")
        XCTAssertEqual(both.take(), "Super_L↓ Home↓ Home↑ Super_L↑")
        both.down("rightShift", 2)
        both.wait(0.05)
        both.tap("right")
        both.input.lifted([1, 2])
        XCTAssertEqual(both.take(), "Shift_R↓ End↓ End↑ Shift_R↑", "a selection to the end of the line")

        let hardware = bench()
        hardware.session.keyDown(RemoteKeyPress(source: .hardware, usage: RemoteKeyPress.functionKeyUsage))
        hardware.tap("left")
        XCTAssertEqual(hardware.take(), "Left↓ Left↑", "a hardware key with fn's number is not fn")
        XCTAssertEqual(hardware.look("left").label, "Left Arrow")
    }

    // MARK: The rest of the modifiers

    /// I17. ⌘ lands; the pointer moves; a click on the trackpad, one on the
    /// canvas and a wheel step all go under one hold of ⌘, which a move alone
    /// does not bring down. An armed ⌘ wraps one click from the trackpad.
    func testI17ClicksAndTheWheelUnderADrawnCommand() {
        let deck = bench()
        let point = CGPoint(x: 100, y: 200)
        deck.down("leftCommand", 1)
        deck.wait(0.1)
        deck.session.sendPointer(.move, at: point, from: .deckTrackpad)
        XCTAssertEqual(deck.take(), "P[]@100,200", "a move is no reason yet")
        deck.session.sendPointer(.leftDown, at: point, from: .deckTrackpad)
        deck.session.sendPointer(.leftUp, at: point, from: .deckTrackpad)
        deck.session.sendTap(at: point)
        deck.session.sendPointer(.scroll(.down), at: point, from: .deckTrackpad)
        deck.up(1)
        XCTAssertEqual(deck.take(), """
            Super_L↓ P[L]@100,200 P[]@100,200 P[]@100,200 P[L]@100,200 P[]@100,200 S(0,1)@100,200 Super_L↑
            """)
        XCTAssertEqual(deck.state(.command), .off, "a click made it a hold")

        let armed = bench()
        armed.tap("rightCommand")
        let corner = CGPoint(x: 5, y: 6)
        armed.session.sendPointer(.leftDown, at: corner, from: .deckTrackpad)
        armed.session.sendPointer(.leftUp, at: corner, from: .deckTrackpad)
        XCTAssertEqual(armed.take(), "Super_L↓ P[L]@5,6 P[]@5,6 Super_L↑")
    }

    /// I18. A drawn ⌘ that is held while it is locked: one keysym with two
    /// owners, still locked afterwards.
    func testI18ACommandHeldWhileItIsLocked() {
        let deck = bench()
        deck.tap("leftCommand")
        deck.wait(0.1)
        deck.tap("leftCommand")
        XCTAssertEqual(deck.state(.command), .locked)
        XCTAssertTrue(deck.look("leftCommand").locked)
        _ = deck.take()
        deck.down("leftCommand", 1)
        deck.run(0.4)
        deck.tap("c")
        deck.up(1)
        XCTAssertEqual(deck.take(), "c↓ c↑")
        XCTAssertEqual(deck.state(.command), .locked)
    }

    /// I19. "⌘ sends Ctrl": ⌃ and the left ⌘ hold one keysym between them;
    /// the right ⌘ is the right Control; a lone tap of win opens no Start
    /// menu, and E after it arrives under Super.
    func testI19AHostWhereCommandSendsControl() {
        let deck = bench(pc: true)
        deck.down("control", 1)
        deck.run(0.35)
        deck.down("leftCommand", 2)
        deck.run(0.35)
        deck.up(1)
        XCTAssertEqual(deck.take(), "Control_L↓", "⌘ still holds it")
        deck.up(2)
        XCTAssertEqual(deck.take(), "Control_L↑")
        deck.down("rightCommand", 1)
        deck.wait(0.05)
        deck.tap("c")
        deck.up(1)
        XCTAssertEqual(deck.take(), "Control_R↓ c↓ c↑ Control_R↑")
        deck.wait(1)
        deck.tap("windows")
        XCTAssertEqual(deck.take(), "", "a lone tap opens no Start menu")
        XCTAssertTrue(deck.look("windows").highlighted)
        deck.tap("e")
        XCTAssertEqual(deck.take(), "Super_L↓ e↓ e↑ Super_L↑")
        XCTAssertEqual(deck.look("leftCommand").label, "Left Command, sends Control")
    }

    // MARK: Folds and two surfaces

    /// I20. A fold keeps a locked modifier and text that is still being
    /// typed. An unfold that brings the keyboard back keeps the lock, also
    /// one that waits behind text, and so does the fold after it, where the
    /// deck shows it.
    func testI20ALockAndPendingTextThroughAFoldAndBack() {
        let deck = bench()
        deck.tap("leftShift")
        deck.wait(0.1)
        deck.tap("leftShift")
        _ = deck.take()
        deck.session.typeText(String(repeating: "x", count: 40))
        deck.fold()
        XCTAssertEqual(deck.state(.shift), .locked)
        XCTAssertGreaterThan(deck.session.pendingTextCount, 0, "the text goes on")
        deck.run(2)
        XCTAssertEqual(deck.typedCount(deck.take()), 40)

        let behind = bench()
        behind.session.typeText(String(repeating: "x", count: 400))
        behind.tap("leftCommand")
        behind.wait(0.1)
        behind.tap("leftCommand")
        behind.unfold(keyboardComesBack: true)
        behind.run(2)
        let log = behind.take()
        XCTAssertEqual(behind.typedCount(log), 400, "the whole text")
        XCTAssertTrue(log.hasSuffix("Super_L↓"), "then the lock")
        XCTAssertEqual(behind.state(.command), .locked, "for the key bar to show")
        behind.fold()
        XCTAssertEqual(behind.take(), "", "nothing sent")
        XCTAssertEqual(behind.state(.command), .locked, "for the deck to show")
        XCTAssertTrue(behind.look("leftCommand").locked, "and it does")
        behind.tap("c")
        XCTAssertEqual(behind.take(), "c↓ c↑", "under the lock")
    }

    /// I21. Two trackpads, the deck's and the canvas's, drag and tap at once
    /// under a held ⌥: no button is left down, and ⌥ comes up last. The
    /// session knows which surface moved the pointer last.
    func testI21TwoTrackpadsThatDragAndTapAtOnce() {
        let deck = bench()
        deck.session.sendPointer(.move, at: CGPoint(x: 9, y: 9), from: .deckTrackpad)
        XCTAssertTrue(deck.session.pointerMovedByTrackpad)
        deck.session.sendTap(at: CGPoint(x: 50, y: 50))
        XCTAssertFalse(deck.session.pointerMovedByTrackpad)

        var below = VNCTrackpadModel(framebufferSize: DeckBench.framebuffer)
        var canvas = VNCTrackpadModel(framebufferSize: DeckBench.framebuffer)
        var time = 0.0
        func touchBelow(_ touches: [Int: CGPoint]) {
            time += 0.02
            let events = below.update(touches: touches, at: time, cursor: deck.session.cursorPosition)
            for event in events { deck.session.sendPointer(event.action, at: event.point, from: .deckTrackpad) }
        }
        func touchCanvas(_ touches: [Int: CGPoint]) {
            time += 0.02
            let events = canvas.update(touches: touches, at: time, cursor: deck.session.cursorPosition)
            for event in events { deck.session.sendPointer(event.action, at: event.point, from: .canvas) }
        }
        _ = deck.take()
        deck.down("leftOption", 7)
        deck.wait(0.05)
        touchBelow([1: CGPoint(x: 50, y: 50)])
        touchBelow([:])
        touchBelow([1: CGPoint(x: 50, y: 50)])
        for x in stride(from: CGFloat(55), through: 120, by: 5) {
            touchBelow([1: CGPoint(x: x, y: 50)])
        }
        XCTAssertTrue(deck.backend.text.contains("P[L]"), "the trackpad drags")
        touchCanvas([2: CGPoint(x: 300, y: 300)])
        touchCanvas([:])
        for x in stride(from: CGFloat(125), through: 160, by: 5) {
            touchBelow([1: CGPoint(x: x, y: 50)])
        }
        touchBelow([:])
        deck.up(7)
        XCTAssertEqual(deck.backend.events.last, .key(RemoteKeysym(rawValue: 0xFFE9), down: false), "⌥ comes up last")
        let end = DeckBench.downAfter(deck.all)
        XCTAssertTrue(end.buttons.isEmpty, "no button")
        XCTAssertTrue(end.down.isEmpty, "no key")
    }

    /// I21, the end of the trackpad's lead (review finding, 2026-12-16). The
    /// trackpad below the fold moved the pointer last, and then the app
    /// unfolds, or folds again: the fold's handler lets go of what touches
    /// hold, and of that lead with it. Flat, in Touch mode and zoomed, a
    /// move that the host or the cursor bridge reports is then not followed,
    /// as before the pose.
    func testI21AFoldOrAnUnfoldEndsTheTrackpadsLead() {
        let deck = bench()
        func followsAMoveInTouchMode() -> Bool {
            VNCPointerFollow.follows(.pointerMoved, zoomed: true, controlEnabled: true, touchMode: true,
                                     keyboardUp: false, userMovingCanvas: false,
                                     movedByTrackpad: deck.session.pointerMovedByTrackpad)
        }
        deck.session.sendPointer(.move, at: CGPoint(x: 9, y: 9), from: .deckTrackpad)
        XCTAssertTrue(followsAMoveInTouchMode(), "in the pose the trackpad leads")
        deck.unfold()
        XCTAssertFalse(deck.session.pointerMovedByTrackpad, "the unfold ends it")
        XCTAssertFalse(followsAMoveInTouchMode(), "flat in Touch mode, as before the pose")

        deck.fold()
        deck.session.sendPointer(.move, at: CGPoint(x: 19, y: 19), from: .deckTrackpad)
        XCTAssertTrue(deck.session.pointerMovedByTrackpad)
        deck.fold()
        XCTAssertFalse(deck.session.pointerMovedByTrackpad, "any change of the screen's shape ends it")

        // "Back to Sessions" in the pose: the session goes on without a
        // screen, and the next screen may open flat, with no fold to report.
        deck.session.sendPointer(.move, at: CGPoint(x: 29, y: 29), from: .deckTrackpad)
        XCTAssertTrue(deck.session.pointerMovedByTrackpad)
        deck.session.releaseAllInput()
        XCTAssertFalse(deck.session.pointerMovedByTrackpad, "leaving the screen ends it")
    }

    // MARK: Random hands

    /// I22. 500 rounds of random hands, seeded: five fingers, clicks, page
    /// turns, folds and unfolds with and without the keyboard coming back,
    /// Control off and on, text being typed, hardware keys, the pointer mode
    /// switched, and everything released with the deck live. At the end of
    /// each round nothing is down, nothing went down or came up twice, and
    /// nothing repeats; after an unfold with no keyboard no modifier is on;
    /// and along the way every modifier and letter the deck shows as held is
    /// down on the host. That is compared after every step of every round,
    /// as the hands move (a modifier once its finger has been there for the
    /// hold threshold), together with the other way round for letters: every
    /// letter down on the host is drawn as pressed or held on the hardware
    /// keyboard. And in one round of four, once more after 0.31 seconds more
    /// in which every modifier still waiting becomes a hold. A failing round
    /// prints its last steps.
    func testI22FiveHundredRoundsOfRandomHands() async {
        var generator = DeckBench.SplitMix(state: 20_261_213)
        var events = 0
        var compared = 0
        var everyStep = 0
        var failures = 0
        for round in 0..<500 {
            let deck = DeckBench(pc: round % 2 == 1, topRow: round % 3 == 0 ? .function : .shortcuts)
            var fingers = RandomHand(deck: deck)
            for _ in 0..<60 {
                fingers.step(&generator, round: round)
                deck.run(.random(in: 0...0.12, using: &generator))
                if deck.session.pendingTextCount == 0 {
                    everyStep += 1
                    let wrong = fingers.shownAgainstHost()
                    if !wrong.isEmpty {
                        failures += 1
                        XCTFail("round \(round): what the deck shows and what the host has down differ: \(wrong)\n"
                            + fingers.steps.suffix(10).joined(separator: "\n"))
                    }
                }
                if round % 4 == 0 {
                    // Once a hold is a hold, what the deck shows as held is down.
                    deck.run(0.31)
                    if deck.session.pendingTextCount == 0 {
                        compared += 1
                        let wrong = deck.shownButNotHeld()
                        if !wrong.isEmpty {
                            failures += 1
                            XCTFail("round \(round): the deck shows \(wrong) as held and the host has them up\n"
                                + fingers.steps.suffix(10).joined(separator: "\n"))
                        }
                    }
                }
                fingers.noteSent()
            }
            failures += fingers.finish(round: round)
            events += deck.all.count
            deck.close()
            await Task.yield()
            if failures > 3 { break }
        }
        XCTAssertGreaterThan(compared, 1_000, "the comparisons ran")
        XCTAssertGreaterThan(everyStep, 20_000, "the comparisons at every step ran")
        print("I22: 500 rounds, \(events) events, \(everyStep) comparisons at every step "
            + "and \(compared) after a hold of what the deck shows as held")
    }

    // MARK: Everything let go of with the deck live

    /// I23. ⇧, fn and A held; then the pointer mode is switched, or
    /// `releaseAllInput()` runs while the deck stays live (the app was
    /// inactive for a moment). The ups; nothing is shown as held; Left is
    /// called Left and the top row is back; the old fingers send nothing and
    /// arm nothing; a finger that lands again works. The same for Control
    /// switched off and a dropped connection that comes back.
    func testI23EverythingLetGoOfWhileTheDeckStaysLive() {
        for pointerMode in [true, false] {
            let deck = bench()
            deck.down("leftShift", 1)
            deck.run(0.4)
            deck.down("fn", 2)
            deck.down("a", 3)
            deck.run(0.35)
            XCTAssertEqual(deck.take(), "Shift_L↓ A↓")
            if pointerMode {
                var saved = deck.session.server
                saved.vncPointerMode = saved.effectiveVNCPointerMode == .touch ? .trackpad : .touch
                deck.session.adoptInputSettings(from: saved)
            } else {
                deck.session.releaseAllInput()
            }
            XCTAssertEqual(deck.take(), "A↑ Shift_L↑", "pointer mode: \(pointerMode)")
            deck.sync()
            XCTAssertFalse(deck.look("leftShift").pressed || deck.look("leftShift").highlighted, "nothing held")
            XCTAssertFalse(deck.look("a").pressed)
            XCTAssertEqual(deck.look("left").label, "Left Arrow", "fn is over")
            XCTAssertEqual(deck.input.keys[1].label, "Copy", "for the top row too")
            deck.tap("b")
            deck.input.lifted([1, 2, 3])
            deck.run(1)
            XCTAssertEqual(deck.take(), "b↓ b↑", "the old fingers are nobody's")
            XCTAssertEqual(deck.session.modifierStates, [:], "and arm nothing")
            deck.down("leftShift", 1)
            deck.wait(0.1)
            deck.tap("a")
            deck.up(1)
            XCTAssertEqual(deck.take(), "Shift_L↓ A↓ A↑ Shift_L↑", "a finger that lands again works")
        }

        let control = bench()
        control.down("control", 1)
        control.run(0.35)
        control.down("leftOption", 2)
        _ = control.take()
        control.session.setControlEnabled(false)
        control.sync()
        XCTAssertEqual(control.take(), "Control_L↑", "only what was sent")
        control.run(1)
        control.input.lifted([1, 2])
        control.tap("a")
        XCTAssertEqual(control.take(), "", "and nothing more")
        XCTAssertEqual(control.session.modifierStates, [:])

        let dropped = bench()
        dropped.down("a", 1)
        dropped.down("leftShift", 2)
        _ = dropped.take()
        dropped.backend.emit(.disconnected(RemoteBackendError(.connection, message: "gone")))
        XCTAssertEqual(dropped.session.state, .reconnecting, "the quiet retry")
        dropped.sync()
        dropped.run(1)
        dropped.backend.comeUp(size: DeckBench.framebuffer)
        dropped.sync()
        dropped.run(1)
        dropped.input.lifted([1, 2])
        XCTAssertEqual(dropped.take(), "", "a new connection hears nothing of the old fingers")
        dropped.tap("b")
        XCTAssertEqual(dropped.take(), "b↓ b↑")
    }

    /// I24. fn and a place of the top row land in one event, in either order:
    /// the place showing "Cut" is F3 for the other finger, and fn is off
    /// again afterwards. Two haptics, one per key.
    func testI24FnAndAPlaceOfTheTopRowInOneEvent() {
        for fnFirst in [true, false] {
            let deck = bench()
            let fn = (touch: 1, point: deck.middle("fn"))
            let cut = (touch: 2, point: deck.middle("cut"))
            deck.input.landed(fnFirst ? [fn, cut] : [cut, fn])
            deck.wait(0.05)
            deck.input.lifted([1, 2])
            deck.run(1)
            XCTAssertEqual(deck.take(), "F3↓ F3↑", "fn first in the event: \(fnFirst)")
            XCTAssertEqual(deck.state(.function), .off, "used: not sticky")
            XCTAssertEqual(deck.haptics.count, 2)
            XCTAssertEqual(deck.input.keys[3].label, "Cut")
        }
    }
}

/// One step after another of a random hand on a deck (I22).
@MainActor
private struct RandomHand {
    let deck: DeckBench
    private(set) var steps: [String] = []
    private var down: [Int] = []
    private var dragging = false
    private var hardware: Set<Int> = []
    /// Each finger that is down: the cap it landed on, when, and the
    /// session's count of releases then. A finger that landed before the
    /// session let go of everything is nobody's (`RemoteDeckInput.model`).
    private var landings: [Int: (key: Int, at: TimeInterval, releases: Int)] = [:]

    init(deck: DeckBench) {
        self.deck = deck
    }

    private mutating func takeFinger(_ generator: inout DeckBench.SplitMix) -> Int? {
        guard !down.isEmpty else { return nil }
        let finger = down.remove(at: Int.random(in: 0..<down.count, using: &generator))
        landings[finger] = nil
        return finger
    }

    mutating func step(_ generator: inout DeckBench.SplitMix, round: Int) {
        let session = deck.session
        switch Int.random(in: 0..<26, using: &generator) {
        case 0..<7:
            let finger = Int.random(in: 1...5, using: &generator)
            let x = CGFloat.random(in: 0..<669, using: &generator)
            let y = CGFloat.random(in: 0..<300, using: &generator)
            guard !down.contains(finger) else { return }
            down = (down + [finger]).sorted()
            let index = DeckBench.duo.key(at: CGPoint(x: x, y: y), in: deck.input.places)
            let key = index.map { deck.input.keys[$0].label }
            deck.input.landed([(touch: finger, point: CGPoint(x: x, y: y))])
            if let index {
                landings[finger] = (index, deck.clock.now, session.drawnKeyReleases)
            }
            steps.append("\(finger) lands on \(key ?? "no key")")
        case 7..<13:
            if let finger = takeFinger(&generator) {
                deck.input.lifted([finger])
                steps.append("\(finger) lifts")
            }
        case 13:
            if let finger = takeFinger(&generator) {
                deck.input.cancelled([finger])
                steps.append("\(finger) is cancelled")
            }
        case 14:
            if let finger = down.first {
                deck.input.moved(finger, to: CGPoint(x: .random(in: 0..<669, using: &generator), y: 100))
            }
        case 15:
            dragging.toggle()
            session.sendPointer(dragging ? .leftDown : .leftUp, at: CGPoint(x: 1, y: 1), from: .deckTrackpad)
            steps.append("button \(dragging ? "down" : "up")")
        case 16:
            session.releaseTouchInput()
            dragging = false
            let deckToo = Bool.random(using: &generator)
            if deckToo { deck.input.letGo() } else { deck.sync() }
            steps.append("releaseTouchInput, then \(deckToo ? "the deck leaves its window" : "SwiftUI updates the deck")")
        case 17:
            let page = deck.input.model?.topRow
            deck.input.model?.topRow = page == .function ? .shortcuts : .function
            steps.append("the page turns")
        case 18:
            session.setControlEnabled(false)
            deck.sync()
            session.setControlEnabled(true)
            deck.sync()
            hardware = []
            dragging = false
            steps.append("Control off and on")
        case 20:
            session.typeText(String(repeating: "x", count: .random(in: 1...60, using: &generator)))
            steps.append("text")
        case 21:
            let usage = [0x04, 0x50, 0xE1, 0xE3].randomElement(using: &generator) ?? 0x04
            guard hardware.insert(usage).inserted else { return }
            session.keyDown(Self.hardwarePress(usage))
            steps.append("hardware key \(usage) down")
        case 22:
            if let usage = hardware.sorted().randomElement(using: &generator) {
                hardware.remove(usage)
                session.keyUp(hardwareKeyID(usage))
                steps.append("hardware key \(usage) up")
            }
        case 23:
            var saved = session.server
            saved.vncPointerMode = saved.effectiveVNCPointerMode == .touch ? .trackpad : .touch
            session.adoptInputSettings(from: saved)
            hardware = []
            dragging = false
            deck.sync()
            steps.append("the pointer mode is switched")
        case 24:
            session.releaseAllInput()
            hardware = []
            dragging = false
            deck.sync()
            steps.append("everything is let go of, the deck stays live")
        case 25:
            let comesBack = Bool.random(using: &generator)
            deck.unfold(keyboardComesBack: comesBack)
            down = []
            landings = [:]
            dragging = false
            deck.run(0.3)
            if !comesBack, hardware.isEmpty, !session.modifierStates.isEmpty {
                XCTFail("round \(round): \(session.modifierStates) on with nothing to show it\n"
                    + steps.suffix(10).joined(separator: "\n"))
            }
            deck.fold()
            steps.append("an unfold, the keyboard comes back: \(comesBack), and a fold")
        default:
            deck.run(.random(in: 0...0.6, using: &generator))
            steps.append("a pause")
        }
    }

    /// What the deck draws as pressed against what the host has down, as
    /// the hands are now, with no text being typed. Every letter drawn as
    /// pressed is down, and every modifier drawn as pressed once a finger
    /// that is still its own has been on it for the hold threshold (before
    /// that its down may wait); fn sends nothing. The other way round, for
    /// letters: every letter down on the host is drawn as pressed, or is the
    /// A of the hardware keyboard. A modifier can be down for owners the
    /// deck does not draw as pressed (a lock, an armed modifier that a held
    /// key or a click is using, a hardware key), so that way is the end of
    /// round's to check. The names that differ.
    func shownAgainstHost() -> [String] {
        let onHost = DeckBench.downAfter(deck.all).down
        let caps = Array(MonitorDeckCaps.rows(pc: deck.input.model?.pc ?? false, functionPage: false).joined())
        let now = deck.clock.now
        let releases = deck.session.drawnKeyReleases
        var wrong: [String] = []
        var letters: Set<UInt32> = hardware.contains(0x04) ? [0x61] : []
        for (index, key) in deck.input.keys.enumerated() where deck.input.look(of: index).pressed {
            let name = DeckBench.name(of: key)
            switch key.action {
            case .modifier(let usage, _):
                let held = landings.values.contains {
                    $0.key == index && $0.releases == releases && now - $0.at >= RemoteDrawnModifiers.holdThreshold + 1e-6
                }
                guard held, usage != RemoteKeyPress.functionKeyUsage,
                      let cap = caps.first(where: { $0.id == "key.\(name)" }) else { continue }
                if !cap.sends.allSatisfy(onHost.contains) { wrong.append("\(name) is drawn as held and is up") }
            case .key(let usage) where (0x04...0x1D).contains(usage):
                let small = UInt32(0x61 + usage - 4)
                letters.insert(small)
                if !onHost.contains(small), !onHost.contains(small - 0x20) {
                    wrong.append("\(name) is drawn as pressed and is up")
                }
            default:
                continue
            }
        }
        for keysym in onHost.sorted() {
            let small: UInt32
            switch keysym {
            case 0x61...0x7A: small = keysym
            case 0x41...0x5A: small = keysym + 0x20
            default: continue
            }
            if !letters.contains(small) {
                wrong.append("\(String(UnicodeScalar(UInt8(small)))) is down and drawn as up")
            }
        }
        return wrong
    }

    /// What was sent goes behind the step that sent it.
    mutating func noteSent() {
        guard !steps.isEmpty else { return }
        steps[steps.count - 1] += "   [\(deck.take())]"
    }

    /// Every finger lifts, the drag ends, the hardware keys come up, and
    /// what is still sticky is let go of as the user does it, by tapping it
    /// off. Then nothing is down, nothing went down or up twice, and nothing
    /// repeats. The number of failures.
    mutating func finish(round: Int) -> Int {
        let session = deck.session
        var failures = 0
        deck.input.lifted(Set(down))
        session.sendPointer(.leftUp, at: .zero, from: .deckTrackpad)
        for usage in hardware.sorted() {
            session.keyUp(hardwareKeyID(usage))
        }
        deck.run(1)
        for modifier in RemoteModifier.allCases {
            for _ in 0..<4 where deck.state(modifier) != .off {
                session.tapModifier(modifier)
                deck.run(1)
            }
        }
        let log = deck.all
        let end = DeckBench.downAfter(log)
        let story = steps.suffix(14).joined(separator: "\n")
        if !end.down.isEmpty || !end.buttons.isEmpty {
            failures += 1
            let names = end.down.sorted().map { String($0, radix: 16) }
            XCTFail("round \(round): \(names) and buttons \(end.buttons.rawValue) left down\n\(story)")
        }
        if !end.clean {
            failures += 1
            XCTFail("round \(round): a key went down twice or came up twice\n\(story)")
        }
        deck.run(3)
        if deck.all.count != log.count {
            failures += 1
            XCTFail("round \(round): something repeats with no finger down\n\(story)")
        }
        return failures
    }

    private static func hardwarePress(_ usage: Int) -> RemoteKeyPress {
        switch usage {
        case 0x04: return hardwareKey(usage, "a", "a")
        case 0xE1: return hardwareKey(usage, "", "", .shift)
        case 0xE3: return hardwareKey(usage, "", "", .command)
        default: return hardwareKey(usage)
        }
    }
}

/// A drawn keyboard's input on a real session, a real engine and the app's
/// recording backend, with a clock set by hand. Optionally the input of a
/// real `RemoteDeckView`. What the app does around the deck (the page the
/// row switch turns, the model SwiftUI hands it, a fold) is done here in
/// its words.
@MainActor
final class DeckBench {
    let clock = TestInputClock()
    let factory = RecordingBackendFactory()
    let session: VNCMonitorSession
    let input: RemoteDeckInput
    /// The view whose input this is, if any.
    let view: RemoteDeckView?
    private(set) var haptics: [RemoteDeckInput.Haptic] = []
    private(set) var dictations = 0
    private var taken: [RecordingBackend.Event] = []

    static let framebuffer = CGSize(width: 2560, height: 1600)
    /// The iPhone Duo's pane in the laptop pose (design, section 3.2).
    static let duo = RemoteDeckLayout(pane: CGSize(width: 669, height: 455.5), insets: RemoteDeckInsets(bottom: 34))!

    init(pc: Bool = false, topRow: RemoteDeckTopRow = .shortcuts, view: RemoteDeckView? = nil) {
        var server = Server(name: "deck", host: "example.invalid", port: 5900, username: "u",
                            kind: .vncMonitor, vncAuthMethod: .ard)
        server.vncCommandSendsControl = pc
        clock.now = 100
        let factory = factory
        session = VNCMonitorSession(server: server, passwords: PasswordStore(secrets: InMemorySecretStore()),
                                    makeConnection: { factory.make($0) }, inputClock: clock.clock)
        session.connect()
        factory.latest.comeUp(size: Self.framebuffer)
        session.setControlEnabled(true)
        self.view = view
        if let view {
            input = view.input
            view.attach(to: session)
        } else {
            input = RemoteDeckInput()
            input.session = session
        }
        input.onHaptic = { [unowned self] in self.haptics.append($0) }
        input.onDictate = { [unowned self] in self.dictations += 1 }
        input.onSwitchRow = { [unowned self] in
            guard let page = self.input.model?.topRow else { return }
            self.input.model?.topRow = page == .shortcuts ? .function : .shortcuts
        }
        // With the session's own count of releases, as the screen hands it
        // over: a connection that opened has counted one already.
        show(RemoteDeckInput.Model(layout: Self.duo, pc: pc, live: true, topRow: topRow,
                                   releases: session.drawnKeyReleases))
        _ = factory.latest.take()
    }

    /// Ends every sleep the session still waits in.
    func close() {
        clock.cancelSleeps()
    }

    private func show(_ model: RemoteDeckInput.Model) {
        if let view {
            view.show(model, framebufferSize: session.framebufferSize)
        } else {
            input.model = model
        }
    }

    var backend: RecordingBackend { factory.latest }
    /// Everything sent since the bench was made, whatever was taken.
    var all: [RecordingBackend.Event] { taken + backend.events }

    /// What was sent since the last call, as one line.
    func take() -> String {
        taken += backend.events
        return backend.take()
    }

    /// Time passes and nothing runs: the main thread is busy.
    func wait(_ seconds: TimeInterval) {
        clock.now += seconds
    }

    /// Time passes as the session's own wake-ups would let it, in small steps.
    func run(_ seconds: TimeInterval) {
        let end = clock.now + seconds
        while clock.now + 0.01 < end {
            clock.now += 0.01
            session.advanceKeyboard()
        }
        clock.now = end
        session.advanceKeyboard()
    }

    /// The name of a key: the last part of its identifier.
    static func name(of key: RemoteDeckKey) -> String {
        String(key.id.split(separator: ".").last ?? "")
    }

    func index(_ name: String) -> Int {
        guard let index = input.keys.firstIndex(where: { Self.name(of: $0) == name }) else {
            XCTFail("no key \(name) on this page")
            return 0
        }
        return index
    }

    func middle(_ name: String) -> CGPoint {
        let cap = input.places[index(name)].cap
        return CGPoint(x: cap.midX, y: cap.midY)
    }

    func down(_ name: String, _ finger: Int) {
        input.landed([(touch: finger, point: middle(name))])
    }

    func up(_ finger: Int) {
        input.lifted([finger])
    }

    /// A short tap: 50 ms on the glass.
    func tap(_ name: String) {
        down(name, 999)
        wait(0.05)
        up(999)
    }

    func state(_ modifier: RemoteModifier) -> RemoteModifierState {
        session.modifierStates[modifier] ?? .off
    }

    func look(_ name: String) -> RemoteDeckInput.Look {
        input.look(of: index(name))
    }

    /// The x's typed in a line.
    func typedCount(_ line: String) -> Int {
        line.split(separator: " ").filter { $0 == "x↓" }.count
    }

    // MARK: What the screen does around the deck

    /// SwiftUI hands the deck the session's values again.
    func sync() {
        guard let model = input.model else { return }
        show(RemoteDeckInput.Model(
            layout: model.layout, pc: session.server.effectiveVNCCommandSendsControl,
            live: session.state == .connected && session.controlEnabled, topRow: model.topRow,
            modifierStates: session.modifierStates, capsLockOn: session.capsLockOn,
            releases: session.drawnKeyReleases))
    }

    /// An unfold: the fold's handler lets go of what fingers hold and says
    /// whether anything still shows the sticky modifiers (the key bar does
    /// when the keyboard comes back), by the screen's own rule, and the deck
    /// leaves its window.
    func unfold(keyboardComesBack: Bool = false) {
        session.releaseTouchInput()
        session.modifiersAreShown = MonitorKeyFocus.showsModifiers(keyboardComesBack ? .systemKeyboard : .hardwareKeys,
                                                                   laptopPose: false, monitorInFront: true)
        input.letGo()
    }

    /// Into the pose again: the deck shows the sticky modifiers.
    func fold() {
        session.releaseTouchInput()
        session.modifiersAreShown = MonitorKeyFocus.showsModifiers(.hardwareKeys, laptopPose: true, monitorInFront: true)
        sync()
    }

    /// Every deck modifier that is drawn as held without its keysym down on
    /// the host, and every letter likewise. Only meaningful once a hold is a
    /// hold (0.3 s) and no text is being typed.
    func shownButNotHeld() -> [String] {
        let onHost = Self.downAfter(all).down
        let caps = Array(MonitorDeckCaps.rows(pc: input.model?.pc ?? false, functionPage: false).joined())
        var wrong: [String] = []
        for (index, key) in input.keys.enumerated() where input.look(of: index).pressed {
            let name = Self.name(of: key)
            switch key.action {
            case .modifier(let usage, _):
                guard usage != RemoteKeyPress.functionKeyUsage,
                      let cap = caps.first(where: { $0.id == "key.\(name)" }) else { continue }
                if !cap.sends.allSatisfy(onHost.contains) { wrong.append(name) }
            case .key(let usage) where (0x04...0x1D).contains(usage):
                let small = UInt32(0x61 + usage - 4)
                if !onHost.contains(small), !onHost.contains(small - 0x20) { wrong.append(name) }
            default:
                continue
            }
        }
        return wrong
    }

    /// What is down on the host after `events`, and whether every down and
    /// up alternated.
    static func downAfter(_ events: [RecordingBackend.Event]) -> (down: Set<UInt32>, buttons: RemotePointerButtons, clean: Bool) {
        var down: Set<UInt32> = []
        var buttons: RemotePointerButtons = []
        var clean = true
        for event in events {
            switch event {
            case .key(let keysym, true):
                if !down.insert(keysym.rawValue).inserted { clean = false }
            case .key(let keysym, false):
                if down.remove(keysym.rawValue) == nil { clean = false }
            case .pointer(_, _, let now):
                buttons = now
            case .scroll:
                break
            }
        }
        return (down, buttons, clean)
    }

    /// A seeded generator, so that a failing round can be repeated.
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
