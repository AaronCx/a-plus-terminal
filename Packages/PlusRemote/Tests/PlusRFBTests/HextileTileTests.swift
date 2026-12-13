import XCTest
@testable import PlusRFB

/// The lengths of a Hextile tile (docs/protocol/rfb.md, section 7.4): the
/// functions the framer and the decoder both walk a rectangle with.
final class HextileTileTests: XCTestCase {
    private let formats: [(RFBPixelFormat, Int)] = [(.bits32, 4), (.bits16, 2), (.bits8, 1)]

    /// The whole length of one tile, mask byte included, from the same
    /// calls the framer makes.
    private func length(mask: UInt8, count: Int = 0, width: Int = 16, height: Int = 16,
                        format: RFBPixelFormat) -> Int {
        1 + HextileTile.fixedLength(mask: mask, tileWidth: width, tileHeight: height, format: format)
            + HextileTile.subrectLength(count: count, mask: mask, format: format)
    }

    func testTheFiveTilesOfTheNotesExample() {
        // rfb.md 7.4: 70 by 2, so four tiles 16 wide and one 6 wide, 2 high.
        // (mask, subrectangles, tile width) and the bytes each tile takes at
        // 8, 16 and 32 bits.
        let tiles: [(mask: UInt8, count: Int, width: Int, bytes: [Int])] = [
            (0x0e, 1, 16, [6, 8, 12]),
            (0x08, 1, 16, [4, 4, 4]),
            (0x00, 0, 16, [1, 1, 1]),
            (0x18, 2, 16, [8, 10, 14]),
            (0x01, 0, 6, [13, 25, 49]),
        ]
        let byFormat: [RFBPixelFormat] = [.bits8, .bits16, .bits32]
        for (index, format) in byFormat.enumerated() {
            var total = 0
            for tile in tiles {
                let bytes = length(mask: tile.mask, count: tile.count, width: tile.width, height: 2, format: format)
                XCTAssertEqual(bytes, tile.bytes[index], "mask \(tile.mask) at \(format.bitsPerPixel) bits")
                total += bytes
            }
            // The update is 48, 64 and 96 bytes, of which 16 are headers.
            XCTAssertEqual(total + 16, [48, 64, 96][index])
        }
    }

    func testEveryFieldAMaskCanAskFor() {
        for (format, pixel) in formats {
            // Nothing: all background, carried.
            XCTAssertEqual(HextileTile.fixedLength(mask: 0, tileWidth: 16, tileHeight: 16, format: format), 0)
            // One PIXEL each for background and foreground.
            XCTAssertEqual(HextileTile.fixedLength(mask: 2, tileWidth: 16, tileHeight: 16, format: format), pixel)
            XCTAssertEqual(HextileTile.fixedLength(mask: 4, tileWidth: 16, tileHeight: 16, format: format), pixel)
            XCTAssertEqual(HextileTile.fixedLength(mask: 6, tileWidth: 16, tileHeight: 16, format: format), 2 * pixel)
            // The count of subrectangles is one byte, the last of the fixed
            // part.
            XCTAssertEqual(HextileTile.fixedLength(mask: 8, tileWidth: 16, tileHeight: 16, format: format), 1)
            XCTAssertEqual(HextileTile.fixedLength(mask: 14, tileWidth: 16, tileHeight: 16, format: format), 2 * pixel + 1)
            // SubrectsColoured adds nothing to the fixed part: it changes
            // the subrectangles.
            XCTAssertEqual(HextileTile.fixedLength(mask: 16, tileWidth: 16, tileHeight: 16, format: format), 0)
            XCTAssertEqual(HextileTile.fixedLength(mask: 24, tileWidth: 16, tileHeight: 16, format: format), 1)
            XCTAssertEqual(HextileTile.subrectLength(count: 3, mask: 8, format: format), 6)
            XCTAssertEqual(HextileTile.subrectLength(count: 3, mask: 24, format: format), 3 * (pixel + 2))
            // Both colour bits set: the foreground PIXEL is there, the bit
            // says so, and every subrectangle has its own as well.
            XCTAssertEqual(HextileTile.fixedLength(mask: 30, tileWidth: 16, tileHeight: 16, format: format), 2 * pixel + 1)
            XCTAssertEqual(HextileTile.subrectLength(count: 2, mask: 30, format: format), 2 * (pixel + 2))
            // No count, no subrectangles, whatever number is passed.
            XCTAssertEqual(HextileTile.subrectLength(count: 9, mask: 2, format: format), 0)
            XCTAssertEqual(HextileTile.subrectLength(count: 9, mask: 16, format: format), 0)
            XCTAssertEqual(HextileTile.subrectLength(count: 0, mask: 8, format: format), 0)
        }
    }

