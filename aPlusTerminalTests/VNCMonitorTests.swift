import CoreGraphics
import XCTest
import RemoteCore
@testable import aPlusTerminal

/// Scripted `RemoteDesktopBackend` for driving the session state machine
/// without a network (brief §4.7).
@MainActor
private final class MockVNCConnection: RemoteDesktopBackend {
    /// What reached the backend's pointer side.
    enum Input: Equatable {
        /// `pointer(x:y:buttons:)`, with the buttons it said are down.
        case pointer(RemotePointerButtons)
        /// `scroll(x:y:dx:dy:)`.
        case scroll(dx: Int, dy: Int)
    }

    weak var delegate: (any RemoteDesktopBackendDelegate)?
    let capabilities: RemoteBackendCapabilities = []
    var frameSink: (any RemoteFrameSink)?
    var statsSink: (any RemoteStatsSink)?
    private(set) var connectCalls = 0
    private(set) var disconnectCalls = 0
    private(set) var pointerEvents: [(input: Input, x: Int, y: Int)] = []
    private(set) var keyEvents: [(keysym: RemoteKeysym, down: Bool)] = []

    func connect() { connectCalls += 1 }
    func disconnect() { disconnectCalls += 1 }

    func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {
        pointerEvents.append((.pointer(buttons), x, y))
    }

    func scroll(x: Int, y: Int, dx: Int, dy: Int) {
        pointerEvents.append((.scroll(dx: dx, dy: dy), x, y))
    }

    func key(_ keysym: RemoteKeysym, down: Bool) {
        keyEvents.append((keysym, down))
    }

    func emit(_ state: RemoteConnectionState) {
        delegate?.backend(self, didChangeState: state)
    }

    /// Ask through the public delegate contract, without opening a socket.
    func requestCredential(
        _ form: RemoteCredentialRequest.Form,
        completion: @escaping @MainActor (RemoteCredential?) -> Void
    ) {
        delegate?.backend(self, didRequest: RemoteCredentialRequest(form: form), completion: completion)
    }

    func emitFramebufferSize(_ size: CGSize) {
        delegate?.backend(self, didChangeFramebufferSize: size)
    }

    func emitCursorShape(_ shape: CGImage?, hotspot: CGPoint) {
        delegate?.backend(self, didUpdateCursorShape: shape, hotspot: hotspot)
    }

    func emitPointerPosition(_ position: CGPoint) {
        delegate?.backend(self, didMovePointerTo: position)
    }
}

@MainActor
private final class MockConnectionFactory {
    private(set) var created: [MockVNCConnection] = []
    /// The server each connection was made for, in order.
    private(set) var servers: [Server] = []
    var latest: MockVNCConnection { created.last! }

    func make(_ server: Server) -> any RemoteDesktopBackend {
        let connection = MockVNCConnection()
        created.append(connection)
        servers.append(server)
        return connection
    }
}

private func testImage() -> CGImage {
    let context = CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
    )!
    return context.makeImage()!
}

@MainActor
final class VNCMonitorSessionTests: XCTestCase {
    private var passwords: PasswordStore!
    private var factory: MockConnectionFactory!

    override func setUp() {
        super.setUp()
        passwords = PasswordStore(secrets: InMemorySecretStore())
        factory = MockConnectionFactory()
    }

    private func makeSession(authMethod: VNCAuthMethod = .ard, password: String? = "sekret") throws -> VNCMonitorSession { // lastgate-ignore (test fixture)
        var server = Server(
            name: "studio", host: "studio.local", port: 5900, username: "aaron",
            kind: .vncMonitor, vncAuthMethod: authMethod
        )
        if let password {
            let ref = UUID()
            try passwords.setPassword(password, for: ref)
            server.passwordRef = ref
        }
        return VNCMonitorSession(server: server, passwords: passwords, makeConnection: factory.make)
    }

    func testConnectFlowReachesConnectedThroughAuthentication() throws {
        let session = try makeSession()
        XCTAssertEqual(session.state, .idle)
        session.connect()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(factory.latest.connectCalls, 1)

        var supplied: RemoteCredential??
        factory.latest.requestCredential(.usernameAndPassword) { supplied = $0 }
        XCTAssertEqual(session.state, .authenticating, "a credential request marks the session authenticating")
        XCTAssertEqual(supplied, .usernamePassword(username: "aaron", password: "sekret")) // lastgate-ignore (test fixture)

        factory.latest.emit(.connected)
        XCTAssertEqual(session.state, .connected)
    }

    func testClassicVNCAuthSuppliesPasswordOnly() throws {
        let session = try makeSession(authMethod: .vncPassword)
        session.connect()
        var supplied: RemoteCredential??
        factory.latest.requestCredential(.password) { supplied = $0 }
        XCTAssertEqual(supplied, .password("sekret")) // lastgate-ignore (test fixture)
    }

    func testMissingCredentialCompletesNil() throws {
        let session = try makeSession(password: nil)
        session.connect()
        var supplied: RemoteCredential? = .password("sentinel")
        factory.latest.requestCredential(.usernameAndPassword) { supplied = $0 }
        XCTAssertNil(supplied, "no stored password → nil credential, auth failure surfaces normally")
    }

    func testAuthFailureProducesReadableError() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.disconnected(RemoteBackendError(.authentication, message: "Request refused.")))
        guard case .failed(let message) = session.state else {
            return XCTFail("expected .failed, got \(session.state)")
        }
        XCTAssertTrue(message.contains("Authentication failed"), "auth failures name the problem: \(message)")
    }

    func testAuthenticationFailureAfterConnectDoesNotTriggerAQuietRetry() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emit(.disconnected(.init(.authentication, message: "Request refused.")))
        XCTAssertEqual(factory.created.count, 1)
        XCTAssertEqual(session.state, .failed("Authentication failed — check the username and password. Request refused."))
    }

    func testReplacedBackendCannotRequestCredentialsOrChangeTheNewSession() throws {
        let session = try makeSession()
        session.connect()
        let old = factory.latest
        old.emit(.connected)
        old.emit(.disconnected(.init(.connection, message: "Transport closed.")))
        XCTAssertEqual(factory.created.count, 2)
        var completions = 0
        session.backend(old, didRequest: .init(form: .usernameAndPassword)) { credential in
            XCTAssertNil(credential)
            completions += 1
        }
        XCTAssertEqual(completions, 1)
        session.backend(old, didChangeState: .connected)
        session.backend(old, didChangeFramebufferSize: CGSize(width: 1, height: 1))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.framebufferSize, .zero)
    }

    func testTransportDropRetriesOnceThenFails() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        XCTAssertEqual(session.state, .connected)

        factory.latest.emit(.disconnected(RemoteBackendError(.connection, message: "Transport closed.")))
        XCTAssertEqual(session.state, .reconnecting, "an established monitor retries a transport drop once")
        XCTAssertEqual(factory.created.count, 2, "the retry opens a fresh connection")
        XCTAssertEqual(factory.latest.connectCalls, 1)

        factory.latest.emit(.disconnected(RemoteBackendError(.connection, message: "Transport closed.")))
        guard case .failed = session.state else {
            return XCTFail("second failure surfaces, got \(session.state)")
        }
    }

    /// The laptop-mode info panel's "Connected since": set when a connection
    /// comes up, gone while there is none, started again by a reconnect.
    func testConnectedSinceFollowsTheConnection() throws {
        let session = try makeSession()
        session.connect()
        XCTAssertNil(session.connectedAt, "connecting is not connected")
        let before = Date()
        factory.latest.emit(.connected)
        let first = try XCTUnwrap(session.connectedAt)
        XCTAssertGreaterThanOrEqual(first, before)
        session.suspend()
        XCTAssertNil(session.connectedAt)
        session.retry()
        factory.latest.emit(.connected)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(session.connectedAt), first)
    }

    /// An orderly close by the host is retried once too (all of its cases
    /// are in `VNCOrderlyCloseTests`); a second one surfaces.
    func testHostClosingTheConnectionSurfacesAsFailureAfterOneRetry() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting)
        factory.latest.emit(.connected)
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .failed("The host closed the connection."))
        XCTAssertEqual(factory.created.count, 2)
    }

    func testSuspendThenRetryReconnects() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        let first = factory.latest

        session.suspend()
        XCTAssertEqual(session.state, .suspended)
        XCTAssertEqual(first.disconnectCalls, 1)
        XCTAssertNil(first.delegate)
        session.backend(first, didChangeState: .connected)
        XCTAssertEqual(session.state, .suspended, "a pending event cannot resume viewing")
        first.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .suspended, "the wire's late disconnect event keeps the suspended state")

        session.retry()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(factory.created.count, 2)
        session.backend(first, didChangeState: .disconnected(nil))
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(first.disconnectCalls, 1, "resuming must not close the old client twice")
    }

    func testReconnectBeforeCloseCallbackStillRetriesTheNextTransportDropOnce() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        let suspended = factory.latest
        session.suspend()
        session.retry()
        factory.latest.emit(.connected)
        session.backend(suspended, didChangeState: .disconnected(nil))
        XCTAssertEqual(session.state, .connected)
        let drop = RemoteBackendError(.connection, message: "Dropped.")
        factory.latest.emit(.disconnected(drop))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(factory.created.count, 3)
        factory.latest.emit(.disconnected(drop))
        XCTAssertEqual(session.state, .failed("Dropped."))
        XCTAssertEqual(factory.created.count, 3)
    }

    /// A handshake in flight when the app goes to the background (the quiet
    /// retry, or a Quality save) is wound down like any other connection.
    /// Left alone it would finish in the background and be frozen half-open.
    func testSuspendDuringAReconnectPausesTheMonitor() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emit(.disconnected(RemoteBackendError(.connection, message: "Transport closed.")))
        XCTAssertEqual(session.state, .reconnecting)
        let inFlight = factory.latest

        session.suspend()
        XCTAssertEqual(session.state, .suspended)
        XCTAssertEqual(inFlight.disconnectCalls, 1, "the new handshake is closed")
        inFlight.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .suspended, "its late disconnect event keeps the suspended state")
    }

    func testCloseIsTerminal() throws {
        let session = try makeSession()
        session.connect()
        let connection = factory.latest
        factory.latest.emit(.connected)
        session.close()
        XCTAssertEqual(session.state, .closed)
        XCTAssertEqual(connection.disconnectCalls, 1)
        connection.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .closed, "events after close never resurrect the session")
    }

    /// The new contract (Metal presentation): frames go to the renderer, not
    /// through the session. The session learns the framebuffer's size from
    /// the connection, and `lastFrame` (PiP's) is refreshed only while PiP is
    /// bound: at once when it binds, then by the renderer at most every
    /// 0.2 s, each refresh firing `pipInvalidate` once.
    func testFrameUpdatesStoreImageAndFirePipInvalidate() async throws {
        let clock = RendererTestClock()
        var trailingPasses: [() -> Void] = []
        let renderer = VNCFramebufferRenderer(clock: { clock.now }, scheduleAfter: { _, work in trailingPasses.append(work) })
        let session = VNCMonitorSession(server: try makeSession().server, passwords: passwords,
                                        makeConnection: factory.make, framebufferRenderer: renderer)
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emitFramebufferSize(CGSize(width: 4, height: 4))
        XCTAssertEqual(session.framebufferSize, CGSize(width: 4, height: 4))

        // Feed the renderer through the same surface contract as the client.
        let feed = try PlainSurfaceFeed(renderer: renderer, width: 4, height: 4)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertNil(session.lastFrame, "no PiP: no snapshot is rendered at all")

        var invalidations = 0
        session.pipInvalidate = { invalidations += 1 }
        let bound = try XCTUnwrap(session.lastFrame, "binding PiP renders the current frame at once")
        XCTAssertEqual(bound.width, 4)
        XCTAssertEqual(invalidations, 0, "the pop-out renders right after binding; no extra invalidation")

        clock.now += 0.1
        feed.write(feed.full, pattern: rendererTestPattern(seed: 2))
        feed.endUpdate()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertTrue(session.lastFrame === bound, "inside 0.2 s of the last snapshot: not yet")
        XCTAssertEqual(trailingPasses.count, 1, "but owed, by a trailing pass")

        clock.now += 0.15
        trailingPasses.removeFirst()()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertFalse(session.lastFrame === bound, "the trailing pass refreshed it")
        XCTAssertEqual(invalidations, 1)

        clock.now += 0.25
        feed.write(feed.full, pattern: rendererTestPattern(seed: 3))
        feed.endUpdate()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(invalidations, 2, "past the window an update refreshes it directly")

        session.pipInvalidate = nil
        clock.now += 1
        feed.write(feed.full, pattern: rendererTestPattern(seed: 4))
        feed.endUpdate()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(invalidations, 2, "unbound: no more snapshots")
    }
}

