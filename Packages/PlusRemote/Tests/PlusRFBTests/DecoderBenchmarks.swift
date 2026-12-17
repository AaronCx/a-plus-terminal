import Foundation
import XCTest
import zlib
@testable import PlusRFB

/// How fast each decoder fills a whole frame at 1920 by 1080 and 5120 by
/// 2880, through the real decoders into a real surface, against a yardstick
/// measured in the same process: copying the same bytes, moving the same
/// rows, inflating the same zlib stream and copying the picture it makes.
/// The ratio of the two is the decoder's own cost, and means the same on any
/// machine.
///
/// In every run, continuous integration included, each case is decoded once
/// at 64 by 64 and its picture compared, so that the benchmarks cannot rot.
/// The timings run only with `PLUSRFB_BENCH=1`, and their limits are
/// asserted only in an optimised build, by hand:
///
///     PLUSRFB_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter DecoderBenchmarks
///
/// docs/benchmarks.md holds the last table. The pictures are made when the
/// test runs, from fixed seeds: nothing large is in the repository.
final class DecoderBenchmarks: XCTestCase {
    private static let measures = ProcessInfo.processInfo.environment["PLUSRFB_BENCH"] == "1"

    private static var isOptimised: Bool {
        var checked = false
        assert({ checked = true; return true }())
        return !checked
    }

    private static let sizes = [(width: 1_920, height: 1_080), (width: 5_120, height: 2_880)]

    // MARK: The cases

    func testRawAt32Bits() throws { try run(.raw(.bits32)) }
    func testRawAt16Bits() throws { try run(.raw(.bits16)) }
    func testRawAt8Bits() throws { try run(.raw(.bits8)) }
    func testCopyRectScrollingBy37Rows() throws { try run(.copyRect) }
    func testHextileSolidTiles() throws { try run(.hextile(solid: true)) }
    func testHextileMixedTiles() throws { try run(.hextile(solid: false)) }
    func testZRLERawTilesAt32Bits() throws { try run(.zrle(.bits32, .raw)) }
    func testZRLESolidTilesAt32Bits() throws { try run(.zrle(.bits32, .solid)) }
    func testZRLEPackedPaletteTilesAt32Bits() throws { try run(.zrle(.bits32, .packed)) }
    func testZRLEPlainRunTilesAt32Bits() throws { try run(.zrle(.bits32, .plainRuns)) }
    func testZRLEPaletteRunTilesAt32Bits() throws { try run(.zrle(.bits32, .paletteRuns)) }
    func testZRLEMixedPictureAt32Bits() throws { try run(.zrle(.bits32, .mixed)) }
    func testZRLERawTilesAt16Bits() throws { try run(.zrle(.bits16, .raw)) }
    func testZRLESolidTilesAt16Bits() throws { try run(.zrle(.bits16, .solid)) }
    func testZRLEPackedPaletteTilesAt16Bits() throws { try run(.zrle(.bits16, .packed)) }
    func testZRLEPlainRunTilesAt16Bits() throws { try run(.zrle(.bits16, .plainRuns)) }
    func testZRLEPaletteRunTilesAt16Bits() throws { try run(.zrle(.bits16, .paletteRuns)) }
    func testZRLEMixedPictureAt16Bits() throws { try run(.zrle(.bits16, .mixed)) }

    enum ZRLETiles: String {
        case raw = "raw tiles"
        case solid = "solid tiles"
        case packed = "packed palette tiles"
        case plainRuns = "plain run tiles"
        case paletteRuns = "palette run tiles"
        case mixed = "a desktop, mixed tiles"
    }

    enum Case {
        case raw(RFBPixelFormatChoice)
        /// The screen scrolled up by 37 rows, as one CopyRect.
        case copyRect
        case hextile(solid: Bool)
        case zrle(RFBPixelFormatChoice, ZRLETiles)

        var choice: RFBPixelFormatChoice {
            switch self {
            case .raw(let choice), .zrle(let choice, _): return choice
            case .copyRect, .hextile: return .bits32
            }
        }

        var format: ReferenceDecoder.Format {
            switch choice {
            case .bits32: return .bits32
            case .bits16: return .bits16
            case .bits8: return .bits8
            }
        }

        var bits: Int { format.bitsPerPixel }

