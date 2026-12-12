import CoreGraphics
import XCTest
// @testable: VNCCursorEncodingTests pins the vendored patch via the
// internal orderedEncodingTypes(), and VNCFramebufferUpdateHookTests drives
// the internal receive step with a scripted reader. Xcode builds SPM deps
// with testability in Debug, which is the only configuration tests run in.
@testable import RoyalVNCKit
@testable import aPlusTerminal

/// Scripted `VNCConnecting` for driving the session state machine without a
/// network (brief §4.7).
@MainActor
private final class MockVNCConnection: VNCConnecting {
    weak var delegate: VNCConnectingDelegate?
    private(set) var connectCalls = 0
    private(set) var disconnectCalls = 0
    private(set) var pointerEvents: [(action: VNCPointerAction, x: UInt16, y: UInt16)] = []
    private(set) var sentText: [String] = []
    private(set) var sentSpecialKeys: [VNCSpecialKey] = []

    func connect() { connectCalls += 1 }
    func disconnect() { disconnectCalls += 1 }

    func sendPointer(_ action: VNCPointerAction, x: UInt16, y: UInt16) {
        pointerEvents.append((action, x, y))
    }

    func sendText(_ text: String) { sentText.append(text) }
    func sendSpecialKey(_ key: VNCSpecialKey) { sentSpecialKeys.append(key) }

    func emit(_ state: VNCWireState) {
        delegate?.vncConnection(self, didChangeState: state)
    }

    func requestCredential(
        _ type: VNCAuthenticationType,
        completion: @escaping (VNCSuppliedCredential?) -> Void
    ) {
        delegate?.vncConnection(self, credentialFor: type, completion: completion)
    }

    func emitFramebufferSize(_ size: CGSize) {
        delegate?.vncConnection(self, didChangeFramebufferSize: size)
    }

    func emitCursorShape(_ shape: CGImage?, hotspot: CGPoint) {
        delegate?.vncConnection(self, didUpdateCursorShape: shape, hotspot: hotspot)
    }

    func emitPointerPosition(_ position: CGPoint) {
        delegate?.vncConnection(self, didMovePointerTo: position)
    }
}

@MainActor
private final class MockConnectionFactory {
    private(set) var created: [MockVNCConnection] = []
    var latest: MockVNCConnection { created.last! }

    func make(_ server: Server) -> VNCConnecting {
        let connection = MockVNCConnection()
        created.append(connection)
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

        var supplied: VNCSuppliedCredential??
        factory.latest.requestCredential(.appleRemoteDesktop) { supplied = $0 }
        XCTAssertEqual(session.state, .authenticating, "a credential request marks the session authenticating")
        XCTAssertEqual(supplied, .usernamePassword(username: "aaron", password: "sekret")) // lastgate-ignore (test fixture)

        factory.latest.emit(.connected)
        XCTAssertEqual(session.state, .connected)
    }

    func testClassicVNCAuthSuppliesPasswordOnly() throws {
        let session = try makeSession(authMethod: .vncPassword)
        session.connect()
        var supplied: VNCSuppliedCredential??
        factory.latest.requestCredential(.vnc) { supplied = $0 }
        XCTAssertEqual(supplied, .password("sekret")) // lastgate-ignore (test fixture)
    }

    func testMissingCredentialCompletesNil() throws {
        let session = try makeSession(password: nil)
        session.connect()
        var supplied: VNCSuppliedCredential? = .password("sentinel")
        factory.latest.requestCredential(.appleRemoteDesktop) { supplied = $0 }
        XCTAssertNil(supplied, "no stored password → nil credential, auth failure surfaces normally")
    }

