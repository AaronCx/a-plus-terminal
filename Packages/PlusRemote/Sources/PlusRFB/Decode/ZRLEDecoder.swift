/// One tile of ZRLE as it stands after decompression (docs/protocol/rfb.md,
/// section 7.6): a byte that says how the tile is encoded, and then raw
/// pixels, one colour, packed palette indices or runs.
///
/// The functions are pure: bytes and a tile's size in, pixels and a length
/// out. Nothing is remembered from tile to tile, which is what the
/// protocol's ban on subencodings 127 and 129 means.
enum ZRLETile {
    /// How far an earlier look at a run-length tile got, so that the next
    /// look, with more bytes, goes on from there and the whole look is
    /// linear in the tile's length however its bytes trickle in. Zero for
    /// a tile nobody has looked at.
    struct Scan: Equatable {
        /// Bytes of the tile that are whole runs already counted.
        var bytes = 0
        /// The pixels those runs fill.
        var pixels = 0
    }

    /// The most bytes one valid tile can take, for a CPIXEL of this many
    /// bytes: the larger of a plain run-length tile whose every run is one
    /// pixel, `1 + 4096 * (cpixel + 1)`, and a palette run-length tile
    /// with 127 colours whose every pixel is a run of one written in the
    /// long form, `1 + 127 * cpixel + 2 * 4096` (rfb.md 7.6). The buffer
    /// tiles are read from, and the test for "longer than a tile can be",
    /// both take the figure from here.
    static func largestByteCount(cpixel: Int) -> Int {
        let size = min(max(1, cpixel), 4)
        return max(1 + 4_096 * (size + 1), 1 + 127 * size + 2 * 4_096)
    }

    /// The bytes of the tile that begins at `bytes`, or nil when `count`
    /// bytes do not hold all of it yet. `width` and `height` are the
    /// tile's own, 1 to 64 each. Nothing is drawn.
    ///
    /// Thrown, as soon as the bytes that show it are there (rfb.md 19, row
    /// 12): a subencoding that is unused or not allowed; in a palette
    /// run-length tile an index at or beyond the palette; a run longer than
    /// the pixels the tile has left. A run length is added up byte by byte
    /// and given up the moment it is too long, so it never takes more than
    /// 17 bytes and a stream of `ff` cannot keep the client busy.
    @_noAllocation
    static func measure(_ bytes: UnsafeRawPointer, count: Int, width: Int, height: Int, cpixel: Int,
                        resume scan: inout Scan) throws(PixelFault) -> Int? {
        guard width >= 1, width <= 64, height >= 1, height <= 64, cpixel >= 1, cpixel <= 4 else {
            throw .outsideCanvas
        }
        guard count >= 1 else { return nil }
        let pixels = width &* height
        let subencoding = Int(bytes.load(as: UInt8.self))
        var total: Int
        switch subencoding {
        case 0:
            // Raw: every pixel as a CPIXEL.
            total = 1 &+ pixels &* cpixel
        case 1:
            // Solid: one CPIXEL.
            total = 1 &+ cpixel
        case 2...16:
            // Packed palette: the palette, then indices of 1, 2 or 4 bits,
            // every row starting on a new byte.
            let bits = subencoding == 2 ? 1 : subencoding <= 4 ? 2 : 4
            total = 1 &+ subencoding &* cpixel &+ ((width &* bits &+ 7) / 8) &* height
        case 128, 130...255:
            // Plain run-length, or a palette and then runs: the length is
            // in the runs.
            let palette = subencoding == 128 ? 0 : subencoding &- 128
            let header = 1 &+ palette &* cpixel
            guard count >= header else { return nil }
            var at = max(scan.bytes, header)
            var filled = scan.pixels
            runs: while filled < pixels {
                // What opens a run: a CPIXEL, which a run length always
                // follows, or one byte whose low seven bits are a palette
                // index and whose top bit says whether a run length
                // follows.
                var next = at
                var hasLength = true
                if palette == 0 {
                    next &+= cpixel
                } else {
                    guard next < count else { break runs }
                    let byte = Int(bytes.load(fromByteOffset: next, as: UInt8.self))
                    guard byte & 127 < palette else { throw .zrlePaletteIndex(index: byte & 127, size: palette) }
                    hasLength = byte & 128 != 0
                    next &+= 1
                }
                var length = 1
                if hasLength {
                    // The bytes are added up, the first that is not 255
                    // ends them, and 1 is added.
                    while true {
                        guard next < count else { break runs }
                        let byte = Int(bytes.load(fromByteOffset: next, as: UInt8.self))
                        next &+= 1
                        length &+= byte
                        guard length <= pixels &- filled else { throw .zrleRun(length: length, left: pixels &- filled) }
                        if byte != 255 { break }
                    }
                }
                filled &+= length
                at = next
            }
            scan = Scan(bytes: at, pixels: filled)
            guard filled >= pixels else { return nil }
            total = at
        default:
            // 17 to 127 and 129.
            throw .zrleSubencoding(subencoding)
        }
        return count >= total ? total : nil
    }

