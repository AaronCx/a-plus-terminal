#if MESHYY
import CoreGraphics
import IOSurface
import Metal
import QuartzCore
import XCTest
import RemoteCore
@testable import aPlusTerminal

// MARK: - A surface that brings no picture of its own

/// A frame surface as PlusRFB hands one over: an IOSurface of 32-bit BGRA
/// pixels, rows top-down, a row stride of exactly `pixelWidth * 4` bytes, and
/// 255 in every pixel's fourth byte. Unlike RoyalVNC's framebuffer it is no
/// `VNCCoreImageSurface`: it brings no Core Image picture. The app cannot
/// make PlusRFB's own framebuffer (its initialiser is internal to the
/// package), so the renderer is fed this one, through the five calls of
/// `RemoteFrameSink`.
final class PlainFrameSurface: RemoteFrameSurface {
    let pixelWidth: Int
    let pixelHeight: Int
    private let surface: IOSurface

    var ioSurface: IOSurface? { surface }

    init(width: Int, height: Int) throws {
        let row = width * 4
        surface = try XCTUnwrap(IOSurface(properties: [
            .width: width,
            .height: height,
            .bytesPerElement: 4,
            .bytesPerRow: row,
            .allocSize: row * height,
            // The four characters BGRA.
            .pixelFormat: UInt32(0x4247_5241),
        ]), "no IOSurface of \(width) by \(height)")
        XCTAssertEqual(surface.bytesPerRow, row, "the stride the contract asks for")
        pixelWidth = width
        pixelHeight = height
    }

    func withReadAccess<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R {
        _ = surface.lock(options: .readOnly, seed: nil)
        defer { _ = surface.unlock(options: .readOnly, seed: nil) }
        return try body(UnsafeRawPointer(surface.baseAddress))
    }

    /// Stores `pattern` in `rect`, with `alpha` in every fourth byte, as a
    /// decoder does.
    func write(_ rect: VNCPixelRect, alpha: UInt8 = 255,
               pattern: (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8)) {
        _ = surface.lock(options: [], seed: nil)
        defer { _ = surface.unlock(options: [], seed: nil) }
        let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        for row in rect.y..<(rect.y + rect.height) {
            for column in rect.x..<(rect.x + rect.width) {
                let pixel = pattern(column, row)
                let offset = (row * pixelWidth + column) * 4
                bytes[offset] = pixel.blue
                bytes[offset + 1] = pixel.green
                bytes[offset + 2] = pixel.red
                bytes[offset + 3] = alpha
            }
        }
    }

    /// Every byte of the surface, rows top-down.
    var bytes: [UInt8] {
        withReadAccess { base in
            Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self),
                                      count: pixelWidth * pixelHeight * 4))
        }
    }
}

/// Drives a renderer as a backend that brings plain surfaces does: attach,
/// a new surface, its rectangles, the end of each update, detach.
final class PlainSurfaceFeed {
    let renderer: VNCFramebufferRenderer
    let source = NSObject()
    private(set) var surface: PlainFrameSurface

    init(renderer: VNCFramebufferRenderer, width: Int, height: Int) throws {
        self.renderer = renderer
        surface = try PlainFrameSurface(width: width, height: height)
        renderer.attach(source: source)
        renderer.framebufferDidChange(surface, source: source)
    }

    var full: VNCPixelRect {
        VNCPixelRect(x: 0, y: 0, width: surface.pixelWidth, height: surface.pixelHeight)
    }

    func write(_ rect: VNCPixelRect, pattern: @escaping (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8)) {
        surface.write(rect, pattern: pattern)
        renderer.framebufferDidUpdate(surface, x: rect.x, y: rect.y, width: rect.width, height: rect.height,
                                      source: source)
    }

    func endUpdate() {
        renderer.framebufferUpdateDidEnd(source: source)
    }

    func detach() {
        renderer.detach(source: source)
    }
}

/// Top half red, bottom half blue: tells a flipped picture from a right one.
private func redOverBlue(height: Int) -> (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8) {
    { _, y in y < height / 2 ? (0, 0, 255) : (255, 0, 0) }
}

// MARK: - The renderer with a surface that brings no picture

/// What PlusRFB's surfaces need from the renderer, which until now was fed
/// RoyalVNC's framebuffers only: the GPU and CPU copies, a picture on the
/// no-Metal path, and Picture in Picture snapshots. A picture for the last
/// two is built from the IOSurface (beta builds only, until step 5).
@MainActor
final class VNCPlainSurfaceRendererTests: XCTestCase {
    private func metalOrSkip() throws -> VNCMetalContext {
        guard let metal = VNCMetalContext.shared else {
            throw XCTSkip("no Metal device in this simulator: MTLCreateSystemDefaultDevice() returned nil")
        }
        return metal
    }

