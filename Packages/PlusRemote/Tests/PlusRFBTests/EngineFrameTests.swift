import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// What the frame sink sees, and what the two lanes hold between them: the
/// whole client, with both of its lanes, against scripted servers.
///
/// Where the rows that need later code go: "JPEG runs ahead" (with the sink
/// held in update 1's end call, the pool has decoded update 2's JPEG
/// rectangles) beside the first test here, when Tight and its pool exist;
/// "a fence is answered after the screen" and "the client's own brake" after
/// the reader's tests, when Fence and ContinuousUpdates are listed. With the
/// pool also comes a disconnect while the decoder waits for it, in the
/// teardown tests.
final class EngineFrameTests: XCTestCase {
    private typealias Call = RecordingSink.Call

    override func setUp() {
        super.setUp()
        // What a broken engine does not do is waited for in vain. One such
        // wait says enough.
        continueAfterFailure = false
    }

    // MARK: A whole update and nothing more

    @MainActor
    func testTheSinkSeesOneWholeUpdateAndNothingIsWrittenUntilItsCallReturns() throws {
        let width = 12, height = 10
        let stream = ServerBytes.handshake(width: width, height: height)
            + ServerBytes.wholeUpdate(1, width: width, height: height)
            + ServerBytes.wholeUpdate(2, width: width, height: height)
        for chunking in EngineRun.fourWays {
            let sink = RecordingSink()
            let gate = sink.holdEnd(1)
            let run = EngineRun([.send(stream)], chunking: chunking, sink: sink).connected()
            XCTAssertTrue(gate.waitUntilHeld(), "\(chunking)")
            // All of update 2 has been received and framed and waits for the
            // decoder, which is inside the sink's call.
            XCTAssertTrue(run.wait { run.stream.isPlayedOut && run.stream.hasOutstandingReceive }, "\(chunking)")
            run.settleLink()
            let callsBefore = sink.recorded
            // Time for a decoder that does not wait to show itself.
            run.turn(seconds: 0.05)
            XCTAssertEqual(sink.recorded, callsBefore, "\(chunking): the sink was called while it was held")
            XCTAssertEqual(sink.endCount, 1, "\(chunking)")
            gate.open()
            XCTAssertTrue(run.wait { sink.endCount == 2 }, "\(chunking)")
            run.settle()

            let first = [UInt32](repeating: ServerBytes.colour(ofUpdate: 1), count: width * height)
            let second = [UInt32](repeating: ServerBytes.colour(ofUpdate: 2), count: width * height)
            let held = try XCTUnwrap(sink.picturesWhileHeld(1), "\(chunking)")
            XCTAssertEqual(held.entered, first, "\(chunking): update 1 exactly")
            XCTAssertEqual(held.letGo, first, "\(chunking): something was written while the sink was held")
            XCTAssertEqual(sink.picturesAtEnd, [first, second], "\(chunking)")
        }
    }