    /// Draws the tile whose `count` bytes begin at `bytes` onto the canvas
    /// of exactly that tile. `count` is what `measure` returned for it, and
    /// `measure` has refused a tile whose runs break a rule. `palette` is
    /// room for 128 words, so that any index a byte's low seven bits can
    /// say lies inside it.
    ///
    /// Thrown: a packed index at or beyond the palette's size, which only
    /// shows when the pixels are looked at. Every byte is read inside
    /// `count` and every pixel is stored through the canvas, whatever
    /// `measure` said: a tile it should not have passed ends as a fault of
    /// the client, never as a store outside the tile.
    @_noAllocation
    static func draw(_ bytes: UnsafeRawPointer, count: Int, on canvas: PixelCanvas, _ layout: PixelLayout,
                     palette: UnsafeMutablePointer<UInt32>) throws(PixelFault) {
        let width = canvas.width
        let height = canvas.height
        let cpixel = layout.cpixelBytes
        guard count >= 1, width >= 1, width <= 64, height >= 1, height <= 64, cpixel >= 1, cpixel <= 4 else {
            throw .outsideInput
        }
        let pixels = width &* height
        let subencoding = Int(bytes.load(as: UInt8.self))
        switch subencoding {
        case 0:
            guard count == 1 &+ pixels &* cpixel else { throw .outsideInput }
            var row = 0
            while row < height {
                let destination = try canvas.row(row)
                store(bytes + (1 &+ row &* width &* cpixel), into: destination, count: width, layout)
                row &+= 1
            }
        case 1:
            guard count == 1 &+ cpixel else { throw .outsideInput }
            try canvas.fill(x: 0, y: 0, width: width, height: height, layout.word(cpixelAt: bytes + 1))
        case 2...16:
            let bits = subencoding == 2 ? 1 : subencoding <= 4 ? 2 : 4
            let rowBytes = (width &* bits &+ 7) / 8
            guard count == 1 &+ subencoding &* cpixel &+ rowBytes &* height else { throw .outsideInput }
            load(palette, colours: subencoding, from: bytes + 1, layout)
            let packed = bytes + (1 &+ subencoding &* cpixel)
            var row = 0
            while row < height {
                let destination = try canvas.row(row)
                let source = packed + row &* rowBytes
                var x = 0
                while x < width {
                    // The leftmost pixel is in the most significant bits.
                    let byte = Int(source.load(fromByteOffset: (x &* bits) >> 3, as: UInt8.self))
                    let index = (byte >> (8 &- bits &- ((x &* bits) & 7))) & ((1 << bits) &- 1)
                    guard index < subencoding else { throw .zrlePaletteIndex(index: index, size: subencoding) }
                    destination[x] = palette[index]
                    x &+= 1
                }
                row &+= 1
            }
        case 128, 130...255:
            let colours = subencoding == 128 ? 0 : subencoding &- 128
            var at = 1 &+ colours &* cpixel
            guard count >= at else { throw .outsideInput }
            if colours > 0 { load(palette, colours: colours, from: bytes + 1, layout) }
            var filled = 0
            while filled < pixels {
                var colour: UInt32
                var isRun = true
                if colours == 0 {
                    guard count &- at >= cpixel else { throw .outsideInput }
                    colour = layout.word(cpixelAt: bytes + at)
                    at &+= cpixel
                } else {
                    guard at < count else { throw .outsideInput }
                    let byte = Int(bytes.load(fromByteOffset: at, as: UInt8.self))
                    at &+= 1
                    colour = palette[byte & 127]
                    isRun = byte & 128 != 0
                }
                var length = 1
                if isRun {
                    var more = true
                    while more {
                        guard at < count else { throw .outsideInput }
                        let byte = Int(bytes.load(fromByteOffset: at, as: UInt8.self))
                        at &+= 1
                        length &+= byte
                        more = byte == 255
                    }
                }
                // A run goes on at the left of the next row. One too long
                // for the tile was refused when the tile was measured, and
                // the canvas would refuse it here.
                try canvas.fillRun(from: filled, count: length, colour)
                filled &+= length
            }
            guard at == count else { throw .outsideInput }
        default:
            throw .zrleSubencoding(subencoding)
        }
    }

