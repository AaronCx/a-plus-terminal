import XCTest

/// The reference decoder and the test encoders against the notes' own
/// vectors (docs/protocol/rfb.md, sections 4, 6, 7 and 8). The client's
/// decoders are compared with these two everywhere else, so what they say
/// is pinned here to the bytes and pictures the notes print, without the
/// client taking part.
final class ReferenceDecoderTests: XCTestCase {
    typealias Format = ReferenceDecoder.Format

    private let white: UInt32 = 0xffff_ffff
    private let black: UInt32 = 0xff00_0000
    private let red: UInt32 = 0xffff_0000
    private let green: UInt32 = 0xff00_ff00
    private let blue: UInt32 = 0xff00_00ff
    /// What a framebuffer holds before anything is decoded into it here.
    private let untouched: UInt32 = 0x4012_3456

    private func decode(_ stream: [UInt8], width: Int, height: Int, format: Format,
                        file: StaticString = #filePath, line: UInt = #line) -> ReferenceDecoder {
        var decoder = ReferenceDecoder(width: width, height: height, format: format,
                                       pixels: [UInt32](repeating: untouched, count: width * height))
        do {
            try decoder.decode(stream)
        } catch {
            XCTFail("refused: \(error)", file: file, line: line)
        }
        return decoder
    }

    private func refusal(_ stream: [UInt8], width: Int, height: Int, format: Format) -> String? {
        var decoder = ReferenceDecoder(width: width, height: height, format: format,
                                       pixels: [UInt32](repeating: untouched, count: width * height))
        do {
            try decoder.decode(stream)
            return nil
        } catch {
            return error.reason
        }
    }

    private func picture(_ rows: [String]) -> [UInt32] {
        let table: [Character: UInt32] = ["W": white, "K": black, "R": red, "G": green, "B": blue, ".": untouched,
                                          "g": 0xff80_8080]
        return rows.flatMap { row in row.compactMap { table[$0] } }
    }

    // MARK: Pixel formats (rfb.md 4.4, 7.5)

    func testTheThreeFormatsAndTheirPureColours() {
        XCTAssertEqual(Format.bits32.bytesPerPixel, 4)
        XCTAssertEqual(Format.bits16.bytesPerPixel, 2)
        XCTAssertEqual(Format.bits8.bytesPerPixel, 1)
        XCTAssertEqual([Format.bits32.redMax, Format.bits16.greenMax, Format.bits8.blueMax], [255, 63, 3])
        XCTAssertEqual([Format.bits32.redShift, Format.bits16.redShift, Format.bits8.redShift], [16, 11, 5])
        let vectors: [(Format, String)] = [
            (.bits32, "00 00 ff 00  00 ff 00 00  ff 00 00 00  ff ff ff 00"),
            (.bits16, "00 f8  e0 07  1f 00  ff ff"),
            (.bits8, "e0 1c 03 ff"),
        ]
        for (format, text) in vectors {
            let bytes = hex(text)
            let size = format.bytesPerPixel
            let words = (0..<4).map { format.word(ofValue: format.value(ofPixel: Array(bytes[($0 * size)..<(($0 + 1) * size)]))) }
            XCTAssertEqual(words, [red, green, blue, white], "\(format.bitsPerPixel) bits")
            // And back: the encoders' side.
            for index in 0..<4 {
                let pixel = Array(bytes[(index * size)..<((index + 1) * size)])
                XCTAssertEqual(format.pixel(ofValue: format.value(ofPixel: pixel)), pixel)
            }
        }
    }

    func testWideningRoundsAndKeepsBothEnds() {
        // rfb.md 4.4: `(c * 255 + max / 2) / max`. 5 bits: 1 is 8, 16 is
        // 132, 31 is 255.
        let format = Format.bits16
        func redOf(_ value: Int) -> UInt32 { (format.word(ofValue: value << 11) >> 16) & 0xff }
        XCTAssertEqual([0, 1, 16, 30, 31].map(redOf), [0, 8, 132, 247, 255])
        func greenOf(_ value: Int) -> UInt32 { (format.word(ofValue: value << 5) >> 8) & 0xff }
        XCTAssertEqual([0, 1, 32, 63].map(greenOf), [0, 4, 130, 255])
    }

