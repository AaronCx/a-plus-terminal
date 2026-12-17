@testable import PlusRFB

/// Bytes of a host with a list of where its counts, lengths, numbers and
/// control bytes lie, so that a mutation can aim at one of them instead of
/// waiting for chance to hit it.
struct FuzzStream {
    struct Field {
        enum Kind: Equatable {
            /// A count, a length, a size or a place, big-endian. `bound` is
            /// the largest value the client should accept here.
            case number(bound: Int)
            /// An encoding number (docs/protocol/rfb.md, section 6.1).
            case encoding
            /// A byte whose values mean different things: a message type,
            /// a Hextile mask, a ZRLE subencoding, a security type.
            case control
        }

        var offset: Int
        var size: Int
        var kind: Kind

        /// The largest number the field's bytes can say.
        var largest: Int { size >= 4 ? 0xffff_ffff : (1 << (8 * size)) - 1 }
    }

    var bytes: [UInt8] = []
    private(set) var fields: [Field] = []

    var count: Int { bytes.count }

    // MARK: Putting one together

    mutating func append(_ more: [UInt8]) {
        bytes += more
    }

    mutating func append(_ more: FuzzStream) {
        fields += more.fields.map { Field(offset: $0.offset + bytes.count, size: $0.size, kind: $0.kind) }
        bytes += more.bytes
    }

    mutating func number(_ value: Int, size: Int, bound: Int) {
        fields.append(Field(offset: bytes.count, size: size, kind: .number(bound: bound)))
        bytes += Self.bigEndian(value, size: size)
    }

    mutating func control(_ value: UInt8) {
        fields.append(Field(offset: bytes.count, size: 1, kind: .control))
        bytes.append(value)
    }

    mutating func encoding(_ value: Int32) {
        fields.append(Field(offset: bytes.count, size: 4, kind: .encoding))
        bytes += u32(UInt32(bitPattern: value))
    }

    /// What a test encoder wrote, whose own list says where its masks, its
    /// counts and its lengths are.
    mutating func append(_ encoded: Encoded, lengthBound: Int) {
        for field in encoded.fields {
            let kind: Field.Kind
            switch field.kind {
            case .hextileMask: kind = .control
            case .hextileSubrectCount: kind = .number(bound: 255)
            case .zrleLength: kind = .number(bound: lengthBound)
            }
            fields.append(Field(offset: bytes.count + field.offset, size: field.size, kind: kind))
        }
        bytes += encoded.bytes
    }

    static func bigEndian(_ value: Int, size: Int) -> [UInt8] {
        (0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    // MARK: Changing one

    /// The values a count or a length breaks at: nothing, one, the limit
    /// and its two neighbours, the largest the field can say, and any.
    static func edge(bound: Int, largest: Int, using generator: inout SplitMix64) -> Int {
        let value: Int
        switch generator.below(8) {
        case 0: value = 0
        case 1: value = 1
        case 2: value = bound - 1
        case 3: value = bound
        case 4: value = bound + 1
        case 5: value = largest
        case 6: value = generator.below(largest + 1)
        default: value = generator.below(bound + 1)
        }
        return min(max(0, value), largest)
    }

    static func anyBytes(_ count: Int, using generator: inout SplitMix64) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count)
        while bytes.count < count {
            var drawn = generator.next()
            for _ in 0..<min(8, count - bytes.count) {
                bytes.append(UInt8(truncatingIfNeeded: drawn))
                drawn >>= 8
            }
        }
        return bytes
    }

    /// Between one and three changes, or now and then none: an input that
    /// was not changed has to be taken. Says what was done.
    ///
    /// - Parameter other: a second input, whose end can take this one's
    ///   place.
    mutating func mutate(splicing other: [UInt8], using generator: inout SplitMix64) -> String {
        guard generator.below(12) > 0 else { return "unchanged" }
        var done: [String] = []
        for _ in 0..<(1 + generator.below(3)) {
            done.append(changeOnce(splicing: other, using: &generator))
        }
        return done.joined(separator: ", ")
    }

