import RemoteCore
import XCTest
@testable import PlusRFB

/// CopyRect (docs/protocol/rfb.md, section 7.3), through the framer and the
/// decoder: the notes' worked example, and copies that overlap their source
/// in every direction, against the reference decoder, which reads the whole
/// source before it writes.
final class CopyRectTests: DecoderTestCase {
    /// One update that paints the whole framebuffer with `image` as Raw. A
    /// copy needs something to copy, and a decoder never stores a pixel
    /// without its 255, so after this every pixel a CopyRect can read has
    /// it.
    private func painted(_ image: TestImage, _ format: ReferenceDecoder.Format) -> [UInt8] {
        TestEncoders.update([
            TestEncoders.rectangle(x: 0, y: 0, width: image.width, height: image.height, encoding: 0,
                                   TestEncoders.raw(image, format: format)),
        ]).bytes
    }

    private func copy(to x: Int, _ y: Int, _ width: Int, _ height: Int, from sourceX: Int, _ sourceY: Int) -> Encoded {
        TestEncoders.rectangle(x: x, y: y, width: width, height: height, encoding: 1,
                               TestEncoders.copyRect(sourceX: sourceX, sourceY: sourceY))
    }

    // MARK: The notes' example

    func testTheWorkedExample() throws {
        // rfb.md 7.3: a 4 by 2 framebuffer in the 8-bit format holds
        //   row 0  R G B W    e0 1c 03 ff
        //   row 1  K Y B R    00 fc 03 e0
        // and one CopyRect moves 3 by 1 from 0,0 to 1,0. Source and
        // destination share two pixels.
        let paint = hex("00 00 00 01  00 00 00 00 00 04 00 02 00 00 00 00  e0 1c 03 ff  00 fc 03 e0")
        let copyRect = hex("00 00 00 01  00 01 00 00 00 03 00 01  00 00 00 01  00 00 00 00")
        let run = try XCTUnwrap(assertDecodes(paint + copyRect, width: 4, height: 2, format: .bits8))
        let red: UInt32 = 0xffff_0000, green: UInt32 = 0xff00_ff00, blue: UInt32 = 0xff00_00ff
        let black: UInt32 = 0xff00_0000, yellow: UInt32 = 0xffff_ff00
        // R R G B, and the second row as it was. A copy that walks left to
        // right one pixel at a time would give R R R R.
        XCTAssertEqual(run.canvas.pixels(), [red, red, green, blue, black, yellow, blue, red])
        XCTAssertEqual(run.completed, [PixelRect(x: 0, y: 0, width: 4, height: 2), PixelRect(x: 1, y: 0, width: 3, height: 1)])
        XCTAssertEqual(run.updatesEnded, 2)
    }

    func testTheWorkedExampleInTheOtherTwoFormats() throws {
        // The same picture and the same copy with the PIXELs of 16 and of
        // 32 bits: red, green, blue, white, black and yellow.
        let pictures: [(RFBPixelFormat, String)] = [
            (.bits16, "00 f8  e0 07  1f 00  ff ff   00 00  e0 ff  1f 00  00 f8"),
            (.bits32, "00 00 ff 00  00 ff 00 00  ff 00 00 00  ff ff ff 00   00 00 00 00  00 ff ff 00  ff 00 00 00  00 00 ff 00"),
        ]
        let red: UInt32 = 0xffff_0000, green: UInt32 = 0xff00_ff00, blue: UInt32 = 0xff00_00ff
        let black: UInt32 = 0xff00_0000, yellow: UInt32 = 0xffff_ff00
        for (format, picture) in pictures {
            let paint = hex("00 00 00 01  00 00 00 00 00 04 00 02 00 00 00 00") + hex(picture)
            let copyRect = hex("00 00 00 01  00 01 00 00 00 03 00 01  00 00 00 01  00 00 00 00")
            let run = try XCTUnwrap(assertDecodes(paint + copyRect, width: 4, height: 2, format: format))
            XCTAssertEqual(run.canvas.pixels(), [red, red, green, blue, black, yellow, blue, red], "\(format.bitsPerPixel) bits")
        }
    }

    // MARK: Overlap in every direction

    func testACopyThatOverlapsItsSourceInEveryDirection() {
        // The destination lies up to 3 pixels from the source in each
        // direction, 0 included: every way two equal rectangles can
        // overlap, and the copy onto itself.
        var generator = SplitMix64(seed: 7_300)
        for named in Self.clientFormats {
            let image = TestImage.noise(width: 20, height: 14, format: named.reference, using: &generator)
            let paint = painted(image, named.reference)
            for dy in -3...3 {
                for dx in -3...3 {
                    let stream = paint + TestEncoders.update([copy(to: 6 + dx, 4 + dy, 8, 6, from: 6, 4)]).bytes
                    assertDecodes(stream, width: 20, height: 14, format: named.format,
                                  chunkings: [.whole, .seeded(UInt64(abs(dx * 7 + dy)))], "\(named.name) by \(dx),\(dy)")
                }
            }
        }
    }

