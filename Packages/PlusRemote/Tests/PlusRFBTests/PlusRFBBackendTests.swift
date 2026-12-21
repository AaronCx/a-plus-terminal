import CoreGraphics
import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// The client from its owner's side: what it writes to a host, the events it
/// delivers, the credential, input and clipboard, every way a connection
/// fails, and the statistics.
final class PlusRFBBackendTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // What a broken engine does not do is waited for in vain. One such
        // wait says enough.
        continueAfterFailure = false
    }

    // MARK: From connect to the first frame

    @MainActor
    func testWhatTheClientWritesAndWhatTheOwnerHears() throws {
        // The whole exchange with a host that answers step by step
        // (docs/protocol/rfb.md 3.11, 3.13, 13.3): the script goes on only
        // when the client has written exactly these bytes.
        let format = RFBPixelFormat.bits32
        let list = try XCTUnwrap(ClientMessage.setEncodings(PlusRFBConfiguration.Quality.balanced.preset.encodings))
        let whole = hex("03 00 00 00 00 00 00 06 00 04")
        let changes = hex("03 01 00 00 00 00 00 06 00 04")
        for chunking in EngineRun.fourWays {
            let run = EngineRun([
                .send(ServerBytes.version38),
                .expect(ServerBytes.version38),
                .send([2, 2, 1]),
                .expect([1]),
                .send(ServerBytes.accepted),
                .expect([1]),
                .send(ServerBytes.serverInit(width: 6, height: 4)),
                // The request for everything, alone (rfb.md 13.3).
                .expect(ClientMessage.setPixelFormat(format) + list + whole),
                // Its picture is one rectangle: that rectangle's header
                // brings the next request, before its pixels are read.
                .send([0, 0, 0, 1] + rectHeader(0, 0, 6, 4, RFBNumbers.Encoding.raw)),
                .expect(changes),
                .send(Array(ServerBytes.painted(0, 0, 6, 4, 0x55).dropFirst(12))),
                // From then on the header alone brings the next request,
                // before any rectangle has been read.
                .send([0, 0, 0, 1]),
                .expect(changes),
                .send(ServerBytes.painted(0, 0, 1, 1, 0x66)),
                .end(.closedByPeer),
            ], chunking: chunking, quality: .balanced).connected()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertNil(run.stream.mismatch, "\(chunking)")
            XCTAssertTrue(run.stream.isPlayedOut, "\(chunking)")
            XCTAssertEqual(run.delegate.events, [
                .state(.connecting), .size(width: 6, height: 4), .state(.connected), .state(.disconnected(nil)),
            ], "\(chunking)")
            // The first writes after ServerInit leave as one.
            XCTAssertTrue(run.stream.writes.contains(ClientMessage.setPixelFormat(format) + list + whole), "\(chunking)")
        }
    }

    @MainActor
    func testEachQualityAndEachOptionReachesTheWire() throws {
        func setup(_ quality: PlusRFBConfiguration.Quality, _ change: (inout RFBOptions) -> Void = { _ in }) throws -> [UInt8] {
            var options = RFBOptions.standard
            change(&options)
            let run = EngineRun([.send(ServerBytes.handshake(width: 800, height: 600))], quality: quality, options: options).connected()
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
            run.settle()
            return Array(run.stream.written.dropFirst(ServerBytes.clientHandshake.count))
        }
        func message(_ format: RFBPixelFormat, _ encodings: [Int32], area: String = "00 00 00 00 03 20 02 58") throws -> [UInt8] {
            ClientMessage.setPixelFormat(format) + (try XCTUnwrap(ClientMessage.setEncodings(encodings))) + hex("03 00 " + area)
        }
        XCTAssertEqual(try setup(.sharp), try message(.bits32, [1, 16, 5, 0, -239, -223, -224, -254]))
        XCTAssertEqual(try setup(.fast), try message(.bits16, [1, 16, 5, 0, -239, -223, -224, -247]))
        XCTAssertEqual(try setup(.sharp) { $0.pixelFormat = .bits8; $0.encodings = [5] }, try message(.bits8, [5]))
        XCTAssertEqual(try setup(.sharp) { $0.requestRegion = PixelRect(x: 400, y: 0, width: 128, height: 64) },
                       try message(.bits32, [1, 16, 5, 0, -239, -223, -224, -254], area: "01 90 00 00 00 80 00 40"))
    }

    @MainActor
    func testAChangeOfSizeAsksForEverythingAgain() {
        // rfb.md 8.2, step 5: the next request is for everything, once,
        // although the host repeats itself, and it leaves when the update
        // that holds the change ends. Its picture, the next update, sends
        // the incremental request at the header of its last rectangle
        // (rfb.md 13.3); and then one for the third header, unless the brake
        // of two updates not yet on screen held both back and one request
        // went out for the two. The clock jumps a second at each look, so
        // that the ceiling on requests plays no part.
        let old = "00 00 00 00 00 06 00 04", new = "00 00 00 00 00 07 00 05"
        let first = [ServerBytes.handshake(width: 6, height: 4),
                     update([ServerBytes.desktopSize(width: 7, height: 5), ServerBytes.desktopSize(width: 7, height: 5)])]
        for chunking in EngineRun.fourWays {
            let run = EngineRun(first.map { .send($0) }
                                    + [.send(ServerBytes.wholeUpdate(2, width: 7, height: 5)), .send(update([])), .quiet],
                                chunking: chunking, options: SteppingClock.options()).connected()
            XCTAssertTrue(run.wait { run.sink.endCount == 3 }, "\(chunking)")
            run.settle()
            let written = Array(run.stream.written.dropFirst(ServerBytes.clientHandshake.count + 20 + 4 + 4 * 8))
            XCTAssertEqual(Array(written.prefix(30)), hex("03 00 \(old)") + hex("03 00 \(new)") + hex("03 01 \(new)"),
                           "\(chunking)")
            XCTAssertTrue(written.count == 30 || Array(written.dropFirst(30)) == hex("03 01 \(new)"), "\(chunking)")
        }
    }

    @MainActor
    func testRequestsStopWhileTwoUpdatesWaitForTheScreen() {
        // rfb.md 13.3: with the sink held in update 1, the header of update
        // 2 brings no request, and the end of the call brings the one owed.
        let changes = hex("03 01 00 00 00 00 00 04 00 04")
        for chunking in EngineRun.fourWays {
            let sink = RecordingSink()
            let gate = sink.holdEnd(1)
            let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
                                        + ServerBytes.wholeUpdate(2, width: 4, height: 4))],
                                chunking: chunking, options: SteppingClock.options(), sink: sink).connected()
            XCTAssertTrue(gate.waitUntilHeld(), "\(chunking)")
            XCTAssertTrue(run.wait { run.stream.hasOutstandingReceive && run.stream.isPlayedOut }, "\(chunking)")
            run.settleLink()
            let before = run.stream.written
            XCTAssertEqual(Array(before.suffix(20)), hex("03 00 00 00 00 00 00 04 00 04") + changes,
                           "\(chunking): the start's request for everything and the one its picture sent")
            gate.open()
            XCTAssertTrue(run.wait { sink.endCount == 2 }, "\(chunking)")
            run.settle()
            XCTAssertEqual(Array(run.stream.written.dropFirst(before.count)), changes, "\(chunking)")
        }
    }

    @MainActor
    func testCapabilities() {
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4)), .end(.closedByPeer)])
        XCTAssertEqual(run.backend?.capabilities, .updateStatistics)
        XCTAssertEqual(run.backend?.sendClipboard("early"), false)
        run.connected()
        XCTAssertTrue(run.waitForEnd())
        let up: RemoteBackendCapabilities = [.updateStatistics, .clipboardSend, .clipboardReceive]
        XCTAssertEqual(run.delegate.states, [.connecting, .connected, .disconnected(nil)])
        XCTAssertEqual(run.delegate.capabilitiesAtState, [.updateStatistics, up, .updateStatistics])
        XCTAssertEqual(run.backend?.sendClipboard("late"), false)
        XCTAssertEqual(run.backend?.requestDisplay(size: RemotePixelSize(width: 100, height: 100)), false)
    }

    // MARK: The credential

    @MainActor
    func testTheAnswerToARequestIsUsedOnce() {
        // rfb.md 3.7: the response for this challenge and `plusrfb`.
        let response = hex("69 9c 4a a8 87 26 a0 f0 cc 4f 72 53 87 6f 67 c7")
        for chunking in EngineRun.fourWays {
            let run = EngineRun([
                .send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge),
                .expect(ServerBytes.version38 + [2] + response),
                .send(ServerBytes.accepted + ServerBytes.serverInit(width: 4, height: 4)),
            ], chunking: chunking, answer: .later).connected()
            XCTAssertTrue(run.wait { run.delegate.openRequest != nil }, "\(chunking)")
            XCTAssertEqual(run.delegate.events, [.state(.connecting), .request(.password)], "\(chunking)")
            run.delegate.complete(with: .password("plusrfb"))
            // A second answer, whatever it is, is none.
            run.delegate.complete(with: .password("other"))
            run.delegate.complete(with: nil)
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) }, "\(chunking)")
            XCTAssertNil(run.stream.mismatch, "\(chunking)")
        }
    }

    @MainActor
    func testAHostThatDoesNotWaitForTheAnswer() {
        // Everything is sent at once, ServerInit and an update included: the
        // rest is kept until the owner has answered. Meanwhile a piece is
        // asked for, so that a close would be noticed.
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(ServerBytes.passwordHandshake(width: 4, height: 4)
                                        + ServerBytes.wholeUpdate(1, width: 4, height: 4))],
                                chunking: chunking, answer: .later).connected()
            XCTAssertTrue(run.wait { run.delegate.openRequest != nil }, "\(chunking)")
            XCTAssertTrue(run.wait { run.stream.isPlayedOut && run.stream.hasOutstandingReceive }, "\(chunking)")
            run.turn(seconds: 0.02)
            XCTAssertFalse(run.delegate.hasEnded, "\(chunking)")
            run.delegate.complete(with: .password("plusrfb"))
            XCTAssertTrue(run.wait { run.sink.endCount == 1 && run.delegate.states.contains(.connected) }, "\(chunking)")
            run.backend?.disconnect()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertEqual(run.delegate.end, .some(nil), "\(chunking)")
        }
        // What is kept meanwhile is bounded: only what is left of a piece's
        // worth is asked for, and then nothing.
        var options = RFBOptions.standard
        options.limits.receiveChunk = 64
        let flood = EngineRun([.send(ServerBytes.passwordHandshake(width: 4, height: 4)),
                               .send([UInt8](repeating: 2, count: 1_000)), .quiet],
                              chunking: .pieces([12, 2, 16, 4] + Array(repeating: 40, count: 40)), options: options,
                              answer: .later).connected()
        XCTAssertTrue(flood.wait { flood.delegate.openRequest != nil })
        flood.settleLink()
        flood.turn(seconds: 0.02)
        flood.settleLink()
        XCTAssertFalse(flood.stream.hasOutstandingReceive)
        XCTAssertLessThanOrEqual(flood.backend?.link?.bytesHeld.now ?? 0, 64)
        XCTAssertFalse(flood.delegate.hasEnded)
        flood.backend?.disconnect()
        XCTAssertTrue(flood.waitForEnd())
    }

    @MainActor
    func testWhatWaitsForTheAnswerStaysInsideTheBoundOfItems() throws {
        // A host that does not wait sends two whole pieces of the densest
        // bytes there are, updates of no rectangle, while the owner is
        // asked. All that was kept is framed at once when the answer comes,
        // so no more than one piece may be kept: the inbox stays inside
        // docs/protocol/rfb.md 19, row 25.
        let piece = RFBLimits.standard.receiveChunk
        let handshake = ServerBytes.passwordHandshake(width: 4, height: 4)
        let updates = (12 + 2 + 2 * piece - handshake.count) / 4
        let sink = RecordingSink(keepsPictures: false)
        let gate = sink.holdEnd(1)
        let run = EngineRun([.send(handshake + [UInt8](repeating: 0, count: 4 * updates)), .quiet],
                            chunking: .pieces([12, 2, piece, piece]), answer: .later, sink: sink).connected()
        XCTAssertTrue(run.wait { run.delegate.openRequest != nil })
        let link = try XCTUnwrap(run.backend?.link)
        XCTAssertTrue(run.wait { run.settleLink(); return !run.stream.hasOutstandingReceive && link.bytesHeld.now >= piece })
        run.turn(seconds: 0.05)
        run.settleLink()
        XCTAssertFalse(run.stream.hasOutstandingReceive, "it asks for more than a piece")
        // The challenge's 16 bytes are held with the piece they came in.
        XCTAssertLessThanOrEqual(link.bytesHeld.now, piece + 16, "more than a piece is kept while the owner is asked")
        run.delegate.complete(with: .password("plusrfb"))
        XCTAssertTrue(gate.waitUntilHeld())
        XCTAssertTrue(run.wait { run.ofLink { $0.hasStoppedReading } == true })
        run.settleLink()
        XCTAssertGreaterThan(link.mostItemsWaiting, 100_000, "the kept piece was framed at once")
        XCTAssertLessThanOrEqual(link.mostItemsWaiting, 163_841)
        gate.open()
        XCTAssertTrue(run.wait(seconds: 60) { sink.endCount == updates })
        run.backend?.disconnect()
        XCTAssertTrue(run.waitForEnd(seconds: 60))
    }

    @MainActor
    func testAHostThatClosesWhileTheOwnerIsAskedEndsTheWait() {
        // The host sent a byte it had no reason to send yet, and closed. The
        // close ends the wait at once, as a close in the handshake, and is
        // not read as a refused password once the owner answers (rfb.md
        // 3.12).
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge + [0]), .end(.closedByPeer)],
                                chunking: chunking, answer: .later).connected()
            XCTAssertTrue(run.wait { run.delegate.openRequest != nil }, "\(chunking)")
            XCTAssertTrue(run.waitForEnd(seconds: 5), "\(chunking): the close was not noticed")
            XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(
                .connection, message: "The host closed the connection while waiting for the password.")), "\(chunking)")
            run.delegate.complete(with: .password("plusrfb"))
            run.turn()
            XCTAssertEqual(run.stream.written, ServerBytes.version38 + [2], "\(chunking): nothing was answered")
            XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0, "\(chunking)")
        }
    }

    @MainActor
    func testTheWaitForTheOwnerEndsWithTheConnection() {
        // The host closes while the owner is asked.
        let closed = EngineRun([.send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge), .end(.closedByPeer)],
                               answer: .later).connected()
        XCTAssertTrue(closed.waitForEnd())
        XCTAssertEqual(closed.delegate.end, .some(RemoteBackendError(
            .connection, message: "The host closed the connection while waiting for the password.")))
        closed.delegate.complete(with: .password("plusrfb"))
        closed.turn()
        XCTAssertEqual(closed.delegate.eventsAfterTheEnd, 0)
        // The owner closes while it is asked. The late answer holds nothing
        // alive.
        let left = EngineRun([.send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge)], answer: .later).connected()
        let link = WeakReference(left.backend?.link)
        XCTAssertTrue(left.wait { left.delegate.openRequest != nil })
        left.backend?.disconnect()
        XCTAssertTrue(left.waitForEnd())
        XCTAssertEqual(left.delegate.end, .some(nil))
        XCTAssertTrue(left.wait { link.object == nil }, "the open request keeps the link alive")
        left.delegate.complete(with: .password("plusrfb"))
        left.turn()
        XCTAssertEqual(left.delegate.eventsAfterTheEnd, 0)
        XCTAssertEqual(left.stream.written, ServerBytes.version38 + [2], "nothing was answered")
    }

    @MainActor
    func testNobodyToAskIsNoAnswer() {
        let run = EngineRun([.send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge)])
        run.connected()
        run.backend?.delegate = nil
        let link = WeakReference(run.backend?.link)
        // It ends by itself. Nobody hears of it, and nothing waits.
        XCTAssertTrue(run.wait { link.object == nil })
    }

    @MainActor
    func testTheTimeTheOwnerTakesIsNotTheHosts() {
        var options = RFBOptions.standard
        options.limits.handshakeSeconds = 1
        let run = EngineRun([.send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge)], options: options,
                            answer: .later).connected()
        XCTAssertTrue(run.wait { run.delegate.openRequest != nil })
        run.turn(seconds: 1.4)
        XCTAssertFalse(run.delegate.hasEnded, "the limit ran while the owner was asked")
        // Answered, it runs again, and the host says nothing more.
        run.delegate.complete(with: .password("plusrfb"))
        XCTAssertTrue(run.waitForEnd())
        XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(
            .connection, message: "The host stopped answering while waiting for the password.")))
    }

    @MainActor
    func testNoCredentialIsShownAnywhere() {
        // A marked name and password, refused by a host that repeats what it
        // was sent: the marks appear in nothing the client says or holds.
        // Made up for this test, and named so that a scan for credentials in
        // the source does not take them for real ones.
        let (name, password) = ("marked-account-7c1e", "marked-word-93fa")
        let response = VNCPasswordResponse.make(password: SecretBytes(utf8: password), challenge: ServerBytes.challenge) ?? []
        XCTAssertEqual(response.count, 16)
        for credential in [RemoteCredential.password(password), .usernamePassword(username: name, password: password)] {
            let run = EngineRun([.send(ServerBytes.version38 + [1, 2] + ServerBytes.challenge),
                                 .expect(ServerBytes.version38 + [2] + response),
                                 .send([0, 0, 0, 1] + u32(6) + Array("denied".utf8))],
                                answer: .give(credential), measures: true).connected()
            let backend = run.backend
            let link = run.backend?.link
            XCTAssertTrue(run.waitForEnd())
            XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(.authentication, message: "denied.")))
            var said = String(describing: run.delegate.events)
            dump(run.delegate.events, to: &said)
            if let backend { dump(backend, to: &said) }
            if let link { dump(link, to: &said) }
            for mark in [name, password, "marked"] {
                XCTAssertFalse(said.contains(mark))
            }
            // Nor is it on the wire: 16 bytes of response and nothing else.
            XCTAssertEqual(run.stream.written.count, 12 + 1 + 16)
            XCTAssertNil(String(bytes: run.stream.written, encoding: .isoLatin1)?.range(of: "marked"))
        }
    }

    // MARK: Every failure

    @MainActor
    private func assertEnds(_ steps: [ScriptedStream.Step], _ category: RemoteBackendError.Category, _ message: String,
                            opening: RemoteByteStreamEvent = .ready, answer: RemoteCredential? = .password("plusrfb"),
                            options: @autoclosure () -> RFBOptions = .standard,
                            chunkings: [StreamChunking] = EngineRun.fourWays,
                            file: StaticString = #filePath, line: UInt = #line) {
        for chunking in chunkings {
            let run = EngineRun(steps, chunking: chunking, opening: opening, options: options(),
                                answer: .give(answer)).connected()
            XCTAssertTrue(run.waitForEnd(), "\(message) \(chunking)", file: file, line: line)
            XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(category, message: message)), "\(chunking)", file: file, line: line)
            run.turn(seconds: 0.001)
            XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0, message, file: file, line: line)
        }
    }

    /// Every case of `RFBFailure` that a script can bring about, and its
    /// sentence. Left out: the internal error, which no host can cause. The
    /// limits of time, memory and output, and a port that is none, have
    /// tests of their own below.
    @MainActor
    func testEveryFailureAHostCanCauseReachesTheOwnerInWords() {
        let version = ServerBytes.version38
        let up = ServerBytes.handshake(width: 4, height: 4)
        let password = version + [1, 2] + ServerBytes.challenge
        func reason(_ text: String) -> [UInt8] { u32(UInt32(text.utf8.count)) + Array(text.utf8) }

        // The transport.
        assertEnds([], .connection, "Nothing is listening at example.invalid, port 5999.",
                   opening: .ended(.refused("Connection refused")))
        assertEnds([], .connection, "Could not reach example.invalid: No route to host.",
                   opening: .ended(.unreachable("No route to host")))
        assertEnds([.send(up), .end(.failed("Connection reset by peer"))], .connection,
                   "Could not reach example.invalid: Connection reset by peer.")
        assertEnds([.send(version), .end(.failed("Connection reset by peer"))], .connection,
                   "Could not reach example.invalid: Connection reset by peer.")

        // The version.
        assertEnds([.send(Array("HTTP/1.1 400".utf8))], .connection, "example.invalid did not answer like a VNC server.")
        assertEnds([.send(hex("52 46 42 20 30 30 32 2e 30 30 32 0a"))], .connection,
                   "The host speaks RFB 2.2, which this app does not support.")

        // The choice of a security type.
        assertEnds([.send(version + [0] + reason("Too many clients"))], .connection,
                   "The host refused the connection: Too many clients.")
        assertEnds([.send(version + [0] + reason(""))], .connection, "The host refused the connection.")
        // The reason is cut short by the end of the stream, also when the
        // stream broke: the refusal is what the owner is told.
        for end in [RemoteByteStreamEnd.closedByPeer, .failed("Connection reset by peer")] {
            assertEnds([.send(version + [0] + u32(30) + Array("Too many".utf8)), .end(end)], .connection,
                       "The host refused the connection: Too many.")
        }
        assertEnds([.send(version + [3, 33, 36, 35])], .connection,
                   "The host offers only sign-in methods this app does not support (numbers 33, 36, 35).")

        // The sign-in.
        assertEnds([.send(password)], .authentication, "No password is saved for this host.", answer: nil)
        assertEnds([.send(password + [0, 0, 0, 1] + reason("Authentication failed"))], .authentication, "Authentication failed.")
        assertEnds([.send(password + [0, 0, 0, 1] + reason(""))], .authentication, "The host rejected the password.")
        assertEnds([.send(password + [0, 0, 0, 2] + reason("wait"))], .authentication,
                   "Too many failed attempts; the host asks you to wait.")
        assertEnds([.send(password), .expect(version + [2] + hex("69 9c 4a a8 87 26 a0 f0 cc 4f 72 53 87 6f 67 c7")),
                    .end(.closedByPeer)], .authentication, "The host rejected the password.")
        assertEnds([.send(version + [1, 1, 0, 0, 0, 1] + reason("no"))], .connection, "The host ended the sign-in: no.")

        // The account login of a Mac (rfb.md 15.2, 15.3).
        let account = version + [1, 30] + ServerBytes.loginFields
        let ann = RemoteCredential.usernamePassword(username: "ann", password: "xyz")
        assertEnds([.send(version + [1, 30, 0, 2, 0x02, 0x01])], .connection,
                   "The host sent sign-in values this app refuses (key size 513 bytes).", answer: ann)
        // No answer: an owner answers none when it lacks the name or the
        // password, so the sentence must not say that no password is saved.
        assertEnds([.send(account)], .authentication,
                   "This host asks for an account name and a password, and they are not both saved for it.", answer: nil)
        assertEnds([.send(account)], .authentication, "This host asks for an account name as well as a password.",
                   answer: .password("xyz"))
        assertEnds([.send(account)], .authentication,
                   "The account name or the password cannot be used with this sign-in: each may be at most 63 bytes.",
                   answer: .usernamePassword(username: String(repeating: "n", count: 64), password: "xyz"))
        assertEnds([.send(account), .expect(version + [30] + ServerBytes.loginReply),
                    .send([0, 0, 0, 1] + reason("Authentication failed"))], .authentication, "Authentication failed.",
                   answer: ann, options: ServerBytes.loginOptions())

        // ServerInit.
        assertEnds([.send(version + [1, 1] + ServerBytes.accepted + ServerBytes.serverInit(width: 0, height: 600))], .connection,
                   "The host's screen is 0 by 600 pixels, which this app cannot show.")
        assertEnds([.send(version + [1, 1] + ServerBytes.accepted + ServerBytes.serverInit(width: 16_384, height: 16_384))], .connection,
                   "The host's screen is 16384 by 16384 pixels, which this app cannot show.")

        // The session: found by the framer, and found by a decoder.
        assertEnds([.send(up + [252])], .connection, "The host sent data this app could not read (unknown message type 252).")
        assertEnds([.send(up + update([rectHeader(0, 0, 1, 1, 7)]))], .connection,
                   "The host sent data this app could not read (unknown encoding 7, rectangle 0,0 1x1).")
        assertEnds([.send(up + update([rectHeader(0, 0, 4, 4, 5) + [8, 1, 0, 0x55]]))], .connection,
                   "The host sent data this app could not read (Hextile: subrectangle 0,0 6x6 outside its 4x4 tile).")
        assertEnds([.send(up + update([rectHeader(0, 0, 4, 4, 16) + u32(4) + [9, 9, 9, 9]]))], .connection,
                   "The host sent data this app could not read (ZRLE: damaged zlib data).")
        assertEnds([.send(up + update([ServerBytes.desktopSize(width: 20_000, height: 4)]))], .connection,
                   "The host's screen is 20000 by 4 pixels, which this app cannot show.")
        assertEnds([.send(up + [0, 0]), .end(.closedByPeer)], .connection, "The connection ended in the middle of an update.")
    }

    @MainActor
    func testAHostThatGoesQuietInTheHandshake() {
        var options = RFBOptions.standard
        options.limits.handshakeSeconds = 1
        let version = ServerBytes.version38
        for (bytes, step) in [([], "while agreeing a version"), (version, "while choosing a sign-in method"),
                              (version + [1, 1] + ServerBytes.accepted, "before sending its screen")] {
            assertEnds([.send(bytes)], .connection, "The host stopped answering \(step).", options: options, chunkings: [.whole])
        }
        // Once the session is up there is no such limit: silence is normal.
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4))], options: options).connected()
        run.turn(seconds: 1.3)
        XCTAssertFalse(run.delegate.hasEnded)
        XCTAssertEqual(run.delegate.states, [.connecting, .connected])
    }

    @MainActor
    func testAScreenTheSystemHasNoMemoryFor() {
        // A size no limit of the test's refuses, and no system has a surface
        // for: 17 GB.
        var options = RFBOptions.standard
        options.limits.framebufferSide = 65_535
        options.limits.framebufferPixels = .max
        assertEnds([.send(ServerBytes.handshake(width: 65_535, height: 65_535))], .connection,
                   "There is not enough memory for a 65535 by 65535 screen.", options: options, chunkings: [.whole])
    }

    @MainActor
    func testAPortThatIsNone() {
        // Through the public initialiser. No socket is opened.
        for port in [0, 65_536, -1, Int.max] {
            let backend = PlusRFBBackend(configuration: PlusRFBConfiguration(host: "example.invalid", port: port))
            let delegate = RecordingDelegate()
            backend.delegate = delegate
            backend.connect()
            let deadline = Date().addingTimeInterval(20)
            while !delegate.hasEnded, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(delegate.events, [
                .state(.connecting), .state(.disconnected(RemoteBackendError(.connection, message: "\(port) is not a port number."))),
            ])
        }
    }

    // MARK: Input

    @MainActor
    func testInputReachesTheHostInTheOrderItWasMade() throws {
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(ServerBytes.handshake(width: 800, height: 600))], chunking: chunking)
            // Before the session is up input goes nowhere.
            run.backend?.key(.escape, down: true)
            run.connected()
            run.backend?.key(.escape, down: true)
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
            run.settle()
            let before = run.stream.written.count
            let backend = try XCTUnwrap(run.backend)
            backend.key(.superLeft, down: true)
            backend.pointer(x: 100, y: 200, buttons: .left)
            backend.scroll(x: 100, y: 200, dx: 0, dy: 1)
            backend.pointer(x: 100, y: 200, buttons: [])
            backend.key(.superLeft, down: false)
            XCTAssertTrue(backend.sendClipboard("hi\r\n"))
            backend.pointer(x: 900, y: -5, buttons: [])
            run.settle()
            XCTAssertEqual(Array(run.stream.written.dropFirst(before)), hex("""
                04 01 00 00 00 00 ff eb
                05 01 00 64 00 c8
                05 11 00 64 00 c8  05 01 00 64 00 c8
                05 00 00 64 00 c8
                04 00 00 00 00 00 ff eb
                06 00 00 00 00 00 00 03 68 69 0a
                05 00 03 1f 00 00
                """))
            // Closed, it takes nothing more.
            backend.disconnect()
            backend.key(.escape, down: true)
            XCTAssertFalse(backend.sendClipboard("x"))
            XCTAssertTrue(run.waitForEnd())
            backend.key(.escape, down: true)
            XCTAssertFalse(run.stream.written.suffix(8).elementsEqual(hex("04 01 00 00 00 00 ff 1b")))
        }
    }

    @MainActor
    func testGreetingSelectsBothSidesOfOptionAndCommandForPressAndRelease() throws {
        let keys: [RemoteKeysym] = [.altLeft, .altRight, .superLeft, .superRight]
        for (greeting, suffixes) in [(ServerBytes.version38, [0xe9, 0xea, 0xeb, 0xec]),
                                      (ServerBytes.version889, [0xe7, 0xe8, 0xed, 0xee])] {
            let run = EngineRun([.send(ServerBytes.handshake(width: 8, height: 8, greeting: greeting))]).connected()
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
            run.settle()
            let start = run.stream.written.count
            let backend = try XCTUnwrap(run.backend)
            var expected: [UInt8] = []
            for (key, suffix) in zip(keys, suffixes) {
                for down in [true, false] {
                    backend.key(key, down: down)
                    expected += [4, down ? 1 : 0, 0, 0, 0, 0, 0xff, UInt8(suffix)]
                }
            }
            run.settle()
            XCTAssertEqual(Array(run.stream.written.dropFirst(start)), expected)
            backend.disconnect()
            XCTAssertTrue(run.waitForEnd())
        }
    }

    /// Exercise the owner interface and the ordinary RFB 3.8 client against
    /// a scripted server. Compare all bytes including padding and releases.
    @MainActor
    func testTypedTextThenCommandClickReachTheSameStreamInOrder() throws {
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(ServerBytes.handshake(width: 64, height: 48))], chunking: chunking).connected()
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
            run.settle()
            let start = run.stream.written.count
            let backend = try XCTUnwrap(run.backend)
            var keyboard = RemoteKeyboard()
            func send(_ events: [RemoteKeyEvent]) {
                for event in events { backend.key(event.keysym, down: event.down) }
            }
            let text = keyboard.insertText("Hello, World!", at: 0)
            XCTAssertEqual(text.count, 32)
            send(text)
            XCTAssertTrue(keyboard.tapModifier(.command, at: 1).isEmpty)
            backend.pointer(x: 10, y: 20, buttons: [])
            send(keyboard.pointerButtonsWillGoDown(at: 2))
            backend.pointer(x: 10, y: 20, buttons: .left)
            backend.pointer(x: 10, y: 20, buttons: [])
            send(keyboard.pointerButtonsDidGoUp(at: 3))
            XCTAssertTrue(keyboard.releaseAll(at: 4).isEmpty, "no key or modifier still needs a release")
            run.settle()

            var expected: [UInt8] = []
            for byte in "Hello, World!".utf8 {
                let shifted = byte == 0x48 || byte == 0x57 || byte == 0x21
                if shifted { expected += hex("04 01 00 00 00 00 ff e1") }
                expected += [4, 1, 0, 0, 0, 0, 0, byte, 4, 0, 0, 0, 0, 0, 0, byte]
                if shifted { expected += hex("04 00 00 00 00 00 ff e1") }
            }
            XCTAssertEqual(expected.count, 32 * 8)
            expected += hex("""
                05 00 00 0a 00 14
                04 01 00 00 00 00 ff eb
                05 01 00 0a 00 14
                05 00 00 0a 00 14
                04 00 00 00 00 00 ff eb
                """)
            XCTAssertEqual(Array(run.stream.written.dropFirst(start)), expected)
            backend.disconnect()
            XCTAssertTrue(run.waitForEnd())
        }
    }

    @MainActor
    func testWheelAndSecondaryClickPreserveTheDragOnTheWire() throws {
        let run = EngineRun([.send(ServerBytes.handshake(width: 64, height: 48))]).connected()
        XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
        run.settle()
        let start = run.stream.written.count
        let backend = try XCTUnwrap(run.backend)
        backend.pointer(x: 10, y: 20, buttons: .left)
        backend.pointer(x: 10, y: 20, buttons: [.left, .right])
        backend.pointer(x: 10, y: 20, buttons: .left)
        backend.scroll(x: 10, y: 20, dx: 0, dy: 0)
        backend.scroll(x: 10, y: 20, dx: -1, dy: 2)
        backend.pointer(x: 63, y: 47, buttons: [])
        run.settle()
        XCTAssertEqual(Array(run.stream.written.dropFirst(start)), hex("""
            05 01 00 0a 00 14  05 05 00 0a 00 14  05 01 00 0a 00 14
            05 11 00 0a 00 14  05 01 00 0a 00 14
            05 11 00 0a 00 14  05 01 00 0a 00 14
            05 21 00 0a 00 14  05 01 00 0a 00 14
            05 00 00 3f 00 2f
            """))
        backend.disconnect()
        XCTAssertTrue(run.waitForEnd())
    }

    @MainActor
    func testAPositionFollowsTheSizeTheOwnerWasTold() {
        let run = EngineRun([.send(ServerBytes.handshake(width: 8, height: 8) + update([ServerBytes.desktopSize(width: 20, height: 5)]))]).connected()
        XCTAssertTrue(run.wait { run.delegate.events.contains(.size(width: 20, height: 5)) })
        run.backend?.pointer(x: 100, y: 100, buttons: [])
        run.settle()
        XCTAssertEqual(Array(run.stream.written.suffix(6)), hex("05 00 00 13 00 04"))
    }

    // MARK: A host that does not read

    /// A producer on the main actor and a draining link on its own queue.
    /// Every press and release must survive batching in its original order.
    @MainActor
    func testFiftyThousandKeyEventsDrainInOrder() throws {
        let run = EngineRun([.send(ServerBytes.handshake(width: 8, height: 8))]).connected()
        XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
        run.settle()
        let start = run.stream.written.count
        let backend = try XCTUnwrap(run.backend)
        var expected: [UInt8] = []
        expected.reserveCapacity(50_000 * 8)
        for pair in 0..<25_000 {
            // A distinct Unicode keysym per pair exposes even a whole
            // batch arriving out of order.
            let value = UInt32(0x0101_0000 + pair)
            let key = RemoteKeysym(rawValue: value)
            backend.key(key, down: true)
            backend.key(key, down: false)
            for down: UInt8 in [1, 0] {
                expected += [4, down, 0, 0] + u32(value)
            }
        }
        XCTAssertTrue(run.settle { run.stream.written.count >= start + expected.count })
        let bytes = run.stream.written.dropFirst(start)
        XCTAssertEqual(bytes.count, 50_000 * 8)
        XCTAssertTrue(bytes.elementsEqual(expected), "a key changed order or was dropped")
        backend.disconnect()
        XCTAssertTrue(run.waitForEnd())
    }

    @MainActor
    func testClosingWithHeldWritesCannotReplayOldInputOnANewConnection() throws {
        let greeting = ServerBytes.handshake(width: 8, height: 8)
        let old = EngineRun([.send(greeting)], acknowledgesSends: false).connected()
        XCTAssertTrue(old.wait { old.delegate.states.contains(.connected) })
        old.settle()
        let oldBackend = try XCTUnwrap(old.backend)
        let pending = old.ofLink { $0.bytesWaitingToLeave } ?? 0
        oldBackend.key(.tab, down: true)
        oldBackend.key(.tab, down: false)
        old.settle()
        XCTAssertEqual(old.ofLink { $0.bytesWaitingToLeave }, pending + 16)
        let beforeClose = old.stream.written
        oldBackend.disconnect()
        XCTAssertTrue(old.waitForEnd())
        old.stream.takeWrites()
        oldBackend.key(.tab, down: true)
        XCTAssertEqual(old.stream.written, beforeClose)

        let fresh = EngineRun([.send(greeting)]).connected()
        XCTAssertTrue(fresh.wait { fresh.delegate.states.contains(.connected) })
        fresh.settle()
        let start = fresh.stream.written.count
        let backend = try XCTUnwrap(fresh.backend)
        backend.key(.escape, down: true)
        backend.key(.escape, down: false)
        fresh.settle()
        XCTAssertEqual(Array(fresh.stream.written.dropFirst(start)),
                       hex("04 01 00 00 00 00 ff 1b 04 00 00 00 00 00 ff 1b"))
        backend.disconnect()
        XCTAssertTrue(fresh.waitForEnd())
    }

    @MainActor
    func testMovesThatHaveNotLeftMakeRoomForTheNextAndNothingElseDoes() throws {
        for chunking in EngineRun.fourWays {
            // The host takes the client's first write and nothing after it.
            let run = EngineRun([.send(ServerBytes.handshake(width: 800, height: 600))], chunking: chunking,
                                acknowledgesSends: false).connected()
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
            run.settle()
            let backend = try XCTUnwrap(run.backend)
            let waiting = run.ofLink { $0.bytesWaitingToLeave } ?? 0
            func move(_ x: Int, _ buttons: RemotePointerButtons = []) { backend.pointer(x: x, y: 1, buttons: buttons) }
            // A thousand moves are the last of them.
            for x in 0..<1_000 { move(x % 700) }
            // A press is where it was made, and so is the release: the moves
            // before and after them give way to each other only.
            move(300, .left)
            for x in 301...400 { move(x, .left) }
            move(400)
            for x in 401...500 { move(x) }
            // A key between two moves keeps them apart.
            backend.key(.tab, down: true)
            backend.key(.tab, down: true)
            move(501)
            move(502)
            // A wheel step goes out whole, and a move after it does not take
            // the place of its end.
            backend.scroll(x: 502, y: 1, dx: 0, dy: -1)
            move(503)
            move(504)
            run.settle()
            func at(_ mask: UInt8, _ x: Int) -> [UInt8] { [5, mask] + u16(x) + [0, 1] }
            let tab = hex("04 01 00 00 00 00 ff 09")
            let expected = at(0, 299) + at(1, 300) + at(1, 400) + at(0, 400) + at(0, 500) + tab + tab
                + at(0, 502) + at(8, 502) + at(0, 502) + at(0, 504)
            XCTAssertEqual(run.ofLink { $0.bytesWaitingToLeave }, waiting + expected.count)
            XCTAssertEqual(run.stream.writes.count, 1, "nothing is given to the stream while a write is on its way")
            // The host reads again: all that waited leaves as one write.
            run.stream.takeWrites()
            XCTAssertTrue(run.wait { run.stream.writes.count == 2 })
            XCTAssertEqual(Array(run.stream.written.suffix(expected.count)), expected)
            run.settle()
            move(505)
            run.settle()
            XCTAssertEqual(run.stream.writes.last, at(0, 505), "with nothing on its way a move leaves at once")
        }
    }

    @MainActor
    func testAHostThatNeverReadsEndsTheConnection() {
        for chunking in EngineRun.fourWays {
            // rfb.md 19, row 29: 4 MiB.
            let run = EngineRun([.send(ServerBytes.handshake(width: 8, height: 8))], chunking: chunking,
                                acknowledgesSends: false).connected()
            XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) })
            run.settle()
            let text = String(repeating: "x", count: (1 << 20) - 8)
            for _ in 0..<3 { XCTAssertEqual(run.backend?.sendClipboard(text), true) }
            run.settle()
            XCTAssertEqual(run.stream.writes.count, 1)
            let held = run.stream.written.count + (run.ofLink { $0.bytesWaitingToLeave } ?? 0)
            XCTAssertGreaterThan(held, 3 << 20)
            // Moves add nothing, however many.
            for x in 0..<10_000 { run.backend?.pointer(x: x % 8, y: 0, buttons: []) }
            // Keys do: this many more, and the bound is reached exactly.
            let keys = ((4 << 20) - held - 6) / 8
            for _ in 0..<keys { run.backend?.key(.tab, down: true) }
            run.settle()
            let total = run.stream.written.count + (run.ofLink { $0.bytesWaitingToLeave } ?? 0)
            XCTAssertGreaterThan(total, (4 << 20) - 8)
            XCTAssertLessThanOrEqual(total, 4 << 20)
            run.turn()
            XCTAssertFalse(run.delegate.hasEnded, "below the bound")
            run.backend?.key(.tab, down: true)
            run.backend?.key(.tab, down: true)
            XCTAssertTrue(run.waitForEnd())
            XCTAssertEqual(run.delegate.end, .some(RemoteBackendError(.connection, message: "The host stopped accepting input.")))
        }
    }

    // MARK: Shapes and clipboard

    @MainActor
    func testTheHostsShapesAndTexts() {
        // The 3 by 2 pointer of rfb.md 8.1 and the text of 14.1.
        let example = hex("""
            00 00 00 01  00 01 00 00 00 03 00 02 ff ff ff 11
            00 00 00 00  ff ff ff 00  00 00 00 00
            ff ff ff 00  00 00 00 00  ff ff ff 00
            a0 40
            """)
        let black: UInt32 = 0xff00_0000
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + example + ServerBytes.cutText(hex("63 61 66 e9 20 3f")))],
                                chunking: chunking).connected()
            XCTAssertTrue(run.wait { run.delegate.events.count == 5 }, "\(chunking)")
            XCTAssertEqual(run.delegate.events.suffix(2), [
                .cursor(width: 3, height: 2, hotspotX: 1, hotspotY: 0, words: [black, 0, black, 0, black, 0]),
                .clipboard("caf\u{e9} ?"),
            ], "\(chunking)")
        }
        let none = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + update([rectHeader(0, 0, 0, 0, -239)]))]).connected()
        XCTAssertTrue(none.wait { none.delegate.events.last == .noCursor })
    }

    @MainActor
    func testATextAboveTheLimitArrivesCut() {
        var options = RFBOptions.standard
        options.limits.cutTextKeptBytes = 10
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + ServerBytes.cutText(Array("0123456789abc".utf8))
                                    + ServerBytes.wholeUpdate(1, width: 4, height: 4))], chunking: .byteByByte, options: options).connected()
        XCTAssertTrue(run.wait { run.sink.endCount == 1 && run.delegate.events.last == .clipboard("0123456789") })
        XCTAssertFalse(run.delegate.hasEnded, "the stream stayed in step")
    }

    @MainActor
    func testTheNewestShapeAndTheNewestTextWin() {
        // A thousand shapes and a hundred texts while the main actor is
        // busy: this test does not turn the main loop until all have been
        // read and decoded.
        var stream = ServerBytes.handshake(width: 4, height: 4)
        for number in 1...1_000 {
            stream += update([ServerBytes.cursor(hotspotX: 0, hotspotY: 0, width: 2, height: 1, UInt32(number))])
            if number % 10 == 0 { stream += ServerBytes.cutText(Array("text \(number)".utf8)) }
        }
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream)], chunking: chunking).connected()
            let deadline = Date().addingTimeInterval(30)
            while !(run.stream.isPlayedOut && run.sink.endCount == 1_000), Date() < deadline { usleep(200) }
            run.settle()
            XCTAssertEqual(run.delegate.events, [], "\(chunking): the main loop was not turned")
            run.turn(seconds: 0.05)
            XCTAssertEqual(run.delegate.events, [
                .state(.connecting), .size(width: 4, height: 4), .state(.connected),
                .cursor(width: 2, height: 1, hotspotX: 0, hotspotY: 0, words: [0xff00_03e8, 0xff00_03e8]),
                .clipboard("text 1000"),
            ], "\(chunking)")
        }
    }

    // MARK: Statistics

    @MainActor
    func testTheFiguresOfEachUpdateComeBeforeItsEndCall() throws {
        var generator = SplitMix64(seed: 8_200)
        let format = ReferenceDecoder.Format.bits32
        let image = TestImage.desktop(width: 4, height: 4, format: format, colours: 2, using: &generator)
        let zlib = ZRLEStream(.stored)
        let first = TestEncoders.update([
            TestEncoders.rectangle(x: 0, y: 0, width: 4, height: 4, encoding: 0, TestEncoders.raw(image, format: format)),
            TestEncoders.rectangle(x: 0, y: 0, width: 0, height: 0, encoding: -239, Encoded()),
            TestEncoders.rectangle(x: 0, y: 0, width: 4, height: 4, encoding: 16, TestEncoders.zrle(image, format: format, on: zlib, using: &generator)),
            TestEncoders.rectangle(x: 0, y: 0, width: 2, height: 2, encoding: 1, TestEncoders.copyRect(sourceX: 1, sourceY: 1)),
        ]).bytes
        let second = update([ServerBytes.desktopSize(width: 6, height: 2)])
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + first + second), .end(.closedByPeer)],
                                chunking: chunking, measures: true).connected()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertTrue(run.wait { run.sink.endCount == 2 }, "\(chunking)")
            let stats = try XCTUnwrap(run.stats)
            let all = stats.recorded
            XCTAssertEqual(all.map(\.rectangleEncodings), [[0, 16, 1], []], "\(chunking)")
            XCTAssertEqual(all.map(\.byteCount), [first.count, second.count], "\(chunking)")
            XCTAssertEqual(all.map(\.framebufferSize), [RemotePixelSize(width: 4, height: 4), RemotePixelSize(width: 6, height: 2)], "\(chunking)")
            XCTAssertEqual(stats.endCallsBefore, [0, 1], "\(chunking): each before its own end call")
            XCTAssertEqual(stats.queueLabels, ["plusrfb.decode"], "\(chunking)")
            for one in all {
                XCTAssertGreaterThan(one.duration, 0, "\(chunking)")
                XCTAssertGreaterThanOrEqual(one.readWait, 0, "\(chunking)")
                XCTAssertGreaterThanOrEqual(one.duration - one.readWait - one.callbackTime, -1e-9, "\(chunking)")
            }
        }
    }

    @MainActor
    func testWaitingForBytesIsCountedAsThatAndNotAsDecoding() throws {
        // The rest of the update arrives 300 ms after its beginning.
        let update = ServerBytes.wholeUpdate(1, width: 4, height: 4)
        let held = HalfwayStream(first: ServerBytes.handshake(width: 4, height: 4) + update.prefix(40), then: Array(update.dropFirst(40)),
                                 after: 0.3)
        let backend = PlusRFBBackend(configuration: PlusRFBConfiguration(host: "example.invalid"), options: .standard, makeStream: { held })
        let sink = RecordingSink()
        let stats = RecordingStats(beside: sink)
        backend.frameSink = sink
        backend.statsSink = stats
        backend.connect()
        let deadline = Date().addingTimeInterval(20)
        while sink.endCount < 1, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
        let one = try XCTUnwrap(stats.recorded.first)
        XCTAssertGreaterThanOrEqual(one.readWait, 0.25)
        XCTAssertGreaterThanOrEqual(one.duration, one.readWait)
        // Counted as work, the wait would be 300 ms of it. Decoding 4 by 4
        // pixels takes microseconds; half the wait leaves room for a busy
        // machine.
        XCTAssertLessThan(one.duration - one.readWait - one.callbackTime, 0.15, "the wait was counted as work")
        backend.disconnect()
    }

    /// A server that pauses in the middle.
    private final class HalfwayStream: RemoteByteStream {
        private struct State {
            var queue: DispatchSerialQueue?
            var handler: (@Sendable (RemoteByteStreamEvent) -> Void)?
            var pieces: [[UInt8]]
        }
        private let state: Mutex<State>
        private let pause: Double

        init(first: [UInt8], then second: [UInt8], after pause: Double) {
            state = Mutex(State(pieces: [first, second]))
            self.pause = pause
        }

        func start(queue: DispatchSerialQueue, handler: @escaping @Sendable (RemoteByteStreamEvent) -> Void) {
            state.withLock { $0.queue = queue; $0.handler = handler }
            queue.async { handler(.ready) }
        }

        func receive(maximumLength: Int) {
            let (queue, handler, piece, isFirst) = state.withLock { state in
                let isFirst = state.pieces.count == 2
                return (state.queue, state.handler, state.pieces.isEmpty ? nil : state.pieces.removeFirst(), isFirst)
            }
            guard let queue, let handler, let piece else { return }
            queue.asyncAfter(deadline: .now() + (isFirst ? 0 : pause)) { handler(.bytes(Data(piece))) }
        }

        func send(_ bytes: Data) {
            let (queue, handler) = state.withLock { ($0.queue, $0.handler) }
            queue?.async { handler?(.sent(bytes.count)) }
        }

        func cancel() {
            let (queue, handler) = state.withLock { state in
                defer { state.handler = nil }
                return (state.queue, state.handler)
            }
            queue?.async { handler?(.ended(.cancelled)) }
        }
    }

    @MainActor
    func testWithoutAStatisticsSinkTheDecoderReadsNoClock() {
        // The link reads the clock to pace its requests. The decoder has no
        // other use for one.
        let readers = Mutex<Set<String>>([])
        var options = RFBOptions.standard
        options.clock = {
            readers.withLock { _ = $0.insert(String(cString: __dispatch_queue_get_label(nil))) }
            return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        }
        let stream = ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
        let silent = EngineRun([.send(stream), .end(.closedByPeer)], options: options).connected()
        XCTAssertTrue(silent.waitForEnd())
        XCTAssertTrue(silent.wait { silent.sink.endCount == 1 })
        XCTAssertEqual(readers.withLock { $0 }, ["plusrfb.link"])
        let measured = EngineRun([.send(stream), .end(.closedByPeer)], options: options, measures: true).connected()
        XCTAssertTrue(measured.waitForEnd())
        XCTAssertTrue(measured.wait { measured.sink.endCount == 1 })
        XCTAssertEqual(readers.withLock { $0 }, ["plusrfb.link", "plusrfb.decode"])
    }
}