    /// The tile that begins at `bytes`, decoded onto the canvas of exactly
    /// that tile: the bytes it took, or nil when `bytes` do not hold all of
    /// it, and then nothing was drawn.
    @_noAllocation
    static func decode(_ bytes: UnsafeRawBufferPointer, into canvas: PixelCanvas, _ layout: PixelLayout,
                       palette: UnsafeMutablePointer<UInt32>) throws(PixelFault) -> Int? {
        guard let first = bytes.baseAddress else { return nil }
        var scan = Scan()
        guard let length = try measure(first, count: bytes.count, width: canvas.width, height: canvas.height,
                                       cpixel: layout.cpixelBytes, resume: &scan) else { return nil }
        try draw(first, count: length, on: canvas, layout, palette: palette)
        return length
    }

    /// `count` CPIXELs into `count` words of a row the canvas handed out.
    @_noAllocation
    private static func store(_ source: UnsafeRawPointer, into destination: UnsafeMutablePointer<UInt32>, count: Int,
                              _ layout: PixelLayout) {
        let size = layout.cpixelBytes
        var index = 0
        while index < count {
            destination[index] = layout.word(cpixelAt: source + index &* size)
            index &+= 1
        }
    }

    /// A palette of `colours` CPIXELs as words. At most 127.
    @_noAllocation
    private static func load(_ palette: UnsafeMutablePointer<UInt32>, colours: Int, from source: UnsafeRawPointer,
                             _ layout: PixelLayout) {
        let size = layout.cpixelBytes
        var index = 0
        while index < colours, index < 127 {
            palette[index] = layout.word(cpixelAt: source + index &* size)
            index &+= 1
        }
    }
}

/// ZRLE (rfb.md 7.7): the rectangle in tiles of 64 by 64 pixels, compressed
/// on the connection's one zlib stream.
///
/// The framer read the length n, checked it against its limit (rfb.md 19,
/// row 11) and passes on exactly n bytes. How much they decompress to is
/// not known beforehand, so the bound works the other way: decompressed
/// bytes land in a fixed buffer of twice the largest tile, whole tiles are
/// taken from it as they complete, and more is decompressed only when a
/// tile needs more. A stream built to expand without end then costs time
/// bounded by n and no memory.
///
/// All n bytes go into the decompressor, also those after the last tile,
/// where the flush marker is often still unread: left out, the stream
/// would be broken for the next rectangle. They must produce nothing.
///
/// What a rectangle's bytes decode to depends on them alone and not on how
/// they were cut into pieces: what was decompressed is looked at first, to
/// its last byte, and only then what the decompressor said about the
/// stream.
struct ZRLEDecoder {
    private let width: Int
    private let height: Int
    /// The corner of the tile in hand, inside the rectangle.
    private var tileX = 0
    private var tileY = 0
    /// Decompressed bytes not yet taken by a tile: this part of the buffer.
    private var start = 0
    private var end = 0
    private var scan = ZRLETile.Scan()
    /// Bytes of the rectangle's n that have not arrived yet.
    private var awaited: Int
    /// The decompressor reported the end of its stream.
    private var streamEnded = false

