import XCTest
@testable import PlusRFB

/// `Inflater`, one zlib stream at a fixed address, and `InflateBlock`, which
/// lets exactly the expected number of bytes out of it and no more
/// (docs/protocol/rfb.md, sections 7.7 and 9.10; 19, row 13).
final class InflaterTests: XCTestCase {
    /// What `data`, fed in pieces of `piece` bytes, does to a block that
    /// expects `expected` bytes: what came out, and the failure.
    private struct Outcome {
        var output: [UInt8] = []
        var failure: RFBFailure?
        /// The most bytes one call handed on.
        var largestPiece = 0
        /// Bytes of the data that had been fed when the block failed.
        var fedBeforeFailure = 0
    }

    private func block(_ data: [UInt8], expecting expected: Int, pieces piece: Int, streamMayEnd: Bool = false,
                       room: Int = 4_096, on inflater: Inflater) -> Outcome {
        var outcome = Outcome()
        let memory = UnsafeMutableRawBufferPointer.allocate(byteCount: room, alignment: 16)
        defer { memory.deallocate() }
        var block = InflateBlock(expected: expected, streamMayEnd: streamMayEnd, room: memory, named: "Test")
        do {
            var offset = 0
            while offset < data.count {
                let part = Array(data[offset..<min(data.count, offset + piece)])
                try part.withUnsafeBytes { bytes in
                    try block.feed(bytes, using: inflater) { (out: UnsafeRawBufferPointer) throws(RFBFailure) in
                        outcome.output += out
                        outcome.largestPiece = max(outcome.largestPiece, out.count)
                    }
                }
                offset += part.count
                outcome.fedBeforeFailure = offset
            }
            try block.finish()
        } catch let failure as RFBFailure {
            outcome.failure = failure
        } catch {
            XCTFail("threw \(error), which is not an RFBFailure")
        }
        XCTAssertEqual(block.produced, outcome.output.count)
        return outcome
    }

    private let chunkSizes = [1, 7, 1 << 20]

    private func bytes(_ count: Int, seed: UInt64) -> [UInt8] {
        var generator = SplitMix64(seed: seed)
        // Half noise, half runs: something a compressor has work with.
        return (0..<count).map { $0 % 64 < 32 ? UInt8(generator.below(256)) : UInt8($0 / 64 % 251) }
    }

    // MARK: InflateBlock (rfb.md 19, row 13)

    func testExactlyTheExpectedBytesComeOut() throws {
        for piece in chunkSizes {
            let plain = bytes(10_000, seed: 1)
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let outcome = block(ZRLEStream(.deflate(level: 6)).compress(plain), expecting: plain.count, pieces: piece, on: inflater)
            XCTAssertNil(outcome.failure, "pieces of \(piece)")
            XCTAssertEqual(outcome.output, plain, "pieces of \(piece)")
            // Output is handed on in pieces no larger than the room.
            XCTAssertLessThanOrEqual(outcome.largestPiece, 4_096)
            XCTAssertFalse(inflater.finished)
        }
    }

    func testOneByteTooManyIsRefusedAndNeverComesOut() throws {
        for piece in chunkSizes {
            let plain = bytes(5_001, seed: 2)
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let outcome = block(ZRLEStream(.deflate(level: 6)).compress(plain), expecting: 5_000, pieces: piece, on: inflater)
            XCTAssertEqual(outcome.failure, .protocolError("Test: its data decompresses to more than the 5000 bytes it must"),
                           "pieces of \(piece)")
            // What came out is the expected count and not a byte more.
            XCTAssertEqual(outcome.output, Array(plain[..<5_000]), "pieces of \(piece)")
        }
    }

    func testOneByteTooFewIsRefused() throws {
        for piece in chunkSizes {
            let plain = bytes(4_999, seed: 3)
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let outcome = block(ZRLEStream(.deflate(level: 6)).compress(plain), expecting: 5_000, pieces: piece, on: inflater)
            XCTAssertEqual(outcome.failure, .protocolError("Test: its data decompresses to 4999 bytes where 5000 are due"),
                           "pieces of \(piece)")
            XCTAssertEqual(outcome.output, plain, "pieces of \(piece)")
        }
    }

    func testABlockBuiltToExpandTo64MiBGivesItsExpectedBytesAndNoMore() throws {
        // 64 MiB of zeros compress to about 65 kB. A block that expects 100
        // bytes gets 100 and stops: the work is bounded by what was
        // expected and not by what the data claims.
        let bomb = ZRLEStream(.deflate(level: 9)).compress([UInt8](repeating: 0, count: 64 << 20))
        XCTAssertLessThan(bomb.count, 100_000)
        for piece in chunkSizes {
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let outcome = block(bomb, expecting: 100, pieces: piece, on: inflater)
            XCTAssertEqual(outcome.failure, .protocolError("Test: its data decompresses to more than the 100 bytes it must"),
                           "pieces of \(piece)")
            XCTAssertEqual(outcome.output, [UInt8](repeating: 0, count: 100), "pieces of \(piece)")
            // It is refused as soon as the 101st byte shows, within the
            // first piece that holds it.
            XCTAssertLessThanOrEqual(outcome.fedBeforeFailure, 128, "pieces of \(piece)")
        }
    }

