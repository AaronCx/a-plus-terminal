import zlib

/// A server's side of ZRLE's one zlib stream (docs/protocol/rfb.md, section
/// 7.7): what turns a rectangle's tiles into the bytes that travel. One
/// object for one connection; every rectangle's bytes are the next piece of
/// the same stream and end with a sync flush.
final class ZRLEStream {
    enum Mode {
        /// Stored blocks written by hand, so that every byte can be checked
        /// by eye: `00`, the length as two bytes with the least significant
        /// first, the same two bytes inverted, the data. The zlib header
        /// `78 01` comes once, before the first block of the connection.
        case stored
        /// The system's own compressor at this level.
        case deflate(level: Int32)
    }

    private let mode: Mode
    private var sentHeader = false
    private var stream: UnsafeMutablePointer<z_stream>?

    init(_ mode: Mode) {
        self.mode = mode
        if case .deflate(let level) = mode {
            let made = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
            made.initialize(to: z_stream())
            if deflateInit_(made, level, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK {
                stream = made
            } else {
                made.deallocate()
            }
        }
    }

    deinit {
        if let stream {
            deflateEnd(stream)
            stream.deallocate()
        }
    }

    /// The next piece of the stream: `bytes` compressed, then the flush.
    /// `final` ends the stream instead, which no ZRLE server does: it is
    /// here for the test of a client that is sent one.
    func compress(_ bytes: [UInt8], final: Bool = false) -> [UInt8] {
        switch mode {
        case .stored:
            var out: [UInt8] = sentHeader ? [] : [0x78, 0x01]
            sentHeader = true
            var offset = 0
            // A stored block holds at most 65,535 bytes.
            while offset < bytes.count {
                let length = min(65_535, bytes.count - offset)
                out += [0x00, UInt8(length & 0xff), UInt8(length >> 8), UInt8(~length & 0xff), UInt8((~length >> 8) & 0xff)]
                out += bytes[offset..<offset + length]
                offset += length
            }
            // The empty stored block a sync flush leaves.
            out += [0x00, 0x00, 0x00, 0xff, 0xff]
            return out
        case .deflate:
            guard let stream else { return [] }
            // zlib is never handed a null address: with no bytes, one that
            // it is told not to read.
            var input = bytes.isEmpty ? [0] : bytes
            var out: [UInt8] = []
            var room = [UInt8](repeating: 0, count: 4_096)
            input.withUnsafeMutableBufferPointer { source in
                stream.pointee.next_in = source.baseAddress
                stream.pointee.avail_in = UInt32(bytes.count)
                while true {
                    let written: Int = room.withUnsafeMutableBufferPointer { target in
                        stream.pointee.next_out = target.baseAddress
                        stream.pointee.avail_out = UInt32(target.count)
                        _ = deflate(stream, final ? Z_FINISH : Z_SYNC_FLUSH)
                        return target.count - Int(stream.pointee.avail_out)
                    }
                    out += room[..<written]
                    // Room left over: the compressor has nothing more.
                    if written < room.count { break }
                }
                stream.pointee.next_in = nil
                stream.pointee.avail_in = 0
            }
            return out
        }
    }
}

extension TestEncoders {
    // MARK: ZRLE (rfb.md 7.5 to 7.7)

    /// The ways a ZRLE tile can be sent (rfb.md 7.6).
    enum ZRLEKind: Equatable {
        /// Subencoding 0.
        case raw
        /// Subencoding 1, for a tile of one colour.
        case solid
        /// Subencodings 2 to 16. `colours`, when given, is the palette's
        /// size: it is filled up with colours the tile does not use.
        case packed(colours: Int?)
        /// Subencoding 128.
        case plainRuns
        /// Subencodings 130 to 255. `colours` as above.
        case paletteRuns(colours: Int?)
        /// One of the above for each tile, drawn from the generator among
        /// those that can say the tile.
        case any
    }

    /// The bytes of a run length (rfb.md 7.6): what is left of the length
    /// after 1 is taken off, as bytes of 255 and one byte that is not.
    static func zrleRunLength(_ length: Int) -> [UInt8] {
        var rest = length - 1
        var bytes: [UInt8] = []
        while rest >= 255 {
            bytes.append(255)
            rest -= 255
        }
        bytes.append(UInt8(rest))
        return bytes
    }