    func testARawTileIsItsPixelsAndIgnoresEveryOtherBit() {
        for (format, pixel) in formats {
            for mask in [UInt8(1), 3, 9, 0x1f, 0xff] {
                XCTAssertEqual(HextileTile.fixedLength(mask: mask, tileWidth: 16, tileHeight: 16, format: format), 256 * pixel)
                XCTAssertEqual(HextileTile.fixedLength(mask: mask, tileWidth: 6, tileHeight: 2, format: format), 12 * pixel)
                XCTAssertEqual(HextileTile.fixedLength(mask: mask, tileWidth: 1, tileHeight: 1, format: format), pixel)
                XCTAssertFalse(HextileTile.hasSubrectCount(mask: mask))
                XCTAssertEqual(HextileTile.subrectLength(count: 200, mask: mask, format: format), 0)
            }
        }
    }

    func testWhichMasksAreRead() {
        // rfb.md 19, row 9: no bit above 16 unless the raw bit is set.
        for mask in UInt8.min...UInt8.max {
            let raw = mask & 1 != 0
            XCTAssertEqual(HextileTile.isReadable(mask: mask), raw || mask < 32, "mask \(mask)")
            XCTAssertEqual(HextileTile.hasSubrectCount(mask: mask), !raw && mask & 8 != 0, "mask \(mask)")
        }
        // The masks one server was seen to use (rfb.md 7.4).
        for mask in [UInt8(0), 1, 2, 8, 10, 12, 14, 24, 26] {
            XCTAssertTrue(HextileTile.isReadable(mask: mask))
        }
    }

    func testNoTileIsLongerThanTheNotesSay() {
        // rfb.md 7.4, "Limits": at most 1 + 256 * B bytes when raw, and at
        // most 2 + 2 * B + 255 * (B + 2) otherwise. Over every mask, every
        // count and every tile size.
        for (format, pixel) in formats {
            var longestRaw = 0, longestOther = 0
            for mask in UInt8.min...UInt8.max where HextileTile.isReadable(mask: mask) {
                for count in [0, 1, 254, 255] {
                    for side in [1, 2, 15, 16] {
                        let bytes = length(mask: mask, count: count, width: side, height: side, format: format)
                        if mask & 1 != 0 {
                            longestRaw = max(longestRaw, bytes)
                        } else {
                            longestOther = max(longestOther, bytes)
                        }
                    }
                }
            }
            XCTAssertEqual(longestRaw, 1 + 256 * pixel)
            XCTAssertEqual(longestOther, 2 + 2 * pixel + 255 * (pixel + 2))
        }
        // 1,540 bytes at most, for every format.
        XCTAssertEqual(2 + 2 * 4 + 255 * 6, 1_540)
    }

