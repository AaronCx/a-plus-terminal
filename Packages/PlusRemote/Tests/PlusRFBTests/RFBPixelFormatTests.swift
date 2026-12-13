import Foundation
import XCTest
@testable import PlusRFB

/// The pixel formats of docs/protocol/rfb.md, section 4, and the pixel sizes
/// of sections 7.5 (CPIXEL) and 9.5 (TPIXEL). Vectors are the notes' own.
final class RFBPixelFormatTests: XCTestCase {
    // The four pure colours as surface words: blue in the low byte, then
    // green, then red, and 255 on top.
    private let red: UInt32 = 0xffff_0000
    private let green: UInt32 = 0xff00_ff00
    private let blue: UInt32 = 0xff00_00ff
    private let white: UInt32 = 0xffff_ffff
    private let black: UInt32 = 0xff00_0000

    private func format(bits: UInt8, depth: UInt8, bigEndian: Bool = false, trueColour: Bool = true,
                        max: (UInt16, UInt16, UInt16), shift: (UInt8, UInt8, UInt8)) -> RFBPixelFormat {
        RFBPixelFormat(bitsPerPixel: bits, depth: depth, bigEndian: bigEndian, trueColour: trueColour,
                       redMax: max.0, greenMax: max.1, blueMax: max.2,
                       redShift: shift.0, greenShift: shift.1, blueShift: shift.2)
    }

    private func bigEndianTwin(_ format: RFBPixelFormat) -> RFBPixelFormat {
        var twin = format
        twin.bigEndian = true
        return twin
    }

    private func word(_ format: RFBPixelFormat, _ wire: String, file: StaticString = #filePath, line: UInt = #line) -> UInt32? {
        guard let value = format.pixelValue(wire: hex(wire, file: file, line: line)) else {
            XCTFail("\(wire) is not one pixel of this format", file: file, line: line)
            return nil
        }
        return format.word(ofPixelValue: value)
    }

    // MARK: 4.4 The three formats, their 16 bytes and their pure colours

    func testTheSixteenBytesOfTheThreeFormats() {
        XCTAssertEqual(RFBPixelFormat.bits32.wireBytes, hex("20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00"))
        XCTAssertEqual(RFBPixelFormat.bits16.wireBytes, hex("10 10 00 01 00 1f 00 3f 00 1f 0b 05 00 00 00 00"))
        XCTAssertEqual(RFBPixelFormat.bits8.wireBytes, hex("08 08 00 01 00 07 00 07 00 03 05 02 00 00 00 00"))
    }

    func testTheChoiceNamesTheSameThreeFormats() {
        XCTAssertEqual(RFBPixelFormat(.bits32), .bits32)
        XCTAssertEqual(RFBPixelFormat(.bits16), .bits16)
        XCTAssertEqual(RFBPixelFormat(.bits8), .bits8)
        XCTAssertEqual(RFBPixelFormatChoice.allCases.count, 3)
    }

    func testEachFormatsDepthIsItsNumberOfColourBits() {
        // rfb.md 4.3: this is how the client keeps clear of what depth means.
        XCTAssertEqual(RFBPixelFormat.bits32.depth, 8 + 8 + 8)
        XCTAssertEqual(RFBPixelFormat.bits16.depth, 5 + 6 + 5)
        XCTAssertEqual(RFBPixelFormat.bits8.depth, 3 + 3 + 2)
        for format in [RFBPixelFormat.bits32, .bits16, .bits8] {
            XCTAssertTrue(format.isDecodable)
            XCTAssertFalse(format.bigEndian)
            XCTAssertTrue(format.trueColour)
        }
    }

    func testPureColoursInTheThirtyTwoBitFormat() {
        let format = RFBPixelFormat.bits32
        XCTAssertEqual(word(format, "00 00 ff 00"), red)
        XCTAssertEqual(word(format, "00 ff 00 00"), green)
        XCTAssertEqual(word(format, "ff 00 00 00"), blue)
        XCTAssertEqual(word(format, "ff ff ff 00"), white)
        XCTAssertEqual(word(format, "00 00 00 00"), black)
    }