    func testAuthFailureProducesReadableError() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.disconnected(VNCError.authentication(.ardAuthenticationFailed)))
        guard case .failed(let message) = session.state else {
            return XCTFail("expected .failed, got \(session.state)")
        }
        XCTAssertTrue(message.contains("Authentication failed"), "auth failures name the problem: \(message)")
    }

    func testTransportDropRetriesOnceThenFails() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        XCTAssertEqual(session.state, .connected)

        factory.latest.emit(.disconnected(VNCError.connection(.failed(nil))))
        XCTAssertEqual(session.state, .reconnecting, "an established monitor retries a transport drop once")
        XCTAssertEqual(factory.created.count, 2, "the retry opens a fresh connection")
        XCTAssertEqual(factory.latest.connectCalls, 1)

        factory.latest.emit(.disconnected(VNCError.connection(.failed(nil))))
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

    func testHostClosingTheConnectionSurfacesAsFailure() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .failed("The host closed the connection."))
    }

    func testSuspendThenRetryReconnects() throws {
        let session = try makeSession()
        session.connect()
        factory.latest.emit(.connected)
        let first = factory.latest

        session.suspend()
        XCTAssertEqual(session.state, .suspended)
        XCTAssertEqual(first.disconnectCalls, 1)
        first.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .suspended, "the wire's late disconnect event keeps the suspended state")

        session.retry()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(factory.created.count, 2)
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

        // The connection feeds the renderer (as the adapter does).
        let feed = VNCRendererFeed(renderer: renderer, width: 4, height: 4)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertNil(session.lastFrame, "no PiP: no snapshot is rendered at all")

        var invalidations = 0
        session.pipInvalidate = { invalidations += 1 }
        let bound = try XCTUnwrap(session.lastFrame, "binding PiP renders the current frame at once")
        XCTAssertEqual(bound.width, 4)
        XCTAssertEqual(invalidations, 0, "the pop-out renders right after binding; no extra invalidation")

        clock.now += 0.1
        feed.write(feed.full, pattern: rendererTestPattern(seed: 2))
        feed.endMessage()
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
        feed.endMessage()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(invalidations, 2, "past the window an update refreshes it directly")

        session.pipInvalidate = nil
        clock.now += 1
        feed.write(feed.full, pattern: rendererTestPattern(seed: 4))
        feed.endMessage()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(invalidations, 2, "unbound: no more snapshots")
    }
}

/// Pins the vendored cursor strategy (supersedes the build-33 approach —
/// macOS composites no cursor regardless, probe-verified 2026-07-24): the
/// client renders the cursor itself, so Cursor (shape) AND PointerPos
/// (position, where servers support it) must both be advertised.
final class VNCCursorEncodingTests: XCTestCase {
    func testCursorAndPointerPosAreAdvertisedForClientSideRendering() throws {
        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false, hostname: "example.invalid", port: 5900,
            isShared: true, isScalingEnabled: false, useDisplayLink: false,
            inputMode: .none, isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit, frameEncodings: .default
        )
        let connection = VNCConnection(settings: settings)
        let advertised = try connection.orderedEncodingTypes()
        XCTAssertTrue(advertised.contains(VNCPseudoEncodingType.cursor.rawValue),
                      "Cursor (shape) must be advertised for the client-side cursor")
        XCTAssertTrue(advertised.contains(VNCPseudoEncodingType.pointerPos.rawValue),
                      "PointerPos (vendored patch) must be advertised for server-reported position")
        XCTAssertTrue(advertised.contains(VNCFrameEncodingType.zrle.rawValue),
                      "frame encodings still advertised")
    }
}

/// A scripted socket: hands out the queued bytes the way a TCP stream would
/// (at most what was asked for, an error once it runs dry). It can make one
/// read wait first, as a socket does when the bytes have not arrived yet.
/// Shared with VNCFrameTelemetryWiringTests.
final class ScriptedVNCReader: NetworkConnectionReading {
    private var pending: Data
    private(set) var readCalls = 0
    private let stall: (read: Int, seconds: TimeInterval)?

    /// `stall`: which read (counted from 1) waits, and for how long.
    init(_ bytes: [UInt8], stall: (read: Int, seconds: TimeInterval)? = nil) {
        pending = Data(bytes)
        self.stall = stall
    }