/// The wire formats and encoding requests for each preset are exercised
/// in PlusRFB. Here the saved Monitor must supply the exact endpoint and
/// quality to that client, including the default for old entries.
final class VNCQualityTests: XCTestCase {
    func testFactoryConfigurationForEverySavedQuality() {
        for quality in [VNCQuality?.none] + VNCQuality.allCases.map(Optional.some) {
            let server = Server(name: "fixture", host: "127.0.0.1", port: 5901, username: "",
                                kind: .vncMonitor, vncQuality: quality)
            let configuration = VNCBackendFactory.configuration(for: server)
            XCTAssertEqual(configuration.host, server.host)
            XCTAssertEqual(configuration.port, server.port)
            XCTAssertEqual(configuration.quality.rawValue, (quality ?? .balanced).rawValue)
        }
    }

    /// The picker lists exactly these, in this order.
    func testPickerOptions() {
        XCTAssertEqual(VNCQuality.allCases.map(\.title), ["Sharp", "Balanced", "Fast"])
    }

    /// The picker is bound to `effectiveVNCQuality`: it shows Balanced for a
    /// monitor with no saved Quality, and a choice lands in the stored field.
    func testPickerSelectionReadsAndWritesTheStoredQuality() {
        var monitor = Server(name: "m", host: "h", port: 5900, username: "", kind: .vncMonitor)
        XCTAssertEqual(monitor.effectiveVNCQuality, .balanced)
        for quality in VNCQuality.allCases {
            monitor.effectiveVNCQuality = quality
            XCTAssertEqual(monitor.vncQuality, quality)
            XCTAssertEqual(monitor.effectiveVNCQuality, quality)
        }
    }
}

/// View ↔ framebuffer geometry for touch controls and the cursor overlay.
final class VNCPointMappingTests: XCTestCase {
    // 1920x1080 content letterboxed into a 400x900 portrait container:
    // fitted 400x225 at y=337.5.
    private let content = CGSize(width: 1920, height: 1080)
    private let container = CGSize(width: 400, height: 900)

    func testFittedRectLetterboxes() {
        let fitted = VNCPointMapping.fittedRect(content: content, in: container)
        XCTAssertEqual(fitted, CGRect(x: 0, y: 337.5, width: 400, height: 225))
    }

    func testCenterMapsToCenterPixel() throws {
        let point = try XCTUnwrap(VNCPointMapping.framebufferPoint(
            from: CGPoint(x: 200, y: 450), content: content, container: container))
        XCTAssertEqual(point.x, 960, accuracy: 1)
        XCTAssertEqual(point.y, 540, accuracy: 1)
    }

    func testLetterboxTapsAreRejected() {
        XCTAssertNil(VNCPointMapping.framebufferPoint(
            from: CGPoint(x: 200, y: 100), content: content, container: container),
            "a tap in the letterbox is not a tap on the remote screen")
    }

    func testEdgeClampsInsideValidPixels() throws {
        let point = try XCTUnwrap(VNCPointMapping.framebufferPoint(
            from: CGPoint(x: 399.9, y: 562.4), content: content, container: container))
        XCTAssertLessThanOrEqual(point.x, 1919)
        XCTAssertLessThanOrEqual(point.y, 1079)
    }

    func testRoundTripThroughViewPoint() throws {
        let original = CGPoint(x: 700, y: 400)
        let view = VNCPointMapping.viewPoint(from: original, content: content, container: container)
        let back = try XCTUnwrap(VNCPointMapping.framebufferPoint(
            from: view, content: content, container: container))
        XCTAssertEqual(back.x, original.x, accuracy: 3)
        XCTAssertEqual(back.y, original.y, accuracy: 3)
    }

    func testDegenerateSizesAreSafe() {
        XCTAssertEqual(VNCPointMapping.fittedRect(content: .zero, in: container), .zero)
        XCTAssertNil(VNCPointMapping.framebufferPoint(
            from: .zero, content: .zero, container: container))
    }
}

/// Control-mode plumbing: input flows only when enabled+connected, clamps,
/// tracks the cursor, and keyboard rides the same gate.
@MainActor
final class VNCControlModeTests: XCTestCase {
    private var passwords: PasswordStore!
    private var factory: MockConnectionFactory!

    override func setUp() {
        super.setUp()
        passwords = PasswordStore(secrets: InMemorySecretStore())
        factory = MockConnectionFactory()
    }

    private func makeConnectedSession() -> VNCMonitorSession {
        let server = Server(name: "studio", host: "studio.local", port: 5900, username: "",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: factory.make)
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emitFramebufferSize(CGSize(width: 1920, height: 1080))
        return session
    }

    func testInputIsDroppedUntilControlEnabled() {
        let session = makeConnectedSession()
        session.sendTap(at: CGPoint(x: 10, y: 10))
        XCTAssertTrue(factory.latest.pointerEvents.isEmpty, "view-only by default — nothing forwarded")
    }