        var name: String {
            switch self {
            case .raw: return "Raw, \(bits) bits"
            case .copyRect: return "CopyRect, scrolled by 37 rows"
            case .hextile(let solid): return solid ? "Hextile, solid tiles" : "Hextile, a desktop, mixed tiles"
            case .zrle(_, let tiles): return "ZRLE, \(bits) bits, \(tiles.rawValue)"
            }
        }

        /// The yardstick's name.
        var yardstick: String {
            switch self {
            case .raw(.bits32): return "memcpy of the same bytes"
            case .raw, .hextile: return "memcpy of the output"
            case .copyRect: return "memmove of the rows"
            case .zrle: return "inflate on the same stream and memcpy of the output"
            }
        }

        /// The most the decoder may take, as a multiple of its yardstick,
        /// in an optimised build. Each is the largest figure first measured
        /// (docs/benchmarks.md) times about two; where the design the
        /// decoders were written to has a target of its own below that, the
        /// target. One kind is looser than the design, which holds every
        /// ZRLE tile to 2.0: palette and run tiles (docs/benchmarks.md).
        var limit: Double {
            switch self {
            case .raw(.bits32): return 2.0
            case .raw: return 5
            case .copyRect: return 1.5
            case .hextile(let solid): return solid ? 3 : 7
            case .zrle(_, .raw), .zrle(_, .solid), .zrle(_, .mixed): return 2.0
            case .zrle: return 9
            }
        }
    }

    // MARK: What one case needs

    struct Rectangle {
        var header: RectHeader
        var plan: RectPlan
        var payload: [UInt8]
    }

    enum Yardstick {
        /// `memcpy` of this many bytes, from `source` when it is given.
        case copy(bytes: Int, source: [UInt8]?)
        /// `memmove` inside one buffer of `bytes`, by `offset`.
        case move(bytes: Int, offset: Int)
        /// A new zlib stream that inflates these bytes into `output` bytes.
        case inflate(compressed: [UInt8], output: Int)
    }

    struct Prepared {
        /// The 32-bit Raw picture drawn before every frame, for CopyRect.
        var before: Rectangle?
        var rectangles: [Rectangle]
        /// The surface after the frame, as words.
        var expected: [UInt32]
        var yardstick: Yardstick
        /// The bytes the frame's rectangles hold.
        var inputBytes: Int
    }

    // MARK: Running a case

    private func run(_ kind: Case) throws {
        // In every run: one small frame, decoded and compared.
        let small = try prepare(kind, width: 64, height: 64)
        let tools = try Tools(kind, width: 64, height: 64)
        _ = try decode(small, tools)
        assertSamePicture(tools.words(), small.expected, width: 64, "\(kind.name) at 64 by 64")
        XCTAssertTrue(try tools.yardstick(small.yardstick).didAll, "\(kind.name): the yardstick at 64 by 64")
        guard Self.measures else { return }

        for size in Self.sizes {
            let made = Date()
            let prepared = try prepare(kind, width: size.width, height: size.height)
            let tools = try Tools(kind, width: size.width, height: size.height)
            let preparing = Date().timeIntervalSince(made)
            // The first frame warms up and is checked whole.
            _ = try decode(prepared, tools)
            assertSamePicture(tools.words(), prepared.expected, width: size.width,
                              "\(kind.name) at \(size.width) by \(size.height)")
            XCTAssertTrue(try tools.yardstick(prepared.yardstick).didAll, kind.name)
            // Then the two by turns, so that both see the same machine.
            var decoder: [UInt64] = []
            var yardstick: [UInt64] = []
            // For ZRLE the yardstick has two parts, inflating the stream
            // and writing the picture once. Inflating alone is no measure:
            // a frame of solid or run tiles inflates in microseconds, and
            // every pixel of it still has to be written.
            var output: [UInt64] = []
            let outputCopy = Yardstick.copy(bytes: size.width * size.height * 4, source: nil)
            let began = Date()
            while decoder.count < 7 || (decoder.count < 51 && Date().timeIntervalSince(began) < 2) {
                decoder.append(try decode(prepared, tools))
                yardstick.append(try tools.yardstick(prepared.yardstick).nanoseconds)
                if case .zrle = kind { output.append(try tools.yardstick(outputCopy).nanoseconds) }
            }
            let frame = Self.median(decoder)
            let first = Self.median(yardstick)
            let measure = output.isEmpty ? first : first + Self.median(output)
            let ratio = frame / max(measure, 1)
            let megapixels = Double(size.width * size.height) / frame * 1e3
            let inflating = output.isEmpty ? "-" : String(format: "%.2f", first / 1e6)
            let line = String(format: "| %@ | %d x %d | %.2f | %.0f | %@ | %.2f | %.2f | %.1f | %@ | %@ |",
                              kind.name, size.width, size.height, frame / 1e6, megapixels, kind.yardstick,
                              measure / 1e6, ratio, kind.limit, ratio <= kind.limit ? "yes" : "no", inflating)
            print("bench-row: \(line)")
            print(String(format: "bench: %@ at %dx%d: %d frames, median %.2f ms (%.0f Mpixel/s); %@ %.2f ms; "
                          + "ratio %.2f, limit %.1f; inflating alone, in ms: %@; %.1f MB of input; "
                          + "made in %.1f s", kind.name, size.width, size.height, decoder.count, frame / 1e6,
                          megapixels, kind.yardstick, measure / 1e6, ratio, kind.limit, inflating,
                          Double(prepared.inputBytes) / 1e6, preparing))
            if Self.isOptimised {
                XCTAssertLessThanOrEqual(ratio, kind.limit, "\(kind.name) at \(size.width) by \(size.height)")
            } else {
                print("bench: a debug build: the ratio is printed and not held against its limit")
            }
        }
    }