    var remaining: Int { pending.count }

    func read(minimumLength: Int, maximumLength: Int) async throws -> Data {
        readCalls += 1
        if let stall, stall.read == readCalls {
            try await Task.sleep(nanoseconds: UInt64(stall.seconds * 1_000_000_000))
        }
        guard pending.count >= minimumLength else { throw VNCError.connection(.closed) }
        let chunk = Data(pending.prefix(maximumLength))
        pending.removeFirst(chunk.count)
        return chunk
    }
}

/// Counts the SDK's per-rectangle framebuffer callbacks, and can take its
/// time over each one, as a delegate that renders in the callback does.
private final class RectangleCallbackCounter: NSObject, VNCConnectionDelegate {
    private(set) var updatedRectangles = 0
    var secondsPerRectangle: TimeInterval = 0

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {}
    func connection(_ connection: VNCConnection, credentialFor authenticationType: VNCAuthenticationType,
                    completion: @escaping (VNCCredential?) -> Void) {
        completion(nil)
    }
    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {}
    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {}
    func connection(_ connection: VNCConnection, didUpdateFramebuffer framebuffer: VNCFramebuffer,
                    x: UInt16, y: UInt16, width: UInt16, height: UInt16) {
        updatedRectangles += 1
        if secondsPerRectangle > 0 { Thread.sleep(forTimeInterval: secondsPerRectangle) }
    }
    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {}
    func connection(_ connection: VNCConnection, didMovePointerToX x: UInt16, y: UInt16) {}
}

/// What it takes to drive the SDK's receive step for one FramebufferUpdate
/// message without a socket: an SDK connection that never connects, a 4x4
/// framebuffer for it, and the message's bytes. Shared with
/// VNCFrameTelemetryWiringTests.
enum VNCFramebufferUpdateFixture {
    static func makeConnection() -> VNCConnection {
        VNCConnection(settings: VNCConnection.Settings(
            isDebugLoggingEnabled: false, hostname: "example.invalid", port: 5900,
            isShared: true, isScalingEnabled: false, useDisplayLink: false,
            inputMode: .none, isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit, frameEncodings: .default
        ))
    }

    private static func rectangleHeader(x: UInt16, y: UInt16, width: UInt16, height: UInt16, encoding: Int32) -> [UInt8] {
        func bigEndian(_ value: UInt16) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xff)] }
        let type = UInt32(bitPattern: encoding)
        return bigEndian(x) + bigEndian(y) + bigEndian(width) + bigEndian(height)
            + [UInt8(type >> 24), UInt8((type >> 16) & 0xff), UInt8((type >> 8) & 0xff), UInt8(type & 0xff)]
    }

    /// The body of one FramebufferUpdate message (everything after the
    /// message-type byte, which the receive loop reads before dispatching):
    /// a 2x2 Raw rectangle, a 2x2 CopyRect of it, and a PointerPos
    /// pseudo-rectangle. 59 bytes; 47 without the PointerPos, which leaves a
    /// message whose only delegate callbacks are the two per-rectangle ones.
    static func messageBody(pointerPos: Bool = true) -> [UInt8] {
        var body: [UInt8] = [0]                    // padding
        body += [0, pointerPos ? 3 : 2]            // number of rectangles
        body += rectangleHeader(x: 0, y: 0, width: 2, height: 2, encoding: 0)
        body += [UInt8](repeating: 0x7f, count: 2 * 2 * 4)   // 32 bpp pixels
        body += rectangleHeader(x: 2, y: 0, width: 2, height: 2, encoding: 1)
        body += [0, 0, 0, 0]                       // CopyRect source x, y
        if pointerPos {
            body += rectangleHeader(x: 1, y: 1, width: 0, height: 0, encoding: -232)
        }
        return body
    }

    /// A message with no rectangle: the SDK makes no delegate callback for it
    /// and still calls the per-message handler.
    static let emptyMessageBody: [UInt8] = [0, 0, 0]

    /// Notifies the connection's delegate, if it has one, of a resize.
    static func makeFramebuffer(for connection: VNCConnection) throws -> VNCFramebuffer {
        connection.recreateFramebuffer(size: VNCSize(width: 4, height: 4), screens: [], pixelFormat: .init(depth: 24))
        return try XCTUnwrap(connection.framebuffer)
    }
}