    func testOnceTheExpectedBytesAreOutTheOnlyRoomIsOneSpillByte() throws {
        // Three bytes are expected and forty arrive. Three are handed on;
        // of the rest zlib is given room for one, which shows that there
        // is a rest, and no more of it is ever decompressed: the room
        // beyond what was offered still holds what it held.
        let plain = (0..<40).map { UInt8(0x10 + $0) }
        for piece in chunkSizes {
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
            defer { room.deallocate() }
            room.initializeMemory(as: UInt8.self, repeating: 0xee)
            var block = InflateBlock(expected: 3, streamMayEnd: false, room: room, named: "Test")
            var output: [UInt8] = []
            var failure: RFBFailure?
            let data = ZRLEStream(.stored).compress(plain)
            var offset = 0
            while offset < data.count, failure == nil {
                let part = Array(data[offset..<min(data.count, offset + piece)])
                part.withUnsafeBytes { bytes in
                    do throws(RFBFailure) {
                        try block.feed(bytes, using: inflater) { (out: UnsafeRawBufferPointer) throws(RFBFailure) in output += out }
                    } catch {
                        failure = error
                    }
                }
                offset += part.count
            }
            XCTAssertEqual(failure, .protocolError("Test: its data decompresses to more than the 3 bytes it must"), "pieces of \(piece)")
            XCTAssertEqual(output, [0x10, 0x11, 0x12], "pieces of \(piece)")
            // The fourth byte landed in the spill byte, which is the first
            // of the room; nothing was written past the three.
            XCTAssertEqual(room[0], 0x13, "pieces of \(piece)")
            XCTAssertEqual(Array(room[3...]), [UInt8](repeating: 0xee, count: 61), "pieces of \(piece)")
        }
    }

    func testNothingExpectedAndDataPresent() throws {
        for piece in chunkSizes {
            // Data that decompresses to something.
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let something = block(ZRLEStream(.deflate(level: 6)).compress([1, 2, 3]), expecting: 0, pieces: piece, on: inflater)
            XCTAssertEqual(something.failure, .protocolError("Test: its data decompresses to more than the 0 bytes it must"),
                           "pieces of \(piece)")
            XCTAssertEqual(something.output, [])
            // Data that decompresses to nothing, a header and a flush, is
            // what such a block must be.
            let empty = try XCTUnwrap(Inflater(named: "Test"))
            let nothing = block(ZRLEStream(.stored).compress([]), expecting: 0, pieces: piece, on: empty)
            XCTAssertNil(nothing.failure, "pieces of \(piece)")
            XCTAssertEqual(nothing.output, [])
        }
    }

    func testBlocksFollowEachOtherOnOneStream() throws {
        // Three blocks of one stream, as three rectangles are: each starts
        // in the middle of the stream, and each gets exactly its bytes,
        // also through a room of 5 bytes.
        for piece in chunkSizes {
            let server = ZRLEStream(.deflate(level: 6))
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            for (index, count) in [3_000, 1, 0, 70_000].enumerated() {
                let plain = bytes(count, seed: UInt64(10 + index))
                let outcome = block(server.compress(plain), expecting: count, pieces: piece, room: 5, on: inflater)
                XCTAssertNil(outcome.failure, "block \(index), pieces of \(piece)")
                XCTAssertEqual(outcome.output, plain, "block \(index), pieces of \(piece)")
                XCTAssertLessThanOrEqual(outcome.largestPiece, 5)
            }
        }
    }