    /// Equal, or the first pixel that is not and how many are not: a
    /// frame has millions, too many to print.
    private func assertSamePicture(_ got: [UInt32], _ expected: [UInt32], width: Int, _ what: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        guard got != expected else { return }
        guard got.count == expected.count else {
            return XCTFail("\(what): \(got.count) pixels where \(expected.count) were expected", file: file, line: line)
        }
        let wrong = zip(got, expected).filter { $0 != $1 }.count
        let first = got.indices.first { got[$0] != expected[$0] } ?? 0
        XCTFail(String(format: "%@: %d pixels differ; the first at %d,%d is %08x where %08x was expected", what, wrong,
                       first % width, first / width, got[first], expected[first]), file: file, line: line)
    }

    private static func median(_ times: [UInt64]) -> Double {
        let sorted = times.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? Double(sorted[middle])
            : (Double(sorted[middle - 1]) + Double(sorted[middle])) / 2
    }

    /// One frame through the real decoders, in pieces the size of what the
    /// client receives at once. Nanoseconds; the picture drawn before a
    /// CopyRect is not counted.
    private func decode(_ prepared: Prepared, _ tools: Tools) throws -> UInt64 {
        if let before = prepared.before {
            var painter = RectangleDecoder(scratch: tools.scratch32)
            try feed(before, to: &painter, on: tools.framebuffer)
            tools.framebuffer.endWriting()
        }
        var decoder = RectangleDecoder(scratch: tools.scratch)
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for rectangle in prepared.rectangles {
            try feed(rectangle, to: &decoder, on: tools.framebuffer)
        }
        tools.framebuffer.endWriting()
        return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
    }

    private func feed(_ rectangle: Rectangle, to decoder: inout RectangleDecoder, on framebuffer: RFBFramebuffer) throws {
        let piece = RFBLimits.standard.receiveChunk
        try decoder.begin(rectangle.header, rectangle.plan, on: framebuffer)
        try rectangle.payload.withUnsafeBytes { all in
            var offset = 0
            while offset < all.count {
                let end = min(all.count, offset + piece)
                try decoder.feed(UnsafeRawBufferPointer(rebasing: all[offset..<end]))
                offset = end
            }
        }
        _ = try decoder.finish()
    }

    /// The surface, the decoders' memory and the yardstick's buffers of one
    /// size, made once and used for every frame.
    final class Tools {
        let framebuffer: RFBFramebuffer
        let scratch: DecodeScratch
        let scratch32: DecodeScratch
        let width: Int
        let height: Int
        private let target: UnsafeMutableRawPointer
        private let source: UnsafeMutableRawPointer
        private let room: Int
        /// zlib keeps the address of its stream: one place for every run.
        private let stream: UnsafeMutablePointer<z_stream>

