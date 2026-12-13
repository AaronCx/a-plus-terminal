import zlib

/// A second decoder, written from docs/protocol/rfb.md alone and as plainly
/// as it can be: a whole stream in one array, one rectangle at a time in the
/// order of the wire, a new array wherever one is handy, nothing streamed and
/// nothing shared with the client. It reads no type and calls no function of
/// the module under test, so that a misreading of the notes in the client's
/// decoders is not repeated here by reuse. It is what the client's surface
/// is compared with, pixel for pixel.
///
/// It is not fast and does not try to be. It refuses what the notes say a
/// client refuses, with a reason in words.
struct ReferenceDecoder {
    /// The 16 bytes of a pixel format, as plain numbers (rfb.md 4.1).
    struct Format: Equatable {
        var bitsPerPixel: Int
        var depth: Int
        var bigEndian: Bool
        var trueColour: Bool
        var redMax: Int
        var greenMax: Int
        var blueMax: Int
        var redShift: Int
        var greenShift: Int
        var blueShift: Int

        /// The three formats the client asks for, as rfb.md 4.4 prints
        /// their 16 bytes.
        static let bits32 = Format(wire: [0x20, 0x18, 0x00, 0x01, 0x00, 0xff, 0x00, 0xff, 0x00, 0xff, 0x10, 0x08, 0x00, 0x00, 0x00, 0x00])
        static let bits16 = Format(wire: [0x10, 0x10, 0x00, 0x01, 0x00, 0x1f, 0x00, 0x3f, 0x00, 0x1f, 0x0b, 0x05, 0x00, 0x00, 0x00, 0x00])
        static let bits8 = Format(wire: [0x08, 0x08, 0x00, 0x01, 0x00, 0x07, 0x00, 0x07, 0x00, 0x03, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00])

        /// rfb.md 4.1: bits per pixel, depth, the two flags, three maxima of
        /// two bytes each with the most significant byte first, three
        /// shifts, three bytes of padding.
        init(wire: [UInt8]) {
            var bytes = wire
            while bytes.count < 16 { bytes.append(0) }
            bitsPerPixel = Int(bytes[0])
            depth = Int(bytes[1])
            bigEndian = bytes[2] != 0
            trueColour = bytes[3] != 0
            redMax = Int(bytes[4]) * 256 + Int(bytes[5])
            greenMax = Int(bytes[6]) * 256 + Int(bytes[7])
            blueMax = Int(bytes[8]) * 256 + Int(bytes[9])
            redShift = Int(bytes[10])
            greenShift = Int(bytes[11])
            blueShift = Int(bytes[12])
        }

        /// rfb.md 2.2: a PIXEL is an eighth of bits per pixel long.
        var bytesPerPixel: Int { bitsPerPixel / 8 }

        /// rfb.md 4.2, step 1: the pixel's bytes as one number, the most
        /// significant byte first if the flag is set, the least significant
        /// first otherwise.
        func value(ofPixel bytes: [UInt8]) -> Int {
            var value = 0
            if bigEndian {
                for byte in bytes { value = value * 256 + Int(byte) }
            } else {
                for byte in bytes.reversed() { value = value * 256 + Int(byte) }
            }
            return value
        }

        /// The bytes of a PIXEL with this value: the inverse of the above.
        func pixel(ofValue value: Int) -> [UInt8] {
            var bytes: [UInt8] = []
            var rest = value
            for _ in 0..<bytesPerPixel {
                bytes.append(UInt8(rest % 256))
                rest /= 256
            }
            return bigEndian ? bytes.reversed() : bytes
        }

        /// rfb.md 4.2, steps 2 and 3, and 4.4: each colour is shifted down
        /// and masked with its maximum, then widened to 8 bits by
        /// `(c * 255 + max / 2) / max`. The word is the surface's: blue in
        /// the lowest byte, then green, then red, and 255 on top.
        func word(ofValue value: Int) -> UInt32 {
            func colour(_ shift: Int, _ max: Int) -> UInt32 {
                guard max > 0, shift < 63 else { return 0 }
                let field = (value >> shift) & max
                return UInt32((field * 255 + max / 2) / max)
            }
            let red = colour(redShift, redMax)
            let green = colour(greenShift, greenMax)
            let blue = colour(blueShift, blueMax)
            return 0xff00_0000 | red << 16 | green << 8 | blue
        }

