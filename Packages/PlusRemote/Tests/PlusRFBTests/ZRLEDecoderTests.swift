import RemoteCore
import XCTest
@testable import PlusRFB

/// ZRLE (docs/protocol/rfb.md, sections 7.5 to 7.7): one tile at a time
/// against the notes' seven tiles and eleven refusals, and whole rectangles
/// on the connection's one zlib stream, through the framer and the decoder,
/// against the notes' two rectangles and the reference decoder.
final class ZRLEDecoderTests: DecoderTestCase {
    private let white: UInt32 = 0xffff_ffff
    private let black: UInt32 = 0xff00_0000
    private let red: UInt32 = 0xffff_0000
    private let green: UInt32 = 0xff00_ff00
    private let blue: UInt32 = 0xff00_00ff
    private let zrle = RFBNumbers.Encoding.zrle

    private func picture(_ rows: [String]) -> [UInt32] {
        let table: [Character: UInt32] = ["W": white, "K": black, "R": red, "G": green, "B": blue, "g": 0xff80_8080]
        return rows.flatMap { row in row.compactMap { table[$0] } }
    }

    /// What one tile's bytes did: the bytes the tile took (nil: more are
    /// needed) and the pixels, or the fault.
    private struct TileResult {
        var taken: Int?
        var fault: PixelFault?
        var pixels: [UInt32]
        var untouched: Bool
    }