    func testPureColoursInTheSixteenBitFormat() {
        let format = RFBPixelFormat.bits16
        XCTAssertEqual(word(format, "00 f8"), red)
        XCTAssertEqual(word(format, "e0 07"), green)
        XCTAssertEqual(word(format, "1f 00"), blue)
        XCTAssertEqual(word(format, "ff ff"), white)
        XCTAssertEqual(word(format, "00 00"), black)
    }

    func testPureColoursInTheEightBitFormat() {
        let format = RFBPixelFormat.bits8
        XCTAssertEqual(word(format, "e0"), red)
        XCTAssertEqual(word(format, "1c"), green)
        XCTAssertEqual(word(format, "03"), blue)
        XCTAssertEqual(word(format, "ff"), white)
        XCTAssertEqual(word(format, "00"), black)
    }

    func testPureColoursInTheBigEndianTwins() {
        // The same pixel values, most significant byte first (rfb.md 4.5).
        let wide = bigEndianTwin(.bits32)
        XCTAssertEqual(word(wide, "00 ff 00 00"), red)
        XCTAssertEqual(word(wide, "00 00 ff 00"), green)
        XCTAssertEqual(word(wide, "00 00 00 ff"), blue)
        XCTAssertEqual(word(wide, "00 ff ff ff"), white)

        let middle = bigEndianTwin(.bits16)
        XCTAssertEqual(word(middle, "f8 00"), red)
        XCTAssertEqual(word(middle, "07 e0"), green)
        XCTAssertEqual(word(middle, "00 1f"), blue)
        XCTAssertEqual(word(middle, "ff ff"), white)

        // The flag has no meaning for a pixel of one byte (rfb.md 4.2).
        let narrow = bigEndianTwin(.bits8)
        XCTAssertEqual(word(narrow, "e0"), red)
        XCTAssertEqual(word(narrow, "1c"), green)
        XCTAssertEqual(word(narrow, "03"), blue)
        XCTAssertEqual(word(narrow, "ff"), white)
    }

    func testTheUnusedByteOfAThirtyTwoBitPixelNeverReachesTheSurface() {
        // rfb.md 4.4: a server sets bits outside the colour fields. The
        // fourth byte of what is stored is 255 all the same.
        XCTAssertEqual(word(.bits32, "00 00 ff 7f"), red)
        XCTAssertEqual(word(.bits32, "ff ff ff ff"), white)
        XCTAssertEqual(word(.bits32, "00 00 00 80"), black)
    }

    func testEveryWordOfEveryFormatHasTwoHundredFiftyFiveInItsFourthByte() {
        for base in [RFBPixelFormat.bits32, .bits16, .bits8] {
            for format in [base, bigEndianTwin(base)] {
                var generator = SplitMix64(seed: UInt64(format.bitsPerPixel))
                for _ in 0..<2_000 {
                    let value = UInt32(truncatingIfNeeded: generator.next())
                    XCTAssertEqual(format.word(ofPixelValue: value) >> 24, 255)
                }
            }
        }
    }

    // MARK: 4.1 Reading a format off the wire

    func testAFormatReadFromItsOwnBytesIsTheSameFormat() throws {
        for format in [RFBPixelFormat.bits32, .bits16, .bits8, bigEndianTwin(.bits32), bigEndianTwin(.bits16)] {
            var cursor = ByteCursor(Data(format.wireBytes))
            XCTAssertEqual(try RFBPixelFormat(reading: &cursor), format)
            XCTAssertTrue(cursor.isAtEnd)
        }
    }

    func testTheServersFormatOfTheNotesIsParsed() throws {
        // What the test container sends in ServerInit (rfb.md 3.10).
        var cursor = ByteCursor(Data(hex("20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00")))
        XCTAssertEqual(try RFBPixelFormat(reading: &cursor), .bits32)
    }