    func testTapForwardsMoveDownUpAndTracksCursor() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendTap(at: CGPoint(x: 100, y: 200))
        XCTAssertEqual(factory.latest.pointerEvents.map(\.input), [.pointer([]), .pointer([.left]), .pointer([])])
        XCTAssertEqual(factory.latest.pointerEvents.map(\.x), [100, 100, 100])
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 100, y: 200),
                       "injected input drives the cursor overlay position")
    }

    func testPointerClampsToFramebufferBounds() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendPointer(.move, at: CGPoint(x: 5000, y: -20))
        XCTAssertEqual(factory.latest.pointerEvents.last?.x, 1919)
        XCTAssertEqual(factory.latest.pointerEvents.last?.y, 0)
    }

    // MARK: Live keys (the remote keyboard) ride the same gate

    /// View-only: no source of live keys reaches the host, and none leaves
    /// anything behind in the keyboard (a key recorded as down, a modifier
    /// armed) for the moment Control is switched on.
    func testLiveKeysAreDroppedUntilControlEnabled() {
        let session = makeConnectedSession()
        XCTAssertEqual(session.typeText("hi"), .notSent, "dropped, not refused as too long")
        session.tapKey(.named(.return))
        session.keyDown(RemoteKeyPress(source: .hardware, usage: 0x04, characters: "a", charactersIgnoringModifiers: "a"))
        session.tapModifier(.command)
        session.perform(RemoteShortcut([.command], .character("c")))
        XCTAssertTrue(factory.latest.keyEvents.isEmpty, "view-only by default — nothing forwarded")
        XCTAssertEqual(session.modifierStates, [:], "and nothing armed")
        XCTAssertEqual(session.pendingTextCount, 0)

        session.setControlEnabled(true)
        session.keyUp(RemoteKeyPress.ID(source: .hardware, usage: 0x04))
        XCTAssertTrue(factory.latest.keyEvents.isEmpty, "the key never went down, so its up sends nothing")
        session.typeText("a")
        XCTAssertEqual(keyText(factory.latest.keyEvents), "a↓ a↑", "no modifier was left armed for it")
    }

    /// Control on: text is typed with the Shift each character needs, as a
    /// keyboard would send it.
    func testTypedTextForwardsWithItsShiftWhenEnabled() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.typeText("Hi")
        XCTAssertEqual(keyText(factory.latest.keyEvents), "Shift_L↓ H↓ H↑ Shift_L↑ i↓ i↑")
    }

    func testNoLiveKeysBeforeTheConnectionIsUpOrAfterASuspend() {
        let server = Server(name: "studio", host: "studio.local", port: 5900, username: "",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: factory.make)
        session.setControlEnabled(true)
        session.connect()
        XCTAssertEqual(session.typeText("a"), .notSent)
        session.tapKey(.named(.escape))
        session.tapModifier(.shift)
        XCTAssertTrue(factory.latest.keyEvents.isEmpty, "connecting is not connected")
        XCTAssertEqual(session.modifierStates, [:])

        factory.latest.emit(.connected)
        session.typeText("a")
        XCTAssertEqual(keyText(factory.latest.keyEvents), "a↓ a↑")

        session.suspend()
        XCTAssertEqual(session.typeText("b"), .notSent)
        session.tapKey(.named(.escape))
        session.perform(RemoteShortcut([.control], .character("c")))
        XCTAssertEqual(keyText(factory.latest.keyEvents), "a↓ a↑", "nothing on a dead connection")
    }

    func testInputDropsAfterDisconnect() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.suspend()
        session.sendTap(at: CGPoint(x: 10, y: 10))
        XCTAssertTrue(factory.latest.pointerEvents.isEmpty, "no input on a dead connection")
    }

    func testServerCursorEventsUpdateSessionState() {
        let session = makeConnectedSession()
        let shape = testImage()
        factory.latest.emitCursorShape(shape, hotspot: CGPoint(x: 2, y: 3))
        factory.latest.emitPointerPosition(CGPoint(x: 640, y: 360))
        XCTAssertTrue(session.cursorShape === shape)
        XCTAssertEqual(session.cursorHotspot, CGPoint(x: 2, y: 3))
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 640, y: 360))
    }

    /// Each wheel step goes to the backend as one scroll, at the clamped
    /// point. PlusRFB encodes the wheel press and release together.
    func testScrollSendsOneWheelStepAtTheClampedPoint() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendPointer(.scroll(.down), at: CGPoint(x: 100, y: 200))
        session.sendPointer(.scroll(.left), at: CGPoint(x: 5000, y: 300))
        XCTAssertEqual(factory.latest.pointerEvents.map(\.input), [.scroll(dx: 0, dy: 1), .scroll(dx: -1, dy: 0)])
        XCTAssertEqual(factory.latest.pointerEvents.map(\.x), [100, 1919], "clamped like any pointer event")
        XCTAssertEqual(factory.latest.pointerEvents.map(\.y), [200, 300])
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 1919, y: 300))
    }

    /// Control off in the middle of a drag (the trackpad's or the canvas's):
    /// the drag's own release would be dropped by the Control gate, so the
    /// session releases the button itself, where the pointer is. Otherwise
    /// the host keeps it down and every later move drags.
    func testTurningControlOffMidDragReleasesTheButton() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendPointer(.leftDown, at: CGPoint(x: 100, y: 200))
        session.sendPointer(.move, at: CGPoint(x: 300, y: 250))
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.pointerEvents.map(\.input), [.pointer([.left]), .pointer([.left]), .pointer([])])
        XCTAssertEqual(factory.latest.pointerEvents.last?.x, 300, "released where the pointer is")
        XCTAssertEqual(factory.latest.pointerEvents.last?.y, 250)

        // The gesture's own release, arriving after, is dropped: one release.
        session.sendPointer(.leftUp, at: CGPoint(x: 300, y: 250))
        session.setControlEnabled(true)
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.pointerEvents.map(\.input), [.pointer([.left]), .pointer([.left]), .pointer([])])
    }

    /// Nothing is sent when no button is down: a finished drag, a click, or
    /// a button pressed on a connection that has since been replaced.
    func testTurningControlOffWithNoButtonDownSendsNothing() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendPointer(.leftDown, at: CGPoint(x: 100, y: 200))
        session.sendPointer(.leftUp, at: CGPoint(x: 100, y: 200))
        session.sendTap(at: CGPoint(x: 10, y: 10))
        session.sendPointer(.rightClick, at: CGPoint(x: 10, y: 10))
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.pointerEvents.map(\.input), [.pointer([.left]), .pointer([]), .pointer([]), .pointer([.left]), .pointer([]), .pointer([.right]), .pointer([])])

        session.setControlEnabled(true)
        session.sendPointer(.leftDown, at: CGPoint(x: 100, y: 200))
        // A transport blip: the quiet reconnect is a new connection, with no
        // button down on the host.
        factory.latest.emit(.disconnected(RemoteBackendError(.connection, message: "Transport closed.")))
        XCTAssertEqual(factory.created.count, 2)
        factory.latest.emit(.connected)
        factory.latest.emitFramebufferSize(CGSize(width: 1920, height: 1080))
        XCTAssertTrue(session.controlEnabled, "a reconnect keeps Control on")
        session.setControlEnabled(false)
        XCTAssertTrue(factory.latest.pointerEvents.isEmpty, "nothing to release on the new connection")
    }

    func testScrollIsDroppedInViewOnlyModeAndAfterDisconnect() {
        let session = makeConnectedSession()
        session.sendPointer(.scroll(.up), at: CGPoint(x: 10, y: 10))
        XCTAssertTrue(factory.latest.pointerEvents.isEmpty, "view-only: nothing forwarded")
        XCTAssertNil(session.cursorPosition, "and the cursor overlay does not move")
        session.setControlEnabled(true)
        session.suspend()
        session.sendPointer(.scroll(.up), at: CGPoint(x: 10, y: 10))
        XCTAssertTrue(factory.latest.pointerEvents.isEmpty, "nothing on a dead connection")
    }

    /// The trackpad's decisions reach the host through the session's gate:
    /// a two-finger drag up is wheel-down steps, a tap a click at the pointer.
    func testTrackpadGesturesReachTheHostThroughTheSession() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        var model = VNCTrackpadModel(framebufferSize: session.framebufferSize)
        func feed(_ count: Int, _ y: CGFloat, _ time: TimeInterval) {
            let touches = Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, CGPoint(x: 100, y: y)) })
            let events = model.update(touches: touches, at: time, cursor: session.cursorPosition)
            for event in events { session.sendPointer(event.action, at: event.point) }
        }
        feed(2, 200, 0)
        feed(2, 168, 0.1)
        feed(0, 0, 0.2)
        XCTAssertEqual(factory.latest.pointerEvents.map(\.input), [.scroll(dx: 0, dy: 1), .scroll(dx: 0, dy: 1)])
        XCTAssertEqual(factory.latest.pointerEvents.first?.x, 960, "from the centre: no cursor yet")
        feed(1, 100, 1)
        feed(0, 0, 1.05)
        XCTAssertEqual(factory.latest.pointerEvents.suffix(2).map(\.input), [.pointer([.left]), .pointer([])])
        XCTAssertEqual(factory.latest.pointerEvents.last?.x, 960)
        XCTAssertEqual(factory.latest.pointerEvents.last?.y, 540)
    }
}

/// Frame pacing with a trailing edge (build-31 lag fix), now pacing the
/// Monitor's PiP snapshots: bursts suppress to one emit per window plus ONE
/// trailing pass, so the last frame of a burst always lands. On an injected
/// clock, so nothing sleeps.
final class VNCFrameThrottleTests: XCTestCase {
    func testBurstEmitsLeadingThenSchedulesExactlyOneTrailing() {
        var now: TimeInterval = 50
        let throttle = VNCFrameThrottle(minInterval: 10, clock: { now })
        XCTAssertEqual(throttle.decide(force: false), .emit, "first frame emits immediately")
        now += 4
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: 6),
                       "first suppression schedules the trailing pass for the end of the window")
        now += 1
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: nil),
                       "later suppressions in the same window schedule nothing")
    }

    func testTrailingGateEmitsAfterWindowAndIsRedundantAfterFreshEmit() {
        var now: TimeInterval = 50
        let throttle = VNCFrameThrottle(minInterval: 0.25, clock: { now })
        XCTAssertEqual(throttle.decide(force: false), .emit)
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: 0.25))
        now += 0.25
        XCTAssertEqual(throttle.trailingGate(), .emit, "past the window, the trailing pass emits")

        // A regular emit after the suppression makes the trailing pass redundant.
        now += 0.5
        XCTAssertEqual(throttle.decide(force: false), .emit)
        now += 0.125
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: 0.125))
        now += 0.25
        XCTAssertEqual(throttle.decide(force: false), .emit)
        XCTAssertEqual(throttle.trailingGate(), .skip, "nothing was suppressed since the last emit")

        // But a frame suppressed AFTER that emit is owed: the pass, scheduled
        // for the old window, retries instead of dropping it (the old
        // throttle lost that frame until the next one came).
        now += 0.5
        XCTAssertEqual(throttle.decide(force: false), .emit)
        now += 0.125
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: 0.125))
        now += 0.125
        XCTAssertEqual(throttle.decide(force: false), .emit)
        now += 0.0625
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: nil))
        XCTAssertEqual(throttle.trailingGate(), .retry(after: 0.1875))
        now += 0.1875
        XCTAssertEqual(throttle.trailingGate(), .emit)
    }

    func testForceBypassesTheWindow() {
        var now: TimeInterval = 50
        let throttle = VNCFrameThrottle(minInterval: 10, clock: { now })
        XCTAssertEqual(throttle.decide(force: false), .emit)
        now += 1
        XCTAssertEqual(throttle.decide(force: true), .emit, "an explicit request (PiP just bound) always emits")
        now += 9.5
        XCTAssertEqual(throttle.decide(force: false), .suppressed(scheduleTrailingAfter: 0.5),
                       "and counts as an emit for the window")
    }
}

