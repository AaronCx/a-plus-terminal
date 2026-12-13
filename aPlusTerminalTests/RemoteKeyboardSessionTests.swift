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
