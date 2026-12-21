import CoreGraphics
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The session's input half: every key and click goes through
/// `VNCMonitorSession` into the remote keyboard and out to the backend. These
/// tests read the backend's one list, so they see the order between keys and
/// pointer events, and they drive time with a clock they set by hand. What
/// the keyboard itself decides (which keysyms, which Shift) is the package's
/// business and is tested there.
@MainActor
final class RemoteKeyboardSessionTests: XCTestCase {
    private var passwords: PasswordStore!
    private var factory: RecordingBackendFactory!
    private var clock: TestInputClock!

    override func setUp() {
        super.setUp()
        passwords = PasswordStore(secrets: InMemorySecretStore())
        factory = RecordingBackendFactory()
        clock = TestInputClock()
    }

    override func tearDown() {
        clock.cancelSleeps()
        super.tearDown()
    }

    /// A monitor that signs in the way a Mac does: ⌘ is Command, the pointer
    /// mode is Trackpad.
    private func macMonitor() -> Server {
        Server(name: "studio", host: "example.invalid", port: 5900, username: "u",
               kind: .vncMonitor, vncAuthMethod: .ard)
    }

    private func makeConnectedSession() -> VNCMonitorSession {
        let session = VNCMonitorSession(server: macMonitor(), passwords: passwords,
                                        makeConnection: factory.make, inputClock: clock.clock)
        session.connect()
        factory.latest.comeUp()
        session.setControlEnabled(true)
        return session
    }

    /// Two taps inside the double-tap window: the modifier is locked.
    private func lock(_ modifier: RemoteModifier, on session: VNCMonitorSession) {
        clock.now += 1
        session.tapModifier(modifier)
        clock.now += 0.2
        session.tapModifier(modifier)
        XCTAssertEqual(session.modifierStates[modifier], .locked)
    }

    func testPunctuationAndCapitalLettersProduceThirtyTwoOrderedKeyEvents() {
        let session = makeConnectedSession()
        XCTAssertEqual(session.typeText("Hello, World!"), .typed)
        XCTAssertEqual(factory.latest.events.count, 32)
        XCTAssertEqual(factory.latest.take(),
                       "Shift_L↓ H↓ H↑ Shift_L↑ e↓ e↑ l↓ l↑ l↓ l↑ o↓ o↑ ,↓ ,↑ 0x20↓ 0x20↑ "
                       + "Shift_L↓ W↓ W↑ Shift_L↑ o↓ o↑ r↓ r↑ l↓ l↑ d↓ d↑ Shift_L↓ !↓ !↑ Shift_L↑")
        session.setControlEnabled(false)
        XCTAssertTrue(factory.latest.events.isEmpty)
    }

    func testHardwareModifiersReachTheBackendBeforeHostSpecificMapping() {
        let session = makeConnectedSession()
        let modifiers: [(usage: Int, flag: RemoteModifierFlags)] = [
            (0xE1, .shift), (0xE0, .control), (0xE2, .option), (0xE6, .option), (0xE3, .command), (0xE7, .command),
        ]
        for (usage, flag) in modifiers {
            session.keyDown(RemoteKeyPress(source: .hardware, usage: usage, modifiers: flag))
            session.keyUp(RemoteKeyPress.ID(source: .hardware, usage: usage))
        }
        XCTAssertEqual(session.typeText("a"), .typed)
        XCTAssertEqual(factory.latest.take(),
                       "Shift_L↓ Shift_L↑ Control_L↓ Control_L↑ Alt_L↓ Alt_L↑ Alt_R↓ Alt_R↑ "
                       + "Super_L↓ Super_L↑ Super_R↓ Super_R↑ a↓ a↑")
    }