    /// One tile's bytes, before compression. A kind that cannot say the
    /// tile (solid for two colours, a palette too small) falls back to
    /// raw.
    ///
    /// - Parameter longRunsOfOne: in a palette run-length tile, write a
    ///   run of one pixel in the long form, an index with its top bit set
    ///   and the length byte `00`, which the notes say a decoder reads
    ///   like any other run.
    static func zrleTile(_ tile: TestImage, format: Format, kind: ZRLEKind, longRunsOfOne: Bool = false,
                         using generator: inout SplitMix64) -> [UInt8] {
        var colours: [Int] = []
        for value in tile.values where !colours.contains(value) {
            colours.append(value)
            // More than a palette can hold: no need to go on.
            if colours.count > 127 { break }
        }
        var chosen = kind
        if kind == .any {
            var possible: [ZRLEKind] = [.raw, .plainRuns]
            if colours.count == 1 { possible.append(.solid) }
            if colours.count <= 16 { possible.append(.packed(colours: nil)) }
            if colours.count <= 127 { possible.append(.paletteRuns(colours: nil)) }
            chosen = possible[generator.below(possible.count)]
        }
        // Runs in reading order: a run goes on at the left of the next row.
        var runs: [(value: Int, length: Int)] = []
        for value in tile.values {
            if let last = runs.last, last.value == value {
                runs[runs.count - 1].length += 1
            } else {
                runs.append((value, 1))
            }
        }
        /// The palette for a tile of this kind: the tile's colours, filled
        /// up to the size asked for with colours of the generator's.
        func palette(_ wanted: Int?, atMost limit: Int) -> [Int]? {
            let size = max(2, wanted ?? colours.count)
            guard colours.count <= size, size <= limit else { return nil }
            var all = colours
            let bound = format.bitsPerPixel >= 32 ? 1 << 32 : 1 << format.bitsPerPixel
            while all.count < size { all.append(generator.below(bound)) }
            return all
        }
        func raw() -> [UInt8] {
            [0] + tile.values.flatMap { format.cpixel(ofValue: $0) }
        }

        switch chosen {
        case .raw, .any:
            return raw()
        case .solid:
            guard colours.count == 1 else { return raw() }
            return [1] + format.cpixel(ofValue: colours[0])
        case .packed(let wanted):
            guard let all = palette(wanted, atMost: 16) else { return raw() }
            let bits = all.count == 2 ? 1 : all.count <= 4 ? 2 : 4
            var bytes: [UInt8] = [UInt8(all.count)] + all.flatMap { format.cpixel(ofValue: $0) }
            for y in 0..<tile.height {
                // Every row starts on a new byte; the bits left over at its
                // end are padding. The leftmost pixel is in the most
                // significant bits.
                var row = [UInt8](repeating: 0, count: (tile.width * bits + 7) / 8)
                for x in 0..<tile.width {
                    let index = all.firstIndex(of: tile[x, y]) ?? 0
                    row[(x * bits) / 8] |= UInt8(index << (8 - bits - (x * bits) % 8))
                }
                bytes += row
            }
            return bytes
        case .plainRuns:
            var bytes: [UInt8] = [128]
            for run in runs {
                bytes += format.cpixel(ofValue: run.value) + zrleRunLength(run.length)
            }
            return bytes
        case .paletteRuns(let wanted):
            guard let all = palette(wanted, atMost: 127) else { return raw() }
            var bytes: [UInt8] = [UInt8(128 + all.count)] + all.flatMap { format.cpixel(ofValue: $0) }
            for run in runs {
                let index = UInt8(all.firstIndex(of: run.value) ?? 0)
                if run.length == 1 && !longRunsOfOne {
                    bytes.append(index)
                } else {
                    bytes += [index | 0x80] + zrleRunLength(run.length)
                }
            }
            return bytes
        }
    }

    /// A rectangle's tiles one after another, before compression: 64 by 64
    /// from its top-left corner, narrower in the last column and shorter
    /// in the last row.
    static func zrleTiles(_ image: TestImage, format: Format, kind: ZRLEKind = .any, longRunsOfOne: Bool = false,
                          using generator: inout SplitMix64) -> [UInt8] {
        var bytes: [UInt8] = []
        var tileY = 0
        while tileY < image.height {
            var tileX = 0
            while tileX < image.width {
                let tile = image.cropped(x: tileX, y: tileY, width: min(64, image.width - tileX),
                                         height: min(64, image.height - tileY))
                bytes += zrleTile(tile, format: format, kind: kind, longRunsOfOne: longRunsOfOne, using: &generator)
                tileX += 64
            }
            tileY += 64
        }
        return bytes
    }

    /// A ZRLE rectangle's data: the length, then that many bytes of the
    /// connection's stream.
    static func zrle(_ image: TestImage, format: Format, on stream: ZRLEStream, kind: ZRLEKind = .any,
                     longRunsOfOne: Bool = false, using generator: inout SplitMix64) -> Encoded {
        zrle(tiles: zrleTiles(image, format: format, kind: kind, longRunsOfOne: longRunsOfOne, using: &generator), on: stream)
    }

    /// The same for tile bytes a test wrote itself.
    static func zrle(tiles: [UInt8], on stream: ZRLEStream) -> Encoded {
        let compressed = stream.compress(tiles)
        var encoded = Encoded()
        encoded.note(.zrleLength, size: 4)
        encoded.bytes = u32(UInt32(compressed.count)) + compressed
        return encoded
    }
}