    func testAnyNonZeroByteIsATrueFlagAndPaddingIsNotExamined() throws {
        var cursor = ByteCursor(Data(hex("10 10 7f ff 00 1f 00 3f 00 1f 0b 05 00 aa bb cc")))
        let parsed = try RFBPixelFormat(reading: &cursor)
        XCTAssertEqual(parsed, bigEndianTwin(.bits16))
        // Written again, a flag is 1 and the padding is zero.
        XCTAssertEqual(parsed.wireBytes, hex("10 10 01 01 00 1f 00 3f 00 1f 0b 05 00 00 00 00"))
    }

    func testAFormatCutShortIsRefusedAndNothingIsRead() {
        var cursor = ByteCursor(Data(hex("20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00")))
        XCTAssertThrowsError(try RFBPixelFormat(reading: &cursor)) { error in
            XCTAssertEqual(error as? RFBFailure, .internalError)
        }
    }

    func testFormatsTheClientCannotDecodeSaySo() {
        // A colour map: the client never asks for one (rfb.md 4.6).
        XCTAssertFalse(format(bits: 8, depth: 8, trueColour: false, max: (0, 0, 0), shift: (0, 0, 0)).isDecodable)
        // Sizes the protocol does not have.
        for bits: UInt8 in [0, 1, 4, 15, 24, 33, 64, 255] {
            let odd = format(bits: bits, depth: 24, max: (255, 255, 255), shift: (16, 8, 0))
            XCTAssertFalse(odd.isDecodable, "\(bits) bits per pixel")
            XCTAssertEqual(odd.bytesPerPixel, 0)
            XCTAssertNil(odd.pixelValue(wire: [0, 0, 0]))
            XCTAssertNil(odd.wordTable())
        }
        // A colour field that reaches outside the pixel.
        XCTAssertFalse(format(bits: 16, depth: 16, max: (31, 63, 31), shift: (12, 5, 0)).isDecodable)
        XCTAssertFalse(format(bits: 32, depth: 24, max: (255, 255, 255), shift: (200, 8, 0)).isDecodable)
    }

    func testNoValueOfAnyFieldTraps() {
        // A server's format is data. Whatever it holds, asking about it
        // answers.
        var generator = SplitMix64(seed: 41)
        for _ in 0..<5_000 {
            let bytes = (0..<16).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
            var cursor = ByteCursor(Data(bytes))
            guard let odd = try? RFBPixelFormat(reading: &cursor) else {
                XCTFail("16 bytes always parse")
                return
            }
            let value = UInt32(truncatingIfNeeded: generator.next())
            XCTAssertEqual(odd.word(ofPixelValue: value) >> 24, 255)
            XCTAssertTrue((0...4).contains(odd.cpixelBytes))
            XCTAssertTrue((0...4).contains(odd.tpixelBytes))
            _ = odd.pixelValue(loaded: value)
            _ = odd.pixelValue(cpixel: bytes[0], bytes[1], bytes[2])
            _ = odd.isDecodable
        }
    }

    // MARK: 4.4 Widening a colour to 8 bits

    func testWideningKeepsZeroAndTheMaximum() {
        for bits in 1...16 {
            let max = (UInt32(1) << UInt32(bits)) - 1
            XCTAssertEqual(RFBPixelFormat.widen(0, max: max), 0)
            XCTAssertEqual(RFBPixelFormat.widen(max, max: max), 255)
        }
    }

    func testWideningRoundsAndAgreesWithBitRepetitionWhereTheNotesSaySo() {
        // rfb.md 4.4: the rounding form and repeating the bit pattern agree
        // for 1, 2, 3, 4, 7 and 8 bits and differ by one step for 5 and 6.
        func repeated(_ value: UInt32, bits: Int) -> UInt32 {
            var pattern: UInt32 = 0
            var filled = 0
            while filled < 8 {
                pattern = pattern << UInt32(bits) | value
                filled += bits
            }
            return (pattern >> UInt32(filled - 8)) & 0xff
        }
        for bits in 1...8 {
            let max = (UInt32(1) << UInt32(bits)) - 1
            var furthest: UInt32 = 0
            var previous: UInt32 = 0
            for value in 0...max {
                let rounded = RFBPixelFormat.widen(value, max: max)
                XCTAssertEqual(rounded, (value * 255 + max / 2) / max)
                XCTAssertGreaterThanOrEqual(rounded, previous, "widening never goes down")
                previous = rounded
                let other = repeated(value, bits: bits)
                furthest = Swift.max(furthest, rounded > other ? rounded - other : other - rounded)
            }
            XCTAssertEqual(furthest, bits == 5 || bits == 6 ? 1 : 0, "\(bits) bits")
        }
        // One of the values where the two differ: 3 of 31.
        XCTAssertEqual(RFBPixelFormat.widen(3, max: 31), 25)
        XCTAssertEqual(repeated(3, bits: 5), 24)
    }

