import RemoteCore
import XCTest
@testable import PlusRFB

/// `PixelCanvas`, the only code that stores into pixel memory, and
/// `PixelLayout`, which turns the wire's pixels into the words it stores.
/// Every place is checked against the rectangle before memory is touched,
/// whatever the numbers are; a check that fails writes nothing.
final class PixelCanvasTests: DecoderTestCase {
    /// A canvas of 4 by 3 at 2,1 in guarded memory of 8 by 6.
    private func small(atStart: Bool = false) throws -> (GuardedCanvas, PixelCanvas) {
        let guarded = try makeCanvas(width: 8, height: 6, atStart: atStart)
        let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 2, y: 1, width: 4, height: 3))
        return (guarded, canvas)
    }

    private let inside = [PixelRect(x: 2, y: 1, width: 4, height: 3)]

    /// The fault a body ends with, or nil when it throws nothing.
    private func fault(file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) -> PixelFault? {
        do {
            try body()
            return nil
        } catch let fault as PixelFault {
            return fault
        } catch {
            XCTFail("threw \(error), which is not a PixelFault", file: file, line: line)
            return nil
        }
    }

    // MARK: Every place is checked

    func testAPlaceOutsideTheRectangleIsRefusedAndNothingIsWritten() throws {
        for atStart in [false, true] {
            let (guarded, canvas) = try small(atStart: atStart)
            XCTAssertEqual(canvas.width, 4)
            XCTAssertEqual(canvas.height, 3)
            let far = [Int.max, Int.min, Int.max - 1, -1]
            // Rows and parts of rows.
            for y in [-1, 3, 4] + far { XCTAssertEqual(fault { _ = try canvas.row(y) }, .outsideCanvas, "row \(y)") }
            for (y, x, count) in [(0, -1, 1), (0, 4, 1), (0, 1, 4), (0, 0, 5), (3, 0, 1), (-1, 0, 1), (0, 0, -1),
                                  (0, 5, 0), (0, Int.max, 1), (0, 1, Int.max), (0, Int.max, Int.max), (Int.max, 0, 1),
                                  (0, Int.min, 1), (0, 0, Int.min), (Int.min, Int.min, Int.min)] {
                XCTAssertEqual(fault { _ = try canvas.span(row: y, from: x, count: count) }, .outsideCanvas, "span \(y) \(x) \(count)")
                XCTAssertEqual(fault { try canvas.copyRow(y, x: x, fromWire32: [UInt8](repeating: 9, count: 64), pixels: count) },
                               .outsideCanvas, "copyRow \(y) \(x) \(count)")
            }
            // Fills and parts.
            for (x, y, width, height) in [(-1, 0, 1, 1), (0, -1, 1, 1), (0, 0, 5, 1), (0, 0, 1, 4), (1, 0, 4, 1), (0, 1, 1, 3),
                                          (4, 0, 1, 1), (0, 3, 1, 1), (0, 0, -1, 1), (0, 0, 1, -1), (5, 0, 0, 0), (0, 4, 0, 0),
                                          (Int.max, 0, 1, 1), (0, Int.max, 1, 1), (0, 0, Int.max, 1), (0, 0, 1, Int.max),
                                          (Int.max, Int.max, Int.max, Int.max), (Int.min, Int.min, Int.min, Int.min),
                                          (1, 1, Int.max, Int.max)] {
                XCTAssertEqual(fault { try canvas.fill(x: x, y: y, width: width, height: height, 0x123456) }, .outsideCanvas,
                               "fill \(x) \(y) \(width) \(height)")
                XCTAssertEqual(fault { _ = try canvas.part(x: x, y: y, width: width, height: height) }, .outsideCanvas,
                               "part \(x) \(y) \(width) \(height)")
            }
            // Runs: 12 pixels in all.
            for (index, count) in [(-1, 1), (12, 1), (0, 13), (11, 2), (0, -1), (13, 0), (Int.max, 1), (0, Int.max),
                                   (Int.max, Int.max), (Int.min, 1), (1, Int.min)] {
                XCTAssertEqual(fault { try canvas.fillRun(from: index, count: count, 0x123456) }, .outsideCanvas,
                               "run \(index) \(count)")
            }
            // A move from a source that is not inside the surface, which is
            // 8 by 6.
            for (x, y) in [(5, 0), (0, 4), (-1, 0), (0, -1), (Int.max, 0), (0, Int.max), (Int.min, 0)] {
                XCTAssertEqual(fault { try canvas.move(fromX: x, y: y) }, .outsideCanvas, "move \(x) \(y)")
            }
            // A mask for a row that is not there.
            for y in [-1, 3] + far {
                XCTAssertEqual(fault {
                    try [UInt8(0)].withUnsafeBytes { bits in try canvas.mask(row: y, bits: bits) }
                }, .outsideCanvas, "mask \(y)")
            }
            guarded.framebuffer.endWriting()
            XCTAssertEqual(guarded.pixels(), guarded.baseline, "atStart \(atStart)")
        }
    }

    func testThePlacesAtTheEdgesAreAllowed() throws {
        let (guarded, canvas) = try small()
        for y in 0..<3 { XCTAssertNil(fault { _ = try canvas.row(y) }) }
        // Nothing at all, at the far corner.
        XCTAssertNil(fault { _ = try canvas.span(row: 2, from: 4, count: 0) })
        XCTAssertNil(fault { try canvas.fill(x: 4, y: 3, width: 0, height: 0, 1) })
        XCTAssertNil(fault { try canvas.fillRun(from: 12, count: 0, 1) })
        XCTAssertNil(fault { _ = try canvas.part(x: 4, y: 3, width: 0, height: 0) })
        // Everything.
        XCTAssertNil(fault { try canvas.fill(x: 0, y: 0, width: 4, height: 3, 0x0a0b0c) })
        XCTAssertNil(fault { try canvas.fillRun(from: 0, count: 12, 0x0a0b0c) })
        guarded.framebuffer.endWriting()
        guarded.assertUnchanged(outside: inside)
        let pixels = guarded.pixels()
        for y in 1..<4 {
            for x in 2..<6 { XCTAssertEqual(pixels[y * 8 + x], 0xff0a_0b0c) }
        }
    }

    func testNoCanvasForARectangleOutsideItsSurfaceOrForMemoryThatCannotHoldWords() {
        let memory = UnsafeMutableRawPointer.allocate(byteCount: 8 * 6 * 4 + 8, alignment: 16)
        defer { memory.deallocate() }
        XCTAssertNotNil(PixelCanvas(surface: memory, width: 8, height: 6, rect: PixelRect(x: 0, y: 0, width: 8, height: 6)))
        XCTAssertNotNil(PixelCanvas(surface: memory, width: 8, height: 6, rect: PixelRect(x: 8, y: 6, width: 0, height: 0)))
        for rect in [PixelRect(x: 0, y: 0, width: 9, height: 1), PixelRect(x: 1, y: 0, width: 8, height: 1),
                     PixelRect(x: 0, y: 6, width: 1, height: 1), PixelRect(x: -1, y: 0, width: 1, height: 1),
                     PixelRect(x: 0, y: 0, width: -1, height: 1), PixelRect(x: Int.max, y: 0, width: 1, height: 1),
                     PixelRect(x: 0, y: 0, width: Int.max, height: Int.max)] {
            XCTAssertNil(PixelCanvas(surface: memory, width: 8, height: 6, rect: rect), "\(rect)")
        }
        let nothing = PixelRect(x: 0, y: 0, width: 0, height: 0)
        // A surface whose size is not one.
        XCTAssertNil(PixelCanvas(surface: memory, width: -1, height: 6, rect: nothing))
        XCTAssertNil(PixelCanvas(surface: memory, width: 8, height: -1, rect: nothing))
        XCTAssertNil(PixelCanvas(surface: memory, width: Int.max, height: Int.max, rect: nothing))
        XCTAssertNil(PixelCanvas(surface: memory, width: Int.max / 2, height: 2, rect: nothing))
        // An address at which no word may lie.
        for offset in 1...3 {
            XCTAssertNil(PixelCanvas(surface: memory + offset, width: 8, height: 6, rect: nothing))
        }
    }

    // MARK: Stores

    func testAFillStoresItsPartAndPuts255OnTop() throws {
        let (guarded, canvas) = try small()
        try canvas.fill(x: 1, y: 1, width: 2, height: 2, 0x0012_3456)
        try canvas.fill(x: 3, y: 0, width: 1, height: 1, 0x7fab_cdef)
        guarded.framebuffer.endWriting()
        var expected = guarded.baseline
        for (x, y) in [(3, 2), (4, 2), (3, 3), (4, 3)] { expected[y * 8 + x] = 0xff12_3456 }
        expected[1 * 8 + 5] = 0xffab_cdef
        XCTAssertEqual(guarded.pixels(), expected)
    }

    func testARunGoesOnAtTheLeftOfTheNextRow() throws {
        let (guarded, canvas) = try small()
        // Pixels 3 to 8 of the rectangle: the last of row 0, all of row 1,
        // the first of row 2.
        try canvas.fillRun(from: 3, count: 6, 0x0000_00aa)
        try canvas.fillRun(from: 11, count: 1, 0x0000_00bb)
        guarded.framebuffer.endWriting()
        var expected = guarded.baseline
        for (x, y) in [(5, 1), (2, 2), (3, 2), (4, 2), (5, 2), (2, 3)] { expected[y * 8 + x] = 0xff00_00aa }
        expected[3 * 8 + 5] = 0xff00_00bb
        XCTAssertEqual(guarded.pixels(), expected)
    }

    func testACopiedRowGets255WhateverItsFourthBytesWere() throws {
        let (guarded, canvas) = try small()
        let source: [UInt8] = [0xee, 1, 2, 3, 0, 4, 5, 6, 0xff, 7, 8, 9, 0x80]
        // From an address that is not a multiple of 4: pixels are read
        // where a chunk happens to hold them.
        try source.withUnsafeBytes { bytes in
            try canvas.copyRow(2, x: 1, fromWire32: bytes.baseAddress.unsafelyUnwrapped + 1, pixels: 3)
        }
        guarded.framebuffer.endWriting()
        var expected = guarded.baseline
        expected[3 * 8 + 3] = 0xff03_0201
        expected[3 * 8 + 4] = 0xff06_0504
        expected[3 * 8 + 5] = 0xff09_0807
        XCTAssertEqual(guarded.pixels(), expected)
    }

    func testAPartIsACanvasOfItsOwnAndStaysInsideItself() throws {
        let (guarded, canvas) = try small()
        let part = try canvas.part(x: 1, y: 1, width: 3, height: 2)
        XCTAssertEqual(part.width, 3)
        XCTAssertEqual(part.height, 2)
        try part.fill(x: 0, y: 0, width: 3, height: 2, 0x0000_0011)
        // A part of the part: its last pixel.
        let corner = try part.part(x: 2, y: 1, width: 1, height: 1)
        try corner.fill(x: 0, y: 0, width: 1, height: 1, 0x0000_0022)
        XCTAssertEqual(fault { try part.fill(x: 0, y: 0, width: 4, height: 1, 0) }, .outsideCanvas)
        XCTAssertEqual(fault { _ = try part.row(2) }, .outsideCanvas)
        XCTAssertEqual(fault { try corner.fillRun(from: 0, count: 2, 0) }, .outsideCanvas)
        guarded.framebuffer.endWriting()
        var expected = guarded.baseline
        for (x, y) in [(3, 2), (4, 2), (5, 2), (3, 3), (4, 3)] { expected[y * 8 + x] = 0xff00_0011 }
        expected[3 * 8 + 5] = 0xff00_0022
        XCTAssertEqual(guarded.pixels(), expected)
    }

    func testAMoveReadsTheWholeSourceFirst() throws {
        // The canvas is the destination; the source is given in the
        // surface's pixels and may lie anywhere in it, also over the
        // destination.
        for (sourceX, sourceY) in [(2, 1), (0, 0), (4, 3), (3, 1), (1, 1), (2, 2), (2, 0), (3, 2), (1, 0)] {
            let (guarded, canvas) = try small()
            let before = guarded.baseline
            try canvas.move(fromX: sourceX, y: sourceY)
            guarded.framebuffer.endWriting()
            var expected = before
            for y in 0..<3 {
                for x in 0..<4 { expected[(1 + y) * 8 + 2 + x] = before[(sourceY + y) * 8 + sourceX + x] }
            }
            XCTAssertEqual(guarded.pixels(), expected, "from \(sourceX),\(sourceY)")
            // The pattern's fourth byte is not 255 and a move copies what
            // is there: the canvas goes back to what it was, so that the
            // check after the test sees no pixel stored without it.
            guarded.write(before)
        }
    }

    func testAMaskClearsWhatItsBitsLeaveOut() throws {
        // A shape of 10 by 1 in memory of its own: one row of the mask is
        // two bytes, the leftmost pixel in the most significant bit.
        var words = [UInt32](repeating: 0xff12_3456, count: 10)
        try words.withUnsafeMutableBytes { memory in
            let canvas = try XCTUnwrap(PixelCanvas(surface: memory.baseAddress.unsafelyUnwrapped, width: 10, height: 1,
                                                   rect: PixelRect(x: 0, y: 0, width: 10, height: 1)))
            try [UInt8(0b1010_0001), 0b0111_1111].withUnsafeBytes { bits in try canvas.mask(row: 0, bits: bits) }
            // One byte where two are needed.
            XCTAssertEqual(fault {
                try [UInt8(0xff)].withUnsafeBytes { bits in try canvas.mask(row: 0, bits: bits) }
            }, .outsideInput)
        }
        let kept: UInt32 = 0xff12_3456
        XCTAssertEqual(words, [kept, 0, kept, 0, 0, 0, 0, kept, 0, kept])
    }

    // MARK: From the wire's pixels to words

    func testStoringPixelsOfEveryFormatGivesTheFormatsOwnColours() throws {
        var generator = SplitMix64(seed: 7_100)
        for named in Self.allFormats {
            let scratch = try XCTUnwrap(DecodeScratch(format: named.format), named.name)
            let size = named.format.bytesPerPixel
            // Every value of an 8-bit and of a 16-bit pixel; 4,096 drawn
            // ones of a 32-bit pixel.
            let count = size == 1 ? 256 : size == 2 ? 65_536 : 4_096
            var bytes: [UInt8] = [0x99]
            var expected: [UInt32] = []
            for index in 0..<count {
                let value = size == 4 ? generator.below(1 << 32) : index
                let pixel = named.reference.pixel(ofValue: value)
                bytes += pixel
                // The reference decoder's arithmetic, and the client's own,
                // which the notes' vectors pin elsewhere.
                expected.append(named.reference.word(ofValue: value))
                XCTAssertEqual(named.format.pixelValue(wire: pixel).map(named.format.word(ofPixelValue:)), expected.last, named.name)
            }
            let guarded = try makeCanvas(width: 256, height: count / 256)
            let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 256, height: count / 256))
            try bytes.withUnsafeBytes { all in
                // From the byte after the first: an address that is not a
                // multiple of the pixel's size.
                let wire = UnsafeRawBufferPointer(rebasing: all[1...])
                for row in 0..<(count / 256) {
                    try canvas.store(row: row, from: 0, pixels: 256,
                                     wire: UnsafeRawBufferPointer(rebasing: wire[(row * 256 * size)...]), scratch.layout)
                }
                // A single pixel through the same door the fills use.
                for index in stride(from: 0, to: count, by: 97) {
                    let pixel = wire.baseAddress.unsafelyUnwrapped + index * size
                    XCTAssertEqual(scratch.layout.word(pixelAt: pixel), expected[index], "\(named.name) pixel \(index)")
                }
            }
            guarded.framebuffer.endWriting()
            assertSamePixels(guarded.pixels(), expected, width: 256, named.name)
        }
    }

    func testThePureColoursOfTheNotes() throws {
        // rfb.md 4.4: red, green, blue and white in the three formats.
        let red: UInt32 = 0xffff_0000, green: UInt32 = 0xff00_ff00, blue: UInt32 = 0xff00_00ff, white: UInt32 = 0xffff_ffff
        let vectors: [(RFBPixelFormat, String)] = [
            (.bits32, "00 00 ff 00  00 ff 00 00  ff 00 00 00  ff ff ff 00"),
            (.bits16, "00 f8  e0 07  1f 00  ff ff"),
            (.bits8, "e0 1c 03 ff"),
        ]
        for (format, text) in vectors {
            let scratch = try XCTUnwrap(DecodeScratch(format: format))
            let guarded = try makeCanvas(width: 4, height: 1)
            let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 4, height: 1))
            try hex(text).withUnsafeBytes { try canvas.store(row: 0, from: 0, pixels: 4, wire: $0, scratch.layout) }
            guarded.framebuffer.endWriting()
            XCTAssertEqual(guarded.pixels(), [red, green, blue, white], "\(format.bitsPerPixel) bits")
        }
    }

    func testACompactPixelOfEveryFormatGivesTheFormatsOwnColours() throws {
        // rfb.md 7.5: three bytes where the format allows, in the order the
        // whole pixel has on the wire, and the PIXEL itself otherwise.
        var generator = SplitMix64(seed: 7_101)
        for named in Self.allFormats {
            let scratch = try XCTUnwrap(DecodeScratch(format: named.format), named.name)
            XCTAssertEqual(scratch.layout.cpixelBytes, named.reference.bytesPerCPixel, named.name)
            XCTAssertEqual(scratch.layout.bytesPerPixel, named.reference.bytesPerPixel, named.name)
            for _ in 0..<2_000 {
                let value = generator.below(named.format.bitsPerPixel == 32 ? 1 << 32 : 1 << Int(named.format.bitsPerPixel))
                let compact = named.reference.cpixel(ofValue: value)
                XCTAssertEqual(compact.count, scratch.layout.cpixelBytes, named.name)
                let expected = named.reference.word(ofValue: named.reference.value(ofCPixel: compact))
                let got = ([0x99] + compact).withUnsafeBytes { scratch.layout.word(cpixelAt: $0.baseAddress.unsafelyUnwrapped + 1) }
                XCTAssertEqual(got, expected, "\(named.name) value \(value)")
            }
        }
        // The orders of the notes' table, for red in each: a CPIXEL of our
        // own 32-bit format is blue, green, red.
        let red: UInt32 = 0xffff_0000
        for (name, bytes) in [("32 bits", "00 00 ff"), ("32 bits big-endian", "ff 00 00"),
                              ("32 bits, shifts 24 16 8", "00 00 ff"), ("32 bits, shifts 24 16 8, big-endian", "ff 00 00")] {
            let named = try XCTUnwrap(Self.allFormats.first { $0.name == name })
            let scratch = try XCTUnwrap(DecodeScratch(format: named.format))
            XCTAssertEqual(hex(bytes).withUnsafeBytes { scratch.layout.word(cpixelAt: $0.baseAddress.unsafelyUnwrapped) }, red, name)
        }
    }

    func testStoringMorePixelsThanTheBytesHoldIsRefused() throws {
        for named in Self.allFormats {
            let scratch = try XCTUnwrap(DecodeScratch(format: named.format))
            let guarded = try makeCanvas(width: 4, height: 1)
            let canvas = try guarded.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 4, height: 1))
            let bytes = [UInt8](repeating: 7, count: 4 * named.format.bytesPerPixel - 1)
            XCTAssertEqual(fault {
                try bytes.withUnsafeBytes { wire in
                    try canvas.store(row: 0, from: 0, pixels: 4, wire: wire, scratch.layout)
                }
            }, .outsideInput, named.name)
            // No pixels need no bytes.
            XCTAssertNil(fault {
                try canvas.store(row: 0, from: 4, pixels: 0, wire: UnsafeRawBufferPointer(start: nil, count: 0), scratch.layout)
            }, named.name)
            guarded.framebuffer.endWriting()
            XCTAssertEqual(guarded.pixels(), guarded.baseline, named.name)
        }
    }

    // MARK: Faults become failures

    func testAFaultOfTheClientIsAnInternalErrorAndAFaultOfTheHostNamesItsNumbers() {
        XCTAssertEqual(PixelFault.outsideCanvas.failure("Raw"), .internalError)
        XCTAssertEqual(PixelFault.outsideInput.failure("Hextile"), .internalError)
        XCTAssertEqual(PixelFault.hextileSubrectangle(x: 2, y: 0, width: 1, height: 3, tileWidth: 16, tileHeight: 2).failure("Hextile"),
                       .protocolError("Hextile: subrectangle 2,0 1x3 outside its 16x2 tile"))
        XCTAssertEqual(PixelFault.zrleSubencoding(17).failure("ZRLE"), .protocolError("ZRLE: subencoding 17"))
        XCTAssertEqual(PixelFault.zrlePaletteIndex(index: 7, size: 3).failure("ZRLE"),
                       .protocolError("ZRLE: palette index 7 in a palette of 3"))
        XCTAssertEqual(PixelFault.zrleRun(length: 19, left: 18).failure("ZRLE"),
                       .protocolError("ZRLE: a run of 19 pixels where 18 are left in its tile"))
    }
}
