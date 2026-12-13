/// Hextile (docs/protocol/rfb.md, section 7.4): the rectangle in tiles of 16
/// by 16 pixels, each a background and some subrectangles, or raw pixels.
///
/// Hextile has no length field, so the framer walked the tiles to find the
/// rectangle's end, and this decoder walks them again to draw. Both take a
/// tile's length from the same two functions of `HextileTile`, and the
/// decoder checks what it consumed against what it was passed: a byte after
/// the last tile, or an end before it, is a fault of the client and is
/// reported, never a crash.
///
/// A tile is drawn when all of its bytes are there. One that a chunk
/// boundary cut is put together first; it is 1,540 bytes at most.
///
/// Colours. The specifications say when a server may leave a colour out and
/// rely on the tile before. Where a server breaks those rules the decoder
/// takes the lenient reading of the notes: it keeps the last background and
/// the last foreground given in this rectangle and uses them whenever a tile
/// needs one. A fill whose colour was never given in the rectangle is left
/// out and counted. No length in Hextile depends on a carried colour, so
/// none of this can put the stream out of step. What stays an error under
/// any reading is a subrectangle outside its tile (rfb.md 19, row 10): it is
/// never drawn.
struct HextileDecoder {
    /// The two colours that live from tile to tile inside one rectangle and
    /// are forgotten at its end.
    private struct Colours {
        var background: UInt32 = 0
        var hasBackground = false
        var foreground: UInt32 = 0
        var hasForeground = false
        /// Fills left out because their colour had never been given.
        var violations = 0
    }

    private var walk: HextileTile.Walk
    private var colours = Colours()
    private var tile: ByteFeed
    /// The bytes of the tiles drawn so far.
    private(set) var consumed = 0

    /// A decoder for a rectangle of `width` by `height` pixels, the size of
    /// the canvas it will be fed for.
    init(width: Int, height: Int, scratch: DecodeScratch) {
        walk = HextileTile.Walk(width: width, height: height)
        tile = ByteFeed(scratch)
    }

    /// How many fills were left out because a server broke the rules on
    /// carried colours. A server that follows them leaves this at zero.
    var violations: Int { colours.violations }

    /// Draws every tile that `bytes`, the rectangle's next bytes, complete.
    mutating func feed(_ bytes: UnsafeRawBufferPointer, into canvas: PixelCanvas,
                       using scratch: DecodeScratch) throws(RFBFailure) {
        var input = bytes
        while true {
            if walk.isDone {
                // The framer walked the same tiles and passes on nothing
                // after the last.
                guard input.isEmpty else { throw .internalError }
                return
            }
            guard let first = try tile.available(1, from: &input) else { return }
            let mask = first.load(as: UInt8.self)
            // rfb.md 19, row 9 is the framer's: it passes no such mask on.
            guard HextileTile.isReadable(mask: mask) else { throw .internalError }
            let fixed = HextileTile.fixedLength(mask: mask, tileWidth: walk.tileWidth,
                                                tileHeight: walk.tileHeight, format: scratch.format)
            guard let head = try tile.available(1 + fixed, from: &input) else { return }
            // The count is the last byte of the fixed part: one byte, so at
            // most 255 subrectangles of at most 6 bytes each.
            let count = HextileTile.hasSubrectCount(mask: mask) ? Int(head.load(fromByteOffset: fixed, as: UInt8.self)) : 0
            let length = 1 + fixed + HextileTile.subrectLength(count: count, mask: mask, format: scratch.format)
            guard let whole = try tile.available(length, from: &input) else { return }
            do {
                let part = try canvas.part(x: walk.x, y: walk.y, width: walk.tileWidth, height: walk.tileHeight)
                try HextileDecoder.draw(UnsafeRawBufferPointer(start: whole, count: length), on: part,
                                        scratch.layout, &colours)
            } catch {
                throw error.failure("Hextile")
            }
            try tile.take(length, from: &input)
            consumed += length
            walk.advance()
        }
    }

