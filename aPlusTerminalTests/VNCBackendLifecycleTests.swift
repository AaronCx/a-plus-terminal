import RemoteCore
import XCTest
@testable import aPlusTerminal

/// No socket opens. Port zero is rejected by PlusRFB before making its
/// network connection. The retry test drives delegate events in this turn.
@MainActor
final class VNCBackendLifecycleTests: XCTestCase {
    private let server = Server(name: "fixture", host: "127.0.0.1", port: 0, username: "",
                                kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)

    func testFactoryCreatesAnIndependentFirstPartyClientForEveryAttempt() {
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
    func testQuietRetryQualitySaveAndExplicitRetryEachUseAFreshFirstPartyClient() throws {
        var built: [any RemoteDesktopBackend] = []
        var servers: [Server] = []
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: { server in
                                            let backend = VNCBackendFactory.makeBackend(for: server)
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
        XCTAssertEqual(servers, [server, server])
        XCTAssertNil(first.delegate)
        XCTAssertEqual(session.frameTelemetry.report().backend, "plusrfb")

        var faster = server
        faster.vncQuality = .fast
        session.reconnect(applying: faster)
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().quality, .fast)
        let third = try XCTUnwrap(built.last)
        session.backend(third, didChangeState: .disconnected(blip))
        XCTAssertEqual(session.state, .failed("Connection lost."), "no second quiet retry before reconnecting")
        session.retry()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "plusrfb")
        XCTAssertEqual(session.frameTelemetry.report().quality, .fast)
        XCTAssertEqual(servers, [server, server, faster, faster])
        XCTAssertEqual(Set(built.map { ObjectIdentifier($0) }).count, 4)
        for backend in built {
            XCTAssertEqual(VNCBackendFactory.shortName(of: backend), "plusrfb")
            XCTAssertTrue(backend.frameSink === session.framebufferRenderer)
            XCTAssertTrue(backend.statsSink === session.frameTelemetry)
        }
    }
    #endif
}
