// A surface pixel is blue, green, red and a fourth byte, in that order in
// memory. The loops here read and store pixels as whole 32-bit words in the
// machine's own byte order, which is that layout only on a little-endian
// machine. Every machine this package is built for is one; another would
// have to swap, and must not build until its loops do.
#if !_endian(little)
#error("PlusRFB stores pixels as machine words and needs a little-endian machine")
#endif

/// What a pixel loop found wrong, as numbers.
///
/// The loops that touch pixels are marked so that the compiler refuses them
/// if anything in them can allocate memory. A loop like that cannot make an
/// `RFBFailure`, whose detail is a string: it throws one of these, and its
/// caller, which is not such a loop, makes the failure.
enum PixelFault: Error, Equatable, Sendable {
    /// A row, a fill or a move that does not lie inside the canvas it was
    /// asked of. A decoder asked for memory that is not its rectangle's:
    /// two parts of the client disagree, and the host is not at fault.
    case outsideCanvas
    /// A loop was about to read past the bytes it was given, or used
    /// another number of bytes than its caller had counted. The client's
    /// fault as well.
    case outsideInput
    /// Hextile: a subrectangle that does not lie inside its tile
    /// (docs/protocol/rfb.md, section 19, row 10).
    case hextileSubrectangle(x: Int, y: Int, width: Int, height: Int, tileWidth: Int, tileHeight: Int)
    /// ZRLE: a subencoding that is unused or not allowed (rfb.md 7.6; 19,
    /// row 12).
    case zrleSubencoding(Int)
    /// ZRLE: a palette index at or beyond the palette's size.
    case zrlePaletteIndex(index: Int, size: Int)
    /// ZRLE: a run of more pixels than its tile has left.
    case zrleRun(length: Int, left: Int)

    /// The failure this becomes. `encoding` names the decoder for the
    /// detail, which holds numbers the client parsed and never bytes of the
    /// stream.
    func failure(_ encoding: String) -> RFBFailure {
        switch self {
        case .outsideCanvas, .outsideInput:
            return .internalError
        case .hextileSubrectangle(let x, let y, let width, let height, let tileWidth, let tileHeight):
            return .protocolError("\(encoding): subrectangle \(x),\(y) \(width)x\(height) outside its \(tileWidth)x\(tileHeight) tile")
        case .zrleSubencoding(let number):
            return .protocolError("\(encoding): subencoding \(number)")
        case .zrlePaletteIndex(let index, let size):
            return .protocolError("\(encoding): palette index \(index) in a palette of \(size)")
        case .zrleRun(let length, let left):
            return .protocolError("\(encoding): a run of \(length) pixels where \(left) are left in its tile")
        }
    }
}

/// How the pixels of the format in force become words of the surface: what
/// the pixel loops need of a format, as plain numbers and one pointer, so
/// that a loop is handed no object and no array.
///
/// A surface word is blue in bits 0 to 7, green in bits 8 to 15, red in bits
/// 16 to 23 and 255 in bits 24 to 31 (rfb.md 4.4). Everything here gives
/// words with that 255.
///
/// The table a layout points at belongs to the `DecodeScratch` that made
/// the layout, and lives as long as it.
struct PixelLayout {
    /// The colour fields of a 32-bit format that is not the surface's own.
    struct Channels {
        let bigEndian: Bool
        /// A 3-byte CPIXEL is the low three bytes of the pixel value.
        let cpixelIsLowThree: Bool
        let redShift: UInt32
        let greenShift: UInt32
        let blueShift: UInt32
        let redMax: UInt32
        let greenMax: UInt32
        let blueMax: UInt32
    }

    enum Kind {
        /// 32 bits whose bytes on the wire are the surface's bytes: blue,
        /// green, red and a byte that is not used. The client's own 32-bit
        /// format.
        case direct
        /// 8 bits: the byte is the index into 256 words.
        case table8(UnsafePointer<UInt32>)
        /// 16 bits: the two bytes, the first lowest, are the index into
        /// 65,536 words. The table was built for the format's byte order.
        case table16(UnsafePointer<UInt32>)
        /// Any other 32-bit format: each colour is shifted down, masked and
        /// widened, pixel by pixel. No format the client asks for needs it.
        case computed(Channels)
    }

