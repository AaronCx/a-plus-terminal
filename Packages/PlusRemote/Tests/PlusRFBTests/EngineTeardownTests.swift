import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// How a connection ends, from any moment of it: one final state, nothing
/// after it, no frame call for a sink that was detached, and no object left
/// alive.
final class EngineTeardownTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // What a broken engine does not do is waited for in vain. One such
        // wait says enough.
        continueAfterFailure = false
    }

    /// A session of about two kilobytes that has every message and every
    /// encoding this build reads.
    private static let width = 16
    private static let height = 13

    private static let session: [UInt8] = {
        let format = ReferenceDecoder.Format.bits32
        var generator = SplitMix64(seed: 8_100)
        let stream = ZRLEStream(.stored)
        let image = TestImage.desktop(width: 13, height: 11, format: format, colours: 5, using: &generator)
        func rectangle(_ x: Int, _ y: Int, _ encoding: Int32, _ data: Encoded) -> [UInt8] {
            TestEncoders.rectangle(x: x, y: y, width: 13, height: 11, encoding: encoding, data).bytes
        }
        let first = update([
            ServerBytes.cursor(hotspotX: 1, hotspotY: 1, width: 3, height: 2, 0x00ff_ffff),
            rectangle(0, 0, RFBNumbers.Encoding.raw, TestEncoders.raw(image, format: format)),
            rectangle(2, 1, RFBNumbers.Encoding.hextile, TestEncoders.hextile(image, format: format, using: &generator)),
            rectangle(1, 0, RFBNumbers.Encoding.zrle, TestEncoders.zrle(image, format: format, on: stream, using: &generator)),
        ])
        let second = [0, 0, 0xff, 0xff]
            + rectangle(0, 1, RFBNumbers.Encoding.copyRect, TestEncoders.copyRect(sourceX: 1, sourceY: 0))
            + ServerBytes.desktopSize(width: 17, height: 12)
            + ServerBytes.painted(15, 10, 2, 2, 0x0012_3456)
            + rectHeader(0, 0, 0, 0, RFBNumbers.PseudoEncoding.lastRect)
        let third = update([
            ServerBytes.cursor(hotspotX: 0, hotspotY: 0, width: 1, height: 1, 0x0000_00ff),
            rectangle(3, 0, RFBNumbers.Encoding.zrle, TestEncoders.zrle(image, format: format, on: stream, using: &generator)),
        ])
        return ServerBytes.handshake(width: width, height: height) + first + ServerBytes.cutText(Array("one".utf8)) + [2]
            + second + [1, 0, 0, 0] + u16(2) + [UInt8](repeating: 9, count: 12) + third + ServerBytes.cutText([])
    }()

    /// What a session that stops after `count` bytes ends as, worked out
    /// with the two parsers alone.
    private func expectedEnd(after count: Int) -> RFBFailure? {
        let prefix = Array(Self.session[..<count])
        let handshake = HandshakeRun.play(prefix, thenEnds: true)
        if let failure = handshake.failure { return failure }
        let rest = FramerRun.play(handshake.leftover, size: RemotePixelSize(width: Self.width, height: Self.height),
                                  listed: PlusRFBConfiguration.Quality.sharp.preset.encodings)
        XCTAssertNil(rest.failure, "the session itself is sound")
        return rest.isBetweenMessages ? nil : .closedMidMessage
    }

    /// Waits until nothing of a connection is left but the backend, and then
    /// not even that. Everything it looked at, it held weakly.
    @MainActor
    private func assertNothingIsLeft(_ run: EngineRun, _ link: WeakReference<RFBLink>, _ decoder: WeakReference<RFBDecoder>,
                                     _ note: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(run.wait(seconds: 10) { link.object == nil }, "\(note): the link lives on", file: file, line: line)
        XCTAssertTrue(run.wait(seconds: 10) { decoder.object == nil }, "\(note): the decoder lives on", file: file, line: line)
        XCTAssertTrue(run.wait(seconds: 10) { run.sink.livingSurfaces == 0 }, "\(note): a framebuffer lives on", file: file, line: line)
        let backend = WeakReference(run.backend)
        run.backend = nil
        XCTAssertNil(backend.object, "\(note): the backend lives on", file: file, line: line)
    }

    // MARK: Every prefix of a session

    @MainActor
    func testTheStreamEndsAtEveryPointOfASession() {
        let total = Self.session.count
        XCTAssertGreaterThan(total, 1_500)
        var stepsSeen: Set<String> = []
        for count in 0...total {
            let note = "after \(count) of \(total) bytes"
            let chunking = EngineRun.fourWays[count % 4]
            let run = EngineRun([.send(Array(Self.session[..<count])), .end(.closedByPeer)], chunking: chunking).connected()
            let link = WeakReference(run.backend?.link)
            XCTAssertNotNil(link.object)
            // Without turning the main loop, so that the final state still
            // waits and the link is still held.
            while !run.stream.isPlayedOut { usleep(50) }
            let decoder = WeakReference(run.decoder)
            XCTAssertTrue(run.waitForEnd(), note)
            XCTAssertEqual(run.delegate.end, .some(expectedEnd(after: count)?.backendError(host: EngineRun.host, port: EngineRun.port)), note)
            stepsSeen.insert(run.delegate.end??.message ?? "none")
            assertNothingIsLeft(run, link, decoder, note)
            run.turn(seconds: 0.000_5)
            XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0, note)
            XCTAssertEqual(run.delegate.states.filter { if case .disconnected = $0 { true } else { false } }.count, 1, note)
            XCTAssertEqual(run.sink.foreignCalls, 0, note)
        }
        // Each step of the handshake, the middle of a message, and the
        // quiet end between two.
        XCTAssertEqual(stepsSeen, [
            "The host closed the connection while agreeing a version.",
            "The host closed the connection while choosing a sign-in method.",
            "The host closed the connection before sending its screen.",
            "The connection ended in the middle of an update.",
            "none",
        ])
    }

    @MainActor
    func testTheOwnerDisconnectsAtEveryPointOfASession() {
        let total = Self.session.count
        for count in 0...total {
            let note = "after \(count) of \(total) bytes"
            let run = EngineRun([.send(Array(Self.session[..<count]))], chunking: EngineRun.fourWays[count % 4])
            run.connected()
            let link = WeakReference(run.backend?.link)
            var decoder = WeakReference<RFBDecoder>(nil)
            switch count % 3 {
            case 0:
                // At once, wherever the two lanes are.
                break
            case 1:
                // All of it is read, and nothing has been told yet.
                while !run.stream.isPlayedOut { usleep(50) }
                decoder = WeakReference(run.decoder)
            default:
                // And everything has been told.
                XCTAssertTrue(run.wait { run.stream.isPlayedOut }, note)
                run.settle()
                decoder = WeakReference(run.decoder)
                run.turn(seconds: 0.000_5)
            }
            run.backend?.disconnect()
            let callsThen = run.sink.recorded.count
            XCTAssertTrue(run.waitForEnd(), note)
            XCTAssertEqual(run.delegate.end, .some(nil), note)
            XCTAssertEqual(run.delegate.states.suffix(2), [.disconnecting, .disconnected(nil)], note)
            assertNothingIsLeft(run, link, decoder, note)
            run.turn(seconds: 0.000_5)
            XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0, note)
            XCTAssertEqual(run.sink.recorded.filter { $0 == .detach }.count, 1, note)
            // At most the one call that was already past the last look at
            // the flag when `disconnect` was called.
            XCTAssertLessThanOrEqual(run.sink.callsAfterDetach, 1, note)
            XCTAssertLessThanOrEqual(run.sink.recorded.count - callsThen, 1, note)
            XCTAssertEqual(run.sink.foreignCalls, 0, note)
        }
    }

    // MARK: After the final state

    @MainActor
    func testWhatTheDecodingLaneStillSaysAfterTheEndIsNotHeard() {
        // The sink is held in update 1 while the host sends a change of
        // size, a pointer shape and a clipboard text and closes. The link
        // ends and says so; then the decoder goes on and posts all three.
        let stream = ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
            + update([ServerBytes.desktopSize(width: 5, height: 5),
                      ServerBytes.cursor(hotspotX: 0, hotspotY: 0, width: 2, height: 2, 0x00ff_ffff)])
            + ServerBytes.cutText(Array("late".utf8))
        for chunking in EngineRun.fourWays {
            let sink = RecordingSink()
            let gate = sink.holdEnd(1)
            let run = EngineRun([.send(stream), .end(.closedByPeer)], chunking: chunking, sink: sink).connected()
            let link = run.backend?.link
            XCTAssertTrue(gate.waitUntilHeld(), "\(chunking)")
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            let heard = run.delegate.events
            XCTAssertEqual(heard, [.state(.connecting), .size(width: 4, height: 4), .state(.connected), .state(.disconnected(nil))],
                           "\(chunking)")
            gate.open()
            // The decoder really did it all.
            XCTAssertTrue(run.wait { sink.endCount == 2 }, "\(chunking)")
            if let link { EngineRun.settle(link) }
            XCTAssertEqual(sink.sizesAtEnd.last, RemotePixelSize(width: 5, height: 5), "\(chunking)")
            run.turn()
            XCTAssertEqual(run.delegate.events, heard, "\(chunking): an event came after the final state")
            XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0, "\(chunking)")
        }
    }

    @MainActor
    func testDisconnectDoesNotWaitForASinkThatIsHeld() {
        let stream = ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
            + ServerBytes.wholeUpdate(2, width: 4, height: 4)
        let sink = RecordingSink()
        let gate = sink.holdEnd(1)
        let run = EngineRun([.send(stream)], sink: sink).connected()
        let link = WeakReference(run.backend?.link)
        XCTAssertTrue(gate.waitUntilHeld())
        let decoder = WeakReference(run.decoder)
        let before = Date()
        run.backend?.disconnect()
        XCTAssertLessThan(Date().timeIntervalSince(before), 1, "it waited for the sink")
        // The connection is over while the sink is still inside its call.
        XCTAssertTrue(run.waitForEnd())
        XCTAssertEqual(run.delegate.end, .some(nil))
        XCTAssertNotNil(decoder.object, "the decoder is inside the sink's call")
        XCTAssertEqual(sink.livingSurfaces, 1, "and the surface is not let go under it")
        gate.open()
        assertNothingIsLeft(run, link, decoder, "after the sink let go")
        XCTAssertEqual(sink.endCount, 1, "update 2 was not shown to a sink that was detached")
        XCTAssertEqual(sink.callsAfterDetach, 0)
        // What the sink read while it was held was still update 1.
        XCTAssertEqual(sink.picturesWhileHeld(1)?.letGo, [UInt32](repeating: ServerBytes.colour(ofUpdate: 1), count: 16))
    }

    @MainActor
    func testDisconnectAfterTheHostClosedStopsWhatIsStillBeingShown() {
        // The host sent five updates and closed. The connection is over
        // while the sink is held in the first of them; then the owner lets
        // go of it, and the other four are not shown.
        var stream = ServerBytes.handshake(width: 4, height: 4)
        for number in 1...5 { stream += ServerBytes.wholeUpdate(number, width: 4, height: 4) }
        let sink = RecordingSink()
        let gate = sink.holdEnd(1)
        let run = EngineRun([.send(stream), .end(.closedByPeer)], sink: sink).connected()
        let link = WeakReference(run.backend?.link)
        XCTAssertTrue(gate.waitUntilHeld())
        let decoder = WeakReference(run.decoder)
        XCTAssertTrue(run.waitForEnd())
        run.backend?.disconnect()
        gate.open()
        assertNothingIsLeft(run, link, decoder, "after the owner let go")
        XCTAssertEqual(sink.endCount, 1)
        XCTAssertEqual(sink.callsAfterDetach, 0)
    }

    @MainActor
    func testABackendThatIsLetGoClosesItsConnection() {
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4))])
            .connected()
        XCTAssertTrue(run.wait { run.sink.endCount == 1 && run.delegate.states.contains(.connected) })
        let link = WeakReference(run.backend?.link)
        let decoder = WeakReference(run.decoder)
        let backend = WeakReference(run.backend)
        run.backend = nil
        XCTAssertNil(backend.object)
        XCTAssertTrue(run.wait { link.object == nil && decoder.object == nil && run.sink.livingSurfaces == 0 }, "a lane lives on")
        XCTAssertGreaterThan(run.stream.cancelCalls, 0, "the stream was not told to stop")
        run.turn()
        XCTAssertFalse(run.delegate.hasEnded, "there is nobody left to report an end for")
    }

    @MainActor
    func testTheOwnerMayCloseOrLetGoInsideAnEvent() {
        let stream = ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
        // Closes as soon as it is connected.
        let closing = EngineRun([.send(stream)])
        closing.delegate.react = { event, backend in
            if event == .state(.connected) { backend.disconnect() }
        }
        closing.connected()
        XCTAssertTrue(closing.waitForEnd())
        XCTAssertEqual(closing.delegate.states, [.connecting, .connected, .disconnecting, .disconnected(nil)])
        // Lets go of it inside the final event.
        let letting = EngineRun([.send(stream), .end(.closedByPeer)])
        letting.delegate.react = { [weak letting] event, _ in
            if case .state(.disconnected) = event { letting?.backend = nil }
        }
        letting.connected()
        XCTAssertTrue(letting.waitForEnd())
        XCTAssertNil(letting.backend)
        XCTAssertTrue(letting.wait { letting.sink.livingSurfaces == 0 })
    }

    @MainActor
    func testTheOwnerClosesWhileTheFinalStateIsOnItsWay() {
        // The host has closed and the link has said so, but the main actor
        // has not heard it when the owner disconnects. What comes after the
        // final state, "disconnecting" here, is dropped.
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4)), .end(.closedByPeer)]).connected()
        while !run.stream.isPlayedOut { usleep(50) }
        run.settleLink()
        XCTAssertEqual(run.delegate.events, [])
        run.backend?.disconnect()
        XCTAssertTrue(run.waitForEnd())
        run.turn()
        XCTAssertEqual(run.delegate.states.last, .disconnected(nil))
        XCTAssertFalse(run.delegate.states.contains(.disconnecting))
        XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0)
        XCTAssertEqual(run.sink.recorded.last, .detach)
    }

    @MainActor
    func testTheDecoderLetsGoOfItsMemoryWithoutTheMainActor() {
        // The decoder itself lets go of the surface, on its own queue, when
        // the connection ends: not whoever is the last to hold the decoder.
        for closes in [true, false] {
            let stream = ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
            let run = EngineRun([.send(stream)] + (closes ? [.end(.closedByPeer)] : [])).connected()
            while run.sink.endCount < 1 { usleep(50) }
            if !closes {
                XCTAssertEqual(run.sink.livingSurfaces, 1)
                run.backend?.disconnect()
            }
            let deadline = Date().addingTimeInterval(20)
            while run.sink.livingSurfaces > 0, Date() < deadline { usleep(50) }
            XCTAssertEqual(run.sink.livingSurfaces, 0, "the main loop was not turned, and the surface lives on")
            XCTAssertNotNil(run.backend?.link)
            XCTAssertTrue(run.waitForEnd())
        }
    }

    // MARK: Calls out of turn

    @MainActor
    func testOneObjectIsOneConnection() {
        let stream = ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)
        let run = EngineRun([.send(stream), .end(.closedByPeer)]).connected()
        let link = run.backend?.link
        run.backend?.connect()
        XCTAssertTrue(run.backend?.link === link, "a second call does nothing")
        XCTAssertTrue(run.waitForEnd())
        XCTAssertNil(run.backend?.link)
        // After the end it does not connect again.
        run.backend?.connect()
        XCTAssertNil(run.backend?.link)
        run.turn()
        XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0)
        XCTAssertEqual(run.sink.recorded.filter { $0 == .attach }.count, 1)
        // A connection that ended by itself detached nothing. The owner's
        // disconnect does, once, and reports nothing more.
        XCTAssertFalse(run.sink.recorded.contains(.detach))
        run.backend?.disconnect()
        run.backend?.disconnect()
        run.turn()
        XCTAssertEqual(run.sink.recorded.filter { $0 == .detach }.count, 1)
        XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0)
    }

    @MainActor
    func testConnectAndDisconnectInOneTurnHearOnlyTheClose() {
        // The owner connects and closes before the main actor turns: the
        // "connecting" that `connect()` posted is not heard after
        // `disconnect()` has returned.
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4))])
        var afterDisconnect: [RecordingDelegate.Event] = []
        var returned = false
        run.delegate.react = { event, _ in if returned { afterDisconnect.append(event) } }
        run.backend?.connect()
        run.backend?.disconnect()
        returned = true
        XCTAssertTrue(run.waitForEnd())
        run.turn()
        XCTAssertEqual(afterDisconnect, [.state(.disconnecting), .state(.disconnected(nil))])
        XCTAssertEqual(run.delegate.events, afterDisconnect)
    }

    @MainActor
    func testDisconnectBeforeConnectEndsTheObject() {
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4))])
        run.backend?.disconnect()
        XCTAssertTrue(run.waitForEnd())
        XCTAssertEqual(run.delegate.events, [.state(.disconnected(nil))])
        run.backend?.connect()
        run.turn()
        XCTAssertEqual(run.delegate.events, [.state(.disconnected(nil))])
        XCTAssertEqual(run.sink.recorded, [], "there was never a source")
        XCTAssertEqual(run.stream.receiveCalls, 0)
    }

    @MainActor
    func testAConnectionWithoutSinksOrDelegateRunsAndEnds() {
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + ServerBytes.wholeUpdate(1, width: 4, height: 4)),
                             .end(.closedByPeer)])
        run.backend?.frameSink = nil
        run.connected()
        XCTAssertTrue(run.waitForEnd())
        XCTAssertEqual(run.delegate.end, .some(nil))
        XCTAssertEqual(run.sink.recorded, [])
        // An owner that silences a connection hears nothing from that
        // moment on, the final state included.
        let silenced = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4))]).connected()
        XCTAssertTrue(silenced.wait { silenced.delegate.states.contains(.connected) })
        let heard = silenced.delegate.events
        let link = WeakReference(silenced.backend?.link)
        silenced.backend?.delegate = nil
        silenced.backend?.disconnect()
        XCTAssertTrue(silenced.wait { link.object == nil })
        XCTAssertEqual(silenced.delegate.events, heard)
    }
}