    /// A decoder for a rectangle of `width` by `height` pixels whose
    /// compressed data is `compressed` bytes long.
    init(width: Int, height: Int, compressed: Int) {
        self.width = min(max(0, width), 65_535)
        self.height = min(max(0, height), 65_535)
        awaited = max(0, compressed)
    }

    /// Whether every tile has been drawn. A rectangle of no width or no
    /// height has none.
    private var tilesDone: Bool { width == 0 || tileY >= height }

    /// Decompresses `bytes`, the rectangle's next bytes, and draws every
    /// tile they complete.
    mutating func feed(_ bytes: UnsafeRawBufferPointer, into canvas: PixelCanvas, using scratch: DecodeScratch,
                       stream: Inflater) throws(RFBFailure) {
        // More than the framer said the rectangle has.
        guard bytes.count <= awaited else { throw .internalError }
        awaited -= bytes.count
        let layout = scratch.layout
        let buffer = scratch.inflated
        let largest = ZRLETile.largestByteCount(cpixel: layout.cpixelBytes)
        guard let memory = buffer.baseAddress, buffer.count >= 2 * largest else { throw .internalError }
        var input = bytes
        while true {
            // Every tile that is whole in the buffer.
            while !tilesDone {
                let tileWidth = min(64, width - tileX)
                let tileHeight = min(64, height - tileY)
                let length: Int?
                do {
                    let tile = try canvas.part(x: tileX, y: tileY, width: tileWidth, height: tileHeight)
                    length = try ZRLETile.measure(memory + start, count: end - start, width: tileWidth, height: tileHeight,
                                                  cpixel: layout.cpixelBytes, resume: &scan)
                    if let length { try ZRLETile.draw(memory + start, count: length, on: tile, layout, palette: scratch.palette) }
                } catch {
                    throw error.failure("ZRLE")
                }
                guard let length else { break }
                start += length
                scan = ZRLETile.Scan()
                tileX += 64
                if tileX >= width {
                    tileX = 0
                    tileY += 64
                }
            }
            // rfb.md 7.7: nothing may be left after the last tile.
            if tilesDone, end > start {
                throw .protocolError("ZRLE: decompressed data is left after the last tile")
            }
            // Only now what the decompressor said: for ZRLE the end of the
            // stream is always an error, because the connection has one
            // stream and nothing after its end can be decompressed.
            if streamEnded { throw .protocolError("ZRLE: the zlib stream ended") }

            let room: UnsafeMutableRawBufferPointer
            if tilesDone {
                // The rest of the n bytes, with one spill byte as the only
                // room.
                room = UnsafeMutableRawBufferPointer(rebasing: buffer[..<1])
            } else {
                // A tile needs more. No valid tile is longer than this.
                guard end - start < largest else {
                    throw .protocolError("ZRLE: a tile longer than any tile can be")
                }
                if start > 0 {
                    memory.copyMemory(from: memory + start, byteCount: end - start)
                    end -= start
                    start = 0
                }
                room = UnsafeMutableRawBufferPointer(rebasing: buffer[end...])
            }
            let step = try stream.inflate(input, into: room)
            input = UnsafeRawBufferPointer(rebasing: input[step.consumed...])
            if tilesDone {
                guard step.written == 0 else {
                    throw .protocolError("ZRLE: decompressed data is left after the last tile")
                }
            } else {
                end += step.written
            }
            streamEnded = step.ended
            if step.consumed == 0, step.written == 0, !step.ended {
                // The decompressor waits for input. With input in hand that
                // cannot be, and it must not become a loop.
                guard input.isEmpty else { throw .protocolError("ZRLE: the zlib stream does not go on") }
                return
            }
        }
    }

    /// After the rectangle's last byte: fails unless every tile was drawn.
    /// (Bytes left over after the last tile, and a stream that ended, were
    /// refused when they showed.)
    func finish() throws(RFBFailure) {
        // Fewer bytes than the framer said the rectangle has.
        guard awaited == 0 else { throw .internalError }
        guard tilesDone else {
            throw .protocolError("ZRLE: the data ends inside the tile at \(tileX),\(tileY) of its rectangle")
        }
    }
}
