import RemoteCore
import XCTest
@testable import PlusRFB

/// What every test of a decoder shares: the pixel formats to run in, the
/// ways a stream is cut, the comparison with the reference decoder, and
/// the checks that run after each test whatever it was about.
///
/// A test gets its harnesses and canvases from here, and `tearDown` then
/// checks each of them: every pixel a decoder stored has 255 in its fourth
/// byte (docs/protocol/rfb.md, section 4.4), and nothing changed outside the
/// rectangles the framer accepted.
class DecoderTestCase: XCTestCase {
    struct NamedFormat {
        let name: String
        let format: RFBPixelFormat
        /// The same format as the reference decoder and the test encoders
        /// know it: plain numbers, read from the 16 bytes.
        var reference: ReferenceDecoder.Format { ReferenceDecoder.Format(wire: format.wireBytes) }
    }

    /// The three formats the client asks for (rfb.md 4.4).
    static let clientFormats: [NamedFormat] = [
        NamedFormat(name: "32 bits", format: .bits32),
        NamedFormat(name: "16 bits", format: .bits16),
        NamedFormat(name: "8 bits", format: .bits8),
    ]

    /// Formats only a test sets: the format is data, and a decoder has to
    /// honour whichever is in force (rfb.md 4.5, 7.5).
    static let otherFormats: [NamedFormat] = [
        NamedFormat(name: "32 bits big-endian", format: twin(.bits32) { $0.bigEndian = true }),
        NamedFormat(name: "16 bits big-endian", format: twin(.bits16) { $0.bigEndian = true }),
        NamedFormat(name: "8 bits, shifts 0 3 6", format: twin(.bits8) {
            $0.redShift = 0
            $0.greenShift = 3
            $0.blueShift = 6
        }),
        NamedFormat(name: "32 bits, shifts 24 16 8", format: twin(.bits32) {
            $0.redShift = 24
            $0.greenShift = 16
            $0.blueShift = 8
        }),
        NamedFormat(name: "32 bits, shifts 24 16 8, big-endian", format: twin(.bits32) {
            $0.bigEndian = true
            $0.redShift = 24
            $0.greenShift = 16
            $0.blueShift = 8
        }),
        NamedFormat(name: "32 bits, 10 bits a colour", format: twin(.bits32) {
            $0.depth = 30
            $0.redMax = 1023
            $0.greenMax = 1023
            $0.blueMax = 1023
            $0.redShift = 20
            $0.greenShift = 10
            $0.blueShift = 0
        }),
        NamedFormat(name: "32 bits, depth 16", format: twin(.bits32) {
            $0.depth = 16
            $0.redMax = 31
            $0.greenMax = 63
            $0.blueMax = 31
            $0.redShift = 11
            $0.greenShift = 5
            $0.blueShift = 0
        }),
        NamedFormat(name: "32 bits, depth 32", format: twin(.bits32) { $0.depth = 32 }),
    ]

    static var allFormats: [NamedFormat] { clientFormats + otherFormats }

    private static func twin(_ format: RFBPixelFormat, _ change: (inout RFBPixelFormat) -> Void) -> RFBPixelFormat {
        var changed = format
        change(&changed)
        return changed
    }

    /// How each stream is cut: whole, a byte at a time, and in seeded
    /// pieces. The runs alternate between the pixels lying against the
    /// guard page after them and against the one before them.
    var chunkings: [StreamChunking] { [.whole, .byteByByte, .seeded(1), .seeded(2), .seeded(3), .seeded(4)] }

    private var harnesses: [DecodeHarness] = []
    private var canvases: [GuardedCanvas] = []

    override func tearDown() {
        for harness in harnesses { harness.assertSound("(checked after the test)") }
        for canvas in canvases { canvas.assertStoredPixelsAreOpaque("(checked after the test)") }
        harnesses = []
        canvases = []
        super.tearDown()
    }

    /// A harness that is checked again when the test ends.
    func makeHarness(width: Int, height: Int, format: RFBPixelFormat, listed: [Int32] = DecodeHarness.listed,
                     limits: RFBLimits = .standard, atStart: Bool = false, patterned: Bool = true,
                     file: StaticString = #filePath, line: UInt = #line) throws -> DecodeHarness {
        let harness = try XCTUnwrap(DecodeHarness(width: width, height: height, format: format, listed: listed,
                                                  limits: limits, atStart: atStart, patterned: patterned),
                                    "no harness", file: file, line: line)
        harnesses.append(harness)
        return harness
    }

    /// A canvas that is checked again when the test ends.
    func makeCanvas(width: Int, height: Int, atStart: Bool = false, patterned: Bool = true,
                    file: StaticString = #filePath, line: UInt = #line) throws -> GuardedCanvas {
        let canvas = try XCTUnwrap(GuardedCanvas(width: width, height: height, atStart: atStart, patterned: patterned),
                                   "no canvas", file: file, line: line)
        canvases.append(canvas)
        return canvas
    }

    /// Two pictures are the same, pixel for pixel. A difference is reported
    /// by its count and its first place, not by printing the pictures.
    func assertSamePixels(_ got: [UInt32], _ expected: [UInt32], width: Int, _ message: String = "",
                          file: StaticString = #filePath, line: UInt = #line) {
        guard got.count == expected.count else {
            XCTFail("\(got.count) pixels, expected \(expected.count) \(message)", file: file, line: line)
            return
        }
        var wrong = 0
        var first = ""
        for index in 0..<got.count where got[index] != expected[index] {
            if wrong == 0 {
                first = "\(index % max(1, width)),\(index / max(1, width)) holds \(String(got[index], radix: 16)), expected \(String(expected[index], radix: 16))"
            }
            wrong += 1
        }
        XCTAssertEqual(wrong, 0, "pixels differ; the first: \(first) \(message)", file: file, line: line)
    }

