import CoreGraphics
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The drawn keyboard's modifier keys: a real key while a finger holds it, a
/// sticky modifier when it is only tapped, and a finger that missed while
/// typing arms nothing (`RemoteDrawnModifiers`, owned by the session). The
/// rows of the design's section 4.3 marked H, through a real
/// `VNCMonitorSession` and its engine into a recording backend, on a clock
/// set by hand; then the type alone, for the order of landing and the
/// deadline. Group H.
@MainActor
final class RemoteDrawnModifiersTests: XCTestCase {
    private var passwords: PasswordStore!
    private var factory: RecordingBackendFactory!
    private var clock: TestInputClock!
    private var session: VNCMonitorSession!

    // Key numbers of the drawn keyboard (US positions).
    private let a = 0x04, c = 0x06, h = 0x0B, i = 0x0C, q = 0x14, t = 0x17, z = 0x1D
    private let tab = 0x2B, space = 0x2C, right = 0x4F
    private let control = 0xE0, leftShift = 0xE1, leftOption = 0xE2, leftCommand = 0xE3
    private let rightShift = 0xE5, rightOption = 0xE6, rightCommand = 0xE7

    override func setUp() {
        super.setUp()
        passwords = PasswordStore(secrets: InMemorySecretStore())
        factory = RecordingBackendFactory()
        clock = TestInputClock()
        clock.now = 100
        let server = Server(name: "studio", host: "example.invalid", port: 5900, username: "u",
                            kind: .vncMonitor, vncAuthMethod: .ard)
        session = VNCMonitorSession(server: server, passwords: passwords,
                                    makeConnection: factory.make, inputClock: clock.clock)
        session.connect()
        factory.latest.comeUp()
        session.setControlEnabled(true)
        _ = factory.latest.take()
    }

    override func tearDown() {
        clock.cancelSleeps()
        session = nil
        super.tearDown()
    }

    // MARK: Fingers, as the drawn keyboard's input calls the session

    private func modifier(of usage: Int) -> RemoteModifier? {
        switch usage {
        case control: return .control
        case leftShift, rightShift: return .shift
        case leftOption, rightOption: return .option
        case leftCommand, rightCommand: return .command
        case RemoteKeyPress.functionKeyUsage: return .function
        default: return nil
        }
    }

    private func down(_ usage: Int) {
        let press = RemoteKeyPress(source: .drawn, usage: usage)
        if let modifier = modifier(of: usage) {
            session.modifierKeyDown(press, modifier)
        } else {
            session.keyDown(press)
        }
    }

    private func up(_ usage: Int, cancelled: Bool = false) {
        let id = RemoteKeyPress.ID(source: .drawn, usage: usage)
        if modifier(of: usage) != nil {
            session.modifierKeyUp(id, cancelled: cancelled)
        } else {
            session.keyUp(id)
        }
    }

    /// A short tap: 50 ms on the glass.
    private func tap(_ usage: Int) {
        down(usage)
        wait(0.05)
        up(usage)
    }

    /// Time passes and nothing runs: the main thread is busy.
    private func wait(_ seconds: TimeInterval) {
        clock.now += seconds
    }

    /// Time passes as the session's own wake-ups would let it, in small steps.
    private func run(_ seconds: TimeInterval) {
        let end = clock.now + seconds
        while clock.now + 0.01 < end {
            clock.now += 0.01
            session.advanceKeyboard()
        }
        clock.now = end
        session.advanceKeyboard()
    }

    private func take() -> String { factory.latest.take() }

    private func state(_ modifier: RemoteModifier) -> RemoteModifierState {
        session.modifierStates[modifier] ?? .off
    }

    // MARK: Through the session

    /// H1. ⌘ tapped reaches no host; a second later C takes it.
    func testATapArmsAndTheNextKeyTakesIt() {
        tap(leftCommand)
        XCTAssertEqual(take(), "", "a tap reaches no host")
        XCTAssertEqual(state(.command), .armed)
        wait(1)
        tap(c)
        XCTAssertEqual(take(), "Super_L↓ c↓ c↑ Super_L↑")
        XCTAssertEqual(state(.command), .off)
    }

