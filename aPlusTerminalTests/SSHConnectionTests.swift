import XCTest
@preconcurrency import Citadel
import CryptoKit
import NIOCore
import NIOSSH
@testable import aPlusTerminal

/// Accepts public-key auth for exactly one allowed key.
final class SingleKeyAuthDelegate: NIOSSHServerUserAuthenticationDelegate {
    static let acceptedPassword = "open-sesame" // lastgate-ignore (in-process test server fixture)

    let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = [.publicKey, .password]
    let allowedKey: NIOSSHPublicKey

    init(allowedKey: NIOSSHPublicKey) {
        self.allowedKey = allowedKey
    }

    func requestReceived(
        request: NIOSSHUserAuthenticationRequest,
        responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
    ) {
        switch request.request {
        case .publicKey(let key) where key.publicKey == allowedKey:
            responsePromise.succeed(.success)
        case .password(let password) where password.password == Self.acceptedPassword:
            responsePromise.succeed(.success)
        default:
            responsePromise.succeed(.failure)
        }
    }
}

/// Shell that announces readiness and echoes stdin back, prefixed so tests can
/// tell echo from banner.
struct EchoShell: ShellDelegate {
    func startShell(
        inbound: AsyncStream<ShellClientEvent>,
        outbound: ShellOutboundWriter,
        context: SSHShellContext
    ) async throws {
        outbound.write("APLUSTERMINAL-TEST-READY\n")
        for await event in inbound {
            if case .stdin(let buffer) = event {
                var reply = ByteBuffer(string: "echo:")
                var copy = buffer
                reply.writeBuffer(&copy)
                outbound.write(reply)
            }
        }
    }
}

/// A host whose commands answer, fail, never end, or never stop talking.
final class ScriptedExec: ExecDelegate {
    struct Context: ExecCommandContext {
        func terminate() async throws {}
    }

    /// What it answers to a command, on top of the ones below.
    private let replies: [String: String]

    init(replies: [String: String] = [:]) {
        self.replies = replies
    }

    func setEnvironmentValue(_ value: String, forKey key: String) async throws {}

    func start(command: String, outputHandler: ExecOutputHandler) async throws -> ExecCommandContext {
        let out = outputHandler.stdoutPipe.fileHandleForWriting
        let reply = replies[command]
        DispatchQueue.global().async {
            switch command {
            case _ where reply != nil, "answer", "fail":
                try? out.write(contentsOf: Data((reply ?? "one line\n").utf8))
                // The exit status must not overtake the output.
                usleep(150_000)
                try? out.close()
                outputHandler.succeed(exitCode: command == "fail" ? 1 : 0)
            case "flood":
                signal(SIGPIPE, SIG_IGN)
                for _ in 0..<1024 {
                    guard (try? out.write(contentsOf: Data(count: 1024))) != nil else { return }
                }
            default:
                // Something arrives, and then nothing more, ever.
                try? out.write(contentsOf: Data("one line\n".utf8))
            }
        }
        return Context()
    }
}

final class SSHConnectionTests: XCTestCase {
    var server: SSHServer!
    var hostKey: Curve25519.Signing.PrivateKey!
    var clientKey: Curve25519.Signing.PrivateKey!
    var port: Int!

