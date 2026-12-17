import Network
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// A server of the test's own on loopback, on a port the system picks. It
/// accepts connections and does one thing with each.
private final class LoopbackServer: Sendable {
    enum Behaviour: Sendable {
        /// Sends these bytes and closes its side.
        case sendThenClose([UInt8])
        /// Sends back whatever it receives.
        case echo
        /// Accepts and says nothing.
        case silent
    }

    /// The connections accepted so far, kept so that `stop` can close them.
    private final class Accepted: Sendable {
        let connections = Mutex<[NWConnection]>([])
    }

    let port: Int
    private let listener: NWListener
    private let accepted: Accepted

    init?(_ behaviour: Behaviour) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { return nil }

        let queue = DispatchQueue(label: "plusrfb.test.server")
        let accepted = Accepted()
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { connection in
            accepted.connections.withLock { $0.append(connection) }
            connection.start(queue: queue)
            switch behaviour {
            case .sendThenClose(let bytes):
                // The final message closes the sending side once it is out.
                connection.send(content: Data(bytes), contentContext: .finalMessage, isComplete: true,
                                completion: .contentProcessed { _ in })
            case .echo:
                LoopbackServer.echo(on: connection)
            case .silent:
                break
            }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let port = listener.port?.rawValue else {
            listener.cancel()
            return nil
        }
        self.port = Int(port)
        self.listener = listener
        self.accepted = accepted
    }

    private static func echo(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                connection.send(content: data, completion: .contentProcessed { _ in })
            }
            if error == nil, !isComplete { echo(on: connection) }
        }
    }

    func stop() {
        listener.cancel()
        for connection in accepted.connections.withLock({ $0 }) { connection.cancel() }
    }
}

/// `NetworkByteStream` against a listener of this test's own on loopback:
/// with the live tests and the Mac the live login tests play (`FakeMac`),
/// the places where the package's tests open a socket.
final class NetworkByteStreamTests: XCTestCase {
    private let loopback = "127.0.0.1"

    private func keepReading(_ stream: NetworkByteStream, maximumLength: Int) -> @Sendable (RemoteByteStreamEvent) -> Void {
        { [weak stream] event in
            switch event {
            case .ready, .bytes: stream?.receive(maximumLength: maximumLength)
            case .sent, .ended: break
            }
        }
    }

    // MARK: Settings

    func testTheTCPSettings() {
        // rfb.md 19, rows 33 and 35.
        let tcp = NetworkByteStream.tcpOptions(limits: .standard)
        XCTAssertTrue(tcp.noDelay)
        XCTAssertEqual(tcp.connectionTimeout, 15)
        XCTAssertTrue(tcp.enableKeepalive)
        XCTAssertEqual(tcp.keepaliveIdle, 30)
        XCTAssertEqual(tcp.keepaliveInterval, 5)
        XCTAssertEqual(tcp.keepaliveCount, 3)

        // They follow the limits a connection is given.
        var limits = RFBLimits.standard
        limits.connectSeconds = 3
        limits.keepAliveIdleSeconds = 7
        limits.keepAliveIntervalSeconds = 2
        limits.keepAliveProbes = 4
        let lowered = NetworkByteStream.tcpOptions(limits: limits)
        XCTAssertEqual(lowered.connectionTimeout, 3)
        XCTAssertEqual(lowered.keepaliveIdle, 7)
        XCTAssertEqual(lowered.keepaliveInterval, 2)
        XCTAssertEqual(lowered.keepaliveCount, 4)
    }

    func testAPortThatIsNotAPortNumberMakesNoStream() {
        for port in [0, -1, 65_536, Int.max, Int.min] {
            XCTAssertNil(NetworkByteStream(host: loopback, port: port), "\(port)")
        }
        XCTAssertNotNil(NetworkByteStream(host: loopback, port: 1))
        XCTAssertNotNil(NetworkByteStream(host: loopback, port: 65_535))
    }

    // MARK: The client over a real connection

