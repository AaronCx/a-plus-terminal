import RemoteCore
import XCTest
@testable import PlusRFB

/// The handshake, against docs/protocol/rfb.md, section 3: its five worked
/// examples, the version table, every refusal, every limit and every place
/// the stream can end. Each stream of bytes is fed whole, byte by byte and
/// in seeded pieces, and must come out the same.
final class HandshakeMachineTests: XCTestCase {
    // MARK: The bytes of the notes' examples (rfb.md 3.13)

    private let version33 = hex("52 46 42 20 30 30 33 2e 30 30 33 0a")
    private let version37 = hex("52 46 42 20 30 30 33 2e 30 30 37 0a")
    private let version38 = hex("52 46 42 20 30 30 33 2e 30 30 38 0a")
    /// A Mac's greeting (rfb.md 15.1).
    private let version889 = hex("52 46 42 20 30 30 33 2e 38 38 39 0a")
    private let challenge = hex("00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff")
    /// The response to that challenge for the key string `plusrfb` (rfb.md 3.7).
    private let response = hex("69 9c 4a a8 87 26 a0 f0 cc 4f 72 53 87 6f 67 c7")
    private let accepted = hex("00 00 00 00")
    private let clientInit: [UInt8] = [1]
    /// ServerInit for an 800 by 600 desktop named `test desktop`.
    private let serverInit = hex("""
        03 20 02 58
        20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00
        00 00 00 0c
        74 65 73 74 20 64 65 73 6b 74 6f 70
        """)
    private let tooManyClients = hex("54 6f 6f 20 6d 61 6e 79 20 63 6c 69 65 6e 74 73")
    private let authenticationFailed = hex("41 75 74 68 65 6e 74 69 63 61 74 69 6f 6e 20 66 61 69 6c 65 64")

    private let host = "example.invalid"

    private var chunkings: [StreamChunking] {
        [.whole, .byteByByte] + (1...12).map { .seeded($0) }
    }

    private func expectedInit(announced: (Int, Int), agreed: Int, name: String = "test desktop") -> ServerInit {
        ServerInit(width: 800, height: 600, pixelFormat: .bits32, name: name,
                   announcedMajor: announced.0, announcedMinor: announced.1, agreedMinor: agreed)
    }

    private func options(_ change: (inout RFBOptions) -> Void) -> RFBOptions {
        var options = RFBOptions.standard
        change(&options)
        return options
    }

    private func greeting(_ major: Int, _ minor: Int) -> [UInt8] {
        func digits(_ value: Int) -> [UInt8] {
            [UInt8(0x30 + value / 100 % 10), UInt8(0x30 + value / 10 % 10), UInt8(0x30 + value % 10)]
        }
        return hex("52 46 42 20") + digits(major) + [0x2e] + digits(minor) + [0x0a]
    }

