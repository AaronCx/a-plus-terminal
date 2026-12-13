import XCTest
@testable import PlusRFB

/// `ByteFeed`, which gives a decoder its input in the pieces it needs
/// whatever the chunks were, and `DecodeScratch`, the memory it and the
/// colour tables live in.
final class ByteFeedTests: XCTestCase {
    private func scratch(_ format: RFBPixelFormat = .bits32) throws -> DecodeScratch {
        try XCTUnwrap(DecodeScratch(format: format))
    }

    /// Feeds `stream` in `pieces` and asks for units of the given sizes one
    /// after another, each in steps that grow: its first byte, half of it,
    /// all of it. Returns the units as they were handed out.
    private func units(of sizes: [Int], from stream: [UInt8], pieces: [Int], scratch: DecodeScratch) throws -> [[UInt8]] {
        var feed = ByteFeed(scratch)
        var units: [[UInt8]] = []
        var next = 0
        var offset = 0
        for piece in pieces {
            try Array(stream[offset..<offset + piece]).withUnsafeBytes { bytes in
                var input = bytes
                while next < sizes.count {
                    let size = sizes[next]
                    // First one byte, then half, then all: what was there
                    // stays there until it is taken.
                    guard let first = try feed.available(min(1, size), from: &input) else { break }
                    let head = size > 0 ? first.load(as: UInt8.self) : 0
                    guard try feed.available(size / 2, from: &input) != nil else { break }
                    guard let whole = try feed.available(size, from: &input) else { break }
                    let unit = Array(UnsafeRawBufferPointer(start: whole, count: size))
                    if size > 0 { XCTAssertEqual(unit[0], head) }
                    try feed.take(size, from: &input)
                    units.append(unit)
                    next += 1
                }
                XCTAssertTrue(input.isEmpty || next == sizes.count)
            }
            offset += piece
        }
        return units
    }

    func testUnitsComeOutWholeHoweverTheStreamIsCut() throws {
        let scratch = try scratch()
        var generator = SplitMix64(seed: 7_110)
        let sizes = [1, 4, 0, 12, 1_540, 3, 0, 700, 1, 1_025, 2]
        let stream = (0..<sizes.reduce(0, +)).map { _ in UInt8(generator.below(256)) }
        var expected: [[UInt8]] = []
        var offset = 0
        for size in sizes {
            expected.append(Array(stream[offset..<offset + size]))
            offset += size
        }
        // Whole, a byte at a time, and in seeded pieces.
        XCTAssertEqual(try units(of: sizes, from: stream, pieces: [stream.count], scratch: scratch), expected)
        XCTAssertEqual(try units(of: sizes, from: stream, pieces: [Int](repeating: 1, count: stream.count), scratch: scratch), expected)
        for seed in 1...30 {
            let pieces = StreamChunking.seeded(UInt64(seed)).sizes(for: stream.count)
            XCTAssertEqual(try units(of: sizes, from: stream, pieces: pieces, scratch: scratch), expected, "seed \(seed)")
        }
    }

    func testAUnitThatLiesInOneSliceIsNotCopied() throws {
        let scratch = try scratch()
        var feed = ByteFeed(scratch)
        let bytes: [UInt8] = [1, 2, 3, 4, 5, 6]
        try bytes.withUnsafeBytes { all in
            var input = all
            // Its address is the slice's own.
            XCTAssertEqual(try feed.available(4, from: &input), all.baseAddress)
            XCTAssertTrue(feed.isEmpty)
            XCTAssertEqual(input.count, 6)
            try feed.take(4, from: &input)
            XCTAssertEqual(input.count, 2)
            // Three more are wanted and two are there: they are kept, and
            // the slice is used up.
            XCTAssertNil(try feed.available(3, from: &input))
            XCTAssertFalse(feed.isEmpty)
            XCTAssertEqual(input.count, 0)
        }
        try [UInt8(7), 8].withUnsafeBytes { all in
            var input = all
            let unit = try XCTUnwrap(try feed.available(3, from: &input))
            XCTAssertEqual(Array(UnsafeRawBufferPointer(start: unit, count: 3)), [5, 6, 7])
            // Only the one byte that was missing was taken from the slice.
            XCTAssertEqual(input.count, 1)
            try feed.take(3, from: &input)
            XCTAssertTrue(feed.isEmpty)
            XCTAssertEqual(input.count, 1)
        }
    }

    func testAskingForMoreThanTheBufferHoldsIsAFaultOfTheClient() throws {
        let scratch = try scratch()
        var feed = ByteFeed(scratch)
        let bytes = [UInt8](repeating: 3, count: 4_000)
        try bytes.withUnsafeBytes { all in
            var input = all
            XCTAssertNotNil(try feed.available(DecodeScratch.unitCapacity, from: &input))
            XCTAssertEqual(thrownFailure { _ = try feed.available(DecodeScratch.unitCapacity + 1, from: &input) }, .internalError)
            XCTAssertEqual(thrownFailure { _ = try feed.available(-1, from: &input) }, .internalError)
            XCTAssertEqual(thrownFailure { _ = try feed.available(Int.max, from: &input) }, .internalError)
            // Taking what is not there, from the slice or from the buffer.
            XCTAssertEqual(thrownFailure { try feed.take(4_001, from: &input) }, .internalError)
            XCTAssertEqual(thrownFailure { try feed.take(-1, from: &input) }, .internalError)
            XCTAssertEqual(input.count, 4_000)
        }
        try [UInt8(1), 2].withUnsafeBytes { all in
            var input = all
            XCTAssertNil(try feed.available(5, from: &input))
            XCTAssertEqual(thrownFailure { try feed.take(5, from: &input) }, .internalError)
            XCTAssertEqual(thrownFailure { try feed.take(1, from: &input) }, .internalError)
        }
    }