    func testWideningAFieldWithNoBitsIsZeroAndAValueAboveTheMaximumIsTheMaximum() {
        XCTAssertEqual(RFBPixelFormat.widen(0, max: 0), 0)
        XCTAssertEqual(RFBPixelFormat.widen(9, max: 0), 0)
        XCTAssertEqual(RFBPixelFormat.widen(40, max: 31), 255)
        XCTAssertEqual(RFBPixelFormat.widen(.max, max: 0xffff), 255)
    }

    func testTheChannelTableIsTheWideningRule() {
        for max: UInt16 in [1, 3, 7, 31, 63, 255] {
            let table = RFBPixelFormat.channelTable(max: max)
            XCTAssertEqual(table.count, 256)
            for value in 0...Int(max) {
                XCTAssertEqual(UInt32(table[value]), RFBPixelFormat.widen(UInt32(value), max: UInt32(max)))
            }
            XCTAssertEqual(table[Int(max)], 255)
            XCTAssertEqual(table[255], 255)
        }
    }

    // MARK: The tables for 16 and 8 bits

    func testTheWordTableHoldsEveryPixelOfTheSixteenBitFormat() throws {
        let format = RFBPixelFormat.bits16
        let table = try XCTUnwrap(format.wordTable())
        XCTAssertEqual(table.count, 65_536)
        // Indexed by the two wire bytes, the first one lowest.
        XCTAssertEqual(table[0xf800], red)      // 00 f8
        XCTAssertEqual(table[0x07e0], green)    // e0 07
        XCTAssertEqual(table[0x001f], blue)     // 1f 00
        XCTAssertEqual(table[0xffff], white)
        for index in 0..<65_536 {
            XCTAssertEqual(table[index], format.word(ofPixelValue: UInt32(index)))
        }
    }

    func testTheWordTableOfABigEndianFormatIsIndexedByTheSameMemoryBytes() throws {
        let format = bigEndianTwin(.bits16)
        let table = try XCTUnwrap(format.wordTable())
        // Red travels as f8 00: loaded with the first byte lowest, 0x00f8.
        XCTAssertEqual(table[0x00f8], red)
        XCTAssertEqual(table[0xe007], green)    // 07 e0
        XCTAssertEqual(table[0x1f00], blue)     // 00 1f
        let other = try XCTUnwrap(RFBPixelFormat.bits16.wordTable())
        for index in 0..<65_536 {
            let swapped = (index >> 8) | ((index & 0xff) << 8)
            XCTAssertEqual(table[index], other[swapped])
        }
    }

    func testTheWordTableOfTheEightBitFormat() throws {
        let table = try XCTUnwrap(RFBPixelFormat.bits8.wordTable())
        XCTAssertEqual(table.count, 256)
        XCTAssertEqual(table[0xe0], red)
        XCTAssertEqual(table[0x1c], green)
        XCTAssertEqual(table[0x03], blue)
        XCTAssertEqual(table[0xff], white)
        XCTAssertEqual(table[0x00], black)
        // Yellow, as the CopyRect example of rfb.md 7.3 writes it: fc.
        XCTAssertEqual(table[0xfc], 0xffff_ff00)
        XCTAssertNil(RFBPixelFormat.bits32.wordTable(), "a 32-bit format has no table")
    }

    // MARK: 7.5 CPIXEL: every row of the table