    private mutating func changeOnce(splicing other: [UInt8], using generator: inout SplitMix64) -> String {
        guard !bytes.isEmpty else { return "nothing to change" }
        switch generator.below(12) {
        case 0, 1, 2, 3:
            // One field, set to a value that fields of its kind break at.
            guard !fields.isEmpty else { return flipBit(using: &generator) }
            let field = fields[generator.below(fields.count)]
            guard field.offset + field.size <= bytes.count else { return flipBit(using: &generator) }
            let value: [UInt8]
            switch field.kind {
            case .number(let bound):
                value = Self.bigEndian(Self.edge(bound: bound, largest: field.largest, using: &generator), size: field.size)
            case .encoding:
                // Those the client lists, those it does not, and any.
                let known: [Int32] = [0, 1, 5, 16, -239, -223, -224, 2, 7, 15, -308, -312, -313, -232]
                let drawn = generator.below(known.count + 2)
                value = u32(drawn < known.count ? UInt32(bitPattern: known[drawn]) : UInt32(truncatingIfNeeded: generator.next()))
            case .control:
                let known: [UInt8] = [0, 1, 2, 3, 8, 16, 17, 31, 32, 127, 128, 129, 130, 150, 248, 255]
                let drawn = generator.below(known.count * 2)
                value = [drawn < known.count ? known[drawn] : UInt8(truncatingIfNeeded: generator.next())]
            }
            bytes.replaceSubrange(field.offset..<field.offset + field.size, with: value)
            return "field at \(field.offset) set to \(hexString(value))"
        case 4, 5:
            let end = generator.below(bytes.count)
            remove(end..<bytes.count)
            return "cut at \(end)"
        case 6:
            let start = generator.below(bytes.count)
            let count = min(bytes.count - start, 1 + generator.below(8))
            let edges: [UInt8] = [0x00, 0x01, 0x7f, 0x80, 0xfe, 0xff]
            let value = generator.below(2) == 0 ? [UInt8](repeating: edges[generator.below(edges.count)], count: count)
                : Self.anyBytes(count, using: &generator)
            bytes.replaceSubrange(start..<start + count, with: value)
            return "\(count) bytes overwritten at \(start)"
        case 7:
            let start = generator.below(bytes.count)
            let count = min(bytes.count - start, 1 + generator.below(32))
            insert(Array(bytes[start..<start + count]), at: start)
            return "\(count) bytes repeated at \(start)"
        case 8:
            let start = generator.below(bytes.count)
            let count = min(bytes.count - start, 1 + generator.below(32))
            remove(start..<start + count)
            return "\(count) bytes removed at \(start)"
        case 9:
            let start = generator.below(bytes.count)
            let from = generator.below(other.count + 1)
            remove(start..<bytes.count)
            bytes += other[from...]
            return "spliced at \(start)"
        default:
            return flipBit(using: &generator)
        }
    }

    private mutating func flipBit(using generator: inout SplitMix64) -> String {
        let at = generator.below(bytes.count)
        let bit = generator.below(8)
        bytes[at] ^= 1 << UInt8(bit)
        return "bit \(bit) flipped at \(at)"
    }

    private mutating func remove(_ range: Range<Int>) {
        bytes.removeSubrange(range)
        fields = fields.compactMap { field in
            if field.offset + field.size <= range.lowerBound { return field }
            if field.offset >= range.upperBound {
                return Field(offset: field.offset - range.count, size: field.size, kind: field.kind)
            }
            return nil
        }
    }

    private mutating func insert(_ more: [UInt8], at place: Int) {
        bytes.insert(contentsOf: more, at: place)
        fields = fields.compactMap { field in
            if field.offset + field.size <= place { return field }
            if field.offset >= place { return Field(offset: field.offset + more.count, size: field.size, kind: field.kind) }
            return nil
        }
    }
}

/// The messages of a host, made from a generator: valid ones, with every
/// field noted.
struct FuzzSession {
    /// The limits the fuzz tests run under: small enough that each is
    /// reached by an input of a few hundred bytes, and that the largest
    /// framebuffer a stream can ask for costs next to nothing.
    static let limits: RFBLimits = {
        var limits = RFBLimits.standard
        limits.reasonKeptBytes = 60
        limits.reasonLengthMaximum = 200
        limits.nameKeptBytes = 40
        limits.nameLengthMaximum = 200
        limits.framebufferSide = 320
        limits.framebufferPixels = 64_000
        limits.cursorSide = 40
        limits.cutTextKeptBytes = 120
        // Keys of 16 to 48 bytes: the account login's arithmetic stays
        // cheap in an unoptimised build.
        limits.loginKeyBytes = 16...48
        return limits
    }()

    /// A stretch of the stream. What a ZRLE rectangle's tiles compress to
    /// depends on every one before it, so they are kept as they are until
    /// the stream is put together.
    private enum Part {
        case bytes(FuzzStream)
        case zrle(tiles: FuzzStream, lengthBound: Int)
    }

    let format: ReferenceDecoder.Format
    /// The framebuffer at the start of the stream.
    let width: Int
    let height: Int
    /// The whole stream, valid from its first byte to its last.
    private(set) var stream = FuzzStream()

    private var parts: [Part] = []
    /// The framebuffer as it is at this point of the stream.
    private var screen: (width: Int, height: Int)
    private let compression: ZRLEStream.Mode
    /// One rectangle in this many is a DesktopSize, when `others` is set.
    private let sizeChangeOdds: Int