/// Pins the vendored per-message framebuffer update hook (see the header of
/// Vendor/royalvnc/Package.swift): off by default, and when set, called once
/// per FramebufferUpdate message, after the message is decoded and after the
/// per-rectangle delegate burst, with the message's total time and, when
/// measuring is on, its byte count and socket wait. The receive step is
/// driven with a scripted reader; that the next FramebufferUpdateRequest goes
/// out only afterwards needs a live server and is not covered here.
final class VNCFramebufferUpdateHookTests: XCTestCase {
    private func makeConnection() -> VNCConnection { VNCFramebufferUpdateFixture.makeConnection() }
    private func messageBody() -> [UInt8] { VNCFramebufferUpdateFixture.messageBody() }
    private func makeFramebuffer(for connection: VNCConnection) throws -> VNCFramebuffer {
        try VNCFramebufferUpdateFixture.makeFramebuffer(for: connection)
    }

    func testHookIsOffByDefault() {
        let connection = makeConnection()
        XCTAssertNil(connection.framebufferUpdateHandler)
        XCTAssertFalse(connection.measuresFramebufferUpdateReads)
    }

    func testHandlerFiresOncePerMessageAfterTheRectangleCallbacks() async throws {
        let connection = makeConnection()
        let delegate = RectangleCallbackCounter()
        connection.delegate = delegate
        let framebuffer = try makeFramebuffer(for: connection)

        var infos: [VNCConnection.FramebufferUpdateInfo] = []
        var rectangleCallbacksSeenByHandler: [Int] = []
        connection.measuresFramebufferUpdateReads = true
        connection.framebufferUpdateHandler = { info in
            infos.append(info)
            rectangleCallbacksSeenByHandler.append(delegate.updatedRectangles)
        }

        let body = messageBody()
        XCTAssertEqual(body.count, 59)
        let reader = ScriptedVNCReader(body + body)

        try await connection.receiveFramebufferUpdate(from: reader, framebuffer: framebuffer)
        XCTAssertEqual(infos.count, 1, "once per message, not once per rectangle")
        XCTAssertEqual(infos[0].rectangleEncodings, [0, 1], "frame rectangles in wire order; the pseudo-rectangle is not listed")
        XCTAssertEqual(infos[0].byteCount, 60, "the 59-byte body plus the message-type byte")
        XCTAssertGreaterThan(infos[0].duration, 0)
        XCTAssertLessThanOrEqual(infos[0].readWaitDuration, infos[0].duration, "the read wait is part of the total")
        XCTAssertEqual(rectangleCallbacksSeenByHandler, [2], "both per-rectangle delegate callbacks ran before the handler")
        XCTAssertEqual(reader.remaining, 59, "exactly one message consumed")

        try await connection.receiveFramebufferUpdate(from: reader, framebuffer: framebuffer)
        XCTAssertEqual(infos.count, 2)
        XCTAssertEqual(infos[1].byteCount, 60, "the count is per message, not cumulative")
        XCTAssertEqual(rectangleCallbacksSeenByHandler, [2, 4])
        XCTAssertEqual(reader.remaining, 0)
    }

    /// The stall is long so that scheduling noise cannot decide the result:
    /// the assertions leave a wide margin on both sides of it.
    private let stall: TimeInterval = 0.2