    /// The reference decoder's answer for `stream` on a framebuffer that
    /// holds `pixels`, or nil when it refuses the stream.
    func reference(_ stream: [UInt8], width: Int, height: Int, format: RFBPixelFormat, pixels: [UInt32],
                   listed: [Int32] = DecodeHarness.listed, limits: RFBLimits = .standard) -> ReferenceDecoder? {
        var decoder = ReferenceDecoder(width: width, height: height, format: ReferenceDecoder.Format(wire: format.wireBytes),
                                       pixels: pixels)
        decoder.listed = Set(listed.map { Int($0) })
        decoder.cursorSideLimit = limits.cursorSide
        decoder.framebufferSideLimit = limits.framebufferSide
        decoder.framebufferPixelLimit = limits.framebufferPixels
        do {
            try decoder.decode(stream)
        } catch {
            return nil
        }
        return decoder
    }

    /// Decodes `stream` on a framebuffer of this size in every chunking,
    /// and requires each time: no failure; the stream ends between two
    /// messages; the surface equals the reference decoder's, pixel for
    /// pixel; the same rectangles and pointer shapes were completed; and
    /// the checks every decoder test ends with. Returns the last run, for a
    /// test that wants to look at more.
    @discardableResult
    func assertDecodes(_ stream: [UInt8], width: Int, height: Int, format: RFBPixelFormat,
                       listed: [Int32] = DecodeHarness.listed, limits: RFBLimits = .standard,
                       patterned: Bool = true, chunkings only: [StreamChunking]? = nil, _ message: String = "",
                       file: StaticString = #filePath, line: UInt = #line) -> DecodeHarness? {
        var last: DecodeHarness?
        for (index, chunking) in (only ?? chunkings).enumerated() {
            let note = "\(chunking) \(message)"
            guard let harness = DecodeHarness(width: width, height: height, format: format, listed: listed,
                                              limits: limits, atStart: index % 2 == 1, patterned: patterned) else {
                XCTFail("no harness \(note)", file: file, line: line)
                return nil
            }
            guard let expected = reference(stream, width: width, height: height, format: format,
                                           pixels: harness.canvas.baseline, listed: listed, limits: limits) else {
                XCTFail("the reference decoder refuses this stream \(note)", file: file, line: line)
                return nil
            }
            XCTAssertNil(harness.play(stream, chunking: chunking), note, file: file, line: line)
            XCTAssertTrue(harness.isBetweenMessages, note, file: file, line: line)
            XCTAssertEqual(harness.updatesEnded, expected.updates, note, file: file, line: line)
            XCTAssertEqual(harness.canvas.width, expected.width, note, file: file, line: line)
            XCTAssertEqual(harness.canvas.height, expected.height, note, file: file, line: line)
            assertSamePixels(harness.canvas.pixels(), expected.pixels, width: expected.width, note, file: file, line: line)
            if harness.resizes.isEmpty {
                XCTAssertEqual(harness.completed.map { [$0.x, $0.y, $0.width, $0.height] }, expected.rectangles, note,
                               file: file, line: line)
            }
            XCTAssertEqual(harness.cursors.map(Self.words), expected.cursors.map { $0?.words }, note, file: file, line: line)
            XCTAssertEqual(harness.cursors.map { $0.map { [$0.width, $0.height, $0.hotspotX, $0.hotspotY] } },
                           expected.cursors.map { $0.map { [$0.width, $0.height, $0.hotspotX, $0.hotspotY] } }, note,
                           file: file, line: line)
            XCTAssertEqual(harness.hextileViolations, expected.hextileViolations, note, file: file, line: line)
            harness.assertSound(note, file: file, line: line)
            last = harness
        }
        return last
    }

    /// `stream` ends in `expected` in every chunking, the reference decoder
    /// refuses it too, and whatever was drawn before the failure stayed
    /// inside the rectangles the framer accepted. Returns the last run.
    @discardableResult
    func assertRefuses(_ stream: [UInt8], with expected: RFBFailure, width: Int, height: Int, format: RFBPixelFormat,
                       listed: [Int32] = DecodeHarness.listed, limits: RFBLimits = .standard,
                       chunkings only: [StreamChunking]? = nil, _ message: String = "",
                       file: StaticString = #filePath, line: UInt = #line) -> DecodeHarness? {
        var last: DecodeHarness?
        for (index, chunking) in (only ?? chunkings).enumerated() {
            let note = "\(chunking) \(message)"
            guard let harness = DecodeHarness(width: width, height: height, format: format, listed: listed,
                                              limits: limits, atStart: index % 2 == 1) else {
                XCTFail("no harness \(note)", file: file, line: line)
                return nil
            }
            XCTAssertNil(reference(stream, width: width, height: height, format: format,
                                   pixels: harness.canvas.baseline, listed: listed, limits: limits),
                         "the reference decoder accepts this stream \(note)", file: file, line: line)
            XCTAssertEqual(harness.play(stream, chunking: chunking), expected, note, file: file, line: line)
            harness.assertSound(note, file: file, line: line)
            last = harness
        }
        return last
    }

    /// A shape's pixels as surface words, the way the reference decoder
    /// holds them.
    static func words(_ shape: CursorPixels?) -> [UInt32]? {
        guard let shape else { return nil }
        var words: [UInt32] = []
        var index = 0
        while index + 3 < shape.bytes.count {
            words.append(UInt32(shape.bytes[index]) | UInt32(shape.bytes[index + 1]) << 8
                | UInt32(shape.bytes[index + 2]) << 16 | UInt32(shape.bytes[index + 3]) << 24)
            index += 4
        }
        return words
    }
}