        init(_ kind: Case, width: Int, height: Int) throws {
            framebuffer = try RFBFramebuffer.make(size: .init(width: width, height: height), limits: .standard)
            guard let scratch = DecodeScratch(format: RFBPixelFormat(kind.choice)),
                  let scratch32 = DecodeScratch(format: .bits32) else { throw Failure.noMemory }
            self.scratch = scratch
            self.scratch32 = scratch32
            self.width = width
            self.height = height
            // Room for a frame at 4 bytes a pixel, and for ZRLE's tiles at
            // their largest, plus a margin.
            room = width * height * 4 + 1 << 20
            target = UnsafeMutableRawPointer.allocate(byteCount: room, alignment: 64)
            source = UnsafeMutableRawPointer.allocate(byteCount: room, alignment: 64)
            // Touched once, so that no measured copy pays for first use.
            memset(target, 0x5a, room)
            memset(source, 0xa5, room)
            stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
            stream.initialize(to: z_stream())
        }

        deinit {
            target.deallocate()
            source.deallocate()
            stream.deinitialize(count: 1)
            stream.deallocate()
        }

        enum Failure: Error {
            case noMemory
            case zlib(Int32)
        }

        func words() -> [UInt32] {
            framebuffer.withReadAccess { base in
                Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt32.self), count: width * height))
            }
        }

        /// The yardstick once: nanoseconds, and whether it did all it is for.
        func yardstick(_ yardstick: Yardstick) throws -> (nanoseconds: UInt64, didAll: Bool) {
            switch yardstick {
            case .copy(let bytes, let given):
                guard bytes <= room else { throw Failure.noMemory }
                if let given {
                    return given.withUnsafeBytes { input in
                        guard let base = input.baseAddress else { return (0, bytes == 0) }
                        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                        memcpy(target, base, min(bytes, input.count))
                        return (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start, input.count == bytes)
                    }
                }
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                memcpy(target, source, bytes)
                return (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start, true)
            case .move(let bytes, let offset):
                guard bytes + offset <= room else { throw Failure.noMemory }
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                memmove(target, target + offset, bytes)
                return (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start, true)
            case .inflate(let compressed, let output):
                guard output < room else { throw Failure.noMemory }
                stream.pointee = z_stream()
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                var status = inflateInit_(stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
                guard status == Z_OK else { throw Failure.zlib(status) }
                defer { inflateEnd(stream) }
                var made = 0
                compressed.withUnsafeBytes { input in
                    stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                    stream.pointee.avail_in = uInt(input.count)
                    stream.pointee.next_out = target.assumingMemoryBound(to: Bytef.self)
                    // One byte more than expected: all of it has to come
                    // out, and nothing more.
                    stream.pointee.avail_out = uInt(output + 1)
                    status = inflate(stream, Z_SYNC_FLUSH)
                    made = output + 1 - Int(stream.pointee.avail_out)
                }
                let time = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
                return (time, status == Z_OK && made == output && stream.pointee.avail_in == 0)
            }
        }
    }

    // MARK: The frames

    private func prepare(_ kind: Case, width: Int, height: Int) throws -> Prepared {
        let format = kind.format
        var generator = SplitMix64(seed: 0xbe9c_0000 + UInt64(width))
        let whole = PixelRect(x: 0, y: 0, width: width, height: height)
        func rectangle(_ rect: PixelRect, _ encoding: Int32, _ plan: RectPlan, _ payload: [UInt8]) -> Rectangle {
            Rectangle(header: RectHeader(x: rect.x, y: rect.y, width: rect.width, height: rect.height, encoding: encoding),
                      plan: plan, payload: payload)
        }
        let frameBytes = width * height * 4
        switch kind {
        case .raw:
            let image = BenchmarkPicture.desktop(width: width, height: height, format: format, using: &generator)
            let bytes = TestEncoders.raw(image, format: format).bytes
            return Prepared(before: nil,
                            rectangles: [rectangle(whole, RFBNumbers.Encoding.raw, .raw(bytes: bytes.count), bytes)],
                            expected: image.values.map(format.word(ofValue:)),
                            yardstick: kind.choice == .bits32 ? .copy(bytes: bytes.count, source: bytes)
                                : .copy(bytes: frameBytes, source: nil),
                            inputBytes: bytes.count)
        case .copyRect:
            let image = BenchmarkPicture.desktop(width: width, height: height, format: format, using: &generator)
            let bytes = TestEncoders.raw(image, format: format).bytes
            let rows = 37
            let words = image.values.map(format.word(ofValue:))
            let expected = Array(words[(rows * width)...]) + Array(words[((height - rows) * width)...])
            return Prepared(before: rectangle(whole, RFBNumbers.Encoding.raw, .raw(bytes: bytes.count), bytes),
                            rectangles: [rectangle(PixelRect(x: 0, y: 0, width: width, height: height - rows),
                                                   RFBNumbers.Encoding.copyRect, .copy(sourceX: 0, sourceY: rows), [])],
                            expected: expected,
                            yardstick: .move(bytes: (height - rows) * width * 4, offset: rows * width * 4),
                            inputBytes: 4)
        case .hextile(let solid):
            let image = solid
                ? BenchmarkPicture.panels(width: width, height: height, side: 16, format: format, using: &generator)
                : BenchmarkPicture.desktop(width: width, height: height, format: format, using: &generator)
            let bytes = TestEncoders.hextile(image, format: format, style: .shortest, using: &generator).bytes
            return Prepared(before: nil,
                            rectangles: [rectangle(whole, RFBNumbers.Encoding.hextile, .hextile, bytes)],
                            expected: image.values.map(format.word(ofValue:)),
                            yardstick: .copy(bytes: frameBytes, source: nil),
                            inputBytes: bytes.count)
        case .zrle(_, let tiles):
            let image: TestImage
            let encoderKind: TestEncoders.ZRLEKind
            switch tiles {
            case .raw:
                image = BenchmarkPicture.photograph(width: width, height: height, format: format, using: &generator)
                encoderKind = .raw
            case .solid:
                image = BenchmarkPicture.panels(width: width, height: height, side: 64, format: format, using: &generator)
                encoderKind = .solid
            case .packed:
                image = BenchmarkPicture.fewColours(width: width, height: height, format: format, using: &generator)
                encoderKind = .packed(colours: nil)
            case .plainRuns:
                image = BenchmarkPicture.fewColours(width: width, height: height, format: format, using: &generator)
                encoderKind = .plainRuns
            case .paletteRuns:
                image = BenchmarkPicture.fewColours(width: width, height: height, format: format, using: &generator)
                encoderKind = .paletteRuns(colours: nil)
            case .mixed:
                image = BenchmarkPicture.desktop(width: width, height: height, format: format, using: &generator)
                encoderKind = .any
            }
            let raw = TestEncoders.zrleTiles(image, format: format, kind: encoderKind, using: &generator)
            let compressed = ZRLEStream(.deflate(level: 6)).compress(raw)
            return Prepared(before: nil,
                            rectangles: [rectangle(whole, RFBNumbers.Encoding.zrle, .zrle(compressed: compressed.count),
                                                   compressed)],
                            expected: image.values.map(format.word(ofValue:)),
                            yardstick: .inflate(compressed: compressed, output: raw.count),
                            inputBytes: compressed.count)
        }
    }
}