    /// A socket that makes the decoder wait is read wait. It is in the total,
    /// and it is the only part of the total that `readWaitDuration` holds.
    func testASocketStallIsReportedAsReadWait() async throws {
        let connection = makeConnection()
        let framebuffer = try makeFramebuffer(for: connection)
        var infos: [VNCConnection.FramebufferUpdateInfo] = []
        connection.measuresFramebufferUpdateReads = true
        connection.framebufferUpdateHandler = { infos.append($0) }

        let stalled = ScriptedVNCReader(messageBody(), stall: (read: 3, seconds: stall))
        try await connection.receiveFramebufferUpdate(from: stalled, framebuffer: framebuffer)
        XCTAssertEqual(infos.count, 1)
        XCTAssertEqual(infos[0].byteCount, 60)
        XCTAssertGreaterThanOrEqual(infos[0].readWaitDuration, stall * 0.9, "the stall is time spent waiting on the socket")
        XCTAssertGreaterThanOrEqual(infos[0].duration, infos[0].readWaitDuration, "and the total includes it")
        XCTAssertLessThan(infos[0].duration - infos[0].readWaitDuration, stall / 2,
                          "what is left of the total (decoding, callbacks) holds none of the stall")

        // The wait is per message: the next one, on a socket that does not
        // stall, reports only its own.
        try await connection.receiveFramebufferUpdate(from: ScriptedVNCReader(messageBody()), framebuffer: framebuffer)
        XCTAssertEqual(infos.count, 2)
        XCTAssertLessThan(infos[1].readWaitDuration, stall / 2)
    }

    /// A delegate that is slow in the per-rectangle callback (the app renders
    /// there) makes the message take longer, and that time is not read wait.
    /// The SDK does not report it separately: the delegate's owner has to
    /// time its own callbacks to take it out of the total.
    func testDurationIncludesTheDelegateCallbacksAndReadWaitDoesNot() async throws {
        let connection = makeConnection()
        let delegate = RectangleCallbackCounter()
        delegate.secondsPerRectangle = stall / 2
        connection.delegate = delegate
        let framebuffer = try makeFramebuffer(for: connection)
        var infos: [VNCConnection.FramebufferUpdateInfo] = []
        connection.measuresFramebufferUpdateReads = true
        connection.framebufferUpdateHandler = { infos.append($0) }

        try await connection.receiveFramebufferUpdate(from: ScriptedVNCReader(messageBody()), framebuffer: framebuffer)
        XCTAssertEqual(infos.count, 1)
        XCTAssertEqual(delegate.updatedRectangles, 2)
        XCTAssertGreaterThanOrEqual(infos[0].duration, stall * 0.9, "two callbacks of half the stall each are in the total")
        XCTAssertLessThan(infos[0].readWaitDuration, stall / 2, "the callbacks are not socket wait")
    }

    /// With measuring off nothing wraps the reader: no byte count and no read
    /// wait, even when the socket stalls. The total is still reported.
    func testReadsAreNotMeasuredUnlessMeasuringIsOn() async throws {
        let connection = makeConnection()
        let framebuffer = try makeFramebuffer(for: connection)
        var infos: [VNCConnection.FramebufferUpdateInfo] = []
        connection.framebufferUpdateHandler = { infos.append($0) }

        let stalled = ScriptedVNCReader(messageBody(), stall: (read: 3, seconds: stall))
        try await connection.receiveFramebufferUpdate(from: stalled, framebuffer: framebuffer)
        XCTAssertEqual(infos.count, 1)
        XCTAssertEqual(infos[0].rectangleEncodings, [0, 1])
        XCTAssertEqual(infos[0].byteCount, 0)
        XCTAssertEqual(infos[0].readWaitDuration, 0)
        XCTAssertGreaterThanOrEqual(infos[0].duration, stall * 0.9)
    }

