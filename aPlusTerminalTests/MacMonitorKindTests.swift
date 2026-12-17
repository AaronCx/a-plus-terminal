import XCTest
@testable import aPlusTerminal

/// A monitor's kind (Mac or another computer), its migration, and what is
/// kept per Mac: the host record and the pinned session mode.
final class MacMonitorKindTests: XCTestCase {
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("servers-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    private func monitor(_ method: VNCAuthMethod?, kind: VNCHostKind? = nil) -> Server {
        var server = Server(name: "Mini", host: "mini.local", port: 5900, username: "me",
                            kind: .vncMonitor, vncAuthMethod: method)
        server.vncHostKind = kind
        return server
    }

    private let record = MacHostRecord(hasProvedAccount: true, publicKeyDigest: Data(repeating: 7, count: 32))

    // MARK: The kind and its migration

    func testAMonitorWithoutAKindReadsAsWhatItsMethodSays() {
        XCTAssertEqual(monitor(.ard).effectiveVNCHostKind, .mac)
        XCTAssertEqual(monitor(nil).effectiveVNCHostKind, .mac, "no method: the Mac sign-in, as the form reads it")
        XCTAssertEqual(monitor(.vncPassword).effectiveVNCHostKind, .vnc)
        XCTAssertEqual(monitor(VNCAuthMethod.none).effectiveVNCHostKind, .vnc)
        XCTAssertTrue(monitor(.ard).vncLooksLikeMac)
        XCTAssertFalse(monitor(.vncPassword).vncLooksLikeMac)
    }

    func testASavedKindWinsOverTheMethod() {
        XCTAssertEqual(monitor(.vncPassword, kind: .mac).effectiveVNCHostKind, .mac)
        XCTAssertEqual(monitor(.ard, kind: .vnc).effectiveVNCHostKind, .vnc)
        XCTAssertFalse(monitor(.ard, kind: .vnc).vncLooksLikeMac)
        // The input defaults follow the kind.
        XCTAssertEqual(monitor(.ard, kind: .vnc).effectiveVNCPointerMode, .touch)
        XCTAssertTrue(monitor(.ard, kind: .vnc).effectiveVNCCommandSendsControl)
    }

    func testTheNewFieldsSurviveASaveAndARead() throws {
        var mac = monitor(.ard, kind: .mac)
        mac.macHostRecord = record
        mac.macSessionMode = "standard"
        let decoded = try JSONDecoder().decode([Server].self, from: JSONEncoder().encode([mac]))
        XCTAssertEqual(decoded, [mac])
    }

