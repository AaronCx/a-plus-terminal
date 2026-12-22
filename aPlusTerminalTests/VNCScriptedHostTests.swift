import Network
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The Monitor's own client against a host that this test plays, on loopback:
/// the parts of a sign-in and of an end that only the two of them together
/// can get right. The session, the factory and the client are the app's; no
/// frame is drawn.
@MainActor
final class VNCScriptedHostTests: XCTestCase {
    private var host: ScriptedVNCHost!
    private var passwords: PasswordStore!

    override func setUp() async throws {
        try await super.setUp()
        passwords = PasswordStore(secrets: InMemorySecretStore())
    }

    override func tearDown() async throws {
        host?.stop()
        host = nil
        try await super.tearDown()
    }

    private func open(_ types: [UInt8], method: VNCAuthMethod, name: String) async throws -> VNCMonitorSession {
        host = try ScriptedVNCHost(securityTypes: types)
        let port = try await host.start()
        var server = Server(name: "scripted", host: "127.0.0.1", port: port, username: name, kind: .vncMonitor,
                            vncAuthMethod: method)
        let ref = UUID()
        try passwords.setPassword("pw", for: ref) // lastgate-ignore (test fixture)
        server.passwordRef = ref
        let session = VNCMonitorSession(server: server, passwords: passwords,
                                        makeConnection: { VNCBackendFactory.makeBackend(for: $0) })
        session.connect()
        return session
    }

    /// The sentence on the failure card, once there is one.
    private func failure(of session: VNCMonitorSession, file: StaticString = #filePath, line: UInt = #line) async throws -> String {
        for _ in 0..<1_000 {
            if case .failed(let message) = session.state { return message }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("no failure within 10 seconds, state \(session.state)", file: file, line: line)
        return ""
    }

    /// MS-Logon II (113) and Tight's own sign-in (16): the old client spoke
    /// both, this one speaks neither. The person reads a whole sentence, and
    /// no password leaves the phone.
    func testAHostThatOffersOnlyMSLogonOrOnlyTightReadsAsASentence() async throws {
        for types: [UInt8] in [[113], [16]] {
            let session = try await open(types, method: .ard, name: "me")
            let text = try await failure(of: session)
            XCTAssertTrue(text.hasPrefix("The host offers only sign-in methods this app does not support"), text)
            XCTAssertTrue(text.hasSuffix("."), text)
            XCTAssertEqual(host.record.chosenTypes, [], "nothing was chosen")
            XCTAssertEqual(host.record.answers, 0)
            session.close()
            host.stop()
        }
    }

    /// The host offers MS-Logon II for the account and a VNC password beside
    /// it. The client takes the one it speaks; the account's password is not
    /// the answer to it.
    func testAnAccountsPasswordNeverReachesAHostThatAsksForAVNCPassword() async throws {
        let session = try await open([2, 113], method: .ard, name: "me")
        let text = try await failure(of: session)
        XCTAssertEqual(text, VNCErrorMapper.passwordKeptBack)
        XCTAssertEqual(host.record.chosenTypes, [2])
        XCTAssertEqual(host.record.answers, 0, "no answer to the host's challenge")
        XCTAssertEqual(host.record.connections, 1)
        session.close()
    }

    /// The other half, so that the test above cannot pass for the wrong
    /// reason: the same host gets an answer from a monitor whose password is
    /// a VNC password.
    func testAVNCPasswordAnswersTheSameHost() async throws {
        let session = try await open([2, 113], method: .vncPassword, name: "")
        let text = try await failure(of: session)
        XCTAssertTrue(text.hasPrefix("Authentication failed"), text)
        XCTAssertEqual(host.record.answers, 1, "sixteen bytes came back; the host then said no")
        session.close()
    }

    /// A host that starts a session and closes it, every time: two
    /// connections and the card.
    func testAHostThatClosesEverySessionIsConnectedToTwice() async throws {
        let session = try await open([1], method: .none, name: "")
        let text = try await failure(of: session)
        XCTAssertEqual(text, "The host closed the connection.")
        XCTAssertEqual(host.record.connections, 2, "the connection and its one quiet retry")
        XCTAssertEqual(host.record.sessions, 2)
        session.close()
    }
}

/// A VNC host with a script and no screen: it greets, offers the sign-in
/// types it is given, and
/// - for type 1 (none) starts a session and closes it in an orderly way;
/// - for type 2 (VNC password) sends a challenge, waits for the answer and
///   refuses it.
/// Loopback only, and nothing it receives is kept but counts.
private final class ScriptedVNCHost: @unchecked Sendable {
    struct Record {
        var connections = 0
        var chosenTypes: [UInt8] = []
        var answers = 0
        var sessions = 0
    }

    private let lock = NSLock()
    private var written = Record()
    private var links: [NWConnection] = []
    private let queue = DispatchQueue(label: "scripted-vnc-host")
    private let listener: NWListener
    private let types: [UInt8]

    var record: Record { lock.withLock { written } }

    init(securityTypes: [UInt8]) throws {
        types = securityTypes
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters, on: .any)
    }

    func start() async throws -> Int {
        listener.newConnectionHandler = { [weak self] link in self?.accept(link) }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: Int(listener.port?.rawValue ?? 0))
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        queue.async { self.links.forEach { $0.cancel() } }
    }

    private func note(_ change: (inout Record) -> Void) {
        lock.withLock { change(&written) }
    }

    private func accept(_ link: NWConnection) {
        links.append(link)
        note { $0.connections += 1 }
        link.start(queue: queue)
        send(Array("RFB 003.008\n".utf8), on: link)
        read(12, on: link) { [self] _ in
            send([UInt8(types.count)] + types, on: link)
            read(1, on: link) { [self] choice in
                note { $0.chosenTypes.append(choice[0]) }
                if choice[0] == 2 { challenge(link) } else { startSession(link) }
            }
        }
    }

    private func challenge(_ link: NWConnection) {
        send([UInt8](repeating: 7, count: 16), on: link)
        read(16, on: link) { [self] _ in
            note { $0.answers += 1 }
            let reason = Array("No.".utf8)
            send([0, 0, 0, 1, 0, 0, 0, UInt8(reason.count)] + reason, on: link, last: true)
        }
    }

    /// SecurityResult, the client's one byte, then ServerInit: 64 by 48
    /// pixels, 32 bits, a name; and the orderly end.
    private func startSession(_ link: NWConnection) {
        send([0, 0, 0, 0], on: link)
        read(1, on: link) { [self] _ in
            note { $0.sessions += 1 }
            let format: [UInt8] = [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]
            send([0, 64, 0, 48] + format + [0, 0, 0, 1, 0x61], on: link, last: true)
        }
    }

    private func send(_ bytes: [UInt8], on link: NWConnection, last: Bool = false) {
        // Every message is complete: one left open would hold back the final
        // one, and with it the bytes and the end of the connection.
        link.send(content: Data(bytes), contentContext: last ? .finalMessage : .defaultMessage, isComplete: true,
                  completion: .contentProcessed { _ in })
    }

    /// Calls `next` once `count` bytes are there; never when the client left.
    private func read(_ count: Int, on link: NWConnection, _ next: @escaping ([UInt8]) -> Void) {
        link.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
            guard let data, data.count == count else { return }
            next([UInt8](data))
        }
    }
}
