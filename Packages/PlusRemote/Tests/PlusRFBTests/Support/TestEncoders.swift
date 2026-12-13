/// A picture for the test encoders: the pixel values of one format, row by
/// row from the top. A value is the number of rfb.md 4.2, before any colour
/// is taken out of it, so a picture can also hold bits that belong to no
/// colour.
struct TestImage: Equatable {
    var width: Int
    var height: Int
    var values: [Int]

    init(width: Int, height: Int, values: [Int]) {
        self.width = width
        self.height = height
        self.values = values
    }

    /// One value everywhere.
    init(width: Int, height: Int, value: Int) {
        self.init(width: width, height: height, values: [Int](repeating: value, count: width * height))
    }

    subscript(x: Int, y: Int) -> Int {
        get { values[y * width + x] }
        set { values[y * width + x] = newValue }
    }

    func cropped(x: Int, y: Int, width: Int, height: Int) -> TestImage {
        var part: [Int] = []
        for row in 0..<height {
            for column in 0..<width {
                part.append(self[x + column, y + row])
            }
        }
        return TestImage(width: width, height: height, values: part)
    }

    /// Every pixel drawn by itself: any value its bytes can hold, also in
    /// bits that carry no colour.
    static func noise(width: Int, height: Int, format: ReferenceDecoder.Format,
                      using generator: inout SplitMix64) -> TestImage {
        let bound = format.bitsPerPixel >= 32 ? 1 << 32 : 1 << format.bitsPerPixel
        var values: [Int] = []
        for _ in 0..<(width * height) { values.append(generator.below(bound)) }
        return TestImage(width: width, height: height, values: values)
    }

    /// A picture such as a desktop has: flat areas of a few colours, some
    /// lines of text-like speckle, a block of noise. `colours` values are
    /// drawn, and every pixel is one of them unless it lies in the noise.
    static func desktop(width: Int, height: Int, format: ReferenceDecoder.Format, colours: Int,
                        using generator: inout SplitMix64) -> TestImage {
        let bound = format.bitsPerPixel >= 32 ? 1 << 32 : 1 << format.bitsPerPixel
        var palette: [Int] = []
        for _ in 0..<max(1, colours) { palette.append(generator.below(bound)) }
        var image = TestImage(width: width, height: height, value: palette[0])
        guard width > 0, height > 0 else { return image }
        // Flat rectangles.
        for _ in 0..<(3 + generator.below(6)) {
            let colour = palette[generator.below(palette.count)]
            let left = generator.below(width)
            let top = generator.below(height)
            let right = min(width, left + 1 + generator.below(width))
            let bottom = min(height, top + 1 + generator.below(height))
            for y in top..<bottom {
                for x in left..<right { image[x, y] = colour }
            }
        }
        // Speckle: single pixels and short runs.
        for _ in 0..<(width * height / 9) {
            let colour = palette[generator.below(palette.count)]
            let x = generator.below(width)
            let y = generator.below(height)
            let run = 1 + generator.below(4)
            for column in x..<min(width, x + run) { image[column, y] = colour }
        }
        // Now and then a block in which every pixel differs.
        if generator.below(3) == 0 {
            let left = generator.below(width)
            let top = generator.below(height)
            for y in top..<min(height, top + 1 + generator.below(24)) {
                for x in left..<min(width, left + 1 + generator.below(24)) { image[x, y] = generator.below(bound) }
            }
        }
        return image
    }
}

/// What an encoder wrote, and where in it every length and every count
/// lies, for a test that wants to set one to another value.
struct Encoded: Equatable {
    struct Field: Equatable {
        enum Kind: Equatable {
            /// The mask byte of a Hextile tile.
            case hextileMask
            /// The number of subrectangles of a Hextile tile.
            case hextileSubrectCount
            /// The four bytes that say how long a ZRLE rectangle's data is.
            case zrleLength
        }

        var kind: Kind
        var offset: Int
        var size: Int
    }

    var bytes: [UInt8] = []
    var fields: [Field] = []

    mutating func note(_ kind: Field.Kind, size: Int = 1) {
        fields.append(Field(kind: kind, offset: bytes.count, size: size))
    }

    /// This, after `prefix`: the fields move with their bytes.
    func prefixed(by prefix: [UInt8]) -> Encoded {
        Encoded(bytes: prefix + bytes,
                fields: fields.map { Field(kind: $0.kind, offset: $0.offset + prefix.count, size: $0.size) })
    }
}

/// Our own small encoders, written from docs/protocol/rfb.md and from
/// nothing else. They make what a server could send; the client's decoders
/// and the reference decoder are then asked what it shows. They are test
/// tools: plain, and not fast.
enum TestEncoders {
    typealias Format = ReferenceDecoder.Format

    // MARK: Raw (rfb.md 7.2)

    /// `width * height` PIXELs, row by row.
    static func raw(_ image: TestImage, format: Format) -> Encoded {
        var encoded = Encoded()
        for value in image.values { encoded.bytes += format.pixel(ofValue: value) }
        return encoded
    }

    // MARK: CopyRect (rfb.md 7.3)

    /// The source position: two U16.
    static func copyRect(sourceX: Int, sourceY: Int) -> Encoded {
        Encoded(bytes: u16(sourceX) + u16(sourceY), fields: [])
    }

    // MARK: Hextile (rfb.md 7.4)