    let kind: Kind
    /// Bytes of one PIXEL: 1, 2 or 4.
    let bytesPerPixel: Int
    /// Bytes of one CPIXEL, ZRLE's compact pixel: 1 to 4 (rfb.md 7.5).
    let cpixelBytes: Int

    /// The layout of a format, or nil for one the client cannot decode.
    /// `table` holds `format.wordTable()` for a format of 8 or 16 bits.
    init?(format: RFBPixelFormat, table: UnsafePointer<UInt32>?) {
        guard format.isDecodable else { return nil }
        bytesPerPixel = format.bytesPerPixel
        cpixelBytes = format.cpixelBytes
        switch format.bitsPerPixel {
        case 8:
            guard let table else { return nil }
            kind = .table8(table)
        case 16:
            guard let table else { return nil }
            kind = .table16(table)
        default:
            if !format.bigEndian, format.redMax == 255, format.greenMax == 255, format.blueMax == 255,
               format.redShift == 16, format.greenShift == 8, format.blueShift == 0 {
                kind = .direct
            } else {
                kind = .computed(Channels(
                    bigEndian: format.bigEndian, cpixelIsLowThree: format.cpixelIsLowThree,
                    redShift: UInt32(format.redShift), greenShift: UInt32(format.greenShift),
                    blueShift: UInt32(format.blueShift), redMax: UInt32(format.redMax),
                    greenMax: UInt32(format.greenMax), blueMax: UInt32(format.blueMax)))
            }
        }
    }

    /// The word of the PIXEL whose `bytesPerPixel` bytes begin at `source`.
    @_noAllocation
    @inline(__always)
    func word(pixelAt source: UnsafeRawPointer) -> UInt32 {
        switch kind {
        case .direct:
            return source.loadUnaligned(as: UInt32.self) | 0xff00_0000
        case .table8(let table):
            return table[Int(source.load(as: UInt8.self))]
        case .table16(let table):
            return table[Int(source.loadUnaligned(as: UInt16.self))]
        case .computed(let channels):
            return PixelLayout.word(ofLoaded: source.loadUnaligned(as: UInt32.self), channels)
        }
    }

    /// The word of the CPIXEL whose `cpixelBytes` bytes begin at `source`.
    /// A CPIXEL of three bytes is the pixel without the byte that carries
    /// no colour, in the order the whole pixel has on the wire (rfb.md
    /// 7.5).
    @_noAllocation
    @inline(__always)
    func word(cpixelAt source: UnsafeRawPointer) -> UInt32 {
        guard cpixelBytes == 3, bytesPerPixel == 4 else { return word(pixelAt: source) }
        let first = UInt32(source.load(as: UInt8.self))
        let second = UInt32(source.load(fromByteOffset: 1, as: UInt8.self))
        let third = UInt32(source.load(fromByteOffset: 2, as: UInt8.self))
        switch kind {
        case .computed(let channels):
            let value: UInt32
            switch (channels.cpixelIsLowThree, channels.bigEndian) {
            case (true, false): value = first | second << 8 | third << 16
            case (true, true): value = first << 16 | second << 8 | third
            case (false, false): value = first << 8 | second << 16 | third << 24
            case (false, true): value = first << 24 | second << 16 | third << 8
            }
            return PixelLayout.word(ofValue: value, channels)
        case .direct, .table8, .table16:
            // The surface's own format: blue, green, red.
            return first | second << 8 | third << 16 | 0xff00_0000
        }
    }

    /// The word of a 32-bit pixel whose four bytes were loaded with the
    /// first byte lowest.
    @_noAllocation
    @inline(__always)
    fileprivate static func word(ofLoaded loaded: UInt32, _ channels: Channels) -> UInt32 {
        word(ofValue: channels.bigEndian ? loaded.byteSwapped : loaded, channels)
    }

    /// rfb.md 4.2 and 4.4: each colour is shifted down, masked with its
    /// maximum and widened to 8 bits by rounding.
    @_noAllocation
    @inline(__always)
    private static func word(ofValue value: UInt32, _ channels: Channels) -> UInt32 {
        let red = widen((value >> channels.redShift) & channels.redMax, channels.redMax)
        let green = widen((value >> channels.greenShift) & channels.greenMax, channels.greenMax)
        let blue = widen((value >> channels.blueShift) & channels.blueMax, channels.blueMax)
        return 0xff00_0000 | red << 16 | green << 8 | blue
    }

