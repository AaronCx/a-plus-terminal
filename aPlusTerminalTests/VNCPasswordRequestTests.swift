import RemoteCore
import XCTest
@testable import aPlusTerminal

/// Whose password answers a host that asks for a VNC password only: never an
/// account's. That login proves nothing about the host and protects the
/// password poorly, and a host that offers an account login as well can be
/// made to look as if it did not. So the monitor's saved sign-in method
/// decides, for entries of every age.
@MainActor
final class VNCPasswordRequestTests: XCTestCase {
    private var passwords: PasswordStore!
    private var factory: RecordingBackendFactory!

    override func setUp() {
        super.setUp()
        passwords = PasswordStore(secrets: InMemorySecretStore())
        factory = RecordingBackendFactory()
    }

    private func monitor(_ method: VNCAuthMethod?, name: String, hasPassword: Bool = true) throws -> Server {
        var server = Server(name: "studio", host: "127.0.0.1", port: 5900, username: name, kind: .vncMonitor,
                            vncAuthMethod: method)
        if hasPassword {
            let ref = UUID()
            try passwords.setPassword("pw", for: ref) // lastgate-ignore (test fixture)
            server.passwordRef = ref
        }
        return server
    }

    private func openSession(_ server: Server) -> VNCMonitorSession {
        let session = VNCMonitorSession(server: server, passwords: passwords, makeConnection: factory.make)
        session.connect()
        return session
    }

    /// What the session answers. Fails when it answers not at all, or twice.
    private func answer(_ session: VNCMonitorSession, to form: RemoteCredentialRequest.Form,
                        file: StaticString = #filePath, line: UInt = #line) -> RemoteCredential? {
        var answers: [RemoteCredential?] = []
        session.backend(factory.latest, didRequest: RemoteCredentialRequest(form: form)) { answers.append($0) }
        XCTAssertEqual(answers.count, 1, "one answer", file: file, line: line)
        return answers.first ?? nil
    }

    /// As the client reports a request that got no password.
    private let noneGiven = RemoteBackendError(
        .authentication, message: "This host asks for a VNC password, and none was given for it.")

    func testOnlyAVNCPasswordAnswersARequestForOne() throws {
        let cases: [(method: VNCAuthMethod?, name: String, answered: Bool)] = [
            (.ard, "me", false),
            // The form refuses to save this one; a list can still hold it.
            (.ard, "", false),
            (.vncPassword, "", true),
            // A name left over from another method does not change the method.
            (.vncPassword, "me", true),
            // No method saved: with a name the password is that account's,
            // without one it belongs to nobody else but VNC.
            (nil, "me", false),
            (nil, "", true),
        ]
        for (method, name, answered) in cases {
            let session = openSession(try monitor(method, name: name))
            let label = "method \(method?.rawValue ?? "missing"), name \"\(name)\""
            XCTAssertEqual(answer(session, to: .password), answered ? .password("pw") : nil, label)
            XCTAssertEqual(session.server.vncPasswordIsAnAccounts, !answered, label)
            session.close()
        }
    }

    func testAnAccountStillAnswersARequestForAnAccount() throws {
        for method in [VNCAuthMethod.ard, nil] {
            let session = openSession(try monitor(method, name: "me"))
            XCTAssertEqual(answer(session, to: .usernameAndPassword), .usernamePassword(username: "me", password: "pw"))
            session.close()
        }
        // A VNC password is not an account's either: there is no name.
        let session = openSession(try monitor(.vncPassword, name: ""))
        XCTAssertNil(answer(session, to: .usernameAndPassword))
        session.close()
    }

    func testThePersonReadsWhyThePasswordWasKeptBackAndWhatToDo() throws {
        let session = openSession(try monitor(.ard, name: "me"))
        XCTAssertNil(answer(session, to: .password))
        factory.latest.emit(.disconnected(noneGiven))
        XCTAssertEqual(session.state, .failed(VNCErrorMapper.passwordKeptBack))
        XCTAssertEqual(factory.created.count, 1, "no quiet retry: the answer would be the same")
        let text = VNCErrorMapper.passwordKeptBack
        XCTAssertTrue(text.contains("asks for a VNC password, not for an account"), text)
        // True also of a host that offers an account sign-in this app does
        // not speak: the sentence says nothing about what the host offers.
        XCTAssertTrue(text.contains("this app can use with this host"), text)
        XCTAssertTrue(text.contains("was not sent"), text)
        // The words of the edit form, so the person finds them there.
        for label in ["Edit Monitor", "Other computer (VNC)", "VNC Password"] {
            XCTAssertTrue(text.contains(label), "\(label): \(text)")
        }

        // Retry asks again and is told the same; nothing slips through.
        session.retry()
        XCTAssertNil(answer(session, to: .password))
        factory.latest.emit(.disconnected(noneGiven))
        XCTAssertEqual(session.state, .failed(VNCErrorMapper.passwordKeptBack))
        session.close()
    }