    func testTheCompactPixelsLengthAndOrder() {
        // rfb.md 7.5, both tables.
        XCTAssertEqual(Format.bits32.bytesPerCPixel, 3)
        XCTAssertEqual(Format.bits16.bytesPerCPixel, 2)
        XCTAssertEqual(Format.bits8.bytesPerCPixel, 1)
        var deep = Format.bits32
        deep.depth = 32
        XCTAssertEqual(deep.bytesPerCPixel, 4)
        var spread = Format.bits32
        spread.redShift = 20
        spread.greenShift = 10
        spread.redMax = 1023
        spread.greenMax = 1023
        spread.blueMax = 1023
        XCTAssertEqual(spread.bytesPerCPixel, 4)
        var shallow = Format.bits32
        shallow.depth = 16
        shallow.redMax = 31
        shallow.greenMax = 63
        shallow.blueMax = 31
        shallow.redShift = 11
        shallow.greenShift = 5
        XCTAssertEqual(shallow.bytesPerCPixel, 3)
        // Blue, green, red for our own format.
        XCTAssertEqual(Format.bits32.word(ofValue: Format.bits32.value(ofCPixel: hex("00 00 ff"))), red)
        XCTAssertEqual(Format.bits32.cpixel(ofValue: 0x0012_3456), hex("56 34 12"))
        var bigEndian = Format.bits32
        bigEndian.bigEndian = true
        XCTAssertEqual(bigEndian.word(ofValue: bigEndian.value(ofCPixel: hex("ff 00 00"))), red)
        XCTAssertEqual(bigEndian.cpixel(ofValue: 0x0012_3456), hex("12 34 56"))
        var high = Format.bits32
        high.redShift = 24
        high.greenShift = 16
        high.blueShift = 8
        XCTAssertEqual(high.bytesPerCPixel, 3)
        XCTAssertEqual(high.word(ofValue: high.value(ofCPixel: hex("00 00 ff"))), red)
        XCTAssertEqual(high.cpixel(ofValue: 0x1234_5600), hex("56 34 12"))
        high.bigEndian = true
        XCTAssertEqual(high.word(ofValue: high.value(ofCPixel: hex("ff 00 00"))), red)
        XCTAssertEqual(high.cpixel(ofValue: 0x1234_5600), hex("12 34 56"))
    }

    // MARK: Raw and CopyRect (rfb.md 7.2, 7.3)

    func testTheRawExample() {
        let expected = picture(["......", "..RG..", "..BW..", "......"])
        let streams: [(Format, String)] = [
            (.bits32, "00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00  00 00 ff 00  00 ff 00 00  ff 00 00 00  ff ff ff 00"),
            (.bits16, "00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00  00 f8  e0 07  1f 00  ff ff"),
            (.bits8, "00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00  e0 1c 03 ff"),
        ]
        for (format, text) in streams {
            let decoder = decode(hex(text), width: 6, height: 4, format: format)
            XCTAssertEqual(decoder.pixels, expected, "\(format.bitsPerPixel) bits")
            XCTAssertEqual(decoder.rectangles, [[2, 1, 2, 2]])
            XCTAssertEqual(decoder.updates, 1)
            // Our Raw encoder writes the same bytes for the same picture.
            let values = [red, green, blue, white].map { word -> Int in
                let r = Int(word >> 16 & 0xff) * format.redMax / 255
                let g = Int(word >> 8 & 0xff) * format.greenMax / 255
                let b = Int(word & 0xff) * format.blueMax / 255
                return r << format.redShift | g << format.greenShift | b << format.blueShift
            }
            let data = TestEncoders.raw(TestImage(width: 2, height: 2, values: values), format: format)
            XCTAssertEqual(TestEncoders.update([TestEncoders.rectangle(x: 2, y: 1, width: 2, height: 2, encoding: 0, data)]).bytes,
                           hex(text), "\(format.bitsPerPixel) bits")
        }
    }