    /// `(c * 255 + max / 2) / max`. A maximum is 16 bits on the wire and
    /// the colour was masked with it, so the product stays under 2^24.
    @_noAllocation
    @inline(__always)
    private static func widen(_ colour: UInt32, _ max: UInt32) -> UInt32 {
        if max == 255 { return colour }
        if max == 0 { return 0 }
        return (colour &* 255 &+ max / 2) / max
    }
}

/// One rectangle of a surface: the only code that stores into pixel memory.
///
/// A decoder never works out an address in the surface by itself. It asks
/// its canvas for a row or a part of one, for a fill or for a move, in
/// numbers that count from the rectangle's own top-left corner; the canvas
/// checks the numbers against the rectangle and only then touches memory.
/// The checks are made once for each row, fill or move, never for each
/// pixel. A number that fails throws `PixelFault.outsideCanvas`, and nothing
/// is written.
///
/// Every word a canvas stores by itself has 255 in its fourth byte (rfb.md
/// 4.4).
///
/// A canvas is a plain value: a few numbers and the address of memory it
/// does not own. `RFBFramebuffer.canvas(for:)` makes one for a rectangle of
/// the surface, and it is good until that framebuffer's `endWriting()`.
struct PixelCanvas {
    /// The rectangle's size in pixels.
    let width: Int
    let height: Int

    /// The rectangle's first pixel.
    private let origin: UnsafeMutablePointer<UInt32>
    /// The surface the rectangle is part of: its first pixel, its size, and
    /// where the rectangle lies in it. A row of the surface is exactly
    /// `surfaceWidth` words.
    private let surface: UnsafeMutablePointer<UInt32>
    private let surfaceWidth: Int
    private let surfaceHeight: Int
    private let left: Int
    private let top: Int

    /// The canvas for `rect` of a surface of `surfaceWidth` by
    /// `surfaceHeight` pixels whose first pixel is at `base`. Nil unless
    /// the rectangle lies inside the surface, the surface's size is one
    /// whose bytes can be counted, and `base` is where a word may lie.
    init?(surface base: UnsafeMutableRawPointer, width surfaceWidth: Int, height surfaceHeight: Int, rect: PixelRect) {
        guard surfaceWidth >= 0, surfaceHeight >= 0, rect.isInside(width: surfaceWidth, height: surfaceHeight) else {
            return nil
        }
        let (pixels, overflowA) = surfaceWidth.multipliedReportingOverflow(by: surfaceHeight)
        let (_, overflowB) = pixels.multipliedReportingOverflow(by: 4)
        guard !overflowA, !overflowB, Int(bitPattern: base) % MemoryLayout<UInt32>.alignment == 0 else { return nil }
        let first = base.assumingMemoryBound(to: UInt32.self)
        surface = first
        self.surfaceWidth = surfaceWidth
        self.surfaceHeight = surfaceHeight
        left = rect.x
        top = rect.y
        width = rect.width
        height = rect.height
        origin = first + PixelCanvas.offset(left: rect.x, top: rect.y, width: rect.width, height: rect.height,
                                            surfaceWidth: surfaceWidth)
    }

    private init(surface: UnsafeMutablePointer<UInt32>, surfaceWidth: Int, surfaceHeight: Int,
                 left: Int, top: Int, width: Int, height: Int) {
        self.surface = surface
        self.surfaceWidth = surfaceWidth
        self.surfaceHeight = surfaceHeight
        self.left = left
        self.top = top
        self.width = width
        self.height = height
        origin = surface + PixelCanvas.offset(left: left, top: top, width: width, height: height, surfaceWidth: surfaceWidth)
    }

    /// How many pixels into the surface a rectangle's first pixel lies. The
    /// rectangle is inside the surface, so that is fewer than the surface
    /// has. A rectangle with no pixels has no first one, and may stand at
    /// the far corner, past every pixel: it counts as none, so that no
    /// address beyond the surface is ever formed, even unused.
    @_noAllocation
    private static func offset(left: Int, top: Int, width: Int, height: Int, surfaceWidth: Int) -> Int {
        width == 0 || height == 0 ? 0 : top &* surfaceWidth &+ left
    }

    // MARK: Places

    /// Where `count` pixels of row `y` begin, from column `x`: exactly
    /// `count` words may be written there.
    @_noAllocation
    func span(row y: Int, from x: Int, count: Int) throws(PixelFault) -> UnsafeMutablePointer<UInt32> {
        guard y >= 0, y < height, x >= 0, count >= 0, count <= width, x <= width - count else {
            throw .outsideCanvas
        }
        return origin + (y &* surfaceWidth &+ x)
    }

