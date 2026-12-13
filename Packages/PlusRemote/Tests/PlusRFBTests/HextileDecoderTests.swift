import RemoteCore
import XCTest
@testable import PlusRFB

/// Hextile (docs/protocol/rfb.md, section 7.4), through the framer and the
/// decoder: the notes' worked example in the three formats, the six inputs
/// a decoder must survive, every mask, and pictures from our own encoder,
/// against the reference decoder.
final class HextileDecoderTests: DecoderTestCase {
    private let white: UInt32 = 0xffff_ffff
    private let black: UInt32 = 0xff00_0000
    private let red: UInt32 = 0xffff_0000
    private let green: UInt32 = 0xff00_ff00
    private let blue: UInt32 = 0xff00_00ff

    /// The five colours of the notes' examples as each format sends them
    /// (rfb.md 7.4): W white, K black, R red, G green, B blue.
    private func colours(_ format: RFBPixelFormat) -> [Character: String] {
        switch format.bitsPerPixel {
        case 8: return ["W": "ff", "K": "00", "R": "e0", "G": "1c", "B": "03"]
        case 16: return ["W": "ff ff", "K": "00 00", "R": "00 f8", "G": "e0 07", "B": "1f 00"]
        default: return ["W": "ff ff ff 00", "K": "00 00 00 00", "R": "00 00 ff 00", "G": "00 ff 00 00", "B": "ff 00 00 00"]
        }
    }

    /// Tile bytes written as the notes write them, with a letter where a
    /// PIXEL stands: `0e W K 01 10 10`.
    private func tiles(_ text: String, _ format: RFBPixelFormat) -> [UInt8] {
        let table = colours(format)
        return hex(text.map { table[$0] ?? String($0) }.joined())
    }

    /// One update with one Hextile rectangle at 0,0.
    private func rectangle(_ width: Int, _ height: Int, _ data: [UInt8]) -> [UInt8] {
        update([rectHeader(0, 0, width, height, 5) + data])
    }

    /// A picture written with the letters of the notes, a row a string,
    /// spaces ignored.
    private func picture(_ rows: [String]) -> [UInt32] {
        let table: [Character: UInt32] = ["W": white, "K": black, "R": red, "G": green, "B": blue]
        return rows.flatMap { row in row.compactMap { table[$0] } }
    }

    // MARK: The notes' example

    private let exampleTiles = """
        0e W K 01 10 10
        08 01 01 f0
        00
        18 02 R 30 01 G f1 00
        01 B B B B B B R R R G G G
        """

    func testTheWorkedExampleInTheThreeFormats() throws {
        // rfb.md 7.4: 70 wide and 2 high, five tiles in one row, the last
        // 6 wide.
        let expected = picture([
            "WKKWWWWWWWWWWWWW WWWWWWWWWWWWWWWW WWWWWWWWWWWWWWWW WWWRWWWWWWWWWWWW BBBBBB",
            "WWWWWWWWWWWWWWWW KKKKKKKKKKKKKKKK WWWWWWWWWWWWWWWW WWWRWWWWWWWWWWWG RRRGGG",
        ])
        XCTAssertEqual(expected.count, 140)
        for (format, length) in [(RFBPixelFormat.bits8, 48), (.bits16, 64), (.bits32, 96)] {
            let stream = rectangle(70, 2, tiles(exampleTiles, format))
            XCTAssertEqual(stream.count, length, "\(format.bitsPerPixel) bits")
            let run = try XCTUnwrap(assertDecodes(stream, width: 70, height: 2, format: format))
            XCTAssertEqual(run.canvas.pixels(), expected, "\(format.bitsPerPixel) bits")
            XCTAssertEqual(run.hextileViolations, 0)
            XCTAssertEqual(run.completed, [PixelRect(x: 0, y: 0, width: 70, height: 2)])
        }
    }