        /// The highest bit a colour's field reaches, counted from 1; zero
        /// for a field with no bits.
        private func top(_ shift: Int, _ max: Int) -> Int {
            var bits = 0
            var rest = max
            while rest > 0 {
                bits += 1
                rest /= 2
            }
            return bits == 0 ? 0 : shift + bits
        }

        private var fitsLowThree: Bool {
            top(redShift, redMax) <= 24 && top(greenShift, greenMax) <= 24 && top(blueShift, blueMax) <= 24
        }

        private var fitsHighThree: Bool {
            func high(_ shift: Int, _ max: Int) -> Bool { max == 0 || (shift >= 8 && top(shift, max) <= 32) }
            return high(redShift, redMax) && high(greenShift, greenMax) && high(blueShift, blueMax)
        }

        /// rfb.md 7.5: a CPIXEL is the PIXEL, except that a true-colour
        /// format of 32 bits with a depth of 24 or less, whose colour bits
        /// all lie in the low three bytes or all in the high three, sends
        /// only those three.
        var bytesPerCPixel: Int {
            if bitsPerPixel == 32, trueColour, depth <= 24, fitsLowThree || fitsHighThree { return 3 }
            return bytesPerPixel
        }

        /// The value of a CPIXEL. For three bytes, the table of rfb.md 7.5:
        /// the order the whole pixel would have on the wire with the fourth
        /// byte left out; the low group when both would do.
        func value(ofCPixel bytes: [UInt8]) -> Int {
            guard bytesPerCPixel == 3, bytes.count == 3 else { return value(ofPixel: bytes) }
            let low = fitsLowThree
            switch (low, bigEndian) {
            case (true, false): return value(ofPixel: bytes + [0])
            case (true, true): return value(ofPixel: [0] + bytes)
            case (false, false): return value(ofPixel: [0] + bytes)
            case (false, true): return value(ofPixel: bytes + [0])
            }
        }

        /// The bytes of a CPIXEL with this value: the inverse of the above.
        func cpixel(ofValue value: Int) -> [UInt8] {
            let whole = pixel(ofValue: value)
            guard bytesPerCPixel == 3 else { return whole }
            switch (fitsLowThree, bigEndian) {
            case (true, false): return Array(whole[0..<3])
            case (true, true): return Array(whole[1..<4])
            case (false, false): return Array(whole[1..<4])
            case (false, true): return Array(whole[0..<3])
            }
        }
    }

    /// Why a stream was refused.
    struct Refusal: Error, Equatable, CustomStringConvertible {
        var reason: String
        var description: String { reason }
    }

    /// A pointer shape (rfb.md 8.1) as words of the surface's layout, with
    /// zero where the mask's bit is clear.
    struct Cursor: Equatable {
        var width: Int
        var height: Int
        var hotspotX: Int
        var hotspotY: Int
        var words: [UInt32]
    }

    let format: Format
    private(set) var width: Int
    private(set) var height: Int
    /// The framebuffer, row by row from the top, one surface word a pixel.
    private(set) var pixels: [UInt32]
    /// Whole updates decoded so far.
    private(set) var updates = 0
    /// Every pixel rectangle decoded so far, in order: x, y, width, height.
    private(set) var rectangles: [[Int]] = []
    /// Every shape received so far; nil is the empty shape.
    private(set) var cursors: [Cursor?] = []
    /// Fills that Hextile left out because their colour had never been
    /// given in the rectangle (rfb.md 7.4).
    private(set) var hextileViolations = 0
    private(set) var bells = 0
    private(set) var cutTexts: [[UInt8]] = []

    /// The numbers the client listed in SetEncodings. Raw may arrive
    /// whether listed or not (rfb.md 2.4).
    var listed: Set<Int> = [1, 5, 16, -239, -223, -224]
    /// rfb.md 19, row 19.
    var cursorSideLimit = 1024
    /// rfb.md 19, row 5.
    var framebufferSideLimit = 16_384
    var framebufferPixelLimit = 40_000_000

