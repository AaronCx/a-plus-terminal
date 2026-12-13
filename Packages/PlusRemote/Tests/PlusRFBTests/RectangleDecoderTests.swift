import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// `RectangleDecoder`, the one door to the decoders: what it does with a
/// rectangle's beginning, bytes and end, and that every call out of turn is
/// a fault of the client and never a crash. The decoders themselves have
/// tests of their own.
final class RectangleDecoderTests: DecoderTestCase {
    private func header(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ encoding: Int32) -> RectHeader {
        RectHeader(x: x, y: y, width: width, height: height, encoding: encoding)
    }

    private func feed(_ decoder: inout RectangleDecoder, _ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try decoder.feed($0) }
    }

    func testARawRectangleFromBeginningToEnd() throws {
        let guarded = try makeCanvas(width: 4, height: 3)
        var decoder = try RectangleDecoder(format: .bits8)
        XCTAssertFalse(decoder.isOpen)
        try decoder.begin(header(1, 1, 2, 1, 0), .raw(bytes: 2), on: guarded.framebuffer)
        XCTAssertTrue(decoder.isOpen)
        try feed(&decoder, [0xe0])
        try feed(&decoder, [0x03])
        XCTAssertEqual(try decoder.finish(), .pixels(PixelRect(x: 1, y: 1, width: 2, height: 1)))
        XCTAssertFalse(decoder.isOpen)
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixel(1, 1), 0xffff_0000)
        XCTAssertEqual(guarded.pixel(2, 1), 0xff00_00ff)
        guarded.assertUnchanged(outside: [PixelRect(x: 1, y: 1, width: 2, height: 1)])
    }

    func testBytesMayComeAsSlicesOfReceivedChunks() throws {
        // The form in which bytes travel between the stages: the slice is
        // read where it lies, at any offset of its chunk, and let go.
        let guarded = try makeCanvas(width: 2, height: 1)
        var decoder = try RectangleDecoder(format: .bits16)
        let ledger = ChunkLedger()
        try decoder.begin(header(0, 0, 2, 1, 0), .raw(bytes: 4), on: guarded.framebuffer)
        do {
            let chunk = Chunk(Data(hex("aa bb 00 f8 1f 00 cc"))[1...], ledger: ledger)
            try decoder.feed(chunk.whole.sub(1..<4))
            try decoder.feed(chunk.whole.sub(4..<5))
        }
        XCTAssertEqual(ledger.retained, 0)
        XCTAssertEqual(try decoder.finish(), .pixels(PixelRect(x: 0, y: 0, width: 2, height: 1)))
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixels(), [0xffff_0000, 0xff00_00ff])
        // A failure inside a slice comes out as it is.
        try decoder.begin(header(0, 0, 1, 1, 0), .raw(bytes: 2), on: guarded.framebuffer)
        let long = Chunk(Data([1, 2, 3]), ledger: ledger)
        XCTAssertEqual(thrownFailure { try decoder.feed(long.whole) }, .internalError)
        guarded.framebuffer.endWriting()
    }

    func testACopyRectIsDoneWhenItBeginsAndTakesNoBytes() throws {
        let guarded = try makeCanvas(width: 4, height: 1, patterned: false)
        guarded.write([0xff00_0001, 0xff00_0002, 0xff00_0003, 0xff00_0004])
        guarded.rebase()
        var decoder = try RectangleDecoder(format: .bits32)
        try decoder.begin(header(2, 0, 2, 1, 1), .copy(sourceX: 0, sourceY: 0), on: guarded.framebuffer)
        XCTAssertEqual(thrownFailure { try self.feed(&decoder, [0]) }, .internalError)
        XCTAssertEqual(try decoder.finish(), .pixels(PixelRect(x: 2, y: 0, width: 2, height: 1)))
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixels(), [0xff00_0001, 0xff00_0002, 0xff00_0001, 0xff00_0002])
    }

    func testAHextileRectangleAndItsCountOfLeftOutFills() throws {
        let guarded = try makeCanvas(width: 32, height: 1)
        var decoder = try RectangleDecoder(format: .bits8)
        // The first tile uses a background nobody gave; the second gives
        // one.
        try decoder.begin(header(0, 0, 32, 1, 5), .hextile, on: guarded.framebuffer)
        try feed(&decoder, [0x00, 0x02, 0x1c])
        XCTAssertEqual(try decoder.finish(), .pixels(PixelRect(x: 0, y: 0, width: 32, height: 1)))
        XCTAssertEqual(decoder.hextileViolations, 1)
        // The count is the connection's: a second rectangle adds to it.
        try decoder.begin(header(0, 0, 16, 1, 5), .hextile, on: guarded.framebuffer)
        try feed(&decoder, [0x08, 0x01, 0x00, 0x00])
        _ = try decoder.finish()
        XCTAssertEqual(decoder.hextileViolations, 3)
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixel(16, 0), 0xff00_ff00)
        XCTAssertEqual(guarded.pixel(0, 0), guarded.baseline[0])
    }

    func testAShapeFromBeginningToEnd() throws {
        var decoder = try RectangleDecoder(format: .bits8)
        try decoder.beginCursor(hotspotX: 9, hotspotY: 0, width: 2, height: 1)
        XCTAssertTrue(decoder.isOpen)
        try feed(&decoder, [0xff, 0x03, 0x40])
        XCTAssertEqual(try decoder.finish(),
                       .cursor(CursorPixels(width: 2, height: 1, hotspotX: 1, hotspotY: 0, bytes: [0, 0, 0, 0, 255, 0, 0, 255])))
        // The empty shape.
        try decoder.beginCursor(hotspotX: 0, hotspotY: 0, width: 0, height: 0)
        XCTAssertEqual(try decoder.finish(), .cursor(nil))
        // Above the limit the decoder was made with: the framer lets none
        // through, so this is a fault of the client.
        var limits = RFBLimits.standard
        limits.cursorSide = 2
        var strict = try RectangleDecoder(format: .bits8, limits: limits)
        XCTAssertEqual(thrownFailure { try strict.beginCursor(hotspotX: 0, hotspotY: 0, width: 3, height: 1) }, .internalError)
        XCTAssertFalse(strict.isOpen)
    }

    func testAResizeInTheMiddleOfAnUpdate() throws {
        // docs/protocol/rfb.md, section 8.2: a DesktopSize makes a new
        // surface that keeps the top-left part both sizes share and is
        // black elsewhere, and a rectangle that follows in the same update
        // is checked against the new size and drawn into the new surface.
        let before = rectHeader(0, 0, 2, 2, 0) + hex("01 02 03 04")
        let grow = rectHeader(0, 0, 5, 3, RFBNumbers.PseudoEncoding.desktopSize)
        let after = rectHeader(4, 2, 1, 1, 0) + hex("e0")
        let stream = update([before, grow, after])
        // The framebuffer starts as a real one does, opaque black: what a
        // resize copies has its 255 already.
        let run = try XCTUnwrap(assertDecodes(stream, width: 3, height: 2, format: .bits8, patterned: false))
        XCTAssertEqual(run.resizes, [RemotePixelSize(width: 5, height: 3)])
        XCTAssertEqual(run.canvas.width, 5)
        XCTAssertEqual(run.canvas.height, 3)
        let pixels = run.canvas.pixels()
        // What the first rectangle drew is kept, and the rest is black.
        XCTAssertEqual(pixels[0], run.earlier[0].pixel(0, 0))
        XCTAssertNotEqual(pixels[0], 0xff00_0000)
        XCTAssertEqual(pixels[1 * 5 + 1], run.earlier[0].pixel(1, 1))
        XCTAssertEqual(pixels[2], 0xff00_0000)
        XCTAssertEqual(pixels[3], 0xff00_0000)
        XCTAssertEqual(pixels[2 * 5 + 0], 0xff00_0000)
        XCTAssertEqual(pixels[2 * 5 + 4], 0xffff_0000)
        // The old surface is as the update left it before the resize.
        XCTAssertEqual(run.earlier.count, 1)
        // Smaller: the part that is left is kept.
        let shrink = update([rectHeader(0, 0, 3, 2, 0) + hex("01 02 03 04 05 06"),
                             rectHeader(0, 0, 2, 1, RFBNumbers.PseudoEncoding.desktopSize)])
        let small = try XCTUnwrap(assertDecodes(shrink, width: 3, height: 2, format: .bits8, patterned: false))
        XCTAssertEqual(small.canvas.pixels().count, 2)
        XCTAssertEqual(small.canvas.pixels(), Array(small.earlier[0].pixels()[..<2]))
        // A rectangle that fitted only the old size is refused after it.
        assertRefuses(update([rectHeader(0, 0, 2, 1, RFBNumbers.PseudoEncoding.desktopSize), rectHeader(2, 0, 1, 1, 0) + hex("e0")]),
                      with: .protocolError("Raw, rectangle 2,0 1x1: outside the 2x1 framebuffer"), width: 3, height: 2, format: .bits8)
    }

    func testEveryCallOutOfTurnIsAFaultOfTheClient() throws {
        let guarded = try makeCanvas(width: 4, height: 4)
        var decoder = try RectangleDecoder(format: .bits32)
        // Nothing is open.
        XCTAssertEqual(thrownFailure { try self.feed(&decoder, [1, 2, 3, 4]) }, .internalError)
        XCTAssertEqual(thrownFailure { _ = try decoder.finish() }, .internalError)
        // Something is open already.
        try decoder.begin(header(0, 0, 1, 1, 0), .raw(bytes: 4), on: guarded.framebuffer)
        XCTAssertEqual(thrownFailure { try decoder.begin(self.header(1, 1, 1, 1, 0), .raw(bytes: 4), on: guarded.framebuffer) },
                       .internalError)
        XCTAssertEqual(thrownFailure { try decoder.beginCursor(hotspotX: 0, hotspotY: 0, width: 1, height: 1) }, .internalError)
        // An end before the rectangle's last byte closes it all the same.
        XCTAssertEqual(thrownFailure { _ = try decoder.finish() }, .internalError)
        XCTAssertFalse(decoder.isOpen)
        // A rectangle outside the framebuffer, which the framer never
        // passes on.
        XCTAssertEqual(thrownFailure { try decoder.begin(self.header(3, 3, 2, 2, 0), .raw(bytes: 16), on: guarded.framebuffer) },
                       .internalError)
        XCTAssertFalse(decoder.isOpen)
        guarded.framebuffer.endWriting()
        XCTAssertEqual(guarded.pixels(), guarded.baseline)
    }

    func testZRLERectanglesShareOneStreamFromTheFirstToTheLast() throws {
        // The connection's one zlib stream is made at the first ZRLE
        // rectangle and lives on: the second rectangle's bytes begin in
        // the middle of it.
        let guarded = try makeCanvas(width: 4, height: 2)
        var decoder = try RectangleDecoder(format: .bits32)
        let server = ZRLEStream(.stored)
        for (x, tile, colour) in [(0, "01 00 00 ff", UInt32(0xffff_0000)), (2, "01 ff 00 00", 0xff00_00ff)] {
            let data = server.compress(hex(tile))
            try decoder.begin(header(x, 0, 2, 2, 16), .zrle(compressed: data.count), on: guarded.framebuffer)
            try feed(&decoder, Array(data.prefix(3)))
            try feed(&decoder, Array(data.dropFirst(3)))
            XCTAssertEqual(try decoder.finish(), .pixels(PixelRect(x: x, y: 0, width: 2, height: 2)))
            XCTAssertEqual(guarded.pixel(x, 0), colour)
            XCTAssertEqual(guarded.pixel(x + 1, 1), colour)
        }
        // An end before the last of the bytes the plan announced.
        try decoder.begin(header(0, 0, 1, 1, 16), .zrle(compressed: 9), on: guarded.framebuffer)
        XCTAssertEqual(thrownFailure { _ = try decoder.finish() }, .internalError)
        guarded.framebuffer.endWriting()
    }

    func testNoDecoderForAFormatTheClientCannotDecode() {
        var mapped = RFBPixelFormat.bits8
        mapped.trueColour = false
        XCTAssertEqual(thrownFailure { _ = try RectangleDecoder(format: mapped) }, .internalError)
    }
}
