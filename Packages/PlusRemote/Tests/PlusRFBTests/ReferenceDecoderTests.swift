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
        let table: [Character: UInt32] = ["W": white, "K": black, "R": red, "G": green, "B": blue, ".": untouched]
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
