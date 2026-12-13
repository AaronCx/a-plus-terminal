import CoreGraphics
import RemoteCore
import XCTest
@testable import PlusRFB

/// The Cursor pseudo-encoding (docs/protocol/rfb.md, section 8.1), through
/// the framer and the shape's decoder: the notes' example, the empty shape,
/// a shape above the limit, and what the mask does.
final class CursorShapeTests: DecoderTestCase {
    private let cursor = RFBNumbers.PseudoEncoding.cursor

    /// One update that holds one Cursor rectangle.
    private func shape(hotspot: (Int, Int), _ width: Int, _ height: Int, _ data: [UInt8]) -> [UInt8] {
        update([rectHeader(hotspot.0, hotspot.1, width, height, cursor) + data])
    }

    private let opaqueBlack: [UInt8] = [0, 0, 0, 255]
    private let clear: [UInt8] = [0, 0, 0, 0]

    // MARK: The notes' example

    func testTheWorkedExample() throws {
        // rfb.md 8.1: 3 by 2, hotspot 1,0, in the 32-bit format.
        let rectangle = hex("""
            00 01 00 00 00 03 00 02 ff ff ff 11
            00 00 00 00  ff ff ff 00  00 00 00 00
            ff ff ff 00  00 00 00 00  ff ff ff 00
            a0 40
            """)
        let run = try XCTUnwrap(assertDecodes(update([rectangle]), width: 8, height: 8, format: .bits32))
        // Row 0 is K . K and row 1 is . K .: the three white pixels are
        // masked out, and their colour is gone with them.
        let expected = CursorPixels(width: 3, height: 2, hotspotX: 1, hotspotY: 0,
                                    bytes: opaqueBlack + clear + opaqueBlack + clear + opaqueBlack + clear)
        XCTAssertEqual(run.cursors, [expected])
        // A shape is not a changed rectangle, and it changes no pixel.
        XCTAssertEqual(run.completed, [])
        XCTAssertEqual(run.begun, [])
        XCTAssertEqual(run.canvas.pixels(), run.canvas.baseline)
        XCTAssertEqual(run.updatesEnded, 1)
    }

    func testTheExampleInTheOtherTwoFormats() throws {
        // The same picture with the PIXELs of 16 and of 8 bits: black is
        // all zero and white all ones in both.
        let sixteen = hex("00 00  ff ff  00 00   ff ff  00 00  ff ff   a0 40")
        let eight = hex("00 ff 00  ff 00 ff  a0 40")
        let expected = CursorPixels(width: 3, height: 2, hotspotX: 1, hotspotY: 0,
                                    bytes: opaqueBlack + clear + opaqueBlack + clear + opaqueBlack + clear)
        for (format, data) in [(RFBPixelFormat.bits16, sixteen), (.bits8, eight)] {
            let run = try XCTUnwrap(assertDecodes(shape(hotspot: (1, 0), 3, 2, data), width: 4, height: 4, format: format))
            XCTAssertEqual(run.cursors, [expected], "\(format.bitsPerPixel) bits")
        }
    }

    func testColoursComeThroughTheSameTablesAsTheFramebuffers() throws {
        // Red, green, blue and a grey, all opaque: blue first in memory,
        // then green, red and 255.
        let streams: [(RFBPixelFormat, String, [UInt8])] = [
            (.bits32, "00 00 ff 00  00 ff 00 00  ff 00 00 00  80 80 80 00",
             [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 128, 128, 128, 255]),
            (.bits16, "00 f8  e0 07  1f 00  10 84",
             [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 132, 130, 132, 255]),
            (.bits8, "e0 1c 03 92",
             [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 170, 146, 146, 255]),
        ]
        for (format, pixels, expected) in streams {
            let run = try XCTUnwrap(assertDecodes(shape(hotspot: (0, 0), 4, 1, hex(pixels) + [0xf0]),
                                                  width: 4, height: 4, format: format))
            XCTAssertEqual(run.cursors.first??.bytes, expected, "\(format.bitsPerPixel) bits")
        }
    }

    // MARK: The empty shape

    func testAShapeOfNoSizeIsTheEmptyShapeAndHasNoData() throws {
        // rfb.md 8.1: a width or a height of zero means "no shape", and
        // nothing follows the header. A Raw pixel after it shows that the
        // stream is still in step.
        for (width, height) in [(0, 0), (0, 7), (7, 0)] {
            let stream = update([rectHeader(3, 4, width, height, cursor),
                                 rectHeader(0, 0, 1, 1, 0) + hex("11 22 33 00")])
            let run = try XCTUnwrap(assertDecodes(stream, width: 2, height: 2, format: .bits32))
            XCTAssertEqual(run.cursors, [nil], "\(width)x\(height)")
            XCTAssertEqual(run.canvas.pixel(0, 0), 0xff33_2211)
        }
    }

    // MARK: The limit (rfb.md 19, row 19)

