import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The client every monitor has, built and wired by the app. No socket opens:
/// port zero is refused before a connection is made, and the retry test
/// drives the delegate's events itself, in one turn.
@MainActor
final class VNCBackendLifecycleTests: XCTestCase {
    private let server = Server(name: "fixture", host: "127.0.0.1", port: 0, username: "",
                                kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)

    func testFactoryCreatesAnIndependentClientForEveryAttempt() {
        let first = VNCBackendFactory.makeBackend(for: server)
        let second = VNCBackendFactory.makeBackend(for: server)
        XCTAssertFalse(first === second)
        XCTAssertEqual(String(describing: type(of: first)), "PlusRFBBackend")
        XCTAssertEqual(first.capabilities, [.updateStatistics])
        XCTAssertFalse(first.sendClipboard("fixture"))
        XCTAssertFalse(first.requestDisplay(size: RemotePixelSize(width: 800, height: 600)))
        XCTAssertNil(first.delegate)
        XCTAssertNil(first.frameSink)
        XCTAssertNil(first.statsSink)
    }

    #if MESHYY
    /// Every connection of a session is a new object with the session's own
    /// sinks: the one a person opens, the quiet retry (which the session
    /// builds itself, like the one that dropped), a Quality save and Retry.
    func testEveryConnectionOfASessionIsAFreshClientWithTheSessionsSinks() throws {
        var built: [any RemoteDesktopBackend] = []
        var servers: [Server] = []
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: { server in
                                            let backend = VNCMacBackendChoice.backend(for: server)
                                            servers.append(server)
                                            built.append(backend)
                                            return backend
                                        })
        let session = manager.open(server: server)
        defer { manager.close(session) }
        let first = try XCTUnwrap(built.first)
        XCTAssertTrue(first.frameSink === session.framebufferRenderer)
        XCTAssertTrue(first.statsSink === session.frameTelemetry)
        session.backend(first, didChangeState: .connected)
        XCTAssertEqual(session.state, .connected)

        let blip = RemoteBackendError(.connection, message: "Connection lost.")
        session.backend(first, didChangeState: .disconnected(blip))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertNil(first.delegate, "the session let go of the one that dropped")
        XCTAssertEqual(session.frameTelemetry.report().backend, "vnc")
        XCTAssertEqual(built.count, 1, "the quiet retry is not a connect a person started")
        let retry = VNCMacBackendChoice.rebuilt(like: first, for: server)
        XCTAssertEqual(retry.map(VNCMacBackendChoice.shortName), "vnc")
        XCTAssertFalse(retry === first)

        var faster = server
        faster.vncQuality = .fast
        session.reconnect(applying: faster)
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().quality, .fast)
        let second = try XCTUnwrap(built.last)
        session.backend(second, didChangeState: .disconnected(blip))
        XCTAssertEqual(session.state, .failed("Connection lost."), "no quiet retry before the connection was up")
        session.retry()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "vnc")
        XCTAssertEqual(session.frameTelemetry.report().quality, .fast)

        XCTAssertEqual(servers, [server, faster, faster])
        XCTAssertEqual(Set(built.map { ObjectIdentifier($0) }).count, 3)
        for backend in built {
            XCTAssertEqual(VNCMacBackendChoice.shortName(of: backend), "vnc")
            XCTAssertTrue(backend.frameSink === session.framebufferRenderer)
            XCTAssertTrue(backend.statsSink === session.frameTelemetry)
        }
    }
    #endif
}