    /// H2. ⌘ tapped twice locks it; three Tabs under it; the right ⌘ tapped
    /// turns it off.
    func testTwoTapsLockAndATapOfTheOtherSideUnlocks() {
        tap(leftCommand)
        wait(0.1)
        tap(leftCommand)
        XCTAssertEqual(state(.command), .locked)
        for _ in 0..<3 {
            tap(tab)
            wait(0.2)
        }
        tap(rightCommand)
        XCTAssertEqual(take(), "Super_L↓ Tab↓ Tab↑ Tab↓ Tab↑ Tab↓ Tab↑ Super_L↑")
        XCTAssertEqual(state(.command), .off)
    }

    /// H3. ⌘ held alone goes down after 0.3 seconds and up at the lift; it is
    /// not sticky.
    func testAModifierHeldAloneGoesDownAfterTheHoldThreshold() {
        down(leftCommand)
        run(0.29)
        XCTAssertEqual(take(), "", "not yet")
        run(0.02)
        XCTAssertEqual(take(), "Super_L↓", "down for real after 0.3 s")
        run(1)
        up(leftCommand)
        XCTAssertEqual(take(), "Super_L↑", "up at the lift")
        XCTAssertEqual(state(.command), .off, "not sticky")
    }

    /// H4. ⌥ held for 0.8 seconds while the main thread was busy: the late
    /// wake-up does not turn the hold into a tap.
    func testALateWakeUpDoesNotTurnAHoldIntoATap() {
        down(leftOption)
        wait(0.8)
        up(leftOption)
        XCTAssertEqual(take(), "Alt_L↓ Alt_L↑", "a hold")
        XCTAssertEqual(state(.option), .off, "not armed")
    }

    /// H5. ⌘ lands, Tab 30 ms later and again: ⌘ is held across both.
    func testAKeyUnderAFreshModifierBringsItDown() {
        down(leftCommand)
        wait(0.03)
        tap(tab)
        wait(0.1)
        tap(tab)
        up(leftCommand)
        XCTAssertEqual(take(), "Super_L↓ Tab↓ Tab↑ Tab↓ Tab↑ Super_L↑")
        XCTAssertEqual(state(.command), .off)
    }

    /// H6. T, then ⌘ tapped 120 ms later, then Q: a thumb that brushed ⌘
    /// while typing arms nothing, and the next letter is a letter. The same
    /// with the letter before still down. After a pause ⌘ is meant.
    func testAThumbThatBrushesCommandWhileTypingArmsNothing() {
        tap(t)
        wait(0.12)
        tap(leftCommand)
        XCTAssertEqual(state(.command), .off, "a miss")
        wait(0.12)
        tap(q)
        XCTAssertEqual(take(), "t↓ t↑ q↓ q↑")
        wait(0.35)
        tap(leftCommand)
        XCTAssertEqual(state(.command), .armed, "after a pause it is meant")
        wait(0.5)
        tap(leftCommand)
        XCTAssertEqual(state(.command), .off, "a second tap after the window turns it off")
        _ = take()
        run(1)

        down(t)
        wait(0.5)
        down(rightOption)
        wait(0.05)
        up(rightOption)
        wait(0.02)
        up(t)
        XCTAssertEqual(state(.option), .off, "the letter before is still down: a miss")
    }

    /// H7. I, ⇧ tapped 50 ms later, A: Shift arms straight after a letter, and
    /// A is a capital. A modifier that is on can always be tapped off, also
    /// straight after a key.
    func testShiftArmsStraightAfterALetterAndAModifierThatIsOnCanBeTappedOff() {
        tap(i)
        wait(0.05)
        tap(leftShift)
        XCTAssertEqual(state(.shift), .armed)
        wait(0.05)
        tap(a)
        XCTAssertEqual(take(), "i↓ i↑ Shift_L↓ A↓ A↑ Shift_L↑")

        wait(1)
        tap(leftCommand)
        wait(0.1)
        tap(leftCommand)
        tap(z)
        wait(0.05)
        tap(leftCommand)
        XCTAssertEqual(state(.command), .off, "off straight after a key")
        XCTAssertEqual(take(), "Super_L↓ z↓ z↑ Super_L↑")
    }

