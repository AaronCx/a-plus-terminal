/// The 16-byte pixel format of the protocol (rfb.md 4.1), and everything
/// that follows from one: how long a pixel is in each of its three wire
/// forms, and which colour a pixel value is.
///
/// The client always sets one of its own three formats before its first
/// request (rfb.md 4.4), so those are the formats it decodes. A value of
/// this type can still hold any 16 bytes, because a server's own format is
/// parsed and kept for diagnostics, and a test may set a format the client
/// never asks for. Nothing here traps on any value: a format the client
/// cannot decode says so through `isDecodable`.
///
/// A decoded pixel is one 32-bit word of the surface: blue in bits 0 to 7,
/// green in bits 8 to 15, red in bits 16 to 23, and 255 in bits 24 to 31.
/// In memory that is blue, green, red, 255. The fourth byte is always 255,
/// whatever arrived (rfb.md 4.4).
struct RFBPixelFormat: Sendable, Equatable {
    /// How many bits one pixel takes on the wire: 8, 16 or 32.
    var bitsPerPixel: UInt8
    /// How many of them carry information.
    var depth: UInt8
    /// A pixel of 2 or 4 bytes travels most significant byte first.
    var bigEndian: Bool
    /// The pixel value holds red, green and blue fields; otherwise it is an
    /// index into a colour map, which this client never asks for.
    var trueColour: Bool
    var redMax: UInt16
    var greenMax: UInt16
    var blueMax: UInt16
    var redShift: UInt8
    var greenShift: UInt8
    var blueShift: UInt8

    // MARK: The three formats the client asks for (rfb.md 4.4)

    /// 32 bits, depth 24, 8 bits a colour, shifts 16, 8, 0: on the wire a
    /// pixel is blue, green, red and an unused byte, which is the surface's
    /// own layout.
    static let bits32 = RFBPixelFormat(
        bitsPerPixel: 32, depth: 24, bigEndian: false, trueColour: true,
        redMax: 255, greenMax: 255, blueMax: 255, redShift: 16, greenShift: 8, blueShift: 0)

    /// 16 bits, 5-6-5: rrrrrggg gggbbbbb, low byte first.
    static let bits16 = RFBPixelFormat(
        bitsPerPixel: 16, depth: 16, bigEndian: false, trueColour: true,
        redMax: 31, greenMax: 63, blueMax: 31, redShift: 11, greenShift: 5, blueShift: 0)

    /// 8 bits, 3-3-2: rrrgggbb.
    static let bits8 = RFBPixelFormat(
        bitsPerPixel: 8, depth: 8, bigEndian: false, trueColour: true,
        redMax: 7, greenMax: 7, blueMax: 3, redShift: 5, greenShift: 2, blueShift: 0)

    init(bitsPerPixel: UInt8, depth: UInt8, bigEndian: Bool, trueColour: Bool,
         redMax: UInt16, greenMax: UInt16, blueMax: UInt16,
         redShift: UInt8, greenShift: UInt8, blueShift: UInt8) {
        self.bitsPerPixel = bitsPerPixel
        self.depth = depth
        self.bigEndian = bigEndian
        self.trueColour = trueColour
        self.redMax = redMax
        self.greenMax = greenMax
        self.blueMax = blueMax
        self.redShift = redShift
        self.greenShift = greenShift
        self.blueShift = blueShift
    }

    init(_ choice: RFBPixelFormatChoice) {
        switch choice {
        case .bits32: self = .bits32
        case .bits16: self = .bits16
        case .bits8: self = .bits8
        }
    }

    // MARK: On the wire (rfb.md 4.1)

    /// The 16 bytes. The three maxima are big-endian whatever `bigEndian`
    /// says; a flag is sent as 1; the three padding bytes are zero.
    var wireBytes: [UInt8] {
        [
            bitsPerPixel, depth, bigEndian ? 1 : 0, trueColour ? 1 : 0,
            UInt8(truncatingIfNeeded: redMax >> 8), UInt8(truncatingIfNeeded: redMax),
            UInt8(truncatingIfNeeded: greenMax >> 8), UInt8(truncatingIfNeeded: greenMax),
            UInt8(truncatingIfNeeded: blueMax >> 8), UInt8(truncatingIfNeeded: blueMax),
            redShift, greenShift, blueShift, 0, 0, 0,
        ]
    }