    /// - Parameter encodings: what the rectangles are drawn from. With
    ///   `others`, the messages that bring no rectangles are mixed in, and
    ///   the pseudo-rectangles.
    /// - Parameter sizeChangeOdds: with `others`, one rectangle in this many
    ///   changes the size.
    init(format: ReferenceDecoder.Format, encodings: [Int32], others: Bool, sizeChangeOdds: Int = 8,
         using generator: inout SplitMix64) {
        self.format = format
        self.sizeChangeOdds = max(1, sizeChangeOdds)
        (width, height) = Self.size(using: &generator)
        screen = (width, height)
        compression = generator.below(3) == 0 ? .stored : .deflate(level: Int32(1 + generator.below(9)))
        for _ in 0..<(1 + generator.below(3)) {
            if others, generator.below(3) == 0 { parts.append(.bytes(Self.smallMessage(using: &generator))) }
            addUpdate(encodings, others: others, using: &generator)
        }
        stream = assembled()
    }

    private func assembled(changing changed: [Int: FuzzStream] = [:]) -> FuzzStream {
        let compressor = ZRLEStream(compression)
        var whole = FuzzStream()
        for (index, part) in parts.enumerated() {
            switch part {
            case .bytes(let bytes):
                whole.append(bytes)
            case .zrle(let tiles, let lengthBound):
                whole.append(TestEncoders.zrle(tiles: (changed[index] ?? tiles).bytes, on: compressor), lengthBound: lengthBound)
            }
        }
        return whole
    }

    /// The stream with a fault inside one ZRLE rectangle's compressed data,
    /// where no change of the stream's own bytes would put it: the tiles
    /// are changed before they are compressed. Nil when there is no such
    /// rectangle.
    func withChangedTiles(using generator: inout SplitMix64) -> (stream: FuzzStream, what: String)? {
        var places: [Int] = []
        for (index, part) in parts.enumerated() {
            if case .zrle(let tiles, _) = part, tiles.count > 0 { places.append(index) }
        }
        guard !places.isEmpty else { return nil }
        let place = places[generator.below(places.count)]
        guard case .zrle(var tiles, _) = parts[place] else { return nil }
        let what = tiles.mutate(splicing: tiles.bytes, using: &generator)
        return (assembled(changing: [place: tiles]), "tiles " + what)
    }

    /// From 1 by 1 to 300 by 200, mostly small: a case costs what its
    /// pixels cost.
    static func size(using generator: inout SplitMix64) -> (width: Int, height: Int) {
        switch generator.below(40) {
        case 0: return (1 + generator.below(300), 1 + generator.below(200))
        case 1...4: return (1 + generator.below(110), 1 + generator.below(80))
        default: return (1 + generator.below(34), 1 + generator.below(22))
        }
    }

    /// Bell, SetColourMapEntries or ServerCutText (rfb.md 6.2 to 6.4).
    static func smallMessage(using generator: inout SplitMix64) -> FuzzStream {
        var message = FuzzStream()
        switch generator.below(3) {
        case 0:
            message.control(2)
        case 1:
            let colours = generator.below(6)
            message.control(1)
            message.append([0, 0, 0])
            message.number(colours, size: 2, bound: 65_535)
            message.append(FuzzStream.anyBytes(6 * colours, using: &generator))
        default:
            // Around what is kept of one.
            let length = generator.below(2) == 0 ? generator.below(12) : generator.below(2 * limits.cutTextKeptBytes)
            message.control(3)
            message.append([0, 0, 0])
            message.number(length, size: 4, bound: limits.cutTextKeptBytes)
            message.append(FuzzStream.anyBytes(length, using: &generator))
        }
        return message
    }

    private mutating func addUpdate(_ encodings: [Int32], others: Bool, using generator: inout SplitMix64) {
        var chosen: [Int32] = []
        for _ in 0..<(others ? generator.below(5) : 1 + generator.below(3)) {
            var encoding = encodings[generator.below(encodings.count)]
            if others, generator.below(sizeChangeOdds) == 0 { encoding = RFBNumbers.PseudoEncoding.desktopSize }
            // Now and then a run of changes of size, as a host that changes
            // it again and again sends them (rfb.md 8.2; 19, row 32).
            let run = encoding == RFBNumbers.PseudoEncoding.desktopSize && generator.below(4) == 0 ? 2 + generator.below(7) : 1
            chosen += Array(repeating: encoding, count: run)
        }
        let count = chosen.count
        var header = FuzzStream()
        header.control(0)
        header.append([0])
        let endsEarly = generator.below(3) == 0
        // With a LastRect the header may announce any larger number.
        let announced = endsEarly ? [65_535, count + 1 + generator.below(9)][generator.below(2)] : count
        header.number(announced, size: 2, bound: count)
        parts.append(.bytes(header))
        for encoding in chosen {
            addRectangle(encoding, using: &generator)
        }
        if endsEarly {
            var last = FuzzStream()
            last.append([0, 0, 0, 0, 0, 0, 0, 0])
            last.encoding(RFBNumbers.PseudoEncoding.lastRect)
            parts.append(.bytes(last))
        }
    }