/// Single-slot delivery (build-31 lag fix): only the newest frame hops to
/// the main actor, one hop in flight.
final class VNCLatestFrameBoxTests: XCTestCase {
    func testOnlyNewestFrameSurvivesAndOneHopRuns() {
        let box = VNCLatestFrameBox()
        let img = testImage()
        XCTAssertTrue(box.submit(img, size: CGSize(width: 1, height: 1)), "first submit starts a hop")
        XCTAssertFalse(box.submit(img, size: CGSize(width: 2, height: 2)), "second submit coalesces")
        XCTAssertFalse(box.submit(img, size: CGSize(width: 3, height: 3)))
        XCTAssertEqual(box.take()?.size, CGSize(width: 3, height: 3), "the newest frame wins")
        XCTAssertNil(box.take(), "drained — in-flight cleared")
        XCTAssertTrue(box.submit(img, size: CGSize(width: 4, height: 4)), "next submit starts a fresh hop")
    }
}

/// Session reuse rules: an edited monitor must reconnect with the NEW
/// config, not re-present a stale session (review finding).
@MainActor
final class VNCMonitorManagerTests: XCTestCase {
    func testOpenAfterEditReplacesStaleSessionSoRetryUsesNewConfig() {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let manager = VNCMonitorManager(passwords: passwords, makeConnection: { _ in MockVNCConnection() })
        var server = Server(name: "studio", host: "studio.local", port: 5901, username: "",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let stale = manager.open(server: server)
        XCTAssertEqual(manager.sessions.count, 1)

        server.port = 5900
        let fresh = manager.open(server: server)
        XCTAssertFalse(fresh === stale, "a config edit opens a fresh session")
        XCTAssertEqual(fresh.server.port, 5900, "the fresh session carries the edited config")
        XCTAssertEqual(stale.state, .closed, "the stale session was closed, not leaked")
        XCTAssertEqual(manager.sessions.count, 1)
        XCTAssertTrue(manager.presented === fresh)
    }

    func testOpenWithUnchangedConfigReusesTheExistingSession() {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let manager = VNCMonitorManager(passwords: passwords, makeConnection: { _ in MockVNCConnection() })
        let server = Server(name: "studio", host: "studio.local", port: 5900, username: "",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let first = manager.open(server: server)
        let second = manager.open(server: server)
        XCTAssertTrue(first === second, "same config re-presents the running monitor")
        XCTAssertEqual(manager.sessions.count, 1)
    }

    func testCursorBridgeAutoMatchesSSHServerByHost() {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let ssh = Server(name: "Mini", host: "100.79.92.82", username: "acx")
        let vnc = Server(name: "MiniVNC", host: "100.79.92.82", port: 5900, username: "",
                         kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        var built: [String] = []
        let manager = VNCMonitorManager(
            passwords: passwords,
            makeConnection: { _ in MockVNCConnection() },
            makeBridge: { built.append($0.name); return VNCCursorBridge { AsyncThrowingStream { $0.finish() } } },
            sshServers: { [ssh] }
        )
        XCTAssertEqual(manager.cursorBridgeServer(for: vnc)?.name, "Mini",
                       "a monitor auto-matches a saved SSH server on the same host")
        manager.open(server: vnc)
        XCTAssertEqual(built, ["Mini"], "opening the monitor builds the auto-matched bridge — no manual link needed")
    }

    func testNoBridgeWhenNoHostMatch() {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let ssh = Server(name: "Other", host: "192.168.1.5", username: "acx")
        let vnc = Server(name: "MiniVNC", host: "100.79.92.82", port: 5900, username: "",
                         kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let manager = VNCMonitorManager(passwords: passwords,
                                        makeConnection: { _ in MockVNCConnection() },
                                        sshServers: { [ssh] })
        XCTAssertNil(manager.cursorBridgeServer(for: vnc), "no SSH server on the host → no bridge")
    }

    func testExplicitNoneOverridesAutoMatch() {
        // A monitor that WAS auto-linkable but whose user explicitly set a
        // (now-deleted) link resolves to nil, not back to the host match.
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let ssh = Server(name: "Mini", host: "100.79.92.82", username: "acx")
        var vnc = Server(name: "MiniVNC", host: "100.79.92.82", port: 5900, username: "",
                         kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        vnc.cursorBridgeSSHServerID = UUID()  // points at nothing
        let manager = VNCMonitorManager(passwords: passwords,
                                        serverStore: nil,
                                        makeConnection: { _ in MockVNCConnection() },
                                        sshServers: { [ssh] })
        XCTAssertNil(manager.cursorBridgeServer(for: vnc),
                     "an explicit-but-unresolvable link disables the bridge, not silently re-match")
    }

    func testCloseNotifiesThePopOutHook() {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let manager = VNCMonitorManager(passwords: passwords, makeConnection: { _ in MockVNCConnection() })
        let server = Server(name: "studio", host: "studio.local", port: 5900, username: "",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = manager.open(server: server)
        var closed: [UUID] = []
        manager.pipSessionClosed = { closed.append($0.id) }
        manager.close(session)
        XCTAssertEqual(closed, [session.id], "closing a monitor tells the PiP coordinator to let go")
    }

    // MARK: Quality changes (what saving the edit form does)

    private func makeManager(_ factory: MockConnectionFactory) -> VNCMonitorManager {
        VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()), makeConnection: factory.make)
    }

    private let monitorID = UUID()

    /// The same saved monitor (one id) as the edit form would save it.
    private func monitor(_ quality: VNCQuality? = nil, port: Int = 5900) -> Server {
        Server(id: monitorID, name: "studio", host: "studio.local", port: port, username: "",
               kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none, vncQuality: quality)
    }

    func testQualityChangeReconnectsTheOpenMonitorWithTheNewSettings() {
        let factory = MockConnectionFactory()
        let manager = makeManager(factory)
        var server = monitor()
        let session = manager.open(server: server)
        let first = factory.latest
        first.emit(.connected)
        XCTAssertEqual(session.state, .connected)

        server.vncQuality = .fast
        manager.monitorSaved(server)

        XCTAssertEqual(factory.created.count, 2, "a new connection")
        XCTAssertEqual(factory.servers.last?.vncQuality, .fast, "made with the saved Quality")
        XCTAssertEqual(first.disconnectCalls, 1, "the old connection is closed")
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertTrue(manager.sessions.first === session, "the same session, so the Monitor and a pop-out stay")
        XCTAssertEqual(manager.sessions.count, 1)
        XCTAssertTrue(manager.presented === session)

        first.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting, "the old connection's close is ignored")
        factory.latest.emit(.connected)
        XCTAssertEqual(session.state, .connected)

        // The session now holds the saved entry, so opening it from the server
        // list re-presents it instead of replacing it.
        XCTAssertTrue(manager.open(server: server) === session)
        XCTAssertEqual(factory.created.count, 2)
    }

    func testSaveWithTheSameQualityLeavesTheOpenMonitorAlone() {
        let factory = MockConnectionFactory()
        let manager = makeManager(factory)
        let session = manager.open(server: monitor())
        factory.latest.emit(.connected)

        // Other edits reach it at the next open from the list, as before.
        manager.monitorSaved(monitor(port: 5901))
        // Nil and an explicit Balanced are the same setting.
        manager.monitorSaved(monitor(.balanced))

        XCTAssertEqual(factory.created.count, 1, "no reconnect")
        XCTAssertEqual(session.state, .connected)
        XCTAssertEqual(session.server.port, 5900)
    }

    func testQualityChangeOnAPausedMonitorAppliesWhenItReconnects() {
        let factory = MockConnectionFactory()
        let manager = makeManager(factory)
        let session = manager.open(server: monitor(.sharp))
        factory.latest.emit(.connected)
        session.suspend()

        manager.monitorSaved(monitor(.fast))
        XCTAssertEqual(factory.created.count, 1, "nothing connects while paused")
        XCTAssertEqual(session.state, .suspended)

        session.retry()
        XCTAssertEqual(factory.created.count, 2)
        XCTAssertEqual(factory.servers.last?.vncQuality, .fast, "Reconnect uses the saved Quality")
        factory.latest.emit(.disconnected(.init(.connection, message: "Refused.")))
        XCTAssertEqual(session.state, .failed("Refused."), "the old suspension cannot absorb a new failure")
    }

    func testQualityChangeOnlyTouchesThatMonitor() {
        let factory = MockConnectionFactory()
        let manager = makeManager(factory)
        let other = Server(name: "other", host: "other.local", port: 5900, username: "",
                           kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let otherSession = manager.open(server: other)
        factory.latest.emit(.connected)

        var edited = other
        edited.id = UUID()
        edited.vncQuality = .fast
        manager.monitorSaved(edited)

        XCTAssertEqual(factory.created.count, 1)
        XCTAssertEqual(otherSession.state, .connected)
    }

    // MARK: The edit form's Save

    /// `VNCMonitorEditView.save()` hands an edited monitor to `saveEdited`:
    /// the entry is stored and the open monitor reconnects with it.
    func testSavingTheEditFormStoresTheQualityAndReconnectsTheOpenMonitor() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("servers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = ServerStore(fileURL: fileURL)
        let factory = MockConnectionFactory()
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        serverStore: store, makeConnection: factory.make)
        var server = monitor(.sharp)
        store.add(server)
        let session = manager.open(server: server)
        factory.latest.emit(.connected)

        // What choosing Fast in the picker writes into the form's entry.
        server.effectiveVNCQuality = .fast
        manager.saveEdited(server, in: store)

        XCTAssertEqual(ServerStore(fileURL: fileURL).server(for: server.id)?.vncQuality, .fast,
                       "the edit is saved")
        XCTAssertEqual(factory.created.count, 2, "the open monitor reconnects")
        XCTAssertEqual(factory.servers.last?.vncQuality, .fast, "with the saved Quality")
        XCTAssertEqual(session.state, .reconnecting)
    }

    // MARK: Cursor bridge across a Quality save

    private func bridgedManager(
        _ factory: MockConnectionFactory, built: @escaping (String) -> Void
    ) -> VNCMonitorManager {
        let macA = Server(name: "MacA", host: "10.0.0.1", username: "acx")
        let macB = Server(name: "MacB", host: "10.0.0.2", username: "acx")
        return VNCMonitorManager(
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: factory.make,
            makeBridge: { built($0.name); return VNCCursorBridge { AsyncThrowingStream { $0.finish() } } },
            sshServers: { [macA, macB] }
        )
    }

    /// The session takes the whole saved entry, so the next tap on the row
    /// reuses it: a host edit saved with the Quality must bring the bridge
    /// that a fresh session for the new host would get.
    func testQualitySavedWithAHostChangeMovesTheCursorBridgeToTheNewHost() {
        let factory = MockConnectionFactory()
        var built: [String] = []
        let manager = bridgedManager(factory) { built.append($0) }
        var server = monitor()
        server.host = "10.0.0.1"
        let session = manager.open(server: server)
        factory.latest.emit(.connected)
        let firstBridge = session.cursorBridge
        XCTAssertEqual(built, ["MacA"])

        server.host = "10.0.0.2"
        server.vncQuality = .fast
        manager.monitorSaved(server)
        factory.latest.emit(.connected)

        XCTAssertEqual(factory.servers.last?.host, "10.0.0.2", "it reconnects to the new host")
        XCTAssertTrue(manager.open(server: server) === session, "and the row now re-presents it")
        XCTAssertEqual(built, ["MacA", "MacB"], "with the new host's bridge")
        XCTAssertNotNil(session.cursorBridge)
        XCTAssertFalse(session.cursorBridge === firstBridge)
    }

    func testQualitySavedWithTheBridgeTurnedOffDropsTheCursorBridge() {
        let factory = MockConnectionFactory()
        var built: [String] = []
        let manager = bridgedManager(factory) { built.append($0) }
        var server = monitor()
        server.host = "10.0.0.1"
        let session = manager.open(server: server)
        factory.latest.emit(.connected)
        XCTAssertNotNil(session.cursorBridge)

        // A link that resolves to nothing turns the bridge off.
        server.cursorBridgeSSHServerID = UUID()
        server.vncQuality = .fast
        manager.monitorSaved(server)

        XCTAssertTrue(manager.open(server: server) === session)
        XCTAssertNil(session.cursorBridge, "no bridge, as a fresh session would have")
        XCTAssertEqual(built, ["MacA"])
    }

    func testQualityChangeAloneKeepsTheCursorBridge() {
        let factory = MockConnectionFactory()
        var built: [String] = []
        let manager = bridgedManager(factory) { built.append($0) }
        var server = monitor()
        server.host = "10.0.0.1"
        let session = manager.open(server: server)
        factory.latest.emit(.connected)
        let firstBridge = session.cursorBridge

        server.vncQuality = .fast
        manager.monitorSaved(server)

        XCTAssertEqual(built, ["MacA"], "the same SSH server: no second SSH connection")
        XCTAssertTrue(session.cursorBridge === firstBridge)
    }

    /// The SSH server list changes after the monitor opened, then only the
    /// Quality is saved: the reused session gets the bridge a fresh session
    /// for the saved entry would get from today's list.
    func testQualitySavedAfterTheMonitorsSSHServerWasAddedBridgesIt() {
        let factory = MockConnectionFactory()
        var built: [String] = []
        var ssh: [Server] = []
        let macA = Server(name: "MacA", host: "10.0.0.1", username: "acx")
        let manager = VNCMonitorManager(
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: factory.make,
            makeBridge: { built.append($0.name); return VNCCursorBridge { AsyncThrowingStream { $0.finish() } } },
            sshServers: { ssh }
        )
        var server = monitor()
        server.host = "10.0.0.1"
        let session = manager.open(server: server)
        factory.latest.emit(.connected)
        XCTAssertNil(session.cursorBridge)

        ssh = [macA]
        server.vncQuality = .fast
        manager.monitorSaved(server)

        XCTAssertTrue(manager.open(server: server) === session)
        XCTAssertNotNil(session.cursorBridge, "bridged to the SSH server saved since")
        XCTAssertEqual(built, ["MacA"])
    }

    func testQualitySavedAfterTheMonitorsSSHServerWasDeletedDropsTheBridge() {
        let factory = MockConnectionFactory()
        var built: [String] = []
        let macA = Server(name: "MacA", host: "10.0.0.1", username: "acx")
        var ssh: [Server] = [macA]
        let manager = VNCMonitorManager(
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: factory.make,
            makeBridge: { built.append($0.name); return VNCCursorBridge { AsyncThrowingStream { $0.finish() } } },
            sshServers: { ssh }
        )
        var server = monitor()
        server.host = "10.0.0.1"
        let session = manager.open(server: server)
        factory.latest.emit(.connected)
        XCTAssertNotNil(session.cursorBridge)

        ssh = []
        server.vncQuality = .fast
        manager.monitorSaved(server)

        XCTAssertTrue(manager.open(server: server) === session)
        XCTAssertNil(session.cursorBridge, "no bridge to a deleted SSH server")
        XCTAssertEqual(built, ["MacA"])
    }

    // MARK: Live input: letting go before a disconnect, and on leaving the app

    /// A manager on a clock the test sets by hand, with one monitor that
    /// signs in the way a Mac does: open, connected, Control on.
    private func openInputMonitor(
        _ factory: RecordingBackendFactory, clock: TestInputClock, store: ServerStore? = nil, name: String = "studio"
    ) -> (manager: VNCMonitorManager, session: VNCMonitorSession) {
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()), serverStore: store,
                                        makeConnection: factory.make, inputClock: clock.clock)
        let session = openInputMonitor(in: manager, factory, store: store, name: name)
        return (manager, session)
    }

    private func openInputMonitor(
        in manager: VNCMonitorManager, _ factory: RecordingBackendFactory, store: ServerStore? = nil, name: String
    ) -> VNCMonitorSession {
        let server = Server(name: name, host: "\(name).local", port: 5900, username: "u",
                            kind: .vncMonitor, vncAuthMethod: .ard)
        store?.add(server)
        let session = manager.open(server: server)
        factory.latest.comeUp()
        session.setControlEnabled(true)
        return session
    }

    /// Shift locked on the key bar and a drag in progress at (30, 40).
    private func holdInput(on session: VNCMonitorSession, _ backend: RecordingBackend, clock: TestInputClock) {
        clock.now += 1
        session.tapModifier(.shift)
        clock.now += 0.2
        session.tapModifier(.shift)
        session.sendPointer(.leftDown, at: CGPoint(x: 30, y: 40))
        XCTAssertEqual(backend.take(), "Shift_L↓ P[L]@30,40")
    }

    private let inputReleased = "P[]@30,40 Shift_L↑"

    private func temporaryStore() -> (store: ServerStore, fileURL: URL) {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("servers-\(UUID().uuidString).json")
        return (ServerStore(fileURL: fileURL), fileURL)
    }

    /// A disconnect can end pending socket writes. The user action sends
    /// releases first and gives them time to leave before closing.
    func testDisconnectReleasesFirstAndClosesOnceTheReleasesHadTime() async {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        defer { clock.cancelSleeps() }
        let (manager, session) = openInputMonitor(factory, clock: clock)
        let backend = factory.latest
        holdInput(on: session, backend, clock: clock)

        manager.disconnect(session)
        XCTAssertEqual(backend.take(), inputReleased, "released at once")
        await settle { clock.sleeping == [VNCMonitorManager.releaseDrain] }
        XCTAssertEqual(clock.sleeping, [VNCMonitorManager.releaseDrain], "one sleep: the drain")
        XCTAssertEqual(backend.disconnectCalls, 0, "the connection stays up while they are written")
        XCTAssertEqual(session.state, .connected)

        clock.releaseSleeps()
        await settle { backend.disconnectCalls == 1 }
        XCTAssertEqual(backend.disconnectCalls, 1)
        XCTAssertEqual(session.state, .closed)
        XCTAssertTrue(manager.sessions.isEmpty)
        XCTAssertEqual(backend.text, "", "nothing more was sent")
    }

    func testDisconnectWithNothingHeldClosesAtOnce() {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        let (manager, session) = openInputMonitor(factory, clock: clock)
        manager.disconnect(session)
        XCTAssertEqual(factory.latest.disconnectCalls, 1)
        XCTAssertEqual(session.state, .closed)
        XCTAssertTrue(manager.sessions.isEmpty)
        XCTAssertEqual(factory.latest.text, "")
        XCTAssertEqual(clock.sleeping, [])
    }

    /// While text is typed out nothing is recorded as down between two
    /// characters, but the last of them were handed over a moment ago: a
    /// connection closed between a key's down and its up leaves it down on
    /// the host. So the wait is for what was sent, too.
    func testDisconnectInTheMiddleOfTextWaitsForWhatWasJustSent() async {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        defer { clock.cancelSleeps() }
        let (manager, session) = openInputMonitor(factory, clock: clock)
        let backend = factory.latest
        clock.now = 1
        XCTAssertEqual(session.typeText(String(repeating: "A", count: 40)), .typed)
        clock.now = 1.016
        session.advanceKeyboard()
        XCTAssertEqual(session.pendingTextCount, 16)
        XCTAssertEqual(backend.keys.count, 24 * 4)
        clock.now = 1.017

        manager.disconnect(session)
        XCTAssertEqual(session.pendingTextCount, 0, "the rest is not typed")
        await settle { clock.sleeping == [VNCMonitorManager.releaseDrain] }
        XCTAssertEqual(backend.disconnectCalls, 0, "what was sent last has time to be written")
        XCTAssertEqual(backend.keys.count, 24 * 4, "nothing was down, so nothing more is sent")
        clock.releaseSleeps()
        await settle { backend.disconnectCalls == 1 }
        XCTAssertEqual(backend.disconnectCalls, 1)
        XCTAssertEqual(session.state, .closed)
    }

    /// The same for the last key, click or wheel step before a disconnect;
    /// and once the time has passed there is nothing left to wait for.
    func testDisconnectWaitsForTheLastKeyClickOrWheelStepAndNoLonger() async {
        let sources: [(String, @MainActor (VNCMonitorSession) -> Void)] = [
            ("a key", { $0.tapKey(.named(.escape)) }),
            ("a click", { $0.sendTap(at: CGPoint(x: 10, y: 10)) }),
            ("a right click", { $0.sendPointer(.rightClick, at: CGPoint(x: 10, y: 10)) }),
            ("a wheel step", { $0.sendPointer(.scroll(.down), at: CGPoint(x: 10, y: 10)) }),
        ]
        for (name, act) in sources {
            for (passed, waits) in [(0.05, true), (0.2, false)] {
                let factory = RecordingBackendFactory()
                let clock = TestInputClock()
                defer { clock.cancelSleeps() }
                let (manager, session) = openInputMonitor(factory, clock: clock)
                clock.now = 5
                act(session)
                clock.now = 5 + passed
                manager.disconnect(session)
                await settle { waits ? !clock.sleeping.isEmpty : factory.latest.disconnectCalls == 1 }
                XCTAssertEqual(factory.latest.disconnectCalls, waits ? 0 : 1, "\(name), \(passed) s before")
                XCTAssertEqual(clock.sleeping, waits ? [VNCMonitorManager.releaseDrain] : [], "\(name), \(passed) s before")
            }
        }
    }

    /// A Quality change from the open monitor reconnects, which is a
    /// disconnect: the same wait.
    func testAQualityChangeFromTheMonitorWaitsForTheReleasesToo() async {
        let (store, fileURL) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        defer { clock.cancelSleeps() }
        let (manager, session) = openInputMonitor(factory, clock: clock, store: store)
        let old = factory.latest
        holdInput(on: session, old, clock: clock)

        manager.setQuality(.fast, for: session, in: store)
        XCTAssertEqual(old.take(), inputReleased)
        await settle { clock.sleeping == [VNCMonitorManager.releaseDrain] }
        XCTAssertEqual(factory.created.count, 1, "no reconnect yet")
        XCTAssertNil(store.server(for: session.server.id)?.vncQuality, "and nothing saved yet")

        clock.releaseSleeps()
        await settle { factory.created.count == 2 }
        XCTAssertEqual(factory.created.count, 2, "the reconnect, after the wait")
        XCTAssertEqual(factory.servers.last?.vncQuality, .fast)
        XCTAssertEqual(store.server(for: session.server.id)?.vncQuality, .fast, "saved like an edit in the form")
        XCTAssertEqual(old.disconnectCalls, 1)
        XCTAssertEqual(old.text, "")
        XCTAssertEqual(session.state, .reconnecting)

        factory.latest.comeUp()
        manager.setQuality(.sharp, for: session, in: store)
        XCTAssertEqual(factory.created.count, 3, "nothing down: at once")
        XCTAssertEqual(store.server(for: session.server.id)?.vncQuality, .sharp)
    }

    func testLeavingTheAppReleasesInputOnEveryMonitor() {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        let (manager, first) = openInputMonitor(factory, clock: clock)
        let firstBackend = factory.latest
        let second = openInputMonitor(in: manager, factory, name: "office")
        let secondBackend = factory.latest
        holdInput(on: first, firstBackend, clock: clock)
        holdInput(on: second, secondBackend, clock: clock)

        manager.appWillResignActive()
        XCTAssertEqual(firstBackend.take(), inputReleased)
        XCTAssertEqual(secondBackend.take(), inputReleased)
        XCTAssertEqual(first.state, .connected, "nothing disconnects")
        XCTAssertEqual(second.state, .connected)
        XCTAssertEqual(first.modifierStates, [:])

        manager.appWillResignActive()
        XCTAssertEqual(firstBackend.text + secondBackend.text, "", "once")
    }

    /// A pop-out keeps the app and its monitors alive in the background. A
    /// key or a button must not stay down on the host for that long.
    func testEnteringTheBackgroundReleasesInputEvenWhileAPopOutKeepsTheAppAlive() {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        let (manager, session) = openInputMonitor(factory, clock: clock)
        let backend = factory.latest
        manager.pipKeepsProcessAlive = { true }
        holdInput(on: session, backend, clock: clock)

        manager.appDidEnterBackground()
        XCTAssertEqual(backend.take(), inputReleased)
        XCTAssertEqual(session.state, .connected, "the pop-out keeps the connection")
        XCTAssertEqual(backend.disconnectCalls, 0)
    }

    // MARK: The two input settings reach an open monitor without a reconnect

    /// Switching the pointer mode on the open monitor saves it, and the
    /// session takes it. Without that, its entry would differ from the saved
    /// one and the next tap on its row would close the live connection.
    func testAPointerModeChangeKeepsTheOpenMonitorAndItsConnection() throws {
        let (store, fileURL) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        let (manager, session) = openInputMonitor(factory, clock: clock, store: store)
        let backend = factory.latest
        holdInput(on: session, backend, clock: clock)

        manager.setPointerMode(.touch, for: session, in: store)
        XCTAssertEqual(backend.take(), inputReleased, "a gesture of the old mode leaves nothing down")
        let saved = try XCTUnwrap(ServerStore(fileURL: fileURL).server(for: session.server.id))
        XCTAssertEqual(saved.vncPointerMode, .touch, "saved")
        XCTAssertEqual(session.server, saved, "and the session holds the saved entry")

        XCTAssertTrue(manager.open(server: saved) === session, "the row re-presents the running monitor")
        XCTAssertEqual(factory.created.count, 1, "no second backend")
        XCTAssertEqual(backend.disconnectCalls, 0)
        XCTAssertEqual(session.state, .connected)
    }

    func testSavingOnlyAnInputSettingReachesTheOpenMonitorWithoutAReconnect() {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        let (manager, session) = openInputMonitor(factory, clock: clock)
        let backend = factory.latest
        let command = RemoteKeyPress(source: .hardware, usage: 0xE3, modifiers: [.command])
        session.keyDown(command)
        session.keyUp(command.id)
        XCTAssertEqual(backend.take(), "Super_L↓ Super_L↑", "a Mac: ⌘ is Command")

        var saved = session.server
        saved.vncCommandSendsControl = true
        manager.monitorSaved(saved)
        XCTAssertEqual(factory.created.count, 1, "no reconnect")
        XCTAssertEqual(session.state, .connected)
        XCTAssertEqual(session.server, saved)
        session.keyDown(command)
        session.keyUp(command.id)
        XCTAssertEqual(backend.take(), "Control_L↓ Control_L↑", "a hardware Command now sends Control")
        XCTAssertTrue(manager.open(server: saved) === session)

        // Together with an edit that is neither of the two (and not the
        // Quality): the whole save waits for the next open, as before.
        var moved = saved
        moved.port = 5901
        moved.vncCommandSendsControl = false
        manager.monitorSaved(moved)
        XCTAssertEqual(session.server, saved, "an edited address still reaches the monitor at its next open")
        XCTAssertEqual(factory.created.count, 1)
    }

    func testSavingAnInputSettingWithAQualityChangeReconnectsOnceWithBoth() {
        let factory = RecordingBackendFactory()
        let clock = TestInputClock()
        let (manager, session) = openInputMonitor(factory, clock: clock)
        var saved = session.server
        saved.vncCommandSendsControl = true
        saved.vncPointerMode = .touch
        saved.vncQuality = .fast
        manager.monitorSaved(saved)
        XCTAssertEqual(factory.created.count, 2, "one reconnect")
        XCTAssertEqual(factory.servers.last, saved, "with the whole saved entry")
        XCTAssertEqual(session.server, saved)

        factory.latest.comeUp()
        let command = RemoteKeyPress(source: .hardware, usage: 0xE3, modifiers: [.command])
        session.keyDown(command)
        session.keyUp(command.id)
        XCTAssertEqual(factory.latest.take(), "Control_L↓ Control_L↑", "the mapping came with it")
        XCTAssertEqual(session.server.effectiveVNCPointerMode, .touch)
        XCTAssertTrue(manager.open(server: saved) === session)
        XCTAssertEqual(factory.created.count, 2)
    }

    // MARK: Backgrounding during a Quality reconnect

    /// Runs the real grace window (5 s), then expects the wind-down.
    func testBackgroundingDuringAQualityReconnectPausesTheMonitor() async throws {
        let factory = MockConnectionFactory()
        let manager = makeManager(factory)
        var server = monitor(.sharp)
        let session = manager.open(server: server)
        factory.latest.emit(.connected)
        server.vncQuality = .fast
        manager.monitorSaved(server)
        XCTAssertEqual(session.state, .reconnecting)
        let inFlight = factory.latest

        manager.appDidEnterBackground()
        defer { manager.appWillEnterForeground() }
        let deadline = Date().addingTimeInterval(8)
        while session.state != .suspended, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }

        XCTAssertEqual(session.state, .suspended, "the grace window ends in the wind-down")
        XCTAssertEqual(inFlight.disconnectCalls, 1, "the new handshake is closed, not left to finish")
    }
}