    /// Without a handler the message is decoded exactly as before (same
    /// reads, same delegate callbacks), measuring flag or not.
    func testNoHandlerLeavesTheReceivePathAlone() async throws {
        func receive(configure: (VNCConnection) -> Void) async throws -> (reads: Int, callbacks: Int, remaining: Int) {
            let connection = makeConnection()
            let delegate = RectangleCallbackCounter()
            connection.delegate = delegate
            let framebuffer = try makeFramebuffer(for: connection)
            configure(connection)
            let reader = ScriptedVNCReader(messageBody())
            try await connection.receiveFramebufferUpdate(from: reader, framebuffer: framebuffer)
            return (reader.readCalls, delegate.updatedRectangles, reader.remaining)
        }

        let plain = try await receive { _ in }
        XCTAssertEqual(plain.callbacks, 2)
        XCTAssertEqual(plain.remaining, 0)

        let flagOnly = try await receive { $0.measuresFramebufferUpdateReads = true }
        XCTAssertEqual(flagOnly.reads, plain.reads)
        XCTAssertEqual(flagOnly.callbacks, 2)

        let measured = try await receive {
            $0.measuresFramebufferUpdateReads = true
            $0.framebufferUpdateHandler = { _ in }
        }
        XCTAssertEqual(measured.reads, plain.reads, "the measuring reader forwards each read one for one")
        XCTAssertEqual(measured.callbacks, 2)
        XCTAssertEqual(measured.remaining, 0)
    }

    func testNoHandlerCallForAMessageThatFailsToDecode() async throws {
        let connection = makeConnection()
        let framebuffer = try makeFramebuffer(for: connection)
        var calls = 0
        connection.framebufferUpdateHandler = { _ in calls += 1 }
        let truncated = Array(messageBody().prefix(20))
        do {
            try await connection.receiveFramebufferUpdate(from: ScriptedVNCReader(truncated), framebuffer: framebuffer)
            XCTFail("a truncated message must throw")
        } catch {
            XCTAssertEqual(calls, 0)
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
        session.sendText("hi")
        session.sendSpecialKey(.return)
        XCTAssertTrue(factory.latest.pointerEvents.isEmpty, "view-only by default — nothing forwarded")
        XCTAssertTrue(factory.latest.sentText.isEmpty)
        XCTAssertTrue(factory.latest.sentSpecialKeys.isEmpty)
    }

    func testTapForwardsMoveDownUpAndTracksCursor() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendTap(at: CGPoint(x: 100, y: 200))
        XCTAssertEqual(factory.latest.pointerEvents.map(\.action), [.move, .leftDown, .leftUp])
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

    func testKeyboardForwardsWhenEnabled() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendText("hunter") // lastgate-ignore (test fixture)
        session.sendSpecialKey(.return)
        XCTAssertEqual(factory.latest.sentText, ["hunter"]) // lastgate-ignore (test fixture)
        XCTAssertEqual(factory.latest.sentSpecialKeys, [.return])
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

    /// Each wheel step goes out as the wheel, then a move to the same point:
    /// RoyalVNC never sends the wheel's release itself, the move does.
    func testScrollSendsOneWheelStepThenAMoveToTheSamePoint() {
        let session = makeConnectedSession()
        session.setControlEnabled(true)
        session.sendPointer(.scroll(.down), at: CGPoint(x: 100, y: 200))
        session.sendPointer(.scroll(.left), at: CGPoint(x: 5000, y: 300))
        XCTAssertEqual(factory.latest.pointerEvents.map(\.action), [.scroll(.down), .move, .scroll(.left), .move])
        XCTAssertEqual(factory.latest.pointerEvents.map(\.x), [100, 100, 1919, 1919], "clamped like any pointer event")
        XCTAssertEqual(factory.latest.pointerEvents.map(\.y), [200, 200, 300, 300])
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
        XCTAssertEqual(factory.latest.pointerEvents.map(\.action), [.leftDown, .move, .leftUp])
        XCTAssertEqual(factory.latest.pointerEvents.last?.x, 300, "released where the pointer is")
        XCTAssertEqual(factory.latest.pointerEvents.last?.y, 250)

        // The gesture's own release, arriving after, is dropped: one release.
        session.sendPointer(.leftUp, at: CGPoint(x: 300, y: 250))
        session.setControlEnabled(true)
        session.setControlEnabled(false)
        XCTAssertEqual(factory.latest.pointerEvents.map(\.action), [.leftDown, .move, .leftUp])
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
        XCTAssertEqual(factory.latest.pointerEvents.map(\.action), [.leftDown, .leftUp, .move, .leftDown, .leftUp, .rightClick])

        session.setControlEnabled(true)
        session.sendPointer(.leftDown, at: CGPoint(x: 100, y: 200))
        // A transport blip: the quiet reconnect is a new connection, with no
        // button down on the host.
        factory.latest.emit(.disconnected(VNCError.connection(.failed(nil))))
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
        XCTAssertEqual(factory.latest.pointerEvents.map(\.action), [.scroll(.down), .move, .scroll(.down), .move])
        XCTAssertEqual(factory.latest.pointerEvents.first?.x, 960, "from the centre: no cursor yet")
        feed(1, 100, 1)
        feed(0, 0, 1.05)
        XCTAssertEqual(factory.latest.pointerEvents.suffix(2).map(\.action), [.leftDown, .leftUp])
        XCTAssertEqual(factory.latest.pointerEvents.last?.x, 960)
        XCTAssertEqual(factory.latest.pointerEvents.last?.y, 540)
    }
}

/// The scroll case down to the bytes RoyalVNC queues, on an unconnected SDK
/// connection: research 0.8 says `mouseWheel` sends the wheel pressed and
/// never the release. The adapter sends one step per call, and the move the
/// session sends after it is the release, carrying any button still held.
@MainActor
final class VNCScrollRoutingTests: XCTestCase {
    private func makeConnection() -> VNCConnection {
        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false, hostname: "example.invalid", port: 5900,
            isShared: true, isScalingEnabled: false, useDisplayLink: false,
            // As the app's adapter: anything but .none, which drops input.
            inputMode: .forwardKeyboardShortcutsIfNotInUseLocally, isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit, frameEncodings: .default
        )
        return VNCConnection(settings: settings)
    }