    /// ZRLE's one zlib stream for the whole connection (rfb.md 7.7).
    private let stream = ReferenceInflater()
    private var bytes: [UInt8] = []
    private var at = 0

    /// `pixels` is what the framebuffer holds to begin with: `width *
    /// height` surface words.
    init(width: Int, height: Int, format: Format, pixels: [UInt32]) {
        self.width = width
        self.height = height
        self.format = format
        self.pixels = pixels
    }

    // MARK: A stream of whole messages

    /// Decodes every message of `bytes`, which must end where a message
    /// ends.
    mutating func decode(_ bytes: [UInt8]) throws(Refusal) {
        self.bytes = bytes
        at = 0
        while at < self.bytes.count {
            let type = try u8()
            switch type {
            case 0: try framebufferUpdate()
            case 1:
                // rfb.md 6.2: padding, first colour, the number of colours,
                // then 6 bytes a colour. Read and dropped.
                _ = try take(1)
                _ = try u16()
                let colours = try u16()
                _ = try take(6 * colours)
            case 2:
                bells += 1
            case 3:
                // rfb.md 6.4: three bytes of padding, a length, the text.
                _ = try take(3)
                let length = try u32()
                if length >= 0x8000_0000 { throw Refusal(reason: "cut text length \(length)") }
                cutTexts.append(try take(length))
            default:
                throw Refusal(reason: "unknown message type \(type)")
            }
        }
    }

    /// rfb.md 6.1.
    private mutating func framebufferUpdate() throws(Refusal) {
        _ = try take(1)
        let announced = try u16()
        var read = 0
        // rfb.md 8.3: the update ends at a LastRect or when the announced
        // number has been read, whichever comes first.
        while read < announced {
            let x = try u16()
            let y = try u16()
            let w = try u16()
            let h = try u16()
            let encoding = try s32()
            read += 1
            guard encoding == 0 || listed.contains(encoding) else {
                throw Refusal(reason: "unknown encoding \(encoding)")
            }
            if encoding == -224 { break }
            switch encoding {
            case 0: try raw(x, y, w, h)
            case 1: try copyRect(x, y, w, h)
            case 5: try hextile(x, y, w, h)
            case 16: try zrle(x, y, w, h)
            case -239: try cursor(x, y, w, h)
            case -223: try desktopSize(w, h)
            default: throw Refusal(reason: "unknown encoding \(encoding)")
            }
        }
        updates += 1
    }

    /// rfb.md 7.1, rule 1.
    private func checkInside(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ what: String) throws(Refusal) {
        if x + w > width || y + h > height {
            throw Refusal(reason: "\(what) \(x),\(y) \(w)x\(h) outside the \(width)x\(height) framebuffer")
        }
    }

    // MARK: Raw (rfb.md 7.2)

    private mutating func raw(_ x: Int, _ y: Int, _ w: Int, _ h: Int) throws(Refusal) {
        try checkInside(x, y, w, h, "Raw")
        let size = format.bytesPerPixel
        let data = try take(w * h * size)
        for row in 0..<h {
            for column in 0..<w {
                let start = (row * w + column) * size
                let value = format.value(ofPixel: Array(data[start..<start + size]))
                pixels[(y + row) * width + x + column] = format.word(ofValue: value)
            }
        }
        rectangles.append([x, y, w, h])
    }

    // MARK: CopyRect (rfb.md 7.3)