    func testCPixelSizeForEveryRowOfTheNotes() {
        // 8 bits per pixel: 1. 16 bits per pixel: 2.
        XCTAssertEqual(RFBPixelFormat.bits8.cpixelBytes, 1)
        XCTAssertEqual(RFBPixelFormat.bits16.cpixelBytes, 2)
        XCTAssertEqual(bigEndianTwin(.bits16).cpixelBytes, 2)
        // 32 bits, true colour, depth 24 or less, colours within the low 3
        // bytes or within the high 3 bytes: 3.
        XCTAssertEqual(RFBPixelFormat.bits32.cpixelBytes, 3)
        XCTAssertEqual(bigEndianTwin(.bits32).cpixelBytes, 3)
        XCTAssertEqual(format(bits: 32, depth: 24, max: (255, 255, 255), shift: (24, 16, 8)).cpixelBytes, 3)
        XCTAssertEqual(format(bits: 32, depth: 24, bigEndian: true, max: (255, 255, 255), shift: (24, 16, 8)).cpixelBytes, 3)
        // 32 bits otherwise: a colour map, a depth above 24, or colours
        // spread over all 4 bytes: 4.
        XCTAssertEqual(format(bits: 32, depth: 24, trueColour: false, max: (255, 255, 255), shift: (16, 8, 0)).cpixelBytes, 4)
        XCTAssertEqual(format(bits: 32, depth: 25, max: (255, 255, 255), shift: (16, 8, 0)).cpixelBytes, 4)
        XCTAssertEqual(format(bits: 32, depth: 32, max: (255, 255, 255), shift: (16, 8, 0)).cpixelBytes, 4)
        XCTAssertEqual(format(bits: 32, depth: 24, max: (255, 255, 255), shift: (20, 10, 0)).cpixelBytes, 4)
    }

    func testCPixelSizeForTheOtherFormatsTheNotesObserved() {
        // Shifts 20, 10, 0 with 10 bits a colour, spread over all four
        // bytes: 4 bytes.
        XCTAssertEqual(format(bits: 32, depth: 30, max: (1023, 1023, 1023), shift: (20, 10, 0)).cpixelBytes, 4)
        // 32 bits per pixel with depth 16, 5-6-5 in the low two bytes: 3
        // bytes, the low ones.
        let narrow = format(bits: 32, depth: 16, max: (31, 63, 31), shift: (11, 5, 0))
        XCTAssertEqual(narrow.cpixelBytes, 3)
        XCTAssertTrue(narrow.cpixelIsLowThree)
    }

    func testWhenBothGroupsOfThreeBytesWouldDoItIsTheLowOne() {
        // Both groups hold the colours only when every colour bit lies in
        // bits 8 to 23 (rfb.md 7.5).
        let both = format(bits: 32, depth: 16, max: (255, 255, 0), shift: (16, 8, 0))
        XCTAssertEqual(both.cpixelBytes, 3)
        XCTAssertTrue(both.cpixelIsLowThree)
        let highOnly = format(bits: 32, depth: 24, max: (255, 255, 255), shift: (24, 16, 8))
        XCTAssertFalse(highOnly.cpixelIsLowThree)
    }

    func testTheThreeBytesOfACPixelInAllFourCombinations() {
        // The table of rfb.md 7.5: which bytes, in which order.
        // Low three bytes, little-endian, shifts 16, 8, 0: blue, green, red.
        let lowLittle = RFBPixelFormat.bits32
        XCTAssertEqual(lowLittle.word(ofPixelValue: lowLittle.pixelValue(cpixel: 0x11, 0x22, 0x33)), 0xff33_2211)
        // Low three bytes, big-endian, shifts 16, 8, 0: red, green, blue.
        let lowBig = bigEndianTwin(.bits32)
        XCTAssertEqual(lowBig.word(ofPixelValue: lowBig.pixelValue(cpixel: 0x33, 0x22, 0x11)), 0xff33_2211)
        // High three bytes only, little-endian, shifts 24, 16, 8: blue,
        // green, red.
        let highLittle = format(bits: 32, depth: 24, max: (255, 255, 255), shift: (24, 16, 8))
        XCTAssertEqual(highLittle.word(ofPixelValue: highLittle.pixelValue(cpixel: 0x11, 0x22, 0x33)), 0xff33_2211)
        // High three bytes only, big-endian, shifts 24, 16, 8: red, green,
        // blue.
        let highBig = format(bits: 32, depth: 24, bigEndian: true, max: (255, 255, 255), shift: (24, 16, 8))
        XCTAssertEqual(highBig.word(ofPixelValue: highBig.pixelValue(cpixel: 0x33, 0x22, 0x11)), 0xff33_2211)
    }