    func testTheCopyRectExample() {
        let paint = hex("00 00 00 01  00 00 00 00 00 04 00 02 00 00 00 00  e0 1c 03 ff  00 fc 03 e0")
        let copy = hex("00 00 00 01  00 01 00 00 00 03 00 01  00 00 00 01  00 00 00 00")
        let decoder = decode(paint + copy, width: 4, height: 2, format: .bits8)
        let yellow: UInt32 = 0xffff_ff00
        XCTAssertEqual(decoder.pixels, [red, red, green, blue, black, yellow, blue, red])
        // The encoder's bytes for the same copy.
        XCTAssertEqual(TestEncoders.update([
            TestEncoders.rectangle(x: 1, y: 0, width: 3, height: 1, encoding: 1, TestEncoders.copyRect(sourceX: 0, sourceY: 0)),
        ]).bytes, copy)
        XCTAssertNotNil(refusal(hex("00 00 00 01  00 01 00 00 00 03 00 01  00 00 00 01  00 02 00 00"), width: 4, height: 2, format: .bits8))
        XCTAssertNotNil(refusal(hex("00 00 00 01  00 02 00 00 00 03 00 01  00 00 00 01  00 00 00 00"), width: 4, height: 2, format: .bits8))
    }

    // MARK: Hextile (rfb.md 7.4)

    func testTheHextileExample() {
        let expected = picture([
            "WKKWWWWWWWWWWWWW WWWWWWWWWWWWWWWW WWWWWWWWWWWWWWWW WWWRWWWWWWWWWWWW BBBBBB",
            "WWWWWWWWWWWWWWWW KKKKKKKKKKKKKKKK WWWWWWWWWWWWWWWW WWWRWWWWWWWWWWWG RRRGGG",
        ])
        let eight = hex("""
            00 00 00 01
            00 00 00 00 00 46 00 02 00 00 00 05
            0e ff 00 01 10 10
            08 01 01 f0
            00
            18 02 e0 30 01 1c f1 00
            01 03 03 03 03 03 03 e0 e0 e0 1c 1c 1c
            """)
        let thirtyTwo = hex("""
            00 00 00 01 00 00 00 00 00 46 00 02 00 00 00 05
            0e ff ff ff 00 00 00 00 00 01 10 10
            08 01 01 f0
            00
            18 02 00 00 ff 00 30 01 00 ff 00 00 f1 00
            01 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00
               00 00 ff 00 00 00 ff 00 00 00 ff 00 00 ff 00 00 00 ff 00 00 00 ff 00 00
            """)
        XCTAssertEqual(eight.count, 48)
        XCTAssertEqual(thirtyTwo.count, 96)
        XCTAssertEqual(decode(eight, width: 70, height: 2, format: .bits8).pixels, expected)
        XCTAssertEqual(decode(thirtyTwo, width: 70, height: 2, format: .bits32).pixels, expected)
        XCTAssertEqual(decode(eight, width: 70, height: 2, format: .bits8).hextileViolations, 0)
    }

    func testTheSixInputsADecoderMustSurvive() {
        let head = hex("00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05")
        // The first three draw without the missing colour and count it.
        let first = decode(head + hex("00 00"), width: 32, height: 2, format: .bits8)
        XCTAssertEqual(first.hextileViolations, 2)
        XCTAssertEqual(first.pixels, [UInt32](repeating: untouched, count: 64))
        let second = decode(head + [0x01] + [UInt8](repeating: 0xe0, count: 32) + [0x00], width: 32, height: 2, format: .bits8)
        XCTAssertEqual(second.hextileViolations, 1)
        XCTAssertEqual(second.pixels, picture([String(repeating: "R", count: 16) + String(repeating: ".", count: 16),
                                               String(repeating: "R", count: 16) + String(repeating: ".", count: 16)]))
        let third = decode(head + hex("1a ff 01 e0 00 00  08 01 00 00"), width: 32, height: 2, format: .bits8)
        XCTAssertEqual(third.hextileViolations, 1)
        XCTAssertEqual(third.pixels, picture(["R" + String(repeating: "W", count: 31), String(repeating: "W", count: 32)]))
        // The last three are refused.
        XCTAssertEqual(refusal(head + hex("0e ff 00 01 00 02  00"), width: 32, height: 2, format: .bits8),
                       "Hextile subrectangle 0,0 1x3 outside its 16x2 tile")
        let narrow = hex("00 00 00 01 00 00 00 00 00 12 00 02 00 00 00 05")
        XCTAssertEqual(refusal(narrow + hex("02 ff  0e ff 00 01 20 00"), width: 18, height: 2, format: .bits8),
                       "Hextile subrectangle 2,0 1x1 outside its 2x2 tile")
        XCTAssertEqual(refusal(head + hex("0e ff 00 02 00 00"), width: 32, height: 2, format: .bits8),
                       "the stream ends inside a message")
        // And a mask with a bit above 16.
        XCTAssertEqual(refusal(head + hex("20 00"), width: 32, height: 2, format: .bits8), "Hextile mask 32")
    }