    private mutating func copyRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int) throws(Refusal) {
        try checkInside(x, y, w, h, "CopyRect")
        let sourceX = try u16()
        let sourceY = try u16()
        try checkInside(sourceX, sourceY, w, h, "CopyRect source")
        // The whole source is read first and written afterwards.
        var copy: [UInt32] = []
        for row in 0..<h {
            for column in 0..<w {
                copy.append(pixels[(sourceY + row) * width + sourceX + column])
            }
        }
        for row in 0..<h {
            for column in 0..<w {
                pixels[(y + row) * width + x + column] = copy[row * w + column]
            }
        }
        rectangles.append([x, y, w, h])
    }

    // MARK: Hextile (rfb.md 7.4)

    private mutating func hextile(_ x: Int, _ y: Int, _ w: Int, _ h: Int) throws(Refusal) {
        try checkInside(x, y, w, h, "Hextile")
        let size = format.bytesPerPixel
        // The last background and the last foreground given in this
        // rectangle; nothing is known at its start.
        var background: UInt32?
        var foreground: UInt32?
        var tileY = 0
        while tileY < h {
            let tileHeight = min(16, h - tileY)
            var tileX = 0
            while tileX < w {
                let tileWidth = min(16, w - tileX)
                let mask = try u8()
                if mask & 1 != 0 {
                    // Raw: every other bit is to be ignored.
                    let data = try take(tileWidth * tileHeight * size)
                    for row in 0..<tileHeight {
                        for column in 0..<tileWidth {
                            let start = (row * tileWidth + column) * size
                            let value = format.value(ofPixel: Array(data[start..<start + size]))
                            pixels[(y + tileY + row) * width + x + tileX + column] = format.word(ofValue: value)
                        }
                    }
                } else {
                    if mask > 31 { throw Refusal(reason: "Hextile mask \(mask)") }
                    if mask & 2 != 0 { background = format.word(ofValue: format.value(ofPixel: try take(size))) }
                    if mask & 4 != 0 { foreground = format.word(ofValue: format.value(ofPixel: try take(size))) }
                    if let background {
                        for row in 0..<tileHeight {
                            for column in 0..<tileWidth {
                                pixels[(y + tileY + row) * width + x + tileX + column] = background
                            }
                        }
                    } else {
                        hextileViolations += 1
                    }
                    if mask & 8 != 0 {
                        let count = try u8()
                        for _ in 0..<count {
                            var colour = foreground
                            if mask & 16 != 0 { colour = format.word(ofValue: format.value(ofPixel: try take(size))) }
                            let position = try u8()
                            let extent = try u8()
                            let subX = position / 16
                            let subY = position % 16
                            let subWidth = extent / 16 + 1
                            let subHeight = extent % 16 + 1
                            if subX + subWidth > tileWidth || subY + subHeight > tileHeight {
                                throw Refusal(reason: "Hextile subrectangle \(subX),\(subY) \(subWidth)x\(subHeight) outside its \(tileWidth)x\(tileHeight) tile")
                            }
                            guard let colour else {
                                hextileViolations += 1
                                continue
                            }
                            for row in 0..<subHeight {
                                for column in 0..<subWidth {
                                    pixels[(y + tileY + subY + row) * width + x + tileX + subX + column] = colour
                                }
                            }
                        }
                    }
                }
                tileX += 16
            }
            tileY += 16
        }
        rectangles.append([x, y, w, h])
    }

    // MARK: ZRLE (rfb.md 7.5 to 7.7)

    private mutating func zrle(_ x: Int, _ y: Int, _ w: Int, _ h: Int) throws(Refusal) {
        try checkInside(x, y, w, h, "ZRLE")
        let length = try u32()
        let size = format.bytesPerCPixel
        // rfb.md 19, row 11.
        let tiles = ((w + 63) / 64) * ((h + 63) / 64)
        if length > 2 * (tiles + w * h * (size + 1)) + 1024 {
            throw Refusal(reason: "ZRLE length \(length)")
        }
        // All of the rectangle's bytes go through the connection's one
        // stream, and what comes out is the rectangle's tiles.
        let compressed = try take(length)
        let (data, streamEnded) = try stream.inflate(compressed)
        var at = 0
        func next(_ count: Int) throws(Refusal) -> [UInt8] {
            if count > data.count - at { throw Refusal(reason: "ZRLE data ends inside a tile") }
            let bytes = Array(data[at..<at + count])
            at += count
            return bytes
        }
        func colour() throws(Refusal) -> UInt32 {
            format.word(ofValue: format.value(ofCPixel: try next(size)))
        }
        var tileY = 0
        while tileY < h {
            let tileHeight = min(64, h - tileY)
            var tileX = 0
            while tileX < w {
                let tileWidth = min(64, w - tileX)
                let count = tileWidth * tileHeight
                // The tile's pixels in reading order.
                var tile: [UInt32] = []
                let subencoding = Int(try next(1)[0])
                /// A run length: the bytes are added up, the first that is
                /// not 255 ends them, and 1 is added. A sum beyond what the
                /// tile has left is refused as soon as it is reached.
                func runLength() throws(Refusal) -> Int {
                    var run = 1
                    while true {
                        let byte = Int(try next(1)[0])
                        run += byte
                        if run > count - tile.count { throw Refusal(reason: "ZRLE run of \(run) with \(count - tile.count) pixels left") }
                        if byte != 255 { return run }
                    }
                }
                if subencoding == 0 {
                    for _ in 0..<count { tile.append(try colour()) }
                } else if subencoding == 1 {
                    let pixel = try colour()
                    tile = [UInt32](repeating: pixel, count: count)
                } else if subencoding >= 2 && subencoding <= 16 {
                    var palette: [UInt32] = []
                    for _ in 0..<subencoding { palette.append(try colour()) }
                    let bits = subencoding == 2 ? 1 : (subencoding <= 4 ? 2 : 4)
                    let rowBytes = (tileWidth * bits + 7) / 8
                    for _ in 0..<tileHeight {
                        let row = try next(rowBytes)
                        for column in 0..<tileWidth {
                            // The leftmost pixel is in the most significant
                            // bits.
                            let shift = 8 - bits - (column * bits) % 8
                            let index = (Int(row[(column * bits) / 8]) >> shift) & ((1 << bits) - 1)
                            if index >= subencoding { throw Refusal(reason: "ZRLE palette index \(index) of \(subencoding)") }
                            tile.append(palette[index])
                        }
                    }
                } else if subencoding == 128 {
                    while tile.count < count {
                        let pixel = try colour()
                        let run = try runLength()
                        tile += [UInt32](repeating: pixel, count: run)
                    }
                } else if subencoding >= 130 {
                    let colours = subencoding - 128
                    var palette: [UInt32] = []
                    for _ in 0..<colours { palette.append(try colour()) }
                    while tile.count < count {
                        let byte = Int(try next(1)[0])
                        let index = byte % 128
                        if index >= colours { throw Refusal(reason: "ZRLE palette index \(index) of \(colours)") }
                        var run = 1
                        if byte >= 128 { run = try runLength() }
                        tile += [UInt32](repeating: palette[index], count: run)
                    }
                } else {
                    // 17 to 127, and 129.
                    throw Refusal(reason: "ZRLE subencoding \(subencoding)")
                }
                for row in 0..<tileHeight {
                    for column in 0..<tileWidth {
                        pixels[(y + tileY + row) * width + x + tileX + column] = tile[row * tileWidth + column]
                    }
                }
                tileX += 64
            }
            tileY += 64
        }
        if at != data.count { throw Refusal(reason: "ZRLE data left after the last tile") }
        if streamEnded { throw Refusal(reason: "ZRLE zlib stream ended") }
        rectangles.append([x, y, w, h])
    }

    // MARK: Cursor (rfb.md 8.1)

    private mutating func cursor(_ hotspotX: Int, _ hotspotY: Int, _ w: Int, _ h: Int) throws(Refusal) {
        if w > cursorSideLimit || h > cursorSideLimit {
            throw Refusal(reason: "cursor \(w)x\(h)")
        }
        if w == 0 || h == 0 {
            cursors.append(nil)
            return
        }
        let size = format.bytesPerPixel
        let image = try take(w * h * size)
        let rowBytes = (w + 7) / 8
        let mask = try take(rowBytes * h)
        var words: [UInt32] = []
        for row in 0..<h {
            for column in 0..<w {
                let start = (row * w + column) * size
                let set = mask[row * rowBytes + column / 8] & (0x80 >> UInt8(column % 8)) != 0
                let word = format.word(ofValue: format.value(ofPixel: Array(image[start..<start + size])))
                words.append(set ? word : 0)
            }
        }
        cursors.append(Cursor(width: w, height: h, hotspotX: min(hotspotX, w - 1), hotspotY: min(hotspotY, h - 1), words: words))
    }

    // MARK: DesktopSize (rfb.md 8.2)

    private mutating func desktopSize(_ w: Int, _ h: Int) throws(Refusal) {
        // The same size as now: nothing at all.
        if w == width && h == height { return }
        // rfb.md 19, row 5.
        if w < 1 || h < 1 || w > framebufferSideLimit || h > framebufferSideLimit || w * h > framebufferPixelLimit {
            throw Refusal(reason: "framebuffer \(w)x\(h)")
        }
        // The top-left part both sizes share is kept; the rest is black.
        var next = [UInt32](repeating: 0xff00_0000, count: w * h)
        for row in 0..<min(h, height) {
            for column in 0..<min(w, width) {
                next[row * w + column] = pixels[row * width + column]
            }
        }
        pixels = next
        width = w
        height = h
    }

    // MARK: Reading

    private mutating func take(_ count: Int) throws(Refusal) -> [UInt8] {
        guard count >= 0, count <= bytes.count - at else {
            throw Refusal(reason: "the stream ends inside a message")
        }
        let taken = Array(bytes[at..<at + count])
        at += count
        return taken
    }

    private mutating func u8() throws(Refusal) -> Int {
        Int(try take(1)[0])
    }

    /// rfb.md 2.2: the most significant byte first.
    private mutating func u16() throws(Refusal) -> Int {
        let bytes = try take(2)
        return Int(bytes[0]) * 256 + Int(bytes[1])
    }

    private mutating func u32() throws(Refusal) -> Int {
        let bytes = try take(4)
        return ((Int(bytes[0]) * 256 + Int(bytes[1])) * 256 + Int(bytes[2])) * 256 + Int(bytes[3])
    }

    /// rfb.md 2.2: two's complement.
    private mutating func s32() throws(Refusal) -> Int {
        let value = try u32()
        return value >= 0x8000_0000 ? value - 0x1_0000_0000 : value
    }
}

