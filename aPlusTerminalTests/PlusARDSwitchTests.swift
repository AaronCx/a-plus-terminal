#if MESHYY
import XCTest
import PlusARD
import RemoteCore
@testable import aPlusTerminal

/// The beta-only switch to PlusARD for Mac monitors (Settings → Diagnostics
/// → Mac monitor backend), what PlusARD is told about a Mac, and the host
/// record it learns, kept with the monitor. Backends are built for a closed
/// port on loopback and driven by hand; nothing reaches a real machine.
@MainActor
final class PlusARDSwitchTests: XCTestCase {
    private let suiteName = "PlusARDSwitchTests"
    private var defaults: UserDefaults!
    private var savedChoices: [String: Any] = [:]
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        for key in [VNCBackendChoice.defaultsKey, VNCMacBackendChoice.defaultsKey] {
            savedChoices[key] = UserDefaults.standard.object(forKey: key)
        }
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        for key in [VNCBackendChoice.defaultsKey, VNCMacBackendChoice.defaultsKey] {
            if let value = savedChoices[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    private func choose(others: VNCBackendChoice, macs: VNCMacBackendChoice) {
        UserDefaults.standard.set(others.rawValue, forKey: VNCBackendChoice.defaultsKey)
        UserDefaults.standard.set(macs.rawValue, forKey: VNCMacBackendChoice.defaultsKey)
    }

    private func mac(port: Int = 1) -> Server {
        var server = Server(name: "Mini", host: "127.0.0.1", port: port, username: "me", kind: .vncMonitor,
                            vncAuthMethod: .ard)
        server.vncHostKind = .mac
        return server
    }

    private func typeName(_ backend: any RemoteDesktopBackend) -> String {
        String(describing: type(of: backend))
    }

    // MARK: The setting

    func testTheMacChoiceFollowsTheOtherMonitorsUnlessPlusARDIsStored() {
        XCTAssertEqual(VNCMacBackendChoice.stored(in: defaults), .sameAsOthers)
        defaults.set("plusard", forKey: VNCMacBackendChoice.defaultsKey)
        XCTAssertEqual(VNCMacBackendChoice.stored(in: defaults), .plusARD)
        for unknown in ["", "PlusARD", "plusrfb", "royalvnc"] {
            defaults.set(unknown, forKey: VNCMacBackendChoice.defaultsKey)
            XCTAssertEqual(VNCMacBackendChoice.stored(in: defaults), .sameAsOthers, unknown)
        }
        XCTAssertEqual(VNCMacBackendChoice.allCases, [.sameAsOthers, .plusARD])
        XCTAssertEqual(VNCMacBackendChoice.plusARD.label, "PlusARD (ours, new)")
        // PlusARD is not a choice for other computers.
        defaults.set("plusard", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC)
    }

    func testAppSettingsWritesTheMacChoice() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.vncMacBackend, .sameAsOthers)
        settings.vncMacBackend = .plusARD
        XCTAssertEqual(defaults.string(forKey: VNCMacBackendChoice.defaultsKey), "plusard")
        XCTAssertEqual(AppSettings(defaults: defaults).vncMacBackend, .plusARD)
    }

    func testOnlyAMacMonitorGetsPlusARD() {
        var other = mac()
        other.vncHostKind = .vnc
        choose(others: .royalVNC, macs: .plusARD)
        XCTAssertEqual(typeName(VNCBackendChoice.backend(for: mac())), "PlusARDBackend")
        XCTAssertTrue(VNCBackendChoice.backend(for: other) is RoyalVNCConnectionAdapter)
        // A monitor saved before the kind existed, with the Mac sign-in.
        var old = mac()
        old.vncHostKind = nil
        XCTAssertEqual(typeName(VNCBackendChoice.backend(for: old)), "PlusARDBackend")

        // Unless PlusARD is chosen, a Mac gets what every monitor gets, as
        // before PlusARD existed.
        choose(others: .plusRFB, macs: .sameAsOthers)
        XCTAssertEqual(typeName(VNCBackendChoice.backend(for: mac())), "PlusRFBBackend")
        choose(others: .royalVNC, macs: .sameAsOthers)
        XCTAssertTrue(VNCBackendChoice.backend(for: mac()) is RoyalVNCConnectionAdapter)
    }

