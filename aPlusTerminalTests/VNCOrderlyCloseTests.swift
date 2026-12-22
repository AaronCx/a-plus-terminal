import RemoteCore
import XCTest
@testable import aPlusTerminal

/// A host that closes an established session in an orderly way
/// (`.disconnected(nil)`, which nobody here asked for) gets the one quiet
/// retry a broken connection gets, and never more than that in a row: a host
/// that closes every session it starts must end on the card, not in a loop.
@MainActor
final class VNCOrderlyCloseTests: XCTestCase {
    private var factory: RecordingBackendFactory!
    private var clock: TestInputClock!

    private let blip = RemoteBackendError(.connection, message: "The network connection was lost.")
    private let closedByHost = VNCMonitorSessionState.failed("The host closed the connection.")

    override func setUp() {
        super.setUp()
        factory = RecordingBackendFactory()
        clock = TestInputClock()
    }

    override func tearDown() {
        clock.cancelSleeps()
        super.tearDown()
    }

    private func server(_ method: VNCAuthMethod = .ard) -> Server {
        Server(name: "studio", host: "127.0.0.1", port: 5900, username: "me", kind: .vncMonitor, vncAuthMethod: method)
    }

    private func connectedSession(_ server: Server? = nil) -> VNCMonitorSession {
        let session = VNCMonitorSession(server: server ?? self.server(),
                                        passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: factory.make, inputClock: clock.clock)
        session.connect()
        factory.latest.comeUp()
        XCTAssertEqual(session.state, .connected)
        return session
    }

    func testAnOrderlyCloseIsRetriedOnceAndTheMonitorComesBack() {
        let session = connectedSession()
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(factory.created.count, 2)
        XCTAssertEqual(factory.latest.connectCalls, 1)
        factory.latest.comeUp()
        XCTAssertEqual(session.state, .connected)
        session.close()
    }

    /// The host closes each session right after it started it. However long
    /// that goes on, the session connects twice and then says so.
    func testAHostThatClosesEverySessionIsNotReconnectedToForever() {
        let session = connectedSession()
        for _ in 0..<50 where session.state == .connected {
            clock.now += 1
            factory.latest.emit(.disconnected(nil))
            if session.state == .reconnecting { factory.latest.comeUp() }
        }
        XCTAssertEqual(session.state, closedByHost)
        XCTAssertEqual(factory.created.count, 2, "one connection, one quiet retry")
        session.close()
    }

    /// The same for a connection that breaks right after it came up.
    func testAConnectionThatBreaksEveryTimeIsNotReconnectedToForever() {
        let session = connectedSession()
        for _ in 0..<50 where session.state == .connected {
            clock.now += 1
            factory.latest.emit(.disconnected(blip))
            if session.state == .reconnecting { factory.latest.comeUp() }
        }
        XCTAssertEqual(session.state, .failed(blip.message))
        XCTAssertEqual(factory.created.count, 2)
        session.close()
    }

    /// A close and a break draw on the same one retry.
    func testACloseAfterARetriedBreakIsNotRetriedAgain() {
        let session = connectedSession()
        factory.latest.emit(.disconnected(blip))
        factory.latest.comeUp()
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, closedByHost)
        XCTAssertEqual(factory.created.count, 2)
        session.close()
    }

    /// The retry is for every connection that did its work: one that stayed
    /// up long enough earns it again, one that did not does not.
    func testAConnectionThatStayedUpEarnsTheRetryAgain() {
        let session = connectedSession()
        factory.latest.emit(.disconnected(nil))
        factory.latest.comeUp()
        clock.now += VNCMonitorSession.quietRetryRenewal
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(factory.created.count, 3)

        factory.latest.comeUp()
        clock.now += VNCMonitorSession.quietRetryRenewal - 1
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, closedByHost)
        XCTAssertEqual(factory.created.count, 3)

        // The person's own Retry starts over.
        session.retry()
        factory.latest.comeUp()
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(factory.created.count, 5)
        session.close()
    }

    /// Time spent waiting for a connection is not time it was up.
    func testOnlyTheTimeAConnectionWasUpCounts() {
        let session = connectedSession()
        factory.latest.emit(.disconnected(nil))
        clock.now += 10 * VNCMonitorSession.quietRetryRenewal
        factory.latest.comeUp()
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, closedByHost)
        session.close()
    }

    func testACloseBeforeTheSessionWasUpIsNotRetried() {
        let session = VNCMonitorSession(server: server(), passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: factory.make, inputClock: clock.clock)
        session.connect()
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .failed("Connection closed."))
        XCTAssertEqual(factory.created.count, 1)
        session.close()
    }

    /// What the person ends stays ended, whatever the old connection still
    /// reports.
    func testAnEndThePersonAskedForIsNotRetried() {
        let paused = connectedSession()
        let first = factory.latest
        paused.suspend()
        paused.backend(first, didChangeState: .disconnected(nil))
        XCTAssertEqual(paused.state, .suspended)
        XCTAssertEqual(factory.created.count, 1)

        let closed = connectedSession()
        let second = factory.latest
        closed.close()
        closed.backend(second, didChangeState: .disconnected(nil))
        XCTAssertEqual(closed.state, .closed)
        XCTAssertEqual(factory.created.count, 2)
    }

    /// Another Quality on a Mac: the session closes its own connection and
    /// opens the next at once. The old one's end is not an end the host
    /// chose, so it uses nothing up. The Mac may close the new one at first:
    /// before its first byte the client itself goes on trying (the session
    /// hears only `.connecting`), after it the one quiet retry is there, and
    /// then the card.
    func testAQualityChangeOnAMacEndsInAConnectionOrOnTheCard() {
        let session = connectedSession()
        let old = factory.latest
        var faster = session.server
        faster.vncQuality = .fast
        session.reconnect(applying: faster)
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(old.disconnectCalls, 1)
        XCTAssertNil(old.delegate)
        session.backend(old, didChangeState: .disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting, "the old connection's end is not the new one's")
        XCTAssertEqual(factory.created.count, 2)

        // The client tries again by itself for a while.
        for _ in 0..<5 { factory.latest.emit(.connecting) }
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(factory.created.count, 2)

        factory.latest.comeUp()
        factory.latest.emit(.disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting, "the one quiet retry")
        XCTAssertEqual(factory.created.count, 3)
        XCTAssertEqual(factory.servers.last?.vncQuality, .fast)
        factory.latest.emit(.disconnected(RemoteBackendError(.connection, message: "The host closed the connection at once.")))
        XCTAssertEqual(session.state, .failed("The host closed the connection at once."))
        XCTAssertEqual(factory.created.count, 3)
        session.close()
    }
}