    func testAnOldListDecodesUnchangedAndIsNotRewritten() throws {
        let json = #"[{"id":"6A0D6E2E-2B0B-4C59-8E8B-3E2C7C8E9F01","name":"Mini","host":"mini.local","port":5900,"username":"me","kind":"vncMonitor","vncAuthMethod":"ard"},{"name":"PC","host":"pc","port":5901,"username":"","kind":"vncMonitor","vncAuthMethod":"vncPassword"}]"#
        let servers = try JSONDecoder().decode([Server].self, from: Data(json.utf8))
        XCTAssertEqual(servers.count, 2)
        XCTAssertNil(servers[0].vncHostKind, "nothing is rewritten: the kind is read, not stored")
        XCTAssertEqual(servers[0].effectiveVNCHostKind, .mac)
        XCTAssertEqual(servers[1].effectiveVNCHostKind, .vnc)
        XCTAssertNil(servers[0].macHostRecord)
        XCTAssertNil(servers[0].macSessionMode)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(servers)) as? [[String: Any]]
        XCTAssertNil(saved?[0]["vncHostKind"], "an old entry saved again still has no kind")
    }

    /// A list written by a newer build, with values this one does not know,
    /// decodes whole: one entry that fails empties the list.
    func testUnknownValuesOfTheNewFieldsNeverEmptyTheList() throws {
        let json = #"[{"name":"Mini","host":"mini.local","port":5900,"username":"me","kind":"vncMonitor","vncAuthMethod":"ard","vncHostKind":"tablet","macHostRecord":{"proof":3},"macSessionMode":7},{"name":"Shell","host":"h","username":"u"}]"#
        let servers = try JSONDecoder().decode([Server].self, from: Data(json.utf8))
        XCTAssertEqual(servers.count, 2)
        XCTAssertNil(servers[0].vncHostKind)
        XCTAssertEqual(servers[0].effectiveVNCHostKind, .mac, "falls back to the method")
        XCTAssertNil(servers[0].macHostRecord)
        XCTAssertNil(servers[0].macSessionMode)
    }

    /// An older build keeps only the keys it knows when it saves the list
    /// again. A Mac is saved with the Mac sign-in as its method too, so that
    /// list still reads as a Mac, here and in the older build.
    func testAnOlderBuildsSaveStillReadsAsAMac() throws {
        var mac = monitor(.ard, kind: .mac)
        mac.macHostRecord = record
        mac.macSessionMode = "standardBasic"
        var other = monitor(.vncPassword, kind: .vnc)
        other.name = "PC"
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([mac, other])) as? [[String: Any]])
        XCTAssertEqual(objects[0]["vncAuthMethod"] as? String, "ard")
        for index in objects.indices {
            for key in ["vncHostKind", "macHostRecord", "macSessionMode"] {
                objects[index].removeValue(forKey: key)
            }
        }
        let resaved = try JSONDecoder().decode([Server].self, from: JSONSerialization.data(withJSONObject: objects))
        XCTAssertEqual(resaved.count, 2)
        XCTAssertEqual(resaved[0].effectiveVNCHostKind, .mac)
        XCTAssertEqual(resaved[1].effectiveVNCHostKind, .vnc)
        XCTAssertEqual(resaved[0].id, mac.id)
    }

    // MARK: The host record in the store

    func testTheRecordIsSavedAtOnceAndKeptAcrossLaunches() {
        let store = ServerStore(fileURL: fileURL)
        let mac = monitor(.ard, kind: .mac)
        store.add(mac)
        XCTAssertTrue(store.saveMacHostRecord(record, learntWith: mac))
        XCTAssertEqual(ServerStore(fileURL: fileURL).server(for: mac.id)?.macHostRecord, record)
    }

    /// The edit form holds a copy taken before the connection learnt the
    /// record; its Save must not lose it.
    func testAnEditFromAnOlderCopyKeepsTheRecord() {
        let store = ServerStore(fileURL: fileURL)
        var copy = monitor(.ard, kind: .mac)
        store.add(copy)
        store.saveMacHostRecord(record, learntWith: copy)
        copy.name = "Studio"
        copy.vncQuality = .sharp
        copy.macSessionMode = "standard"
        store.update(copy)
        let saved = ServerStore(fileURL: fileURL).server(for: copy.id)
        XCTAssertEqual(saved?.macHostRecord, record)
        XCTAssertEqual(saved?.name, "Studio")
        XCTAssertEqual(saved?.macSessionMode, "standard")
    }

    func testAnEditCannotWriteARecordOfItsOwn() {
        let store = ServerStore(fileURL: fileURL)
        var copy = monitor(.ard, kind: .mac)
        store.add(copy)
        copy.macHostRecord = record
        store.update(copy)
        XCTAssertNil(store.server(for: copy.id)?.macHostRecord)
    }

    func testChangingTheKindTheHostOrThePortClearsTheRecord() {
        let changes: [(String, (inout Server) -> Void)] = [
            ("host", { $0.host = "studio.local" }),
            ("port", { $0.port = 5901 }),
            ("kind", { $0.vncHostKind = .vnc }),
            ("method of an entry without a kind", { $0.vncHostKind = nil; $0.vncAuthMethod = .vncPassword }),
            ("entry kind", { $0.kind = .ssh }),
        ]
        for (what, change) in changes {
            let store = ServerStore(fileURL: fileURL)
            let original = monitor(.ard, kind: what == "method of an entry without a kind" ? nil : .mac)
            store.add(original)
            store.saveMacHostRecord(record, learntWith: original)
            var edited = original
            change(&edited)
            store.update(edited)
            XCTAssertNil(store.server(for: original.id)?.macHostRecord, "a changed \(what) keeps the record")
            XCTAssertNil(ServerStore(fileURL: fileURL).server(for: original.id)?.macHostRecord, what)
            store.remove(id: original.id)
        }
    }

    func testARecordLearntAtAnOldAddressIsNotSaved() {
        let store = ServerStore(fileURL: fileURL)
        let connected = monitor(.ard, kind: .mac)
        store.add(connected)
        var moved = connected
        moved.host = "studio.local"
        store.update(moved)
        XCTAssertFalse(store.saveMacHostRecord(record, learntWith: connected))
        XCTAssertNil(store.server(for: connected.id)?.macHostRecord)
        XCTAssertFalse(store.saveMacHostRecord(record, learntWith: monitor(.ard)), "an entry the store does not have")
    }
}