    func testTheExampleIsTheNotesBytes() {
        // The letters above stand for exactly what the notes print.
        XCTAssertEqual(rectangle(70, 2, tiles(exampleTiles, .bits8)), hex("""
            00 00 00 01
            00 00 00 00 00 46 00 02 00 00 00 05
            0e ff 00 01 10 10
            08 01 01 f0
            00
            18 02 e0 30 01 1c f1 00
            01 03 03 03 03 03 03 e0 e0 e0 1c 1c 1c
            """))
        XCTAssertEqual(rectangle(70, 2, tiles(exampleTiles, .bits32)), hex("""
            00 00 00 01 00 00 00 00 00 46 00 02 00 00 00 05
            0e ff ff ff 00 00 00 00 00 01 10 10
            08 01 01 f0
            00
            18 02 00 00 ff 00 30 01 00 ff 00 00 f1 00
            01 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00
               00 00 ff 00 00 00 ff 00 00 00 ff 00 00 ff 00 00 00 ff 00 00 00 ff 00 00
            """))
    }

    func testTheExampleSomewhereInALargerFramebuffer() throws {
        for named in Self.clientFormats {
            let stream = update([rectHeader(3, 2, 70, 2, 5) + tiles(exampleTiles, named.format)])
            assertDecodes(stream, width: 80, height: 6, format: named.format, named.name)
        }
    }

    // MARK: Inputs a decoder must survive (rfb.md 7.4)