    func testAShape1025WideIsRefusedBeforeAnyByteOfIt() throws {
        let stream = update([rectHeader(0, 0, 1025, 1, cursor)])
        let run = try XCTUnwrap(assertRefuses(stream, with: .protocolError("Cursor 1025x1: larger than 1024x1024"),
                                              width: 8, height: 8, format: .bits32))
        XCTAssertEqual(run.cursors, [])
        let tall = update([rectHeader(0, 0, 1, 1025, cursor)])
        assertRefuses(tall, with: .protocolError("Cursor 1x1025: larger than 1024x1024"), width: 8, height: 8, format: .bits32)
    }

    func testAShapeAtTheLimitIsRead() throws {
        // 1,024 by 1,024 at 32 bits: 4 MiB of image and 128 KiB of mask.
        // Every pixel is 0x00c0ffee on the wire, and the mask keeps every
        // other one.
        let pixel: [UInt8] = [0xee, 0xff, 0xc0, 0x00]
        var data: [UInt8] = []
        data.reserveCapacity(1024 * 1024 * 4 + 128 * 1024)
        for _ in 0..<(1024 * 1024) { data += pixel }
        data += [UInt8](repeating: 0xaa, count: 128 * 1024)
        let stream = shape(hotspot: (1023, 1023), 1024, 1024, data)
        for chunking in [StreamChunking.whole, .seeded(8_100)] {
            let harness = try makeHarness(width: 4, height: 4, format: .bits32)
            XCTAssertNil(harness.play(stream, chunking: chunking))
            let made = try XCTUnwrap(harness.cursors.first ?? nil)
            XCTAssertEqual(made.width, 1024)
            XCTAssertEqual(made.height, 1024)
            XCTAssertEqual(made.hotspotX, 1023)
            XCTAssertEqual(made.bytes.count, 1024 * 1024 * 4)
            XCTAssertEqual(Array(made.bytes[0..<8]), [0xee, 0xff, 0xc0, 0xff, 0, 0, 0, 0])
            XCTAssertEqual(Array(made.bytes[(made.bytes.count - 8)...]), [0xee, 0xff, 0xc0, 0xff, 0, 0, 0, 0])
            XCTAssertEqual(harness.retainedBytes, 0)
        }
    }

    func testALoweredLimitIsTheOneThatCounts() throws {
        var limits = RFBLimits.standard
        limits.cursorSide = 4
        let four = shape(hotspot: (0, 0), 4, 1, [UInt8](repeating: 0x11, count: 16) + [0xf0])
        XCTAssertEqual(assertDecodes(four, width: 4, height: 4, format: .bits32, limits: limits)?.cursors.count, 1)
        let five = shape(hotspot: (0, 0), 5, 1, [UInt8](repeating: 0x11, count: 20) + [0xf8])
        assertRefuses(five, with: .protocolError("Cursor 5x1: larger than 4x4"), width: 4, height: 4, format: .bits32,
                      limits: limits)
        // The decoder checks once more: the framer lets none through, so a
        // size above the limit here is a fault of the client.
        let scratch = try XCTUnwrap(DecodeScratch(format: .bits32))
        XCTAssertEqual(thrownFailure {
            _ = try CursorShapeDecoder(hotspotX: 0, hotspotY: 0, width: 5, height: 1, limits: limits, scratch: scratch)
        }, .internalError)
        XCTAssertEqual(thrownFailure {
            _ = try CursorShapeDecoder(hotspotX: 0, hotspotY: 0, width: 1, height: -1, limits: limits, scratch: scratch)
        }, .internalError)
    }

    // MARK: The mask and the hotspot

    func testAMaskRowIsPaddedToAWholeByteAndThePaddingIsIgnored() throws {
        // 9 wide: two bytes of mask a row. rfb.md 8.1 saw `f7 80` from a
        // real server: pixels 0 to 3 and 5 to 8 set, pixel 4 clear. The
        // second row here has every padding bit set as well.
        let pixels = [UInt8](repeating: 0xff, count: 9 * 2 * 4)
        let run = try XCTUnwrap(assertDecodes(shape(hotspot: (4, 1), 9, 2, pixels + hex("f7 80  08 7f")),
                                              width: 4, height: 4, format: .bits32))
        let made = try XCTUnwrap(run.cursors.first ?? nil)
        let alpha = stride(from: 3, to: made.bytes.count, by: 4).map { made.bytes[$0] }
        XCTAssertEqual(alpha, [255, 255, 255, 255, 0, 255, 255, 255, 255,
                               0, 0, 0, 0, 255, 0, 0, 0, 0])
        // Where the mask is set the pixel is white and opaque; where it is
        // clear, all four bytes are zero.
        XCTAssertEqual(Array(made.bytes[0..<4]), [255, 255, 255, 255])
        XCTAssertEqual(Array(made.bytes[16..<20]), [0, 0, 0, 0])
    }