    func testWithContiguousCallsItsBodyOnceTheBytesAreThere() throws {
        let scratch = try scratch()
        var feed = ByteFeed(scratch)
        var seen: [[UInt8]] = []
        for piece in [[UInt8(1), 2], [3], [4, 5, 6, 7, 8]] {
            try piece.withUnsafeBytes { all in
                var input = all
                while !input.isEmpty {
                    let done: Bool? = try feed.withContiguous(4, from: &input) { (unit: UnsafeRawPointer) throws(RFBFailure) in
                        seen.append(Array(UnsafeRawBufferPointer(start: unit, count: 4)))
                        return true
                    }
                    if done == nil { break }
                }
            }
        }
        XCTAssertEqual(seen, [[1, 2, 3, 4], [5, 6, 7, 8]])
        // A failure of the body is passed on, and the bytes are not taken.
        var again = ByteFeed(scratch)
        [UInt8(9), 9, 9, 9].withUnsafeBytes { all in
            var input = all
            XCTAssertEqual(thrownFailure {
                _ = try again.withContiguous(4, from: &input) { (_: UnsafeRawPointer) throws(RFBFailure) in throw RFBFailure.notReading }
            }, .notReading)
            XCTAssertEqual(input.count, 4)
        }
    }

    // MARK: The scratch memory

    func testTheUnitBufferHoldsTheLongestHextileTileOfAnyFormat() {
        // The buffer's size is a proven maximum: no mask and no count give
        // a longer tile, by the very functions framer and decoder take a
        // tile's length from.
        var longest = 0
        for format in [RFBPixelFormat.bits32, .bits16, .bits8] {
            for mask in UInt8.min...UInt8.max where HextileTile.isReadable(mask: mask) {
                let length = 1 + HextileTile.fixedLength(mask: mask, tileWidth: 16, tileHeight: 16, format: format)
                    + HextileTile.subrectLength(count: 255, mask: mask, format: format)
                longest = max(longest, length)
            }
        }
        XCTAssertEqual(longest, 1_540)
        XCTAssertEqual(DecodeScratch.unitCapacity, longest)
    }

    func testTheScratchMemoryIsMadeOnceAndCountsWhatItAsksFor() throws {
        // A table for 8 and for 16 bits, none for 32; for each the unit
        // buffer, the buffer ZRLE decompresses into and its palette.
        XCTAssertEqual(try scratch(.bits32).allocations, 3)
        XCTAssertEqual(try scratch(.bits16).allocations, 4)
        XCTAssertEqual(try scratch(.bits8).allocations, 4)
        XCTAssertEqual(try scratch(.bits32).inflated.count, 2 * 16_385)
        XCTAssertEqual(try scratch(.bits16).inflated.count, 2 * 12_289)
        XCTAssertEqual(try scratch(.bits8).inflated.count, 2 * 8_320)
        // A layout points into the scratch memory that made it, so that
        // memory is kept for as long as the layout is looked at.
        let sixteen = try scratch(.bits16)
        withExtendedLifetime(sixteen) {
            XCTAssertEqual(sixteen.format, .bits16)
            XCTAssertEqual(sixteen.unit.count, 1_540)
            XCTAssertEqual(sixteen.layout.bytesPerPixel, 2)
            XCTAssertEqual(sixteen.layout.cpixelBytes, 2)
            guard case .table16(let table) = sixteen.layout.kind else { return XCTFail("16 bits go through a table") }
            // rfb.md 4.4: `00 f8` is red. The index is the two bytes with
            // the first lowest.
            XCTAssertEqual(table[0xf800], 0xffff_0000)
            XCTAssertEqual(table[0xffff], 0xffff_ffff)
        }
        let eight = try scratch(.bits8)
        withExtendedLifetime(eight) {
            guard case .table8(let table) = eight.layout.kind else { return XCTFail("8 bits go through a table") }
            XCTAssertEqual(table[0xe0], 0xffff_0000)
            XCTAssertEqual(eight.layout.cpixelBytes, 1)
        }
        guard case .direct = try scratch(.bits32).layout.kind else { return XCTFail("our 32-bit format is the surface's own") }
        XCTAssertEqual(try scratch(.bits32).layout.cpixelBytes, 3)
        var swapped = RFBPixelFormat.bits32
        swapped.bigEndian = true
        guard case .computed = try scratch(swapped).layout.kind else { return XCTFail("another 32-bit format is computed") }
    }

    func testNoScratchMemoryForAFormatTheClientCannotDecode() {
        var mapped = RFBPixelFormat.bits8
        mapped.trueColour = false
        XCTAssertNil(DecodeScratch(format: mapped))
        var odd = RFBPixelFormat.bits32
        odd.bitsPerPixel = 24
        XCTAssertNil(DecodeScratch(format: odd))
        var wide = RFBPixelFormat.bits16
        wide.redShift = 12
        XCTAssertNil(DecodeScratch(format: wide))
        XCTAssertNil(PixelLayout(format: .bits16, table: nil))
        XCTAssertNil(PixelLayout(format: mapped, table: nil))
        XCTAssertNotNil(PixelLayout(format: .bits32, table: nil))
    }
}