    /// The first three break the rules on carried colours. Under the
    /// lenient reading they draw without the missing colour and count each
    /// fill that was left out.
    func testAFirstTileThatUsesABackgroundNobodyGave() throws {
        XCTAssertEqual(rectangle(32, 2, tiles("00 00", .bits8)),
                       hex("00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05 00 00"))
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertDecodes(rectangle(32, 2, tiles("00 00", named.format)),
                                                  width: 32, height: 2, format: named.format, named.name))
            // Two tiles, two fills left out, nothing drawn.
            XCTAssertEqual(run.hextileViolations, 2, named.name)
            XCTAssertEqual(run.canvas.pixels(), run.canvas.baseline, named.name)
            XCTAssertEqual(run.completed, [PixelRect(x: 0, y: 0, width: 32, height: 2)], named.name)
        }
    }

    func testABackgroundUsedRightAfterARawTile() throws {
        let rawTile = "01 " + String(repeating: "R G ", count: 16)
        // `01`, 32 pixel bytes, `00`.
        XCTAssertEqual(rectangle(32, 2, tiles(rawTile + "00", .bits8)).count, 16 + 1 + 32 + 1)
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertDecodes(rectangle(32, 2, tiles(rawTile + "00", named.format)),
                                                  width: 32, height: 2, format: named.format, named.name))
            XCTAssertEqual(run.hextileViolations, 1, named.name)
            // The raw tile is drawn; the second tile is as it was.
            let pixels = run.canvas.pixels()
            for y in 0..<2 {
                for x in 0..<16 { XCTAssertEqual(pixels[y * 32 + x], x % 2 == 0 ? red : green, named.name) }
                for x in 16..<32 { XCTAssertEqual(pixels[y * 32 + x], run.canvas.baseline[y * 32 + x], named.name) }
            }
        }
    }

    func testAForegroundUsedAfterColouredSubrectanglesWithNoneEverGiven() throws {
        XCTAssertEqual(rectangle(32, 2, tiles("1a W 01 R 00 00  08 01 00 00", .bits8)),
                       hex("00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05  1a ff 01 e0 00 00  08 01 00 00"))
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertDecodes(rectangle(32, 2, tiles("1a W 01 R 00 00  08 01 00 00", named.format)),
                                                  width: 32, height: 2, format: named.format, named.name))
            XCTAssertEqual(run.hextileViolations, 1, named.name)
            // White everywhere, one red pixel at the first tile's corner.
            // The second tile's subrectangle has no colour and is left out;
            // its background was carried rightly.
            var expected = [UInt32](repeating: white, count: 64)
            expected[0] = red
            XCTAssertEqual(run.canvas.pixels(), expected, named.name)
        }
    }

    /// The last three are errors under any reading.
    func testASubrectangleTallerThanItsTile() throws {
        XCTAssertEqual(rectangle(32, 2, tiles("0e W K 01 00 02  00", .bits8)),
                       hex("00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05  0e ff 00 01 00 02  00"))
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertRefuses(
                rectangle(32, 2, tiles("0e W K 01 00 02  00", named.format)),
                with: .protocolError("Hextile: subrectangle 0,0 1x3 outside its 16x2 tile"),
                width: 32, height: 2, format: named.format, named.name))
            XCTAssertEqual(run.completed, [], named.name)
            XCTAssertEqual(run.updatesEnded, 0, named.name)
        }
    }

    func testASubrectangleBesideANarrowLastTile() throws {
        XCTAssertEqual(rectangle(18, 2, tiles("02 W  0e W K 01 20 00", .bits8)),
                       hex("00 00 00 01 00 00 00 00 00 12 00 02 00 00 00 05  02 ff  0e ff 00 01 20 00"))
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertRefuses(
                rectangle(18, 2, tiles("02 W  0e W K 01 20 00", named.format)),
                with: .protocolError("Hextile: subrectangle 2,0 1x1 outside its 2x2 tile"),
                width: 18, height: 2, format: named.format, named.name))
            // The first tile was drawn before the failure; nothing reaches
            // past the rectangle, and the rectangle never ended.
            XCTAssertEqual(run.completed, [], named.name)
        }
    }

    func testTheDataStoppingInsideATile() throws {
        XCTAssertEqual(rectangle(32, 2, tiles("0e W K 02 00 00", .bits8)),
                       hex("00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05  0e ff 00 02 00 00"))
        for named in Self.clientFormats {
            for chunking in chunkings {
                let harness = try makeHarness(width: 32, height: 2, format: named.format)
                // Nothing fails: the tile's second subrectangle is awaited.
                // The link, seeing the stream end here, reports a
                // connection that ended in the middle of a message.
                XCTAssertNil(harness.play(rectangle(32, 2, tiles("0e W K 02 00 00", named.format)), chunking: chunking))
                XCTAssertFalse(harness.isBetweenMessages, named.name)
                XCTAssertEqual(harness.completed, [], named.name)
                XCTAssertEqual(harness.updatesEnded, 0, named.name)
                // A tile is drawn only when all of it is there.
                XCTAssertEqual(harness.canvas.pixels(), harness.canvas.baseline, named.name)
            }
        }
    }

    // MARK: Every mask

    func testEveryMaskTheTestContainerUsed() throws {
        // rfb.md 7.4: 0, 1, 2, 8, 10, 12, 14, 24 and 26, in an order a
        // server that follows the rules could send them.
        let data = """
            02 W
            00
            0e K R 01 00 11
            08 02 20 00 40 11
            0a B 01 00 f1
            0c G 01 50 31
            18 01 R 00 f0
            1a K 02 W 00 00 G f1 00
            01 \(String(repeating: "B R ", count: 16))
            """
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertDecodes(rectangle(144, 2, tiles(data, named.format)),
                                                  width: 144, height: 2, format: named.format, named.name))
            XCTAssertEqual(run.hextileViolations, 0, named.name)
        }
    }

    func testEveryMaskThereIs() {
        // All 32 masks without the raw bit are readable, in any order,
        // whatever the rules on carried colours say of them: each tile
        // gives what its mask asks for, a count of 1 and one subrectangle.
        var generator = SplitMix64(seed: 7_400)
        for named in Self.clientFormats {
            let pixel = { (generator: inout SplitMix64) -> [UInt8] in
                (0..<named.format.bytesPerPixel).map { _ in UInt8(generator.below(256)) }
            }
            var order = Array(UInt8(0)..<32)
            order.shuffle(using: &generator)
            var data: [UInt8] = []
            for mask in order {
                data.append(mask)
                if mask & 1 != 0 {
                    for _ in 0..<32 { data += pixel(&generator) }
                    continue
                }
                if mask & 2 != 0 { data += pixel(&generator) }
                if mask & 4 != 0 { data += pixel(&generator) }
                if mask & 8 != 0 {
                    data.append(1)
                    if mask & 16 != 0 { data += pixel(&generator) }
                    data += [UInt8(generator.below(15) << 4 | generator.below(2)), 0x00]
                }
            }
            assertDecodes(rectangle(512, 2, data), width: 512, height: 2, format: named.format, named.name)
        }
    }

    func testForegroundAndColouredSubrectanglesTogether() throws {
        // rfb.md 7.4: the foreground PIXEL is read, because its bit says it
        // is there, and each subrectangle uses its own colour. The
        // foreground it gave is still the last one given: the next tile
        // may use it.
        let data = "1e W G 01 R 00 00   08 01 10 00"
        for named in Self.clientFormats {
            let run = try XCTUnwrap(assertDecodes(rectangle(32, 1, tiles(data, named.format)),
                                                  width: 32, height: 1, format: named.format, named.name))
            var expected = [UInt32](repeating: white, count: 32)
            expected[0] = red
            expected[17] = green
            XCTAssertEqual(run.canvas.pixels(), expected, named.name)
            XCTAssertEqual(run.hextileViolations, 0, named.name)
        }
    }

    func testARawTileWithEveryOtherBitSetIsStillRaw() throws {
        // rfb.md 7.4: with the Raw bit set every other bit is to be
        // ignored, the bits above 16 too.
        for mask in ["01", "03", "1f", "ff", "21"] {
            let data = mask + " R G B W"
            let run = try XCTUnwrap(assertDecodes(rectangle(2, 2, tiles(data, .bits16)), width: 2, height: 2, format: .bits16))
            XCTAssertEqual(run.canvas.pixels(), [red, green, blue, white], mask)
        }
    }

    func testAMaskWithABitAbove16IsRefusedAndWhatCameBeforeItIsDrawn() throws {
        // rfb.md 19, row 9: the framer's check. The first tile is whole
        // and valid.
        let run = try XCTUnwrap(assertRefuses(
            rectangle(32, 1, tiles("02 R  20", .bits8)),
            with: .protocolError("Hextile: tile mask 32 at 16,0 of its rectangle"),
            width: 32, height: 1, format: .bits8))
        XCTAssertEqual(Array(run.canvas.pixels()[..<16]), [UInt32](repeating: red, count: 16))
        XCTAssertEqual(Array(run.canvas.pixels()[16...]), Array(run.canvas.baseline[16...]))
    }

    func testACountOfNoSubrectangles() throws {
        // rfb.md 7.4: harmless.
        let run = try XCTUnwrap(assertDecodes(rectangle(16, 16, tiles("0a B 00", .bits32)), width: 16, height: 16, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), [UInt32](repeating: blue, count: 256))
    }

    func testColoursCarryFromTileToTileAndAreForgottenAtTheRectanglesEnd() throws {
        // Three tiles: the second and third rely on the first's colours,
        // the third across a tile with no subrectangles. Then a second
        // rectangle whose first tile gives no background: nothing of the
        // first rectangle is remembered.
        let first = rectHeader(0, 0, 48, 1, 5) + tiles("0e W K 01 00 00  00  08 01 10 00", .bits8)
        let second = rectHeader(0, 1, 16, 1, 5) + tiles("00", .bits8)
        let run = try XCTUnwrap(assertDecodes(update([first, second]), width: 48, height: 2, format: .bits8))
        var expected = [UInt32](repeating: white, count: 48)
        expected[0] = black
        expected[33] = black
        XCTAssertEqual(Array(run.canvas.pixels()[..<48]), expected)
        XCTAssertEqual(Array(run.canvas.pixels()[48...]), Array(run.canvas.baseline[48...]))
        XCTAssertEqual(run.hextileViolations, 1)
    }

    func testSubrectanglesAtEveryEdgeOfATile() throws {
        // The four corners, a full row, a full column and the whole tile,
        // in a tile of 16 by 16 and in the last, 5 by 3.
        let whole = "0e W K 07 00 00  f0 00  0f 00  ff 00  00 f0  00 0f  00 ff"
        let narrow = "0e W K 05 00 00  40 00  02 00  42 00  00 42"
        for named in Self.clientFormats {
            assertDecodes(rectangle(16, 16, tiles(whole, named.format)), width: 16, height: 16, format: named.format,
                          named.name)
            assertDecodes(update([rectHeader(2, 1, 5, 3, 5) + tiles(narrow, named.format)]), width: 9, height: 5,
                          format: named.format, named.name)
        }
        // One past each edge of the 5 by 3 tile.
        for (bytes, what) in [("50 00", "5,0 1x1"), ("03 00", "0,3 1x1"), ("00 50", "0,0 6x1"), ("00 03", "0,0 1x4"), ("44 00", "4,4 1x1")] {
            assertRefuses(update([rectHeader(2, 1, 5, 3, 5) + tiles("0e W K 01 " + bytes, .bits8)]),
                          with: .protocolError("Hextile: subrectangle \(what) outside its 5x3 tile"),
                          width: 9, height: 5, format: .bits8, what)
        }
    }

    func testTheLongestTile() throws {
        // 255 subrectangles, each with a colour of its own, at 4 bytes a
        // pixel: 1,540 bytes, the most a tile can take and the whole of
        // the buffer a cut tile is put together in.
        var generator = SplitMix64(seed: 7_401)
        var data: [UInt8] = [0x1e, 1, 2, 3, 0, 4, 5, 6, 0, 255]
        for index in 0..<255 {
            data += [UInt8(generator.below(256)), UInt8(generator.below(256)), UInt8(generator.below(256)), 0x77]
            data += [UInt8((index % 16) << 4 | (index / 16)), 0x00]
        }
        XCTAssertEqual(data.count, DecodeScratch.unitCapacity)
        assertDecodes(rectangle(16, 16, data), width: 16, height: 16, format: .bits32)
    }

    // MARK: Pictures from our own encoder

    func testPicturesInEveryFormatAndStyleEqualTheReference() {
        var generator = SplitMix64(seed: 7_402)
        let styles: [TestEncoders.HextileStyle] = [.shortest, .raw, .coloured, .alwaysSpecified, .mixed]
        for named in Self.allFormats {
            for (index, size) in [(1, 1), (16, 16), (17, 1), (70, 2), (40, 33), (5, 50)].enumerated() {
                let style = styles[index % styles.count]
                let image = TestImage.desktop(width: size.0, height: size.1, format: named.reference,
                                              colours: 2 + generator.below(5), using: &generator)
                let data = TestEncoders.hextile(image, format: named.reference, style: style, using: &generator)
                let stream = TestEncoders.update([
                    TestEncoders.rectangle(x: 2, y: 1, width: size.0, height: size.1, encoding: 5, data),
                ]).bytes
                let run = assertDecodes(stream, width: size.0 + 3, height: size.1 + 2, format: named.format,
                                        chunkings: [.whole, .byteByByte, .seeded(UInt64(index))], "\(named.name) \(style)")
                XCTAssertEqual(run?.hextileViolations, 0, "\(named.name) \(style)")
            }
        }
    }

    func testAPictureOfNoiseAndOneOfFewColours() {
        var generator = SplitMix64(seed: 7_403)
        for named in Self.clientFormats {
            let noise = TestImage.noise(width: 37, height: 21, format: named.reference, using: &generator)
            let flat = TestImage.desktop(width: 37, height: 21, format: named.reference, colours: 2, using: &generator)
            for image in [noise, flat] {
                for style in [TestEncoders.HextileStyle.shortest, .coloured] {
                    let data = TestEncoders.hextile(image, format: named.reference, style: style, using: &generator)
                    assertDecodes(TestEncoders.update([
                        TestEncoders.rectangle(x: 0, y: 0, width: 37, height: 21, encoding: 5, data),
                    ]).bytes, width: 37, height: 21, format: named.format, chunkings: [.whole, .seeded(9)], named.name)
                }
            }
        }
    }

    func testARectangleOfNoSizeHasNoTiles() throws {
        for (width, height) in [(0, 0), (0, 3), (3, 0)] {
            let stream = update([rectHeader(1, 1, width, height, 5), rectHeader(0, 0, 1, 1, 5) + tiles("02 G", .bits8)])
            let run = try XCTUnwrap(assertDecodes(stream, width: 4, height: 4, format: .bits8))
            XCTAssertEqual(run.completed.count, 2)
            XCTAssertEqual(run.canvas.pixel(0, 0), green)
        }
    }

    // MARK: The decoder alone: it checks the count it consumed

    private struct Alone {
        var decoder: HextileDecoder
        let scratch: DecodeScratch
        let guarded: GuardedCanvas
        let canvas: PixelCanvas

        mutating func feed(_ bytes: [UInt8]) throws {
            try bytes.withUnsafeBytes { try decoder.feed($0, into: canvas, using: scratch) }
        }
    }

    private func alone(width: Int, height: Int, format: RFBPixelFormat = .bits8) throws -> Alone {
        let scratch = try XCTUnwrap(DecodeScratch(format: format))
        let guarded = try makeCanvas(width: width + 2, height: height + 2)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 1, y: 1, width: width, height: height))
        return Alone(decoder: HextileDecoder(width: width, height: height, scratch: scratch), scratch: scratch,
                     guarded: guarded, canvas: canvas)
    }

    func testItConsumesExactlyWhatTheLengthFunctionsSay() throws {
        // The same tiles the framer's test walks, here drawn: after each
        // whole tile the count is the sum of the shared functions' lengths.
        for named in Self.clientFormats {
            var one = try alone(width: 70, height: 2, format: named.format)
            let data = tiles(exampleTiles, named.format)
            try one.feed(data)
            XCTAssertEqual(one.decoder.consumed, data.count, named.name)
            XCTAssertNil(thrownFailure { try one.decoder.finish() }, named.name)
            one.guarded.framebuffer.endWriting()
            one.guarded.assertUnchanged(outside: [PixelRect(x: 1, y: 1, width: 70, height: 2)], named.name)
        }
    }

    func testAByteAfterTheLastTileIsAFaultOfTheClient() throws {
        var one = try alone(width: 16, height: 2)
        try one.feed(tiles("02 W", .bits8))
        XCTAssertNil(thrownFailure { try one.decoder.finish() })
        XCTAssertEqual(thrownFailure { try one.feed([0x00]) }, .internalError)
        one.guarded.framebuffer.endWriting()
    }

    func testAnEndBeforeTheLastTileIsAFaultOfTheClient() throws {
        // Between two tiles, and inside one.
        var one = try alone(width: 32, height: 2)
        XCTAssertEqual(thrownFailure { try one.decoder.finish() }, .internalError)
        try one.feed(tiles("02 W", .bits8))
        XCTAssertEqual(thrownFailure { try one.decoder.finish() }, .internalError)
        try one.feed(tiles("0e W", .bits8))
        XCTAssertEqual(thrownFailure { try one.decoder.finish() }, .internalError)
        try one.feed(tiles("K 00", .bits8))
        XCTAssertNil(thrownFailure { try one.decoder.finish() })
        one.guarded.framebuffer.endWriting()
    }

    func testAMaskTheFramerNeverPassesOnIsAFaultOfTheClient() throws {
        var one = try alone(width: 16, height: 2)
        XCTAssertEqual(thrownFailure { try one.feed([0x20]) }, .internalError)
        one.guarded.framebuffer.endWriting()
        XCTAssertEqual(one.guarded.pixels(), one.guarded.baseline)
    }

    func testADecoderForNoPixelsTakesNoByte() throws {
        var one = try alone(width: 0, height: 3)
        XCTAssertNil(thrownFailure { try one.decoder.finish() })
        XCTAssertEqual(thrownFailure { try one.feed([0x02, 0xff]) }, .internalError)
        one.guarded.framebuffer.endWriting()
    }
}