    func testTheRawZRLETileOfTheNotesInItsFourFormats() {
        // rfb.md 7.6: red, green, blue, white as CPIXELs.
        let wide = RFBPixelFormat.bits32
        XCTAssertEqual(wide.word(ofPixelValue: wide.pixelValue(cpixel: 0x00, 0x00, 0xff)), red)
        XCTAssertEqual(wide.word(ofPixelValue: wide.pixelValue(cpixel: 0x00, 0xff, 0x00)), green)
        XCTAssertEqual(wide.word(ofPixelValue: wide.pixelValue(cpixel: 0xff, 0x00, 0x00)), blue)
        XCTAssertEqual(wide.word(ofPixelValue: wide.pixelValue(cpixel: 0xff, 0xff, 0xff)), white)
        // 32 bits big-endian with shifts 16, 8, 0: ff 00 00, 00 ff 00,
        // 00 00 ff, ff ff ff.
        let big = bigEndianTwin(.bits32)
        XCTAssertEqual(big.word(ofPixelValue: big.pixelValue(cpixel: 0xff, 0x00, 0x00)), red)
        XCTAssertEqual(big.word(ofPixelValue: big.pixelValue(cpixel: 0x00, 0xff, 0x00)), green)
        XCTAssertEqual(big.word(ofPixelValue: big.pixelValue(cpixel: 0x00, 0x00, 0xff)), blue)
        XCTAssertEqual(big.word(ofPixelValue: big.pixelValue(cpixel: 0xff, 0xff, 0xff)), white)
        // 16 bits and 8 bits: a CPIXEL is the PIXEL.
        XCTAssertEqual(word(.bits16, "00 f8"), red)
        XCTAssertEqual(word(.bits16, "e0 07"), green)
        XCTAssertEqual(word(.bits8, "e0"), red)
        XCTAssertEqual(word(.bits8, "1c"), green)
    }

    // MARK: 9.5 TPIXEL: every row of the table

    func testTPixelSizeForEveryRowOfTheNotes() {
        // 32 bits, depth 24, maxima 255, any shifts, either byte order: 3
        // bytes, red, green, blue.
        for shift: (UInt8, UInt8, UInt8) in [(16, 8, 0), (0, 8, 16), (24, 16, 8)] {
            for bigEndian in [false, true] {
                let rgb = format(bits: 32, depth: 24, bigEndian: bigEndian, max: (255, 255, 255), shift: shift)
                XCTAssertEqual(rgb.tpixelBytes, 3)
                XCTAssertTrue(rgb.tpixelIsRGB)
            }
        }
        // 32 bits, maxima 255, but depth 32: the whole pixel, 4 bytes.
        let deep = format(bits: 32, depth: 32, max: (255, 255, 255), shift: (16, 8, 0))
        XCTAssertEqual(deep.tpixelBytes, 4)
        XCTAssertFalse(deep.tpixelIsRGB)
        // 32 bits, other maxima: 4 bytes.
        XCTAssertEqual(format(bits: 32, depth: 24, max: (1023, 1023, 1023), shift: (20, 10, 0)).tpixelBytes, 4)
        XCTAssertEqual(format(bits: 32, depth: 24, max: (255, 255, 127), shift: (16, 8, 0)).tpixelBytes, 4)
        // 16 bits, any true-colour layout: 2 bytes.
        XCTAssertEqual(RFBPixelFormat.bits16.tpixelBytes, 2)
        XCTAssertEqual(bigEndianTwin(.bits16).tpixelBytes, 2)
        XCTAssertEqual(format(bits: 16, depth: 15, max: (31, 31, 31), shift: (10, 5, 0)).tpixelBytes, 2)
        // 8 bits, true colour: 1 byte, in either 3-3-2 layout.
        XCTAssertEqual(RFBPixelFormat.bits8.tpixelBytes, 1)
        XCTAssertEqual(format(bits: 8, depth: 8, max: (7, 7, 3), shift: (0, 3, 6)).tpixelBytes, 1)
        // 8 bits, colour map: 1 byte, an index.
        XCTAssertEqual(format(bits: 8, depth: 8, trueColour: false, max: (0, 0, 0), shift: (0, 0, 0)).tpixelBytes, 1)
        // A colour map of 32 bits is never 3 bytes: the first of the four
        // conditions is the true-colour flag.
        XCTAssertEqual(format(bits: 32, depth: 24, trueColour: false, max: (255, 255, 255), shift: (16, 8, 0)).tpixelBytes, 4)
    }