/// One zlib stream for the reference decoder, decompressed with the
/// system's zlib: all of a rectangle's bytes in, everything they give out.
/// An object, because zlib's state must stay where it is.
final class ReferenceInflater {
    private let state: UnsafeMutablePointer<z_stream>
    private var usable: Bool
    /// Bytes of the last input that the stream's end left unread.
    private(set) var unread = 0

    init() {
        state = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        state.initialize(to: z_stream())
        // rfb.md 7.7: `inflateInit` is a macro; this is the function behind
        // it.
        usable = inflateInit_(state, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
    }

    deinit {
        if usable { inflateEnd(state) }
        state.deallocate()
    }

    /// Everything `bytes` decompress to, and whether zlib said the stream
    /// has ended. Refuses damaged data and a stream that asks for a
    /// dictionary.
    func inflate(_ bytes: [UInt8]) throws(ReferenceDecoder.Refusal) -> (data: [UInt8], ended: Bool) {
        guard usable else { throw ReferenceDecoder.Refusal(reason: "zlib could not start") }
        // zlib is never handed a null address: with no bytes there is
        // nothing to ask it.
        guard !bytes.isEmpty else { return ([], false) }
        var input = bytes
        var out: [UInt8] = []
        var ended = false
        var failure: Int32?
        input.withUnsafeMutableBufferPointer { source in
            state.pointee.next_in = source.baseAddress
            state.pointee.avail_in = UInt32(source.count)
            var room = [UInt8](repeating: 0, count: 4_096)
            while true {
                var result: Int32 = 0
                let written: Int = room.withUnsafeMutableBufferPointer { target in
                    state.pointee.next_out = target.baseAddress
                    state.pointee.avail_out = UInt32(target.count)
                    result = zlib.inflate(state, Z_SYNC_FLUSH)
                    return target.count - Int(state.pointee.avail_out)
                }
                out += room[..<written]
                if result == Z_STREAM_END {
                    ended = true
                    break
                }
                // Z_BUF_ERROR: nothing more can be done with what is
                // there, which is not an error.
                if result != Z_OK && result != Z_BUF_ERROR {
                    failure = result
                    break
                }
                // Room was left over: every byte was used and nothing more
                // waits.
                if written < room.count { break }
            }
            unread = Int(state.pointee.avail_in)
            state.pointee.next_in = nil
            state.pointee.avail_in = 0
        }
        if let failure { throw ReferenceDecoder.Refusal(reason: "zlib error \(failure)") }
        return (out, ended)
    }
}