    @MainActor
    func testEveryEndCallFindsItsOwnUpdateAndNoOther() {
        // Update k paints the whole screen in colour k, in four rectangles.
        // At the k-th end call there is no pixel of another update.
        let width = 9, height = 7, updates = 60
        var stream = ServerBytes.handshake(width: width, height: height)
        for number in 1...updates { stream += ServerBytes.wholeUpdate(number, width: width, height: height) }
        var records: [[Call]] = []
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream), .end(.closedByPeer)], chunking: chunking).connected()
            XCTAssertTrue(run.wait { run.sink.endCount == updates }, "\(chunking)")
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd, (1...updates).map { number in
                [UInt32](repeating: ServerBytes.colour(ofUpdate: number), count: width * height)
            }, "\(chunking)")
            XCTAssertEqual(run.delegate.end, .some(nil), "\(chunking)")
            XCTAssertEqual(run.sink.foreignCalls, 0, "\(chunking)")
            XCTAssertEqual(run.sink.callsOnTheMainThread, 0, "\(chunking)")
            XCTAssertEqual(run.sink.queueLabels, ["plusrfb.decode"], "\(chunking)")
            records.append(run.sink.recorded)
        }
        // The calls, in order: the source, the surface, then for each update
        // its four rectangles as they were completed and one end.
        let oneUpdate: [Call] = [.update(x: 0, y: 0, width: 4, height: 3), .update(x: 4, y: 0, width: 5, height: 3),
                                 .update(x: 0, y: 3, width: 4, height: 4), .update(x: 4, y: 3, width: 5, height: 4), .end]
        let expected = [.attach, .change(width: width, height: height)] + (0..<updates).flatMap { _ in oneUpdate }
        for record in records { XCTAssertEqual(record, expected) }
    }

    @MainActor
    func testAnUpdateThatEndsTheConnectionIsNeverShown() {
        // Two rectangles are stored, the third is refused: what the surface
        // holds then is no update, and no end call says it is one.
        let good = ServerBytes.wholeUpdate(1, width: 4, height: 4)
        let bad = updateHeader(rectangles: 3) + ServerBytes.painted(0, 0, 2, 2, 0xff) + ServerBytes.painted(2, 2, 2, 2, 0xff)
            + rectHeader(0, 0, 5, 1, 0)
        let stream = ServerBytes.handshake(width: 4, height: 4) + good + bad
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream)], chunking: chunking).connected()
            // The whole update before it is shown, and then the decoder lets
            // go of the surface.
            XCTAssertTrue(run.wait { run.sink.endCount == 1 && run.sink.livingSurfaces == 0 }, "\(chunking)")
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            run.turn(seconds: 0.01)
            XCTAssertEqual(run.sink.endCount, 1, "\(chunking)")
            XCTAssertEqual(run.delegate.end??.message,
                           "The host sent data this app could not read (Raw, rectangle 0,0 5x1: outside the 4x4 framebuffer).",
                           "\(chunking)")
        }
    }

    @MainActor
    func testAnUpdateWithoutPixelsHasAnEndCallAndNoRectangle() {
        let stream = ServerBytes.handshake(width: 4, height: 4)
            + update([])
            + update([ServerBytes.cursor(hotspotX: 0, hotspotY: 0, width: 2, height: 2, 0xffff_ffff)])
            + update([rectHeader(1, 1, 0, 2, 0)])
            + update([ServerBytes.painted(1, 1, 2, 1, 0x00ff_0000)])
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream), .end(.closedByPeer)], chunking: chunking).connected()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertTrue(run.wait { run.sink.endCount == 4 }, "\(chunking)")
            XCTAssertEqual(run.sink.recorded, [.attach, .change(width: 4, height: 4), .end, .end, .end,
                                               .update(x: 1, y: 1, width: 2, height: 1), .end], "\(chunking)")
        }
    }

    // MARK: A change of size

    @MainActor
    func testAChangeOfSizeInTheMiddleOfAnUpdate() {
        // docs/protocol/rfb.md 8.2: a new surface, the shared part kept, the
        // rest black, and the rest of the update drawn into it.
        let stream = ServerBytes.handshake(width: 3, height: 2)
            + update([ServerBytes.painted(0, 0, 3, 2, 0x11), ServerBytes.desktopSize(width: 4, height: 3),
                      ServerBytes.painted(3, 2, 1, 1, 0x22)])
            // The size it already has changes nothing.
            + update([ServerBytes.desktopSize(width: 4, height: 3)])
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream), .end(.closedByPeer)], chunking: chunking).connected()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertTrue(run.wait { run.sink.endCount == 2 }, "\(chunking)")
            XCTAssertEqual(run.sink.recorded, [
                .attach, .change(width: 3, height: 2), .update(x: 0, y: 0, width: 3, height: 2),
                .change(width: 4, height: 3), .update(x: 3, y: 2, width: 1, height: 1), .end, .end,
            ], "\(chunking)")
            let a: UInt32 = 0xff00_0011, b: UInt32 = 0xff00_0022, k: UInt32 = 0xff00_0000
            XCTAssertEqual(run.sink.picturesAtEnd.first, [a, a, a, k, a, a, a, k, k, k, k, b], "\(chunking)")
            // The owner hears of each size once. The second comes from the
            // other lane, and the end of the connection can overtake it.
            run.turn()
            XCTAssertEqual(run.delegate.events.first { if case .size = $0 { true } else { false } }, .size(width: 3, height: 2))
            XCTAssertEqual(run.delegate.eventsAfterTheEnd, 0, "\(chunking)")
        }
    }

    @MainActor
    func testTheOwnerHearsTheFirstSizeAndThenTheNewest() {
        // The main actor is busy until both lanes are done: it hears the
        // handshake's size and then the newest, once.
        let stream = ServerBytes.handshake(width: 3, height: 2) + update([ServerBytes.desktopSize(width: 4, height: 3)])
            + update([ServerBytes.desktopSize(width: 5, height: 1)])
        let run = EngineRun([.send(stream)]).connected()
        XCTAssertTrue(run.settle(until: { run.sink.endCount == 2 }))
        run.turn()
        XCTAssertEqual(run.delegate.events, [
            .state(.connecting), .size(width: 3, height: 2), .state(.connected), .size(width: 5, height: 1),
        ])
        XCTAssertEqual(run.sink.livingSurfaces, 1, "the surfaces before a change of size are let go")
    }

    @MainActor
    func testAHostThatChangesTheSizeAgainAndAgainGetsOneRequestAndOneSurface() {
        // 4,001 changes of size in one update, between 65 and 64 columns:
        // one surface, of the last size, one size for the owner, and one
        // request for everything, which leaves when the update ends (rfb.md
        // 8.2; 19, row 32). Its picture, the next update, sends the
        // incremental request (13.3). Before, that was 4,001 surfaces, sizes
        // and requests.
        let changes = (0...4_000).map { ServerBytes.desktopSize(width: $0 % 2 == 0 ? 65 : 64, height: 64) }
        let stream = ServerBytes.handshake(width: 64, height: 64) + update(changes)
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream), .send(ServerBytes.wholeUpdate(2, width: 65, height: 64)), .quiet],
                                chunking: chunking, options: SteppingClock.options()).connected()
            XCTAssertTrue(run.wait(seconds: 60) { run.sink.endCount == 2 }, "\(chunking)")
            run.settle()
            run.turn()
            let changed = run.sink.recorded.filter { if case .change = $0 { true } else { false } }
            XCTAssertEqual(changed, [.change(width: 64, height: 64), .change(width: 65, height: 64)], "\(chunking)")
            XCTAssertEqual(run.delegate.events.filter { if case .size = $0 { true } else { false } },
                           [.size(width: 64, height: 64), .size(width: 65, height: 64)], "\(chunking)")
            let writes = ClientWrites(run.stream.written, after: ServerBytes.clientHandshake.count)
            XCTAssertTrue(writes.isWhole, "\(chunking)")
            XCTAssertEqual(writes.requests, [
                .init(incremental: false, x: 0, y: 0, width: 64, height: 64),
                .init(incremental: false, x: 0, y: 0, width: 65, height: 64),
                .init(incremental: true, x: 0, y: 0, width: 65, height: 64),
            ], "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd.last, [UInt32](repeating: ServerBytes.colour(ofUpdate: 2), count: 65 * 64),
                           "\(chunking)")
        }
    }

    @MainActor
    func testSizesThatChangeBetweenRectanglesCostTheBusyMainActorOneEvent() {
        // A change of size before each of 2,000 rectangles of one pixel: a
        // surface each, since each is drawn on, but the owner, busy all the
        // while, hears the newest size once; and the requests stay within
        // row 32: the start's request for everything and one for the last
        // size when the update ends.
        var rectangles: [[UInt8]] = []
        for index in 0..<2_000 {
            rectangles.append(ServerBytes.desktopSize(width: 8 + index % 3, height: 8))
            rectangles.append(ServerBytes.painted(0, 0, 1, 1, 0x0000_00ff))
        }
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + update(rectangles)), .quiet],
                            options: SteppingClock.options()).connected()
        XCTAssertTrue(run.settle(until: { run.sink.endCount == 1 }))
        run.turn()
        let changed = run.sink.recorded.filter { if case .change = $0 { true } else { false } }
        XCTAssertEqual(changed.count, 1 + 2_000)
        XCTAssertEqual(run.delegate.events, [
            .state(.connecting), .size(width: 4, height: 4), .state(.connected), .size(width: 9, height: 8),
        ])
        let writes = ClientWrites(run.stream.written, after: ServerBytes.clientHandshake.count)
        XCTAssertEqual(writes.requests, [.init(incremental: false, x: 0, y: 0, width: 4, height: 4),
                                         .init(incremental: false, x: 0, y: 0, width: 9, height: 8)])
    }

    @MainActor
    func testARunOfSizesKeepsOnlyWhatEverySizeOfItHad() {
        // 4x4 painted, then 2x4, 4x2 and 4x4 again with nothing drawn
        // between: one new surface, and of the old picture only the 2x2
        // that every size of the run shared, as one change at a time would
        // have left it (rfb.md 8.2). A run that ends where it began, through
        // sizes that all held the whole picture, makes none.
        let stream = ServerBytes.handshake(width: 4, height: 4) + update([ServerBytes.painted(0, 0, 4, 4, 0x11)])
            + update([ServerBytes.desktopSize(width: 2, height: 4), ServerBytes.desktopSize(width: 4, height: 2),
                      ServerBytes.desktopSize(width: 4, height: 4)])
            + update([ServerBytes.desktopSize(width: 5, height: 5), ServerBytes.desktopSize(width: 4, height: 4)])
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream), .quiet], chunking: chunking).connected()
            XCTAssertTrue(run.wait { run.sink.endCount == 3 }, "\(chunking)")
            let a: UInt32 = 0xff00_0011, k: UInt32 = 0xff00_0000
            XCTAssertEqual(run.sink.picturesAtEnd, [
                [UInt32](repeating: a, count: 16),
                [a, a, k, k, a, a, k, k, k, k, k, k, k, k, k, k],
                [a, a, k, k, a, a, k, k, k, k, k, k, k, k, k, k],
            ], "\(chunking)")
            let changed = run.sink.recorded.filter { if case .change = $0 { true } else { false } }
            XCTAssertEqual(changed, [.change(width: 4, height: 4), .change(width: 4, height: 4)], "\(chunking)")
        }
    }

    @MainActor
    func testARectangleOfNoAreaEndsARunOfSizesAndAPointerShapeDoesNot() {
        // rfb.md 8.2: the run is the changes with no pixel rectangle between
        // them. A rectangle of no area draws nothing, but its place is that
        // of the size before it, so the surface of that size is made first.
        let shape = ServerBytes.cursor(hotspotX: 0, hotspotY: 0, width: 1, height: 1, 0x00ff_ffff)
        let stream = ServerBytes.handshake(width: 4, height: 4)
            + update([ServerBytes.desktopSize(width: 5, height: 5), rectHeader(5, 5, 0, 0, RFBNumbers.Encoding.raw),
                      ServerBytes.desktopSize(width: 6, height: 6)])
            + update([ServerBytes.desktopSize(width: 7, height: 7), shape, ServerBytes.desktopSize(width: 8, height: 8)])
        for chunking in EngineRun.fourWays {
            let run = EngineRun([.send(stream), .quiet], chunking: chunking).connected()
            XCTAssertTrue(run.wait { run.sink.endCount == 2 }, "\(chunking)")
            let changed = run.sink.recorded.filter { if case .change = $0 { true } else { false } }
            XCTAssertEqual(changed, [.change(width: 4, height: 4), .change(width: 5, height: 5), .change(width: 6, height: 6),
                                     .change(width: 8, height: 8)], "\(chunking)")
        }
    }

    // MARK: The reader never waits, and holds no more than it may

    @MainActor
    func testTheReaderGoesOnWhileTheSinkIsHeldAndStopsAtItsMark() {
        // Marks a test can reach: 4,096 received bytes, pieces of 512.
        var options = RFBOptions.standard
        options.limits.inboxHighWater = 4_096
        options.limits.inboxLowWater = 1_024
        options.limits.receiveChunk = 512
        let width = 12, height = 10, updates = 40
        var stream = ServerBytes.handshake(width: width, height: height)
        for number in 1...updates { stream += ServerBytes.wholeUpdate(number, width: width, height: height) }
        for chunking in EngineRun.fourWays {
            let sink = RecordingSink()
            let gate = sink.holdEnd(1)
            let run = EngineRun([.send(stream), .end(.closedByPeer)], chunking: chunking, options: options, sink: sink).connected()
            XCTAssertTrue(gate.waitUntilHeld(), "\(chunking)")
            // It reads on although the decoder is held, up to the mark.
            XCTAssertTrue(run.wait { run.ofLink { $0.hasStoppedReading } == true }, "\(chunking)")
            let asked = run.stream.receiveCalls
            XCTAssertFalse(run.stream.hasOutstandingReceive, "\(chunking)")
            // What waits is all of it but the update the sink is held with.
            XCTAssertGreaterThanOrEqual(run.backend?.link?.bytesHeld.most ?? 0, 4_096, "\(chunking)")
            XCTAssertGreaterThanOrEqual(run.backend?.link?.bytesHeld.now ?? 0, 4_096 - 1_024, "\(chunking)")
            run.turn(seconds: 0.03)
            XCTAssertEqual(run.stream.receiveCalls, asked, "\(chunking): it asked for more above its mark")
            XCTAssertEqual(sink.endCount, 1, "\(chunking)")
            // Let go, everything else comes, and the bound held throughout.
            let link = run.backend?.link
            gate.open()
            XCTAssertTrue(run.wait { sink.endCount == updates }, "\(chunking)")
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertLessThanOrEqual(link?.bytesHeld.most ?? .max, 4_096 + 512, "\(chunking)")
            XCTAssertEqual(link?.bytesHeld.now, 0, "\(chunking)")
            XCTAssertEqual(sink.picturesAtEnd.last, [UInt32](repeating: ServerBytes.colour(ofUpdate: updates), count: width * height),
                           "\(chunking)")
        }
    }

    @MainActor
    func testAReaderThatStoppedGoesOnBelowItsLowMarkAndNotOnlyWhenNothingIsLeft() {
        // Ten updates wait when the reader stops. The sink is held again
        // after most of them are shown: by then less than the low mark is
        // held, so the reader has asked for more although the decoder still
        // has work.
        var options = RFBOptions.standard
        options.limits.inboxHighWater = 10_000
        options.limits.inboxLowWater = 3_000
        options.limits.receiveChunk = 532
        let width = 12, height = 10
        var stream: [UInt8] = []
        for number in 1...200 { stream += ServerBytes.wholeUpdate(number, width: width, height: height) }
        for chunking in EngineRun.fourWays {
            let sink = RecordingSink(keepsPictures: false)
            let first = sink.holdEnd(1)
            let run = EngineRun([.send(ServerBytes.handshake(width: width, height: height)), .send(stream), .end(.closedByPeer)],
                                chunking: chunking, options: options, sink: sink)
            // One update is 532 bytes, so about 19 of them reach the mark.
            let later = sink.holdEnd(17)
            run.connected()
            XCTAssertTrue(first.waitUntilHeld(), "\(chunking)")
            XCTAssertTrue(run.wait { run.ofLink { $0.hasStoppedReading } == true }, "\(chunking)")
            let asked = run.stream.receiveCalls
            first.open()
            XCTAssertTrue(later.waitUntilHeld(), "\(chunking)")
            XCTAssertTrue(run.wait { run.stream.receiveCalls > asked },
                          "\(chunking): nothing was asked for while the decoder still had work")
            later.open()
            XCTAssertTrue(run.waitForEnd(), "\(chunking)")
            XCTAssertTrue(run.wait { sink.endCount == 200 }, "\(chunking)")
        }
    }

    @MainActor
    func testAUnitThatIsPutTogetherWholeNeverStopsTheReadingItWaitsFor() {
        // docs/protocol/rfb.md 19, rows 24 and 27: a clipboard text many
        // times the size of the mark is kept whole. If its bytes counted
        // while it was being put together, the reader would stop for them
        // and wait for ever for the rest.
        var options = RFBOptions.standard
        options.limits.inboxHighWater = 4_096
        options.limits.inboxLowWater = 1_024
        options.limits.receiveChunk = 512
        let text = [UInt8](repeating: UInt8(ascii: "t"), count: 100_000)
        let message = ServerBytes.cutText(text)
        for chunking in EngineRun.fourWays {
            // Nine tenths of it, and then the host is quiet.
            let part = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + message.prefix(90_008))],
                                 chunking: chunking, options: options).connected()
            XCTAssertTrue(part.wait { part.stream.isPlayedOut }, "\(chunking)")
            part.settle()
            XCTAssertEqual(part.ofLink { $0.bytesAssembling }, 90_000, "\(chunking)")
            XCTAssertEqual(part.ofLink { $0.hasStoppedReading }, false, "\(chunking)")
            XCTAssertEqual(part.backend?.link?.bytesHeld.now, 0, "\(chunking): the pieces it came in are let go")
            // All of it, and an update after it.
            let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4) + message
                                        + ServerBytes.wholeUpdate(1, width: 4, height: 4))],
                                chunking: chunking, options: options).connected()
            let link = run.backend?.link
            XCTAssertTrue(run.wait { run.sink.endCount == 1 && run.delegate.events.count == 4 }, "\(chunking)")
            XCTAssertEqual(run.delegate.events.last, .clipboard(String(repeating: "t", count: 100_000)), "\(chunking)")
            XCTAssertLessThanOrEqual(link?.bytesHeld.most ?? .max, 100_000 + 4_096 + 512, "\(chunking)")
        }
    }

    /// The review's stream: in every piece of 256 KiB a one-pixel update and
    /// a colour map that fills the rest, which is read and dropped. Each
    /// piece is then kept in memory by a few bytes of it.
    private func pinningPiece() -> [UInt8] {
        let piece = 256 << 10
        let pixel = update([ServerBytes.painted(0, 0, 1, 1, 0x00ab_cdef)])
        let colours = (piece - pixel.count - 6) / 6
        var bytes = pixel + [1, 0, 0, 0] + u16(colours) + [UInt8](repeating: 0x7f, count: 6 * colours)
        // Bells fill what is left over.
        bytes += [UInt8](repeating: 2, count: piece - bytes.count)
        return bytes
    }

    /// The process's own measure of the memory it is charged for.
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(result, KERN_SUCCESS)
        return Int(info.phys_footprint)
    }

    /// The process has grown by less than 32 MiB since `before`. The address
    /// sanitizer holds hundreds of megabytes of freed memory back on
    /// purpose, so under it the size of the process says nothing, and the
    /// ledger's count is what the test rests on.
    private func assertGrowthIsSmall(since before: Int, _ message: String, file: StaticString = #filePath,
                                     line: UInt = #line) {
        let holdsFreedMemory = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__asan_init") != nil
        guard !holdsFreedMemory else { return }
        XCTAssertLessThan(footprint() - before, 32 << 20, message, file: file, line: line)
    }

    @MainActor
    func testMemoryFromTheTransportIsBoundedWhateverTheHostSends() throws {
        let piece = pinningPiece()
        XCTAssertEqual(piece.count, 256 << 10)
        let mark = 8 << 20
        let sink = RecordingSink(keepsPictures: false)
        let gate = sink.holdEnd(1)
        let run = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4)), .sendRepeated(piece, times: 2_000),
                             .end(.closedByPeer)], sink: sink)
        let before = footprint()
        run.connected()
        let link = try XCTUnwrap(run.backend?.link)
        XCTAssertTrue(gate.waitUntilHeld())
        XCTAssertTrue(run.wait { run.ofLink { $0.hasStoppedReading } == true })
        // About 32 pieces are 8 MiB.
        let pieces = run.stream.piecesDelivered
        XCTAssertGreaterThanOrEqual(pieces, 32)
        XCTAssertLessThanOrEqual(pieces, 36)
        XCTAssertLessThanOrEqual(link.bytesHeld.most, mark + (256 << 10))
        run.turn(seconds: 0.05)
        XCTAssertEqual(run.stream.piecesDelivered, pieces, "it reads although the decoder is held")
        assertGrowthIsSmall(since: before, "with the sink held")
        // With the sink free the same stream runs to its end.
        gate.open()
        XCTAssertTrue(run.waitForEnd(seconds: 120))
        XCTAssertTrue(run.wait { sink.endCount == 2_000 })
        XCTAssertEqual(run.delegate.end, .some(nil))
        XCTAssertLessThanOrEqual(link.bytesHeld.most, mark + (256 << 10))
        assertGrowthIsSmall(since: before, "after 500 MiB")

        // A stream of 10 MiB behind a handshake in the seeded cut. The
        // script hands out each of its 40 pieces whole. The same bound.
        let seeded = RecordingSink(keepsPictures: false)
        let held = seeded.holdEnd(1)
        let again = EngineRun([.send(ServerBytes.handshake(width: 4, height: 4)), .sendRepeated(piece, times: 40),
                               .end(.closedByPeer)], chunking: .seeded(0x5eed), sink: seeded).connected()
        let other = try XCTUnwrap(again.backend?.link)
        XCTAssertTrue(held.waitUntilHeld())
        XCTAssertTrue(again.wait { again.ofLink { $0.hasStoppedReading } == true })
        XCTAssertGreaterThanOrEqual(other.bytesHeld.most, mark)
        held.open()
        XCTAssertTrue(again.waitForEnd(seconds: 120))
        XCTAssertTrue(again.wait { seeded.endCount == 40 })
        XCTAssertEqual(again.delegate.end, .some(nil))
        XCTAssertLessThanOrEqual(other.bytesHeld.most, mark + (256 << 10))
    }

    @MainActor
    func testAFloodOfEmptyUpdatesIsBackpressureAndNoError() throws {
        // Four bytes and two items each: nothing is denser. The count of
        // items stops the reader long before the bytes would, and its bound
        // is docs/protocol/rfb.md 19, row 25.
        let updates = 300_000
        let sink = RecordingSink(keepsPictures: false)
        let gate = sink.holdEnd(1)
        let run = EngineRun([.send(ServerBytes.handshake(width: 2, height: 2)),
                             .send([UInt8](repeating: 0, count: 4 * updates)), .end(.closedByPeer)], sink: sink).connected()
        let link = try XCTUnwrap(run.backend?.link)
        XCTAssertTrue(gate.waitUntilHeld())
        XCTAssertTrue(run.wait { run.ofLink { $0.hasStoppedReading } == true })
        XCTAssertGreaterThanOrEqual(link.mostItemsWaiting, 32_768)
        XCTAssertLessThan(link.bytesHeld.most, 1 << 20, "the bytes did not stop it")
        gate.open()
        XCTAssertTrue(run.waitForEnd(seconds: 120))
        XCTAssertTrue(run.wait { sink.endCount == updates })
        XCTAssertEqual(run.delegate.end, .some(nil))
        XCTAssertLessThanOrEqual(link.mostItemsWaiting, 163_841)

        // A hundred thousand of them in the seeded cut. The same bounds;
        // the link's own last item can come on top of row 25's count.
        let fewer = 100_000
        let seeded = RecordingSink(keepsPictures: false)
        let held = seeded.holdEnd(1)
        let again = EngineRun([.send(ServerBytes.handshake(width: 2, height: 2)),
                               .send([UInt8](repeating: 0, count: 4 * fewer)), .end(.closedByPeer)],
                              chunking: .seeded(0x5eed), sink: seeded).connected()
        let other = try XCTUnwrap(again.backend?.link)
        XCTAssertTrue(held.waitUntilHeld())
        XCTAssertTrue(again.wait { again.ofLink { $0.hasStoppedReading } == true })
        XCTAssertGreaterThanOrEqual(other.mostItemsWaiting, 32_768)
        held.open()
        XCTAssertTrue(again.waitForEnd(seconds: 120))
        XCTAssertTrue(again.wait { seeded.endCount == fewer })
        XCTAssertEqual(again.delegate.end, .some(nil))
        XCTAssertLessThanOrEqual(other.mostItemsWaiting, 163_842)
    }

    // MARK: Order

    @MainActor
    private func check(seed: UInt64, _ chunking: StreamChunking) -> [Call]? {
        let session = RandomSession(seed: seed)
        guard let expected = session.expected() else {
            XCTFail("seed \(seed): the reference decoder refuses this session")
            return nil
        }
        var options = RFBOptions.standard
        options.pixelFormat = session.choice
        let run = EngineRun([.send(ServerBytes.handshake(width: session.width, height: session.height) + session.bytes),
                             .end(.closedByPeer)], chunking: chunking, options: options).connected()
        let note = "seed \(seed), \(chunking)"
        XCTAssertTrue(run.waitForEnd(), note)
        XCTAssertEqual(run.delegate.end, .some(nil), note)
        XCTAssertTrue(run.wait { run.sink.endCount == expected.pictures.count && run.sink.livingSurfaces == 0 }, note)
        XCTAssertTrue(run.sink.picturesAtEnd == expected.pictures, "\(note): the screen differs from the reference decoder's")
        XCTAssertEqual(run.sink.sizesAtEnd, expected.sizes, note)
        let rectangles = run.sink.recorded.compactMap { call -> [Int]? in
            if case .update(let x, let y, let width, let height) = call { return [x, y, width, height] }
            return nil
        }
        XCTAssertEqual(rectangles, expected.rectangles.filter { $0[2] > 0 && $0[3] > 0 }, note)
        return run.sink.recorded
    }

    @MainActor
    func testTwoThousandRandomSessionsEqualTheReferenceDecoder() {
        for seed in UInt64(0)..<2_000 {
            _ = check(seed: seed, EngineRun.fourWays[Int(seed % 4)])
        }
    }

    @MainActor
    func testHowTheBytesAreCutChangesNothingTheSinkSees() {
        for seed in UInt64(10_000)..<10_050 {
            let records = EngineRun.fourWays.map { check(seed: seed, $0) }
            for record in records { XCTAssertEqual(record, records[0], "seed \(seed)") }
        }
    }
}