    /// Reads the 16 bytes. Any values are taken as they are: a flag is true
    /// when its byte is not zero, and the padding is not examined.
    init(reading cursor: inout ByteCursor) throws(RFBFailure) {
        bitsPerPixel = try cursor.u8()
        depth = try cursor.u8()
        bigEndian = try cursor.u8() != 0
        trueColour = try cursor.u8() != 0
        redMax = try cursor.u16()
        greenMax = try cursor.u16()
        blueMax = try cursor.u16()
        redShift = try cursor.u8()
        greenShift = try cursor.u8()
        blueShift = try cursor.u8()
        try cursor.skip(3)
    }

    // MARK: Sizes

    /// Bytes of one PIXEL: 1, 2 or 4. Zero for a `bitsPerPixel` that the
    /// protocol does not have.
    var bytesPerPixel: Int {
        switch bitsPerPixel {
        case 8: return 1
        case 16: return 2
        case 32: return 4
        default: return 0
        }
    }

    /// Whether this client can turn pixels of this format into colours: true
    /// colour, a pixel of 1, 2 or 4 bytes, and every colour field inside it.
    var isDecodable: Bool {
        guard trueColour, bytesPerPixel != 0 else { return false }
        let bits = Int(bitsPerPixel)
        return Self.top(redMax, redShift) <= bits
            && Self.top(greenMax, greenShift) <= bits
            && Self.top(blueMax, blueShift) <= bits
    }

    /// Bytes of one CPIXEL, the compact pixel of ZRLE (rfb.md 7.5): the
    /// PIXEL itself, except that a true-colour format of 32 bits with a
    /// depth of 24 or less, whose colour bits all lie in the low three bytes
    /// of the pixel value or all in its high three, sends only those three.
    ///
    /// This is the text of both specifications, applied to the format the
    /// client sent. One server ignores the depth (rfb.md 7.5); the client's
    /// own 32-bit format has depth 24, so the two readings agree for it.
    var cpixelBytes: Int {
        guard bitsPerPixel == 32 else { return bytesPerPixel }
        return trueColour && depth <= 24 && (coloursFitLowThree || coloursFitHighThree) ? 3 : 4
    }

    /// For a 3-byte CPIXEL: whether the three bytes are the low three of the
    /// pixel value. When both groups would do, it is the low one.
    var cpixelIsLowThree: Bool { coloursFitLowThree }

    /// Bytes of one TPIXEL, the pixel of Tight (rfb.md 9.5): the PIXEL
    /// itself, except that a true-colour format of 32 bits with a depth of
    /// exactly 24 and exactly 8 bits a colour sends 3 bytes: red, green,
    /// blue, whatever its shifts and byte order are.
    var tpixelBytes: Int {
        tpixelIsRGB ? 3 : bytesPerPixel
    }

    /// The four-part rule of rfb.md 9.5. "32 bits means 3 bytes" is wrong: a
    /// depth of 32 gives a 4-byte TPIXEL.
    var tpixelIsRGB: Bool {
        trueColour && bitsPerPixel == 32 && depth == 24
            && redMax == 255 && greenMax == 255 && blueMax == 255
    }

    // MARK: From bytes to a pixel value (rfb.md 4.2)

    /// The value of a PIXEL whose bytes were loaded as they lie on the wire,
    /// the first byte lowest (a little-endian load of 1, 2 or 4 bytes).
    func pixelValue(loaded raw: UInt32) -> UInt32 {
        switch bitsPerPixel {
        case 8:
            return raw & 0xff
        case 16:
            let low = raw & 0xffff
            return bigEndian ? (low >> 8) | ((low & 0xff) << 8) : low
        default:
            return bigEndian ? raw.byteSwapped : raw
        }
    }

    /// The value of one PIXEL from its wire bytes. Nil unless there are
    /// exactly `bytesPerPixel` of them.
    func pixelValue(wire bytes: [UInt8]) -> UInt32? {
        guard bytesPerPixel != 0, bytes.count == bytesPerPixel else { return nil }
        var raw: UInt32 = 0
        for (index, byte) in bytes.enumerated() {
            raw |= UInt32(byte) << UInt32(8 * index)
        }
        return pixelValue(loaded: raw)
    }