    func testTheHotspotIsClampedIntoTheImage() throws {
        let data = [UInt8](repeating: 0x00, count: 3 * 2 * 4) + [0xe0, 0xe0]
        for (given, expected) in [((0, 0), (0, 0)), ((2, 1), (2, 1)), ((3, 1), (2, 1)), ((2, 2), (2, 1)), ((65_535, 65_535), (2, 1))] {
            let run = try XCTUnwrap(assertDecodes(shape(hotspot: given, 3, 2, data), width: 4, height: 4, format: .bits32))
            let made = try XCTUnwrap(run.cursors.first ?? nil)
            XCTAssertEqual(made.hotspotX, expected.0, "\(given)")
            XCTAssertEqual(made.hotspotY, expected.1, "\(given)")
        }
    }

    func testAShapeAmongPixelRectangles() throws {
        // rfb.md 8.4: the shape can come in the same update as pixel
        // rectangles. It is handled in the order of the wire and changes
        // no pixel.
        let stream = update([
            rectHeader(0, 0, 1, 1, 0) + hex("01 02 03 00"),
            rectHeader(0, 0, 1, 1, cursor) + hex("ff ff ff 00  80"),
            rectHeader(1, 0, 1, 1, 0) + hex("04 05 06 00"),
            rectHeader(9, 9, 0, 0, cursor),
        ])
        let run = try XCTUnwrap(assertDecodes(stream, width: 2, height: 1, format: .bits32))
        XCTAssertEqual(run.cursors, [CursorPixels(width: 1, height: 1, hotspotX: 0, hotspotY: 0, bytes: [255, 255, 255, 255]), nil])
        XCTAssertEqual(run.canvas.pixels(), [0xff03_0201, 0xff06_0504])
        XCTAssertEqual(run.completed.count, 2)
    }

    func testShapesInEveryFormatEqualTheReference() {
        var generator = SplitMix64(seed: 8_101)
        for named in Self.allFormats {
            for (width, height) in [(1, 1), (8, 3), (9, 16), (17, 5), (64, 64)] {
                let image = TestImage.noise(width: width, height: height, format: named.reference, using: &generator)
                var data = TestEncoders.raw(image, format: named.reference).bytes
                for _ in 0..<(((width + 7) / 8) * height) { data.append(UInt8(generator.below(256))) }
                assertDecodes(shape(hotspot: (generator.below(width + 3), generator.below(height + 3)), width, height, data),
                              width: 4, height: 4, format: named.format,
                              chunkings: [.whole, .byteByByte, .seeded(UInt64(width))], named.name)
            }
        }
    }

    // MARK: The decoder alone: it counts what it is given

    func testTooFewAndTooManyBytesAreFaultsOfTheClient() throws {
        let scratch = try XCTUnwrap(DecodeScratch(format: .bits8))
        // 3 by 2 at 8 bits: 6 bytes of image and 2 of mask.
        var decoder = try CursorShapeDecoder(hotspotX: 0, hotspotY: 0, width: 3, height: 2, limits: .standard, scratch: scratch)
        func feed(_ bytes: [UInt8]) throws {
            try bytes.withUnsafeBytes { try decoder.feed($0, using: scratch) }
        }
        XCTAssertEqual(thrownFailure { _ = try decoder.finish() }, .internalError)
        try feed([1, 2, 3, 4, 5])
        XCTAssertEqual(thrownFailure { _ = try decoder.finish() }, .internalError)
        try feed([6, 0xff])
        XCTAssertEqual(thrownFailure { _ = try decoder.finish() }, .internalError)
        try feed([0xff])
        XCTAssertNotNil(try decoder.finish())
        XCTAssertEqual(thrownFailure { try feed([0]) }, .internalError)
        // The empty shape takes no byte at all.
        var empty = try CursorShapeDecoder(hotspotX: 5, hotspotY: 5, width: 0, height: 9, limits: .standard, scratch: scratch)
        XCTAssertNil(try empty.finish())
        XCTAssertEqual(thrownFailure { try [UInt8(0)].withUnsafeBytes { try empty.feed($0, using: scratch) } }, .internalError)
    }

    // MARK: The image

    func testTheShapeBecomesAnImageWithItsColoursAndItsHoles() throws {
        // Red, a hole, blue; drawn over white and read back.
        let made = CursorPixels(width: 3, height: 1, hotspotX: 0, hotspotY: 0,
                                bytes: [0, 0, 255, 255, 0, 0, 0, 0, 255, 0, 0, 255])
        let image = try XCTUnwrap(made.makeImage())
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.height, 1)
        var drawn = [UInt8](repeating: 0, count: 12)
        try drawn.withUnsafeMutableBytes { memory in
            let context = try XCTUnwrap(CGContext(
                data: memory.baseAddress, width: 3, height: 1, bitsPerComponent: 8, bytesPerRow: 12,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 3, height: 1))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 3, height: 1))
        }
        // Red, green, blue, alpha.
        XCTAssertEqual(drawn, [255, 0, 0, 255, 255, 255, 255, 255, 0, 0, 255, 255])
        // A shape whose bytes do not fit its size makes no image.
        XCTAssertNil(CursorPixels(width: 2, height: 2, hotspotX: 0, hotspotY: 0, bytes: [1, 2, 3]).makeImage())
    }
}