    /// After the rectangle's last byte: fails unless every tile was drawn.
    /// (Then nothing is left of an unfinished one either: a tile's bytes
    /// are kept only until it is drawn, and a byte after the last tile is
    /// refused when it arrives.)
    func finish() throws(RFBFailure) {
        guard walk.isDone else { throw .internalError }
    }

    /// Draws one tile from all of its bytes, mask byte first, onto the
    /// canvas of exactly that tile. The bytes' count is the one the length
    /// functions gave: the walk through them here must end on it.
    @_noAllocation
    private static func draw(_ tile: UnsafeRawBufferPointer, on canvas: PixelCanvas, _ layout: PixelLayout,
                             _ colours: inout Colours) throws(PixelFault) {
        guard let bytes = tile.baseAddress, tile.count >= 1 else { throw .outsideInput }
        let size = layout.bytesPerPixel
        let mask = bytes.load(as: UInt8.self)
        var at = 1

        // Bit 1, Raw: the tile's pixels, row by row. Every other bit is to
        // be ignored.
        if mask & 1 != 0 {
            let rowBytes = canvas.width &* size
            guard tile.count == 1 &+ rowBytes &* canvas.height else { throw .outsideInput }
            var row = 0
            while row < canvas.height {
                try canvas.store(row: row, from: 0, pixels: canvas.width,
                                 wire: UnsafeRawBufferPointer(start: bytes + at, count: rowBytes), layout)
                at &+= rowBytes
                row &+= 1
            }
            return
        }

        // Bit 2, BackgroundSpecified, and bit 4, ForegroundSpecified: one
        // PIXEL each.
        if mask & 2 != 0 {
            guard tile.count &- at >= size else { throw .outsideInput }
            colours.background = layout.word(pixelAt: bytes + at)
            colours.hasBackground = true
            at &+= size
        }
        if mask & 4 != 0 {
            guard tile.count &- at >= size else { throw .outsideInput }
            colours.foreground = layout.word(pixelAt: bytes + at)
            colours.hasForeground = true
            at &+= size
        }
        if colours.hasBackground {
            try canvas.fill(x: 0, y: 0, width: canvas.width, height: canvas.height, colours.background)
        } else {
            colours.violations &+= 1
        }

        // Bit 8, AnySubrects: a count, then the subrectangles. Bit 16,
        // SubrectsColoured: each starts with a PIXEL of its own.
        if mask & 8 != 0 {
            guard tile.count &- at >= 1 else { throw .outsideInput }
            let count = Int(bytes.load(fromByteOffset: at, as: UInt8.self))
            at &+= 1
            let coloured = mask & 16 != 0
            let each = coloured ? size &+ 2 : 2
            guard tile.count &- at == count &* each else { throw .outsideInput }
            var index = 0
            while index < count {
                var colour = colours.foreground
                var known = colours.hasForeground
                if coloured {
                    colour = layout.word(pixelAt: bytes + at)
                    known = true
                    at &+= size
                }
                // Position: x in the high four bits, y in the low four.
                // Size: width less one and height less one, likewise.
                let position = Int(bytes.load(fromByteOffset: at, as: UInt8.self))
                let extent = Int(bytes.load(fromByteOffset: at &+ 1, as: UInt8.self))
                at &+= 2
                let x = position >> 4
                let y = position & 15
                let width = (extent >> 4) &+ 1
                let height = (extent & 15) &+ 1
                guard x &+ width <= canvas.width, y &+ height <= canvas.height else {
                    throw .hextileSubrectangle(x: x, y: y, width: width, height: height,
                                               tileWidth: canvas.width, tileHeight: canvas.height)
                }
                if known {
                    try canvas.fill(x: x, y: y, width: width, height: height, colour)
                } else {
                    colours.violations &+= 1
                }
                index &+= 1
            }
        }
        guard at == tile.count else { throw .outsideInput }
    }
}
