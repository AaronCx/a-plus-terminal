import RemoteCore
import XCTest
@testable import PlusRFB

/// Raw (docs/protocol/rfb.md, section 7.2), through the framer and the
/// decoder, against the notes' worked example and the reference decoder.
final class RawDecoderTests: DecoderTestCase {
    private let red: UInt32 = 0xffff_0000
    private let green: UInt32 = 0xff00_ff00
    private let blue: UInt32 = 0xff00_00ff
    private let white: UInt32 = 0xffff_ffff

    // MARK: The notes' example

    func testTheWorkedExampleInTheThreeFormats() throws {
        // rfb.md 7.2: one rectangle at x 2, y 1, 2 by 2: red, green on the
        // first row and blue, white on the second, in a 6 by 4 framebuffer.
        let streams: [(RFBPixelFormat, String)] = [
            (.bits32, """
                00 00 00 01
                00 02 00 01 00 02 00 02 00 00 00 00
                00 00 ff 00  00 ff 00 00
                ff 00 00 00  ff ff ff 00
                """),
            (.bits16, """
                00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00
                00 f8  e0 07  1f 00  ff ff
                """),
            (.bits8, """
                00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00
                e0 1c 03 ff
                """),
        ]
        for (format, text) in streams {
            let stream = hex(text)
            XCTAssertEqual(stream.count, [32: 32, 16: 24, 8: 20][Int(format.bitsPerPixel)])
            let run = try XCTUnwrap(assertDecodes(stream, width: 6, height: 4, format: format))
            // Row 1 is ..RG.. and row 2 is ..BW..; everything else is
            // untouched.
            let pixels = run.canvas.pixels()
            XCTAssertEqual(Array(pixels[8...9]), [red, green], "\(format.bitsPerPixel) bits")
            XCTAssertEqual(Array(pixels[14...15]), [blue, white], "\(format.bitsPerPixel) bits")
            var untouched = pixels
            var before = run.canvas.baseline
            for index in [8, 9, 14, 15] {
                untouched[index] = 0
                before[index] = 0
            }
            XCTAssertEqual(untouched, before)
            XCTAssertEqual(run.completed, [PixelRect(x: 2, y: 1, width: 2, height: 2)])
            XCTAssertEqual(run.updatesEnded, 1)
        }
    }

    // MARK: Any picture, any format, any cut

    func testAnyPictureInEveryFormatEqualsTheReference() {
        var generator = SplitMix64(seed: 7_200)
        for named in Self.allFormats {
            for (width, height, x, y) in [(1, 1, 0, 0), (7, 5, 3, 2), (33, 9, 0, 0), (64, 3, 1, 4)] {
                let image = TestImage.noise(width: width, height: height, format: named.reference, using: &generator)
                let data = TestEncoders.raw(image, format: named.reference)
                XCTAssertEqual(data.bytes.count, width * height * named.format.bytesPerPixel)
                let stream = TestEncoders.update([
                    TestEncoders.rectangle(x: x, y: y, width: width, height: height, encoding: 0, data),
                ]).bytes
                assertDecodes(stream, width: x + width + 2, height: y + height + 1, format: named.format, named.name)
            }
        }
    }

    func testSeveralRectanglesThatOverlapAreStoredInTheOrderOfTheWire() {
        var generator = SplitMix64(seed: 7_201)
        for named in Self.clientFormats {
            var rectangles: [Encoded] = []
            for _ in 0..<12 {
                let width = 1 + generator.below(20)
                let height = 1 + generator.below(12)
                let x = generator.below(40 - width + 1)
                let y = generator.below(24 - height + 1)
                let image = TestImage.noise(width: width, height: height, format: named.reference, using: &generator)
                rectangles.append(TestEncoders.rectangle(x: x, y: y, width: width, height: height, encoding: 0,
                                                         TestEncoders.raw(image, format: named.reference)))
            }
            let run = assertDecodes(TestEncoders.update(rectangles).bytes, width: 40, height: 24, format: named.format,
                                    named.name)
            XCTAssertEqual(run?.completed.count, 12)
        }
    }