    func testNumbersNoWireCanSayAreCutToTheirBounds() {
        // The count is one byte and a tile is at most 16 by 16. Whatever is
        // passed, the result is bounded and nothing traps.
        XCTAssertEqual(HextileTile.subrectLength(count: 256, mask: 8, format: .bits32), 255 * 2)
        XCTAssertEqual(HextileTile.subrectLength(count: Int.max, mask: 24, format: .bits32), 255 * 6)
        XCTAssertEqual(HextileTile.subrectLength(count: -1, mask: 24, format: .bits32), 0)
        XCTAssertEqual(HextileTile.fixedLength(mask: 1, tileWidth: 17, tileHeight: Int.max, format: .bits32), 1_024)
        XCTAssertEqual(HextileTile.fixedLength(mask: 1, tileWidth: -3, tileHeight: 16, format: .bits32), 0)
        // A format whose pixel has no size gives no pixel bytes.
        var odd = RFBPixelFormat.bits32
        odd.bitsPerPixel = 24
        XCTAssertEqual(HextileTile.fixedLength(mask: 1, tileWidth: 16, tileHeight: 16, format: odd), 0)
        XCTAssertEqual(HextileTile.fixedLength(mask: 14, tileWidth: 16, tileHeight: 16, format: odd), 1)
    }

    // MARK: The order and the sizes of a rectangle's tiles

    private func tiles(_ width: Int, _ height: Int) -> [[Int]] {
        var walk = HextileTile.Walk(width: width, height: height)
        var seen: [[Int]] = []
        while !walk.isDone, seen.count < 100_000 {
            seen.append([walk.x, walk.y, walk.tileWidth, walk.tileHeight])
            walk.advance()
        }
        return seen
    }

    func testTheWalkOfTheNotesExample() {
        // 70 by 2: five tiles in one row, the last 6 wide, all 2 high.
        XCTAssertEqual(tiles(70, 2), [[0, 0, 16, 2], [16, 0, 16, 2], [32, 0, 16, 2], [48, 0, 16, 2], [64, 0, 6, 2]])
        // 18 by 2: the last tile is 2 wide.
        XCTAssertEqual(tiles(18, 2), [[0, 0, 16, 2], [16, 0, 2, 2]])
    }

    func testTheWalkGoesRowByRowAndEndsNarrowerAndShorter() {
        XCTAssertEqual(tiles(33, 17), [
            [0, 0, 16, 16], [16, 0, 16, 16], [32, 0, 1, 16],
            [0, 16, 16, 1], [16, 16, 16, 1], [32, 16, 1, 1],
        ])
        XCTAssertEqual(tiles(16, 16), [[0, 0, 16, 16]])
        XCTAssertEqual(tiles(1, 1), [[0, 0, 1, 1]])
        XCTAssertEqual(tiles(32, 32).count, 4)
        XCTAssertEqual(tiles(1_920, 1_080).count, 120 * 68)
        // Every pixel of the rectangle is in exactly one tile.
        for (width, height) in [(70, 2), (33, 17), (100, 50), (16, 16), (15, 31)] {
            XCTAssertEqual(tiles(width, height).map { $0[2] * $0[3] }.reduce(0, +), width * height)
        }
    }

    func testARectangleOfNoSizeHasNoTiles() {
        for (width, height) in [(0, 0), (0, 16), (16, 0), (-1, 5), (5, -1)] {
            let walk = HextileTile.Walk(width: width, height: height)
            XCTAssertTrue(walk.isDone, "\(width)x\(height)")
            XCTAssertEqual(walk.tileWidth, 0)
            XCTAssertEqual(walk.tileHeight, 0)
            XCTAssertEqual(tiles(width, height), [])
        }
        // Past its end a walk stays where it is.
        var walk = HextileTile.Walk(width: 16, height: 16)
        walk.advance()
        XCTAssertTrue(walk.isDone)
        let end = walk
        walk.advance()
        XCTAssertEqual(walk, end)
        // The largest rectangle a header can say is walked without a trap,
        // and a size beyond that counts as it.
        XCTAssertEqual(HextileTile.Walk(width: Int.max, height: Int.max), HextileTile.Walk(width: 65_535, height: 65_535))
        XCTAssertEqual(tiles(65_535, 1).count, 4_096)
        XCTAssertEqual(tiles(65_535, 1).last, [65_520, 0, 15, 1])
    }
}