    func testAScreenScrolledUpAndDown() {
        // What a server sends when a page scrolls: nearly the whole
        // framebuffer, moved by a few rows, the source overlapping the
        // destination almost entirely.
        var generator = SplitMix64(seed: 7_301)
        let named = Self.clientFormats[0]
        let image = TestImage.noise(width: 33, height: 40, format: named.reference, using: &generator)
        let paint = painted(image, named.reference)
        for rows in [1, 5, 37] {
            let down = paint + TestEncoders.update([copy(to: 0, rows, 33, 40 - rows, from: 0, 0)]).bytes
            assertDecodes(down, width: 33, height: 40, format: named.format, chunkings: [.whole, .byteByByte], "down \(rows)")
            let up = paint + TestEncoders.update([copy(to: 0, 0, 33, 40 - rows, from: 0, rows)]).bytes
            assertDecodes(up, width: 33, height: 40, format: named.format, chunkings: [.whole, .byteByByte], "up \(rows)")
        }
    }

    func testCopiesAmongOtherRectanglesReadWhatEarlierOnesDrew() {
        // rfb.md 7.3: a CopyRect reads the framebuffer as it stands when it
        // is reached, including what earlier rectangles of the same update
        // drew.
        var generator = SplitMix64(seed: 7_302)
        for named in Self.clientFormats {
            let image = TestImage.noise(width: 24, height: 16, format: named.reference, using: &generator)
            var rectangles: [Encoded] = []
            for index in 0..<20 {
                let width = 1 + generator.below(12)
                let height = 1 + generator.below(8)
                let x = generator.below(24 - width + 1)
                let y = generator.below(16 - height + 1)
                if index % 3 == 0 {
                    let patch = TestImage.noise(width: width, height: height, format: named.reference, using: &generator)
                    rectangles.append(TestEncoders.rectangle(x: x, y: y, width: width, height: height, encoding: 0,
                                                             TestEncoders.raw(patch, format: named.reference)))
                } else {
                    rectangles.append(copy(to: x, y, width, height,
                                           from: generator.below(24 - width + 1), generator.below(16 - height + 1)))
                }
            }
            let stream = painted(image, named.reference) + TestEncoders.update(rectangles).bytes
            assertDecodes(stream, width: 24, height: 16, format: named.format, named.name)
        }
    }

    // MARK: Edges

    func testACopyOfNoSizeStillTakesItsFourBytes() throws {
        // rfb.md 7.1, rule 2.
        let image = TestImage(width: 4, height: 3, value: 0x1c)
        for (width, height) in [(0, 0), (0, 2), (3, 0)] {
            let stream = painted(image, .bits8) + TestEncoders.update([copy(to: 1, 1, width, height, from: 0, 0)]).bytes
                + hex("00 00 00 01  00 03 00 02 00 01 00 01 00 00 00 00  e0")
            let run = try XCTUnwrap(assertDecodes(stream, width: 4, height: 3, format: .bits8))
            XCTAssertEqual(run.updatesEnded, 3)
            XCTAssertEqual(run.canvas.pixel(3, 2), 0xffff_0000)
            XCTAssertEqual(run.canvas.pixel(1, 1), 0xff00_ff00)
        }
    }

    func testACopyToAndFromTheCornersOfTheFramebuffer() {
        var generator = SplitMix64(seed: 7_303)
        let named = Self.clientFormats[1]
        let image = TestImage.noise(width: 9, height: 7, format: named.reference, using: &generator)
        let paint = painted(image, named.reference)
        for (toX, toY, fromX, fromY) in [(0, 0, 6, 4), (6, 4, 0, 0), (6, 0, 0, 4), (0, 4, 6, 0)] {
            let stream = paint + TestEncoders.update([copy(to: toX, toY, 3, 3, from: fromX, fromY)]).bytes
            assertDecodes(stream, width: 9, height: 7, format: named.format, "\(fromX),\(fromY) to \(toX),\(toY)")
        }
    }

    func testASourceOutsideTheFramebufferIsRefusedAndNothingMoves() throws {
        // rfb.md 19, row 8: the framer's check, seen here from the pixels.
        let image = TestImage(width: 6, height: 4, value: 0x03)
        let paint = painted(image, .bits8)
        let stream = paint + TestEncoders.update([copy(to: 0, 0, 3, 2, from: 4, 3)]).bytes
        let run = try XCTUnwrap(assertRefuses(
            stream, with: .protocolError("CopyRect, rectangle 0,0 3x2: source 4,3 outside the 6x4 framebuffer"),
            width: 6, height: 4, format: .bits8))
        XCTAssertEqual(run.canvas.pixels(), [UInt32](repeating: 0xff00_00ff, count: 24))
    }

    // MARK: The decoder alone

    func testASourceOutsideTheSurfaceIsAFaultOfTheClientWhenTheFramerLetItThrough() throws {
        let guarded = try makeCanvas(width: 6, height: 4)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 3, height: 2))
        for (x, y) in [(4, 0), (0, 3), (-1, 0), (0, -1), (Int.max, 0), (0, Int.max), (Int.min, Int.min)] {
            XCTAssertEqual(thrownFailure { try CopyRect.apply(to: canvas, sourceX: x, sourceY: y) }, .internalError, "\(x),\(y)")
        }
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixels(), guarded.baseline)
    }
}