    /// H8. A brush of ⌘ that the next letter overlaps is two letters: T, a
    /// thumb on ⌘ 60 ms later, Q 50 ms after that, and only then the thumb
    /// lifts; the same with T still down as the thumb lands; Q 0.29 seconds
    /// behind the thumb. A thumb that stays for 0.3 seconds holds ⌘, and C
    /// after it is a shortcut.
    func testABrushThatTheNextLetterOverlapsIsTwoLetters() {
        tap(t)
        wait(0.06)
        down(leftCommand)
        wait(0.05)
        down(q)
        wait(0.03)
        up(leftCommand)
        wait(0.04)
        up(q)
        XCTAssertEqual(take(), "t↓ t↑ q↓ q↑", "two letters")
        XCTAssertEqual(state(.command), .off, "and nothing armed")
        run(1)

        down(t)
        wait(0.04)
        down(leftCommand)
        wait(0.03)
        up(t)
        wait(0.02)
        down(q)
        wait(0.02)
        up(leftCommand)
        wait(0.05)
        up(q)
        XCTAssertEqual(take(), "t↓ t↑ q↓ q↑", "the same with the letter before still down")
        XCTAssertEqual(state(.command), .off)
        run(1)

        tap(t)
        wait(0.06)
        down(leftCommand)
        run(0.29)
        tap(q)
        XCTAssertEqual(take(), "t↓ t↑ q↓ q↑", "0.29 s: still a miss")
        run(0.05)
        XCTAssertEqual(take(), "Super_L↓", "a finger that stays is a hold, whatever it was at first")
        tap(c)
        up(leftCommand)
        XCTAssertEqual(take(), "c↓ c↑ Super_L↑", "and what follows is a shortcut")
        XCTAssertEqual(state(.command), .off)
    }

    /// H9. What is not typing: ⌘A and then ⌘C 0.1 seconds later, each ⌘ 80 ms
    /// ahead of its letter; ⌘Z twice with taps; →, then ⌥→ 0.1 seconds later.
    func testOneShortcutAfterAnotherIsNoTyping() {
        down(leftCommand)
        wait(0.08)
        tap(a)
        up(leftCommand)
        wait(0.1)
        down(leftCommand)
        wait(0.08)
        tap(c)
        up(leftCommand)
        XCTAssertEqual(take(), "Super_L↓ a↓ a↑ Super_L↑ Super_L↓ c↓ c↑ Super_L↑", "Command-A, Command-C")
        run(1)

        tap(leftCommand)
        wait(0.05)
        tap(z)
        wait(0.1)
        tap(leftCommand)
        wait(0.05)
        tap(z)
        XCTAssertEqual(take(), "Super_L↓ z↓ z↑ Super_L↑ Super_L↓ z↓ z↑ Super_L↑", "Undo twice")
        run(1)

        tap(right)
        wait(0.1)
        down(leftOption)
        wait(0.08)
        tap(right)
        up(leftOption)
        XCTAssertEqual(take(), "Right↓ Right↑ Alt_L↓ Right↓ Right↑ Alt_L↑", "Right, then Option and Right")
    }

    /// H9, the F keys of the digit row. While fn is on, 1 to 0, minus and
    /// equals send F1 to F12, and an F key is no typing: ⌘ and C 0.1 seconds
    /// after F5 are Copy. With fn held (and still held, or lifted before
    /// ⌘), armed by a tap, and locked; and minus as F11. The same digit
    /// without fn is typing, and ⌘ is then a miss (review finding, 2026-12-16).
    func testAnFKeyOfTheDigitRowUnderFnIsNoTyping() {
        let fn = RemoteKeyPress.functionKeyUsage, five = 0x22, minus = 0x2D
        func commandC() {
            wait(0.1)
            down(leftCommand)
            wait(0.08)
            tap(c)
            up(leftCommand)
        }
        down(fn)
        wait(0.05)
        tap(five)
        commandC()
        up(fn)
        XCTAssertEqual(take(), "F5↓ F5↑ Super_L↓ c↓ c↑ Super_L↑", "fn held throughout")
        run(1)

        down(fn)
        wait(0.05)
        tap(five)
        wait(0.02)
        up(fn)
        commandC()
        XCTAssertEqual(take(), "F5↓ F5↑ Super_L↓ c↓ c↑ Super_L↑", "fn lifted before ⌘")
        run(1)

        tap(fn)
        XCTAssertEqual(state(.function), .armed)
        wait(0.1)
        tap(minus)
        commandC()
        XCTAssertEqual(take(), "F11↓ F11↑ Super_L↓ c↓ c↑ Super_L↑", "fn armed")
        run(1)

        tap(fn)
        wait(0.1)
        tap(fn)
        XCTAssertEqual(state(.function), .locked)
        wait(0.5)
        tap(five)
        commandC()
        XCTAssertEqual(take(), "F5↓ F5↑ Super_L↓ c↓ c↑ Super_L↑", "fn locked")
        tap(fn)
        XCTAssertEqual(state(.function), .off)
        run(1)

        tap(five)
        commandC()
        XCTAssertEqual(take(), "5↓ 5↑ c↓ c↑", "without fn a digit is typing, and ⌘ just after it is a miss")
        XCTAssertEqual(state(.command), .off)
    }