    func testWhatPlusARDIsToldAboutAMac() {
        var server = mac(port: 5901)
        server.vncQuality = .sharp
        var configuration = VNCMacBackendChoice.configuration(for: server)
        XCTAssertEqual(configuration.host, "127.0.0.1")
        XCTAssertEqual(configuration.port, 5901)
        XCTAssertEqual(configuration.quality, .sharp)
        XCTAssertEqual(configuration.clipboard, .off, "nothing of either clipboard travels")
        XCTAssertEqual(configuration.mode, .automatic)
        XCTAssertEqual(configuration.hostRecord, PlusARDConfiguration.HostRecord())
        XCTAssertEqual(configuration.unencryptedFallback, .ifNeverProved)

        server.macSessionMode = "standardBasic"
        server.macHostRecord = MacHostRecord(hasProvedAccount: true, publicKeyDigest: Data([1, 2, 3]))
        configuration = VNCMacBackendChoice.configuration(for: server)
        XCTAssertEqual(configuration.mode, .standardBasic)
        XCTAssertEqual(configuration.hostRecord,
                       PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: [1, 2, 3]))
        server.macSessionMode = "turbo"
        XCTAssertEqual(VNCMacBackendChoice.configuration(for: server).mode, .automatic, "a mode this build does not know")
        for quality in VNCQuality.allCases {
            XCTAssertEqual(quality.plusARDQuality.rawValue, quality.rawValue)
        }
        // The edit form offers every mode PlusARD has, under its own name,
        // in PlusARD's order, saved as PlusARD's raw value.
        XCTAssertEqual(VNCMacSessionMode.allCases.map(\.plusARDMode), PlusARDConfiguration.Mode.allCases)
        XCTAssertEqual(VNCMacSessionMode.allCases.map(\.rawValue), PlusARDConfiguration.Mode.allCases.map(\.rawValue))
        XCTAssertEqual(VNCMacSessionMode.allCases.map(\.label),
                       ["Automatic", "Standard", "Standard (basic)", "VNC, not encrypted"])
        for mode in PlusARDConfiguration.Mode.allCases {
            server.macSessionMode = mode.rawValue
            XCTAssertEqual(VNCMacBackendChoice.configuration(for: server).mode, mode)
        }
    }

    func testTheRecordMapsBothWays() {
        let ours = MacHostRecord(hasProvedAccount: true, publicKeyDigest: Data(repeating: 9, count: 32))
        XCTAssertEqual(MacHostRecord(PlusARDConfiguration.HostRecord(ours)), ours)
        let none = MacHostRecord(hasProvedAccount: false, publicKeyDigest: nil)
        XCTAssertEqual(MacHostRecord(PlusARDConfiguration.HostRecord(none)), none)
    }

    // MARK: The host record, kept the moment PlusARD learns it

    /// A manager with its own factory (Settings, read at each call) and a
    /// list of what it built, and a store on a file of its own.
    private func harness() -> (VNCMonitorManager, ServerStore, () -> [any RemoteDesktopBackend]) {
        let store = ServerStore(fileURL: fileURL)
        var built: [any RemoteDesktopBackend] = []
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        serverStore: store,
                                        makeConnection: { server in
                                            let backend = VNCBackendChoice.backend(for: server)
                                            built.append(backend)
                                            return backend
                                        })
        return (manager, store, { built })
    }

    func testTheRecordIsSavedWhenPlusARDLearnsItNotAtConnected() throws {
        choose(others: .royalVNC, macs: .plusARD)
        let (manager, store, built) = harness()
        let server = mac()
        store.add(server)
        let session = manager.open(server: server)
        defer { manager.close(session) }
        let backend = try XCTUnwrap(built().first as? PlusARDBackend)
        let hook = try XCTUnwrap(backend.onHostRecordChange, "set before connect()")

        // The Mac's proof was right; the session never reaches .connected.
        hook(PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: [4, 5]))
        let expected = MacHostRecord(hasProvedAccount: true, publicKeyDigest: Data([4, 5]))
        XCTAssertEqual(store.server(for: server.id)?.macHostRecord, expected)
        XCTAssertEqual(ServerStore(fileURL: fileURL).server(for: server.id)?.macHostRecord, expected, "on disk at once")
        XCTAssertEqual(session.server.macHostRecord, expected)
        // The session's copy equals the saved entry: opening the monitor
        // again reuses it.
        XCTAssertTrue(manager.open(server: try XCTUnwrap(store.server(for: server.id))) === session)

        // The failure ends the attempt; Retry connects with the record.
        backend.delegate?.backend(backend, didChangeState: .disconnected(
            RemoteBackendError(.connection, message: "The Mac sent nothing.")))
        session.retry()
        let next = try XCTUnwrap(built().last as? PlusARDBackend)
        XCTAssertFalse(next === backend)
        XCTAssertEqual(next.hostRecord, PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: [4, 5]))
    }

    func testTheQuietRetryAndAnEditKeepTheRecord() throws {
        choose(others: .royalVNC, macs: .plusARD)
        let (manager, store, built) = harness()
        let server = mac()
        store.add(server)
        let session = manager.open(server: server)
        defer { manager.close(session) }
        let first = try XCTUnwrap(built().first as? PlusARDBackend)
        first.onHostRecordChange?(PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: [7]))
        session.backend(first, didChangeState: .connected)

        // The tester leaves PlusARD while the Monitor is up; the link drops:
        // the quiet retry is PlusARD again, with the record.
        choose(others: .royalVNC, macs: .sameAsOthers)
        session.backend(first, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Lost.")))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "plusard")
        XCTAssertEqual(built().count, 1, "the quiet retry does not ask the factory")

        // An edit saved from a copy taken before the record was learnt.
        choose(others: .royalVNC, macs: .plusARD)
        var edit = server
        edit.vncQuality = .fast
        manager.saveEdited(edit, in: store)
        let afterEdit = try XCTUnwrap(built().last as? PlusARDBackend)
        XCTAssertEqual(afterEdit.hostRecord, PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: [7]))
        XCTAssertEqual(store.server(for: server.id)?.macHostRecord?.hasProvedAccount, true)
    }

    func testARecordFromAConnectionToAnOldAddressIsNotKept() throws {
        choose(others: .royalVNC, macs: .plusARD)
        let (manager, store, built) = harness()
        let server = mac()
        store.add(server)
        let session = manager.open(server: server)
        defer { manager.close(session) }
        let backend = try XCTUnwrap(built().first as? PlusARDBackend)
        // The monitor is moved to another port while this attempt runs.
        var moved = server
        moved.port = 2
        store.update(moved)
        backend.onHostRecordChange?(PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: nil))
        XCTAssertNil(store.server(for: server.id)?.macHostRecord)
    }
}
#endif