    func testRightClickAndWheelInsideADragKeepLeftDownUntilItsRelease() {
        let session = makeConnectedSession()
        session.sendPointer(.leftDown, at: CGPoint(x: 5, y: 5))
        session.sendPointer(.rightClick, at: CGPoint(x: 6, y: 6))
        session.sendPointer(.scroll(.down), at: CGPoint(x: 7, y: 7))
        session.sendPointer(.move, at: CGPoint(x: 8, y: 8))
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.take(), "P[L]@5,5 P[LR]@6,6 P[L]@6,6 S(0,1)@7,7 P[L]@8,8 P[]@8,8")
    }

    // MARK: A click and a modifier of the key bar

    func testATapUsesUpAnArmedModifier() {
        let session = makeConnectedSession()
        session.tapModifier(.command)
        XCTAssertEqual(factory.latest.text, "", "armed: nothing is sent yet")
        XCTAssertEqual(session.modifierStates, [.command: .armed])

        session.sendTap(at: CGPoint(x: 100, y: 200))
        XCTAssertEqual(factory.latest.take(), "P[]@100,200 Super_L↓ P[L]@100,200 P[]@100,200 Super_L↑",
                       "the move, then the modifier around the press and the release")
        XCTAssertEqual(session.modifierStates, [:], "the click used it up")

        session.sendTap(at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(factory.latest.take(), "P[]@10,20 P[L]@10,20 P[]@10,20")
    }

    func testALockedModifierIsSimplyDownForAClick() {
        let session = makeConnectedSession()
        lock(.command, on: session)
        XCTAssertEqual(factory.latest.take(), "Super_L↓")

        session.sendTap(at: CGPoint(x: 100, y: 200))
        session.sendPointer(.rightClick, at: CGPoint(x: 100, y: 200))
        XCTAssertEqual(factory.latest.take(), "P[]@100,200 P[L]@100,200 P[]@100,200 P[R]@100,200 P[]@100,200",
                       "no key event around a click: the modifier is down already")
        XCTAssertEqual(session.modifierStates, [.command: .locked])

        clock.now += 1
        session.tapModifier(.command)
        XCTAssertEqual(factory.latest.take(), "Super_L↑")
    }

    func testADragKeepsAnArmedModifierDownUntilTheRelease() {
        let session = makeConnectedSession()
        session.tapModifier(.command)
        session.sendPointer(.leftDown, at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(factory.latest.take(), "Super_L↓ P[L]@10,10")
        for step in 1...5 {
            session.sendPointer(.move, at: CGPoint(x: 10 + step, y: 10))
        }
        XCTAssertEqual(factory.latest.take(), "P[L]@11,10 P[L]@12,10 P[L]@13,10 P[L]@14,10 P[L]@15,10")
        session.sendPointer(.leftUp, at: CGPoint(x: 15, y: 10))
        XCTAssertEqual(factory.latest.take(), "P[]@15,10 Super_L↑")
        XCTAssertEqual(session.modifierStates, [:])
    }

    func testARightClickUsesUpAnArmedModifierAndAScrollDoesNot() {
        let session = makeConnectedSession()
        session.tapModifier(.control)
        session.sendPointer(.scroll(.down), at: CGPoint(x: 5, y: 6))
        XCTAssertEqual(factory.latest.take(), "S(0,1)@5,6", "a scroll has no end to release on")
        XCTAssertEqual(session.modifierStates, [.control: .armed])

        session.sendPointer(.rightClick, at: CGPoint(x: 5, y: 6))
        XCTAssertEqual(factory.latest.take(), "Control_L↓ P[R]@5,6 P[]@5,6 Control_L↑")
        XCTAssertEqual(session.modifierStates, [:])
    }

    // MARK: What the key bar observes

    func testTheMirrorsFollowTheKeyboard() {
        let session = makeConnectedSession()
        XCTAssertEqual(session.modifierStates, [:])
        clock.now = 1
        session.tapModifier(.shift)
        XCTAssertEqual(session.modifierStates, [.shift: .armed])
        clock.now = 1.2
        session.tapModifier(.shift)
        XCTAssertEqual(session.modifierStates, [.shift: .locked])
        clock.now = 3
        session.tapModifier(.shift)
        XCTAssertEqual(session.modifierStates, [:], "off, armed, locked, off")

        XCTAssertFalse(session.capsLockOn)
        session.keyDown(hardwareKey(0x04, "A", "a", [.capsLock]))
        XCTAssertTrue(session.capsLockOn, "as the hardware press reported it")
        session.keyUp(hardwareKeyID(0x04))
        session.keyDown(hardwareKey(0x05, "b"))
        XCTAssertFalse(session.capsLockOn)
        session.keyUp(hardwareKeyID(0x05))

        XCTAssertEqual(session.pendingTextCount, 0)
        session.typeText(String(repeating: "a", count: 40))
        XCTAssertEqual(session.pendingTextCount, 24, "16 at once")
        for left in [16, 8, 0] {
            clock.now += 0.016
            session.advanceKeyboard()
            XCTAssertEqual(session.pendingTextCount, left)
        }
    }

    // MARK: Pacing

    func testLongTextIsTypedInSlicesAsTimePasses() {
        let session = makeConnectedSession()
        let text = String(repeating: "abcdefghij", count: 10)
        XCTAssertEqual(session.typeText(text), .typed)
        XCTAssertEqual(factory.latest.keys.count, 32, "16 characters at once, a down and an up each")
        session.advanceKeyboard()
        XCTAssertEqual(factory.latest.keys.count, 32, "nothing more until time has passed")

        var slices = 0
        while session.pendingTextCount > 0, slices < 50 {
            clock.now += 0.016
            session.advanceKeyboard()
            slices += 1
            XCTAssertEqual(factory.latest.keys.count, min(32 + 16 * slices, 200), "8 characters a slice")
        }
        XCTAssertEqual(slices, 11, "84 characters in slices of 8")
        let typed = factory.latest.events.compactMap { event -> Character? in
            guard case .key(let keysym, down: true) = event, let scalar = Unicode.Scalar(keysym.rawValue) else { return nil }
            return Character(scalar)
        }
        XCTAssertEqual(String(typed), text, "every character, in order")
    }

    /// The same through the session's own wake-up: it asks the clock for one
    /// sleep until the keyboard's next deadline, and types when it ends.
    func testTheWakeUpTypesTheNextSlice() async {
        let session = makeConnectedSession()
        session.typeText(String(repeating: "a", count: 40))
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(clock.sleeping.count, 1, "one sleep, until the next slice is due")
        XCTAssertEqual(clock.sleeping.first ?? 0, 0.016, accuracy: 0.0001)
        XCTAssertEqual(session.pendingTextCount, 24)

        clock.now += 0.016
        clock.releaseSleeps()
        await settle { session.pendingTextCount == 16 }
        XCTAssertEqual(session.pendingTextCount, 16, "the wake-up typed eight more")
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(clock.sleeping.count, 1, "and sleeps again")

        session.releaseAllInput()
        await settle { self.clock.sleeping.isEmpty }
        XCTAssertEqual(clock.sleeping, [], "nothing pending, nothing to wake for")
        XCTAssertEqual(session.pendingTextCount, 0)
    }

    func testTextLongerThanTheLimitIsRefusedWhole() {
        let session = makeConnectedSession()
        XCTAssertEqual(session.typeText(String(repeating: "a", count: 10_001)), .tooLong, "the screen tells the user")
        XCTAssertEqual(factory.latest.text, "", "nothing of it is typed")
        XCTAssertEqual(session.pendingTextCount, 0)

        XCTAssertEqual(session.typeText(String(repeating: "a", count: 10_000)), .typed)
        XCTAssertEqual(factory.latest.keys.count, 32)
        XCTAssertEqual(session.pendingTextCount, 9_984)
    }

    /// A dictated passage that is inserted while the Monitor reconnects is
    /// not typed, and the caller is told so: the screen then says it. A
    /// single key that is dropped meanwhile is not worth a notice.
    func testTextThatCannotBeSentIsReportedAndThePassageGetsANotice() {
        let session = makeConnectedSession()
        factory.latest.emit(.disconnected(RemoteBackendError(.connection, message: "gone")))
        XCTAssertEqual(session.state, .reconnecting)
        let passage = "Twenty seconds of speech."
        XCTAssertEqual(session.typeText(passage), .notSent)
        XCTAssertEqual(session.pendingTextCount, 0, "and it is not typed later by surprise")
        XCTAssertEqual(factory.latest.text, "")

        XCTAssertEqual(MonitorNotTypedNotice(result: .notSent, text: passage), .notConnected)
        XCTAssertNil(MonitorNotTypedNotice(result: .notSent, text: "a"))
        XCTAssertEqual(MonitorNotTypedNotice(result: .tooLong, text: passage), .tooLong)
        XCTAssertNil(MonitorNotTypedNotice(result: .typed, text: passage))
        XCTAssertEqual(MonitorNotTypedNotice.notConnected.message, "Not typed: the monitor was not connected.")
        XCTAssertEqual(MonitorNotTypedNotice.tooLong.message, "Too long to type (10,000 characters at most).")

        factory.latest.comeUp()
        XCTAssertEqual(session.typeText("ok"), .typed)
    }

    // MARK: Repeat

    func testAHeldKeyRepeatsUntilItComesUp() {
        let session = makeConnectedSession()
        session.keyDown(hardwareKey(0x04, "a"))
        XCTAssertEqual(factory.latest.take(), "a↓")
        clock.now = 0.3
        session.advanceKeyboard()
        XCTAssertEqual(factory.latest.take(), "", "not yet")
        clock.now = 0.4
        session.advanceKeyboard()
        XCTAssertEqual(factory.latest.take(), "a↑ a↓", "the first repeat: an up and a down")
        clock.now = 0.5
        session.advanceKeyboard()
        XCTAssertEqual(factory.latest.take(), "a↑ a↓")

        session.keyUp(hardwareKeyID(0x04))
        XCTAssertEqual(factory.latest.take(), "a↑")
        clock.now = 0.6
        session.advanceKeyboard()
        XCTAssertEqual(factory.latest.take(), "", "a key that is up does not repeat")
    }

    // MARK: Every way out

    /// ⌘ locked on the key bar, a hardware key held, and a drag in progress
    /// that has reached (300, 250).
    private func holdEverything(on session: VNCMonitorSession) {
        lock(.command, on: session)
        session.keyDown(hardwareKey(0x1B, "x"))
        session.sendPointer(.leftDown, at: CGPoint(x: 100, y: 200))
        session.sendPointer(.move, at: CGPoint(x: 300, y: 250))
        XCTAssertEqual(factory.latest.take(), "Super_L↓ x↓ P[L]@100,200 P[L]@300,250")
    }

    /// What letting go of that sends: the button where the pointer is, then
    /// the key that types, then the modifier.
    private let everythingReleased = "P[]@300,250 x↑ Super_L↑"

    /// What arrives after a release is a gesture's own late release, a key's
    /// own up and so on: none of it may reach the host a second time.
    private func assertNothingFollows(on session: VNCMonitorSession, _ backend: RecordingBackend,
                                      file: StaticString = #filePath, line: UInt = #line) {
        session.sendPointer(.leftUp, at: CGPoint(x: 300, y: 250))
        session.keyUp(hardwareKeyID(0x1B))
        clock.now += 5
        session.advanceKeyboard()
        XCTAssertEqual(backend.keys, [], "a key event after everything was released", file: file, line: line)
        XCTAssertEqual(session.modifierStates, [:], file: file, line: line)
    }

    func testTurningControlOffReleasesEverything() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.take(), everythingReleased)
        assertNothingFollows(on: session, factory.latest)
        XCTAssertEqual(factory.latest.text, "")
    }

    func testReleaseAllInputReleasesEverythingOnce() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        XCTAssertTrue(session.releaseAllInput(), "something was sent")
        XCTAssertEqual(factory.latest.take(), everythingReleased)
        XCTAssertFalse(session.releaseAllInput(), "nothing is down any more")
        XCTAssertEqual(factory.latest.text, "")
        // The drag's own release still arrives, with no button to release:
        // the host is told the same state again, and no key follows.
        assertNothingFollows(on: session, factory.latest)
    }

    func testSuspendReleasesEverythingBeforeItDisconnects() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        let backend = factory.latest
        session.suspend()
        XCTAssertEqual(backend.take(), everythingReleased)
        XCTAssertEqual(backend.disconnectCalls, 1)
        XCTAssertEqual(session.state, .suspended)
        assertNothingFollows(on: session, backend)
        XCTAssertEqual(backend.text, "")
    }

    func testCloseReleasesEverythingBeforeItDisconnects() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        let backend = factory.latest
        session.close()
        XCTAssertEqual(backend.take(), everythingReleased)
        XCTAssertEqual(backend.disconnectCalls, 1)
        XCTAssertEqual(session.state, .closed)
        assertNothingFollows(on: session, backend)
        XCTAssertEqual(backend.text, "")
    }

    func testAReconnectReleasesEverythingOnTheOldConnection() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        let old = factory.latest
        var saved = session.server
        saved.vncQuality = .fast
        session.reconnect(applying: saved)
        XCTAssertEqual(old.take(), everythingReleased)
        XCTAssertEqual(old.disconnectCalls, 1)
        XCTAssertEqual(factory.created.count, 2)

        factory.latest.comeUp()
        XCTAssertTrue(session.controlEnabled, "Control survives a reconnect")
        XCTAssertFalse(session.releaseAllInput(), "the new connection starts with nothing down")
        XCTAssertEqual(factory.latest.text, "")
        XCTAssertEqual(session.modifierStates, [:])
    }

    func testAChangedCommandMappingReleasesEverythingUnderTheOldOne() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        var saved = session.server
        saved.vncCommandSendsControl = true
        session.adoptInputSettings(from: saved)
        XCTAssertEqual(factory.latest.take(), everythingReleased, "the modifier comes up as the keysym it went down as")
        XCTAssertEqual(session.server, saved)
        XCTAssertEqual(session.state, .connected, "no reconnect")
        XCTAssertEqual(factory.created.count, 1)

        // The new mapping, on the same connection: the Command key is Control.
        session.keyDown(RemoteKeyPress(source: .hardware, usage: 0xE3, modifiers: [.command]))
        session.keyUp(hardwareKeyID(0xE3))
        XCTAssertEqual(factory.latest.take(), "Control_L↓ Control_L↑")
    }

    func testAChangedPointerModeReleasesEverything() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        var saved = session.server
        XCTAssertEqual(saved.effectiveVNCPointerMode, .trackpad)

        // The default's own value, stored: nothing changes for the host.
        saved.vncPointerMode = .trackpad
        session.adoptInputSettings(from: saved)
        XCTAssertEqual(factory.latest.text, "", "the same mode: a gesture in flight goes on")
        XCTAssertEqual(session.server, saved, "but the session holds the saved entry")

        saved.vncPointerMode = .touch
        session.adoptInputSettings(from: saved)
        XCTAssertEqual(factory.latest.take(), everythingReleased, "a gesture of the old mode leaves no button down")
        XCTAssertEqual(session.server.effectiveVNCPointerMode, .touch)
        assertNothingFollows(on: session, factory.latest)
    }

    func testADroppedConnectionSendsNothingAndTheNextStartsClean() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        let old = factory.latest
        old.emit(.disconnected(RemoteBackendError(.connection, message: "gone")))
        XCTAssertEqual(old.text, "", "there is nobody to send a release to")
        XCTAssertEqual(session.modifierStates, [:])
        XCTAssertEqual(factory.created.count, 2, "the quiet retry")

        factory.latest.comeUp()
        XCTAssertTrue(session.controlEnabled, "Control is still on")
        XCTAssertFalse(session.releaseAllInput(), "nothing is held on the new connection")
        session.sendPointer(.move, at: CGPoint(x: 1, y: 2))
        session.typeText("a")
        XCTAssertEqual(factory.latest.take(), "P[]@1,2 a↓ a↑", "no button in the move, no modifier around the key")
    }

    /// A fold: what a touch holds is let go, and nothing else.
    func testReleaseTouchInputLetsGoOfTheButtonAndDrawnKeysOnly() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        // The key bar's left arrow, held: a key the app draws.
        session.keyDown(RemoteKeyPress(source: .drawn, usage: 0x50))
        XCTAssertEqual(factory.latest.take(), "Left↓")
        session.typeText(String(repeating: "a", count: 40))
        XCTAssertEqual(session.pendingTextCount, 24)
        _ = factory.latest.take()

        session.releaseTouchInput()
        XCTAssertEqual(factory.latest.take(), "P[]@300,250 Left↑", "the button and the drawn key, nothing else")
        XCTAssertEqual(session.modifierStates, [.command: .locked], "a locked modifier stays locked")
        XCTAssertEqual(session.pendingTextCount, 24, "text that is being typed goes on")

        // The hardware key is still down: its own up still arrives.
        while session.pendingTextCount > 0 {
            clock.now += 0.016
            session.advanceKeyboard()
        }
        _ = factory.latest.take()
        session.keyUp(hardwareKeyID(0x1B))
        XCTAssertEqual(factory.latest.take(), "x↑")
    }

    func testAHardwareKeyboardGoingAwayReleasesItsKeysOnly() {
        let session = makeConnectedSession()
        holdEverything(on: session)
        session.releaseHardwareKeys()
        XCTAssertEqual(factory.latest.take(), "x↑", "its key; the button and the bar's modifier stay")
        XCTAssertEqual(session.modifierStates, [.command: .locked])
        session.sendPointer(.leftUp, at: CGPoint(x: 300, y: 250))
        XCTAssertEqual(factory.latest.take(), "P[]@300,250", "the drag ends by its own release")
    }

    /// A release is input too: a connection closed right after it would lose
    /// it. Control off sends what a locked modifier's release needs, long
    /// after the last key.
    func testAReleaseCountsAsInputThatWasJustSent() {
        let session = makeConnectedSession()
        lock(.command, on: session)
        clock.now += 5
        XCTAssertFalse(session.sentInputJustNow)
        _ = factory.latest.take()
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.take(), "Super_L↑")
        XCTAssertTrue(session.sentInputJustNow)
        clock.now += 2 * VNCMonitorManager.releaseDrain
        XCTAssertFalse(session.sentInputJustNow)

        // With nothing down, nothing is sent.
        session.setControlEnabled(true)
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.take(), "")
        XCTAssertFalse(session.sentInputJustNow)

        // A fold lets a held button go.
        session.setControlEnabled(true)
        session.sendPointer(.leftDown, at: CGPoint(x: 10, y: 10))
        clock.now += 5
        session.releaseTouchInput()
        XCTAssertTrue(session.sentInputJustNow)
    }
}