    func testTheFourthByteIsStoredAs255WhateverArrives() throws {
        // rfb.md 4.4: the byte that carries no colour is not always zero
        // on the wire. Here it is 0x5a, 0x00 and 0xff in turn.
        let stream = hex("""
            00 00 00 01  00 00 00 00 00 03 00 01 00 00 00 00
            10 20 30 5a  40 50 60 00  70 80 90 ff
            """)
        let run = try XCTUnwrap(assertDecodes(stream, width: 3, height: 1, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), [0xff30_2010, 0xff60_5040, 0xff90_8070])
    }

    func testAWholeFramebufferAndItsLastPixel() {
        // The rectangle is the framebuffer: its last pixel is the last
        // word before the guard page, or its first the first after one.
        var generator = SplitMix64(seed: 7_202)
        for named in Self.clientFormats {
            let image = TestImage.noise(width: 50, height: 21, format: named.reference, using: &generator)
            let stream = TestEncoders.update([
                TestEncoders.rectangle(x: 0, y: 0, width: 50, height: 21, encoding: 0,
                                       TestEncoders.raw(image, format: named.reference)),
            ]).bytes
            assertDecodes(stream, width: 50, height: 21, format: named.format, named.name)
        }
    }

    // MARK: No size

    func testARectangleOfNoWidthOrNoHeightDrawsNothing() throws {
        // rfb.md 7.1, rule 2: legal, and nothing follows the header.
        for (width, height) in [(0, 0), (0, 3), (4, 0)] {
            let stream = update([rectHeader(1, 1, width, height, 0)]) + hex("00 00 00 01 00 00 00 00 00 01 00 01 00 00 00 00 11 22 33 44")
            let run = try XCTUnwrap(assertDecodes(stream, width: 6, height: 4, format: .bits32))
            XCTAssertEqual(run.updatesEnded, 2)
            XCTAssertEqual(run.completed, [PixelRect(x: 1, y: 1, width: width, height: height),
                                           PixelRect(x: 0, y: 0, width: 1, height: 1)])
            XCTAssertEqual(run.canvas.pixel(0, 0), 0xff33_2211)
        }
    }

    // MARK: What the framer refuses, with nothing drawn

    func testARectangleOutsideTheFramebufferIsRefusedBeforeAnyPixel() throws {
        // rfb.md 7.1, rule 1; 19, row 7.
        let stream = update([rectHeader(5, 3, 2, 2, 0) + [UInt8](repeating: 0x77, count: 16)])
        let run = try XCTUnwrap(assertRefuses(
            stream, with: .protocolError("Raw, rectangle 5,3 2x2: outside the 6x4 framebuffer"),
            width: 6, height: 4, format: .bits32))
        XCTAssertEqual(run.canvas.pixels(), run.canvas.baseline)
        XCTAssertEqual(run.begun, [])
    }

    func testTheStreamEndingInsideARectangleShowsNothingAsComplete() throws {
        // 2 by 2 at 32 bits is 16 bytes; 9 arrive. Two pixels are stored,
        // the ninth byte waits, and no rectangle and no update has ended.
        let whole = hex("00 00 00 01  00 00 00 00 00 02 00 02 00 00 00 00  01 02 03 00  04 05 06 00  07 08 09 00  0a 0b 0c 00")
        for chunking in chunkings {
            let harness = try makeHarness(width: 2, height: 2, format: .bits32)
            XCTAssertNil(harness.play(Array(whole[..<25]), chunking: chunking))
            XCTAssertFalse(harness.isBetweenMessages)
            XCTAssertEqual(harness.completed, [])
            XCTAssertEqual(harness.updatesEnded, 0)
            XCTAssertEqual(Array(harness.canvas.pixels()[0...1]), [0xff03_0201, 0xff06_0504], "\(chunking)")
            XCTAssertEqual(Array(harness.canvas.pixels()[2...3]), Array(harness.canvas.baseline[2...3]), "\(chunking)")
            // The rest arrives: the rectangle and the update end.
            XCTAssertNil(harness.play(Array(whole[25...]), chunking: chunking))
            XCTAssertEqual(harness.completed, [PixelRect(x: 0, y: 0, width: 2, height: 2)])
            XCTAssertEqual(harness.updatesEnded, 1)
            XCTAssertEqual(harness.canvas.pixels(), [0xff03_0201, 0xff06_0504, 0xff09_0807, 0xff0c_0b0a])
        }
    }

