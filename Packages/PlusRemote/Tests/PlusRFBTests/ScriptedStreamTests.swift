import XCTest
@testable import PlusRFB

/// The scripted server every later test plays against. It has to keep the
/// contract of `RemoteByteStream` itself, or a test that passes against it
/// says nothing about a real connection.
final class ScriptedStreamTests: XCTestCase {
    private let greeting = hex("52 46 42 20 30 30 33 2e 30 30 38 0a")
    private let reply = hex("52 46 42 20 30 30 33 2e 30 30 38 0a")

    /// A reader that asks for the next piece whenever one has arrived.
    private func keepReading(_ stream: ScriptedStream, maximumLength: Int = 262_144) -> @Sendable (RemoteByteStreamEvent) -> Void {
        { [weak stream] event in
            switch event {
            case .ready, .bytes: stream?.receive(maximumLength: maximumLength)
            case .sent, .ended: break
            }
        }
    }

    // MARK: Chunking

    func testEveryChunkingCutsTheSameBytesIntoPositivePieces() {
        let bytes = (0..<10_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        let chunkings: [StreamChunking] = [.whole, .byteByByte, .seeded(1), .seeded(2), .pieces([3, 1, 4, 1, 5])]
        for chunking in chunkings {
            let pieces = chunking.split(bytes)
            XCTAssertEqual(pieces.flatMap { $0 }, bytes, "\(chunking)")
            XCTAssertTrue(pieces.allSatisfy { !$0.isEmpty }, "\(chunking)")
        }
        XCTAssertEqual(StreamChunking.whole.sizes(for: 10), [10])
        XCTAssertEqual(StreamChunking.byteByByte.sizes(for: 3), [1, 1, 1])
        XCTAssertEqual(StreamChunking.pieces([3, 1, 4]).sizes(for: 10), [3, 1, 4, 2])
        XCTAssertEqual(StreamChunking.pieces([8, 8]).sizes(for: 10), [8, 2])
        // A size that is not positive still makes progress.
        XCTAssertEqual(StreamChunking.pieces([0, -5]).sizes(for: 3), [1, 1, 1])
        XCTAssertEqual(StreamChunking.seeded(7).sizes(for: 0), [])
        // The same seed gives the same pieces: a failing test can be run again.
        XCTAssertEqual(StreamChunking.seeded(42).sizes(for: 5_000), StreamChunking.seeded(42).sizes(for: 5_000))
        XCTAssertNotEqual(StreamChunking.seeded(42).sizes(for: 5_000), StreamChunking.seeded(43).sizes(for: 5_000))
    }

    // MARK: The contract of the seam

    func testAScriptIsPlayedInOrderOnTheQueue() {
        let stream = ScriptedStream([
            .send(greeting),
            .expect(reply),
            .send(hex("01 01")),
            .expect(hex("01")),
            .send(hex("00 00 00 00")),
            .end(.closedByPeer),
        ])
        let recorder = StreamRecorder()
        recorder.start(stream) { [weak stream, greeting, reply] event in
            guard let stream else { return }
            switch event {
            case .ready:
                stream.receive(maximumLength: 64)
            case .bytes(let data):
                if Array(data) == greeting { stream.send(Data(reply)) }
                if Array(data) == [1, 1] { stream.send(Data([1])) }
                stream.receive(maximumLength: 64)
            case .sent, .ended:
                break
            }
        }
        XCTAssertTrue(recorder.waitForEnd())
        recorder.settle()

        XCTAssertEqual(recorder.events, [
            .ready,
            .bytes(Data(greeting)),
            .sent(12),
            .bytes(Data(hex("01 01"))),
            .sent(1),
            .bytes(Data(hex("00 00 00 00"))),
            .ended(.closedByPeer),
        ])
        XCTAssertEqual(recorder.eventsOffQueue, 0)
        XCTAssertEqual(stream.written, reply + [1])
        XCTAssertNil(stream.mismatch)
        XCTAssertTrue(stream.isPlayedOut)
    }

    func testNoReceiveNoBytes() {
        let stream = ScriptedStream([.send(hex("01 02 03")), .end(.closedByPeer)], chunking: .byteByByte)
        let recorder = StreamRecorder()
        recorder.start(stream)
        recorder.settle()
        // Ready, and nothing more: nobody asked.
        XCTAssertEqual(recorder.events, [.ready])

        for expected in 1...3 {
            stream.receive(maximumLength: 100)
            recorder.settle()
            // One call, one piece.
            XCTAssertEqual(recorder.pieces.count, expected)
            XCTAssertFalse(stream.hasOutstandingReceive)
        }
        XCTAssertEqual(recorder.bytes, [1, 2, 3])
        XCTAssertEqual(recorder.ends, [])

        // The close is the answer to the next call, as on a real connection.
        stream.receive(maximumLength: 100)
        XCTAssertTrue(recorder.waitForEnd())
        XCTAssertEqual(recorder.ends, [.closedByPeer])
        XCTAssertEqual(stream.receiveCalls, 4)
    }

    func testAPieceIsNeverLongerThanTheReceiveAllows() {
        let bytes = (0..<1_000).map { UInt8(truncatingIfNeeded: $0) }
        let stream = ScriptedStream([.send(bytes), .end(.closedByPeer)], chunking: .whole)
        let recorder = StreamRecorder()
        recorder.start(stream, react: keepReading(stream, maximumLength: 64))
        XCTAssertTrue(recorder.waitForEnd())
        XCTAssertEqual(recorder.bytes, bytes)
        XCTAssertEqual(recorder.pieces.max(), 64)
        XCTAssertEqual(recorder.pieces.count, 16)
    }

    func testEveryChunkingDeliversTheSameBytes() {
        let bytes = (0..<5_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }
        let chunkings: [StreamChunking] = [.whole, .byteByByte, .seeded(11), .pieces([1, 2, 3, 500])]
        for chunking in chunkings {
            // Two sends in the script are one run of bytes for the stream.
            let stream = ScriptedStream([.send(Array(bytes[..<100])), .send(Array(bytes[100...])), .end(.closedByPeer)],
                                        chunking: chunking)
            let recorder = StreamRecorder()
            recorder.start(stream, react: keepReading(stream))
            XCTAssertTrue(recorder.waitForEnd(), "\(chunking)")
            XCTAssertEqual(recorder.bytes, bytes, "\(chunking)")
            XCTAssertEqual(recorder.pieces, chunking.sizes(for: bytes.count), "\(chunking)")
            XCTAssertEqual(recorder.eventsOffQueue, 0, "\(chunking)")
            XCTAssertEqual(recorder.ends, [.closedByPeer], "\(chunking)")
        }
    }

    func testCancelEndsOnceFromAnyState() {
        // While a receive waits on a server that says nothing.
        let quiet = ScriptedStream([.quiet])
        let recorder = StreamRecorder()
        recorder.start(quiet, react: keepReading(quiet))
        recorder.settle()
        XCTAssertTrue(quiet.hasOutstandingReceive)
        XCTAssertEqual(recorder.ends, [])
        quiet.cancel()
        quiet.cancel()
        XCTAssertTrue(recorder.waitForEnd())
        recorder.settle()
        XCTAssertEqual(recorder.ends, [.cancelled])
        // Nothing is delivered after the end, whatever is asked.
        quiet.receive(maximumLength: 10)
        quiet.send(Data([1]))
        recorder.settle()
        XCTAssertEqual(recorder.events.last, .ended(.cancelled))
        XCTAssertEqual(recorder.ends.count, 1)

        // Before it was started: the end is reported when it is.
        let early = ScriptedStream([.send([1])])
        early.cancel()
        let second = StreamRecorder()
        second.start(early)
        XCTAssertTrue(second.waitForEnd())
        second.settle()
        XCTAssertEqual(second.events, [.ended(.cancelled)])
    }

    func testAServerThatCannotBeReached() {
        let stream = ScriptedStream([.send([1])], opening: .ended(.refused("Connection refused")))
        let recorder = StreamRecorder()
        recorder.start(stream, react: keepReading(stream))
        XCTAssertTrue(recorder.waitForEnd())
        recorder.settle()
        XCTAssertEqual(recorder.events, [.ended(.refused("Connection refused"))])
    }

    func testBytesTheScriptDidNotExpectEndTheStream() {
        let stream = ScriptedStream([.expect(hex("01 02")), .send([9]), .end(.closedByPeer)])
        let recorder = StreamRecorder()
        recorder.start(stream) { [weak stream] event in
            if case .ready = event {
                stream?.receive(maximumLength: 10)
                // The first byte is right, so the script waits for the second.
                stream?.send(Data([1]))
                stream?.send(Data([3]))
            }
        }
        XCTAssertTrue(recorder.waitForEnd())
        recorder.settle()
        XCTAssertEqual(recorder.ends, [.failed("the script expected other bytes")])
        XCTAssertEqual(stream.mismatch, "expected 01 02, the client wrote 01 03")
        XCTAssertEqual(recorder.bytes, [])
    }

    func testAnExpectedWriteMayArriveInPieces() {
        let stream = ScriptedStream([.expect(hex("0a 0b 0c")), .send([7]), .end(.closedByPeer)])
        let recorder = StreamRecorder()
        recorder.start(stream) { [weak stream] event in
            switch event {
            case .ready:
                stream?.receive(maximumLength: 10)
                stream?.send(Data([0x0a]))
                stream?.send(Data([0x0b, 0x0c]))
            case .bytes:
                stream?.receive(maximumLength: 10)
            case .sent, .ended:
                break
            }
        }
        XCTAssertTrue(recorder.waitForEnd())
        XCTAssertEqual(recorder.bytes, [7])
        XCTAssertEqual(recorder.sent, 3)
        XCTAssertNil(stream.mismatch)
    }

    func testAnAnsweringHostTakesWhatItsMemoryKeeps() {
        // Two requests reach the host before it begins an update: the host
        // that merges answers them as a request for everything, the one that
        // keeps the latest answers the incremental one alone. A request that
        // comes while an update is on its way waits until all of it has
        // been delivered.
        let everything = hex("03 00 00 00 00 00 00 04 00 04"), changes = hex("03 01 00 00 00 00 00 04 00 04")
        for (memory, merged) in [(ScriptedStream.Memory.merges, true), (.keepsTheLatest, false)] {
            let stream = ScriptedStream([.answer(memory, skipping: 2) { number, all in
                number <= 2 ? [UInt8(number), all ? 1 : 0, 9] : nil
            }, .end(.closedByPeer)], chunking: .byteByByte)
            let recorder = StreamRecorder()
            recorder.start(stream)
            stream.send(Data([0xaa, 0xbb] + everything + changes))
            stream.receive(maximumLength: 10)
            recorder.settle()
            XCTAssertEqual(recorder.bytes, [1], "\(memory)")
            stream.send(Data(everything))
            recorder.settle()
            XCTAssertEqual(stream.answered, [merged], "\(memory)")
            // The last byte of the first update is out: the second begins.
            for _ in 0..<2 {
                stream.receive(maximumLength: 10)
                recorder.settle()
            }
            XCTAssertEqual(recorder.bytes, [1, merged ? 1 : 0, 9], "\(memory)")
            XCTAssertEqual(stream.answered, [merged, true], "\(memory)")
            for _ in 0..<3 {
                stream.receive(maximumLength: 10)
                recorder.settle()
            }
            XCTAssertEqual(recorder.bytes, [1, merged ? 1 : 0, 9, 2, 1, 9], "\(memory)")
            XCTAssertEqual(stream.answered, [merged, true], "\(memory)")
            // An answer of nil ends the step, and the script goes on.
            stream.send(Data(changes))
            stream.receive(maximumLength: 10)
            XCTAssertTrue(recorder.waitForEnd(), "\(memory)")
            XCTAssertEqual(stream.answered, [merged, true], "\(memory)")
            XCTAssertEqual(recorder.eventsOffQueue, 0, "\(memory)")
        }
    }

    func testAHostThatNeverTakesWhatIsWritten() {
        let stream = ScriptedStream([.quiet], acknowledgesSends: false)
        let recorder = StreamRecorder()
        recorder.start(stream)
        stream.send(Data([1, 2, 3]))
        recorder.settle()
        // The bytes are recorded, and no progress is ever reported.
        XCTAssertEqual(stream.written, [1, 2, 3])
        XCTAssertEqual(recorder.events, [.ready])
        stream.cancel()
        XCTAssertTrue(recorder.waitForEnd())
    }
}