    private func u32(_ value: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
         UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    /// A handshake that succeeds: in every chunking the client writes
    /// exactly `client`, write by write, and ends with `expected`.
    private func assertSucceeds(_ server: [UInt8], client: [[UInt8]], expected: ServerInit,
                                asked: [RemoteCredentialRequest.Form] = [], leftover: [UInt8] = [],
                                options: RFBOptions = .standard, credential: RemoteCredential? = .password("plusrfb"),
                                file: StaticString = #filePath, line: UInt = #line) {
        for chunking in chunkings {
            let run = HandshakeRun.play(server + leftover, chunking: chunking, options: options, credential: credential)
            XCTAssertNil(run.failure, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.sends, client, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.asked, asked, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.serverInit, expected, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.leftover, leftover, "\(chunking)", file: file, line: line)
        }
    }

    /// A handshake that fails: the same failure in every chunking. What the
    /// client wrote before it is a beginning of `client`, and all of it when
    /// the bytes came one at a time. (Writes gathered by the very call that
    /// fails are dropped, so a piece that holds the server's next turn as
    /// well can end with fewer.)
    private func assertFails(_ server: [UInt8], with expected: RFBFailure, client: [[UInt8]],
                             options: RFBOptions = .standard, credential: RemoteCredential? = .password("plusrfb"),
                             thenEnds: Bool = false, random: () -> TestRandom = { TestRandom() },
                             file: StaticString = #filePath, line: UInt = #line) {
        for chunking in chunkings {
            let run = HandshakeRun.play(server, chunking: chunking, options: options, credential: credential,
                                        thenEnds: thenEnds, random: random())
            XCTAssertEqual(run.failure, expected, "\(chunking)", file: file, line: line)
            XCTAssertNil(run.serverInit, "\(chunking)", file: file, line: line)
            XCTAssertTrue(client.starts(with: run.sends), "\(chunking): wrote \(run.sends)", file: file, line: line)
            if case .byteByByte = chunking {
                XCTAssertEqual(run.sends, client, "\(chunking)", file: file, line: line)
            }
        }
    }

    // MARK: The five worked examples

    func testVersion38WithNone() {
        assertSucceeds(version38 + hex("01 01") + accepted + serverInit,
                       client: [version38, [1], clientInit],
                       expected: expectedInit(announced: (3, 8), agreed: 8))
    }

    func testVersion33WithVNCAuthentication() {
        // The server decides, and sends its challenge at once.
        assertSucceeds(version33 + hex("00 00 00 02") + challenge + accepted + serverInit,
                       client: [version33, response, clientInit],
                       expected: expectedInit(announced: (3, 3), agreed: 3),
                       asked: [.password])
    }

    func testVersion37WithNoneHasNoSecurityResult() {
        // The server greets with 3.8 and is answered lower. It offers VNC
        // authentication and None, in that order; the client's own order
        // decides. The very next bytes after the choice are ServerInit.
        assertSucceeds(version38 + hex("02 02 01") + serverInit,
                       client: [version37, [1], clientInit],
                       expected: expectedInit(announced: (3, 8), agreed: 7),
                       options: options { $0.highestVersion = 7 })
    }

    func testARefusalBeforeAnyTypeIsAgreed() {
        let reason = hex("00 00 00 10") + tooManyClients
        let expected = RFBFailure.refused(reason: "Too many clients")
        // In 3.8 and in 3.7 after the count 0.
        assertFails(version38 + [0] + reason, with: expected, client: [version38])
        assertFails(version37 + [0] + reason, with: expected, client: [version37])
        // In 3.3 after the word 0.
        assertFails(version33 + hex("00 00 00 00") + reason, with: expected, client: [version33])
        XCTAssertEqual(expected.message(host: host, port: 5900), "The host refused the connection: Too many clients.")
        XCTAssertEqual(expected.category, .connection)
    }

    func testARefusalAfterTheResponse() {
        let failed = hex("00 00 00 01")
        let reason = hex("00 00 00 15") + authenticationFailed
        // 3.8: a reason follows the status.
        let expected = RFBFailure.loginRejected(reason: "Authentication failed", tooMany: false)
        assertFails(version38 + hex("01 02") + challenge + failed + reason, with: expected,
                    client: [version38, [2], response])
        XCTAssertEqual(expected.message(host: host, port: 5900), "Authentication failed.")
        XCTAssertEqual(expected.category, .authentication)
        // 3.3 and 3.7: the four bytes of the status are all there is.
        let bare = RFBFailure.loginRejected(reason: nil, tooMany: false)
        assertFails(version33 + hex("00 00 00 02") + challenge + failed, with: bare, client: [version33, response])
        assertFails(version37 + hex("01 02") + challenge + failed, with: bare, client: [version37, [2], response])
        XCTAssertEqual(bare.message(host: host, port: 5900), "The host rejected the password.")
    }

    // MARK: The version table (rfb.md 3.3)

    func testEveryRowOfTheVersionTable() {
        // What the server announces, and the minor version we answer with.
        let rows: [(major: Int, minor: Int, answer: Int)] = [
            (3, 3, 3), (3, 4, 3), (3, 5, 3), (3, 6, 3),
            (3, 7, 7),
            (3, 8, 8),
            (3, 9, 8), (3, 889, 8), (3, 999, 8),
            (4, 0, 8), (4, 1, 8), (5, 3, 8), (999, 999, 8),
        ]
        for row in rows {
            var machine = HandshakeMachine()
            let actions = thrownActions { try machine.consume(Data(self.greeting(row.major, row.minor))) }
            XCTAssertEqual(actions, [.send(greeting(3, row.answer))], "\(row)")
            XCTAssertEqual(machine.agreedMinor, row.answer, "\(row)")
            XCTAssertEqual(machine.awaiting, .security, "\(row)")
        }
        XCTAssertEqual(greeting(3, 3), version33)
        XCTAssertEqual(greeting(3, 7), version37)
        XCTAssertEqual(greeting(3, 8), version38)
        XCTAssertEqual(greeting(3, 889), version889)
    }

    func testAVersionThatWasNeverPublishedIsRefused() {
        for (major, minor) in [(0, 0), (2, 9), (2, 999), (3, 0), (3, 2)] {
            let failure = RFBFailure.unsupportedVersion(major: major, minor: minor)
            assertFails(greeting(major, minor) + hex("01 01"), with: failure, client: [])
        }
        XCTAssertEqual(RFBFailure.unsupportedVersion(major: 3, minor: 2).message(host: host, port: 5900),
                       "The host speaks RFB 3.2, which this app does not support.")
    }

    func testTwelveBytesThatAreNotAVersionMessage() {
        let wrong: [[UInt8]] = [
            Array("HTTP/1.1 400".utf8),
            Array("SSH-2.0-Open".utf8),
            Array("RFB 003.008\r".utf8),
            Array("RFB 003 008\n".utf8),
            Array("RFB 03.0008\n".utf8),
            Array("rfb 003.008\n".utf8),
            Array("RFB 0x3.008\n".utf8),
            Array("RFB 003.00a\n".utf8),
            Array("RFB -03.008\n".utf8),
            [UInt8](repeating: 0, count: 12),
            [UInt8](repeating: 0xff, count: 12),
        ]
        for bytes in wrong {
            XCTAssertEqual(bytes.count, 12)
            assertFails(bytes + hex("01 01"), with: .notRFB, client: [])
        }
        XCTAssertEqual(RFBFailure.notRFB.message(host: host, port: 5900),
                       "example.invalid did not answer like a VNC server.")
    }

    func testATestCanHoldTheAnswerDown() {
        func answer(to announced: [UInt8], highest: Int) -> [HandshakeMachine.Action] {
            var machine = HandshakeMachine(options: options { $0.highestVersion = highest })
            return thrownActions { try machine.consume(Data(announced)) }
        }
        XCTAssertEqual(answer(to: version38, highest: 8), [.send(version38)])
        XCTAssertEqual(answer(to: version38, highest: 7), [.send(version37)])
        XCTAssertEqual(answer(to: version38, highest: 3), [.send(version33)])
        XCTAssertEqual(answer(to: version889, highest: 7), [.send(version37)])
        // Never above what the server offers.
        XCTAssertEqual(answer(to: version37, highest: 8), [.send(version37)])
        XCTAssertEqual(answer(to: version33, highest: 8), [.send(version33)])
        XCTAssertEqual(answer(to: greeting(3, 5), highest: 7), [.send(version33)])
        // A ceiling that is no published version counts as the one below it.
        XCTAssertEqual(answer(to: version38, highest: 5), [.send(version33)])
        XCTAssertEqual(answer(to: version38, highest: 0), [.send(version33)])
        XCTAssertEqual(answer(to: version38, highest: 99), [.send(version38)])
    }

    // MARK: Choosing a security type (rfb.md 3.4, 3.5, 15.3)

    func testAListThatOffersTheAccountLoginGivesNothingToAnOrderWithoutIt() {
        // A Mac lists 30, 33, 36, 2 and 35. Options that leave type 30 out
        // must not take type 2 in its place: the password it would be given
        // may be an account's, and a type 2 response lets a listener search
        // for its first 8 bytes (rfb.md 15.3, row 1).
        let list = hex("05 1e 21 24 02 23")
        let failure = RFBFailure.noUsableSecurity(offered: [30, 33, 36, 2, 35])
        let withoutThirty = options { $0.securityOrder = [1, 2] }
        // Not one byte is written after the version.
        assertFails(version889 + list, with: failure, client: [version38], options: withoutThirty)
        XCTAssertEqual(failure.category, .connection)
        XCTAssertEqual(failure.message(host: host, port: 5900),
                       "The host offers only sign-in methods this app does not support (numbers 30, 33, 36, 2, 35).")
        // Answered as 3.7 the same list is refused the same way.
        assertFails(version889 + list, with: failure, client: [version37],
                    options: options { $0.securityOrder = [1, 2]; $0.highestVersion = 7 })
        // Nor is None taken from a list that offers the account login, nor
        // type 2 when 30 stands after it.
        assertFails(version38 + hex("02 1e 01"), with: .noUsableSecurity(offered: [30, 1]), client: [version38],
                    options: withoutThirty)
        assertFails(version38 + hex("02 02 1e"), with: .noUsableSecurity(offered: [2, 30]), client: [version38],
                    options: withoutThirty)
        // No credential was asked for on any of these.
        let run = HandshakeRun.play(version889 + list, chunking: .byteByByte, options: withoutThirty)
        XCTAssertEqual(run.asked, [])
        XCTAssertEqual(run.sent, version38)

        // The build has the login, and the standard order takes it first.
        XCTAssertTrue(HandshakeMachine.builtSecurityTypes.contains(30))
        XCTAssertEqual(RFBOptions.standard.securityOrder, [1, 30, 2])
        // A list with None and 30 takes None; with 30 and 2, 30.
        assertSucceeds(version38 + hex("02 1e 01") + accepted + serverInit, client: [version38, [1], clientInit],
                       expected: expectedInit(announced: (3, 8), agreed: 8))
        let taken = HandshakeRun.play(version38 + hex("02 02 1e"), chunking: .byteByByte)
        XCTAssertEqual(taken.sends, [version38, [30]])
    }

    // MARK: The account login (rfb.md 15.2, 15.3)

    /// The worked example of rfb.md 15.3 after a Mac's greeting and list.
    private let loginHeader = hex("00 05 00 10")
    private let loginPrime = hex("e0 e5 f6 95 49 39 c2 d2 5a c3 ef e3 48 a2 be 19")
    private let loginServerPublic = hex("9d a9 10 36 38 1e 5b 28 8a 70 eb ec e9 24 c5 2f")
    private let loginPrivate = hex("01 23 45 67 89 ab cd ef 0f ed cb a9 87 65 43 21")
    private let loginReply = hex("""
        cb aa 75 9c bf 68 21 27 00 08 19 31 c3 4c b1 06 5f 71 9f 10 2e 00 36 a0 34 cf 9a 87 d9 df 98 df
        c3 27 fc 60 c1 4e d8 28 8f 31 41 8c d7 6c af bb 53 50 1d 0f 30 19 2b d4 c0 53 f7 f8 2c 3d 49 96
        b5 5b 80 8c 68 72 b5 37 62 09 59 2f a2 b0 24 d7 6e b7 79 b8 a1 03 9e c0 20 1a c7 df ca 0e 46 cd
        47 f9 23 aa ea c7 cb c7 e6 ff ff 51 15 99 eb 3f 99 0d 99 d7 71 1f 93 8a 20 d2 9a 42 87 91 22 89
        5d 5d 96 74 17 b9 60 db ba a1 0e 23 75 09 be 00
        """)
    private let account = RemoteCredential.usernamePassword(username: "ann", password: "xyz")

    private var loginFields: [UInt8] { loginHeader + loginPrime + loginServerPublic }

    /// The example's random bytes: the private value, then filler that
    /// counts up from 0.
    private func exampleRandom() -> TestRandom {
        TestRandom(script: [loginPrivate, (0..<128).map { UInt8($0) }])
    }

    func testAMacsListTakesTheAccountLoginAndSendsTheExample() {
        let server = version889 + hex("05 1e 21 24 02 23") + loginFields + accepted + serverInit
        for chunking in chunkings {
            let run = HandshakeRun.play(server, chunking: chunking, credential: account, random: exampleRandom())
            XCTAssertNil(run.failure, "\(chunking)")
            XCTAssertEqual(run.asked, [.usernameAndPassword], "\(chunking)")
            // The version, the type, the 128 bytes with our public value in
            // one write, and ClientInit.
            XCTAssertEqual(run.sends, [version38, [30], loginReply, clientInit], "\(chunking)")
            XCTAssertEqual(run.logins.count, 1, "\(chunking)")
            XCTAssertEqual(run.serverInit, expectedInit(announced: (3, 889), agreed: 8), "\(chunking)")
            XCTAssertEqual(run.serverInit?.isAppleHost, true)
        }
        // Answered as 3.7, the SecurityResult still follows the login.
        let older = HandshakeRun.play(version37 + hex("01 1e") + loginFields + accepted + serverInit,
                                      credential: account, random: exampleRandom())
        XCTAssertEqual(older.sends, [version37, [30], loginReply, clientInit])
        XCTAssertEqual(older.serverInit, expectedInit(announced: (3, 7), agreed: 7))
    }

    func testTheOwnerIsAskedOnlyOnceTheHostsValuesAreHere() {
        var machine = HandshakeMachine()
        XCTAssertEqual(thrownActions { try machine.consume(Data(self.version38 + hex("01 1e"))) },
                       [.send(version38), .send([30])])
        // Everything but the last byte of the host's value: nothing yet.
        XCTAssertEqual(thrownActions { try machine.consume(Data(self.loginFields.dropLast())) }, [])
        XCTAssertFalse(machine.isWaitingForCredential)
        XCTAssertEqual(machine.awaiting, .credential)
        // The last byte, with the host's next bytes behind it: those are not
        // looked at.
        let piece = Data([loginFields[loginFields.count - 1]] + accepted)
        XCTAssertEqual(thrownActions { try machine.consume(piece) }, [.askCredential(.usernameAndPassword, used: 1)])
        XCTAssertTrue(machine.isWaitingForCredential)

        // The answer becomes a job that holds the very buffers given, and
        // the machine waits for the result.
        let name = SecretBytes(utf8: "ann")
        let password = SecretBytes(utf8: "xyz")
        let actions = thrownActions { try machine.credentialArrived(.namePassword(name: name, password: password)) }
        guard case .computeLogin(let job)? = actions.first, actions.count == 1 else {
            return XCTFail("\(actions)")
        }
        XCTAssertTrue(job.name === name && job.password === password)
        XCTAssertEqual(job.parameters.keySize, 16)
        XCTAssertEqual(job.parameters.prime, loginPrime)
        XCTAssertTrue(machine.isComputingLogin)
        XCTAssertFalse(machine.isWaitingForCredential)
        // While it waits for the result, more bytes are a mistake of the
        // caller's.
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data([0])) }, .internalError)
        job.wipe()
    }

    func testTheLoginsResultIsChecked() {
        func computing() -> HandshakeMachine {
            var machine = HandshakeMachine()
            _ = thrownActions { try machine.consume(Data(self.version38 + hex("01 1e") + self.loginFields)) }
            _ = thrownActions { try machine.credentialArrived(CredentialBytes(self.account)) }
            XCTAssertTrue(machine.isComputingLogin)
            return machine
        }
        let good = AppleDHLogin.Reply(encrypted: Array(loginReply.prefix(128)), clientPublic: Array(loginReply.suffix(16)))
        var machine = computing()
        XCTAssertEqual(thrownActions { try machine.loginComputed(good) }, [.send(loginReply)])
        XCTAssertEqual(machine.awaiting, .credential)
        // A result of another size is a fault of the client's own.
        for wrong in [AppleDHLogin.Reply(encrypted: [UInt8](repeating: 0, count: 127), clientPublic: good.clientPublic),
                      AppleDHLogin.Reply(encrypted: good.encrypted, clientPublic: [UInt8](repeating: 0, count: 15))] {
            var machine = computing()
            XCTAssertEqual(thrownFailure { _ = try machine.loginComputed(wrong) }, .internalError)
        }
        // Not asked for: the same.
        var fresh = HandshakeMachine()
        XCTAssertEqual(thrownFailure { _ = try fresh.loginComputed(good) }, .internalError)
    }

    func testWhatTheAccountLoginRefusesBeforeAnythingIsSent() {
        let path = version38 + hex("01 1e")
        // The key size, before the prime is read.
        for size in [15, 513] {
            assertFails(path + [0, 2, UInt8(size >> 8), UInt8(size & 0xff)], with: .loginParameters(keySize: size),
                        client: [version38, [30]], credential: account)
        }
        // An even prime; a generator of 1; a host's value of 1.
        let evenPrime = Array(loginPrime.dropLast()) + [0x18]
        assertFails(path + loginHeader + evenPrime + loginServerPublic, with: .loginParameters(keySize: 16),
                    client: [version38, [30]], credential: account)
        assertFails(path + hex("00 01 00 10") + loginPrime + loginServerPublic, with: .loginParameters(keySize: 16),
                    client: [version38, [30]], credential: account)
        assertFails(path + loginHeader + loginPrime + [UInt8](repeating: 0, count: 15) + [1],
                    with: .loginParameters(keySize: 16), client: [version38, [30]], credential: account)
        // No answer; a password alone; a name the block cannot carry; a
        // zero byte inside a password. Nothing is sent after the type.
        let server = path + loginFields
        assertFails(server, with: .credentialMissing(.usernameAndPassword), client: [version38, [30]], credential: nil)
        assertFails(server, with: .credentialWrongKind, client: [version38, [30]], credential: .password("xyz"))
        assertFails(server, with: .credentialUnusable, client: [version38, [30]],
                    credential: .usernamePassword(username: String(repeating: "n", count: 64), password: "xyz"))
        assertFails(server, with: .credentialUnusable, client: [version38, [30]],
                    credential: .usernamePassword(username: "ann", password: "x\u{0}z"))
        XCTAssertEqual(RFBFailure.credentialWrongKind.message(host: host, port: 5900),
                       "This host asks for an account name as well as a password.")
        XCTAssertEqual(RFBFailure.credentialWrongKind.category, .authentication)
        // The options' own limit is the one held (rfb.md 19, row 4).
        assertFails(server, with: .credentialUnusable, client: [version38, [30]],
                    options: options { $0.limits.loginCredentialBytes = 2 }, credential: account)
        // 63 bytes go.
        let longest = HandshakeRun.play(server, credential: .usernamePassword(username: String(repeating: "n", count: 63),
                                                                              password: String(repeating: "p", count: 63)))
        XCTAssertNil(longest.failure)
        XCTAssertEqual(longest.sends.map(\.count), [12, 1, 128 + 16])
    }

    func testARefusedAccountLogin() {
        let server = version38 + hex("01 1e") + loginFields
        let reason = hex("00 00 00 15") + authenticationFailed
        assertFails(server + hex("00 00 00 01") + reason,
                    with: .loginRejected(reason: "Authentication failed", tooMany: false),
                    client: [version38, [30], loginReply], credential: account, random: exampleRandom)
        // Never retried under another type: the machine has failed for good.
        var machine = HandshakeMachine()
        let run = HandshakeRun.play(server + hex("00 00 00 01") + reason, into: &machine, credential: account,
                                    random: exampleRandom())
        XCTAssertEqual(run.sends, [version38, [30], loginReply])
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data([1])) },
                       .loginRejected(reason: "Authentication failed", tooMany: false))
        // The stream ending in place of the result: the password is the
        // likeliest cause, as after type 2.
        var ended = HandshakeMachine()
        _ = HandshakeRun.play(server, into: &ended, credential: account)
        XCTAssertEqual(ended.streamEnded(), .loginRejected(reason: nil, tooMany: false))
    }

    func testAHostThatOffersTheVNCPasswordAndNoAccountLoginIsAnswered() {
        assertSucceeds(version38 + hex("01 02") + challenge + accepted + serverInit,
                       client: [version38, [2], response, clientInit],
                       expected: expectedInit(announced: (3, 8), agreed: 8),
                       asked: [.password])
        // In 3.7 the SecurityResult follows VNC authentication too.
        assertSucceeds(version37 + hex("01 02") + challenge + accepted + serverInit,
                       client: [version37, [2], response, clientInit],
                       expected: expectedInit(announced: (3, 7), agreed: 7),
                       asked: [.password])
        // A greeting of 3.889 marks an Apple host, whatever it lists.
        let apple = HandshakeRun.play(version889 + hex("01 02") + challenge + accepted + serverInit)
        XCTAssertEqual(apple.serverInit, expectedInit(announced: (3, 889), agreed: 8))
        XCTAssertEqual(apple.serverInit?.isAppleHost, true)
        XCTAssertEqual(expectedInit(announced: (3, 8), agreed: 8).isAppleHost, false)
    }

    func testTheClientsOwnOrderDecides() {
        // None before the VNC password, wherever the server puts them, and
        // numbers the client does not know are passed over, zero included.
        for list in ["02 01 02", "02 02 01", "05 00 10 02 71 01", "04 13 01 00 02"] {
            assertSucceeds(version38 + hex(list) + accepted + serverInit,
                           client: [version38, [1], clientInit],
                           expected: expectedInit(announced: (3, 8), agreed: 8))
        }
        // A test may turn that order round, or leave a type out.
        assertSucceeds(version38 + hex("02 01 02") + challenge + accepted + serverInit,
                       client: [version38, [2], response, clientInit],
                       expected: expectedInit(announced: (3, 8), agreed: 8),
                       asked: [.password], options: options { $0.securityOrder = [2, 1] })
        assertFails(version38 + hex("01 02"), with: .noUsableSecurity(offered: [2]), client: [version38],
                    options: options { $0.securityOrder = [1] })
    }

    func testAListOfOnlyUnknownTypes() {
        assertFails(version38 + hex("03 10 71 13"), with: .noUsableSecurity(offered: [16, 113, 19]), client: [version38])
        // Zero is never a choice, and a type the build lacks cannot be asked
        // for through the options.
        assertFails(version38 + hex("01 00"), with: .noUsableSecurity(offered: [0]), client: [version38])
        assertFails(version38 + hex("02 00 10"), with: .noUsableSecurity(offered: [0, 16]), client: [version38],
                    options: options { $0.securityOrder = [0, 16] })
        // The longest list the count byte can announce.
        let long = [UInt8](repeating: 99, count: 255)
        assertFails(version38 + [255] + long, with: .noUsableSecurity(offered: long), client: [version38])
    }

    func testVersion33WhereTheServerDecides() {
        // None: no SecurityResult, ClientInit follows at once.
        assertSucceeds(version33 + hex("00 00 00 01") + serverInit,
                       client: [version33, clientInit],
                       expected: expectedInit(announced: (3, 3), agreed: 3))
        // Any other word is a protocol error.
        for word in [UInt32(3), 5, 30, 0x0100_0000, 0xffff_ffff] {
            assertFails(version33 + u32(word), with: .protocolError("security word \(word)"), client: [version33])
        }
        // A type the options leave out is not taken because a server chose it.
        assertFails(version33 + hex("00 00 00 02") + challenge, with: .noUsableSecurity(offered: [2]),
                    client: [version33], options: options { $0.securityOrder = [1] })
        assertFails(version33 + hex("00 00 00 01"), with: .noUsableSecurity(offered: [1]),
                    client: [version33], options: options { $0.securityOrder = [2] })
    }

    // MARK: The credential (rfb.md 3.7)

    func testTheChallengeIsAskedForOnceItIsHere() {
        var machine = HandshakeMachine()
        XCTAssertEqual(thrownActions { try machine.consume(Data(self.version38)) }, [.send(version38)])
        XCTAssertEqual(thrownActions { try machine.consume(Data(hex("01 02"))) }, [.send([2])])
        // Fifteen bytes of the challenge: nothing yet.
        XCTAssertEqual(thrownActions { try machine.consume(Data(self.challenge.dropLast())) }, [])
        XCTAssertFalse(machine.isWaitingForCredential)
        // The last byte, with the server's next bytes behind it in the same
        // piece: those are not looked at.
        let piece = Data([challenge[15]] + accepted + serverInit)
        XCTAssertEqual(thrownActions { try machine.consume(piece) }, [.askCredential(.password, used: 1)])
        XCTAssertTrue(machine.isWaitingForCredential)
        XCTAssertEqual(machine.awaiting, .credential)

        // While it waits, more bytes are a mistake of the caller's.
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data([0])) }, .internalError)
    }

    func testTheAnswerIsUsedOnceAndWiped() {
        func waiting() -> HandshakeMachine {
            var machine = HandshakeMachine()
            _ = thrownActions { try machine.consume(Data(self.version38 + hex("01 02") + self.challenge)) }
            XCTAssertTrue(machine.isWaitingForCredential)
            return machine
        }

        // A password alone.
        var machine = waiting()
        let password = SecretBytes(utf8: "plusrfb")
        XCTAssertEqual(thrownActions { try machine.credentialArrived(.password(password)) }, [.send(response)])
        XCTAssertTrue(password.withBytes { $0.allSatisfy { $0 == 0 } })
        XCTAssertFalse(machine.isWaitingForCredential)
        XCTAssertEqual(machine.awaiting, .credential)
        XCTAssertEqual(thrownActions { try machine.consume(Data(self.accepted + self.serverInit)) },
                       [.send(clientInit), .finished(expectedInit(announced: (3, 8), agreed: 8), used: 40)])
        XCTAssertTrue(machine.isFinished)

        // A name with a password: the password is used, and both are wiped.
        machine = waiting()
        let name = SecretBytes(utf8: "ann")
        let second = SecretBytes(utf8: "plusrfb")
        XCTAssertEqual(thrownActions { try machine.credentialArrived(.namePassword(name: name, password: second)) },
                       [.send(response)])
        XCTAssertEqual(name.withBytes { Array($0) }, [0, 0, 0])
        XCTAssertTrue(second.withBytes { $0.allSatisfy { $0 == 0 } })

        // No answer: an authentication failure, and nothing is written.
        machine = waiting()
        XCTAssertEqual(thrownFailure { _ = try machine.credentialArrived(nil) }, .credentialMissing(.password))
        XCTAssertEqual(RFBFailure.credentialMissing(.password).category, .authentication)
        XCTAssertEqual(RFBFailure.credentialMissing(.password).message(host: host, port: 5900),
                       "No password is saved for this host.")
        // The machine has failed for good.
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data([0])) }, .credentialMissing(.password))
        XCTAssertEqual(machine.streamEnded(), .credentialMissing(.password))

        // An answer nobody asked for is wiped all the same.
        var fresh = HandshakeMachine()
        let unasked = SecretBytes(utf8: "plusrfb")
        XCTAssertEqual(thrownFailure { _ = try fresh.credentialArrived(.password(unasked)) }, .internalError)
        XCTAssertTrue(unasked.withBytes { $0.allSatisfy { $0 == 0 } })
    }

    func testEveryChunkingGivesTheSameRequest() {
        let server = version38 + hex("01 02") + challenge + accepted + serverInit
        for chunking in chunkings {
            let run = HandshakeRun.play(server, chunking: chunking)
            XCTAssertEqual(run.asked, [.password], "\(chunking)")
            XCTAssertEqual(run.usedAtRequest.count, 1, "\(chunking)")
        }
        // Whole: the request comes after 12 + 2 + 16 bytes of one piece.
        XCTAssertEqual(HandshakeRun.play(server, chunking: .whole).usedAtRequest, [30])
        XCTAssertEqual(HandshakeRun.play(server, chunking: .byteByByte).usedAtRequest, [1])
        // No saved password ends every chunking the same way.
        assertFails(server, with: .credentialMissing(.password), client: [version38, [2]], credential: nil)
    }

    // MARK: Refusals (rfb.md 3.8)

    func testEachRefusalWithAndWithoutAReason() {
        let failed = hex("00 00 00 01")
        let withReason = hex("00 00 00 10") + tooManyClients
        let noReason = hex("00 00 00 00")

        // Before a type is agreed.
        assertFails(version38 + [0] + withReason, with: .refused(reason: "Too many clients"), client: [version38])
        assertFails(version38 + [0] + noReason, with: .refused(reason: nil), client: [version38])
        assertFails(version33 + hex("00 00 00 00") + noReason, with: .refused(reason: nil), client: [version33])
        XCTAssertEqual(RFBFailure.refused(reason: nil).message(host: host, port: 5900), "The host refused the connection.")

        // After None, in 3.8: no credential was sent, so it is not the
        // password's fault.
        let none = version38 + hex("01 01") + failed
        assertFails(none + withReason, with: .securityFailed(reason: "Too many clients"), client: [version38, [1]])
        assertFails(none + noReason, with: .securityFailed(reason: nil), client: [version38, [1]])
        XCTAssertEqual(RFBFailure.securityFailed(reason: nil).category, .connection)

        // After a response, in 3.8.
        let login = version38 + hex("01 02") + challenge + failed
        assertFails(login + withReason, with: .loginRejected(reason: "Too many clients", tooMany: false),
                    client: [version38, [2], response])
        assertFails(login + noReason, with: .loginRejected(reason: nil, tooMany: false),
                    client: [version38, [2], response])

        // Status 2 is worded as "too many attempts", any other value as a
        // plain refusal.
        let tooMany = version38 + hex("01 02") + challenge + hex("00 00 00 02")
        assertFails(tooMany + noReason, with: .loginRejected(reason: nil, tooMany: true),
                    client: [version38, [2], response])
        assertFails(version37 + hex("01 02") + challenge + hex("00 00 00 02"),
                    with: .loginRejected(reason: nil, tooMany: true), client: [version37, [2], response])
        XCTAssertEqual(RFBFailure.loginRejected(reason: nil, tooMany: true).message(host: host, port: 5900),
                       "Too many failed attempts; the host asks you to wait.")
        let odd = version38 + hex("01 02") + challenge + hex("ff ff ff ff")
        assertFails(odd + noReason, with: .loginRejected(reason: nil, tooMany: false),
                    client: [version38, [2], response])
    }

    func testAReasonCutShortByTheEndOfTheStream() {
        // The length says 16 and the connection ends after 5 bytes: what
        // arrived is the reason.
        let partial = version38 + [0] + hex("00 00 00 10") + Array(tooManyClients.prefix(5))
        assertFails(partial, with: .refused(reason: "Too m"), client: [version38], thenEnds: true)
        // It ends before the length, or inside it: a refusal with no reason.
        assertFails(version38 + [0], with: .refused(reason: nil), client: [version38], thenEnds: true)
        assertFails(version38 + [0] + hex("00 00"), with: .refused(reason: nil), client: [version38], thenEnds: true)
        assertFails(version38 + [0] + hex("00 00 00 10"), with: .refused(reason: nil), client: [version38], thenEnds: true)
        // The same after a refused login.
        let login = version38 + hex("01 02") + challenge + hex("00 00 00 01")
        assertFails(login + hex("00 00 00 15") + Array(authenticationFailed.prefix(4)),
                    with: .loginRejected(reason: "Auth", tooMany: false), client: [version38, [2], response],
                    thenEnds: true)
        assertFails(login, with: .loginRejected(reason: nil, tooMany: false), client: [version38, [2], response],
                    thenEnds: true)
        // The end falls inside a character of two bytes: the half is left
        // out, and the rest is still read as UTF-8.
        let cafe = hex("63 61 66 c3 a9")
        assertFails(version38 + [0] + hex("00 00 00 05") + Array(cafe.prefix(4)),
                    with: .refused(reason: "caf"), client: [version38], thenEnds: true)
    }

    func testAReasonThatIsNotUTF8() {
        // `café` in Latin-1: the byte e9 alone is not valid UTF-8.
        let latin = hex("63 61 66 e9")
        assertFails(version38 + [0] + hex("00 00 00 04") + latin,
                    with: .refused(reason: "café (not UTF-8)"), client: [version38])
        XCTAssertEqual(RFBFailure.refused(reason: "café (not UTF-8)").message(host: host, port: 5900),
                       "The host refused the connection: café (not UTF-8).")
        // In UTF-8 it is read as it is.
        assertFails(version38 + [0] + hex("00 00 00 05 63 61 66 c3 a9"), with: .refused(reason: "café"), client: [version38])
        // Control characters and line breaks become spaces.
        assertFails(version38 + [0] + hex("00 00 00 07 6e 6f 0a 1b 5b 00 21"),
                    with: .refused(reason: "no  [ !"), client: [version38])
        // So does a right-to-left override, which would otherwise show the
        // last word backwards: as "password" (rfb.md 2.2).
        assertFails(version38 + [0] + hex("00 00 00 11 57 72 6f 6e 67 20 e2 80 ae 64 72 6f 77 73 73 61 70"),
                    with: .refused(reason: "Wrong  drowssap"), client: [version38])
    }

    func testHostText() {
        XCTAssertEqual(HostText.decode([], cut: false), "")
        XCTAssertEqual(HostText.decode(Array("plain".utf8), cut: false), "plain")
        XCTAssertEqual(HostText.decode(Array("日本".utf8), cut: false), "日本")
        // Not UTF-8: Latin-1, marked. Bytes 80 to 9f are control characters
        // there and become spaces.
        XCTAssertEqual(HostText.decode([0x41, 0xff, 0x42], cut: false), "AÿB (not UTF-8)")
        XCTAssertEqual(HostText.decode([0x41, 0x85, 0x42], cut: false), "A B (not UTF-8)")
        // Format characters become spaces too: a zero-width space, an
        // isolate and its end, a byte-order mark, a soft hyphen (rfb.md 2.2).
        XCTAssertEqual(HostText.decode(hex("61 e2 80 8b 62 e2 81 a6 63 e2 81 a9 ef bb bf 64 c2 ad 65"), cut: false),
                       "a b c  d e")
        // A cut inside a character of 2, 3 or 4 bytes leaves the character out.
        let text = Array("a日😀".utf8)
        XCTAssertEqual(text.count, 8)
        XCTAssertEqual(HostText.decode(Array(text.prefix(2)), cut: true), "a")
        XCTAssertEqual(HostText.decode(Array(text.prefix(3)), cut: true), "a")
        XCTAssertEqual(HostText.decode(Array(text.prefix(4)), cut: true), "a日")
        XCTAssertEqual(HostText.decode(Array(text.prefix(5)), cut: true), "a日")
        XCTAssertEqual(HostText.decode(Array(text.prefix(7)), cut: true), "a日")
        XCTAssertEqual(HostText.decode(text, cut: true), "a日😀")
        // Without a cut the same bytes are simply not UTF-8.
        XCTAssertTrue(HostText.decode(Array(text.prefix(3)), cut: false).hasSuffix(HostText.fallbackMark))
        // A cut does not excuse bytes that were never UTF-8.
        XCTAssertEqual(HostText.decode([0x41, 0xff, 0xc3], cut: true), "Aÿ (not UTF-8)")
        XCTAssertEqual(HostText.decode([0x80, 0x80, 0x80, 0x80, 0x80], cut: true), "      (not UTF-8)")
    }

    // MARK: Lengths (rfb.md 19, rows 1, 2 and 5)

    func testReasonLengthsAtTheirBounds() {
        func reason(_ count: Int) -> [UInt8] { (0..<count).map { UInt8(0x61 + $0 % 26) } }
        func text(_ count: Int) -> String { String(decoding: reason(count), as: UTF8.self) }
        let head = version38 + [0]

        // Zero: no reason.
        assertFails(head + u32(0), with: .refused(reason: nil), client: [version38])
        // One byte.
        assertFails(head + u32(1) + reason(1), with: .refused(reason: "a"), client: [version38])
        // The most that is kept.
        assertFails(head + u32(4_096) + reason(4_096), with: .refused(reason: text(4_096)), client: [version38])
        // One more: the first 4,096 bytes are the reason, and the failure
        // does not wait for the rest.
        assertFails(head + u32(4_097) + reason(4_096), with: .refused(reason: text(4_096)), client: [version38])
        // The longest that is read at all.
        assertFails(head + u32(65_536) + reason(4_096), with: .refused(reason: text(4_096)), client: [version38])
        // One more, and the largest the field can say: not read. The
        // refusal is reported at once, with no reason.
        assertFails(head + u32(65_537), with: .refused(reason: nil), client: [version38])
        assertFails(head + u32(0xffff_ffff), with: .refused(reason: nil), client: [version38])
        // The same bounds after a SecurityResult.
        let login = version38 + hex("01 02") + challenge + hex("00 00 00 01")
        assertFails(login + u32(4_097) + reason(4_096), with: .loginRejected(reason: text(4_096), tooMany: false),
                    client: [version38, [2], response])
        assertFails(login + u32(65_537), with: .loginRejected(reason: nil, tooMany: false),
                    client: [version38, [2], response])
        assertFails(login + u32(0xffff_ffff), with: .loginRejected(reason: nil, tooMany: false),
                    client: [version38, [2], response])

        // A long reason cut inside a character is still UTF-8.
        let cut = Array(repeating: UInt8(0x78), count: 4_095) + hex("c3 a9")
        assertFails(head + u32(4_097) + Array(cut.prefix(4_096)),
                    with: .refused(reason: String(repeating: "x", count: 4_095)), client: [version38])

        // Lowered limits move the bounds with them.
        let low = options { $0.limits.reasonKeptBytes = 3; $0.limits.reasonLengthMaximum = 8 }
        assertFails(head + u32(8) + reason(3), with: .refused(reason: "abc"), client: [version38], options: low)
        assertFails(head + u32(9), with: .refused(reason: nil), client: [version38], options: low)
    }

    func testNameLengthsAtTheirBounds() {
        func initBytes(nameLength: UInt32) -> [UInt8] {
            hex("03 20 02 58  20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00") + u32(nameLength)
        }
        func name(_ count: Int) -> [UInt8] { (0..<count).map { UInt8(0x41 + $0 % 26) } }
        func text(_ count: Int) -> String { String(decoding: name(count), as: UTF8.self) }
        let head = version38 + hex("01 01") + accepted
        let client = [version38, [1], clientInit]
        // What follows ServerInit is the next message's, to the byte.
        let next = hex("02 02 00 00 00 01")

        for count in [0, 1, 1_023, 1_024] {
            assertSucceeds(head + initBytes(nameLength: UInt32(count)) + name(count), client: client,
                           expected: expectedInit(announced: (3, 8), agreed: 8, name: text(count)), leftover: next)
        }
        // Longer than is kept: the first 1,024 bytes are the name, and the
        // rest is read and dropped so that the stream stays in step.
        for count in [1_025, 2_000, 65_536] {
            assertSucceeds(head + initBytes(nameLength: UInt32(count)) + name(count), client: client,
                           expected: expectedInit(announced: (3, 8), agreed: 8, name: text(1_024)), leftover: next)
        }
        // Above the maximum: a protocol error, before a byte of it is read.
        assertFails(head + initBytes(nameLength: 65_537), with: .protocolError("name length 65537"), client: client)
        assertFails(head + initBytes(nameLength: 0xffff_ffff), with: .protocolError("name length 4294967295"),
                    client: client)
        XCTAssertEqual(RFBFailure.protocolError("name length 65537").message(host: host, port: 5900),
                       "The host sent data this app could not read (name length 65537).")

        // A name that is not UTF-8 is read as Latin-1 and marked.
        assertSucceeds(head + initBytes(nameLength: 4) + hex("63 61 66 e9"), client: client,
                       expected: expectedInit(announced: (3, 8), agreed: 8, name: "café (not UTF-8)"))
        // A name cut inside a character.
        let long = Array(repeating: UInt8(0x78), count: 1_023) + hex("c3 a9") + name(10)
        assertSucceeds(head + initBytes(nameLength: UInt32(long.count)) + long, client: client,
                       expected: expectedInit(announced: (3, 8), agreed: 8, name: String(repeating: "x", count: 1_023)),
                       leftover: next)

        // Lowered limits.
        let low = options { $0.limits.nameKeptBytes = 2; $0.limits.nameLengthMaximum = 5 }
        assertSucceeds(head + initBytes(nameLength: 5) + name(5), client: client,
                       expected: expectedInit(announced: (3, 8), agreed: 8, name: "AB"), leftover: next, options: low)
        assertFails(head + initBytes(nameLength: 6), with: .protocolError("name length 6"), client: client, options: low)
        let none = options { $0.limits.nameKeptBytes = 0 }
        assertSucceeds(head + initBytes(nameLength: 5) + name(5), client: client,
                       expected: expectedInit(announced: (3, 8), agreed: 8, name: ""), leftover: next, options: none)
    }

    func testTheFramebufferSizeIsCheckedBeforeAnythingElse() {
        func initBytes(_ width: Int, _ height: Int) -> [UInt8] {
            [UInt8(width >> 8), UInt8(width & 0xff), UInt8(height >> 8), UInt8(height & 0xff)]
                + hex("20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00  00 00 00 00")
        }
        let head = version38 + hex("01 01") + accepted
        let client = [version38, [1], clientInit]
        func size(_ width: Int, _ height: Int) -> ServerInit {
            ServerInit(width: width, height: height, pixelFormat: .bits32, name: "",
                       announcedMajor: 3, announcedMinor: 8, agreedMinor: 8)
        }
        // At the bounds.
        for (width, height) in [(1, 1), (16_384, 1), (1, 16_384), (8_000, 5_000), (5_120, 2_880)] {
            assertSucceeds(head + initBytes(width, height), client: client, expected: size(width, height))
        }
        // One past them, and zero.
        for (width, height) in [(0, 600), (800, 0), (0, 0), (16_385, 1), (1, 16_385), (8_001, 5_000), (65_535, 65_535)] {
            let failure = RFBFailure.framebufferSize(width: width, height: height)
            assertFails(head + initBytes(width, height), with: failure, client: client)
        }
        XCTAssertEqual(RFBFailure.framebufferSize(width: 0, height: 600).message(host: host, port: 5900),
                       "The host's screen is 0 by 600 pixels, which this app cannot show.")
    }

    func testTheServersOwnPixelFormatIsKeptAsItIs() {
        // A format the client would never decode with is still parsed: the
        // client sets its own before its first request.
        let odd = hex("03 20 02 58  08 08 00 00 00 07 00 07 00 03 05 02 00 00 00 00  00 00 00 00")
        let run = HandshakeRun.play(version38 + hex("01 01") + accepted + odd)
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.serverInit?.pixelFormat,
                       RFBPixelFormat(bitsPerPixel: 8, depth: 8, bigEndian: false, trueColour: false,
                                      redMax: 7, greenMax: 7, blueMax: 3, redShift: 5, greenShift: 2, blueShift: 0))
        // Any 16 bytes at all.
        let noise = hex("03 20 02 58") + [UInt8](repeating: 0xff, count: 16) + hex("00 00 00 00")
        XCTAssertNil(HandshakeRun.play(version38 + hex("01 01") + accepted + noise).failure)
    }

    // MARK: The end of the stream, and where the timer finds the machine

    func testWhatTheStreamEndingMeansInEveryState() {
        let passwordPath = version38 + hex("01 02") + challenge
        let rows: [(server: [UInt8], step: RFBFailure.Step, end: RFBFailure, client: [[UInt8]])] = [
            // The version message: not yet here, or cut.
            ([], .version, .closedDuringHandshake(.version), []),
            (Array(version38.prefix(5)), .version, .closedDuringHandshake(.version), []),
            // The security list of 3.7 and 3.8: the count, then the types.
            (version38, .security, .closedDuringHandshake(.security), [version38]),
            (version38 + hex("03 01"), .security, .closedDuringHandshake(.security), [version38]),
            // The security word of 3.3.
            (version33 + hex("00 00"), .security, .closedDuringHandshake(.security), [version33]),
            // The challenge.
            (version38 + hex("01 02") + Array(challenge.prefix(7)), .credential, .closedDuringHandshake(.credential),
             [version38, [2]]),
            // The result after a response: the likeliest cause is the
            // password.
            (passwordPath, .credential, .loginRejected(reason: nil, tooMany: false), [version38, [2], response]),
            (passwordPath + hex("00 00"), .credential, .loginRejected(reason: nil, tooMany: false),
             [version38, [2], response]),
            // The result after None: no credential is in play.
            (version38 + hex("01 01"), .security, .closedDuringHandshake(.security), [version38, [1]]),
            (version38 + hex("01 01 00 00 00"), .security, .closedDuringHandshake(.security), [version38, [1]]),
            // ServerInit: its fixed part, its name, and the part of a long
            // name that is dropped.
            (version38 + hex("01 01") + accepted, .serverInit, .closedDuringHandshake(.serverInit),
             [version38, [1], clientInit]),
            (version38 + hex("01 01") + accepted + Array(serverInit.prefix(10)), .serverInit,
             .closedDuringHandshake(.serverInit), [version38, [1], clientInit]),
            (version38 + hex("01 01") + accepted + Array(serverInit.dropLast(3)), .serverInit,
             .closedDuringHandshake(.serverInit), [version38, [1], clientInit]),
            (version38 + hex("01 01") + accepted + Array(serverInit.prefix(20)) + hex("00 00 08 00")
                + [UInt8](repeating: 0x41, count: 1_500), .serverInit, .closedDuringHandshake(.serverInit),
             [version38, [1], clientInit]),
            // The account login: its header, its values, and the owner.
            (version38 + hex("01 1e 00 05"), .credential, .closedDuringHandshake(.credential), [version38, [30]]),
            (version38 + hex("01 1e") + loginHeader + Array(loginPrime.prefix(9)), .credential,
             .closedDuringHandshake(.credential), [version38, [30]]),
            // 3.7 after None, and 3.3 after the word 1: ServerInit is next.
            (version37 + hex("01 01"), .serverInit, .closedDuringHandshake(.serverInit), [version37, [1], clientInit]),
            (version33 + hex("00 00 00 01"), .serverInit, .closedDuringHandshake(.serverInit), [version33, clientInit]),
        ]
        for (index, row) in rows.enumerated() {
            for chunking in chunkings {
                var machine = HandshakeMachine()
                let run = HandshakeRun.play(row.server, into: &machine, chunking: chunking)
                XCTAssertNil(run.failure, "row \(index), \(chunking)")
                XCTAssertEqual(run.sends, row.client, "row \(index), \(chunking)")
                // Where the timer would find it.
                XCTAssertEqual(machine.awaiting, row.step, "row \(index), \(chunking)")
                // What the end means there, and that it is final.
                XCTAssertEqual(machine.streamEnded(), row.end, "row \(index), \(chunking)")
                XCTAssertEqual(machine.streamEnded(), row.end, "row \(index), \(chunking)")
                XCTAssertEqual(thrownFailure { _ = try machine.consume(Data([0])) }, row.end, "row \(index), \(chunking)")
            }
        }
    }

    func testTheStreamEndsWhileTheOwnerIsAsked() {
        var machine = HandshakeMachine()
        _ = thrownActions { try machine.consume(Data(self.version38 + hex("01 02") + self.challenge)) }
        XCTAssertTrue(machine.isWaitingForCredential)
        XCTAssertEqual(machine.awaiting, .credential)
        XCTAssertEqual(machine.streamEnded(), .closedDuringHandshake(.credential))
        // An answer that comes afterwards is wiped and changes nothing.
        let late = SecretBytes(utf8: "plusrfb")
        XCTAssertEqual(thrownFailure { _ = try machine.credentialArrived(.password(late)) },
                       .closedDuringHandshake(.credential))
        XCTAssertTrue(late.withBytes { $0.allSatisfy { $0 == 0 } })
    }

    func testTheSentencesForAHostThatClosesOrGoesQuiet() {
        // The step the machine names goes into both sentences (the link
        // owns the timer, the machine says where it stood).
        let phrases: [(RFBFailure.Step, String)] = [
            (.version, "while agreeing a version"),
            (.security, "while choosing a sign-in method"),
            (.credential, "while waiting for the password"),
            (.serverInit, "before sending its screen"),
        ]
        for (step, phrase) in phrases {
            XCTAssertEqual(RFBFailure.closedDuringHandshake(step).message(host: host, port: 5900),
                           "The host closed the connection \(phrase).")
            XCTAssertEqual(RFBFailure.handshakeTimeout(step).message(host: host, port: 5900),
                           "The host stopped answering \(phrase).")
            XCTAssertEqual(RFBFailure.handshakeTimeout(step).category, .connection)
        }
    }

    // MARK: The machine's own rules

    func testWhatFollowsServerInitIsLeftAlone() {
        let next = hex("00 00 00 01 00 00 00 00 00 01 00 01 00 00 00 00 11 22 33 00")
        assertSucceeds(version38 + hex("01 01") + accepted + serverInit, client: [version38, [1], clientInit],
                       expected: expectedInit(announced: (3, 8), agreed: 8), leftover: next)

        // Whole: `used` says where ServerInit ended inside the piece.
        var machine = HandshakeMachine()
        let server = version38 + hex("01 01") + accepted + serverInit
        let actions = thrownActions { try machine.consume(Data(server + next)) }
        XCTAssertEqual(actions.last, .finished(expectedInit(announced: (3, 8), agreed: 8), used: server.count))
        XCTAssertTrue(machine.isFinished)
        // A finished machine takes nothing more, and the end of the stream
        // is no longer its to judge.
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data(next)) }, .internalError)
    }

    func testAnEmptyPieceChangesNothing() {
        var machine = HandshakeMachine()
        XCTAssertEqual(thrownActions { try machine.consume(Data()) }, [])
        XCTAssertEqual(machine.awaiting, .version)
        XCTAssertEqual(thrownActions { try machine.consume(Data(self.version38)) }, [.send(version38)])
    }

    func testAFailureIsFinal() {
        var machine = HandshakeMachine()
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data("HTTP/1.1 400 Bad Request".utf8)) }, .notRFB)
        XCTAssertEqual(thrownFailure { _ = try machine.consume(Data(self.version38)) }, .notRFB)
        XCTAssertEqual(machine.streamEnded(), .notRFB)
        XCTAssertFalse(machine.isFinished)
    }

    /// The actions of a call that must not throw.
    private func thrownActions(file: StaticString = #filePath, line: UInt = #line,
                               _ body: () throws -> [HandshakeMachine.Action]) -> [HandshakeMachine.Action] {
        do {
            return try body()
        } catch {
            XCTFail("threw \(error)", file: file, line: line)
            return []
        }
    }
}