    // MARK: The decoder alone: it counts what it stores

    /// A decoder with a canvas of its own size, one pixel in from every
    /// edge of the guarded memory.
    private struct Alone {
        var decoder: RawDecoder
        let scratch: DecodeScratch
        let guarded: GuardedCanvas
        let canvas: PixelCanvas

        mutating func feed(_ bytes: [UInt8]) throws {
            try bytes.withUnsafeBytes { try decoder.feed($0, into: canvas, using: scratch) }
        }
    }

    private func alone(width: Int, height: Int, format: RFBPixelFormat) throws -> Alone {
        let scratch = try XCTUnwrap(DecodeScratch(format: format))
        let guarded = try makeCanvas(width: width + 2, height: height + 2)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 1, y: 1, width: width, height: height))
        return Alone(decoder: RawDecoder(width: width, height: height, scratch: scratch), scratch: scratch,
                     guarded: guarded, canvas: canvas)
    }

    func testFinishFailsUnlessExactlyEveryPixelWasStored() throws {
        for named in Self.clientFormats {
            let size = named.format.bytesPerPixel
            var one = try alone(width: 3, height: 2, format: named.format)
            let bytes = [UInt8](repeating: 0x21, count: 6 * size)
            // Nothing yet.
            XCTAssertEqual(thrownFailure { try one.decoder.finish() }, .internalError, named.name)
            // All but one byte: the last pixel is cut.
            try one.feed(Array(bytes[..<(6 * size - 1)]))
            XCTAssertEqual(thrownFailure { try one.decoder.finish() }, .internalError, named.name)
            // The last byte.
            try one.feed(Array(bytes[(6 * size - 1)...]))
            XCTAssertNil(thrownFailure { try one.decoder.finish() }, named.name)
            // One byte more than the rectangle has.
            XCTAssertEqual(thrownFailure { try one.feed([0x21]) }, .internalError, named.name)
            one.guarded.framebuffer.endWriting()
            one.guarded.assertUnchanged(outside: [PixelRect(x: 1, y: 1, width: 3, height: 2)], named.name)
        }
    }

    func testADecoderForNoPixelsTakesNoByte() throws {
        var one = try alone(width: 0, height: 5, format: .bits32)
        XCTAssertNil(thrownFailure { try one.decoder.finish() })
        XCTAssertEqual(thrownFailure { try one.feed([1, 2, 3, 4]) }, .internalError)
        one.guarded.framebuffer.endWriting()
        XCTAssertEqual(one.guarded.pixels(), one.guarded.baseline)
    }

    func testACanvasOfAnotherSizeThanTheDecoderIsAFaultOfTheClientAndWritesNothingOutside() throws {
        // The decoder was made for 4 by 2, the canvas is 3 by 2: the first
        // row's fourth pixel has no place. Reported, and nothing is stored
        // past the canvas.
        let scratch = try XCTUnwrap(DecodeScratch(format: .bits32))
        let guarded = try makeCanvas(width: 5, height: 4)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 1, y: 1, width: 3, height: 2))
        var decoder = RawDecoder(width: 4, height: 2, scratch: scratch)
        let bytes = [UInt8](repeating: 0x33, count: 32)
        XCTAssertEqual(thrownFailure {
            try bytes.withUnsafeBytes { try decoder.feed($0, into: canvas, using: scratch) }
        }, .internalError)
        guarded.framebuffer.endWriting()
        guarded.assertUnchanged(outside: [PixelRect(x: 1, y: 1, width: 3, height: 2)])
    }
}
