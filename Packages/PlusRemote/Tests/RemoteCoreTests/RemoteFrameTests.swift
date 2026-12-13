import IOSurface
import XCTest
import RemoteCore

/// A surface in plain memory, written with RemoteCore alone: what a backend
/// other than the first one has to be able to make.
private final class MemorySurface: RemoteFrameSurface {
    let pixelWidth: Int
    let pixelHeight: Int
    private let pixels: UnsafeMutableRawPointer

    init(width: Int, height: Int) {
        pixelWidth = width
        pixelHeight = height
        pixels = UnsafeMutableRawPointer.allocate(byteCount: width * height * 4, alignment: 16)
        pixels.initializeMemory(as: UInt8.self, repeating: 0, count: width * height * 4)
    }

    deinit {
        pixels.deallocate()
    }

    var ioSurface: IOSurface? { nil }

    func withReadAccess<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R {
        try body(UnsafeRawPointer(pixels))
    }

    /// Writes one pixel (B, G, R, A), as a decoder would.
    func write(x: Int, y: Int, bgra: [UInt8]) {
        for (offset, byte) in bgra.enumerated() {
            pixels.storeBytes(of: byte, toByteOffset: (y * pixelWidth + x) * 4 + offset, as: UInt8.self)
        }
    }
}

/// A sink that keeps what it was told and reads the surface where the
/// contract says it may: at the end of an update.
private final class RecordingSink: RemoteFrameSink, @unchecked Sendable {
    private(set) var calls: [String] = []
    private(set) var firstPixelAtEnd: [UInt8] = []
    private weak var surface: (any RemoteFrameSurface)?

    func attach(source: AnyObject) {
        calls.append("attach")
    }

    func framebufferDidChange(_ surface: any RemoteFrameSurface, source: AnyObject) {
        self.surface = surface
        calls.append("change \(surface.pixelWidth)x\(surface.pixelHeight)")
    }

    func framebufferDidUpdate(
        _ surface: any RemoteFrameSurface, x: Int, y: Int, width: Int, height: Int, source: AnyObject
    ) {
        calls.append("update \(x),\(y) \(width)x\(height)")
    }

    func framebufferUpdateDidEnd(source: AnyObject) {
        calls.append("end")
        guard let surface else { return }
        firstPixelAtEnd = surface.withReadAccess { base in
            (0..<4).map { base.load(fromByteOffset: $0, as: UInt8.self) }
        }
    }

    func detach(source: AnyObject) {
        calls.append("detach")
    }
}

final class RemoteFrameTests: XCTestCase {
    /// The frame contract can be met from both sides with nothing but
    /// RemoteCore: a second backend needs no type from the first.
    func testASurfaceAndASinkNeedOnlyRemoteCore() {
        let source = NSObject()
        let surface = MemorySurface(width: 2, height: 2)
        let sink = RecordingSink()

        sink.attach(source: source)
        sink.framebufferDidChange(surface, source: source)
        surface.write(x: 0, y: 0, bgra: [10, 20, 30, 0])
        sink.framebufferDidUpdate(surface, x: 0, y: 0, width: 1, height: 1, source: source)
        sink.framebufferUpdateDidEnd(source: source)
        sink.detach(source: source)

        XCTAssertEqual(sink.calls, ["attach", "change 2x2", "update 0,0 1x1", "end", "detach"])
        XCTAssertEqual(sink.firstPixelAtEnd, [10, 20, 30, 0], "read where the contract allows: at the end of the update")
    }

    func testUpdateStatisticsCarryWhatTheBackendMeasured() {
        let stats = RemoteUpdateStats(
            rectangleEncodings: [7, 7, 1], duration: 0.012, readWait: 0.004, callbackTime: 0.001,
            byteCount: 4096, framebufferSize: RemotePixelSize(width: 1920, height: 1080)
        )
        XCTAssertEqual(stats.rectangleEncodings, [7, 7, 1])
        XCTAssertEqual(stats.duration - stats.readWait - stats.callbackTime, 0.007, accuracy: 1e-9)
        XCTAssertEqual(stats.framebufferSize, RemotePixelSize(width: 1920, height: 1080))
        var other = stats
        other.byteCount = 1
        XCTAssertNotEqual(stats, other)
    }
}