    /// The sentence belongs to the connection that kept the password back: a
    /// later one, after the person chose the VNC password method, says what
    /// its own host said.
    func testAfterChoosingTheVNCPasswordMethodThePasswordIsSent() throws {
        let server = try monitor(.ard, name: "me")
        let session = openSession(server)
        XCTAssertNil(answer(session, to: .password))
        factory.latest.emit(.disconnected(noneGiven))

        var edited = server
        edited.vncHostKind = .vnc
        edited.vncAuthMethod = .vncPassword
        edited.username = ""
        session.reconnect(applying: edited)
        session.retry()
        XCTAssertEqual(answer(session, to: .password), .password("pw"))
        factory.latest.emit(.disconnected(RemoteBackendError(.authentication, message: "The host refused it.")))
        XCTAssertEqual(session.state,
                       .failed("Authentication failed — check the username and password. The host refused it."))
        session.close()
    }

    /// Nothing was kept back when there was nothing to send: the host's side
    /// of the story is the client's to tell.
    func testAMissingVNCPasswordReadsAsBefore() throws {
        for method in [VNCAuthMethod.vncPassword, VNCAuthMethod.none] {
            let session = openSession(try monitor(method, name: "", hasPassword: false))
            XCTAssertNil(answer(session, to: .password))
            factory.latest.emit(.disconnected(noneGiven))
            XCTAssertEqual(session.state, .failed(VNCErrorMapper.message(for: noneGiven)))
            session.close()
        }
    }

    // MARK: Lists saved by earlier builds

    private func decoded(_ json: String) throws -> [Server] {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Data(json.utf8).write(to: fileURL)
        return ServerStore(fileURL: fileURL).servers
    }

    /// 1.0.4 knows no kind. Its form always wrote the method; an entry
    /// without one can still be in a list it saved, and reads as the Mac
    /// login there and here.
    func testMonitorsSavedBy104KeepTheirPasswordToThemselves() throws {
        let servers = try decoded("""
        [
          {"id":"0B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"account","host":"127.0.0.1",
           "port":5900,"username":"me","vncAuthMethod":"ard","passwordRef":"8A2D4E61-3C7B-4F95-A1E0-6B9C2D8F4A37"},
          {"id":"1B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"method missing","host":"127.0.0.1",
           "port":5900,"username":"me","passwordRef":"8A2D4E61-3C7B-4F95-A1E0-6B9C2D8F4A37"},
          {"id":"2B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"password","host":"127.0.0.1",
           "port":5900,"username":"","vncAuthMethod":"vncPassword","passwordRef":"8A2D4E61-3C7B-4F95-A1E0-6B9C2D8F4A37"},
          {"id":"3B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"none","host":"127.0.0.1",
           "port":5900,"username":"","vncAuthMethod":"none"}
        ]
        """)
        XCTAssertEqual(servers.map(\.name), ["account", "method missing", "password", "none"], "the whole list loads")
        XCTAssertEqual(servers.map(\.vncAuthMethod), [.ard, nil, .vncPassword, VNCAuthMethod.none])
        XCTAssertEqual(servers.map(\.effectiveVNCHostKind), [.mac, .mac, .vnc, .vnc])
        XCTAssertEqual(servers.map(\.vncPasswordIsAnAccounts), [true, true, false, false])
        try passwords.setPassword("pw", for: XCTUnwrap(servers[0].passwordRef)) // lastgate-ignore (test fixture)
        for (server, expected) in zip(servers, [nil, nil, RemoteCredential.password("pw"), nil]) {
            let session = openSession(server)
            XCTAssertEqual(answer(session, to: .password), expected, server.name)
            session.close()
        }
    }

    /// Build 80 added the quality and the two input settings, and not yet the
    /// kind. This build adds the kind, whose "Other computer" can still sign
    /// in with a name and a password.
    func testMonitorsSavedByBuild80AndWithAKindLoadAndFollowTheirMethod() throws {
        let servers = try decoded("""
        [
          {"id":"4B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"build 80 account","host":"127.0.0.1",
           "port":5900,"username":"me","vncAuthMethod":"ard","vncQuality":"fast","vncPointerMode":"touch",
           "vncCommandSendsControl":true},
          {"id":"5B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"build 80 password","host":"127.0.0.1",
           "port":5901,"username":"","vncAuthMethod":"vncPassword","vncQuality":"sharp"},
          {"id":"6B8E5A44-1F0C-4E86-9D63-2C6A3B1F7E90","kind":"vncMonitor","name":"other, account","host":"127.0.0.1",
           "port":5902,"username":"me","vncAuthMethod":"ard","vncHostKind":"vnc"}
        ]
        """)
        XCTAssertEqual(servers.map(\.vncPasswordIsAnAccounts), [true, false, true])
        XCTAssertEqual(servers.map(\.effectiveVNCQuality), [.fast, .sharp, .balanced])
        XCTAssertEqual(servers.map(\.effectiveVNCHostKind), [.mac, .vnc, .vnc])
        XCTAssertEqual(servers[0].vncPointerMode, .touch)
        XCTAssertEqual(servers[0].vncCommandSendsControl, true)
        // Each of them connects with the client every monitor has.
        for server in servers {
            XCTAssertEqual(VNCBackendFactory.configuration(for: server).port, server.port)
            XCTAssertEqual(VNCBackendFactory.configuration(for: server).quality.rawValue, server.effectiveVNCQuality.rawValue)
        }
    }
}
