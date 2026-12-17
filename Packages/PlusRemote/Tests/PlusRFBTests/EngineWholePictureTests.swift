import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The whole picture first (docs/protocol/rfb.md 13.3): the whole client,
/// both lanes, against scripted hosts that answer its update requests as
/// they come, cut four ways.
///
/// A Mac answers only the latest request it holds (rfb.md 18.8). A client
/// that sends an incremental request behind the request for everything, as
/// this one once did at the start, loses the request for everything to it:
/// on a Mac no rectangle of the whole picture came, only the places that
/// change. Each test here ends with the whole picture on the screen and the
/// requests the client wrote; each fails when the part of the rule it is
/// about is taken out.
final class EngineWholePictureTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // What a broken engine does not do is waited for in vain. One such
        // wait says enough.
        continueAfterFailure = false
    }

    private typealias Request = ClientWrites.Request

    private static func everything(_ width: Int, _ height: Int, x: Int = 0, y: Int = 0) -> Request {
        Request(incremental: false, x: x, y: y, width: width, height: height)
    }

    private static func changes(_ width: Int, _ height: Int, x: Int = 0, y: Int = 0) -> Request {
        Request(incremental: true, x: x, y: y, width: width, height: height)
    }

    /// The whole screen in the colour of update `picture`, with the change
    /// of each update in `changed` on it.
    private static func screen(_ picture: Int, changed: ClosedRange<Int>?, width: Int, height: Int) -> [UInt32] {
        var pixels = [UInt32](repeating: ServerBytes.colour(ofUpdate: picture), count: width * height)
        if let changed {
            for number in changed { pixels[number % width] = ServerBytes.colour(ofUpdate: number) }
        }
        return pixels
    }

    /// Everything a test needs from one run: the client against `answer`,
    /// on a screen of this size, until `updates` end calls.
    @MainActor
    private func play(_ memory: ScriptedStream.Memory, width: Int, height: Int, updates: Int,
                      chunking: StreamChunking, options: RFBOptions = .standard,
                      _ answer: @escaping ScriptedStream.Answer) -> EngineRun? {
        let run = EngineRun([.send(ServerBytes.handshake(width: width, height: height)),
                             .answer(memory, skipping: ServerBytes.clientHandshake.count, answer), .quiet],
                            chunking: chunking, options: SteppingClock.options(options)).connected()
        guard run.wait(until: { run.sink.endCount >= updates || run.delegate.hasEnded }) else {
            XCTFail("\(memory), \(chunking): \(run.sink.endCount) of \(updates) updates came; the host answered "
                + "\(run.stream.answered), the client asked \(Self.requests(run))")
            return nil
        }
        run.settle()
        run.turn()
        XCTAssertFalse(run.delegate.hasEnded, "\(memory), \(chunking): \(run.delegate.events)")
        XCTAssertEqual(run.sink.endCount, updates, "\(memory), \(chunking)")
        XCTAssertTrue(ClientWrites(run.stream.written, after: ServerBytes.clientHandshake.count).isWhole)
        return run
    }

    @MainActor
    private static func requests(_ run: EngineRun) -> [Request] {
        ClientWrites(run.stream.written, after: ServerBytes.clientHandshake.count).requests
    }

    // MARK: The four hosts

    @MainActor
    func testAHostThatKeepsOnlyTheLatestRequestSendsTheWholePictureFirst() throws {
        // As the Mac did: everything for a request for everything, the
        // places that changed for an incremental one. The request for
        // everything leaves alone, and the next request only at the header
        // of the rectangle that completes the picture (the fourth).
        let width = 12, height = 10, updates = 6
        for chunking in EngineRun.fourWays {
            let run = try XCTUnwrap(play(.keepsTheLatest, width: width, height: height, updates: updates,
                                         chunking: chunking) { number, everything in
                guard number <= updates else { return nil }
                return everything ? ServerBytes.wholeUpdate(number, width: width, height: height)
                    : Changes.update(number, width: width)
            })
            XCTAssertEqual(run.stream.answered, [true] + [Bool](repeating: false, count: updates - 1), "\(chunking)")
            XCTAssertEqual(Self.requests(run), [Self.everything(width, height)]
                + [Request](repeating: Self.changes(width, height), count: updates), "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd.first, Self.screen(1, changed: nil, width: width, height: height),
                           "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd.last, Self.screen(1, changed: 2...updates, width: width, height: height),
                           "\(chunking)")
        }
    }

    @MainActor
    func testAHostWhoseFirstAnswerIsThePointerAloneIsAskedForEverythingAgain() throws {
        // rfb.md 5.3: the first answer holds the pointer's shape and no
        // pixel, and uses the request up. The shape is as large as the
        // screen: were shapes counted, it would pass for the picture. When
        // the update ends the client asks for everything again. The host
        // that keeps only the latest answers that with everything; the one
        // that merges answers the next request with everything whatever it
        // asks for, as the test container did.
        let width = 12, height = 10, updates = 5
        let pointer = update([ServerBytes.cursor(hotspotX: 0, hotspotY: 0, width: width, height: height, 0x00ff_ffff)])
        for memory in [ScriptedStream.Memory.keepsTheLatest, .merges] {
            for chunking in EngineRun.fourWays {
                let run = try XCTUnwrap(play(memory, width: width, height: height, updates: updates,
                                             chunking: chunking) { number, everything in
                    switch number {
                    case 1: return pointer
                    case 2 where memory == .merges: return ServerBytes.wholeUpdate(number, width: width, height: height)
                    case 2...updates:
                        return everything ? ServerBytes.wholeUpdate(number, width: width, height: height)
                            : Changes.update(number, width: width)
                    default: return nil
                    }
                })
                let note = "\(memory), \(chunking)"
                XCTAssertEqual(run.stream.answered, [true, true, false, false, false], note)
                XCTAssertEqual(Self.requests(run), [Self.everything(width, height), Self.everything(width, height)]
                    + [Request](repeating: Self.changes(width, height), count: 4), note)
                XCTAssertEqual(run.sink.picturesAtEnd[1], Self.screen(2, changed: nil, width: width, height: height), note)
                XCTAssertEqual(run.sink.picturesAtEnd.last, Self.screen(2, changed: 3...updates, width: width, height: height),
                               note)
            }
        }
    }

    @MainActor
    func testAPartFirstAndTheRestLaterMakeOnePicture() throws {
        // The first answer to the request for everything holds the top half;
        // the client asks again, and the second answer holds the bottom half
        // only, copied from the top. What was counted stays counted: CopyRect
        // completes the picture, and no third request for everything goes
        // out.
        let width = 12, height = 10, updates = 4
        let top = height / 2
        let copy = rectHeader(0, top, width, height - top, RFBNumbers.Encoding.copyRect) + u16(0) + u16(0)
        for chunking in EngineRun.fourWays {
            let run = try XCTUnwrap(play(.keepsTheLatest, width: width, height: height, updates: updates,
                                         chunking: chunking) { number, everything in
                switch number {
                case 1: return update([ServerBytes.painted(0, 0, width, top, ServerBytes.colour(ofUpdate: 1))])
                case 2: return update([copy])
                case 3...updates:
                    return everything ? ServerBytes.wholeUpdate(number, width: width, height: height)
                        : Changes.update(number, width: width)
                default: return nil
                }
            })
            XCTAssertEqual(run.stream.answered, [true, true, false, false], "\(chunking)")
            XCTAssertEqual(Self.requests(run), [Self.everything(width, height), Self.everything(width, height)]
                + [Request](repeating: Self.changes(width, height), count: 3), "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd[1], Self.screen(1, changed: nil, width: width, height: height), "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd.last, Self.screen(1, changed: 3...updates, width: width, height: height),
                           "\(chunking)")
        }
    }

    @MainActor
    func testAChangeOfSizeInMidPictureCountsTheNewPictureFromNothing() throws {
        // 18 of the 24 pixels of a 6 by 4 screen have come when the size
        // changes to 5 by 5. The count starts again: the next answer, a part
        // of 10 pixels, is not the picture although 18 and 10 would be more
        // than 25, so the client asks again and the third answer brings it.
        let updates = 5
        for chunking in EngineRun.fourWays {
            let run = try XCTUnwrap(play(.keepsTheLatest, width: 6, height: 4, updates: updates,
                                         chunking: chunking) { number, everything in
                switch number {
                case 1:
                    return update([ServerBytes.painted(0, 0, 6, 3, ServerBytes.colour(ofUpdate: 1)),
                                   ServerBytes.desktopSize(width: 5, height: 5)])
                case 2:
                    return everything ? update([ServerBytes.painted(0, 0, 5, 2, ServerBytes.colour(ofUpdate: 2))])
                        : Changes.update(number, width: 5)
                case 3...updates:
                    return everything ? ServerBytes.wholeUpdate(number, width: 5, height: 5) : Changes.update(number, width: 5)
                default: return nil
                }
            })
            XCTAssertEqual(run.stream.answered, [true, true, true, false, false], "\(chunking)")
            XCTAssertEqual(Self.requests(run), [Self.everything(6, 4), Self.everything(5, 5), Self.everything(5, 5),
                                                Self.changes(5, 5), Self.changes(5, 5), Self.changes(5, 5)], "\(chunking)")
            XCTAssertEqual(run.sink.picturesAtEnd.last, Self.screen(3, changed: 4...updates, width: 5, height: 5),
                           "\(chunking)")
        }
    }

    @MainActor
    func testARequestForAPartWaitsForThatPartOnly() throws {
        // The test option that asks for a region: the picture is the
        // region's 16 pixels, not the screen's 120.
        let region = PixelRect(x: 4, y: 2, width: 4, height: 4)
        var options = RFBOptions.standard
        options.requestRegion = region
        let updates = 3
        for chunking in EngineRun.fourWays {
            let run = try XCTUnwrap(play(.keepsTheLatest, width: 12, height: 10, updates: updates, chunking: chunking,
                                         options: options) { number, everything in
                guard number <= updates else { return nil }
                return everything ? update([ServerBytes.painted(4, 2, 4, 4, ServerBytes.colour(ofUpdate: number))])
                    : update([ServerBytes.painted(4, 2, 1, 1, ServerBytes.colour(ofUpdate: number))])
            })
            XCTAssertEqual(run.stream.answered, [true, false, false], "\(chunking)")
            XCTAssertEqual(Self.requests(run), [Self.everything(4, 4, x: 4, y: 2)]
                + [Request](repeating: Self.changes(4, 4, x: 4, y: 2), count: updates), "\(chunking)")
        }
    }
}

/// The places that change on the hosts' screens.
private enum Changes {
    /// Update `number`: one pixel on the top row, in the update's own
    /// colour.
    static func update(_ number: Int, width: Int) -> [UInt8] {
        PlusRFBTests.update([ServerBytes.painted(number % width, 0, 1, 1, ServerBytes.colour(ofUpdate: number))])
    }
}