// MARK: - The drawn keyboard's keys, and what nothing shows any more

/// The session's half of the laptop pose's drawn keyboard: modifier keys
/// that wait to be a hold or a tap, every way of letting go of them, and
/// `modifiersAreShown`. The fingers are the calls the drawn keyboard's input
/// makes. Group S of step 3.
extension RemoteKeyboardSessionTests {
    private func drawnModifier(of usage: Int) -> RemoteModifier? {
        switch usage {
        case 0xE0, 0xE4: return .control
        case 0xE1, 0xE5: return .shift
        case 0xE2, 0xE6: return .option
        case 0xE3, 0xE7: return .command
        case RemoteKeyPress.functionKeyUsage: return .function
        default: return nil
        }
    }

    /// A finger lands on a drawn key.
    private func drawnDown(_ usage: Int, on session: VNCMonitorSession) {
        let press = RemoteKeyPress(source: .drawn, usage: usage)
        if let modifier = drawnModifier(of: usage) {
            session.modifierKeyDown(press, modifier)
        } else {
            session.keyDown(press)
        }
    }

    /// It lifts, or the system takes it (`cancelled`).
    private func drawnUp(_ usage: Int, cancelled: Bool = false, on session: VNCMonitorSession) {
        let id = RemoteKeyPress.ID(source: .drawn, usage: usage)
        if drawnModifier(of: usage) != nil {
            session.modifierKeyUp(id, cancelled: cancelled)
        } else {
            session.keyUp(id)
        }
    }