/// The VNC pop-out source paces invalidations at ≤5 fps ahead of the
/// engine's own coalescer (brief §4.3).
@MainActor
final class VNCFrameSourceTests: XCTestCase {
    func testFramePacingCapsInvalidationsAtFiveFPS() async throws {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let server = Server(name: "m", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: { _ in MockVNCConnection() })
        let source = VNCFrameSource(session: session, maxFrameInterval: 0.2)
        var signals = 0
        source.onInvalidate = { signals += 1 }
        let start = Date()
        while Date().timeIntervalSince(start) < 0.45 {
            source.noteFrame()
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertGreaterThanOrEqual(signals, 1)
        XCTAssertLessThanOrEqual(signals, 4, "30 fps of frames collapse to ≤5 fps of pop-out invalidations")
        source.detach()
    }
}

/// Cursor bridge: parsing, host→framebuffer scaling, lifecycle, and the
/// injected-input priority window.
@MainActor
final class VNCCursorBridgeTests: XCTestCase {
    func testParseAcceptsWellFormedLinesAndRejectsGarbage() {
        XCTAssertEqual(
            VNCCursorBridge.parse(line: "627,828,1920,1080"),
            VNCCursorBridge.Sample(position: CGPoint(x: 627, y: 828), screen: CGSize(width: 1920, height: 1080))
        )
        XCTAssertNil(VNCCursorBridge.parse(line: ""))
        XCTAssertNil(VNCCursorBridge.parse(line: "not,numbers,at,all"))
        XCTAssertNil(VNCCursorBridge.parse(line: "1,2,3"))
        XCTAssertNil(VNCCursorBridge.parse(line: "1,2,0,0"), "zero screen would divide by zero downstream")
        XCTAssertNil(VNCCursorBridge.parse(line: "inf,2,3,4"))
    }