    /// Where row `y` begins: `width` words may be written there.
    @_noAllocation
    func row(_ y: Int) throws(PixelFault) -> UnsafeMutablePointer<UInt32> {
        try span(row: y, from: 0, count: width)
    }

    /// The canvas of a part of this one, such as one tile of a rectangle.
    @_noAllocation
    func part(x: Int, y: Int, width partWidth: Int, height partHeight: Int) throws(PixelFault) -> PixelCanvas {
        guard x >= 0, y >= 0, partWidth >= 0, partHeight >= 0, partWidth <= width, partHeight <= height,
              x <= width - partWidth, y <= height - partHeight else {
            throw .outsideCanvas
        }
        return PixelCanvas(surface: surface, surfaceWidth: surfaceWidth, surfaceHeight: surfaceHeight,
                           left: left &+ x, top: top &+ y, width: partWidth, height: partHeight)
    }

    // MARK: Stores

    /// Fills a part of the rectangle with one colour. The part is checked
    /// once.
    @_noAllocation
    func fill(x: Int, y: Int, width fillWidth: Int, height fillHeight: Int, _ colour: UInt32) throws(PixelFault) {
        guard x >= 0, y >= 0, fillWidth >= 0, fillHeight >= 0, fillWidth <= width, fillHeight <= height,
              x <= width - fillWidth, y <= height - fillHeight else {
            throw .outsideCanvas
        }
        let word = colour | 0xff00_0000
        var row = 0
        while row < fillHeight {
            PixelCanvas.fill(origin + ((y &+ row) &* surfaceWidth &+ x), count: fillWidth, word)
            row &+= 1
        }
    }

    /// Fills `count` pixels in reading order, starting at pixel `index` of
    /// the rectangle counted row by row from its top-left corner: a run
    /// that reaches the end of a row goes on at the left of the next.
    @_noAllocation
    func fillRun(from index: Int, count: Int, _ colour: UInt32) throws(PixelFault) {
        // `width * height` is at most the surface's pixels.
        guard index >= 0, count >= 0, count <= width &* height, index <= width &* height &- count else {
            throw .outsideCanvas
        }
        guard count > 0 else { return }
        let word = colour | 0xff00_0000
        var y = index / width
        var x = index % width
        var remaining = count
        while remaining > 0 {
            let run = min(remaining, width &- x)
            PixelCanvas.fill(origin + (y &* surfaceWidth &+ x), count: run, word)
            remaining &-= run
            x = 0
            y &+= 1
        }
    }

    /// Copies `pixels` pixels of the surface's own 32-bit layout into row
    /// `y` from column `x`, and stores 255 in the fourth byte of each.
    /// `4 * pixels` bytes are read from `source`.
    @_noAllocation
    func copyRow(_ y: Int, x: Int, fromWire32 source: UnsafeRawPointer, pixels: Int) throws(PixelFault) {
        let destination = try span(row: y, from: x, count: pixels)
        PixelCanvas.copyDirect(source, into: destination, count: pixels)
    }

    /// Stores `pixels` PIXELs of the format in force into row `y` from
    /// column `x`. `source` must hold their bytes.
    @_noAllocation
    func store(row y: Int, from x: Int, pixels: Int, wire source: UnsafeRawBufferPointer,
               _ layout: PixelLayout) throws(PixelFault) {
        let destination = try span(row: y, from: x, count: pixels)
        guard pixels > 0 else { return }
        // `pixels` is at most the canvas's width, and a pixel at most 4
        // bytes.
        guard let bytes = source.baseAddress, source.count >= pixels &* layout.bytesPerPixel else {
            throw .outsideInput
        }
        switch layout.kind {
        case .direct:
            PixelCanvas.copyDirect(bytes, into: destination, count: pixels)
        case .table8(let table):
            PixelCanvas.lookUp8(bytes, into: destination, count: pixels, table)
        case .table16(let table):
            PixelCanvas.lookUp16(bytes, into: destination, count: pixels, table)
        case .computed(let channels):
            PixelCanvas.compute32(bytes, into: destination, count: pixels, channels)
        }
    }