    /// The value of a 3-byte CPIXEL from its bytes in wire order. Which
    /// three bytes of the pixel they are, and in which order, is the table
    /// of rfb.md 7.5: the order the whole pixel would have on the wire, with
    /// the fourth byte left out.
    func pixelValue(cpixel first: UInt8, _ second: UInt8, _ third: UInt8) -> UInt32 {
        let a = UInt32(first), b = UInt32(second), c = UInt32(third)
        switch (cpixelIsLowThree, bigEndian) {
        case (true, false): return a | b << 8 | c << 16
        case (true, true): return a << 16 | b << 8 | c
        case (false, false): return a << 8 | b << 16 | c << 24
        case (false, true): return a << 24 | b << 16 | c << 8
        }
    }

    // MARK: From a pixel value to a colour (rfb.md 4.2, 4.4)

    /// The surface word for a pixel value: each colour is shifted down,
    /// masked with its maximum and widened to 8 bits, and the fourth byte is
    /// 255.
    func word(ofPixelValue value: UInt32) -> UInt32 {
        // A shift of 32 or more gives zero; it does not trap.
        let red = Self.widen((value >> UInt32(redShift)) & UInt32(redMax), max: UInt32(redMax))
        let green = Self.widen((value >> UInt32(greenShift)) & UInt32(greenMax), max: UInt32(greenMax))
        let blue = Self.widen((value >> UInt32(blueShift)) & UInt32(blueMax), max: UInt32(blueMax))
        return Self.word(red: red, green: green, blue: blue)
    }

    /// The surface word for three colours of 8 bits each, such as the three
    /// bytes of an RGB TPIXEL.
    static func word(red: UInt32, green: UInt32, blue: UInt32) -> UInt32 {
        0xff00_0000 | (red & 0xff) << 16 | (green & 0xff) << 8 | (blue & 0xff)
    }

    /// Widens a colour of fewer than 8 bits: `(c * 255 + max / 2) / max`,
    /// the rounding form (rfb.md 4.4). Zero stays zero and the maximum
    /// becomes 255. A value above the maximum counts as the maximum, and a
    /// maximum of zero is a field with no bits: always zero.
    static func widen(_ value: UInt32, max: UInt32) -> UInt32 {
        guard max != 0 else { return 0 }
        // A maximum is 16 bits on the wire, so the product stays under 2^24.
        let bounded = min(value, max) & 0xffff
        let limit = max & 0xffff
        guard limit != 0 else { return 0 }
        return (bounded * 255 + limit / 2) / limit
    }

    /// The 256 widened values of one colour whose maximum is at most 255,
    /// indexed by the colour: the "small table per channel" of rfb.md 4.4.
    /// Indices above the maximum hold 255.
    static func channelTable(max: UInt16) -> [UInt8] {
        (0..<256).map { UInt8(truncatingIfNeeded: widen(UInt32($0), max: UInt32(max))) }
    }

    /// Every surface word of an 8-bit or 16-bit format, indexed by the
    /// pixel's bytes loaded as they lie on the wire, the first byte lowest:
    /// 256 or 65,536 words. Built once, when the format is set. The index
    /// honours the format's byte order, so a big-endian format goes through
    /// the same loop as a little-endian one. Nil for a format of another
    /// size.
    func wordTable() -> [UInt32]? {
        let count: UInt32
        switch bitsPerPixel {
        case 8: count = 1 << 8
        case 16: count = 1 << 16
        default: return nil
        }
        return (0..<count).map { word(ofPixelValue: pixelValue(loaded: $0)) }
    }

    // MARK: Where the colour bits lie

    /// One past the highest bit a colour field occupies; zero for a field
    /// with no bits.
    private static func top(_ max: UInt16, _ shift: UInt8) -> Int {
        let bits = UInt16.bitWidth - max.leadingZeroBitCount
        return bits == 0 ? 0 : Int(shift) + bits
    }

    /// All colour bits are in bits 0 to 23 of the pixel value.
    private var coloursFitLowThree: Bool {
        Self.top(redMax, redShift) <= 24 && Self.top(greenMax, greenShift) <= 24
            && Self.top(blueMax, blueShift) <= 24
    }

    /// All colour bits are in bits 8 to 31 of the pixel value.
    private var coloursFitHighThree: Bool {
        func high(_ max: UInt16, _ shift: UInt8) -> Bool {
            max == 0 || (shift >= 8 && Self.top(max, shift) <= 32)
        }
        return high(redMax, redShift) && high(greenMax, greenShift) && high(blueMax, blueShift)
    }
}