    /// The whole surface, then one rectangle of it: after each update the
    /// presentation texture holds exactly the surface.
    private func checkCopies(width: Int, height: Int, path: VNCFramebufferCopyPath) throws {
        let metal = try metalOrSkip()
        let feed = try PlainSurfaceFeed(renderer: VNCFramebufferRenderer(metal: metal), width: width, height: height)
        XCTAssertEqual(feed.renderer.debugState.copyPath, path)

        feed.write(feed.full, pattern: rendererTestPattern(seed: 4))
        feed.endUpdate()
        let texture = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        XCTAssertTrue(try readBack(texture, metal: metal) == feed.surface.bytes, "the first copy is the surface")

        feed.write(VNCPixelRect(x: width / 3, y: height / 4, width: width / 5, height: height / 3),
                   pattern: rendererTestPattern(seed: 11))
        feed.endUpdate()
        XCTAssertTrue(feed.renderer.debugState.presentationTexture === texture, "same size: the texture is reused")
        XCTAssertTrue(try readBack(texture, metal: metal) == feed.surface.bytes, "the changed rectangle arrived")

        // The fifth call: after it, this source's updates are not copied.
        let shown = try readBack(texture, metal: metal)
        feed.detach()
        feed.write(feed.full, pattern: rendererTestPattern(seed: 23))
        feed.endUpdate()
        XCTAssertTrue(try readBack(texture, metal: metal) == shown, "a detached source draws nothing")
    }

    func testAnAlignedPlainSurfaceIsCopiedByAGPUBlit() throws {
        try checkCopies(width: 1920, height: 1080, path: .gpuBlit)
    }

    /// A width not divisible by 4: Metal cannot wrap the surface.
    func testAPlainSurface1366WideIsCopiedByACPUUpload() throws {
        try checkCopies(width: 1366, height: 768, path: .cpuUpload)
    }

    /// Without Metal the renderer shows a picture per update, which for a
    /// surface with no picture of its own is built from the IOSurface. Before
    /// that the update was never shown: the copy made no image.
    func testWithNoMetalAPlainSurfaceIsShownAsAPicture() throws {
        let feed = try PlainSurfaceFeed(renderer: VNCFramebufferRenderer(metal: nil), width: 64, height: 48)
        XCTAssertEqual(feed.renderer.debugState.copyPath, .image)
        feed.write(feed.full, pattern: redOverBlue(height: 48))
        feed.endUpdate()
        let view = VNCMetalLayerView(frame: .zero)
        guard case .image(let image) = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("no Metal: the update is shown as a picture")
        }
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 48)
        let top = rgba(of: image, x: 10, y: 2)
        let bottom = rgba(of: image, x: 10, y: 40)
        XCTAssertGreaterThan(top[0], 200, "top is red: \(top)")
        XCTAssertLessThan(top[2], 50, "top is red: \(top)")
        XCTAssertGreaterThan(bottom[2], 200, "bottom is blue: \(bottom)")
        XCTAssertEqual(top[3], 255, "opaque, not see-through")
    }

    /// Picture in Picture asks for a snapshot at the end of an update, on the
    /// GPU path. For a surface with no picture of its own there was none, and
    /// the pop-out kept its placeholder.
    func testPictureInPictureGetsASnapshotOfAPlainSurface() async throws {
        let metal = try metalOrSkip()
        var now: TimeInterval = 100
        let renderer = VNCFramebufferRenderer(metal: metal, clock: { now }, scheduleAfter: { _, _ in })
        var delivered: [(image: CGImage, size: CGSize)] = []
        renderer.onSnapshot = { delivered.append(($0, $1)) }
        renderer.setSnapshotsWanted(true)
        let feed = try PlainSurfaceFeed(renderer: renderer, width: 64, height: 48)

        feed.write(feed.full, pattern: redOverBlue(height: 48))
        feed.endUpdate()
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(delivered.count, 1, "the update's snapshot reached the pop-out")
        let snapshot = try XCTUnwrap(delivered.first)
        XCTAssertEqual(snapshot.size, CGSize(width: 64, height: 48))
        let top = rgba(of: snapshot.image, x: 10, y: 2)
        let bottom = rgba(of: snapshot.image, x: 10, y: 40)
        XCTAssertGreaterThan(top[0], 200, "the right way up: \(top)")
        XCTAssertGreaterThan(bottom[2], 200, "the right way up: \(bottom)")
        XCTAssertEqual(top[3], 255, "opaque, not see-through")

        // And the snapshot PiP renders on the spot when it binds.
        now += 1
        let bound = try XCTUnwrap(renderer.snapshotNow(), "a snapshot when PiP binds")
        XCTAssertGreaterThan(rgba(of: bound, x: 10, y: 2)[0], 200)
    }
}
#endif
