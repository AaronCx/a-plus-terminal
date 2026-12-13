/// The memory the decoders of one connection work in besides the surface:
/// the colour table of the pixel format, the buffer in which a unit of
/// input that arrived in pieces is put together, and what ZRLE decompresses
/// into.
///
/// Everything is allocated once, when the connection's format is known, at
/// a size that is a proven maximum, and nothing is allocated again while
/// rectangles are decoded. `allocations` counts every request this object
/// makes of the system, so that a test can see that decoding makes none.
///
/// Owned by whoever decodes: created, used and released on one thread. Not
/// `Sendable`.
final class DecodeScratch {
    /// The bytes of the longest unit a decoder asks for in one piece: a
    /// Hextile tile with 255 coloured subrectangles in a format of 4 bytes
    /// a pixel, `2 + 2 * 4 + 255 * (4 + 2)` (docs/protocol/rfb.md, section
    /// 7.4). A raw tile of that format is `1 + 256 * 4`, which is less.
    static let unitCapacity = 1_540

    let format: RFBPixelFormat
    /// What the pixel loops need of the format. It points into this object.
    let layout: PixelLayout
    /// Where a unit that a chunk boundary cut is completed.
    let unit: UnsafeMutableRawBufferPointer
    /// Where ZRLE's decompressed bytes land: twice the largest tile of
    /// this format (rfb.md 7.6), so that a whole tile is always in one
    /// piece and never more than that is decompressed ahead.
    let inflated: UnsafeMutableRawBufferPointer
    /// Room for a ZRLE tile's palette: 127 colours at most.
    let palette: UnsafeMutablePointer<UInt32>
    /// How many times this object asked the system for memory.
    private(set) var allocations = 0

    /// The most one of these can take, in bytes: the 16-bit format's table
    /// of 65,536 words, the unit, two of the longest ZRLE tile there is,
    /// which is one of 4-byte CPIXELs, and the palette.
    static let largestByteCount = 65_536 * 4 + unitCapacity + 2 * ZRLETile.largestByteCount(cpixel: 4) + 128 * 4

    private let table: UnsafeMutablePointer<UInt32>?
    private let counted: CountedMemory?

    /// Nil for a format the client cannot decode (`RFBPixelFormat.isDecodable`).
    init?(format: RFBPixelFormat, limits: RFBLimits = .standard) {
        guard format.isDecodable else { return nil }
        self.format = format
        var requests = 0
        var words: UnsafeMutablePointer<UInt32>?
        var tableBytes = 0
        if let entries = format.wordTable() {
            // 256 or 65,536 words, built once (rfb.md 4.4).
            let memory = UnsafeMutablePointer<UInt32>.allocate(capacity: entries.count)
            memory.initialize(from: entries, count: entries.count)
            words = memory
            tableBytes = entries.count * 4
            requests += 1
        }
        let bytes = UnsafeMutableRawBufferPointer.allocate(byteCount: Self.unitCapacity, alignment: 16)
        bytes.initializeMemory(as: UInt8.self, repeating: 0)
        requests += 1
        guard let layout = PixelLayout(format: format, table: UnsafePointer(words)) else {
            words?.deallocate()
            bytes.deallocate()
            return nil
        }
        // At most 2 * 20,481 bytes, for a CPIXEL of 4.
        let tiles = UnsafeMutableRawBufferPointer.allocate(
            byteCount: 2 * ZRLETile.largestByteCount(cpixel: layout.cpixelBytes), alignment: 16)
        tiles.initializeMemory(as: UInt8.self, repeating: 0)
        requests += 1
        let colours = UnsafeMutablePointer<UInt32>.allocate(capacity: 128)
        colours.initialize(repeating: 0, count: 128)
        requests += 1
        table = words
        unit = bytes
        inflated = tiles
        palette = colours
        self.layout = layout
        allocations = requests
        counted = limits.counted(tableBytes + bytes.count + tiles.count + 128 * 4)
    }

    deinit {
        table?.deallocate()
        unit.deallocate()
        inflated.deallocate()
        palette.deallocate()
    }
}

/// Gives a decoder its input in the pieces it needs.
///
/// Payload reaches a decoder as slices of any size: a chunk boundary can
/// fall inside a pixel, a tile or a row. A decoder that needs some bytes in
/// one piece asks here. When they all lie in the slice it was given, it gets
/// their address there and nothing is copied; when a boundary cuts them,
/// they are put together in the scratch buffer, across as many calls as it
/// takes.
///
/// A unit may be asked for in steps that grow: first the one byte that says
/// how long the rest is, then all of it. What `available` returned stays
/// where it is until `take`.
struct ByteFeed {
    private let scratch: UnsafeMutableRawBufferPointer
    /// Bytes of an unfinished unit that lie in the scratch buffer.
    private var held = 0

    init(_ scratch: DecodeScratch) {
        self.scratch = scratch.unit
    }

    /// Whether nothing of an unfinished unit is being kept.
    var isEmpty: Bool { held == 0 }

    /// The next `count` bytes of the stream in one piece, without taking
    /// them. Nil when they have not all arrived: then everything `input`
    /// held has been kept and `input` is empty. Asking for more than the
    /// scratch buffer holds is a fault of the client.
    mutating func available(_ count: Int, from input: inout UnsafeRawBufferPointer) throws(RFBFailure) -> UnsafeRawPointer? {
        guard count >= 0, count <= scratch.count, let buffer = scratch.baseAddress else { throw .internalError }
        if held == 0 {
            if count == 0 { return UnsafeRawPointer(buffer) }
            if input.count >= count, let bytes = input.baseAddress { return bytes }
        }
        // Part of the unit is in the buffer already, or the slice ends
        // inside it: the unit goes on in the buffer.
        if held < count {
            let moved = min(count - held, input.count)
            if moved > 0, let bytes = input.baseAddress {
                (buffer + held).copyMemory(from: bytes, byteCount: moved)
                held += moved
                input = UnsafeRawBufferPointer(rebasing: input[moved...])
            }
        }
        return held >= count ? UnsafeRawPointer(buffer) : nil
    }

    /// Takes the `count` bytes that `available` last returned.
    mutating func take(_ count: Int, from input: inout UnsafeRawBufferPointer) throws(RFBFailure) {
        if held == 0 {
            guard count >= 0, count <= input.count else { throw .internalError }
            input = UnsafeRawBufferPointer(rebasing: input[count...])
        } else {
            // The buffer never holds more than the unit that was asked for.
            guard count == held else { throw .internalError }
            held = 0
        }
    }

    /// Calls `body` with the next `count` bytes in one piece and takes
    /// them, or returns nil when they have not all arrived.
    mutating func withContiguous<R>(_ count: Int, from input: inout UnsafeRawBufferPointer,
                                    _ body: (UnsafeRawPointer) throws(RFBFailure) -> R) throws(RFBFailure) -> R? {
        guard let bytes = try available(count, from: &input) else { return nil }
        let result = try body(bytes)
        try take(count, from: &input)
        return result
    }
}
