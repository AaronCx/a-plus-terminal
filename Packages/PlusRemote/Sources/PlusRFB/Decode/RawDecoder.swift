/// Raw (docs/protocol/rfb.md, section 7.2): `width * height` PIXELs, row by
/// row from the top, each row from the left.
///
/// The bytes arrive in slices of any size and go straight into the surface:
/// each run of whole pixels that lies in a slice is stored in one pass, and
/// no buffer of the rectangle's size exists anywhere. A pixel that a chunk
/// boundary cut is put together first, which is the only copy.
///
/// The framer counted the rectangle's bytes from its header and passes on
/// exactly that many. The decoder counts the pixels it stored, and a
/// difference between the two is a fault of the client, reported and never
/// a crash.
struct RawDecoder {
    private let width: Int
    private let height: Int
    /// The next pixel to store.
    private var x = 0
    private var y = 0
    private var cut: ByteFeed

    /// A decoder for a rectangle of `width` by `height` pixels, the size of
    /// the canvas it will be fed for.
    init(width: Int, height: Int, scratch: DecodeScratch) {
        self.width = max(0, width)
        self.height = max(0, height)
        cut = ByteFeed(scratch)
    }

    /// Whether every pixel has been stored. A rectangle of no width or no
    /// height has none.
    private var isDone: Bool { width == 0 || y >= height }

    /// Stores the pixels of `bytes`, which are the rectangle's next bytes.
    mutating func feed(_ bytes: UnsafeRawBufferPointer, into canvas: PixelCanvas,
                       using scratch: DecodeScratch) throws(RFBFailure) {
        var input = bytes
        let layout = scratch.layout
        let size = layout.bytesPerPixel
        guard size > 0 else { throw .internalError }
        while !input.isEmpty {
            // More bytes than the rectangle has pixels.
            guard !isDone else { throw .internalError }
            if cut.isEmpty, input.count >= size {
                let run = min(input.count / size, width - x)
                do {
                    try canvas.store(row: y, from: x, pixels: run, wire: input, layout)
                } catch {
                    throw error.failure("Raw")
                }
                input = UnsafeRawBufferPointer(rebasing: input[(run * size)...])
                x += run
            } else {
                // A chunk boundary cut this pixel.
                guard let pixel = try cut.available(size, from: &input) else { return }
                do {
                    try canvas.store(row: y, from: x, pixels: 1,
                                     wire: UnsafeRawBufferPointer(start: pixel, count: size), layout)
                } catch {
                    throw error.failure("Raw")
                }
                try cut.take(size, from: &input)
                x += 1
            }
            if x >= width {
                x = 0
                y += 1
            }
        }
    }

    /// After the rectangle's last byte: fails unless exactly `width *
    /// height` pixels were stored. (Then no part of a pixel is left over
    /// either: a byte after the last pixel is refused when it arrives.)
    func finish() throws(RFBFailure) {
        guard isDone else { throw .internalError }
    }
}