    /// Decodes `bytes` as one tile of this size onto a guarded canvas of
    /// exactly the tile.
    private func tile(_ bytes: [UInt8], _ width: Int, _ height: Int, format: RFBPixelFormat = .bits32,
                      file: StaticString = #filePath, line: UInt = #line) throws -> TileResult {
        let scratch = try XCTUnwrap(DecodeScratch(format: format), file: file, line: line)
        let guarded = try makeCanvas(width: width, height: height)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: width, height: height))
        var result = TileResult(taken: nil, fault: nil, pixels: [], untouched: false)
        // From an address that is not a multiple of anything.
        ([0x99] + bytes).withUnsafeBytes { all in
            do {
                result.taken = try ZRLETile.decode(UnsafeRawBufferPointer(rebasing: all[1...]), into: canvas,
                                                   scratch.layout, palette: scratch.palette)
            } catch let fault as PixelFault {
                result.fault = fault
            } catch {
                XCTFail("threw \(error)", file: file, line: line)
            }
        }
        guarded.framebuffer.endWriting()
        result.pixels = guarded.pixels()
        result.untouched = result.pixels == guarded.baseline
        return result
    }

    // MARK: The seven tiles of the notes (rfb.md 7.6)

    func testTheRawTile() throws {
        let made = try tile(hex("00  00 00 ff  00 ff 00  ff 00 00  ff ff ff"), 2, 2)
        XCTAssertEqual(made.taken, 13)
        XCTAssertEqual(made.pixels, picture(["RG", "BW"]))
    }

    func testTheRawTileInThreeMoreFormats() throws {
        var bigEndian = RFBPixelFormat.bits32
        bigEndian.bigEndian = true
        let tiles: [(RFBPixelFormat, String)] = [
            (.bits16, "00  00 f8  e0 07  1f 00  ff ff"),
            (.bits8, "00  e0 1c 03 ff"),
            (bigEndian, "00  ff 00 00  00 ff 00  00 00 ff  ff ff ff"),
        ]
        for (format, text) in tiles {
            let made = try tile(hex(text), 2, 2, format: format)
            XCTAssertEqual(made.taken, hex(text).count)
            XCTAssertEqual(made.pixels, picture(["RG", "BW"]), "\(format.bitsPerPixel) bits")
        }
    }

    func testTheSolidTile() throws {
        let made = try tile(hex("01  80 80 80"), 3, 2)
        XCTAssertEqual(made.taken, 4)
        XCTAssertEqual(made.pixels, picture(["ggg", "ggg"]))
    }

    func testThePackedPaletteOfTwo() throws {
        // One bit a pixel, one byte a row, four bits of padding each.
        let made = try tile(hex("02  00 00 00  00 00 ff  a0 50 f0 00 80"), 4, 5)
        XCTAssertEqual(made.taken, 12)
        XCTAssertEqual(made.pixels, picture(["RKRK", "KRKR", "RRRR", "KKKK", "RKKK"]))
    }

    func testThePackedPaletteOfThree() throws {
        // Two bits a pixel, two bytes a row, six bits of padding.
        let made = try tile(hex("03  ff ff ff  00 00 ff  ff 00 00  19 00  aa 40"), 5, 2)
        XCTAssertEqual(made.taken, 14)
        XCTAssertEqual(made.pixels, picture(["WRBRW", "BBBBR"]))
    }

    func testThePackedPaletteOfFive() throws {
        // Four bits a pixel, two bytes a row.
        let made = try tile(hex("05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  40 30  12 40"), 3, 2)
        XCTAssertEqual(made.taken, 20)
        XCTAssertEqual(made.pixels, picture(["BWG", "KRB"]))
    }

    func testThePlainRunLengthTile() throws {
        // White for 300 pixels, then blue for 20: the first run crosses
        // four row ends.
        let made = try tile(hex("80  ff ff ff  ff 2c  ff 00 00  13"), 64, 5)
        XCTAssertEqual(made.taken, 10)
        let whiteRow = String(repeating: "W", count: 64)
        XCTAssertEqual(made.pixels, picture([whiteRow, whiteRow, whiteRow, whiteRow,
                                             String(repeating: "W", count: 44) + String(repeating: "B", count: 20)]))
    }

    func testThePaletteRunLengthTile() throws {
        let made = try tile(hex("83  ff ff ff  00 00 00  00 ff 00  80 06  01  82 08  01"), 6, 3)
        XCTAssertEqual(made.taken, 16)
        XCTAssertEqual(made.pixels, picture(["WWWWWW", "WKGGGG", "GGGGGK"]))
    }

    // MARK: The same tiles in the three formats

    /// The colours of the notes' tiles as CPIXELs of each format: W white,
    /// K black, R red, G green, B blue, and g for the grey of the solid
    /// tile.
    private func cpixels(_ format: RFBPixelFormat) -> [Character: String] {
        switch format.bitsPerPixel {
        case 8: return ["W": "ff", "K": "00", "R": "e0", "G": "1c", "B": "03", "g": "92"]
        case 16: return ["W": "ff ff", "K": "00 00", "R": "00 f8", "G": "e0 07", "B": "1f 00", "g": "10 84"]
        default: return ["W": "ff ff ff", "K": "00 00 00", "R": "00 00 ff", "G": "00 ff 00", "B": "ff 00 00", "g": "80 80 80"]
        }
    }

    /// Tile bytes written with a letter where a CPIXEL stands.
    private func tileBytes(_ text: String, _ format: RFBPixelFormat) -> [UInt8] {
        let table = cpixels(format)
        return hex(text.map { table[$0] ?? String($0) }.joined())
    }

    /// One update with one ZRLE rectangle of one tile at 0,0, alone on a
    /// new stream of stored blocks.
    private func oneTile(_ bytes: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        let data = ZRLEStream(.stored).compress(bytes)
        return update([rectHeader(0, 0, width, height, zrle) + u32(UInt32(data.count)) + data])
    }

    private let sevenTiles: [(text: String, width: Int, height: Int, rows: [String])] = [
        ("00  R G B W", 2, 2, ["RG", "BW"]),
        ("01  g", 3, 2, ["ggg", "ggg"]),
        ("02  K R  a0 50 f0 00 80", 4, 5, ["RKRK", "KRKR", "RRRR", "KKKK", "RKKK"]),
        ("03  W R B  19 00  aa 40", 5, 2, ["WRBRW", "BBBBR"]),
        ("05  W K R G B  40 30  12 40", 3, 2, ["BWG", "KRB"]),
        ("80  W ff 2c  B 13", 64, 5, []),
        ("83  W K G  80 06  01  82 08  01", 6, 3, ["WWWWWW", "WKGGGG", "GGGGGK"]),
    ]

    func testTheSevenTilesInTheThreeFormatsAsRectangles() throws {
        // With letters for the colours, the notes' tiles are these bytes
        // in the 32-bit format.
        XCTAssertEqual(sevenTiles.map { tileBytes($0.text, .bits32) }, [
            hex("00  00 00 ff  00 ff 00  ff 00 00  ff ff ff"), hex("01  80 80 80"),
            hex("02  00 00 00  00 00 ff  a0 50 f0 00 80"), hex("03  ff ff ff  00 00 ff  ff 00 00  19 00  aa 40"),
            hex("05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  40 30  12 40"),
            hex("80  ff ff ff  ff 2c  ff 00 00  13"), hex("83  ff ff ff  00 00 00  00 ff 00  80 06  01  82 08  01"),
        ])
        for named in Self.clientFormats {
            for (text, width, height, rows) in sevenTiles {
                let run = try XCTUnwrap(assertDecodes(oneTile(tileBytes(text, named.format), width, height),
                                                      width: width, height: height, format: named.format, "\(named.name) \(text)"))
                // Red, green, blue, white and black are the same pixels in
                // every format; the grey is whatever the format rounds it
                // to, which the reference decoder has said above.
                if !rows.isEmpty, !text.contains("g") {
                    XCTAssertEqual(run.canvas.pixels(), picture(rows), "\(named.name) \(text)")
                }
            }
        }
    }

    func testTheElevenRefusalsInTheThreeFormatsAsRectangles() {
        // What each tile is refused for when it arrives as a rectangle's
        // data. The last two end before the tile does: as a rectangle's
        // whole data, that is data that ends inside a tile.
        let inside = RFBFailure.protocolError("ZRLE: the data ends inside the tile at 0,0 of its rectangle")
        let refusals: [(String, Int, Int, RFBFailure)] = [
            ("11 K", 2, 2, .protocolError("ZRLE: subencoding 17")),
            ("7f K", 2, 2, .protocolError("ZRLE: subencoding 127")),
            ("81 K", 2, 2, .protocolError("ZRLE: subencoding 129")),
            ("03  W R B  1b 00", 5, 1, .protocolError("ZRLE: palette index 3 in a palette of 3")),
            ("05  W K R G B  45 00", 3, 1, .protocolError("ZRLE: palette index 5 in a palette of 5")),
            ("83  W K G  83 11", 6, 3, .protocolError("ZRLE: palette index 3 in a palette of 3")),
            ("80  W  08", 4, 2, .protocolError("ZRLE: a run of 9 pixels where 8 are left in its tile")),
            ("83  W K G  80 12", 6, 3, .protocolError("ZRLE: a run of 19 pixels where 18 are left in its tile")),
            ("80  W  ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff", 4, 2,
             .protocolError("ZRLE: a run of 256 pixels where 8 are left in its tile")),
            ("03  W", 2, 2, inside),
            ("02  K R  a0 50 f0", 4, 5, inside),
        ]
        XCTAssertEqual(tileBytes(refusals[3].0, .bits32), hex("03  ff ff ff  00 00 ff  ff 00 00  1b 00"))
        XCTAssertEqual(tileBytes(refusals[7].0, .bits32), hex("83  ff ff ff  00 00 00  00 ff 00  80 12"))
        for named in Self.clientFormats {
            for (text, width, height, failure) in refusals {
                assertRefuses(oneTile(tileBytes(text, named.format), width, height), with: failure,
                              width: width, height: height, format: named.format, "\(named.name) \(text)")
            }
        }
    }

    // MARK: The eleven tiles a decoder must refuse (rfb.md 7.6)

    func testSubencodingsThatAreUnusedOrNotAllowed() throws {
        for (text, number) in [("11 00 00 00", 17), ("7f 00 00 00", 127), ("81 00 00 00", 129)] {
            let made = try tile(hex(text), 2, 2)
            XCTAssertEqual(made.fault, .zrleSubencoding(number))
            XCTAssertTrue(made.untouched)
        }
        // And every other one of them.
        for number in Array(17...127) + [129] {
            XCTAssertEqual(try tile([UInt8(number), 0, 0, 0], 2, 2).fault, .zrleSubencoding(number), "\(number)")
        }
    }

    func testAPackedIndexBeyondThePalette() throws {
        // The fourth pixel's index is 3 in a palette of 3.
        XCTAssertEqual(try tile(hex("03  ff ff ff  00 00 ff  ff 00 00  1b 00"), 5, 1).fault, .zrlePaletteIndex(index: 3, size: 3))
        // The second pixel's index is 5 in a palette of 5.
        XCTAssertEqual(try tile(hex("05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  45 00"), 3, 1).fault,
                       .zrlePaletteIndex(index: 5, size: 5))
    }

    func testARunWithAnIndexBeyondThePalette() throws {
        let made = try tile(hex("83  ff ff ff  00 00 00  00 ff 00  83 11"), 6, 3)
        XCTAssertEqual(made.fault, .zrlePaletteIndex(index: 3, size: 3))
        XCTAssertTrue(made.untouched)
    }

    func testAFaultIsFoundAsSoonAsTheBytesThatShowItAreThere() throws {
        // The tile is not whole yet: more runs would follow. The index
        // beyond the palette, and the run that is too long, are refused
        // all the same, and not taken for a tile that needs more bytes.
        XCTAssertEqual(try tile(hex("83  ff ff ff  00 00 00  00 ff 00  00  83"), 6, 3).fault, .zrlePaletteIndex(index: 3, size: 3))
        XCTAssertEqual(try tile(hex("83  ff ff ff  00 00 00  00 ff 00  00  7f"), 6, 3).fault, .zrlePaletteIndex(index: 127, size: 3))
        XCTAssertEqual(try tile(hex("80  ff ff ff  01  00 00 00  07"), 4, 2).fault, .zrleRun(length: 8, left: 6))
        XCTAssertEqual(try tile(hex("83  ff ff ff  00 00 00  00 ff 00  00  81 ff"), 6, 3).fault, .zrleRun(length: 256, left: 17))
    }

    func testNoTileAsksForMoreBytesThanTheLargestTileHolds() throws {
        // rfb.md 19, row 12: given as many bytes as the largest tile has,
        // the measuring always ends, in a length or in a refusal, whatever
        // the bytes are. That is what lets the decoder work in a buffer of
        // twice that size and never wait for a tile that will not end.
        var generator = SplitMix64(seed: 7_605)
        for round in 0..<400 {
            let cpixel = 1 + generator.below(4)
            let width = [1, 2, 7, 63, 64][generator.below(5)]
            let height = [1, 3, 64][generator.below(3)]
            let largest = ZRLETile.largestByteCount(cpixel: cpixel)
            var bytes = [UInt8](repeating: 0, count: largest)
            // A subencoding of every kind, and bytes that keep runs going:
            // mostly small, so that a tile is as long as it can be.
            bytes[0] = [0, 1, 2, 16, 128, 130, 255, UInt8(generator.below(256))][generator.below(8)]
            let style = generator.below(4)
            for index in 1..<largest {
                switch style {
                case 0: bytes[index] = 0
                case 1: bytes[index] = UInt8(generator.below(2) * 0x80)
                case 2: bytes[index] = UInt8(generator.below(256))
                default: bytes[index] = generator.below(50) == 0 ? 0xff : UInt8(generator.below(3))
                }
            }
            var scan = ZRLETile.Scan()
            var length: Int?
            var refused = false
            bytes.withUnsafeBytes { all in
                guard let first = all.baseAddress else { return }
                do {
                    length = try ZRLETile.measure(first, count: largest, width: width, height: height, cpixel: cpixel, resume: &scan)
                } catch {
                    refused = true
                }
            }
            XCTAssertTrue(refused || length != nil, "round \(round): subencoding \(bytes[0]), \(width)x\(height), cpixel \(cpixel)")
            if let length { XCTAssertLessThanOrEqual(length, largest, "round \(round)") }
        }
    }

    func testARunLongerThanTheTileHasPixelsLeft() throws {
        // A run of 9 in a tile of 8, and one of 19 in a tile of 18.
        let plain = try tile(hex("80  ff ff ff  08"), 4, 2)
        XCTAssertEqual(plain.fault, .zrleRun(length: 9, left: 8))
        XCTAssertTrue(plain.untouched)
        let palette = try tile(hex("83  ff ff ff  00 00 00  00 ff 00  80 12"), 6, 3)
        XCTAssertEqual(palette.fault, .zrleRun(length: 19, left: 18))
        XCTAssertTrue(palette.untouched)
        // A run that would only pass the end of what earlier runs left.
        XCTAssertEqual(try tile(hex("80  ff ff ff  04  00 00 00  03"), 4, 2).fault, .zrleRun(length: 4, left: 3))
    }

    func testARunLengthThatNeverEndsIsGivenUpAtOnce() throws {
        // `ff` for ever: the sum passes the tile's 8 pixels with the first
        // byte, and no more is read.
        let made = try tile(hex("80  ff ff ff") + [UInt8](repeating: 0xff, count: 5_000), 4, 2)
        XCTAssertEqual(made.fault, .zrleRun(length: 256, left: 8))
        // In the largest tile the sum of the bytes may reach 4,095: sixteen
        // of them and then a byte up to 15. One more is refused, at its
        // seventeenth byte.
        let most = try tile(hex("80  00 00 ff") + [UInt8](repeating: 0xff, count: 16) + [0x0f], 64, 64)
        XCTAssertEqual(most.taken, 21)
        XCTAssertNil(most.fault)
        let over = try tile(hex("80  00 00 ff") + [UInt8](repeating: 0xff, count: 16) + [0x10], 64, 64)
        XCTAssertEqual(over.fault, .zrleRun(length: 4_097, left: 4_096))
        let seventeen = try tile(hex("80  00 00 ff") + [UInt8](repeating: 0xff, count: 17), 64, 64)
        XCTAssertEqual(seventeen.fault, .zrleRun(length: 4_336, left: 4_096))
    }

    func testDataThatStopsInsideATileAsksForMore() throws {
        // Inside the palette, and inside the packed rows. Nothing is
        // drawn: a tile is drawn when all of it is there.
        for (text, width, height) in [("03  ff ff ff  00 00", 2, 2), ("02  00 00 00  00 00 ff  a0 50 f0", 4, 5)] {
            let made = try tile(hex(text), width, height)
            XCTAssertNil(made.taken)
            XCTAssertNil(made.fault)
            XCTAssertTrue(made.untouched)
        }
        // And every tile of the notes, cut after each of its bytes.
        let whole: [(String, Int, Int)] = [
            ("00  00 00 ff  00 ff 00  ff 00 00  ff ff ff", 2, 2), ("01  80 80 80", 3, 2),
            ("02  00 00 00  00 00 ff  a0 50 f0 00 80", 4, 5), ("03  ff ff ff  00 00 ff  ff 00 00  19 00  aa 40", 5, 2),
            ("80  ff ff ff  ff 2c  ff 00 00  13", 64, 5), ("83  ff ff ff  00 00 00  00 ff 00  80 06  01  82 08  01", 6, 3),
        ]
        for (text, width, height) in whole {
            let bytes = hex(text)
            for count in 0..<bytes.count {
                let made = try tile(Array(bytes[..<count]), width, height)
                XCTAssertNil(made.taken, "\(text) cut to \(count)")
                XCTAssertNil(made.fault, "\(text) cut to \(count)")
                XCTAssertTrue(made.untouched, "\(text) cut to \(count)")
            }
            // Bytes after the tile are the next tile's and are not taken.
            XCTAssertEqual(try tile(bytes + [0x11, 0x22], width, height).taken, bytes.count)
        }
    }

    // MARK: Run lengths (rfb.md 7.6)

    func testTheRunLengthsOfTheNotes() throws {
        let lengths: [(Int, String)] = [
            (1, "00"), (20, "13"), (255, "fe"), (256, "ff 00"), (300, "ff 2c"), (765, "ff ff fe"), (766, "ff ff ff 00"),
            (4_096, "ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff 0f"),
        ]
        for (length, text) in lengths {
            // Our encoder writes these bytes.
            XCTAssertEqual(TestEncoders.zrleRunLength(length), hex(text), "\(length)")
            // And the decoder reads them as that many pixels: a run of red
            // in a tile of 64 by 64, and black for what is left.
            var bytes = [0x80, 0x00, 0x00, 0xff] + hex(text)
            if length < 4_096 { bytes += [0x00, 0x00, 0x00] + TestEncoders.zrleRunLength(4_096 - length) }
            let made = try tile(bytes, 64, 64)
            XCTAssertEqual(made.taken, bytes.count, "\(length)")
            XCTAssertEqual(made.pixels, [UInt32](repeating: red, count: length) + [UInt32](repeating: black, count: 4_096 - length),
                           "\(length)")
        }
    }

    func testARunOfOneWrittenInTheLongForm() throws {
        // rfb.md 7.6: an index with its top bit set and the length byte
        // `00`. Not forbidden, and read like any other run.
        let made = try tile(hex("82  ff ff ff  00 00 ff  80 00  81 00  00  01"), 4, 1)
        XCTAssertEqual(made.taken, 13)
        XCTAssertEqual(made.pixels, picture(["WRWR"]))
    }

    func testPaddingBitsOfAPackedRowAreIgnored() throws {
        // 3 wide at 1 bit: five bits of padding, here all set. At 2 bits:
        // two of padding. At 4 bits: four.
        XCTAssertEqual(try tile(hex("02  00 00 00  00 00 ff  bf"), 3, 1).pixels, picture(["RKR"]))
        XCTAssertEqual(try tile(hex("03  ff ff ff  00 00 ff  ff 00 00  1b"), 3, 1).pixels, picture(["WRB"]))
        XCTAssertEqual(try tile(hex("05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  4f"), 1, 1).pixels, picture(["B"]))
    }

    // MARK: Every subencoding there is, also those no server was seen to send

    func testEveryPaletteSizeAndEveryKindOfTileEqualsTheReference() {
        // Packed palettes of 2 to 16, palette run-length with 2 to 127
        // colours (130 to 144 among them), plain run-length, raw and solid,
        // each as a rectangle of its own on one stream.
        var generator = SplitMix64(seed: 7_600)
        for named in Self.clientFormats {
            let stream = ZRLEStream(.deflate(level: 6))
            var rectangles: [Encoded] = []
            var kinds: [TestEncoders.ZRLEKind] = [.raw, .solid, .plainRuns]
            kinds += (2...16).map { .packed(colours: $0) }
            kinds += (2...127).map { .paletteRuns(colours: $0) }
            for (index, kind) in kinds.enumerated() {
                let width = 1 + generator.below(20)
                let height = 1 + generator.below(12)
                var image = TestImage.desktop(width: width, height: height, format: named.reference,
                                              colours: 1 + generator.below(4), using: &generator)
                if kind == .solid { image = TestImage(width: width, height: height, value: image.values[0]) }
                rectangles.append(TestEncoders.rectangle(
                    x: index % 9, y: index % 5, width: width, height: height, encoding: zrle,
                    TestEncoders.zrle(image, format: named.reference, on: stream, kind: kind,
                                      longRunsOfOne: index % 3 == 0, using: &generator)))
            }
            assertDecodes(TestEncoders.update(rectangles).bytes, width: 32, height: 20, format: named.format,
                          chunkings: [.whole, .seeded(5), .seeded(6)], named.name)
        }
    }

    // MARK: The largest tile (rfb.md 7.6; 19, row 12)

    func testTheLargestTileOfEachKindIsReadAndIsTheBound() throws {
        XCTAssertEqual([1, 2, 3, 4].map(ZRLETile.largestByteCount(cpixel:)), [8_320, 12_289, 16_385, 20_481])
        var generator = SplitMix64(seed: 7_601)
        for named in Self.allFormats {
            let size = named.reference.bytesPerCPixel
            let scratch = try XCTUnwrap(DecodeScratch(format: named.format))
            XCTAssertEqual(scratch.inflated.count, 2 * ZRLETile.largestByteCount(cpixel: size), named.name)
            // A plain run-length tile whose every run is one pixel, and a
            // palette run-length tile with 127 colours whose every pixel is
            // a run of one in the long form.
            var image = TestImage.noise(width: 64, height: 64, format: named.reference, using: &generator)
            for index in 1..<image.values.count where image.values[index] == image.values[index - 1] {
                image.values[index] ^= 1
            }
            let plain = TestEncoders.zrleTile(image, format: named.reference, kind: .plainRuns, using: &generator)
            XCTAssertEqual(plain.count, 1 + 4_096 * (size + 1), named.name)
            var few = TestImage(width: 64, height: 64, value: 0)
            for index in 0..<few.values.count { few.values[index] = index % 127 }
            let palette = TestEncoders.zrleTile(few, format: named.reference, kind: .paletteRuns(colours: 127),
                                                longRunsOfOne: true, using: &generator)
            XCTAssertEqual(palette.count, 1 + 127 * size + 2 * 4_096, named.name)
            XCTAssertEqual(max(plain.count, palette.count), ZRLETile.largestByteCount(cpixel: size), named.name)
            for bytes in [plain, palette] {
                XCTAssertEqual(try tile(bytes, 64, 64, format: named.format).taken, bytes.count, named.name)
            }
            // Both as rectangles of their own, through the buffer of twice
            // that size.
            let stream = ZRLEStream(.stored)
            let update = TestEncoders.update([
                TestEncoders.rectangle(x: 0, y: 0, width: 64, height: 64, encoding: zrle, TestEncoders.zrle(tiles: plain, on: stream)),
                TestEncoders.rectangle(x: 0, y: 0, width: 64, height: 64, encoding: zrle, TestEncoders.zrle(tiles: palette, on: stream)),
            ])
            assertDecodes(update.bytes, width: 64, height: 64, format: named.format, chunkings: [.whole, .seeded(7)], named.name)
        }
    }

    func testATileIsMeasuredOnceHoweverItsBytesTrickleIn() throws {
        // A run-length tile's length is in its runs. Looked at again with
        // more bytes, the measuring goes on where it stopped.
        var generator = SplitMix64(seed: 7_602)
        var image = TestImage(width: 64, height: 64, value: 0)
        for index in 0..<image.values.count { image.values[index] = (index / 3) % 100 }
        for kind in [TestEncoders.ZRLEKind.plainRuns, .paletteRuns(colours: 100)] {
            let bytes = TestEncoders.zrleTile(image, format: .bits32, kind: kind, using: &generator)
            var scan = ZRLETile.Scan()
            var earlier = ZRLETile.Scan()
            try bytes.withUnsafeBytes { all in
                let first = try XCTUnwrap(all.baseAddress)
                for count in 0..<bytes.count {
                    XCTAssertNil(try ZRLETile.measure(first, count: count, width: 64, height: 64, cpixel: 3, resume: &scan))
                    // It never goes back, and never counts past what is
                    // there.
                    XCTAssertGreaterThanOrEqual(scan.bytes, earlier.bytes)
                    XCTAssertGreaterThanOrEqual(scan.pixels, earlier.pixels)
                    XCTAssertLessThanOrEqual(scan.bytes, max(count, 0))
                    earlier = scan
                }
                XCTAssertEqual(try ZRLETile.measure(first, count: bytes.count, width: 64, height: 64, cpixel: 3, resume: &scan),
                               bytes.count)
                XCTAssertEqual(scan.pixels, 4_096)
                // From nothing it gives the same.
                var fresh = ZRLETile.Scan()
                XCTAssertEqual(try ZRLETile.measure(first, count: bytes.count + 9, width: 64, height: 64, cpixel: 3, resume: &fresh),
                               bytes.count)
            }
        }
    }

    // MARK: Two rectangles on one connection (rfb.md 7.7)

    /// Update A: 68 by 5 at 0,0, two tiles. Update B: 6 by 3 at 10,8.
    private let storedA = """
        00 00 00 01
        00 00 00 00 00 44 00 05 00 00 00 10
        00 00 00 22
        78 01
        00 16 00 e9 ff
        80 ff ff ff ff 2c ff 00 00 13
        02 00 00 00 00 00 ff a0 50 f0 00 80
        00 00 00 ff ff
        """
    private let storedB = """
        00 00 00 01
        00 0a 00 08 00 06 00 03 00 00 00 10
        00 00 00 1a
        00 10 00 ef ff
        83 ff ff ff 00 00 00 00 ff 00 80 06 01 82 08 01
        00 00 00 ff ff
        """
    private let deflatedA = "78 9c 6a f8 0f 04 3a ff 19 18 84 99 18 40 e0 ff 82 80 0f 0c 0d 00 00 00 00 ff ff"
    private let deflatedB = "6a 06 0a 82 79 0c 0d 6c 8c 4d 1c 8c 00 00 00 00 ff ff"

    /// What A and B leave in a framebuffer of 70 by 12 whose other pixels
    /// are `rest`.
    private func expectedAfterAAndB(_ rest: [UInt32]) -> [UInt32] {
        var pixels = rest
        let whiteRow = [UInt32](repeating: white, count: 64)
        let second = picture(["RKRK", "KRKR", "RRRR", "KKKK", "RKKK"])
        for y in 0..<5 {
            let first = y < 4 ? whiteRow : [UInt32](repeating: white, count: 44) + [UInt32](repeating: blue, count: 20)
            for x in 0..<64 { pixels[y * 70 + x] = first[x] }
            for x in 0..<4 { pixels[y * 70 + 64 + x] = second[y * 4 + x] }
        }
        let third = picture(["WWWWWW", "WKGGGG", "GGGGGK"])
        for y in 0..<3 {
            for x in 0..<6 { pixels[(8 + y) * 70 + 10 + x] = third[y * 6 + x] }
        }
        return pixels
    }

    func testTheTwoRectanglesAsStoredBlocks() throws {
        let a = hex(storedA), b = hex(storedB)
        XCTAssertEqual(a.count, 54)
        XCTAssertEqual(b.count, 46)
        let run = try XCTUnwrap(assertDecodes(a + b, width: 70, height: 12, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), expectedAfterAAndB(run.canvas.baseline))
        XCTAssertEqual(run.completed, [PixelRect(x: 0, y: 0, width: 68, height: 5), PixelRect(x: 10, y: 8, width: 6, height: 3)])
        XCTAssertEqual(run.updatesEnded, 2)
        // Our encoder's stored blocks are these bytes.
        let stream = ZRLEStream(.stored)
        XCTAssertEqual(stream.compress(hex("80 ff ff ff ff 2c ff 00 00 13  02 00 00 00 00 00 ff a0 50 f0 00 80")), Array(a[20...]))
        XCTAssertEqual(stream.compress(hex("83 ff ff ff 00 00 00 00 ff 00 80 06 01 82 08 01")), Array(b[20...]))
    }

    func testTheTwoRectanglesAsRealDeflateOutput() throws {
        let a = hex(deflatedA), b = hex(deflatedB)
        XCTAssertEqual(a.count, 27)
        XCTAssertEqual(b.count, 18)
        let stream = update([rectHeader(0, 0, 68, 5, zrle) + u32(27) + a]) + update([rectHeader(10, 8, 6, 3, zrle) + u32(18) + b])
        let run = try XCTUnwrap(assertDecodes(stream, width: 70, height: 12, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), expectedAfterAAndB(run.canvas.baseline))
        // Both in one update, as two rectangles of it.
        let together = update([rectHeader(0, 0, 68, 5, zrle) + u32(27) + a, rectHeader(10, 8, 6, 3, zrle) + u32(18) + b])
        let again = try XCTUnwrap(assertDecodes(together, width: 70, height: 12, format: .bits32))
        XCTAssertEqual(again.canvas.pixels(), expectedAfterAAndB(again.canvas.baseline))
    }

    // MARK: The four inputs to refuse (rfb.md 7.7)

    func testTheSecondRectangleAloneIsNotTheStartOfAStream() throws {
        // `00 10` is not a zlib header.
        let run = try XCTUnwrap(assertRefuses(hex(storedB), with: .protocolError("ZRLE: damaged zlib data"),
                                              width: 70, height: 12, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), run.canvas.baseline)
        assertRefuses(update([rectHeader(10, 8, 6, 3, zrle) + u32(18) + hex(deflatedB)]),
                      with: .protocolError("ZRLE: damaged zlib data"), width: 70, height: 12, format: .bits32)
    }

    func testDataThatEndsInsideATile() throws {
        // A with its compressed data cut 9 bytes short and its length
        // changed to match: the data ends inside tile 2.
        var a = hex(storedA)
        a.removeLast(9)
        a[19] = 0x19
        let run = try XCTUnwrap(assertRefuses(
            a, with: .protocolError("ZRLE: the data ends inside the tile at 64,0 of its rectangle"),
            width: 70, height: 12, format: .bits32))
        // Tile 1 was whole and is drawn; the rectangle never ended.
        XCTAssertEqual(run.canvas.pixel(0, 0), white)
        XCTAssertEqual(run.canvas.pixel(63, 4), blue)
        XCTAssertEqual(run.completed, [])
        // No data at all for a rectangle that has tiles.
        assertRefuses(update([rectHeader(0, 0, 4, 4, zrle) + u32(0)]),
                      with: .protocolError("ZRLE: the data ends inside the tile at 0,0 of its rectangle"),
                      width: 70, height: 12, format: .bits32)
    }

    func testDecompressedBytesLeftAfterTheLastTile() throws {
        // A with one more stored block, `00 04 00 fb ff 01 80 80 80`,
        // before the flush.
        var a = hex(storedA)
        a.insert(contentsOf: hex("00 04 00 fb ff 01 80 80 80"), at: a.count - 5)
        a[19] = 0x2b
        XCTAssertEqual(a.count, 63)
        assertRefuses(a, with: .protocolError("ZRLE: decompressed data is left after the last tile"),
                      width: 70, height: 12, format: .bits32)
    }

    func testAStreamThatEnds() throws {
        // One stored block marked final, then its checksum: zlib reports
        // the end of the stream. The connection has one stream, so nothing
        // after it could be decompressed: an error, though the tile itself
        // was good.
        let ending = hex("78 01 01 04 00 fb ff 01 80 80 80 03 08 01 82")
        let stream = update([rectHeader(1, 1, 3, 2, zrle) + u32(15) + ending])
        let run = try XCTUnwrap(assertRefuses(stream, with: .protocolError("ZRLE: the zlib stream ended"),
                                              width: 70, height: 12, format: .bits32))
        XCTAssertEqual(run.canvas.pixel(1, 1), 0xff80_8080)
        XCTAssertEqual(run.completed, [])
    }

    // MARK: Limits (rfb.md 7.7, 19 rows 11 to 13)

    func testALengthAboveItsLimitIsRefusedBeforeAnyByte() throws {
        // 2 * (1 + 4 * 4) + 1024 for a rectangle of 2 by 2 at 3 bytes a
        // CPIXEL.
        let stream = update([rectHeader(0, 0, 2, 2, zrle) + u32(1059)])
        let run = try XCTUnwrap(assertRefuses(stream, with: .protocolError("ZRLE, rectangle 0,0 2x2: length 1059 above 1058"),
                                              width: 4, height: 4, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), run.canvas.baseline)
    }

    func testDataBuiltToExpandWithoutEndCostsNoMemoryAndIsRefused() throws {
        // A quarter of a megabyte of zeros compresses to a few hundred
        // bytes, which a rectangle of 2 by 2 pixels may carry (rfb.md 19,
        // row 11: 1,058 bytes). The first 13 bytes are a raw tile of those
        // pixels; whatever follows is left after the last tile. It is never
        // decompressed past the buffer of two tiles.
        let bomb = ZRLEStream(.deflate(level: 9)).compress([UInt8](repeating: 0, count: 256 << 10))
        XCTAssertLessThanOrEqual(bomb.count, 1_058)
        let run = try XCTUnwrap(assertRefuses(
            update([rectHeader(0, 0, 2, 2, zrle) + u32(UInt32(bomb.count)) + bomb]),
            with: .protocolError("ZRLE: decompressed data is left after the last tile"), width: 2, height: 2, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), [black, black, black, black])
        // The same for a tile whose run length never ends: refused at its
        // first byte.
        var plain: [UInt8] = [0x80, 0, 0, 0]
        plain += [UInt8](repeating: 0xff, count: 256 << 10)
        let runs = ZRLEStream(.deflate(level: 9)).compress(plain)
        XCTAssertLessThanOrEqual(runs.count, 1_090)
        assertRefuses(update([rectHeader(0, 0, 4, 2, zrle) + u32(UInt32(runs.count)) + runs]),
                      with: .protocolError("ZRLE: a run of 256 pixels where 8 are left in its tile"),
                      width: 4, height: 2, format: .bits32)
    }

    func testDamageAfterABadTileIsReportedAsTheTileHoweverTheBytesAreCut() throws {
        // rfb.md 7.7, its last vector: a good tile, a tile with
        // subencoding 17, the flush, and then bytes that begin no block.
        // One call of zlib can write the tiles and report the damage at
        // once. What it wrote is looked at first, so the tile's fault is
        // what the client reports, in every cut of the bytes.
        let two = hex("78 01  00 08 00 f7 ff  01 80 80 80  11 00 00 00  00 00 00 ff ff  07 ff ff")
        XCTAssertEqual(two.count, 23)
        XCTAssertEqual(ZRLEStream(.stored).compress(hex("01 80 80 80  11 00 00 00")) + hex("07 ff ff"), two)
        let run = try XCTUnwrap(assertRefuses(update([rectHeader(0, 0, 128, 1, zrle) + u32(23) + two]),
                                              with: .protocolError("ZRLE: subencoding 17"), width: 128, height: 1, format: .bits32))
        // Tile 1 was drawn; tile 2 was not.
        XCTAssertEqual(Array(run.canvas.pixels()[..<64]), [UInt32](repeating: 0xff80_8080, count: 64))
        XCTAssertEqual(Array(run.canvas.pixels()[64...]), Array(run.canvas.baseline[64...]))
        // Without tile 2 the rectangle ends in the damage: the tile never
        // arrives.
        let one = hex("78 01  00 04 00 fb ff  01 80 80 80  00 00 00 ff ff  07 ff ff")
        XCTAssertEqual(one.count, 19)
        assertRefuses(update([rectHeader(0, 0, 128, 1, zrle) + u32(19) + one]),
                      with: .protocolError("ZRLE: damaged zlib data"), width: 128, height: 1, format: .bits32)
    }

    func testARectangleOfNoSizeStillFeedsItsBytesToTheStream() throws {
        // rfb.md 7.7: no tiles, and the n bytes still go through the
        // decompressor. Here they carry the zlib header and a flush; the
        // next rectangle begins in the middle of the stream and decodes.
        for (width, height) in [(0, 0), (0, 3), (3, 0)] {
            let stream = ZRLEStream(.stored)
            let nothing = stream.compress([])
            let pixel = stream.compress(hex("01 00 00 ff"))
            XCTAssertEqual(nothing, hex("78 01 00 00 00 ff ff"))
            let bytes = update([rectHeader(1, 1, width, height, zrle) + u32(UInt32(nothing.count)) + nothing,
                                rectHeader(0, 0, 1, 1, zrle) + u32(UInt32(pixel.count)) + pixel])
            let run = try XCTUnwrap(assertDecodes(bytes, width: 4, height: 4, format: .bits32))
            XCTAssertEqual(run.canvas.pixel(0, 0), red)
            XCTAssertEqual(run.completed.count, 2)
        }
        // With no bytes at all it is nothing.
        let run = try XCTUnwrap(assertDecodes(update([rectHeader(1, 1, 0, 0, zrle) + u32(0)]), width: 4, height: 4, format: .bits32))
        XCTAssertEqual(run.updatesEnded, 1)
        // And bytes that decompress to something are left over: there is
        // no tile to take them.
        let stream = ZRLEStream(.stored)
        let something = stream.compress(hex("01 00 00 ff"))
        assertRefuses(update([rectHeader(1, 1, 0, 0, zrle) + u32(UInt32(something.count)) + something]),
                      with: .protocolError("ZRLE: decompressed data is left after the last tile"), width: 4, height: 4, format: .bits32)
    }

    // MARK: Pictures from our own encoder

    func testPicturesInEveryFormatEqualTheReference() {
        var generator = SplitMix64(seed: 7_603)
        for named in Self.allFormats {
            for (index, mode) in [ZRLEStream.Mode.stored, .deflate(level: 6), .deflate(level: 1)].enumerated() {
                let stream = ZRLEStream(mode)
                var updates: [UInt8] = []
                for (width, height) in [(1, 1), (64, 64), (65, 1), (70, 66), (130, 5), (17, 129)] {
                    let image = TestImage.desktop(width: width, height: height, format: named.reference,
                                                  colours: 1 + generator.below(20), using: &generator)
                    updates += TestEncoders.update([
                        TestEncoders.rectangle(x: 3, y: 2, width: width, height: height, encoding: zrle,
                                               TestEncoders.zrle(image, format: named.reference, on: stream, using: &generator)),
                    ]).bytes
                }
                assertDecodes(updates, width: 140, height: 135, format: named.format,
                              chunkings: [.whole, .seeded(UInt64(index + 20))], "\(named.name) \(mode)")
            }
        }
    }

    func testAPictureOfNoiseByteByByte() {
        var generator = SplitMix64(seed: 7_604)
        for named in Self.clientFormats {
            let stream = ZRLEStream(.deflate(level: 6))
            let image = TestImage.noise(width: 70, height: 20, format: named.reference, using: &generator)
            let bytes = TestEncoders.update([
                TestEncoders.rectangle(x: 0, y: 0, width: 70, height: 20, encoding: zrle,
                                       TestEncoders.zrle(image, format: named.reference, on: stream, using: &generator)),
            ]).bytes
            assertDecodes(bytes, width: 70, height: 20, format: named.format, chunkings: [.byteByByte, .whole], named.name)
        }
    }

    func testEveryEncodingMixedInOneConnectionEqualsTheReference() {
        // Raw, CopyRect, Hextile and ZRLE rectangles that overlap in every
        // way, a few to an update, on one stream: the surface is that of
        // applying them in the order of the wire.
        for seed in 0..<40 {
            var generator = SplitMix64(seed: UInt64(7_700 + seed))
            let named = Self.clientFormats[seed % 3]
            let stream = ZRLEStream(seed % 2 == 0 ? .deflate(level: 6) : .stored)
            // Everything is painted first, so that a copy never reads a
            // pixel no decoder stored.
            let ground = TestImage.noise(width: 80, height: 70, format: named.reference, using: &generator)
            var bytes = TestEncoders.update([
                TestEncoders.rectangle(x: 0, y: 0, width: 80, height: 70, encoding: 0, TestEncoders.raw(ground, format: named.reference)),
            ]).bytes
            for _ in 0..<(1 + generator.below(4)) {
                var rectangles: [Encoded] = []
                for _ in 0..<(1 + generator.below(6)) {
                    let width = 1 + generator.below(80)
                    let height = 1 + generator.below(70)
                    let x = generator.below(80 - width + 1)
                    let y = generator.below(70 - height + 1)
                    let image = TestImage.desktop(width: width, height: height, format: named.reference,
                                                  colours: 1 + generator.below(6), using: &generator)
                    let data: Encoded
                    let encoding: Int32
                    switch generator.below(4) {
                    case 0:
                        (encoding, data) = (0, TestEncoders.raw(image, format: named.reference))
                    case 1:
                        (encoding, data) = (1, TestEncoders.copyRect(sourceX: generator.below(80 - width + 1),
                                                                     sourceY: generator.below(70 - height + 1)))
                    case 2:
                        (encoding, data) = (5, TestEncoders.hextile(image, format: named.reference, style: .mixed, using: &generator))
                    default:
                        (encoding, data) = (zrle, TestEncoders.zrle(image, format: named.reference, on: stream, using: &generator))
                    }
                    rectangles.append(TestEncoders.rectangle(x: x, y: y, width: width, height: height, encoding: encoding, data))
                }
                bytes += TestEncoders.update(rectangles).bytes
            }
            assertDecodes(bytes, width: 80, height: 70, format: named.format, chunkings: [.seeded(UInt64(seed)), .whole],
                          "seed \(seed), \(named.name)")
        }
    }

    // MARK: The decoder alone: it counts what it is given

    func testMoreOrFewerBytesThanTheFramerSaidAreFaultsOfTheClient() throws {
        let scratch = try XCTUnwrap(DecodeScratch(format: .bits32))
        let stream = try XCTUnwrap(Inflater(named: "ZRLE"))
        let guarded = try makeCanvas(width: 4, height: 4)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 1, height: 1))
        let data = ZRLEStream(.stored).compress(hex("01 10 20 30"))
        var decoder = ZRLEDecoder(width: 1, height: 1, compressed: data.count)
        func feed(_ bytes: [UInt8]) throws {
            try bytes.withUnsafeBytes { try decoder.feed($0, into: canvas, using: scratch, stream: stream) }
        }
        // An end before the last of the n bytes.
        try feed(Array(data.dropLast(2)))
        XCTAssertEqual(thrownFailure { try decoder.finish() }, .internalError)
        try feed(Array(data.suffix(2)))
        XCTAssertNil(thrownFailure { try decoder.finish() })
        // A byte beyond the n.
        XCTAssertEqual(thrownFailure { try feed([0]) }, .internalError)
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixel(0, 0), 0xff30_2010)
        guarded.assertUnchanged(outside: [PixelRect(x: 0, y: 0, width: 1, height: 1)])
    }
}
