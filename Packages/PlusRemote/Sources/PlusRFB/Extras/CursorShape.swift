import CoreGraphics
import Foundation

/// A pointer shape as the decoder hands it on (docs/protocol/rfb.md, section
/// 8.1): plain bytes, so that it can cross from the decoding thread to the
/// main actor, where it becomes an image.
///
/// The pixels are in the surface's own layout, blue, green, red and alpha,
/// row by row from the top. Where the host's mask marks a pixel as part of
/// the cursor it is fully opaque; where it does not, all four bytes are
/// zero. That is a premultiplied picture, and the colour the host sent under
/// a clear mask bit, which is not to be used, is gone.
struct CursorPixels: Sendable, Equatable {
    let width: Int
    let height: Int
    /// The point of the image that sits on the pointer's position, clamped
    /// into the image.
    let hotspotX: Int
    let hotspotY: Int
    /// `width * height * 4` bytes.
    let bytes: [UInt8]

    /// The picture as an image, or nil if the system makes none.
    func makeImage() -> CGImage? {
        guard width > 0, height > 0, bytes.count == width * height * 4,
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        // Blue first in memory is a little-endian 32-bit word with alpha on
        // top.
        let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Reads one Cursor rectangle (rfb.md 8.1): the image as PIXELs of the
/// format in force, row by row, and then the mask, one bit a pixel, every
/// row padded to a whole byte, the leftmost pixel in the most significant
/// bit.
///
/// The framer has checked the size against its limit (rfb.md 19, row 19)
/// before a byte was read, and passes on exactly the bytes the size asks
/// for. The pixels are converted through the same tables as the
/// framebuffer's, as they arrive, into memory of the shape's own: one
/// buffer for a shape, never one for a pixel. The stores go through a
/// `PixelCanvas` over that buffer, as every store of a pixel does.
struct CursorShapeDecoder {
    /// The shape's pixels while they are put together. An object, so that
    /// handing the decoder from one place to another never copies them.
    private final class Words {
        let first: UnsafeMutablePointer<UInt32>
        let count: Int
        /// These words, and the copy of them that is handed on.
        private let counted: CountedMemory?

        init(count: Int, limits: RFBLimits) {
            self.count = count
            counted = limits.counted(2 * 4 * count)
            first = UnsafeMutablePointer<UInt32>.allocate(capacity: max(1, count))
            first.initialize(repeating: 0, count: max(1, count))
        }

        deinit {
            first.deallocate()
        }
    }

    private let width: Int
    private let height: Int
    private let hotspotX: Int
    private let hotspotY: Int
    private let words: Words
    private var image: RawDecoder
    /// Bytes of the image's part fed so far.
    private var imageFed = 0
    /// The next row of the mask.
    private var maskRow = 0
    private var maskBytes: ByteFeed

    /// Fails as a fault of the client for a size above the limit: the
    /// framer lets none through.
    init(hotspotX: Int, hotspotY: Int, width: Int, height: Int, limits: RFBLimits,
         scratch: DecodeScratch) throws(RFBFailure) {
        guard width >= 0, height >= 0, width <= limits.cursorSide, height <= limits.cursorSide,
              (width + 7) / 8 <= DecodeScratch.unitCapacity else { throw .internalError }
        // A width or a height of zero is the empty shape: it has no data
        // at all.
        let isEmpty = width == 0 || height == 0
        self.width = isEmpty ? 0 : width
        self.height = isEmpty ? 0 : height
        self.hotspotX = hotspotX
        self.hotspotY = hotspotY
        // Each side has passed its bound, so the product is small; the
        // limit itself may have been set by a test to anything.
        let (count, overflow) = self.width.multipliedReportingOverflow(by: self.height)
        guard !overflow, count <= Int.max / 8 else { throw .internalError }
        words = Words(count: count, limits: limits)
        image = RawDecoder(width: self.width, height: self.height, scratch: scratch)
        maskBytes = ByteFeed(scratch)
    }

    /// Takes the rectangle's next bytes.
    mutating func feed(_ bytes: UnsafeRawBufferPointer, using scratch: DecodeScratch) throws(RFBFailure) {
        guard width > 0, height > 0 else {
            // The empty shape has no data.
            guard bytes.isEmpty else { throw .internalError }
            return
        }
        guard let canvas = PixelCanvas(surface: UnsafeMutableRawPointer(words.first), width: width, height: height,
                                       rect: PixelRect(x: 0, y: 0, width: width, height: height)) else {
            throw .internalError
        }
        var input = bytes
        // The image first. Its bytes are those of a shape that passed its
        // bound, at most 4 a pixel.
        let imageBytes = words.count * scratch.layout.bytesPerPixel
        if imageFed < imageBytes {
            let part = min(imageBytes - imageFed, input.count)
            try image.feed(UnsafeRawBufferPointer(rebasing: input[..<part]), into: canvas, using: scratch)
            imageFed += part
            input = UnsafeRawBufferPointer(rebasing: input[part...])
            if imageFed == imageBytes { try image.finish() }
        }
        // Then the mask, a row at a time.
        let rowBytes = (width + 7) / 8
        while !input.isEmpty {
            guard maskRow < height else { throw .internalError }
            guard let row = try maskBytes.available(rowBytes, from: &input) else { return }
            do {
                try canvas.mask(row: maskRow, bits: UnsafeRawBufferPointer(start: row, count: rowBytes))
            } catch {
                throw error.failure("Cursor")
            }
            try maskBytes.take(rowBytes, from: &input)
            maskRow += 1
        }
    }

    /// After the rectangle's last byte: the shape, or nil for the empty
    /// shape. Fails unless the image and every row of the mask arrived.
    func finish() throws(RFBFailure) -> CursorPixels? {
        guard width > 0, height > 0 else { return nil }
        guard maskRow == height else { throw .internalError }
        // A word in memory is the four bytes in the surface's order.
        let bytes = [UInt8](UnsafeRawBufferPointer(start: words.first, count: words.count * 4))
        // The hotspot is clamped into the image (rfb.md 8.1).
        return CursorPixels(width: width, height: height,
                            hotspotX: min(max(0, hotspotX), width - 1), hotspotY: min(max(0, hotspotY), height - 1),
                            bytes: bytes)
    }
}