    func testOurThreeFormatsHaveTheTPixelSizesTightIsDecodedWith() {
        XCTAssertEqual(RFBPixelFormat.bits32.tpixelBytes, 3)
        XCTAssertEqual(RFBPixelFormat.bits16.tpixelBytes, 2)
        XCTAssertEqual(RFBPixelFormat.bits8.tpixelBytes, 1)
    }

    func testTheFillColoursOfTheTightVectors() {
        // rfb.md 9.14, F1 to F4 and F6: the colour after the control byte.
        // F1, 32 bits: 12 34 56 is red, green, blue.
        XCTAssertEqual(RFBPixelFormat.word(red: 0x12, green: 0x34, blue: 0x56), 0xff12_3456)
        // F2, 16 bits little-endian: 1f f8 is the value 0xf81f, (31, 0, 31).
        XCTAssertEqual(RFBPixelFormat.bits16.pixelValue(wire: hex("1f f8")), 0xf81f)
        XCTAssertEqual(word(.bits16, "1f f8"), 0xffff_00ff)
        // F3, 16 bits big-endian: f8 1f is the same value.
        XCTAssertEqual(bigEndianTwin(.bits16).pixelValue(wire: hex("f8 1f")), 0xf81f)
        XCTAssertEqual(word(bigEndianTwin(.bits16), "f8 1f"), 0xffff_00ff)
        // F4, 8 bits: e3 is (7, 0, 3).
        XCTAssertEqual(word(.bits8, "e3"), 0xffff_00ff)
        // F6, 32 bits with depth 32, little-endian: the TPIXEL is the whole
        // pixel 56 34 12 00, the value 0x00123456.
        let deep = format(bits: 32, depth: 32, max: (255, 255, 255), shift: (16, 8, 0))
        XCTAssertEqual(deep.pixelValue(wire: hex("56 34 12 00")), 0x0012_3456)
        XCTAssertEqual(word(deep, "56 34 12 00"), 0xff12_3456)
    }

    // MARK: Sizes of a PIXEL

    func testBytesPerPixel() {
        XCTAssertEqual(RFBPixelFormat.bits32.bytesPerPixel, 4)
        XCTAssertEqual(RFBPixelFormat.bits16.bytesPerPixel, 2)
        XCTAssertEqual(RFBPixelFormat.bits8.bytesPerPixel, 1)
    }

    func testAPixelNeedsExactlyItsOwnNumberOfBytes() {
        XCTAssertNil(RFBPixelFormat.bits32.pixelValue(wire: [1, 2, 3]))
        XCTAssertNil(RFBPixelFormat.bits32.pixelValue(wire: [1, 2, 3, 4, 5]))
        XCTAssertNil(RFBPixelFormat.bits16.pixelValue(wire: [1]))
        XCTAssertNil(RFBPixelFormat.bits8.pixelValue(wire: []))
        XCTAssertEqual(RFBPixelFormat.bits32.pixelValue(wire: [1, 2, 3, 4]), 0x0403_0201)
        XCTAssertEqual(bigEndianTwin(.bits32).pixelValue(wire: [1, 2, 3, 4]), 0x0102_0304)
    }
}