    @MainActor
    func testTheClientOverTheSystemsTCP() throws {
        // Through the public initialiser, the one way an app has: a host
        // that sends a whole session and closes, and then a port where
        // nobody listens.
        let server = try XCTUnwrap(LoopbackServer(.sendThenClose(
            ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4))))
        defer { server.stop() }
        // The backend is held until the last frame has been looked at: one
        // that is let go stops its decoder.
        func play(port: Int) -> (RecordingDelegate, RecordingSink, PlusRFBBackend) {
            let backend = PlusRFBBackend(configuration: PlusRFBConfiguration(host: loopback, port: port, quality: .sharp))
            let delegate = RecordingDelegate()
            let sink = RecordingSink()
            backend.delegate = delegate
            backend.frameSink = sink
            backend.connect()
            let deadline = Date().addingTimeInterval(20)
            while !delegate.hasEnded, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            return (delegate, sink, backend)
        }
        let (delegate, sink, backend) = play(port: server.port)
        XCTAssertEqual(delegate.events, [
            .state(.connecting), .size(width: 4, height: 4), .state(.connected), .state(.disconnected(nil)),
        ])
        let deadline = Date().addingTimeInterval(20)
        while sink.endCount < 1, Date() < deadline { usleep(1_000) }
        XCTAssertEqual(sink.picturesAtEnd, [[UInt32](repeating: ServerBytes.colour(ofUpdate: 1), count: 16)])
        XCTAssertNil(backend.link, "the connection is over")