    func testFramebufferScalingHandlesRetinaMismatch() {
        let sample = VNCCursorBridge.Sample(
            position: CGPoint(x: 960, y: 540), screen: CGSize(width: 1920, height: 1080)
        )
        XCTAssertEqual(
            VNCCursorBridge.framebufferPoint(for: sample, framebuffer: CGSize(width: 3840, height: 2160)),
            CGPoint(x: 1920, y: 1080),
            "a 2x-Retina framebuffer doubles the coordinates"
        )
    }

    func testBridgeSamplesDriveTheSessionCursorWhenConnected() async throws {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let factory = MockConnectionFactory()
        let server = Server(name: "m", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: factory.make)

        var feed: AsyncThrowingStream<String, Error>.Continuation!
        let bridge = VNCCursorBridge {
            AsyncThrowingStream { feed = $0 }
        }
        session.cursorBridge = bridge
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emitFramebufferSize(CGSize(width: 1920, height: 1080))
        try await Task.sleep(for: .milliseconds(100))

        feed.yield("100,200,1920,1080")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 100, y: 200),
                       "the physical pointer position reaches the overlay with Control mode OFF")
        feed.finish()
    }

    func testFreshInjectedInputOutranksBridgeSamples() {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let factory = MockConnectionFactory()
        let server = Server(name: "m", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: factory.make)
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emitFramebufferSize(CGSize(width: 1920, height: 1080))

        session.setControlEnabled(true)
        session.sendTap(at: CGPoint(x: 500, y: 500))
        // A stale pre-tap sample must not yank the cursor backwards.
        let bridge = VNCCursorBridge { AsyncThrowingStream { $0.finish() } }
        session.cursorBridge = bridge
        bridge.onSample?(VNCCursorBridge.Sample(
            position: CGPoint(x: 10, y: 10), screen: CGSize(width: 1920, height: 1080)
        ))
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 500, y: 500),
                       "bridge samples defer to just-injected input")
    }
}

