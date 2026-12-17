#if MESHYY
import XCTest
import RemoteCore
@testable import aPlusTerminal

/// The beta-only switch between RoyalVNC and PlusRFB (Settings → Diagnostics
/// → Monitor VNC backend). Nothing here opens a connection: a backend is
/// built and looked at, never connected.
@MainActor
final class VNCBackendChoiceTests: XCTestCase {
    private let suiteName = "VNCBackendChoiceTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testRoyalVNCUnlessPlusRFBIsStored() {
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC, "nothing stored: the shipping backend")
        defaults.set("plusrfb", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .plusRFB)
        defaults.set("royalvnc", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC)
        // A value this build does not know, from a later build or a typo.
        for unknown in ["PlusRFB", "plusard", "", "tigervnc"] {
            defaults.set(unknown, forKey: VNCBackendChoice.defaultsKey)
            XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC, "\"\(unknown)\" is not a backend")
        }
    }

    /// The setting writes the key the Monitor's factory reads.
    func testTheSettingWritesWhatTheFactoryReads() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.vncBackend, .royalVNC, "the default")
        settings.vncBackend = .plusRFB
        XCTAssertEqual(defaults.string(forKey: VNCBackendChoice.defaultsKey), "plusrfb")
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .plusRFB)
        XCTAssertEqual(AppSettings(defaults: defaults).vncBackend, .plusRFB, "the next launch reads it back")
        settings.vncBackend = .royalVNC
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC)
    }

    func testThePickersLabels() {
        XCTAssertEqual(VNCBackendChoice.allCases, [.royalVNC, .plusRFB], "RoyalVNC first: the default")
        XCTAssertEqual(VNCBackendChoice.royalVNC.label, "RoyalVNC (shipping)")
        XCTAssertEqual(VNCBackendChoice.plusRFB.label, "PlusRFB (ours, new)")
    }

    /// Each choice builds its own client, with the monitor's address and
    /// Quality. The tests do not import PlusRFB: the type is checked by name
    /// and its configuration read by reflection.
    func testEachChoiceBuildsItsOwnBackendForTheMonitor() throws {
        let server = Server(name: "studio", host: "127.0.0.1", port: 5975, username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none, vncQuality: .fast)

        let ours = VNCBackendChoice.plusRFB.makeBackend(for: server)
        XCTAssertEqual(String(describing: type(of: ours)), "PlusRFBBackend")
        // Its machinery, the configuration with it, lives in its core
        // since 6b.
        let configuration = try XCTUnwrap(Mirror(reflecting: ours).descendant("core", "configuration"),
                                          "PlusRFBBackend keeps its configuration in its core")
        XCTAssertEqual(Mirror(reflecting: configuration).descendant("host") as? String, "127.0.0.1")
        XCTAssertEqual(Mirror(reflecting: configuration).descendant("port") as? Int, 5975)
        let quality = try XCTUnwrap(Mirror(reflecting: configuration).descendant("quality"))
        XCTAssertEqual(String(describing: quality), "fast")

        let shipping = VNCBackendChoice.royalVNC.makeBackend(for: server)
        XCTAssertTrue(shipping is RoyalVNCConnectionAdapter)
    }

    func testEveryQualityKeepsItsNameInPlusRFB() {
        for quality in VNCQuality.allCases {
            XCTAssertEqual(String(describing: quality.plusRFBQuality), quality.rawValue)
        }
    }
}

/// A Monitor that is up keeps its backend: the one quiet retry after a drop
/// rebuilds the backend that dropped, whatever Settings names by then, and
/// every connect a person starts (a Quality save, Retry) takes the setting.
/// Real backends, never connected to anything: each is built for a closed
/// port on loopback, and the session is driven through its delegate calls by
/// hand. The factory is the manager's own (the setting, read at each call),
/// with a list of what it built.
@MainActor
final class VNCBackendQuietRetryTests: XCTestCase {
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: VNCBackendChoice.defaultsKey)
    }

    override func tearDown() {
        if let saved {
            UserDefaults.standard.set(saved, forKey: VNCBackendChoice.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: VNCBackendChoice.defaultsKey)
        }
        super.tearDown()
    }

    private func choose(_ choice: VNCBackendChoice) {
        UserDefaults.standard.set(choice.rawValue, forKey: VNCBackendChoice.defaultsKey)
    }

    func testTheQuietRetryKeepsTheBackendThatDropped() throws {
        choose(.royalVNC)
        var built: [any RemoteDesktopBackend] = []
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: { server in
                                            let backend = VNCBackendChoice.current.makeBackend(for: server)
                                            built.append(backend)
                                            return backend
                                        })
        let server = Server(name: "retry", host: "127.0.0.1", port: 1, username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none)
        let session = manager.open(server: server)
        defer { manager.close(session) }
        let first = try XCTUnwrap(built.first)
        session.backend(first, didChangeState: .connected)
        XCTAssertEqual(session.state, .connected)

        // The tester chooses PlusRFB while this Monitor is up, then the link
        // drops: the session retries once by itself, on RoyalVNC.
        choose(.plusRFB)
        let blip = RemoteBackendError(.connection, message: "The network connection was lost.")
        session.backend(first, didChangeState: .disconnected(blip))
        XCTAssertEqual(session.state, .reconnecting, "the one quiet retry")
        XCTAssertEqual(session.frameTelemetry.report().backend, "royalvnc",
                       "a reconnect nobody asked for moved the Monitor to the backend Settings names now")

        // A Quality save is a reconnect the tester asked for: the setting.
        var faster = server
        faster.vncQuality = .fast
        session.reconnect(applying: faster)
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "plusrfb")
        let second = try XCTUnwrap(built.last)
        XCTAssertEqual(VNCBackendChoice.shortName(of: second), "plusrfb")

        // So is Retry on the failure card.
        session.backend(second, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Refused.")))
        XCTAssertEqual(session.state, .failed("Refused."), "no second quiet retry before the connection was up")
        choose(.royalVNC)
        session.retry()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "royalvnc")
    }
}
#endif
