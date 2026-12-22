// Beta-only (`MESHYY`), like PlusARD: no other backend sends video.
#if MESHYY
import CoreVideo
import Metal
import RemoteCore
import simd

/// Where the pane shows a picture, in pixels of the glass.
struct VNCVideoPlacement: Equatable {
    /// The size of what is drawn: the whole pane.
    var paneWidth: Int
    var paneHeight: Int
    /// The picture's place, from the pane's top left. Zoomed in it reaches
    /// beyond the pane. On whole pixels, so that a picture of just this size
    /// is copied and not blurred by a fraction of a pixel.
    var picture: CGRect

    /// `pane`: the pane's size in points. `picture`: the picture's place in
    /// it, in points from its top left.
    init(pane: CGSize, picture: CGRect, scale: CGFloat) {
        // A hair less, so that a rounding error does not add a pixel.
        paneWidth = Int((pane.width * scale - 0.01).rounded(.up))
        paneHeight = Int((pane.height * scale - 0.01).rounded(.up))
        let left = (picture.minX * scale).rounded()
        let top = (picture.minY * scale).rounded()
        self.picture = CGRect(x: left, y: top, width: (picture.maxX * scale).rounded() - left,
                              height: (picture.maxY * scale).rounded() - top)
    }

    var isEmpty: Bool { paneWidth <= 0 || paneHeight <= 0 || picture.width < 1 || picture.height < 1 }
}

/// Turns brightness and colour into red, green and blue: what a shader or a
/// loop multiplies (brightness, blue difference, red difference), each a byte
/// over 255, with, the fourth number added.
struct VNCVideoColour: Equatable {
    var red: SIMD4<Float>
    var green: SIMD4<Float>
    var blue: SIMD4<Float>

    init(_ matrix: RemoteVideoPicture.Matrix, fullRange: Bool) {
        // The weights of red and blue in brightness.
        let kr: Float, kb: Float
        switch matrix {
        case .itu601: (kr, kb) = (0.299, 0.114)
        case .itu709: (kr, kb) = (0.2126, 0.0722)
        case .itu2020: (kr, kb) = (0.2627, 0.0593)
        }
        let kg = 1 - kr - kb
        // Black, and the length of the two ranges, in bytes.
        let black: Float = fullRange ? 0 : 16
        let brightness: Float = fullRange ? 255 : 219
        let difference: Float = fullRange ? 255 : 224
        func row(_ cb: Float, _ cr: Float) -> SIMD4<Float> {
            SIMD4(255 / brightness, cb * 255 / difference, cr * 255 / difference,
                  -black / brightness - (cb + cr) * 128 / difference)
        }
        red = row(0, 2 * (1 - kr))
        green = row(-2 * kb * (1 - kb) / kg, -2 * kr * (1 - kr) / kg)
        blue = row(2 * (1 - kb), 0)
    }
}

/// Draws a video picture, whole, in one pass from the decoder's own buffers.
///
/// The shader reads all strips, because a pixel on the glass that lies over
/// the border of two is made from rows of both. Each strip drawn by itself
/// would leave a seam there in every size but one to one.
///
/// Shrinking. A Mac's picture is mostly shown at half to three quarters of
/// its size. One bilinear sample then reads two of the two to three texels a
/// pixel covers on each axis, and which two depends on where the pixel falls:
/// a thin upright stroke at 0.6 of its size carried 14 percent more or less
/// ink from place to place, so letters look uneven and shimmer when they
/// scroll. Here a pixel is the mean of just the area it covers: no spread, so
/// nothing shimmers, and no bright edges as sharper filters bring. It takes
/// two bilinear samples on each axis where one is not enough. One to one it
/// copies, and enlarging it is the plain bilinear filter.
final class VNCVideoPainter: @unchecked Sendable {
    /// Built when first asked for, which compiles the shader. From source,
    /// because a `.metal` file would be compiled into the App Store app too.
    static let shared: VNCVideoPainter? = VNCMetalContext.shared.flatMap { VNCVideoPainter(device: $0.device) }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// The colours a Mac's video means. The stream says so itself: P3
    /// primaries, the white D65, the curve of sRGB, in its parameter sets
    /// (docs/protocol/ard.md 24.1 in the package's repository).
    static let colourSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    private let device: MTLDevice
    private let pipeline: MTLRenderPipelineState