    func testEveryStyleOfOurHextileEncoderGivesBackItsPicture() {
        var generator = SplitMix64(seed: 7_450)
        for format in [Format.bits32, .bits16, .bits8] {
            for style in [TestEncoders.HextileStyle.shortest, .raw, .coloured, .alwaysSpecified, .mixed] {
                for (width, height) in [(1, 1), (16, 16), (33, 18), (70, 2)] {
                    let image = TestImage.desktop(width: width, height: height, format: format, colours: 4, using: &generator)
                    let data = TestEncoders.hextile(image, format: format, style: style, using: &generator)
                    let stream = TestEncoders.update([
                        TestEncoders.rectangle(x: 0, y: 0, width: width, height: height, encoding: 5, data),
                    ])
                    let decoder = decode(stream.bytes, width: width, height: height, format: format)
                    XCTAssertEqual(decoder.pixels, image.values.map(format.word(ofValue:)), "\(format.bitsPerPixel) bits, \(style)")
                    // A server that follows the rules leaves no fill out.
                    XCTAssertEqual(decoder.hextileViolations, 0, "\(style)")
                    // The fields it reports are where it says: every mask
                    // it wrote is one a client reads, and every count is
                    // followed by that many subrectangles, which the
                    // decoder's success has shown.
                    for field in stream.fields where field.kind == .hextileMask {
                        XCTAssertLessThan(stream.bytes[field.offset], 32)
                    }
                    XCTAssertFalse(stream.fields.isEmpty)
                    if style == .raw {
                        XCTAssertTrue(stream.fields.allSatisfy { $0.kind == .hextileMask && stream.bytes[$0.offset] == 1 })
                    }
                }
            }
        }
    }

    // MARK: ZRLE (rfb.md 7.6, 7.7)

    /// One ZRLE rectangle of one tile at 0,0, alone on a new stream of
    /// stored blocks.
    private func oneTile(_ text: String, _ width: Int, _ height: Int) -> [UInt8] {
        let data = ZRLEStream(.stored).compress(hex(text))
        return update([rectHeader(0, 0, width, height, 16) + u32(UInt32(data.count)) + data])
    }

    func testTheSevenZRLETiles() {
        let whiteRow = String(repeating: "W", count: 64)
        let tiles: [(String, Int, Int, [String])] = [
            ("00  00 00 ff  00 ff 00  ff 00 00  ff ff ff", 2, 2, ["RG", "BW"]),
            ("01  80 80 80", 3, 2, ["ggg", "ggg"]),
            ("02  00 00 00  00 00 ff  a0 50 f0 00 80", 4, 5, ["RKRK", "KRKR", "RRRR", "KKKK", "RKKK"]),
            ("03  ff ff ff  00 00 ff  ff 00 00  19 00  aa 40", 5, 2, ["WRBRW", "BBBBR"]),
            ("05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  40 30  12 40", 3, 2, ["BWG", "KRB"]),
            ("80  ff ff ff  ff 2c  ff 00 00  13", 64, 5,
             [whiteRow, whiteRow, whiteRow, whiteRow, String(repeating: "W", count: 44) + String(repeating: "B", count: 20)]),
            ("83  ff ff ff  00 00 00  00 ff 00  80 06  01  82 08  01", 6, 3, ["WWWWWW", "WKGGGG", "GGGGGK"]),
        ]
        for (text, width, height, rows) in tiles {
            XCTAssertEqual(decode(oneTile(text, width, height), width: width, height: height, format: .bits32).pixels,
                           picture(rows), text)
        }
        // The raw tile in three more formats.
        var bigEndian = Format.bits32
        bigEndian.bigEndian = true
        for (format, text) in [(Format.bits16, "00  00 f8  e0 07  1f 00  ff ff"), (.bits8, "00  e0 1c 03 ff"),
                               (bigEndian, "00  ff 00 00  00 ff 00  00 00 ff  ff ff ff")] {
            XCTAssertEqual(decode(oneTile(text, 2, 2), width: 2, height: 2, format: format).pixels, picture(["RG", "BW"]), text)
        }
    }