    /// How the Hextile encoder chooses among the ways a tile can be sent.
    enum HextileStyle: Equatable {
        /// The shortest of what applies: a bare background, subrectangles of
        /// one foreground, subrectangles with a colour each, or raw. A
        /// colour is sent only when the tile before did not leave it.
        case shortest
        /// Every tile raw.
        case raw
        /// Subrectangles carry their own colour wherever a tile has any.
        case coloured
        /// Background and foreground are sent with every tile that uses
        /// them, also when the tile before left the same.
        case alwaysSpecified
        /// One of the above for each tile, drawn from the generator.
        case mixed
    }

    private struct Subrect {
        var x: Int
        var y: Int
        var width: Int
        var height: Int
        var value: Int
    }

    /// The rectangle's tiles, 16 by 16 from its top-left corner, narrower
    /// in the last column and shorter in the last row.
    static func hextile(_ image: TestImage, format: Format, style: HextileStyle = .shortest,
                        using generator: inout SplitMix64) -> Encoded {
        var encoded = Encoded()
        // What a server may rely on from the tile before, by the rules of
        // rfb.md 7.4.
        var background: Int?
        var foreground: Int?
        var tileY = 0
        while tileY < image.height {
            let tileHeight = min(16, image.height - tileY)
            var tileX = 0
            while tileX < image.width {
                let tileWidth = min(16, image.width - tileX)
                let tile = image.cropped(x: tileX, y: tileY, width: tileWidth, height: tileHeight)
                var tileStyle = style
                if style == .mixed {
                    tileStyle = [.shortest, .raw, .coloured, .alwaysSpecified][generator.below(4)]
                }
                hextileTile(tile, format: format, style: tileStyle, background: &background,
                            foreground: &foreground, into: &encoded)
                tileX += 16
            }
            tileY += 16
        }
        return encoded
    }

    private static func hextileTile(_ tile: TestImage, format: Format, style: HextileStyle,
                                    background: inout Int?, foreground: inout Int?, into encoded: inout Encoded) {
        func rawTile() {
            encoded.note(.hextileMask)
            encoded.bytes.append(1)
            for value in tile.values { encoded.bytes += format.pixel(ofValue: value) }
            // Neither colour carries across a raw tile.
            background = nil
            foreground = nil
        }
        if style == .raw { return rawTile() }

        // The background is the value most pixels have; the first of them
        // when several share the lead.
        var counts: [Int: Int] = [:]
        for value in tile.values { counts[value, default: 0] += 1 }
        var tileBackground = tile.values[0]
        for value in tile.values where counts[value, default: 0] > counts[tileBackground, default: 0] {
            tileBackground = value
        }
        // Everything else as subrectangles: runs along a row, joined with
        // the run above when that one has the same place, width and value.
        var subrects: [Subrect] = []
        for y in 0..<tile.height {
            var x = 0
            while x < tile.width {
                let value = tile[x, y]
                if value == tileBackground {
                    x += 1
                    continue
                }
                var end = x + 1
                while end < tile.width, tile[end, y] == value { end += 1 }
                if let above = subrects.firstIndex(where: {
                    $0.x == x && $0.width == end - x && $0.value == value && $0.y + $0.height == y
                }) {
                    subrects[above].height += 1
                } else {
                    subrects.append(Subrect(x: x, y: y, width: end - x, height: 1, value: value))
                }
                x = end
            }
        }
        let values = Set(subrects.map(\.value))
        let coloured = values.count > 1 || (style == .coloured && !subrects.isEmpty)
        let size = format.bytesPerPixel
        let rawLength = 1 + tile.values.count * size
        let length = 2 + 2 * size + subrects.count * (2 + (coloured ? size : 0))
        if subrects.count > 255 || (style == .shortest && length > rawLength) { return rawTile() }

        var mask: UInt8 = 0
        var fields: [UInt8] = []
        if background != tileBackground || style == .alwaysSpecified {
            mask |= 2
            fields += format.pixel(ofValue: tileBackground)
        }
        background = tileBackground
        if !subrects.isEmpty {
            mask |= 8
            if coloured {
                mask |= 16
                // A foreground does not carry across a tile whose
                // subrectangles had colours of their own.
                foreground = nil
            } else if let value = values.first {
                if foreground != value || style == .alwaysSpecified {
                    mask |= 4
                    fields += format.pixel(ofValue: value)
                }
                foreground = value
            }
        }
        encoded.note(.hextileMask)
        encoded.bytes.append(mask)
        encoded.bytes += fields
        guard !subrects.isEmpty else { return }
        encoded.note(.hextileSubrectCount)
        encoded.bytes.append(UInt8(subrects.count))
        for subrect in subrects {
            if coloured { encoded.bytes += format.pixel(ofValue: subrect.value) }
            encoded.bytes.append(UInt8(subrect.x * 16 + subrect.y))
            encoded.bytes.append(UInt8((subrect.width - 1) * 16 + (subrect.height - 1)))
        }
    }

    // MARK: Messages

    /// One rectangle: its 12-byte header (rfb.md 6.1) and its data.
    static func rectangle(x: Int, y: Int, width: Int, height: Int, encoding: Int32, _ data: Encoded) -> Encoded {
        data.prefixed(by: rectHeader(x, y, width, height, encoding))
    }

    /// One FramebufferUpdate message that holds these rectangles (rfb.md
    /// 6.1), type byte included.
    static func update(_ rectangles: [Encoded]) -> Encoded {
        var message = Encoded(bytes: updateHeader(rectangles: rectangles.count), fields: [])
        for rectangle in rectangles {
            let moved = rectangle.prefixed(by: message.bytes)
            message.bytes = moved.bytes
            message.fields += moved.fields
        }
        return message
    }
}