    var hostKeyLine: String {
        String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: hostKey).publicKey)
    }

    override func setUp() async throws {
        try await super.setUp()
        hostKey = Curve25519.Signing.PrivateKey()
        clientKey = Curve25519.Signing.PrivateKey()

        // Bind retry: random high ports until one is free.
        for attempt in 0..<5 {
            let candidate = Int.random(in: 30000..<60000)
            do {
                server = try await SSHServer.host(
                    host: "127.0.0.1",
                    port: candidate,
                    hostKeys: [NIOSSHPrivateKey(ed25519Key: hostKey)],
                    authenticationDelegate: SingleKeyAuthDelegate(
                        allowedKey: NIOSSHPrivateKey(ed25519Key: clientKey).publicKey
                    )
                )
                server.enableShell(withDelegate: EchoShell())
                server.enableExec(withDelegate: ScriptedExec())
                port = candidate
                break
            } catch {
                if attempt == 4 { throw error }
            }
        }
    }

    override func tearDown() async throws {
        try? await server?.close()
        try await super.tearDown()
    }

    private func makeConfig(knownHostKey: String? = nil) -> SSHConnection.Configuration {
        SSHConnection.Configuration(
            host: "127.0.0.1",
            port: port,
            username: "aplusterminal-test",
            auth: .key(.ed25519(clientKey)),
            knownHostKey: knownHostKey
        )
    }

    /// Reads from the connection's output stream until `marker` appears or the
    /// timeout elapses.
    private func collectOutput(
        _ connection: SSHConnection,
        until marker: String,
        timeout: TimeInterval = 10
    ) async -> String {
        let task = Task { () -> String in
            var collected = ""
            for await chunk in await connection.output {
                collected += String(decoding: chunk, as: UTF8.self)
                if collected.contains(marker) { break }
            }
            return collected
        }
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(timeout))
            task.cancel()
        }
        let result = await task.value
        timeoutTask.cancel()
        return result
    }

    func testConnectShellRoundTripAndDisconnect() async throws {
        let connection = SSHConnection()
        try await connection.connect(makeConfig())

        let recordedHostKey = await connection.serverHostKey
        XCTAssertEqual(recordedHostKey, hostKeyLine, "TOFU should record the server's host key")

        try await connection.send("hello\n")
        let output = await collectOutput(connection, until: "echo:hello")
        XCTAssertTrue(output.contains("APLUSTERMINAL-TEST-READY"), "shell banner missing in: \(output)")
        XCTAssertTrue(output.contains("echo:hello"), "echo missing in: \(output)")

        await connection.disconnect()
        if case .disconnected = await connection.state {} else {
            XCTFail("expected disconnected state")
        }
    }

    func testPinnedHostKeyAccepted() async throws {
        let connection = SSHConnection()
        try await connection.connect(makeConfig(knownHostKey: hostKeyLine))
        await connection.disconnect()
    }

    func testHostKeyMismatchHardFails() async throws {
        let impostorKey = String(
            openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey()).publicKey
        )

        let connection = SSHConnection()
        do {
            try await connection.connect(makeConfig(knownHostKey: impostorKey))
            XCTFail("connect should have failed on host key mismatch")
        } catch let error as SSHConnectionError {
            guard case .hostKeyMismatch(let expected, let presented, _) = error else {
                return XCTFail("expected hostKeyMismatch, got \(error)")
            }
            XCTAssertTrue(expected.hasPrefix("SHA256:"))
            XCTAssertTrue(presented.hasPrefix("SHA256:"))
            XCTAssertNotEqual(expected, presented, "fingerprint diff must show both keys")
            XCTAssertEqual(presented, HostKeyFingerprint.fingerprint(ofOpenSSHKey: hostKeyLine))
        }
    }

    func testMismatchErrorCarriesPresentedKeyLine() async throws {
        // Pin a key that is NOT the server's: the mismatch error must carry
        // the exact OpenSSH line the server presented, so an explicit,
        // reviewed re-pin stores precisely what the user saw — never a
        // re-fetched key.
        let pinnedLine = String(
            openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey()).publicKey
        )

        let connection = SSHConnection()
        do {
            try await connection.connect(makeConfig(knownHostKey: pinnedLine))
            XCTFail("connect should have failed on host key mismatch")
        } catch let error as SSHConnectionError {
            guard case .hostKeyMismatch(_, _, let presentedKey) = error else {
                return XCTFail("expected hostKeyMismatch, got \(error)")
            }
            XCTAssertEqual(presentedKey, hostKeyLine,
                           "the error must carry the exact presented key line, verbatim")
        }
    }

    func testWrongClientKeyRejected() async throws {
        let connection = SSHConnection()
        do {
            try await connection.connect(makeConfig().with(privateKey: Curve25519.Signing.PrivateKey()))
            XCTFail("connect should have failed with an unauthorized key")
        } catch {
            // Must not be a host-key mismatch. The hermetic test server accepts
            // connections (see testPasswordAuthConnects), so reaching
            // .disconnected(error) means auth was attempted and rejected — not a
            // transport/bind problem that would also satisfy a looser check.
            XCTAssertFalse(error is SSHConnectionError, "expected an auth failure, not a host-key mismatch")
            guard case .disconnected(let err) = await connection.state, err != nil else {
                return XCTFail("expected .disconnected(error) after auth rejection")
            }
        }
    }

    func testPasswordAuthConnects() async throws {
        let connection = SSHConnection()
        try await connection.connect(makeConfig().with(password: SingleKeyAuthDelegate.acceptedPassword))
        try await connection.send("hello\n")
        let output = await collectOutput(connection, until: "echo:hello")
        XCTAssertTrue(output.contains("echo:hello"), "echo missing in: \(output)")
        await connection.disconnect()
    }

    func testWrongPasswordRejected() async throws {
        let connection = SSHConnection()
        do {
            try await connection.connect(makeConfig().with(password: "wrong"))
            XCTFail("connect should have failed with a wrong password")
        } catch {
            XCTAssertFalse(error is SSHConnectionError, "expected an auth failure, not a host-key mismatch")
            guard case .disconnected(let err) = await connection.state, err != nil else {
                return XCTFail("expected .disconnected(error) after auth rejection")
            }
        }
    }

    func testConnectTimeoutBoundsUnreachableHost() async {
        // TEST-NET-1 (192.0.2.0/24, RFC 5737) is reserved for documentation
        // and non-routable (same fixture idea as ReachabilityTests): the
        // connect can't succeed, so the only question is how long it takes to
        // fail. With a 1s budget it must fail well under Citadel's 30s
        // default — the property the candidate-host walk relies on so one
        // dead address can't stall the whole attempt.
        var config = SSHConnection.Configuration(
            host: "192.0.2.1", port: 22, username: "u", auth: .password("x"))
        config.connectTimeout = 1

        let connection = SSHConnection()
        let start = Date()
        do {
            try await connection.connect(config)
            XCTFail("connect to TEST-NET-1 must fail")
        } catch {
            XCTAssertLessThan(Date().timeIntervalSince(start), 10,
                              "the configured connect budget must bound the attempt")
        }
    }

    func testBoundedCommandGivesUpOnEveryKindOfBadAnswer() async throws {
        let connection = SSHConnection()
        let unconnected = await connection.runBounded("answer", maxBytes: 16_384, timeout: .seconds(5))
        XCTAssertNil(unconnected)
        try await connection.connect(makeConfig())

        let answer = await connection.runBounded("answer", maxBytes: 16_384, timeout: .seconds(5))
        XCTAssertEqual(answer, "one line\n")
        let failed = await connection.runBounded("fail", maxBytes: 16_384, timeout: .seconds(5))
        XCTAssertNil(failed)
        let flooded = await connection.runBounded("flood", maxBytes: 16_384, timeout: .seconds(5))
        XCTAssertNil(flooded)

        // Citadel's plain executeCommand did not come back from this one.
        let begun = Date()
        let stalled = await connection.runBounded("stall", maxBytes: 16_384, timeout: .seconds(1))
        XCTAssertNil(stalled)
        XCTAssertLessThan(Date().timeIntervalSince(begun), 4)

        // Leaving the terminal cancels the look long before its timeout.
        let look = Task { await connection.runBounded("stall", maxBytes: 16_384, timeout: .seconds(60)) }
        try await Task.sleep(for: .milliseconds(300))
        let cancelled = Date()
        look.cancel()
        let left = await look.value
        XCTAssertNil(left)
        XCTAssertLessThan(Date().timeIntervalSince(cancelled), 4)

        // None of it cost the connection.
        let again = await connection.runBounded("answer", maxBytes: 16_384, timeout: .seconds(5))
        XCTAssertEqual(again, "one line\n")
        await connection.disconnect()
    }

    func testSendBeforeConnectThrows() async throws {
        let connection = SSHConnection()
        do {
            try await connection.send("nope\n")
            XCTFail("send should throw before connect")
        } catch let error as SSHConnectionError {
            guard case .notConnected = error else {
                return XCTFail("expected notConnected, got \(error)")
            }
        }
    }
}

private extension SSHConnection.Configuration {
    func with(privateKey: Curve25519.Signing.PrivateKey) -> Self {
        var copy = self
        copy.auth = .key(.ed25519(privateKey))
        return copy
    }

    func with(password: String) -> Self {
        var copy = self
        copy.auth = .password(password)
        return copy
    }
}

final class HostKeyFingerprintTests: XCTestCase {
    func testFingerprintMatchesOpenSSHFormat() {
        let key = NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey())
        let line = String(openSSHPublicKey: key.publicKey)
        let fingerprint = HostKeyFingerprint.fingerprint(ofOpenSSHKey: line)
        XCTAssertTrue(fingerprint.hasPrefix("SHA256:"))
        XCTAssertFalse(fingerprint.hasSuffix("="), "OpenSSH fingerprints strip base64 padding")
        XCTAssertEqual(fingerprint, HostKeyFingerprint.fingerprint(ofOpenSSHKey: line), "deterministic")
    }

    func testInvalidLineDoesNotCrash() {
        XCTAssertEqual(HostKeyFingerprint.fingerprint(ofOpenSSHKey: "garbage"), "(invalid key)")
    }
}
