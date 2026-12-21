import CoreGraphics
import Foundation
import RemoteCore

/// One fixed-size PlusRFB surface owned by PCSession. Only a completed,
/// independent image ever crosses to the UI (rfb.md 21.2).
final class PCPicture {
    private typealias Failure = PlusRFBBackend.InvitedViewer.Failure
    private let width: UInt16
    private let height: UInt16
    private let surface: RFBFramebuffer
    let scratch: DecodeScratch

    init(width: UInt16, height: UInt16, format: RFBPixelFormat) throws {
        var limits = RFBLimits.standard
        limits.framebufferSide = 4096
        limits.framebufferPixels = 9_000_000
        let size = RemotePixelSize(width: Int(width), height: Int(height))
        try limits.checkFramebuffer(width: size.width, height: size.height)
        guard format == .bits32 || format == .bits16,
              let scratch = DecodeScratch(format: format, limits: limits) else { throw Failure.incompatible }
        self.width = width
        self.height = height
        self.scratch = scratch
        surface = try RFBFramebuffer.make(size: size, limits: limits)
    }

    func request(incremental: Bool) -> Data {
        Data(ClientMessage.framebufferUpdateRequest(
            incremental: incremental, x: 0, y: 0, width: width, height: height))
    }

    func rectangle(_ bytes: Data, requireFull: Bool) throws -> PixelRect {
        var cursor = ByteCursor(bytes)
        let rect = PixelRect(x: Int(try cursor.u16()), y: Int(try cursor.u16()),
                             width: Int(try cursor.u16()), height: Int(try cursor.u16()))
        guard try cursor.s32() == RFBNumbers.Encoding.raw,
              rect.width > 0, rect.height > 0,
              rect.isInside(width: Int(width), height: Int(height)),
              !requireFull || (rect.width == Int(width) && rect.height == Int(height)) else {
            throw Failure.incompatible
        }
        return rect
    }

    func store(_ bytes: Data, in rect: PixelRect, using decoder: inout RawDecoder) throws {
        let canvas = try surface.canvas(for: rect)
        defer { surface.endWriting() }
        try bytes.withUnsafeBytes { part in
            try decoder.feed(part, into: canvas, using: scratch)
        }
    }

    func image() throws -> CGImage {
        let row = Int(width) * 4
        let pixels = surface.withReadAccess { Data(bytes: $0, count: row * Int(height)) }
        let bitmap = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: bitmap, provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else {
            throw Failure.unavailable
        }
        return image
    }
}