/// Server model migration for the new kind/auth fields (ServerStore pattern).
final class ServerKindCodableTests: XCTestCase {
    func testLegacyJSONWithoutKindDecodesAsSSH() throws {
        let legacy = Data("""
        [{"id":"\(UUID().uuidString)","name":"box","host":"box.local","username":"acx"}]
        """.utf8)
        let servers = try JSONDecoder().decode([Server].self, from: legacy)
        XCTAssertEqual(servers.first?.kind, .ssh, "pre-VNC saved lists stay SSH servers")
        XCTAssertNil(servers.first?.vncAuthMethod)
    }

    func testVNCMonitorRoundTripsKindAndAuthMethod() throws {
        let server = Server(
            name: "studio", host: "studio.local", port: 5900, username: "aaron",
            kind: .vncMonitor, vncAuthMethod: .ard, passwordRef: UUID()
        )
        let data = try JSONEncoder().encode([server])
        let decoded = try JSONDecoder().decode([Server].self, from: data)
        XCTAssertEqual(decoded.first?.kind, .vncMonitor)
        XCTAssertEqual(decoded.first?.vncAuthMethod, .ard)
        XCTAssertEqual(decoded.first?.passwordRef, server.passwordRef)
    }

    func testStoredJSONNeverContainsPasswordMaterial() throws {
        var server = Server(
            name: "studio", host: "studio.local", username: "aaron",
            kind: .vncMonitor, vncAuthMethod: .vncPassword
        )
        server.passwordRef = UUID()
        let json = String(decoding: try JSONEncoder().encode([server]), as: UTF8.self)
        XCTAssertFalse(json.lowercased().contains("password\":"), "only the UUID ref is stored")
        XCTAssertTrue(json.contains("passwordRef"))
    }

    // MARK: Quality (1.0.5)

    /// What 1.0.4's ServerStore wrote for a monitor (pretty-printed, sorted
    /// keys, nil fields left out), next to an SSH server: no vncQuality key.
    private static let storeWrittenBy104 = """
    [
      {
        "cursorBridgeSSHServerID" : "6F1C2D3E-4B5A-4C6D-8E7F-901A2B3C4D5E",
        "host" : "studio.local",
        "id" : "0B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90",
        "kind" : "vncMonitor",
        "name" : "Studio",
        "passwordRef" : "8A2D4E61-3C7B-4F95-A1E0-6B9C2D8F4A37",
        "port" : 5900,
        "username" : "aaron",
        "vncAuthMethod" : "ard"
      },
      {
        "host" : "box.local",
        "id" : "6F1C2D3E-4B5A-4C6D-8E7F-901A2B3C4D5E",
        "kind" : "ssh",
        "name" : "box",
        "port" : 22,
        "username" : "acx"
      }
    ]
    """

    func testMonitorSavedBy104LoadsAsBalanced() throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Data(Self.storeWrittenBy104.utf8).write(to: fileURL)

