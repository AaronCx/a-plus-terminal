// Beta-only (`MESHYY`), like PlusARD: no other backend sends video.
#if MESHYY
import CoreGraphics
import CoreVideo
import RemoteCore

/// A small image of a video picture for the pop-out, made without the GPU,
/// which the app does not have in the background, where the pop-out matters
/// most. One way for both, on any thread.
enum VNCVideoStill {
    /// What the pop-out draws into (`VNCFrameSource`).
    static let largest = CGSize(width: 960, height: 600)

    /// `shape`: the proportions to show it in, which are the surface's.
    static func make(from picture: RemoteVideoPicture, shape: CGSize) -> CGImage? {
        guard shape.width > 0, shape.height > 0 else { return nil }
        let scale = min(1, largest.width / shape.width, largest.height / shape.height)
        let width = min(picture.pixelWidth, max(1, Int((shape.width * scale).rounded())))
        let height = min(picture.pixelHeight, max(1, Int((shape.height * scale).rounded())))
        // B, G, R and an unused byte.
        let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: VNCVideoPainter.colourSpace, bitmapInfo: bitmapInfo),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        shrink(picture, into: pixels, width: width, height: height, bytesPerRow: context.bytesPerRow)
        return context.makeImage()
    }

    /// Every pixel is the mean of the whole texels it covers. First the rows
    /// that make one row of the still are added up, column by column, which
    /// the processor does many at a time, then the columns.
    private static func shrink(_ picture: RemoteVideoPicture, into pixels: UnsafeMutablePointer<UInt8>,
                               width: Int, height: Int, bytesPerRow: Int) {
        for strip in picture.strips { CVPixelBufferLockBaseAddress(strip.pixels, .readOnly) }
        defer { for strip in picture.strips { CVPixelBufferUnlockBaseAddress(strip.pixels, .readOnly) } }
        let colour = VNCVideoColour(picture.matrix, fullRange: picture.isFullRange)
        let columns = picture.pixelWidth
        var brightness = [UInt32](repeating: 0, count: columns)
        var differences = [UInt32](repeating: 0, count: columns * 2)
        var strips = picture.strips[...]
        for y in 0..<height {
            let rows = y * picture.pixelHeight / height..<(y + 1) * picture.pixelHeight / height
            for index in 0..<columns { brightness[index] = 0 }
            for index in 0..<columns * 2 { differences[index] = 0 }
            for row in rows {
                while let strip = strips.first, row >= strip.firstRow + strip.rowCount { strips.removeFirst() }
                guard let strip = strips.first else { return }
                add(strip.pixels, plane: 0, row: row - strip.firstRow, to: &brightness)
                add(strip.pixels, plane: 1, row: row - strip.firstRow, to: &differences)
            }
            let line = pixels + y * bytesPerRow
            for x in 0..<width {
                let part = x * columns / width..<(x + 1) * columns / width
                var sum = SIMD3<UInt32>()
                for column in part {
                    sum &+= SIMD3(brightness[column], differences[column * 2], differences[column * 2 + 1])
                }
                let mean = SIMD4(SIMD3<Float>(sum) / Float(rows.count * part.count * 255), 1)
                line[x * 4] = byte((colour.blue * mean).sum())
                line[x * 4 + 1] = byte((colour.green * mean).sum())
                line[x * 4 + 2] = byte((colour.red * mean).sum())
            }
        }
    }

    private static func add(_ pixels: CVPixelBuffer, plane: Int, row: Int, to sums: inout [UInt32]) {
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, plane) else { return }
        let bytes = base.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(pixels, plane))
            .assumingMemoryBound(to: UInt8.self)
        sums.withUnsafeMutableBufferPointer { sums in
            for index in sums.indices { sums[index] &+= UInt32(bytes[index]) }
        }
    }

    private static func byte(_ value: Float) -> UInt8 {
        UInt8((min(max(value, 0), 1) * 255).rounded())
    }
}
#endif
