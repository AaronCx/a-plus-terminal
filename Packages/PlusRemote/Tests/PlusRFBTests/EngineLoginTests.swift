import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// The account login of a Mac through the whole client: the real
/// `PlusRFBBackend` with both of its lanes, a script in place of the host
/// (docs/protocol/rfb.md 15.2, 15.3).
final class EngineLoginTests: XCTestCase {
    private let ann = RemoteCredential.usernamePassword(username: "ann", password: "xyz")
    /// A Mac's greeting and list (rfb.md 15.1).
    private let macOpening = ServerBytes.version889 + [5, 30, 33, 36, 2, 35]

    @MainActor
    func testAMacSignsInWithTheWorkedExampleOfTheNotes() {
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(macOpening + ServerBytes.loginFields),
                                 .expect(ServerBytes.version38 + [30] + ServerBytes.loginReply),
                                 .send(ServerBytes.accepted + ServerBytes.serverInit(width: 4, height: 4)
                                     + ServerBytes.wholeUpdate(1, width: 4, height: 4))],
                                chunking: chunking, options: ServerBytes.loginOptions(), answer: .give(ann)).connected()
            // The picture and the owner's events travel apart: on a slow
            // machine the picture can be there first.
            XCTAssertTrue(run.wait { run.sink.endCount >= 1 && run.delegate.states.contains(.connected) }, "\(chunking)")
            XCTAssertNil(run.stream.mismatch, "\(chunking)")
            XCTAssertEqual(run.delegate.events, [
                .state(.connecting), .request(.usernameAndPassword), .size(width: 4, height: 4), .state(.connected),
            ], "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd.last, [UInt32](repeating: ServerBytes.colour(ofUpdate: 1), count: 16),
                           "\(chunking)")
            run.backend?.disconnect()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
        }
    }

    @MainActor
    func testTheTimeOfTheArithmeticIsNotTheHosts() {
        // A handshake limit of 1 second, and a login whose first draw takes
        // 2: a slow phone at a large key. The arithmetic does not count
        // against the limit (rfb.md 19, row 34), so the connection is made.
        var options = ServerBytes.loginOptions()
        options.limits.handshakeSeconds = 1
        let inner = options.random
        let first = FirstCall()
        options.random = { buffer in
            if first.isFirst() { Thread.sleep(forTimeInterval: 2) }
            return inner(buffer)
        }
        let run = EngineRun([.send(macOpening + ServerBytes.loginFields),
                             .expect(ServerBytes.version38 + [30] + ServerBytes.loginReply),
                             .send(ServerBytes.accepted + ServerBytes.serverInit(width: 4, height: 4)
                                 + ServerBytes.wholeUpdate(1, width: 4, height: 4))],
                            options: options, answer: .give(ann)).connected()
        XCTAssertTrue(run.wait {
            (run.sink.endCount >= 1 && run.delegate.states.contains(.connected)) || run.delegate.hasEnded
        })
        XCTAssertNil(run.stream.mismatch)
        XCTAssertEqual(run.delegate.events, [
            .state(.connecting), .request(.usernameAndPassword), .size(width: 4, height: 4), .state(.connected),
        ])
        run.backend?.disconnect()
        XCTAssertTrue(run.waitForEnd())
    }

    @MainActor
    func testAHostThatClosesWhileTheLoginIsComputedHasNotRefusedIt() {
        // The host closes while the client draws its private value, so its
        // end waits on the link's queue before the login is sent. The host
        // never saw the login: the connection closed while the password was
        // under way (rfb.md 3.12), which is not a refused password, and
        // nothing of the login is written.
        for chunking in EngineRun.fourWays {
            var options = ServerBytes.loginOptions()
            let inner = options.random
            let first = FirstCall()
            let slot = StreamSlot()
            options.random = { buffer in
                if first.isFirst() { slot.stream?.release() }
                return inner(buffer)
            }
            let run = EngineRun([.send(macOpening + ServerBytes.loginFields), .held, .end(.closedByPeer)],
                                chunking: chunking, options: options, answer: .give(ann))
            slot.fill(run.stream)
            run.connected()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertTrue(run.stream.isPlayedOut, "\(chunking)")
            XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(
                .connection, message: "The host closed the connection while waiting for the password.")), "\(chunking)")
            XCTAssertEqual(run.stream.written, ServerBytes.version38 + [30], "\(chunking)")
            XCTAssertEqual(run.stream.sendsAfterTheEnd, 0, "\(chunking)")
        }
    }

    @MainActor
    func testADisconnectWhileTheLoginIsComputedEndsCleanly() {
        // The owner answers and closes the connection in the same turn. The
        // key is the largest the client takes, so that the arithmetic is
        // still at its first power when the stop flag goes up, also in an
        // optimised build: it stops at the next digit, nothing more is sent,
        // and the end is the owner's.
        var prime = [UInt8](repeating: 0xff, count: 512)
        prime[511] = 0xc5
        let fields: [UInt8] = [0, 2, 0x02, 0x00] + prime + [UInt8](repeating: 0, count: 511) + [2]
        let run = EngineRun([.send(macOpening + fields), .quiet], answer: .later).connected()
        XCTAssertTrue(run.wait { run.delegate.events.contains(.request(.usernameAndPassword)) })
        run.delegate.complete(with: ann)
        run.backend?.disconnect()
        XCTAssertTrue(run.waitForEnd())
        XCTAssertEqual(run.delegate.end, .some(nil))
        XCTAssertEqual(run.stream.written, ServerBytes.version38 + [30])
        run.turn(seconds: 0.01)
        XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0)
    }

    @MainActor
    func testARefusedLoginIsAnAuthenticationFailureAndNoCredentialLeaks() throws {
        // Made up for this test, and named so that a scan for credentials in
        // the source does not take them for real ones.
        let (name, word) = ("marked-account-2b7d", "marked-word-c41e")
        let refusal: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 6] + Array("denied".utf8)
        // What the client sends for them with the example's random bytes,
        // computed apart, so that the script can ask for exactly that.
        let fields = Array(ServerBytes.loginFields.dropFirst(4))
        let parameters = try AppleDHLogin.Parameters(generator: [0, 5], keySize: 16, body: fields)
        let job = AppleDHLogin.Job(parameters: parameters, name: SecretBytes(utf8: name), password: SecretBytes(utf8: word))
        let answer = try XCTUnwrap(try AppleDHLogin.reply(job, random: ServerBytes.loginOptions().random,
                                                          shouldStop: { false }))
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(macOpening + ServerBytes.loginFields),
                                 .expect(ServerBytes.version38 + [30] + answer.encrypted + answer.clientPublic),
                                 .send(refusal)],
                                chunking: chunking, options: ServerBytes.loginOptions(),
                                answer: .give(.usernamePassword(username: name, password: word))).connected()
            let backend = run.backend
            let link = run.backend?.link
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertNil(run.stream.mismatch, "\(chunking)")
            XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(.authentication, message: "denied.")), "\(chunking)")
            var said = String(describing: run.delegate.events)
            dump(run.delegate.events, to: &said)
            if let backend { dump(backend, to: &said) }
            if let link { dump(link, to: &said) }
            for mark in [name, word, "marked"] {
                XCTAssertFalse(said.contains(mark), "\(chunking)")
            }
            // On the wire: the version, the type, 128 encrypted bytes and a
            // public value of 16 bytes, and none of it the marks in clear.
            XCTAssertEqual(run.stream.written.count, 12 + 1 + 128 + 16, "\(chunking)")
            XCTAssertNil(String(bytes: run.stream.written, encoding: .isoLatin1)?.range(of: "marked"), "\(chunking)")
        }
    }
}

/// True the first time it is asked, from any thread, and never again.
private final class FirstCall: Sendable {
    private let asked = Mutex(false)

    func isFirst() -> Bool {
        asked.withLock { asked in
            defer { asked = true }
            return !asked
        }
    }
}

/// The run's stream, for a random source that is made before it.
private final class StreamSlot: Sendable {
    private let slot = Mutex<ScriptedStream?>(nil)

    var stream: ScriptedStream? { slot.withLock { $0 } }

    func fill(_ stream: ScriptedStream) {
        slot.withLock { $0 = stream }
    }
}