    private mutating func addRectangle(_ encoding: Int32, using generator: inout SplitMix64) {
        switch encoding {
        case RFBNumbers.PseudoEncoding.desktopSize:
            let (width, height) = Self.size(using: &generator)
            screen = (width, height)
            return parts.append(.bytes(header(generator.below(9), generator.below(9), width, height, encoding)))
        case RFBNumbers.PseudoEncoding.cursor:
            let side = Self.limits.cursorSide
            let width = generator.below(10) == 0 ? side : generator.below(12)
            let height = generator.below(10) == 0 ? side : generator.below(12)
            var shape = header(generator.below(20), generator.below(20), width, height, encoding, bound: (side, side))
            if width > 0, height > 0 {
                shape.append(FuzzStream.anyBytes(width * height * format.bytesPerPixel + (width + 7) / 8 * height,
                                                 using: &generator))
            }
            return parts.append(.bytes(shape))
        default:
            break
        }
        // A pixel rectangle inside the screen, now and then of no width or
        // no height. Of more than two thousand pixels only seldom where
        // each costs the plain decoder much.
        var width = generator.below(screen.width + 1)
        var height = generator.below(screen.height + 1)
        let isCheap = encoding == RFBNumbers.Encoding.raw || encoding == RFBNumbers.Encoding.copyRect
        if width * height > 2_000, generator.below(isCheap ? 3 : 12) > 0 {
            width = min(width, 70)
            height = min(height, 28)
        }
        let x = generator.below(screen.width - width + 1)
        let y = generator.below(screen.height - height + 1)
        var rectangle = header(x, y, width, height, encoding)
        if encoding == RFBNumbers.Encoding.copyRect {
            rectangle.number(generator.below(screen.width - width + 1), size: 2, bound: screen.width - width)
            rectangle.number(generator.below(screen.height - height + 1), size: 2, bound: screen.height - height)
            return parts.append(.bytes(rectangle))
        }
        let image = generator.below(4) == 0
            ? TestImage.noise(width: width, height: height, format: format, using: &generator)
            : TestImage.desktop(width: width, height: height, format: format, colours: 1 + generator.below(20), using: &generator)
        switch encoding {
        case RFBNumbers.Encoding.hextile:
            rectangle.append(TestEncoders.hextile(image, format: format, style: .mixed, using: &generator), lengthBound: 0)
        case RFBNumbers.Encoding.zrle:
            parts.append(.bytes(rectangle))
            // rfb.md 19, row 11.
            let tiles = ((width + 63) / 64) * ((height + 63) / 64)
            return parts.append(.zrle(tiles: Self.zrleTiles(image, format: format, using: &generator),
                                      lengthBound: 2 * (tiles + width * height * (format.bytesPerCPixel + 1)) + 1_024))
        default:
            rectangle.append(TestEncoders.raw(image, format: format).bytes)
        }
        parts.append(.bytes(rectangle))
    }

    private func header(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ encoding: Int32,
                        bound: (width: Int, height: Int)? = nil) -> FuzzStream {
        let bound = bound ?? screen
        var header = FuzzStream()
        header.number(x, size: 2, bound: max(0, bound.width - width))
        header.number(y, size: 2, bound: max(0, bound.height - height))
        header.number(width, size: 2, bound: bound.width)
        header.number(height, size: 2, bound: bound.height)
        header.encoding(encoding)
        return header
    }

    /// A rectangle's tiles before compression (rfb.md 7.6), each with its
    /// subencoding noted.
    static func zrleTiles(_ image: TestImage, format: ReferenceDecoder.Format,
                          using generator: inout SplitMix64) -> FuzzStream {
        var tiles = FuzzStream()
        var tileY = 0
        while tileY < image.height {
            var tileX = 0
            while tileX < image.width {
                let tile = image.cropped(x: tileX, y: tileY, width: min(64, image.width - tileX),
                                         height: min(64, image.height - tileY))
                let bytes = TestEncoders.zrleTile(tile, format: format, kind: .any,
                                                  longRunsOfOne: generator.below(6) == 0, using: &generator)
                tiles.control(bytes[0])
                tiles.append(Array(bytes.dropFirst()))
                tileX += 64
            }
            tileY += 64
        }
        return tiles
    }
}