    func testTheElevenZRLETilesToRefuse() {
        let tiles: [(String, Int, Int)] = [
            ("11 00 00 00", 2, 2), ("7f 00 00 00", 2, 2), ("81 00 00 00", 2, 2),
            ("03  ff ff ff  00 00 ff  ff 00 00  1b 00", 5, 1),
            ("05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  45 00", 3, 1),
            ("83  ff ff ff  00 00 00  00 ff 00  83 11", 6, 3),
            ("80  ff ff ff  08", 4, 2),
            ("83  ff ff ff  00 00 00  00 ff 00  80 12", 6, 3),
            ("80  ff ff ff  ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff", 4, 2),
            ("03  ff ff ff  00 00", 2, 2),
            ("02  00 00 00  00 00 ff  a0 50 f0", 4, 5),
        ]
        for (text, width, height) in tiles {
            XCTAssertNotNil(refusal(oneTile(text, width, height), width: width, height: height, format: .bits32), text)
        }
    }

    func testTheTwoZRLERectanglesOnOneStream() {
        let storedA = hex("""
            00 00 00 01  00 00 00 00 00 44 00 05 00 00 00 10  00 00 00 22
            78 01  00 16 00 e9 ff
            80 ff ff ff ff 2c ff 00 00 13  02 00 00 00 00 00 ff a0 50 f0 00 80
            00 00 00 ff ff
            """)
        let storedB = hex("""
            00 00 00 01  00 0a 00 08 00 06 00 03 00 00 00 10  00 00 00 1a
            00 10 00 ef ff  83 ff ff ff 00 00 00 00 ff 00 80 06 01 82 08 01  00 00 00 ff ff
            """)
        let deflatedA = hex("78 9c 6a f8 0f 04 3a ff 19 18 84 99 18 40 e0 ff 82 80 0f 0c 0d 00 00 00 00 ff ff")
        let deflatedB = hex("6a 06 0a 82 79 0c 0d 6c 8c 4d 1c 8c 00 00 00 00 ff ff")
        var rows: [String] = []
        for tail in ["RKRK", "KRKR", "RRRR", "KKKK"] { rows.append(String(repeating: "W", count: 64) + tail + "..") }
        rows.append(String(repeating: "W", count: 44) + String(repeating: "B", count: 20) + "RKKK..")
        for _ in 5..<8 { rows.append(String(repeating: ".", count: 70)) }
        for middle in ["WWWWWW", "WKGGGG", "GGGGGK"] {
            rows.append(String(repeating: ".", count: 10) + middle + String(repeating: ".", count: 54))
        }
        rows.append(String(repeating: ".", count: 70))
        let expected = picture(rows)
        XCTAssertEqual(expected.count, 70 * 12)
        XCTAssertEqual(decode(storedA + storedB, width: 70, height: 12, format: .bits32).pixels, expected)
        let real = update([rectHeader(0, 0, 68, 5, 16) + u32(27) + deflatedA]) + update([rectHeader(10, 8, 6, 3, 16) + u32(18) + deflatedB])
        XCTAssertEqual(decode(real, width: 70, height: 12, format: .bits32).pixels, expected)
        // Our encoder's stored blocks are the notes' bytes. (What the
        // system's compressor writes for the same tiles is its own
        // business, and may differ from one system to the next: only what
        // it decompresses to is tested, everywhere.)
        let server = ZRLEStream(.stored)
        XCTAssertEqual(server.compress(hex("80 ff ff ff ff 2c ff 00 00 13  02 00 00 00 00 00 ff a0 50 f0 00 80")), Array(storedA[20...]))
        XCTAssertEqual(server.compress(hex("83 ff ff ff 00 00 00 00 ff 00 80 06 01 82 08 01")), Array(storedB[20...]))

        // The inputs to refuse: B alone; A cut 9 bytes short; A with four
        // bytes more before its flush; a stream that ends; and the two with
        // damage after a tile.
        XCTAssertNotNil(refusal(storedB, width: 70, height: 12, format: .bits32))
        var short = storedA
        short.removeLast(9)
        short[19] = 0x19
        XCTAssertNotNil(refusal(short, width: 70, height: 12, format: .bits32))
        var long = storedA
        long.insert(contentsOf: hex("00 04 00 fb ff 01 80 80 80"), at: long.count - 5)
        long[19] = 0x2b
        XCTAssertNotNil(refusal(long, width: 70, height: 12, format: .bits32))
        let ending = update([rectHeader(0, 0, 3, 2, 16) + u32(15) + hex("78 01 01 04 00 fb ff 01 80 80 80 03 08 01 82")])
        XCTAssertNotNil(refusal(ending, width: 70, height: 12, format: .bits32))
        for damaged in ["78 01  00 08 00 f7 ff  01 80 80 80  11 00 00 00  00 00 00 ff ff  07 ff ff",
                        "78 01  00 04 00 fb ff  01 80 80 80  00 00 00 ff ff  07 ff ff"] {
            let data = hex(damaged)
            XCTAssertNotNil(refusal(update([rectHeader(0, 0, 128, 1, 16) + u32(UInt32(data.count)) + data]),
                                    width: 128, height: 1, format: .bits32), damaged)
        }
        // A length above its limit, 2 * (1 + 4 * 4) + 1024 for 2 by 2.
        XCTAssertNotNil(refusal(update([rectHeader(0, 0, 2, 2, 16) + u32(1059)]), width: 2, height: 2, format: .bits32))
    }