/// The pictures the benchmarks decode: generated, from a seed, as a desktop
/// would look, so that each encoding meets the tiles it meets in use.
enum BenchmarkPicture {
    typealias Format = ReferenceDecoder.Format

    /// A colour of 8 bits a channel as a value of the format, each channel
    /// rounded to its own maximum.
    static func value(_ red: Int, _ green: Int, _ blue: Int, _ format: Format) -> Int {
        func channel(_ level: Int, _ max: Int, _ shift: Int) -> Int {
            ((min(255, Swift.max(0, level)) * max + 127) / 255) << shift
        }
        return channel(red, format.redMax, format.redShift) | channel(green, format.greenMax, format.greenShift)
            | channel(blue, format.blueMax, format.blueShift)
    }

    /// A desktop: a flat background, windows with a title bar and lines of
    /// text-like strokes, a band with a gradient, and a photograph's noisy
    /// area.
    static func desktop(width: Int, height: Int, format: Format, using generator: inout SplitMix64) -> TestImage {
        var image = TestImage(width: width, height: height, value: value(58, 110, 165, format))
        windows(into: &image, format: format, using: &generator)
        // A gradient across the lower part.
        let top = height * 4 / 5
        let bottom = height * 19 / 20
        for y in top..<bottom {
            for x in 0..<width {
                let level = x * 255 / Swift.max(1, width - 1)
                image[x, y] = value(level, 96 + (y - top) % 64, 255 - level, format)
            }
        }
        // A photograph in the upper right.
        photographArea(into: &image, left: width * 11 / 20, top: height / 10, right: width * 19 / 20,
                       bottom: height * 3 / 5, format: format, using: &generator)
        return image
    }

    /// A photograph everywhere: smooth waves of colour with grain, more
    /// colours in every tile than a palette holds.
    static func photograph(width: Int, height: Int, format: Format, using generator: inout SplitMix64) -> TestImage {
        var image = TestImage(width: width, height: height, value: 0)
        photographArea(into: &image, left: 0, top: 0, right: width, bottom: height, format: format, using: &generator)
        return image
    }