    init?(device: MTLDevice) {
        guard let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "videoCorner")
        descriptor.fragmentFunction = library.makeFunction(name: "videoPixel")
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.pipeline = pipeline
    }

    /// Like `Drawing` in the shader.
    private struct Drawing {
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var pane: SIMD2<Float>
        var texels: SIMD2<Float>
        /// For each strip the row of the picture after its last one.
        var ends: SIMD4<Float>
        var red: SIMD4<Float>
        var green: SIMD4<Float>
        var blue: SIMD4<Float>
    }

    /// Adds the drawing of `picture` into `target` (of the pane's size) to
    /// `commandBuffer`, which holds the picture until the GPU is done with
    /// it. False, and nothing added, when Metal cannot read its buffers.
    @MainActor
    func draw(_ picture: RemoteVideoPicture, at placement: VNCVideoPlacement, into target: MTLTexture,
              with commandBuffer: MTLCommandBuffer) -> Bool {
        var planes: [MTLTexture] = []
        for strip in picture.strips {
            guard let brightness = plane(0, of: strip.pixels, format: .r8Unorm),
                  let colour = plane(1, of: strip.pixels, format: .rg8Unorm) else { return false }
            planes += [brightness, colour]
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let colour = VNCVideoColour(picture.matrix, fullRange: picture.isFullRange)
        var drawing = Drawing(
            origin: SIMD2(Float(placement.picture.minX), Float(placement.picture.minY)),
            size: SIMD2(Float(placement.picture.width), Float(placement.picture.height)),
            pane: SIMD2(Float(placement.paneWidth), Float(placement.paneHeight)),
            texels: SIMD2(Float(picture.pixelWidth), Float(picture.pixelHeight)),
            ends: SIMD4(repeating: Float(picture.pixelHeight)),
            red: colour.red, green: colour.green, blue: colour.blue
        )
        for (index, strip) in picture.strips.enumerated() {
            drawing.ends[index] = Float(strip.firstRow + strip.rowCount)
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&drawing, length: MemoryLayout<Drawing>.stride, index: 0)
        encoder.setFragmentBytes(&drawing, length: MemoryLayout<Drawing>.stride, index: 0)
        for index in 0..<RemoteVideoPicture.maximumStripCount {
            // The shader names four strips. It never reads one that is not
            // there, but Metal wants something in its place.
            let strip = index < picture.strips.count ? index : 0
            encoder.setFragmentTexture(planes[strip * 2], index: index * 2)
            encoder.setFragmentTexture(planes[strip * 2 + 1], index: index * 2 + 1)
        }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        // Until then the decoder must not have the buffers back: it would
        // write the next picture into them.
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime(picture) {}
        }
        return true
    }

    /// One plane of a strip, read in place. Made for this drawing and gone
    /// with it: a texture cache would save some 10 microseconds a picture and
    /// keep the decoder's memory after the last one.
    private func plane(_ index: Int, of pixels: CVPixelBuffer, format: MTLPixelFormat) -> MTLTexture? {
        guard let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: CVPixelBufferGetWidthOfPlane(pixels, index),
            height: CVPixelBufferGetHeightOfPlane(pixels, index), mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        return device.makeTexture(descriptor: descriptor, iosurface: surface, plane: index)
    }

    /// `videoPixel` finds the texels its pixel covers and weighs each by how
    /// much of it is covered. Two neighbours are read as one bilinear sample
    /// between them, at the place that gives them their weights. Never across
    /// the end of a strip or of the picture: what the buffers hold beyond
    /// (padding) is not read.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Drawing {
        float2 origin, size, pane, texels;
        float4 ends;
        float4 red, green, blue;
    };

    vertex float4 videoCorner(uint corner [[vertex_id]], constant Drawing &drawing [[buffer(0)]]) {
        float2 place = drawing.origin + float2(corner & 1, corner >> 1) * drawing.size;
        return float4(place / drawing.pane * float2(2, -2) + float2(-1, 1), 0, 1);
    }

    struct Strips {
        texture2d<float> y0 [[texture(0)]], c0 [[texture(1)]];
        texture2d<float> y1 [[texture(2)]], c1 [[texture(3)]];
        texture2d<float> y2 [[texture(4)]], c2 [[texture(5)]];
        texture2d<float> y3 [[texture(6)]], c3 [[texture(7)]];
    };

    static float3 read(thread const Strips &strips, int strip, float2 place) {
        constexpr sampler between(coord::pixel, address::clamp_to_edge, filter::linear);
        switch (strip) {
        case 0: return float3(strips.y0.sample(between, place).r, strips.c0.sample(between, place).rg);
        case 1: return float3(strips.y1.sample(between, place).r, strips.c1.sample(between, place).rg);
        case 2: return float3(strips.y2.sample(between, place).r, strips.c2.sample(between, place).rg);
        default: return float3(strips.y3.sample(between, place).r, strips.c3.sample(between, place).rg);
        }
    }

    fragment float4 videoPixel(float4 position [[position]], constant Drawing &drawing [[buffer(0)]],
                               Strips strips) {
        float2 ratio = drawing.texels / drawing.size;
        float2 middle = (position.xy - drawing.origin) * ratio;
        float2 reach = max(ratio, 1) / 2;
        float2 from = max(middle - reach, 0);
        float2 to = min(middle + reach, drawing.texels);
        int2 first = int2(floor(from));
        int2 end = int2(ceil(to));
        float3 sum = 0;
        for (int row = first.y; row < end.y;) {
            int strip = 0;
            while (strip < 3 && row >= int(drawing.ends[strip])) { strip++; }
            float top = strip == 0 ? 0 : drawing.ends[strip - 1];
            bool pair = row + 1 < min(end.y, int(drawing.ends[strip]));
            float upper = min(to.y, float(row + 1)) - max(from.y, float(row));
            float lower = pair ? min(to.y, float(row + 2)) - float(row + 1) : 0;
            float y = float(row) - top + 0.5 + lower / (upper + lower);
            for (int column = first.x; column < end.x; column += 2) {
                float left = min(to.x, float(column + 1)) - max(from.x, float(column));
                float right = column + 1 < end.x ? min(to.x, float(column + 2)) - float(column + 1) : 0;
                float x = float(column) + 0.5 + right / (left + right);
                sum += (upper + lower) * (left + right) * read(strips, strip, float2(x, y));
            }
            row += pair ? 2 : 1;
        }
        float4 mean = float4(sum / ((to.x - from.x) * (to.y - from.y)), 1);
        return float4(dot(drawing.red, mean), dot(drawing.green, mean), dot(drawing.blue, mean), 1);
    }
    """
}
#endif
