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
    private var savedChoice: Any?
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        savedChoice = UserDefaults.standard.object(forKey: VNCMacBackendChoice.defaultsKey)
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        if let savedChoice {
            UserDefaults.standard.set(savedChoice, forKey: VNCMacBackendChoice.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: VNCMacBackendChoice.defaultsKey)
        }
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    private func choose(_ macs: VNCMacBackendChoice) {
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
        XCTAssertEqual(VNCMacBackendChoice.allCases.map(\.label), ["Same as other monitors", "Encrypted (new)"],
                       "what each does, and no client's name")
    }

    /// Build 80 stored which VNC client a monitor uses. There is one now:
    /// whatever that key holds changes nothing and is left alone, and the Mac
    /// choice stored beside it still counts.
    func testTheStoredChoiceOfTheRemovedSwitchIsIgnored() {
        var pc = mac()
        pc.vncHostKind = .vnc
        let removedKey = "vncBackendChoice"
        let before = UserDefaults.standard.object(forKey: removedKey)
        defer {
            if let before {
                UserDefaults.standard.set(before, forKey: removedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: removedKey)
            }
        }
        for stale: Any in ["royalvnc", "plusrfb", "plusard", "", 7] {
            defaults.set(stale, forKey: removedKey)
            defaults.set("plusard", forKey: VNCMacBackendChoice.defaultsKey)
            XCTAssertEqual(AppSettings(defaults: defaults).vncMacBackend, .plusARD, "\(stale)")
            defaults.removeObject(forKey: VNCMacBackendChoice.defaultsKey)
            XCTAssertEqual(AppSettings(defaults: defaults).vncMacBackend, .sameAsOthers, "\(stale)")

            UserDefaults.standard.set(stale, forKey: removedKey)
            choose(.sameAsOthers)
            XCTAssertEqual(typeName(VNCMacBackendChoice.backend(for: mac())), "PlusRFBBackend", "\(stale)")
            XCTAssertEqual(typeName(VNCMacBackendChoice.backend(for: pc)), "PlusRFBBackend", "\(stale)")
        }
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
        choose(.plusARD)
        XCTAssertEqual(typeName(VNCMacBackendChoice.backend(for: mac())), "PlusARDBackend")
        XCTAssertEqual(typeName(VNCMacBackendChoice.backend(for: other)), "PlusRFBBackend")
        // A monitor saved before the kind existed, with the Mac sign-in.
        var old = mac()
        old.vncHostKind = nil
        XCTAssertEqual(typeName(VNCMacBackendChoice.backend(for: old)), "PlusARDBackend")

        // Unless PlusARD is chosen, a Mac gets what every monitor gets, as
        // before PlusARD existed.
        choose(.sameAsOthers)
        XCTAssertEqual(typeName(VNCMacBackendChoice.backend(for: mac())), "PlusRFBBackend")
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

    /// Fast is the setting for a slow network, and the way out for a Mac whose
    /// video does not look right.
    func testAMacsScreenMayComeAsVideoUnlessFastIsChosen() {
        var server = mac()
        XCTAssertTrue(VNCMacBackendChoice.configuration(for: server).highPerformance, "no quality chosen")
        for quality in VNCQuality.allCases {
            server.vncQuality = quality
            XCTAssertEqual(VNCMacBackendChoice.configuration(for: server).highPerformance, quality != .fast,
                           quality.rawValue)
        }
    }

    /// The edit form promises that the session is encrypted and that the
    /// password stays on the phone only where PlusARD is told to hold to it:
    /// with an encrypted session pinned, or in Automatic with a Mac that has
    /// proved itself. Everywhere else it says where the password may go.
    func testTheFormPromisesEncryptionOnlyWhereItHolds() {
        let promise = "The session is encrypted, and the Mac proves that it knows the account before the session goes on; the password itself never leaves this phone."
        let proof = MacHostRecord(hasProvedAccount: true, publicKeyDigest: Data([1]))
        let cases: [(mode: String?, record: MacHostRecord?, mayGoOnUnencrypted: Bool, promised: Bool)] = [
            (nil, nil, true, false),
            (nil, MacHostRecord(hasProvedAccount: false, publicKeyDigest: nil), true, false),
            (nil, proof, false, true),
            // A mode this build does not know is Automatic.
            ("turbo", nil, true, false),
            ("standard", nil, false, true),
            ("standardBasic", nil, false, true),
            ("standard", proof, false, true),
            ("vnc", nil, false, false),
            ("vnc", proof, false, false),
        ]
        for (mode, record, unencrypted, promised) in cases {
            var server = mac()
            server.macSessionMode = mode
            server.macHostRecord = record
            let label = "\(mode ?? "nil"), proved: \(record?.hasProvedAccount == true)"
            XCTAssertEqual(VNCMacBackendChoice.mayGoOnUnencrypted(server), unencrypted, label)
            let note = VNCMacBackendChoice.signInNote(for: server)
            XCTAssertEqual(note == promise, promised, label)
            if unencrypted {
                XCTAssertTrue(note?.contains("not encrypted") == true, label)
                XCTAssertTrue(note?.contains("has not proved who it is") == true, label)
            }
            let session = VNCMacBackendChoice.sessionNote(for: server)
            XCTAssertTrue(session.contains("not encrypted"), label)
            if mode == "vnc" {
                XCTAssertNil(note, "the Session footer says it: \(label)")
                XCTAssertTrue(session.hasPrefix("Your password then goes to this Mac"), label)
            }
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
                                            let backend = VNCMacBackendChoice.backend(for: server)
                                            built.append(backend)
                                            return backend
                                        })
        return (manager, store, { built })
    }

    func testTheRecordIsSavedWhenPlusARDLearnsItNotAtConnected() throws {
        choose(.plusARD)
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
        choose(.plusARD)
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
        choose(.sameAsOthers)
        session.backend(first, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Lost.")))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "screen-sharing")
        XCTAssertEqual(built().count, 1, "the quiet retry does not ask the factory")

        // An edit saved from a copy taken before the record was learnt.
        choose(.plusARD)
        var edit = server
        edit.vncQuality = .fast
        manager.saveEdited(edit, in: store)
        let afterEdit = try XCTUnwrap(built().last as? PlusARDBackend)
        XCTAssertEqual(afterEdit.hostRecord, PlusARDConfiguration.HostRecord(hasProvedAccount: true, publicKeyDigest: [7]))
        XCTAssertEqual(store.server(for: server.id)?.macHostRecord?.hasProvedAccount, true)
    }

    /// The other way round: a Mac monitor that is up on the client every
    /// monitor has keeps it over a drop, whatever Settings names by then, and
    /// every connect a person starts (a Quality save, Retry) takes the
    /// setting.
    func testTheQuietRetryKeepsTheBackendThatDropped() throws {
        choose(.sameAsOthers)
        let (manager, _, built) = harness()
        let server = mac()
        let session = manager.open(server: server)
        defer { manager.close(session) }
        let first = try XCTUnwrap(built().first)
        session.backend(first, didChangeState: .connected)

        choose(.plusARD)
        let blip = RemoteBackendError(.connection, message: "The network connection was lost.")
        session.backend(first, didChangeState: .disconnected(blip))
        XCTAssertEqual(session.state, .reconnecting, "the one quiet retry")
        XCTAssertEqual(session.frameTelemetry.report().backend, "vnc",
                       "a reconnect nobody asked for moved the Monitor to the backend Settings names now")
        XCTAssertEqual(built().count, 1)

        var faster = server
        faster.vncQuality = .fast
        session.reconnect(applying: faster)
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "screen-sharing")

        session.backend(try XCTUnwrap(built().last),
                        didChangeState: .disconnected(RemoteBackendError(.connection, message: "Refused.")))
        XCTAssertEqual(session.state, .failed("Refused."), "no second quiet retry before the connection was up")
        choose(.sameAsOthers)
        session.retry()
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "vnc")
    }

    /// An orderly close is retried with the backend that ran, too.
    func testAnOrderlyCloseIsRetriedWithTheBackendThatRan() throws {
        choose(.plusARD)
        let (manager, _, built) = harness()
        let session = manager.open(server: mac())
        defer { manager.close(session) }
        let first = try XCTUnwrap(built().first)
        session.backend(first, didChangeState: .connected)
        choose(.sameAsOthers)
        session.backend(first, didChangeState: .disconnected(nil))
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "screen-sharing")
    }

    func testARecordFromAConnectionToAnOldAddressIsNotKept() throws {
        choose(.plusARD)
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