    /// Windows and text and nothing else: a few colours in every tile.
    static func fewColours(width: Int, height: Int, format: Format, using generator: inout SplitMix64) -> TestImage {
        var image = TestImage(width: width, height: height, value: value(58, 110, 165, format))
        windows(into: &image, format: format, using: &generator)
        return image
    }

    /// Flat panels whose edges lie on a grid of `side`, so that every tile
    /// of that side has one colour.
    static func panels(width: Int, height: Int, side: Int, format: Format,
                       using generator: inout SplitMix64) -> TestImage {
        let palette = (0..<12).map { _ in
            value(generator.below(256), generator.below(256), generator.below(256), format)
        }
        var image = TestImage(width: width, height: height, value: palette[0])
        let columns = (width + side - 1) / side
        let rows = (height + side - 1) / side
        for _ in 0..<(columns * rows / 40 + 3) {
            let left = generator.below(columns) * side
            let top = generator.below(rows) * side
            let right = Swift.min(width, left + (1 + generator.below(Swift.max(1, columns / 3))) * side)
            let bottom = Swift.min(height, top + (1 + generator.below(Swift.max(1, rows / 3))) * side)
            let colour = palette[generator.below(palette.count)]
            for y in top..<bottom {
                for x in left..<right { image[x, y] = colour }
            }
        }
        return image
    }

    private static func windows(into image: inout TestImage, format: Format, using generator: inout SplitMix64) {
        let width = image.width
        let height = image.height
        let title = value(48, 48, 52, format)
        let body = value(242, 242, 240, format)
        let ink = value(30, 30, 34, format)
        let halfInk = value(150, 150, 156, format)
        let accent = value(10, 120, 220, format)
        // A sidebar and three windows that overlap.
        let frames = [
            (0, 0, width / 6, height),
            (width / 10, height / 12, width / 2, height * 2 / 3),
            (width * 3 / 10, height / 4, width * 3 / 4, height * 9 / 10),
            (width / 20, height / 2, width * 9 / 20, height * 19 / 20),
        ]
        for (index, frame) in frames.enumerated() {
            let (left, top, right, bottom) = frame
            guard left < right, top < bottom else { continue }
            let bar = Swift.min(bottom - top, Swift.max(2, height / 45))
            for y in top..<bottom {
                let colour = index == 0 ? value(225, 228, 232, format) : (y < top + bar ? title : body)
                for x in left..<right { image[x, y] = colour }
            }
            // Lines of text: strokes a pixel or two wide in ink, with a
            // lighter pixel beside some of them, as smoothed type has.
            let line = Swift.max(6, height / 60)
            var y = top + bar + line / 2
            while y + line <= bottom - 2 {
                var x = left + 8
                let end = right - 8 - generator.below(Swift.max(1, (right - left) / 3))
                while x + 7 < end {
                    let glyph = Swift.max(3, line / 2)
                    for _ in 0..<(1 + generator.below(3)) {
                        let column = x + generator.below(glyph)
                        let rise = generator.below(line / 3 + 1)
                        for row in (y + rise)..<(y + line - 2) where row < bottom && column < right {
                            image[column, row] = ink
                            if column + 1 < right, generator.below(3) == 0 { image[column + 1, row] = halfInk }
                        }
                    }
                    if generator.below(9) == 0 {
                        // A coloured word, a link.
                        for column in x..<Swift.min(end, x + glyph) { image[column, y + line - 3] = accent }
                    }
                    x += glyph + 1 + (generator.below(6) == 0 ? glyph : 0)
                }
                y += line + line / 2
            }
        }
    }

    private static func photographArea(into image: inout TestImage, left: Int, top: Int, right: Int, bottom: Int,
                                       format: Format, using generator: inout SplitMix64) {
        guard left < right, top < bottom else { return }
        for y in top..<bottom {
            for x in left..<right {
                let wave = Int(60 * sin(Double(x) / 37) + 50 * cos(Double(y) / 23) + 40 * sin(Double(x + y) / 91))
                let grain = generator.below(41) - 20
                image[x, y] = value(128 + wave + grain, 120 - wave / 2 + generator.below(41) - 20,
                                    110 + (x - y) % 90 + grain, format)
            }
        }
    }
}