    /// H10. A ⇧ that lands just after its letter does not make the next
    /// letter a capital: T, ⇧ 15 ms later, H. With ⇧ on the glass for 0.06,
    /// 0.2 and 0.27 seconds, with T and ⇧ lifting in one event, and with H
    /// landing before ⇧ has lifted.
    func testALateShiftDoesNotMakeTheNextLetterACapital() {
        for lift in [0.06, 0.2, 0.27] {
            down(t)
            wait(0.015)
            down(leftShift)
            wait(0.05)
            up(t)
            run(lift - 0.05)
            up(leftShift)
            XCTAssertEqual(state(.shift), .off, "came late: arms nothing, \(lift) s")
            wait(0.1)
            tap(h)
            XCTAssertEqual(take(), "t↓ t↑ h↓ h↑", "the next letter is small, Shift on the glass for \(lift) s")
            run(1)
        }

        // In one event the drawn keyboard lets the letter up first.
        down(t)
        wait(0.015)
        down(rightShift)
        wait(0.06)
        up(t)
        up(rightShift)
        wait(0.1)
        tap(h)
        XCTAssertEqual(take(), "t↓ t↑ h↓ h↑", "both lift in one event")
        run(1)

        down(t)
        wait(0.015)
        down(rightShift)
        wait(0.06)
        up(t)
        wait(0.06)
        down(h)
        wait(0.02)
        up(rightShift)
        wait(0.03)
        up(h)
        XCTAssertEqual(take(), "t↓ t↑ h↓ h↑", "the next letter lands before Shift has lifted")
        XCTAssertEqual(state(.shift), .off)
    }

    /// H11. A ⇧ that rolls over the key before it does make the next letter
    /// a capital: space, 0.1 seconds later ⇧ with the space bar still down,
    /// then I. ⇧ tapped, and ⇧ held.
    func testAShiftThatRollsOverTheKeyBeforeItWorks() {
        down(space)
        wait(0.1)
        down(rightShift)
        wait(0.03)
        up(space)
        wait(0.03)
        up(rightShift)
        XCTAssertEqual(state(.shift), .armed, "two thumbs that roll")
        wait(0.05)
        tap(i)
        XCTAssertEqual(take(), "0x20↓ 0x20↑ Shift_L↓ I↓ I↑ Shift_L↑", "a space, then a capital")
        run(1)

        down(space)
        wait(0.1)
        down(rightShift)
        wait(0.05)
        up(space)
        down(i)
        wait(0.05)
        up(i)
        up(rightShift)
        XCTAssertEqual(take(), "0x20↓ 0x20↑ Shift_R↓ I↓ I↑ Shift_R↑", "the same, held")
    }

    // MARK: The type alone

    private func press(_ usage: Int) -> RemoteKeyPress { RemoteKeyPress(source: .drawn, usage: usage) }
    private func id(_ usage: Int) -> RemoteKeyPress.ID { RemoteKeyPress.ID(source: .drawn, usage: usage) }