        let (refused, _, _) = play(port: 1)
        XCTAssertEqual(refused.events, [
            .state(.connecting),
            .state(.disconnected(RemoteBackendError(.connection, message: "Nothing is listening at 127.0.0.1, port 1."))),
        ])
    }

    // MARK: Reading

    func testPiecesArriveAndThenTheEnd() throws {
        let total = 3 << 20
        let sent = (0..<total).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ $0 >> 9) }
        let server = try XCTUnwrap(LoopbackServer(.sendThenClose(sent)))
        defer { server.stop() }

        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        let recorder = StreamRecorder()
        recorder.start(stream, react: keepReading(stream, maximumLength: 262_144))
        XCTAssertTrue(recorder.waitForEnd())
        recorder.settle()

        XCTAssertEqual(recorder.events.first, .ready)
        XCTAssertEqual(recorder.ends, [.closedByPeer])
        XCTAssertEqual(recorder.events.last, .ended(.closedByPeer))
        XCTAssertEqual(recorder.eventsOffQueue, 0)
        // Every byte, in order, in pieces no longer than was asked for and
        // never empty.
        XCTAssertEqual(recorder.bytes.count, total)
        XCTAssertTrue(recorder.bytes == sent)
        let pieces = recorder.pieces
        XCTAssertGreaterThan(pieces.count, 1)
        XCTAssertLessThanOrEqual(pieces.max() ?? 0, 262_144)
        XCTAssertGreaterThanOrEqual(pieces.min() ?? 0, 1)
    }

    func testASmallMaximumIsHonoured() throws {
        let sent = (0..<1_000).map { UInt8(truncatingIfNeeded: $0) }
        let server = try XCTUnwrap(LoopbackServer(.sendThenClose(sent)))
        defer { server.stop() }

        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        let recorder = StreamRecorder()
        recorder.start(stream, react: keepReading(stream, maximumLength: 7))
        XCTAssertTrue(recorder.waitForEnd())
        XCTAssertEqual(recorder.bytes, sent)
        XCTAssertLessThanOrEqual(recorder.pieces.max() ?? 0, 7)
        XCTAssertEqual(recorder.ends, [.closedByPeer])
    }

    func testNothingArrivesUntilItIsAskedFor() throws {
        let server = try XCTUnwrap(LoopbackServer(.sendThenClose([1, 2, 3, 4])))
        defer { server.stop() }

        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        let recorder = StreamRecorder()
        let isReady = DispatchSemaphore(value: 0)
        recorder.start(stream) { event in
            if case .ready = event { isReady.signal() }
        }
        XCTAssertEqual(isReady.wait(timeout: .now() + 20), .success)
        // The server has sent and closed, and the client has asked for
        // nothing: no bytes, and no end either.
        let quiet = expectation(description: "nothing arrives unasked")
        quiet.isInverted = true
        wait(for: [quiet], timeout: 0.3)
        recorder.settle()
        XCTAssertEqual(recorder.events, [.ready])

        stream.receive(maximumLength: 2)
        XCTAssertTrue(recorder.waitUntil { $0.bytes.count == 2 })
        XCTAssertEqual(recorder.bytes, [1, 2])
        stream.receive(maximumLength: 100)
        XCTAssertTrue(recorder.waitUntil { $0.bytes.count == 4 })
        XCTAssertEqual(recorder.bytes, [1, 2, 3, 4])
        stream.receive(maximumLength: 100)
        XCTAssertTrue(recorder.waitForEnd())
        XCTAssertEqual(recorder.ends, [.closedByPeer])
    }

    // MARK: Writing

    func testWhatIsSentArrivesAndIsReported() throws {
        let server = try XCTUnwrap(LoopbackServer(.echo))
        defer { server.stop() }

        let message = (0..<70_000).map { UInt8(truncatingIfNeeded: $0 &* 17) }
        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        let recorder = StreamRecorder()
        recorder.start(stream) { [weak stream, message] event in
            switch event {
            case .ready:
                // Two writes, in order.
                stream?.send(Data(message[..<10]))
                stream?.send(Data(message[10...]))
                stream?.receive(maximumLength: 65_536)
            case .bytes:
                stream?.receive(maximumLength: 65_536)
            case .sent, .ended:
                break
            }
        }
        XCTAssertTrue(recorder.waitUntil { $0.bytes.count == message.count && $0.sent == message.count })
        XCTAssertEqual(recorder.bytes, message)
        XCTAssertEqual(recorder.sent, message.count)
        XCTAssertEqual(recorder.eventsOffQueue, 0)

        stream.cancel()
        XCTAssertTrue(recorder.waitForEnd())
        XCTAssertEqual(recorder.ends, [.cancelled])
    }

    // MARK: Ends

    func testARefusedPortFailsAtOnce() throws {
        // Nothing listens on port 1 of loopback.
        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: 1))
        let recorder = StreamRecorder()
        let began = Date()
        recorder.start(stream)
        // Far inside the 15 seconds a connection attempt may take.
        XCTAssertTrue(recorder.waitForEnd(seconds: 10))
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
        recorder.settle()

        XCTAssertEqual(recorder.events.count, 1)
        guard case .ended(.refused(let reason))? = recorder.events.first else {
            return XCTFail("ended as \(recorder.events)")
        }
        XCTAssertEqual(reason, "Connection refused")
        XCTAssertEqual(recorder.eventsOffQueue, 0)
    }

    func testCancelEndsOnceWhateverWasOutstanding() throws {
        let server = try XCTUnwrap(LoopbackServer(.silent))
        defer { server.stop() }

        // With a receive waiting.
        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        let recorder = StreamRecorder()
        let isReady = DispatchSemaphore(value: 0)
        recorder.start(stream) { [weak stream] event in
            if case .ready = event {
                stream?.receive(maximumLength: 100)
                isReady.signal()
            }
        }
        XCTAssertEqual(isReady.wait(timeout: .now() + 20), .success)
        stream.cancel()
        stream.cancel()
        XCTAssertTrue(recorder.waitForEnd())
        // Late completions of the cancelled connection change nothing.
        stream.receive(maximumLength: 100)
        stream.send(Data([1]))
        let late = expectation(description: "nothing after the end")
        late.isInverted = true
        wait(for: [late], timeout: 0.3)
        recorder.settle()
        XCTAssertEqual(recorder.events, [.ready, .ended(.cancelled)])

        // Before it was started.
        let early = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        early.cancel()
        let second = StreamRecorder()
        second.start(early)
        XCTAssertTrue(second.waitForEnd())
        second.settle()
        XCTAssertEqual(second.events, [.ended(.cancelled)])

        // A second start does nothing.
        second.start(early)
        second.settle()
        XCTAssertEqual(second.events, [.ended(.cancelled)])
    }

    func testAPeerThatClosesAtOnce() throws {
        let server = try XCTUnwrap(LoopbackServer(.sendThenClose([])))
        defer { server.stop() }

        let stream = try XCTUnwrap(NetworkByteStream(host: loopback, port: server.port))
        let recorder = StreamRecorder()
        recorder.start(stream, react: keepReading(stream, maximumLength: 100))
        XCTAssertTrue(recorder.waitForEnd())
        recorder.settle()
        // No empty piece: the end alone.
        XCTAssertEqual(recorder.events, [.ready, .ended(.closedByPeer)])
    }
}