    func testTheEndOfTheStream() throws {
        // rfb.md 7.7 and 9.10. Where the stream may not end, its end is an
        // error. Where it may, it must end exactly with the block: after
        // the expected bytes and with no input left.
        let plain = bytes(2_000, seed: 20)
        for piece in chunkSizes {
            let ending = ZRLEStream(.deflate(level: 6)).compress(plain, final: true)
            let strict = try XCTUnwrap(Inflater(named: "Test"))
            XCTAssertEqual(block(ending, expecting: 2_000, pieces: piece, on: strict).failure,
                           .protocolError("Test: the zlib stream ended"), "pieces of \(piece)")

            let lenient = try XCTUnwrap(Inflater(named: "Test"))
            let whole = block(ending, expecting: 2_000, pieces: piece, streamMayEnd: true, on: lenient)
            XCTAssertNil(whole.failure, "pieces of \(piece)")
            XCTAssertEqual(whole.output, plain)
            XCTAssertTrue(lenient.finished)
            // Data for a stream that has ended and was not reset.
            XCTAssertEqual(block([0x00], expecting: 0, pieces: piece, streamMayEnd: true, on: lenient).failure,
                           .protocolError("Test: data after the end of its zlib stream"), "pieces of \(piece)")
            // After a reset it is a new stream.
            XCTAssertNoThrow(try lenient.reset())
            XCTAssertFalse(lenient.finished)
            let again = block(ZRLEStream(.deflate(level: 6)).compress(plain), expecting: 2_000, pieces: piece, streamMayEnd: true, on: lenient)
            XCTAssertNil(again.failure, "pieces of \(piece)")
            XCTAssertEqual(again.output, plain)

            // An end before the expected bytes, and an end with input left.
            let early = try XCTUnwrap(Inflater(named: "Test"))
            XCTAssertEqual(block(ending, expecting: 2_001, pieces: piece, streamMayEnd: true, on: early).failure,
                           .protocolError("Test: the zlib stream ended"), "pieces of \(piece)")
            let trailing = try XCTUnwrap(Inflater(named: "Test"))
            XCTAssertEqual(block(ending + [0x00], expecting: 2_000, pieces: piece, streamMayEnd: true, on: trailing).failure,
                           .protocolError("Test: data after the end of its zlib stream"), "pieces of \(piece)")
        }
    }

    func testDamagedDataIsRefused() throws {
        for piece in chunkSizes {
            // Not a zlib header at all.
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            XCTAssertEqual(block([0x00, 0x10, 0x00, 0xef, 0xff], expecting: 16, pieces: piece, on: inflater).failure,
                           .protocolError("Test: damaged zlib data"), "pieces of \(piece)")
            // A header that asks for a dictionary nobody has.
            let dictionary = try XCTUnwrap(Inflater(named: "Test"))
            XCTAssertEqual(block([0x78, 0xbb, 0x00, 0x00, 0x00, 0x01], expecting: 16, pieces: piece, on: dictionary).failure,
                           .protocolError("Test: the zlib stream asks for a dictionary"), "pieces of \(piece)")
            // Good data and then damage: what came before the damage comes
            // out first, the same bytes however the data is cut.
            var data = ZRLEStream(.stored).compress([1, 2, 3, 4, 5])
            data += [0x07, 0xff]
            let later = try XCTUnwrap(Inflater(named: "Test"))
            let outcome = block(data, expecting: 9, pieces: piece, on: later)
            XCTAssertEqual(outcome.failure, .protocolError("Test: damaged zlib data"), "pieces of \(piece)")
            XCTAssertEqual(outcome.output, [1, 2, 3, 4, 5], "pieces of \(piece)")
        }
    }

    // MARK: Inflater