    /// The button masks of the PointerEvents queued so far, in order.
    private func queuedMasks(_ connection: VNCConnection) -> [UInt8] {
        var masks: [UInt8] = []
        while let message = connection.clientToServerMessageQueue.dequeue() {
            guard let pointer = message as? VNCProtocol.PointerEvent else { continue }
            masks.append(pointer.buttonMask)
        }
        return masks
    }

    private func send(_ actions: [VNCPointerAction], on connection: VNCConnection) {
        for action in actions {
            RoyalVNCConnectionAdapter.send(action, x: 10, y: 10, on: connection)
        }
    }

    func testEachWheelStepIsPressedThenReleasedByTheMove() {
        let connection = makeConnection()
        send([.scroll(.up), .move, .scroll(.down), .move, .scroll(.left), .move, .scroll(.right), .move],
             on: connection)
        XCTAssertEqual(queuedMasks(connection), [0x08, 0x00, 0x10, 0x00, 0x20, 0x00, 0x40, 0x00],
                       "buttons 4, 5, 6 and 7, each followed by its release")
    }

    func testOneStepPerCall() {
        let connection = makeConnection()
        send([.scroll(.down)], on: connection)
        XCTAssertEqual(queuedMasks(connection), [0x10], "exactly one pressed event, and no release of its own")
    }

    func testAHeldLeftButtonSurvivesAScroll() {
        let connection = makeConnection()
        send([.leftDown, .scroll(.down), .move, .move, .leftUp], on: connection)
        XCTAssertEqual(queuedMasks(connection), [0x01, 0x11, 0x01, 0x01, 0x00],
                       "the wheel goes out with the left button, the move releases only the wheel")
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