    /// A short tap: 50 ms on the glass.
    private func drawnTap(_ usage: Int, on session: VNCMonitorSession) {
        drawnDown(usage, on: session)
        clock.now += 0.05
        drawnUp(usage, on: session)
    }

    /// Time passes as the session's own wake-ups would let it, in small steps.
    private func pass(_ seconds: TimeInterval, on session: VNCMonitorSession) {
        let end = clock.now + seconds
        while clock.now + 0.01 < end {
            clock.now += 0.01
            session.advanceKeyboard()
        }
        clock.now = end
        session.advanceKeyboard()
    }

    private func count(_ word: String, in line: String) -> Int {
        line.split(separator: " ").filter { $0 == word }.count
    }

    /// S1. Control off with a drawn modifier that waits and one that is down:
    /// only what was sent comes up, the one that waited is never sent, and
    /// the fingers' own lifts send and arm nothing.
    func testControlOffWithADrawnModifierThatWaitsAndOneThatIsDown() {
        let session = makeConnectedSession()
        drawnDown(0xE0, on: session)
        pass(0.35, on: session)
        XCTAssertEqual(factory.latest.take(), "Control_L↓")
        drawnDown(0xE2, on: session)
        let releases = session.drawnKeyReleases
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.take(), "Control_L↑", "only what was sent")
        XCTAssertGreaterThan(session.drawnKeyReleases, releases, "the drawn keyboard is told")
        pass(1, on: session)
        drawnUp(0xE0, on: session)
        drawnUp(0xE2, on: session)
        drawnTap(0x04, on: session)
        XCTAssertEqual(factory.latest.take(), "", "and nothing more")
        XCTAssertEqual(session.modifierStates, [:], "nothing armed")
        session.setControlEnabled(true)
        drawnTap(0x04, on: session)
        XCTAssertEqual(factory.latest.take(), "a↓ a↑", "no Option from before")
    }

    /// S2. The connection drops and comes back under fingers, with a drawn
    /// modifier that waits and one that is down: the new connection hears
    /// nothing of the old fingers, and keys work.
    func testADropAndItsReconnectUnderADrawnModifierThatWaitsAndOneThatIsDown() {
        let session = makeConnectedSession()
        drawnDown(0xE0, on: session)
        pass(0.35, on: session)
        drawnDown(0xE2, on: session)
        XCTAssertEqual(factory.latest.take(), "Control_L↓")
        let old = factory.latest
        old.emit(.disconnected(RemoteBackendError(.connection, message: "gone")))
        XCTAssertEqual(old.text, "", "there is nobody to send a release to")
        XCTAssertEqual(factory.created.count, 2, "the quiet retry")
        pass(1, on: session)
        factory.latest.comeUp()
        pass(1, on: session)
        drawnUp(0xE0, on: session)
        drawnUp(0xE2, on: session)
        XCTAssertEqual(factory.latest.take(), "", "a new connection hears nothing of the old fingers")
        XCTAssertEqual(session.modifierStates, [:])
        drawnTap(0x05, on: session)
        XCTAssertEqual(factory.latest.take(), "b↓ b↑", "and keys work")
    }

    /// The fold's two releases: what a touch holds on the drawn keyboard and
    /// the trackpad, with ⇧ and A held, fn held, a button down, and ⌥ that
    /// still waits.
    private func holdWithFingers(on session: VNCMonitorSession) {
        drawnDown(0xE1, on: session)
        clock.now += 0.1
        drawnDown(0x04, on: session)
        pass(0.45, on: session)
        drawnDown(RemoteKeyPress.functionKeyUsage, on: session)
        pass(0.35, on: session)
        session.sendPointer(.leftDown, at: CGPoint(x: 10, y: 10), from: .deckTrackpad)
        drawnDown(0xE2, on: session)
        XCTAssertTrue(factory.latest.take().hasPrefix("Shift_L↓ A↓"))
    }

    /// What the drawn keyboard sends when it leaves its window with those
    /// fingers on it: the ups of its keys, the modifiers' as cancelled.
    private func deckLetsGo(on session: VNCMonitorSession) {
        drawnUp(0x04, on: session)
        drawnUp(0xE1, cancelled: true, on: session)
        drawnUp(RemoteKeyPress.functionKeyUsage, cancelled: true, on: session)
        drawnUp(0xE2, cancelled: true, on: session)
    }

    /// S3. A fold: `releaseTouchInput()` first, then the drawn keyboard's own
    /// release. The first sends the ups, the second finds nothing down, and
    /// the ⌥ that waited is never sent.
    func testAFoldsReleaseFirstThenTheDrawnKeyboards() {
        let session = makeConnectedSession()
        holdWithFingers(on: session)
        session.releaseTouchInput()
        XCTAssertEqual(factory.latest.take(), "P[]@10,10 A↑ Shift_L↑",
                       "the button, the key, the modifier; the Option that waited was never sent")
        // SwiftUI takes the drawn keyboard out of its window a moment later.
        pass(0.5, on: session)
        XCTAssertEqual(factory.latest.take(), "", "the Option that waited is not sent later either")
        deckLetsGo(on: session)
        session.sendPointer(.leftUp, at: CGPoint(x: 10, y: 10), from: .deckTrackpad)
        pass(2, on: session)
        XCTAssertEqual(factory.latest.keys, [], "the other release finds nothing, and nothing repeats")
        XCTAssertEqual(session.modifierStates, [:], "nothing armed")
        drawnTap(0x04, on: session)
        XCTAssertEqual(factory.latest.take(), "P[]@10,10 a↓ a↑", "no fn, no Shift, no Option any more")
    }

    /// S4. The same, the drawn keyboard first: it sends the ups, and
    /// `releaseTouchInput()` finds only the button.
    func testAFoldsReleaseAfterTheDrawnKeyboards() {
        let session = makeConnectedSession()
        holdWithFingers(on: session)
        deckLetsGo(on: session)
        XCTAssertEqual(factory.latest.take(), "A↑ Shift_L↑", "keys before modifiers")
        session.releaseTouchInput()
        XCTAssertEqual(factory.latest.take(), "P[]@10,10", "the button, and no key a second time")
        pass(2, on: session)
        XCTAssertEqual(factory.latest.take(), "", "nothing repeats")
        XCTAssertEqual(session.modifierStates, [:], "nothing armed")
    }

    /// S5. A fold leaves a locked modifier, text that is being typed and a
    /// hardware key alone.
    func testAFoldLeavesALockTextAndAHardwareKeyAlone() {
        let session = makeConnectedSession()
        drawnTap(0xE1, on: session)
        clock.now += 0.1
        drawnTap(0xE1, on: session)
        XCTAssertEqual(session.modifierStates, [.shift: .locked])
        session.keyDown(hardwareKey(0x50))
        _ = session.typeText(String(repeating: "x", count: 40))
        _ = factory.latest.take()
        let pending = session.pendingTextCount
        XCTAssertGreaterThan(pending, 0)

        session.releaseTouchInput()
        XCTAssertEqual(factory.latest.take(), "", "nothing to let go of")
        XCTAssertEqual(session.modifierStates, [.shift: .locked], "the lock stays")
        XCTAssertEqual(session.pendingTextCount, pending, "the text goes on")
        pass(1, on: session)
        XCTAssertEqual(session.pendingTextCount, 0)
        _ = factory.latest.take()
        session.keyUp(hardwareKeyID(0x50))
        XCTAssertEqual(factory.latest.take(), "Left↑", "the hardware key was still down")
    }

    /// S6. "⌘ sends Ctrl" is switched while a drawn ⌘ is held: it comes up as
    /// what it went down as, once; the next ⌘ is Control.
    func testCommandSendsCtrlSwitchedUnderAHeldDrawnCommand() {
        let session = makeConnectedSession()
        drawnDown(0xE3, on: session)
        pass(0.35, on: session)
        XCTAssertEqual(factory.latest.take(), "Super_L↓")
        var saved = session.server
        saved.vncCommandSendsControl = true
        session.adoptInputSettings(from: saved)
        XCTAssertEqual(factory.latest.take(), "Super_L↑", "up as what went down")
        drawnUp(0xE3, on: session)
        XCTAssertEqual(factory.latest.take(), "", "once")
        drawnDown(0xE3, on: session)
        pass(0.35, on: session)
        drawnUp(0xE3, on: session)
        XCTAssertEqual(factory.latest.take(), "Control_L↓ Control_L↑", "now Control")
    }

    /// S7. The session sleeps until the earlier of the keyboard's deadline
    /// and a waiting drawn modifier's.
    func testTheWakeUpIsTheEarlierOfTheTwoDeadlines() async {
        let session = makeConnectedSession()
        func sleepsFor(_ seconds: TimeInterval) -> Bool {
            clock.sleeping.count == 1 && abs((clock.sleeping.first ?? -1) - seconds) < 1e-6
        }
        session.keyDown(RemoteKeyPress(source: .drawn, usage: 0x4F))
        await settle { sleepsFor(0.4) }
        XCTAssertTrue(sleepsFor(0.4), "the repeat at 0.4: \(clock.sleeping)")

        clock.now = 0.2
        session.modifierKeyDown(RemoteKeyPress(source: .drawn, usage: 0xE2), .option)
        await settle { sleepsFor(0.2) }
        XCTAssertTrue(sleepsFor(0.2), "the repeat at 0.4 comes before the hold at 0.5: \(clock.sleeping)")

        session.keyUp(RemoteKeyPress.ID(source: .drawn, usage: 0x4F))
        await settle { sleepsFor(0.3) }
        XCTAssertTrue(sleepsFor(0.3), "now the hold at 0.5: \(clock.sleeping)")

        clock.now = 0.5
        clock.releaseSleeps()
        await settle { self.factory.latest.text.hasSuffix("Alt_L↓") }
        XCTAssertEqual(factory.latest.take(), "Right↓ Right↑ Alt_L↓", "the wake-up brought it down")
        await settle { self.clock.sleeping.isEmpty }
        XCTAssertEqual(clock.sleeping, [], "nothing more to wake for")
        session.modifierKeyUp(RemoteKeyPress.ID(source: .drawn, usage: 0xE2))
        XCTAssertEqual(factory.latest.take(), "Alt_L↑")
    }

    /// S8. A lock that is on when nothing shows it any more:
    /// `modifiersAreShown = false` sends ⌘'s up at once and nothing else. A
    /// hardware key that is held stays down. Text that is being typed
    /// arrives whole, with no ⌘ in or after it.
    func testALockThatNothingShowsAnyMoreComesUpAndNothingElse() {
        let session = makeConnectedSession()
        drawnTap(0xE3, on: session)
        clock.now += 0.1
        drawnTap(0xE3, on: session)
        session.keyDown(hardwareKey(0x50))
        XCTAssertEqual(factory.latest.take(), "Super_L↓ Left↓", "locked, and a hardware arrow held")
        session.modifiersAreShown = false
        XCTAssertEqual(factory.latest.take(), "Super_L↑", "up at once, and nothing else")
        XCTAssertEqual(session.modifierStates, [:])
        pass(0.5, on: session)
        _ = factory.latest.take()
        session.keyUp(hardwareKeyID(0x50))
        XCTAssertEqual(factory.latest.take(), "Left↑", "the hardware key stayed down until it came up")

        let typing = makeConnectedSession()
        drawnTap(0xE3, on: typing)
        clock.now += 0.1
        drawnTap(0xE3, on: typing)
        _ = typing.typeText(String(repeating: "x", count: 400))
        typing.modifiersAreShown = false
        XCTAssertEqual(typing.modifierStates, [:], "off at once")
        pass(2, on: typing)
        let line = factory.latest.take()
        XCTAssertEqual(count("x↓", in: line), 400, "the whole text")
        XCTAssertTrue(line.hasPrefix("Super_L↓ Super_L↑ x↓"), "taken up for the text")
        XCTAssertFalse(line.dropFirst("Super_L↓ Super_L↑".count).contains("Super"), "and not down again after it")
    }

    /// S9. A lock that still waits behind text when nothing shows it any
    /// more: ⌘ tapped once, and twice, behind 400 characters. All 400 arrive,
    /// ⌘ never does, and the next click is a plain click. With something to
    /// show it (the keyboard comes back) the lock arrives after the text.
    func testATapThatWaitsBehindTextWhenNothingShowsItIsForgotten() {
        for taps in [1, 2] {
            let session = makeConnectedSession()
            _ = session.typeText(String(repeating: "x", count: 400))
            for _ in 0..<taps {
                drawnTap(0xE3, on: session)
                clock.now += 0.1
            }
            XCTAssertEqual(session.modifierStates, [:], "\(taps): the taps wait")
            XCTAssertGreaterThan(session.pendingTextCount, 0, "behind the text")
            session.modifiersAreShown = false
            pass(2, on: session)
            let line = factory.latest.take()
            XCTAssertEqual(count("x↓", in: line), 400, "\(taps): the whole text")
            XCTAssertFalse(line.contains("Super"), "\(taps): Command never reached the host")
            XCTAssertEqual(session.modifierStates, [:])
            session.sendTap(at: CGPoint(x: 9, y: 9))
            session.keyDown(hardwareKey(0x14, "q", "q"))
            session.keyUp(hardwareKeyID(0x14))
            XCTAssertEqual(factory.latest.take(), "P[]@9,9 P[L]@9,9 P[]@9,9 q↓ q↑", "a click is a click and q is q")
        }

        let shown = makeConnectedSession()
        _ = shown.typeText(String(repeating: "x", count: 400))
        drawnTap(0xE3, on: shown)
        clock.now += 0.1
        drawnTap(0xE3, on: shown)
        pass(2, on: shown)
        let line = factory.latest.take()
        XCTAssertEqual(count("x↓", in: line), 400)
        XCTAssertTrue(line.hasSuffix("x↑ Super_L↓"), "then the lock")
        XCTAssertEqual(shown.modifierStates, [.command: .locked], "for the bar or the drawn keyboard to show")
    }

    /// S10. While nothing shows the sticky modifiers a tap arms nothing, the
    /// key bar's or a drawn one; as soon as something does, it does. An armed
    /// ⌘ that a hardware key is using goes off with that key.
    func testWhileNothingShowsThemATapArmsNothing() {
        let session = makeConnectedSession()
        session.modifiersAreShown = false
        session.tapModifier(.command)
        drawnTap(0xE3, on: session)
        XCTAssertEqual(session.modifierStates, [:], "nothing shows it")
        session.modifiersAreShown = true
        clock.now += 1
        drawnTap(0xE3, on: session)
        XCTAssertEqual(session.modifierStates, [.command: .armed], "something shows it")

        session.keyDown(hardwareKey(0x06, "c", "c"))
        XCTAssertEqual(factory.latest.take(), "Super_L↓ c↓")
        session.modifiersAreShown = false
        XCTAssertEqual(factory.latest.take(), "", "a key is using it: both stay down")
        session.keyUp(hardwareKeyID(0x06))
        XCTAssertEqual(factory.latest.take(), "c↑ Super_L↑", "and come up together")
        XCTAssertEqual(session.modifierStates, [:])
    }
}