    /// Makes the pixels of row `y` see-through where the mask says so: a
    /// pixel whose bit is clear becomes zero in all four bytes, colour
    /// included, and the others are left as they are. The leftmost pixel is
    /// the most significant bit of the first byte; `(width + 7) / 8` bytes
    /// are read. For a pointer shape (rfb.md 8.1), which lives in memory of
    /// its own: nothing of a framebuffer is ever stored without its 255.
    @_noAllocation
    func mask(row y: Int, bits: UnsafeRawBufferPointer) throws(PixelFault) {
        let destination = try row(y)
        guard width > 0 else { return }
        guard let bytes = bits.baseAddress, bits.count >= (width &+ 7) / 8 else { throw .outsideInput }
        var x = 0
        while x < width {
            let byte = bytes.load(fromByteOffset: x >> 3, as: UInt8.self)
            if byte & (0x80 >> UInt8(truncatingIfNeeded: x & 7)) == 0 { destination[x] = 0 }
            x &+= 1
        }
    }

    /// CopyRect (rfb.md 7.3): this rectangle becomes a copy of the equally
    /// sized rectangle of the same surface whose top-left corner is at
    /// `sourceX`, `sourceY`, counted in the surface's pixels. The two may
    /// overlap: the result is that of reading the whole source first.
    func move(fromX sourceX: Int, y sourceY: Int) throws(PixelFault) {
        let source = PixelRect(x: sourceX, y: sourceY, width: width, height: height)
        guard source.isInside(width: surfaceWidth, height: surfaceHeight) else { throw .outsideCanvas }
        guard width > 0, height > 0, sourceX != left || sourceY != top else { return }
        // Inside the surface, so no product here can overflow.
        let bytes = width * MemoryLayout<UInt32>.stride
        // Rows from the bottom up when the destination lies below the
        // source, so that no row is overwritten before it has been read;
        // within a row the copy is overlap-safe.
        let upwards = top > sourceY
        for step in 0..<height {
            let row = upwards ? height - 1 - step : step
            let from = surface + ((sourceY + row) * surfaceWidth + sourceX)
            let to = origin + row * surfaceWidth
            PixelCanvas.moveBytes(UnsafeMutableRawPointer(to), UnsafeRawPointer(from), bytes)
        }
    }

    // MARK: The loops

    @_noAllocation
    private static func fill(_ destination: UnsafeMutablePointer<UInt32>, count: Int, _ word: UInt32) {
        var index = 0
        while index < count {
            destination[index] = word
            index &+= 1
        }
    }

    @_noAllocation
    private static func copyDirect(_ source: UnsafeRawPointer, into destination: UnsafeMutablePointer<UInt32>,
                                   count: Int) {
        var index = 0
        while index < count {
            destination[index] = source.loadUnaligned(fromByteOffset: index &* 4, as: UInt32.self) | 0xff00_0000
            index &+= 1
        }
    }

    @_noAllocation
    private static func lookUp8(_ source: UnsafeRawPointer, into destination: UnsafeMutablePointer<UInt32>,
                                count: Int, _ table: UnsafePointer<UInt32>) {
        var index = 0
        while index < count {
            destination[index] = table[Int(source.load(fromByteOffset: index, as: UInt8.self))]
            index &+= 1
        }
    }

    @_noAllocation
    private static func lookUp16(_ source: UnsafeRawPointer, into destination: UnsafeMutablePointer<UInt32>,
                                 count: Int, _ table: UnsafePointer<UInt32>) {
        var index = 0
        while index < count {
            destination[index] = table[Int(source.loadUnaligned(fromByteOffset: index &* 2, as: UInt16.self))]
            index &+= 1
        }
    }

    @_noAllocation
    private static func compute32(_ source: UnsafeRawPointer, into destination: UnsafeMutablePointer<UInt32>,
                                  count: Int, _ channels: PixelLayout.Channels) {
        var index = 0
        while index < count {
            let loaded = source.loadUnaligned(fromByteOffset: index &* 4, as: UInt32.self)
            destination[index] = PixelLayout.word(ofLoaded: loaded, channels)
            index &+= 1
        }
    }

    /// The one call out of the module that moves pixels. What the system's
    /// function does inside is its own.
    private static func moveBytes(_ destination: UnsafeMutableRawPointer, _ source: UnsafeRawPointer, _ count: Int) {
        destination.copyMemory(from: source, byteCount: count)
    }
}