    func testACallNeedsRoomAndReportsWhatItUsedAndWrote() throws {
        let inflater = try XCTUnwrap(Inflater(named: "Test"))
        let data = ZRLEStream(.stored).compress([9, 8, 7, 6])
        let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 3, alignment: 1)
        defer { room.deallocate() }
        try data.withUnsafeBytes { input in
            // No room at all is a fault of the client: zlib takes no such
            // call.
            XCTAssertEqual(thrownFailure {
                _ = try inflater.inflate(input, into: UnsafeMutableRawBufferPointer(rebasing: room[..<0]))
            }, .internalError)
            // Three bytes of room: three bytes come out, and not all of
            // the input can have been used.
            let first = try inflater.inflate(input, into: room)
            XCTAssertEqual(first.written, 3)
            XCTAssertEqual(Array(room), [9, 8, 7])
            XCTAssertFalse(first.ended)
            XCTAssertLessThan(first.consumed, data.count)
            // The rest of the input: the fourth byte, and then nothing.
            let rest = UnsafeRawBufferPointer(rebasing: input[first.consumed...])
            let second = try inflater.inflate(rest, into: room)
            XCTAssertEqual(second.written, 1)
            XCTAssertEqual(room[0], 6)
            let third = try inflater.inflate(UnsafeRawBufferPointer(rebasing: rest[second.consumed...]), into: room)
            XCTAssertEqual(third.written, 0)
            // With no input and nothing waiting it does nothing, and that
            // is no error.
            let idle = try inflater.inflate(UnsafeRawBufferPointer(start: nil, count: 0), into: room)
            XCTAssertEqual(idle, Inflater.Step(consumed: 0, written: 0, ended: false))
        }
        XCTAssertFalse(inflater.finished)
    }

    func testACallThatWritesAndMeetsDamageHandsOverWhatItWroteFirst() throws {
        // rfb.md 7.7: the 23 bytes of its last vector. Given at once, one
        // call of zlib writes the stored block's 8 bytes and reports the
        // damage. The 8 bytes are handed over; the damage is thrown by the
        // next call, and by every call after it, without zlib being asked
        // again.
        let data = hex("78 01  00 08 00 f7 ff  01 80 80 80  11 00 00 00  00 00 00 ff ff  07 ff ff")
        let expected = hex("01 80 80 80 11 00 00 00")
        for size in [64, 3, 1] {
            let inflater = try XCTUnwrap(Inflater(named: "Test"))
            let room = UnsafeMutableRawBufferPointer.allocate(byteCount: size, alignment: 1)
            defer { room.deallocate() }
            var out: [UInt8] = []
            var failure: RFBFailure?
            var calls = 0
            data.withUnsafeBytes { all in
                var input = all
                while failure == nil, calls < 100 {
                    calls += 1
                    do throws(RFBFailure) {
                        let step = try inflater.inflate(input, into: room)
                        out += UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(room)[..<step.written])
                        input = UnsafeRawBufferPointer(rebasing: input[step.consumed...])
                    } catch {
                        failure = error
                    }
                }
                // Every later call ends the same way, with or without
                // input.
                XCTAssertEqual(thrownFailure { _ = try inflater.inflate(all, into: room) }, .protocolError("Test: damaged zlib data"))
                XCTAssertEqual(thrownFailure { _ = try inflater.inflate(UnsafeRawBufferPointer(start: nil, count: 0), into: room) },
                               .protocolError("Test: damaged zlib data"))
            }
            XCTAssertEqual(out, expected, "room of \(size)")
            XCTAssertEqual(failure, .protocolError("Test: damaged zlib data"), "room of \(size)")
            // With room to spare: one call for the 8 bytes, one for the
            // failure.
            if size == 64 { XCTAssertEqual(calls, 2) }
        }
    }

    func testAStreamThatHasEndedTakesNoFurtherCallUntilItIsReset() throws {
        // The end is reported by the call that met it. Every call after it
        // is refused, with input or without, and zlib is not asked: asked,
        // it would report the same end again as if it were news. (rfb.md
        // 7.7, its stream that ends.)
        let ending = hex("78 01 01 04 00 fb ff 01 80 80 80 03 08 01 82")
        let inflater = try XCTUnwrap(Inflater(named: "Test"))
        let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 1)
        defer { room.deallocate() }
        for _ in 0..<2 {
            let step = try ending.withUnsafeBytes { try inflater.inflate($0, into: room) }
            XCTAssertEqual(step, Inflater.Step(consumed: 15, written: 4, ended: true))
            XCTAssertEqual(Array(room[..<4]), hex("01 80 80 80"))
            XCTAssertTrue(inflater.finished)
            let refused = RFBFailure.protocolError("Test: data after the end of its zlib stream")
            XCTAssertEqual(thrownFailure {
                _ = try ending.withUnsafeBytes { try inflater.inflate($0, into: room) }
            }, refused)
            XCTAssertEqual(thrownFailure {
                _ = try inflater.inflate(UnsafeRawBufferPointer(start: nil, count: 0), into: room)
            }, refused)
            // After a reset it is a new stream, with a header of its own.
            try inflater.reset()
            XCTAssertFalse(inflater.finished)
        }
    }

    func testAResetAlsoForgetsDamage() throws {
        // rfb.md 9.4: the stream's state is thrown away, whatever it was.
        let inflater = try XCTUnwrap(Inflater(named: "Test"))
        XCTAssertEqual(block([0x00, 0x10], expecting: 4, pieces: 1, on: inflater).failure, .protocolError("Test: damaged zlib data"))
        try inflater.reset()
        let again = block(ZRLEStream(.stored).compress([1, 2, 3, 4]), expecting: 4, pieces: 1, on: inflater)
        XCTAssertNil(again.failure)
        XCTAssertEqual(again.output, [1, 2, 3, 4])
    }

    func testManyStreamsLiveSideBySide() throws {
        // Tight will have four and ZRLE has one: each keeps its own state
        // at its own address, whatever the others do.
        let servers = (0..<5).map { _ in ZRLEStream(.deflate(level: 6)) }
        let clients = try (0..<5).map { _ in try XCTUnwrap(Inflater(named: "Test")) }
        for round in 0..<4 {
            for index in [3, 0, 4, 1, 2] {
                let plain = bytes(500 + 97 * index + round, seed: UInt64(100 + 10 * round + index))
                let outcome = block(servers[index].compress(plain), expecting: plain.count, pieces: 13, on: clients[index])
                XCTAssertNil(outcome.failure, "stream \(index), round \(round)")
                XCTAssertEqual(outcome.output, plain, "stream \(index), round \(round)")
            }
        }
    }
}
