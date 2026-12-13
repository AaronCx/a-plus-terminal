/// How long a Hextile tile is on the wire (docs/protocol/rfb.md, section
/// 7.4).
///
/// Hextile is the one encoding whose length is in its content: there is no
/// length field, and a rectangle ends where its last tile ends. So two
/// stages walk the tiles: the framer, to find where the rectangle ends, and
/// the decoder, to draw. Both call the functions here and nothing else for
/// a tile's length, so they cannot disagree about where a tile ends. The
/// decoder also checks that it used exactly the bytes the framer passed on.
///
/// A tile is one mask byte, then a fixed part whose length the mask and the
/// tile's size give, then, if the mask says so, subrectangles whose number
/// is the last byte of the fixed part.
enum HextileTile {
    /// Whether the mask is one the client reads (rfb.md 19, row 9). A bit
    /// above 16 means something only in an encoding the client never lists,
    /// and is a protocol error, unless the raw bit is set: then every other
    /// bit is to be ignored.
    static func isReadable(mask: UInt8) -> Bool {
        mask & RFBNumbers.Hextile.raw != 0 || mask & ~RFBNumbers.Hextile.definedBits == 0
    }

    /// The bytes that follow the mask byte, up to the subrectangles: for a
    /// raw tile its pixels, row by row; otherwise the background PIXEL, the
    /// foreground PIXEL and the count of subrectangles, each only if its bit
    /// is set.
    ///
    /// At most `16 * 16 * 4` bytes, for a raw tile of 32-bit pixels. A tile
    /// size outside 0 to 16 counts as the nearest bound, so the result is
    /// bounded whatever is passed.
    static func fixedLength(mask: UInt8, tileWidth: Int, tileHeight: Int, format: RFBPixelFormat) -> Int {
        let bytesPerPixel = format.bytesPerPixel
        if mask & RFBNumbers.Hextile.raw != 0 {
            let side = RFBNumbers.Hextile.tileSide
            return min(max(0, tileWidth), side) * min(max(0, tileHeight), side) * bytesPerPixel
        }
        var length = 0
        if mask & RFBNumbers.Hextile.backgroundSpecified != 0 { length += bytesPerPixel }
        if mask & RFBNumbers.Hextile.foregroundSpecified != 0 { length += bytesPerPixel }
        if mask & RFBNumbers.Hextile.anySubrects != 0 { length += 1 }
        return length
    }

    /// Whether the last byte of the fixed part is the number of
    /// subrectangles.
    static func hasSubrectCount(mask: UInt8) -> Bool {
        mask & RFBNumbers.Hextile.raw == 0 && mask & RFBNumbers.Hextile.anySubrects != 0
    }

    /// The bytes of `count` subrectangles: each is a PIXEL of its own if the
    /// mask says they are coloured, and then always two bytes, position and
    /// size. Zero for a tile that has none. At most `255 * 6` bytes; a count
    /// outside 0 to 255 counts as the nearest bound.
    static func subrectLength(count: Int, mask: UInt8, format: RFBPixelFormat) -> Int {
        guard hasSubrectCount(mask: mask) else { return 0 }
        let coloured = mask & RFBNumbers.Hextile.subrectsColoured != 0
        return min(max(0, count), 255) * (2 + (coloured ? format.bytesPerPixel : 0))
    }

    /// Walks the tiles of one rectangle in the order they travel: rows of
    /// tiles from the top, tiles in a row from the left. The last tile of a
    /// row is narrower and the tiles of the last row are shorter when the
    /// rectangle's size is not a multiple of 16.
    struct Walk: Sendable, Equatable {
        private let width: Int
        private let height: Int
        /// The corner of the tile in hand, inside the rectangle.
        private(set) var x = 0
        private(set) var y = 0

        /// A rectangle of no width or no height has no tiles. A size outside
        /// what a rectangle's header can say (0 to 65,535) counts as the
        /// nearest bound, so no step of the walk can overflow.
        init(width: Int, height: Int) {
            self.width = min(max(0, width), 65_535)
            self.height = min(max(0, height), 65_535)
        }

        /// Whether every tile has been walked.
        var isDone: Bool { width == 0 || y >= height }

        var tileWidth: Int { isDone ? 0 : min(RFBNumbers.Hextile.tileSide, width - x) }
        var tileHeight: Int { isDone ? 0 : min(RFBNumbers.Hextile.tileSide, height - y) }

        /// Moves to the next tile.
        mutating func advance() {
            guard !isDone else { return }
            x += RFBNumbers.Hextile.tileSide
            if x >= width {
                x = 0
                y += RFBNumbers.Hextile.tileSide
            }
        }
    }
}