        let servers = ServerStore(fileURL: fileURL).servers
        XCTAssertEqual(servers.count, 2, "the whole list loads")
        let monitor = try XCTUnwrap(servers.first { $0.kind == .vncMonitor })
        XCTAssertNil(monitor.vncQuality)
        XCTAssertEqual(monitor.effectiveVNCQuality, .balanced)
        XCTAssertEqual(monitor.vncAuthMethod, .ard, "the other monitor fields still decode")
        XCTAssertEqual(monitor.port, 5900)
    }

    func testEachQualityRoundTripsThroughTheStore() throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = ServerStore(fileURL: fileURL)
        for quality in VNCQuality.allCases {
            store.add(Server(name: quality.rawValue, host: "h", port: 5900, username: "",
                             kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none, vncQuality: quality))
        }
        let json = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(json.contains(#""vncQuality" : "fast""#), json)

        let reloaded = ServerStore(fileURL: fileURL).servers
        XCTAssertEqual(reloaded.map(\.vncQuality), [.sharp, .balanced, .fast])
    }

    /// A value from a newer version must not fail the decode: ServerStore
    /// decodes all or nothing, so one throw would empty the list.
    func testUnknownQualityReadsAsBalancedAndKeepsTheList() throws {
        let json = Self.storeWrittenBy104.replacingOccurrences(
            of: #""vncAuthMethod" : "ard""#, with: #""vncAuthMethod" : "ard", "vncQuality" : "ultra""#)
        XCTAssertTrue(json.contains("ultra"))
        let servers = try JSONDecoder().decode([Server].self, from: Data(json.utf8))
        XCTAssertEqual(servers.count, 2)
        XCTAssertEqual(servers.first?.effectiveVNCQuality, .balanced)
        XCTAssertEqual(servers.first?.name, "Studio")
    }

    /// Entries without a Quality (SSH servers, untouched monitors) gain no key.
    func testNoQualityWritesNoKey() throws {
        let servers = [
            Server(name: "box", host: "box.local", username: "acx"),
            Server(name: "m", host: "h", port: 5900, username: "", kind: .vncMonitor),
        ]
        let json = String(decoding: try JSONEncoder().encode(servers), as: UTF8.self)
        XCTAssertFalse(json.contains("vncQuality"), json)
    }

    // MARK: Pointer mode and "⌘ sends Ctrl" (the live keyboard)

    /// A list saved before the two input settings existed: both read as nil,
    /// everything else loads as before, and loading rewrites nothing.
    func testMonitorSavedBeforeTheInputSettingsLoadsWithItsDefaults() throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Data(Self.storeWrittenBy104.utf8).write(to: fileURL)

        let servers = ServerStore(fileURL: fileURL).servers
        XCTAssertEqual(servers.count, 2, "the whole list loads")
        let monitor = try XCTUnwrap(servers.first { $0.kind == .vncMonitor })
        XCTAssertNil(monitor.vncPointerMode)
        XCTAssertNil(monitor.vncCommandSendsControl)
        XCTAssertEqual(monitor.effectiveVNCPointerMode, .trackpad, "it signs in the way a Mac does")
        XCTAssertFalse(monitor.effectiveVNCCommandSendsControl)
        XCTAssertEqual(monitor.vncAuthMethod, .ard, "the other monitor fields still decode")
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), Self.storeWrittenBy104,
                       "nothing is rewritten until the user saves something")
    }

    /// The defaults while saved hosts have no Mac and VNC kinds of their own:
    /// a monitor that signs in the way a Mac does (or has no saved method, as
    /// the edit form reads it) is a Mac, with a trackpad and a Command key;
    /// any other gets Touch and "⌘ sends Ctrl". A saved choice wins either way.
    func testInputDefaultsFollowHowTheMonitorSignsIn() {
        func monitor(_ method: VNCAuthMethod?) -> Server {
            Server(name: "m", host: "h", port: 5900, username: "", kind: .vncMonitor, vncAuthMethod: method)
        }
        let cases: [(method: VNCAuthMethod?, mac: Bool)] = [
            (.ard, true), (.vncPassword, false), (VNCAuthMethod.none, false), (nil, true),
        ]
        for (method, mac) in cases {
            let server = monitor(method)
            let name = method.map { $0.rawValue } ?? "no saved method"
            XCTAssertEqual(server.vncLooksLikeMac, mac, name)
            XCTAssertEqual(server.effectiveVNCPointerMode, mac ? .trackpad : .touch, name)
            XCTAssertEqual(server.effectiveVNCCommandSendsControl, !mac, name)
        }

        // What the edit form's two rows write, the default's own value included.
        var windows = monitor(.vncPassword)
        windows.effectiveVNCPointerMode = .touch
        XCTAssertEqual(windows.vncPointerMode, .touch, "a choice is stored even when it is the default")
        windows.effectiveVNCPointerMode = .trackpad
        windows.effectiveVNCCommandSendsControl = false
        XCTAssertEqual(windows.effectiveVNCPointerMode, .trackpad)
        XCTAssertFalse(windows.effectiveVNCCommandSendsControl)
        var mac = monitor(.ard)
        mac.effectiveVNCPointerMode = .touch
        mac.effectiveVNCCommandSendsControl = true
        XCTAssertEqual(mac.effectiveVNCPointerMode, .touch)
        XCTAssertTrue(mac.effectiveVNCCommandSendsControl)
    }

    func testTheInputSettingsRoundTripThroughTheStore() throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = ServerStore(fileURL: fileURL)
        store.add(Server(name: "trackpad", host: "h", port: 5900, username: "", kind: .vncMonitor,
                         vncAuthMethod: VNCAuthMethod.none, vncPointerMode: .trackpad, vncCommandSendsControl: false))
        store.add(Server(name: "touch", host: "h", port: 5900, username: "", kind: .vncMonitor,
                         vncAuthMethod: .ard, vncPointerMode: .touch, vncCommandSendsControl: true))
        store.add(Server(name: "default", host: "h", port: 5900, username: "", kind: .vncMonitor, vncAuthMethod: .ard))
        let json = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(json.contains(#""vncPointerMode" : "touch""#), json)
        XCTAssertTrue(json.contains(#""vncCommandSendsControl" : true"#), json)

        let reloaded = ServerStore(fileURL: fileURL).servers
        XCTAssertEqual(reloaded.map(\.vncPointerMode), [.trackpad, .touch, nil])
        XCTAssertEqual(reloaded.map(\.vncCommandSendsControl), [false, true, nil])
        XCTAssertEqual(reloaded, store.servers)
    }

    /// Values from a newer version must not fail the decode: ServerStore
    /// decodes all or nothing, so one throw would empty the list.
    func testUnknownInputSettingsReadAsTheDefaultsAndKeepTheList() throws {
        let json = Self.storeWrittenBy104.replacingOccurrences(
            of: #""vncAuthMethod" : "ard""#,
            with: #""vncAuthMethod" : "ard", "vncPointerMode" : "stylus", "vncCommandSendsControl" : "sometimes""#)
        XCTAssertTrue(json.contains("stylus"))
        XCTAssertTrue(json.contains("sometimes"))
        let servers = try JSONDecoder().decode([Server].self, from: Data(json.utf8))
        XCTAssertEqual(servers.count, 2)
        let monitor = try XCTUnwrap(servers.first)
        XCTAssertNil(monitor.vncPointerMode)
        XCTAssertNil(monitor.vncCommandSendsControl)
        XCTAssertEqual(monitor.effectiveVNCPointerMode, .trackpad)
        XCTAssertFalse(monitor.effectiveVNCCommandSendsControl)
        XCTAssertEqual(monitor.name, "Studio")
        XCTAssertEqual(monitor.vncAuthMethod, .ard)
    }

    /// What this build writes. An older build that shares the container (the
    /// App Store build installed over a beta) asks only for the keys it
    /// knows, so two more keys do it no harm; and an entry nobody changed is
    /// written with exactly the keys it had.
    func testAnEntryWritesTheInputKeysOnlyWhenTheyAreSet() throws {
        func keys(_ server: Server) throws -> Set<String> {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(server))
            return Set(try XCTUnwrap(object as? [String: Any]).keys)
        }
        let data = Data(Self.storeWrittenBy104.utf8)
        let servers = try JSONDecoder().decode([Server].self, from: data)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(servers.count, written.count)
        for (server, before) in zip(servers, written) {
            XCTAssertEqual(try keys(server), Set(before.keys), server.name)
        }

        var monitor = try XCTUnwrap(servers.first { $0.kind == .vncMonitor })
        let old = try keys(monitor)
        monitor.vncPointerMode = .touch
        XCTAssertEqual(try keys(monitor), old.union(["vncPointerMode"]))
        monitor.vncCommandSendsControl = true
        XCTAssertEqual(try keys(monitor), old.union(["vncPointerMode", "vncCommandSendsControl"]))
    }

    /// The comparison an open monitor's save goes through: the two input
    /// settings are left out of it and nothing else is.
    func testEqualsIgnoringInputSettingsStillSeesEveryOtherField() {
        let base = Server(name: "m", host: "h", port: 5900, username: "", kind: .vncMonitor, vncAuthMethod: .ard)
        var edited = base
        edited.vncPointerMode = .touch
        edited.vncCommandSendsControl = true
        XCTAssertNotEqual(base, edited)
        XCTAssertTrue(base.equalsIgnoringInputSettings(edited))
        XCTAssertTrue(edited.equalsIgnoringInputSettings(base))

        edited.vncQuality = .fast
        XCTAssertFalse(base.equalsIgnoringInputSettings(edited), "a Quality change is another kind of save")
        var moved = base
        moved.port = 5901
        XCTAssertFalse(base.equalsIgnoringInputSettings(moved))
    }

    func testDisplayAddressOmitsDefaultVNCPort() {
        let vnc = Server(name: "m", host: "studio.local", port: 5900, username: "", kind: .vncMonitor)
        XCTAssertEqual(vnc.displayAddress, "studio.local")
        let ssh = Server(name: "s", host: "studio.local", port: 22, username: "acx")
        XCTAssertEqual(ssh.displayAddress, "studio.local")
        let odd = Server(name: "m", host: "studio.local", port: 5901, username: "", kind: .vncMonitor)
        XCTAssertEqual(odd.displayAddress, "studio.local:5901")
    }
}

/// The monitor pop-out carries the same live session timer as the terminal and
/// preview windows (Aaron: "adding session timer to all pip windows").
@MainActor
final class VNCFrameSourceElapsedTests: XCTestCase {
    private func makeSource(now: @escaping () -> Date) -> (VNCFrameSource, VNCMonitorSession) {
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let server = Server(name: "studio", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: { _ in MockVNCConnection() })
        return (VNCFrameSource(session: session, now: now), session)
    }

    func testElapsedCountsFromWhenTheMonitorOpened() {
        // startedAt is stamped at init, so anchor the clock to it.
        var now = Date()
        let (source, session) = makeSource(now: { now })
        now = session.startedAt.addingTimeInterval(125)
        XCTAssertEqual(source.elapsedText, "2:05")
        now = session.startedAt.addingTimeInterval(3807)
        XCTAssertEqual(source.elapsedText, "1:03:27")
    }

    /// A timer still counting up for a monitor that is gone would be a lie.
    func testElapsedStopsWhenTheSessionGoesAway() {
        var source: VNCFrameSource!
        autoreleasepool {
            let passwords = PasswordStore(secrets: InMemorySecretStore())
            let server = Server(name: "s", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
            let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: { _ in MockVNCConnection() })
            source = VNCFrameSource(session: session)
            XCTAssertNotNil(source.elapsedText)
        }
        XCTAssertNil(source.elapsedText, "the source holds the session weakly — no session, no timer")
    }

    /// A monitor left on a still desktop produces no frames, so without its own
    /// ticker the clock would sit frozen in the corner.
    func testTickerAdvancesTheClockWithoutAnyFrames() async throws {
        let (source, _) = makeSource(now: Date.init)
        var ticks = 0
        source.onInvalidate = { ticks += 1 }
        try await Task.sleep(for: .seconds(2.2))
        source.onInvalidate = nil
        XCTAssertGreaterThanOrEqual(ticks, 1, "no 1 Hz tick — a still screen would freeze the timer")
    }
}