    /// H, the type alone: what waits goes down in the order the fingers
    /// landed, and the deadline is the oldest waiting key's.
    func testWhatWaitsGoesDownInTheOrderOfLandingAndTheDeadlineIsTheOldest() {
        var modifiers = RemoteDrawnModifiers()
        XCTAssertNil(modifiers.nextDeadline, "nothing waits")
        modifiers.down(press(rightCommand), .command, isOn: false, at: 10)
        modifiers.down(press(leftShift), .shift, isOn: false, at: 10.1)
        modifiers.down(press(control), .control, isOn: false, at: 10.2)
        XCTAssertEqual(modifiers.nextDeadline ?? 0, 10.3, accuracy: 1e-9, "the oldest")
        modifiers.down(press(rightCommand), .command, isOn: false, at: 10.25)
        XCTAssertEqual(modifiers.nextDeadline ?? 0, 10.3, accuracy: 1e-9, "a second landing on a key that waits changes nothing")

        XCTAssertEqual(modifiers.take(at: 10.29, somethingFollows: false), [], "none held long enough")
        XCTAssertEqual(modifiers.take(at: 10.35, somethingFollows: false).map(\.id), [id(rightCommand)], "the one held long enough")
        XCTAssertEqual(modifiers.nextDeadline ?? 0, 10.4, accuracy: 1e-9, "the next oldest")
        XCTAssertEqual(modifiers.take(at: 10.36, somethingFollows: true).map(\.id), [id(leftShift), id(control)],
                       "a key follows: the others, in the order they landed")
        XCTAssertNil(modifiers.nextDeadline)
        XCTAssertEqual(modifiers.up(id(leftShift), cancelled: false), .release, "its down was sent")
        XCTAssertEqual(modifiers.up(id(control), cancelled: true), .release, "a cancel lets it go too")
        XCTAssertEqual(modifiers.up(id(rightCommand), cancelled: false), .release)
    }

    /// H, the type alone: a lift before either is a tap; a cancel and a miss
    /// are nothing; a miss is brought down by its own threshold only; and
    /// letting go of everything sends nothing that waits.
    func testALiftBeforeEitherIsATapAndAMissIsBroughtDownByItsOwnTimeOnly() {
        var modifiers = RemoteDrawnModifiers()
        modifiers.down(press(leftCommand), .command, isOn: false, at: 0)
        XCTAssertEqual(modifiers.up(id(leftCommand), cancelled: false), .tap(.command))
        modifiers.down(press(leftCommand), .command, isOn: false, at: 1)
        XCTAssertEqual(modifiers.up(id(leftCommand), cancelled: true), .nothing, "taken by the system")

        // Typing: a letter went down at 2 and came up at 2.05.
        modifiers.keyWentDown(id(t), sticky: [], at: 2)
        modifiers.keyCameUp(id(t), at: 2.05)
        modifiers.down(press(leftCommand), .command, isOn: false, at: 2.1)
        XCTAssertEqual(modifiers.take(at: 2.2, somethingFollows: true), [], "a key follows, and a miss stays out")
        XCTAssertEqual(modifiers.take(at: 2.45, somethingFollows: false).map(\.id), [id(leftCommand)],
                       "its own 0.3 seconds make it a hold")
        _ = modifiers.up(id(leftCommand), cancelled: false)

        modifiers.keyWentDown(id(t), sticky: [], at: 3)
        modifiers.down(press(leftOption), .option, isOn: false, at: 3.1)
        XCTAssertEqual(modifiers.up(id(leftOption), cancelled: false), .nothing, "a miss lifts as nothing")
        modifiers.down(press(leftOption), .option, isOn: true, at: 3.2)
        XCTAssertEqual(modifiers.up(id(leftOption), cancelled: false), .tap(.option), "one that is on is never a miss")
        modifiers.down(press(RemoteKeyPress.functionKeyUsage), .function, isOn: false, at: 3.3)
        XCTAssertEqual(modifiers.up(id(RemoteKeyPress.functionKeyUsage), cancelled: false), .tap(.function),
                       "fn is never a miss")

        modifiers.down(press(leftShift), .shift, isOn: false, at: 5)
        modifiers.removeAll()
        XCTAssertNil(modifiers.nextDeadline)
        XCTAssertEqual(modifiers.take(at: 9, somethingFollows: true), [], "nothing that waited is sent")
        XCTAssertEqual(modifiers.up(id(leftShift), cancelled: false), .release, "and its lift sends only an up")
    }
}