    func testEveryKindOfOurZRLEEncoderGivesBackItsPicture() {
        var generator = SplitMix64(seed: 7_650)
        for format in [Format.bits32, .bits16, .bits8] {
            var kinds: [TestEncoders.ZRLEKind] = [.raw, .plainRuns, .any, .packed(colours: nil), .paletteRuns(colours: nil)]
            kinds += [.packed(colours: 2), .packed(colours: 3), .packed(colours: 5), .packed(colours: 16),
                      .paletteRuns(colours: 2), .paletteRuns(colours: 16), .paletteRuns(colours: 127)]
            for (index, kind) in kinds.enumerated() {
                for mode in [ZRLEStream.Mode.stored, .deflate(level: 6)] {
                    let server = ZRLEStream(mode)
                    let image = TestImage.desktop(width: 70, height: 67, format: format, colours: 1 + index % 3, using: &generator)
                    let data = TestEncoders.zrle(image, format: format, on: server, kind: kind, longRunsOfOne: index % 2 == 1,
                                                 using: &generator)
                    // The field it reports is the length, and says what
                    // follows it.
                    XCTAssertEqual(data.fields, [Encoded.Field(kind: .zrleLength, offset: 0, size: 4)])
                    XCTAssertEqual(Array(data.bytes[..<4]), u32(UInt32(data.bytes.count - 4)))
                    let stream = TestEncoders.update([TestEncoders.rectangle(x: 0, y: 0, width: 70, height: 67, encoding: 16, data)])
                    // What the reference decodes is the picture, less the
                    // bits a CPIXEL does not carry.
                    let expected = image.values.map { format.word(ofValue: format.value(ofCPixel: format.cpixel(ofValue: $0))) }
                    XCTAssertEqual(decode(stream.bytes, width: 70, height: 67, format: format).pixels, expected,
                                   "\(format.bitsPerPixel) bits, \(kind), \(mode)")
                }
            }
            // A solid tile.
            let server = ZRLEStream(.stored)
            let flat = TestImage(width: 9, height: 4, value: 0x1234 & ((1 << format.bitsPerPixel) - 1))
            let tiles = TestEncoders.zrleTiles(flat, format: format, kind: .solid, using: &generator)
            XCTAssertEqual(tiles.count, 1 + format.bytesPerCPixel)
            XCTAssertEqual(tiles[0], 1)
            let data = TestEncoders.zrle(tiles: tiles, on: server)
            let stream = TestEncoders.update([TestEncoders.rectangle(x: 0, y: 0, width: 9, height: 4, encoding: 16, data)])
            XCTAssertEqual(decode(stream.bytes, width: 9, height: 4, format: format).pixels,
                           [UInt32](repeating: format.word(ofValue: flat.values[0]), count: 36))
        }
        // The subencoding each kind writes.
        let two = TestImage(width: 4, height: 1, values: [7, 9, 7, 7])
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .raw, using: &generator), [0, 7, 9, 7, 7])
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .packed(colours: nil), using: &generator), [2, 7, 9, 0x40])
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .plainRuns, using: &generator), [128, 7, 0, 9, 0, 7, 1])
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .paletteRuns(colours: nil), using: &generator),
                       [130, 7, 9, 0, 1, 0x80, 1])
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .paletteRuns(colours: nil), longRunsOfOne: true, using: &generator),
                       [130, 7, 9, 0x80, 0, 0x81, 0, 0x80, 1])
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .packed(colours: 5), using: &generator).first, 5)
        XCTAssertEqual(TestEncoders.zrleTile(two, format: .bits8, kind: .paletteRuns(colours: 100), using: &generator).first, 228)
    }

    // MARK: Pseudo-encodings and the other messages (rfb.md 6.2 to 6.4, 8.1 to 8.3)

    func testTheCursorExample() {
        let stream = hex("""
            00 00 00 01
            00 01 00 00 00 03 00 02 ff ff ff 11
            00 00 00 00  ff ff ff 00  00 00 00 00
            ff ff ff 00  00 00 00 00  ff ff ff 00
            a0 40
            """)
        let decoder = decode(stream, width: 4, height: 4, format: .bits32)
        XCTAssertEqual(decoder.cursors, [ReferenceDecoder.Cursor(width: 3, height: 2, hotspotX: 1, hotspotY: 0,
                                                                  words: [black, 0, black, 0, black, 0])])
        XCTAssertEqual(decoder.pixels, [UInt32](repeating: untouched, count: 16))
        // The empty shape, and one above the limit.
        XCTAssertEqual(decode(hex("00 00 00 01  00 00 00 00 00 00 00 00 ff ff ff 11"), width: 4, height: 4, format: .bits32).cursors, [nil])
        XCTAssertNotNil(refusal(hex("00 00 00 01  00 00 00 00 04 01 00 01 ff ff ff 11"), width: 4, height: 4, format: .bits32))
    }

    func testDesktopSizeKeepsTheSharedPartAndLastRectEndsAnUpdate() {
        // rfb.md 8.2: a change to 3 by 1 from 2 by 2.
        var decoder = ReferenceDecoder(width: 2, height: 2, format: .bits8, pixels: [red, green, blue, white])
        XCTAssertNoThrow(try decoder.decode(hex("00 00 00 01  00 00 00 00 00 03 00 01 ff ff ff 21")))
        XCTAssertEqual([decoder.width, decoder.height], [3, 1])
        XCTAssertEqual(decoder.pixels, [red, green, black])
        // The same size again: nothing.
        XCTAssertNoThrow(try decoder.decode(hex("00 00 00 01  00 00 00 00 00 03 00 01 ff ff ff 21")))
        XCTAssertEqual(decoder.pixels, [red, green, black])
        // rfb.md 8.3: "65535" rectangles, one Raw pixel, LastRect.
        let last = decode(hex("""
            00 00 ff ff
            00 00 00 00 00 01 00 01 00 00 00 00
            00 00 ff 00
            00 00 00 00 00 00 00 00 ff ff ff 20
            """) + hex("02"), width: 1, height: 1, format: .bits32)
        XCTAssertEqual(last.pixels, [red])
        XCTAssertEqual(last.updates, 1)
        XCTAssertEqual(last.bells, 1)
    }

    func testTheOtherMessagesAreReadToTheirEnd() {
        // rfb.md 6.2 to 6.4, then a Raw pixel to show the stream is in
        // step.
        let stream = hex("01 00 00 00 00 02  00 00 00 00 00 00  ff ff ff ff ff ff") + hex("02")
            + hex("03 00 00 00 00 00 00 02 6f 6b") + hex("00 00 00 01  00 00 00 00 00 01 00 01 00 00 00 00  1c")
        let decoder = decode(stream, width: 1, height: 1, format: .bits8)
        XCTAssertEqual(decoder.pixels, [green])
        XCTAssertEqual(decoder.bells, 1)
        XCTAssertEqual(decoder.cutTexts, [[0x6f, 0x6b]])
        XCTAssertEqual(refusal(hex("fc"), width: 1, height: 1, format: .bits8), "unknown message type 252")
        XCTAssertEqual(refusal(hex("00 00 00 01  00 00 00 00 00 01 00 01 00 00 00 07"), width: 1, height: 1, format: .bits8),
                       "unknown encoding 7")
    }
}
