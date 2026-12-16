import CoreGraphics
import Metal
import QuartzCore
import UIKit
import XCTest
import RemoteCore
// @testable RoyalVNCKit: real SDK framebuffers (internal recreateFramebuffer
// and update(region:data:)), the way VNCMonitorTests drives the SDK.
@testable import RoyalVNCKit
@testable import aPlusTerminal

// MARK: - Fixtures

/// A clock the test moves by hand.
final class RendererTestClock: @unchecked Sendable {
    var now: TimeInterval = 100
}

/// Drives a renderer the way `RoyalVNCConnectionAdapter` does, without a
/// socket: a real SDK framebuffer (IOSurface-backed, as in the app), pixels
/// written through the SDK's own update path, the per-rectangle callback, and
/// the end-of-message call. Shared with VNCMonitorTests.
final class VNCRendererFeed {
    let renderer: VNCFramebufferRenderer
    /// Stands in for the adapter: the renderer's source.
    let source = NSObject()
    /// Owns the framebuffer, as in the app.
    let connection = VNCFramebufferUpdateFixture.makeConnection()

    var framebuffer: VNCFramebuffer { connection.framebuffer! }

    init(renderer: VNCFramebufferRenderer, width: Int, height: Int) {
        self.renderer = renderer
        renderer.attach(source: source)
        resize(width: width, height: height)
    }

    /// A new framebuffer from the SDK (a new IOSurface), as on a resize.
    func resize(width: Int, height: Int) {
        connection.recreateFramebuffer(size: VNCSize(width: UInt16(width), height: UInt16(height)),
                                       screens: [], pixelFormat: .init(depth: 24))
        renderer.framebufferDidChange(framebuffer, source: source)
    }

    /// Decodes a rectangle of `pattern` pixels into the framebuffer and
    /// reports it, as a decoder and the SDK's rectangle callback do.
    func write(_ rect: VNCPixelRect, pattern: (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8)) {
        var data = Data(count: rect.width * rect.height * 4)
        data.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for row in 0..<rect.height {
                for column in 0..<rect.width {
                    let pixel = pattern(rect.x + column, rect.y + row)
                    let offset = (row * rect.width + column) * 4
                    bytes[offset] = pixel.blue
                    bytes[offset + 1] = pixel.green
                    bytes[offset + 2] = pixel.red
                    bytes[offset + 3] = 0
                }
            }
        }
        framebuffer.update(region: VNCRegion(location: VNCPoint(x: UInt16(rect.x), y: UInt16(rect.y)),
                                             size: VNCSize(width: UInt16(rect.width), height: UInt16(rect.height))),
                           data: &data)
        renderer.framebufferDidUpdate(framebuffer, x: rect.x, y: rect.y, width: rect.width, height: rect.height,
                                      source: source)
    }

    /// The whole framebuffer.
    var full: VNCPixelRect {
        VNCPixelRect(x: 0, y: 0, width: Int(framebuffer.size.width), height: Int(framebuffer.size.height))
    }

    /// The SDK's per-message handler.
    func endMessage() {
        renderer.framebufferUpdateDidEnd(source: source)
    }

    /// The framebuffer's bytes (B, G, R, A per pixel, rows top-down).
    var surfaceBytes: [UInt8] {
        Array(UnsafeBufferPointer(start: framebuffer.surfaceAddress.assumingMemoryBound(to: UInt8.self),
                                  count: framebuffer.surfaceByteCount))
    }
}

/// Distinct in every channel across a frame, and different per `seed`.
func rendererTestPattern(seed: Int) -> (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8) {
    { x, y in
        (UInt8(truncatingIfNeeded: x &+ seed), UInt8(truncatingIfNeeded: y &+ 3 &* seed),
         UInt8(truncatingIfNeeded: (x >> 8) &+ (y >> 8) &* 16 &+ seed &* 7))
    }
}

/// A texture's bytes, whatever its storage mode (a blit into a shared buffer).
func readBack(_ texture: MTLTexture, metal: VNCMetalContext) throws -> [UInt8] {
    let bytesPerRow = texture.width * 4
    let length = bytesPerRow * texture.height
    let buffer = try XCTUnwrap(metal.device.makeBuffer(length: length, options: .storageModeShared))
    let commandBuffer = try XCTUnwrap(metal.commandQueue.makeCommandBuffer())
    let blit = try XCTUnwrap(commandBuffer.makeBlitCommandEncoder())
    blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
              sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
              to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
              destinationBytesPerImage: length)
    blit.endEncoding()
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self), count: length))
}

/// RGBA of one pixel of an image (origin top-left).
func rgba(of image: CGImage, x: Int, y: Int) -> [UInt8] {
    var pixel = [UInt8](repeating: 0, count: 4)
    pixel.withUnsafeMutableBytes { raw in
        let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Draw so that pixel (x, y) of the image lands on the 1x1 context.
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    }
    return pixel
}

/// Top half red, bottom half blue: tells a flipped image from a right one.
private let redOverBlue: (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8) = { _, y in
    y < 24 ? (0, 0, 255) : (255, 0, 0)
}

/// Skips (does not fail) the test on a simulator with no Metal device.
private func metalOrSkip() throws -> VNCMetalContext {
    guard let metal = VNCMetalContext.shared else {
        throw XCTSkip("no Metal device in this simulator: MTLCreateSystemDefaultDevice() returned nil")
    }
    return metal
}

// MARK: - Dirty region

final class VNCDirtyRegionTests: XCTestCase {
    func testAccumulatesRectanglesAndDropsContainedOnes() {
        var region = VNCDirtyRegion()
        XCTAssertTrue(region.isEmpty)
        region.add(VNCPixelRect(x: 0, y: 0, width: 10, height: 10))
        region.add(VNCPixelRect(x: 100, y: 100, width: 20, height: 20))
        region.add(VNCPixelRect(x: 2, y: 2, width: 3, height: 3))          // inside the first
        region.add(VNCPixelRect(x: 0, y: 0, width: 0, height: 5))          // empty
        XCTAssertEqual(region.rectangles, [VNCPixelRect(x: 0, y: 0, width: 10, height: 10),
                                           VNCPixelRect(x: 100, y: 100, width: 20, height: 20)])
        // One that covers an earlier one replaces it.
        region.add(VNCPixelRect(x: 90, y: 90, width: 40, height: 40))
        XCTAssertEqual(region.rectangles, [VNCPixelRect(x: 0, y: 0, width: 10, height: 10),
                                           VNCPixelRect(x: 90, y: 90, width: 40, height: 40)])
        region.removeAll()
        XCTAssertTrue(region.isEmpty)
    }

    func testCollapsesToTheBoundingBoxPastTheCap() {
        var region = VNCDirtyRegion()
        for index in 0...VNCDirtyRegion.maxRectangles {
            region.add(VNCPixelRect(x: index * 10, y: index * 5, width: 4, height: 4))
        }
        let last = VNCDirtyRegion.maxRectangles
        XCTAssertEqual(region.rectangles, [VNCPixelRect(x: 0, y: 0, width: last * 10 + 4, height: last * 5 + 4)],
                       "a strip-by-strip full-screen update becomes one copy")
    }

    func testRectanglesAreClippedToTheFramebuffer() {
        XCTAssertEqual(VNCPixelRect(x: -5, y: 10, width: 20, height: 100).clipped(width: 64, height: 48),
                       VNCPixelRect(x: 0, y: 10, width: 15, height: 38))
        XCTAssertTrue(VNCPixelRect(x: 70, y: 0, width: 5, height: 5).clipped(width: 64, height: 48).isEmpty)
    }
}

// MARK: - Copy path

final class VNCFramebufferCopyPathTests: XCTestCase {
    /// Width divisible by 4 = a 16-byte-aligned stride = a GPU blit. Anything
    /// else must never reach makeTexture(descriptor:iosurface:plane:), which
    /// aborts the process for it.
    func testAlignedWidthsBlitAndUnalignedOnesUpload() {
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1366 * 4, alignment: 16), .cpuUpload)
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1920 * 4, alignment: 16), .gpuBlit)
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 5120 * 4, alignment: 16), .gpuBlit)
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1470 * 4, alignment: 16), .cpuUpload)
        // A device that wants more than 16 bytes gets what it wants.
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1368 * 4, alignment: 64), .cpuUpload)
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1920 * 4, alignment: 64), .gpuBlit)
        // A smaller device figure never loosens upstream's 16.
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1366 * 4, alignment: 4), .cpuUpload)
        // No IOSurface: upload. No Metal: the image path.
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: nil, alignment: 16), .cpuUpload)
        XCTAssertEqual(VNCFramebufferCopyPath.choose(bytesPerRow: 1920 * 4, alignment: nil), .image)
    }

    /// The SDK's real framebuffers at those widths: their surfaces' stride is
    /// width * 4, and the renderer picks the path from it.
    func testRealFramebuffersPickTheirPathFromTheSurfaceStride() throws {
        let metal = try metalOrSkip()
        for (width, height, expected) in [(1366, 768, VNCFramebufferCopyPath.cpuUpload),
                                          (1920, 1080, .gpuBlit), (5120, 2880, .gpuBlit)] {
            let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: width, height: height)
            XCTAssertEqual(feed.framebuffer.ioSurface?.bytesPerRow, width * 4)
            XCTAssertEqual(feed.renderer.debugState.copyPath, expected, "\(width)x\(height)")
        }
        XCTAssertEqual(VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: nil), width: 1920, height: 1080)
                        .renderer.debugState.copyPath, .image)
    }
}

// MARK: - Renderer state (no GPU)

final class VNCFramebufferRendererStateTests: XCTestCase {
    func testDirtyRectanglesAccumulateUntilTheEndOfTheMessage() {
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: nil), width: 64, height: 48)
        let pattern = rendererTestPattern(seed: 1)
        feed.write(VNCPixelRect(x: 0, y: 0, width: 8, height: 8), pattern: pattern)
        feed.write(VNCPixelRect(x: 40, y: 20, width: 8, height: 8), pattern: pattern)
        // A rectangle off the edge is clipped; one from another source or an
        // older framebuffer is ignored.
        feed.renderer.framebufferDidUpdate(feed.framebuffer, x: 60, y: 44, width: 10, height: 10, source: feed.source)
        feed.renderer.framebufferDidUpdate(feed.framebuffer, x: 1, y: 1, width: 2, height: 2, source: NSObject())
        XCTAssertEqual(feed.renderer.debugState.dirty.rectangles, [
            VNCPixelRect(x: 0, y: 0, width: 8, height: 8),
            VNCPixelRect(x: 40, y: 20, width: 8, height: 8),
            VNCPixelRect(x: 60, y: 44, width: 4, height: 4),
        ])
        XCTAssertFalse(feed.renderer.debugState.frameReady, "nothing is copied before the message ends")

        feed.endMessage()
        XCTAssertTrue(feed.renderer.debugState.dirty.isEmpty, "the copy consumes the region")
        XCTAssertFalse(feed.renderer.debugState.needsFullCopy)
        XCTAssertTrue(feed.renderer.debugState.frameReady)

        // A message with no frame rectangle (a cursor shape only) copies nothing.
        let ready = feed.renderer.debugState.frameReady
        feed.endMessage()
        XCTAssertEqual(feed.renderer.debugState.frameReady, ready)
    }

    /// The SDK makes a new framebuffer and surface on every resize, even at the
    /// same size: the renderer rebuilds on identity, not size.
    func testAResizeToTheSameSizeIsANewSurface() {
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: nil), width: 64, height: 48)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        XCTAssertFalse(feed.renderer.debugState.needsFullCopy)
        feed.write(VNCPixelRect(x: 0, y: 0, width: 4, height: 4), pattern: rendererTestPattern(seed: 2))

        let oldFramebuffer = feed.framebuffer
        feed.resize(width: 64, height: 48)
        XCTAssertFalse(feed.framebuffer === oldFramebuffer)
        XCTAssertTrue(feed.renderer.debugState.needsFullCopy, "same size, new surface: the next copy is a full one")
        XCTAssertTrue(feed.renderer.debugState.dirty.isEmpty, "the old framebuffer's pending rectangles are dropped")

        // The old framebuffer's late rectangles do not count.
        feed.renderer.framebufferDidUpdate(oldFramebuffer, x: 0, y: 0, width: 4, height: 4, source: feed.source)
        XCTAssertTrue(feed.renderer.debugState.dirty.isEmpty)
        // The same framebuffer again is not a change.
        feed.write(VNCPixelRect(x: 0, y: 0, width: 4, height: 4), pattern: rendererTestPattern(seed: 3))
        feed.renderer.framebufferDidChange(feed.framebuffer, source: feed.source)
        XCTAssertEqual(feed.renderer.debugState.dirty.rectangles.count, 1)
    }

    func testAClosingConnectionIsIgnoredOnceANewOneAttached() {
        let renderer = VNCFramebufferRenderer(metal: nil)
        let old = VNCRendererFeed(renderer: renderer, width: 32, height: 32)
        let fresh = VNCRendererFeed(renderer: renderer, width: 16, height: 16)
        old.write(old.full, pattern: rendererTestPattern(seed: 1))
        old.endMessage()
        old.resize(width: 40, height: 40)
        XCTAssertEqual(renderer.debugState.framebufferWidth, 16, "the old source's resize is ignored")
        XCTAssertFalse(renderer.debugState.frameReady)
        // Detaching the old source does not detach the new one.
        renderer.detach(source: old.source)
        fresh.write(fresh.full, pattern: rendererTestPattern(seed: 2))
        fresh.endMessage()
        XCTAssertTrue(renderer.debugState.frameReady)
    }
}

// MARK: - Metal copy paths

final class VNCFramebufferRendererMetalTests: XCTestCase {
    /// Fills the whole framebuffer, then changes one rectangle: after each
    /// message the presentation texture holds exactly the framebuffer.
    private func checkCopies(width: Int, height: Int, path: VNCFramebufferCopyPath) throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: width, height: height)
        XCTAssertEqual(feed.renderer.debugState.copyPath, path)

        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        let texture = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        XCTAssertEqual(texture.width, width)
        XCTAssertEqual(texture.storageMode, path == .gpuBlit ? .private : .shared)
        let first = try readBack(texture, metal: metal)
        XCTAssertTrue(first == feed.surfaceBytes, "first full copy matches the surface")

        let dirty = VNCPixelRect(x: width / 3, y: height / 4, width: width / 5, height: height / 3)
        feed.write(dirty, pattern: rendererTestPattern(seed: 9))
        feed.endMessage()
        XCTAssertTrue(feed.renderer.debugState.presentationTexture === texture, "same size: the texture is reused")
        let second = try readBack(texture, metal: metal)
        XCTAssertTrue(second == feed.surfaceBytes, "only the dirty rectangle changed, and it arrived")
        XCTAssertFalse(second == first)
        XCTAssertEqual(feed.renderer.debugState.copyPath, path)
        XCTAssertEqual(feed.renderer.debugState.hasSurfaceTexture, path == .gpuBlit)
    }

    func testAlignedSurfaceIsCopiedByAGPUBlit() throws {
        try checkCopies(width: 1920, height: 1080, path: .gpuBlit)
    }

    func testUnalignedSurfaceIsCopiedByACPUUpload() throws {
        try checkCopies(width: 1366, height: 768, path: .cpuUpload)
    }

    /// A same-size resize drops the texture that wraps the old surface (it
    /// would keep 59 MB alive at 5K), keeps showing the old frame until the
    /// new framebuffer has content, then copies the new one in full.
    func testResizeReleasesTheOldSurfaceAndKeepsTheLastFrameUntilNewContent() throws {
        let metal = try metalOrSkip()
        // Each step in its own pool: creating the SDK's surface leaves an
        // autoreleased reference behind, which would otherwise outlive the
        // framebuffer until the test's own pool drains (measured: with no
        // renderer at all, a surface made outside a pool survives its
        // framebuffer; made inside one, it does not).
        var feed: VNCRendererFeed!
        weak var oldSurface: IOSurface?
        autoreleasepool {
            feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 64, height: 48)
            feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
            feed.endMessage()
            oldSurface = feed.framebuffer.ioSurface
        }
        let texture = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        let shown = try readBack(texture, metal: metal)
        XCTAssertTrue(feed.renderer.debugState.hasSurfaceTexture, "the copy wrapped the surface in a texture")
        XCTAssertNotNil(oldSurface)

        autoreleasepool {
            feed.resize(width: 64, height: 48)
        }
        XCTAssertNil(oldSurface, "nothing keeps the dropped framebuffer's surface alive")
        XCTAssertFalse(feed.renderer.debugState.hasSurfaceTexture)

        feed.endMessage()   // a message with no frame rectangle yet
        XCTAssertTrue(feed.renderer.debugState.presentationTexture === texture)
        XCTAssertTrue(try readBack(texture, metal: metal) == shown, "the previous frame stays until there is content")

        feed.write(VNCPixelRect(x: 0, y: 0, width: 8, height: 8), pattern: rendererTestPattern(seed: 5))
        feed.endMessage()
        XCTAssertTrue(try readBack(texture, metal: metal) == feed.surfaceBytes,
                      "the first copy after a resize is a full one (the rest of the new surface is still blank)")
    }

    func testAResizeToANewSizeMakesANewTexture() throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 64, height: 48)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        let before = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        feed.resize(width: 30, height: 20)   // unaligned now
        feed.write(VNCPixelRect(x: 0, y: 0, width: 30, height: 20), pattern: rendererTestPattern(seed: 2))
        feed.endMessage()
        let after = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        XCTAssertFalse(after === before)
        XCTAssertEqual(after.width, 30)
        XCTAssertEqual(feed.renderer.debugState.copyPath, .cpuUpload)
        XCTAssertTrue(try readBack(after, metal: metal) == feed.surfaceBytes)
    }

    /// The display-link side: one present per copied frame, into a drawable
    /// of the framebuffer's pixel size.
    @MainActor
    func testPresentPutsEachFrameOnTheLayerOnce() throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 64, height: 48)
        let view = VNCMetalLayerView(frame: CGRect(x: 0, y: 0, width: 32, height: 24))
        view.configure(device: metal.device)

        guard case .nothingNew = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("nothing copied yet")
        }
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        guard case .presented(let size) = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("a copied frame presents")
        }
        XCTAssertEqual(size, CGSize(width: 64, height: 48))
        XCTAssertEqual(view.metalLayer.drawableSize, CGSize(width: 64, height: 48), "full resolution, not the view's size")
        guard case .nothingNew = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("the same frame is not presented twice")
        }
        // The present's completion handler gives the texture back to the
        // copy (which would otherwise wait out its one-second deadline).
        for _ in 0..<200 where feed.renderer.debugState.presentsInFlight > 0 {
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertEqual(feed.renderer.debugState.presentsInFlight, 0, "the present completed")
        feed.renderer.requestRedisplay()
        guard case .presented = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("a new canvas can ask for the current frame again")
        }
    }

    /// Without Metal the renderer falls back to the old CoreImage image.
    @MainActor
    func testNoMetalFallsBackToAnImage() throws {
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: nil), width: 64, height: 48)
        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()
        let view = VNCMetalLayerView(frame: .zero)
        guard case .image(let image) = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("no Metal: an image")
        }
        XCTAssertEqual(image.width, 64)
        XCTAssertGreaterThan(rgba(of: image, x: 10, y: 2)[0], 200, "top is red")
        XCTAssertGreaterThan(rgba(of: image, x: 10, y: 40)[2], 200, "bottom is blue")
    }

    /// In the background (a PiP pop-out keeps the connection up) iOS refuses
    /// GPU work: copies go through the CPU into a shared texture, so the
    /// Monitor is current when the app returns even if the remote screen then
    /// stays still, and nothing is presented until then. Back in front, the
    /// aligned surface takes the GPU blit again.
    @MainActor
    func testInTheBackgroundCopiesUseTheCPUAndPresentsWait() throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 64, height: 48)
        let view = VNCMetalLayerView(frame: CGRect(x: 0, y: 0, width: 32, height: 24))
        view.configure(device: metal.device)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        XCTAssertEqual(feed.renderer.debugState.presentationTexture?.storageMode, .private)

        feed.renderer.setGPUAllowed(false)
        let gpuWork = feed.renderer.debugState.gpuWork
        feed.write(VNCPixelRect(x: 8, y: 8, width: 16, height: 16), pattern: rendererTestPattern(seed: 2))
        feed.endMessage()
        XCTAssertEqual(feed.renderer.debugState.gpuWork, gpuWork, "the copy submitted no GPU work")
        let background = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        XCTAssertEqual(background.storageMode, .shared, "written by the CPU")
        XCTAssertTrue(try readBack(background, metal: metal) == feed.surfaceBytes, "the whole frame, current")
        XCTAssertEqual(feed.renderer.debugState.copyPath, .gpuBlit, "the framebuffer's own path is kept")
        guard case .busy = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("no GPU work in the background")
        }
        XCTAssertEqual(feed.renderer.debugState.gpuWork, gpuWork, "nor did the skipped present")
        XCTAssertTrue(feed.renderer.debugState.frameReady, "the frame waits for the foreground")

        feed.renderer.setGPUAllowed(true)
        guard case .presented = feed.renderer.present(in: view.metalLayer) else {
            return XCTFail("back in front, the waiting frame goes out")
        }
        XCTAssertEqual(feed.renderer.debugState.gpuWork, gpuWork + 1, "the present is GPU work, and is counted")
        feed.write(VNCPixelRect(x: 30, y: 20, width: 10, height: 10), pattern: rendererTestPattern(seed: 3))
        feed.endMessage()
        let foreground = try XCTUnwrap(feed.renderer.debugState.presentationTexture)
        XCTAssertEqual(foreground.storageMode, .private, "the GPU blit again")
        XCTAssertTrue(try readBack(foreground, metal: metal) == feed.surfaceBytes)
    }

    /// The app's own background and foreground notifications switch it.
    func testTheAppStateNotificationsSwitchTheGPUOffAndOn() throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 64, height: 48)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        feed.write(VNCPixelRect(x: 0, y: 0, width: 4, height: 4), pattern: rendererTestPattern(seed: 2))
        feed.endMessage()
        XCTAssertEqual(feed.renderer.debugState.presentationTexture?.storageMode, .shared, "backgrounded")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        feed.write(VNCPixelRect(x: 0, y: 0, width: 4, height: 4), pattern: rendererTestPattern(seed: 3))
        feed.endMessage()
        XCTAssertEqual(feed.renderer.debugState.presentationTexture?.storageMode, .private, "in front again")
    }
}

// MARK: - PiP snapshots

@MainActor
final class VNCFramebufferSnapshotTests: XCTestCase {
    private var clock: RendererTestClock!
    private var scheduled: [(due: TimeInterval, work: () -> Void)] = []

    override func setUp() {
        super.setUp()
        clock = RendererTestClock()
        scheduled = []
    }

    private func makeRenderer(metal: VNCMetalContext?) -> VNCFramebufferRenderer {
        VNCFramebufferRenderer(metal: metal, clock: { [clock] in clock!.now }, scheduleAfter: { [weak self] delay, work in
            guard let self else { return }
            self.scheduled.append((self.clock.now + delay, work))
        })
    }

    /// Runs the trailing passes that are due by now.
    private func fireDueTrailingPasses() {
        let due = scheduled.filter { $0.due <= clock.now + 1e-9 }
        scheduled.removeAll { $0.due <= clock.now + 1e-9 }
        due.forEach { $0.work() }
    }

    /// Lets the renderer's main-actor delivery hop run.
    private func drainMainActor() async throws {
        try await Task.sleep(nanoseconds: 2_000_000)
    }

    func testSnapshotsOnlyWhileWantedAndAtMostFivePerSecond() async throws {
        let renderer = makeRenderer(metal: VNCMetalContext.shared)
        var deliveries: [TimeInterval] = []
        renderer.onSnapshot = { [clock] _, _ in deliveries.append(clock!.now) }
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)

        // 32 updates a second: a step a binary fraction can hold exactly, so
        // no due time lands within rounding of a tick.
        let step = 1.0 / 32

        // PiP not bound: a second of updates renders no snapshot at all.
        for index in 0..<32 {
            feed.write(feed.full, pattern: rendererTestPattern(seed: index))
            feed.endMessage()
            try await drainMainActor()
            clock.now += step
        }
        XCTAssertTrue(deliveries.isEmpty, "no PiP, no snapshot")
        XCTAssertTrue(scheduled.isEmpty, "and no trailing pass")

        // Bound: two seconds of updates.
        renderer.setSnapshotsWanted(true)
        let start = clock.now
        for index in 0..<64 {
            fireDueTrailingPasses()
            try await drainMainActor()
            feed.write(VNCPixelRect(x: 0, y: 0, width: 8, height: 8), pattern: rendererTestPattern(seed: index))
            feed.endMessage()
            try await drainMainActor()
            clock.now += step
        }
        // The updates stop: the last one still arrives, by the trailing pass.
        clock.now += 0.5
        fireDueTrailingPasses()
        try await drainMainActor()

        XCTAssertEqual(deliveries.first, start, "the first update after binding renders at once")
        let gaps = zip(deliveries, deliveries.dropFirst()).map { $1 - $0 }
        XCTAssertTrue(gaps.allSatisfy { $0 >= VNCFramebufferRenderer.snapshotInterval },
                      "never more than one snapshot per 0.2 s: \(gaps)")
        // One every 7 steps (0.219 s) while updates flow. Each is an update's
        // own (on the receive task): the next update always lands inside the
        // trailing pass's grace, so no pass has to render.
        XCTAssertTrue(gaps.allSatisfy { abs($0 - 7 * step) < 1e-9 }, "\(gaps)")
        XCTAssertGreaterThanOrEqual(deliveries.count, 9, "about 5 a second for 2 seconds: \(deliveries)")
        XCTAssertLessThanOrEqual(deliveries.count, 11)
        XCTAssertTrue(scheduled.isEmpty, "nothing left owed")

        // Unbound again: nothing more.
        renderer.setSnapshotsWanted(false)
        let count = deliveries.count
        clock.now += 1
        feed.write(feed.full, pattern: rendererTestPattern(seed: 99))
        feed.endMessage()
        try await drainMainActor()
        XCTAssertEqual(deliveries.count, count)
    }

    /// The trailing pass carries the last update of a burst, even when a
    /// leading snapshot moved the window after the pass was scheduled (the
    /// old throttle dropped that frame until the next update).
    func testTheLastUpdateOfABurstIsNeverLost() async throws {
        let renderer = makeRenderer(metal: VNCMetalContext.shared)
        var images: [CGImage] = []
        renderer.onSnapshot = { image, _ in images.append(image) }
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)
        renderer.setSnapshotsWanted(true)

        feed.write(feed.full, pattern: { _, _ in (0, 0, 0) })
        feed.endMessage()                                  // t=100: leading
        try await drainMainActor()
        clock.now += 0.1
        feed.write(feed.full, pattern: { _, _ in (0, 0, 0) })
        feed.endMessage()                                  // suppressed, trailing at 100.2 + grace
        try await drainMainActor()
        XCTAssertEqual(scheduled.first?.due ?? 0, 100.2 + VNCFramebufferRenderer.trailingGrace, accuracy: 1e-9,
                       "the pass waits out the window plus the grace a following message gets")
        clock.now += 0.15
        feed.write(feed.full, pattern: { _, _ in (0, 0, 0) })
        feed.endMessage()                                  // t=100.25: leading again
        try await drainMainActor()
        clock.now += 0.05
        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()                                  // t=100.3: suppressed, pass already scheduled
        try await drainMainActor()
        XCTAssertEqual(images.count, 2)

        fireDueTrailingPasses()                            // the 100.25 pass, now stale: retries
        XCTAssertEqual(scheduled.count, 1, "rescheduled, not dropped")
        clock.now = 100.51                                 // 100.45 + grace
        fireDueTrailingPasses()
        try await drainMainActor()
        let last = try XCTUnwrap(images.last)
        XCTAssertEqual(images.count, 3)
        XCTAssertGreaterThan(rgba(of: last, x: 5, y: 2)[0], 200, "the burst's last frame (red over blue)")
    }

    /// PiP unbinds (the Monitor's Done) while a trailing pass is pending, and
    /// the pass fires unbound, here once to retry and once more. It still
    /// frees the throttle: once PiP binds again, a burst's last update gets
    /// a trailing pass and arrives. (Skipping the gate while unbound left the
    /// throttle waiting for that pass for good: leading edges only after.)
    func testAPassThatFiresWhilePiPIsUnboundStillFreesTheThrottle() async throws {
        let renderer = makeRenderer(metal: VNCMetalContext.shared)
        var images: [CGImage] = []
        renderer.onSnapshot = { image, _ in images.append(image) }
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)
        renderer.setSnapshotsWanted(true)
        let black: (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8) = { _, _ in (0, 0, 0) }

        feed.write(feed.full, pattern: black)
        feed.endMessage()                                  // t=100: leading
        try await drainMainActor()
        clock.now = 100.1
        feed.write(feed.full, pattern: black)
        feed.endMessage()                                  // suppressed: pass due 100.25
        clock.now = 100.25
        feed.write(feed.full, pattern: black)
        feed.endMessage()                                  // leading: the window moved
        try await drainMainActor()
        clock.now = 100.3
        feed.write(feed.full, pattern: black)
        feed.endMessage()                                  // suppressed: owed, pass already pending
        try await drainMainActor()
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(scheduled.count, 1)

        renderer.setSnapshotsWanted(false)                 // PiP unbinds
        fireDueTrailingPasses()                            // inside the moved window: retries
        XCTAssertEqual(scheduled.count, 1, "the pass reschedules itself even unbound")
        clock.now = 101
        fireDueTrailingPasses()                            // past it: may emit, renders nothing
        try await drainMainActor()
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(images.count, 2, "nothing is rendered while unbound")

        clock.now = 110
        renderer.setSnapshotsWanted(true)                  // the Monitor reopens: PiP binds again
        XCTAssertNotNil(renderer.snapshotNow())
        images.removeAll()
        clock.now = 111
        feed.write(feed.full, pattern: black)
        feed.endMessage()                                  // leading
        try await drainMainActor()
        clock.now = 111.1
        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()                                  // the burst's last update: suppressed
        try await drainMainActor()
        XCTAssertEqual(scheduled.count, 1, "the throttle schedules a trailing pass again")
        clock.now = 112
        fireDueTrailingPasses()
        try await drainMainActor()
        XCTAssertEqual(images.count, 2, "the burst's last update reaches PiP")
        let last = try XCTUnwrap(images.last)
        XCTAssertGreaterThan(rgba(of: last, x: 5, y: 2)[0], 200, "red over blue: \(rgba(of: last, x: 5, y: 2))")
    }

    /// An app switch pops PiP out and sends the app to the background with
    /// a snapshot still owed for an update that was copied by the GPU, and
    /// the remote screen then stays still. With no GPU only the CPU can read
    /// the presentation texture, so while PiP is bound it is a shared one on
    /// the GPU path too, and the trailing pass delivers the update.
    func testAnOwedSnapshotReachesPiPAfterTheAppGoesToTheBackground() async throws {
        let metal = try metalOrSkip()
        let renderer = makeRenderer(metal: metal)
        var images: [CGImage] = []
        renderer.onSnapshot = { image, _ in images.append(image) }
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)
        XCTAssertEqual(renderer.debugState.copyPath, .gpuBlit)

        feed.write(feed.full, pattern: { _, _ in (0, 0, 0) })
        feed.endMessage()
        XCTAssertEqual(renderer.debugState.presentationTexture?.storageMode, .private, "no PiP: GPU-only")

        renderer.setSnapshotsWanted(true)                  // PiP binds (auto pop-out: the Monitor appears)
        XCTAssertNotNil(renderer.snapshotNow())            // t=100
        clock.now = 100.3
        feed.write(feed.full, pattern: { _, _ in (0, 0, 0) })
        feed.endMessage()                                  // leading
        XCTAssertEqual(renderer.debugState.presentationTexture?.storageMode, .shared, "PiP bound: CPU-readable")
        clock.now = 100.4
        feed.write(VNCPixelRect(x: 0, y: 0, width: 64, height: 48), pattern: redOverBlue)
        feed.endMessage()                                  // the last update: suppressed, owed
        try await drainMainActor()
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(scheduled.count, 1)

        renderer.setGPUAllowed(false)                      // didEnterBackground
        let gpuWork = renderer.debugState.gpuWork
        clock.now = 101                                    // the screen stays still: no message
        fireDueTrailingPasses()
        try await drainMainActor()
        XCTAssertEqual(images.count, 2, "the owed update reaches PiP")
        XCTAssertEqual(renderer.debugState.gpuWork, gpuWork, "on the CPU")
        XCTAssertTrue(scheduled.isEmpty)
        let last = try XCTUnwrap(images.last)
        XCTAssertGreaterThan(rgba(of: last, x: 30, y: 3)[0], 200, "top is red: \(rgba(of: last, x: 30, y: 3))")
        XCTAssertGreaterThan(rgba(of: last, x: 30, y: 44)[2], 200, "bottom is blue")

        // In front and unbound again, the GPU path goes back to a GPU-only texture.
        renderer.setGPUAllowed(true)
        renderer.setSnapshotsWanted(false)
        feed.write(VNCPixelRect(x: 0, y: 0, width: 4, height: 4), pattern: rendererTestPattern(seed: 5))
        feed.endMessage()
        let texture = try XCTUnwrap(renderer.debugState.presentationTexture)
        XCTAssertEqual(texture.storageMode, .private)
        XCTAssertTrue(try readBack(texture, metal: metal) == feed.surfaceBytes, "copied in full into the new texture")
    }

    /// Both snapshot sources give the remote screen the right way up: the
    /// IOSurface (leading edge, on the receive task) and the presentation
    /// texture (trailing pass, and when PiP binds).
    func testSnapshotsAreTheRemoteScreenTheRightWayUp() async throws {
        let metal = try metalOrSkip()
        let renderer = makeRenderer(metal: metal)
        var images: [CGImage] = []
        renderer.onSnapshot = { image, _ in images.append(image) }
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)
        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()

        let bound = try XCTUnwrap(renderer.snapshotNow(), "from the presentation texture")
        renderer.setSnapshotsWanted(true)
        clock.now += 1
        feed.write(VNCPixelRect(x: 0, y: 40, width: 4, height: 4), pattern: redOverBlue)
        feed.endMessage()
        try await drainMainActor()
        let leading = try XCTUnwrap(images.first, "from the IOSurface")
        for image in [bound, leading] {
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(image.height, 48)
            let top = rgba(of: image, x: 30, y: 3)
            let bottom = rgba(of: image, x: 30, y: 44)
            XCTAssertGreaterThan(top[0], 200, "top is red: \(top)")
            XCTAssertLessThan(top[2], 50)
            XCTAssertGreaterThan(bottom[2], 200, "bottom is blue: \(bottom)")
            XCTAssertLessThan(bottom[0], 50)
        }
    }

    /// In the background no snapshot touches the GPU: CoreGraphics scales
    /// them on the CPU, from the IOSurface (an update's own) and from the
    /// CPU-written presentation texture (a trailing pass), the right way up.
    /// The simulator does not refuse GPU work in the background (a device
    /// does), so the renderer's own count of it is what proves none went out.
    func testBackgroundSnapshotsUseTheCPUAndAreTheRightWayUp() async throws {
        let metal = try metalOrSkip()
        let renderer = makeRenderer(metal: metal)
        var images: [CGImage] = []
        renderer.onSnapshot = { image, _ in images.append(image) }
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)
        renderer.setGPUAllowed(false)
        renderer.setSnapshotsWanted(true)
        let gpuWork = renderer.debugState.gpuWork
        let blueOverRed: (Int, Int) -> (blue: UInt8, green: UInt8, red: UInt8) = { _, y in
            y < 24 ? (255, 0, 0) : (0, 0, 255)
        }

        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()                                  // leading: from the IOSurface
        try await drainMainActor()
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(renderer.debugState.gpuWork, gpuWork, "the leading snapshot used no GPU")
        clock.now += 0.1
        feed.write(feed.full, pattern: blueOverRed)
        feed.endMessage()                                  // suppressed: owed to a trailing pass
        try await drainMainActor()
        XCTAssertEqual(images.count, 1)
        let beforeBackgroundTrailing = renderer.debugState.gpuWork
        clock.now += 0.2
        fireDueTrailingPasses()                            // from the shared presentation texture
        try await drainMainActor()
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(renderer.debugState.gpuWork, beforeBackgroundTrailing, "nor did the trailing one")
        XCTAssertEqual(renderer.debugState.gpuWork, gpuWork, "nor any copy")

        // The control: in front, the same two snapshots are GPU work, counted.
        renderer.setGPUAllowed(true)
        clock.now += 1
        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()                                  // leading: Core Image
        try await drainMainActor()
        let foregroundLeading = renderer.debugState.gpuWork
        XCTAssertGreaterThan(foregroundLeading, gpuWork, "a foreground copy and snapshot count")
        clock.now += 0.1
        feed.write(feed.full, pattern: redOverBlue)
        feed.endMessage()
        try await drainMainActor()
        let beforeTrailing = renderer.debugState.gpuWork
        clock.now += 0.2
        fireDueTrailingPasses()                            // trailing: Core Image
        try await drainMainActor()
        XCTAssertEqual(images.count, 4)
        XCTAssertEqual(renderer.debugState.gpuWork, beforeTrailing + 1, "a foreground trailing snapshot counts")
        images.removeLast(2)

        for (image, topIsRed) in zip(images, [true, false]) {
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(image.height, 48)
            let top = rgba(of: image, x: 30, y: 3)
            let bottom = rgba(of: image, x: 30, y: 44)
            XCTAssertGreaterThan(top[topIsRed ? 0 : 2], 200, "top: \(top)")
            XCTAssertLessThan(top[topIsRed ? 2 : 0], 50, "top: \(top)")
            XCTAssertGreaterThan(bottom[topIsRed ? 2 : 0], 200, "bottom: \(bottom)")
            XCTAssertLessThan(bottom[topIsRed ? 0 : 2], 50, "bottom: \(bottom)")
        }
    }

    /// The CPU scale caps a 5K frame at the snapshot's 2560-pixel edge.
    func testCPUDownscaleOfA5KFrame() throws {
        let width = 5120
        let height = 2880
        // B, G, R, A as little-endian words: red on top, blue below.
        let pixels = [UInt32](repeating: 0xFFFF_0000, count: width * height / 2)
            + [UInt32](repeating: 0xFF00_00FF, count: width * height / 2)
        let started = ProcessInfo.processInfo.systemUptime
        let image = try XCTUnwrap(pixels.withUnsafeBytes {
            VNCFramebufferRenderer.cpuDownscale(bytes: $0.baseAddress!, width: width, height: height,
                                                bytesPerRow: width * 4)
        })
        print("VNCRENDERER: cpuDownscale 5120x2880 -> \(image.width)x\(image.height) in "
              + String(format: "%.1f ms", (ProcessInfo.processInfo.systemUptime - started) * 1000))
        XCTAssertEqual(image.width, 2560)
        XCTAssertEqual(image.height, 1440)
        XCTAssertGreaterThan(rgba(of: image, x: 1280, y: 10)[0], 200, "top is red")
        XCTAssertGreaterThan(rgba(of: image, x: 1280, y: 1430)[2], 200, "bottom is blue")
    }
}

// MARK: - Canvas: geometry at every zoom, display link

@MainActor
final class VNCCanvasGeometryTests: XCTestCase {
    private let content = CGSize(width: 1920, height: 1080)

    private func makeCanvas() -> VNCCanvasScrollView {
        let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 900))
        canvas.layoutIfNeeded()
        return canvas
    }

    /// Touch → pixel and pixel → view through the zoomed `imageView`, at
    /// every zoom the scroll view allows: the mapping lives in `imageView`'s
    /// own bounds, which zooming does not change.
    func testMappingRoundTripsThroughTheZoomedImageViewAtEveryZoomLevel() throws {
        let canvas = makeCanvas()
        canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: nil), controlEnabled: false)
        let container = canvas.imageView.bounds.size
        XCTAssertEqual(container, CGSize(width: 400, height: 900))
        let pixels = [CGPoint(x: 0, y: 0), CGPoint(x: 960, y: 540), CGPoint(x: 1919, y: 1079), CGPoint(x: 123, y: 987)]

        for zoom in [1.0, 1.5, 2.0, 3.0, 4.0] as [CGFloat] {
            canvas.setZoomScale(zoom, animated: false)
            XCTAssertEqual(canvas.zoomScale, zoom, accuracy: 1e-6)
            XCTAssertEqual(canvas.imageView.bounds.size, container, "zoom never changes the mapping's container")
            for pixel in pixels {
                let viewPoint = VNCPointMapping.viewPoint(from: pixel, content: content, container: container)
                let onScreen = canvas.imageView.convert(viewPoint, to: canvas)
                XCTAssertEqual(onScreen.x, canvas.imageView.frame.minX + viewPoint.x * zoom, accuracy: 1e-3)
                XCTAssertEqual(onScreen.y, canvas.imageView.frame.minY + viewPoint.y * zoom, accuracy: 1e-3)
                // A touch there maps back to the same pixel, to within the
                // pixel a touch point can resolve at this zoom.
                let touched = canvas.convert(onScreen, to: canvas.imageView)
                let back = try XCTUnwrap(VNCPointMapping.framebufferPoint(from: touched, content: content,
                                                                          container: container))
                XCTAssertEqual(back.x, pixel.x, accuracy: 1, "zoom \(zoom), pixel \(pixel)")
                XCTAssertEqual(back.y, pixel.y, accuracy: 1, "zoom \(zoom), pixel \(pixel)")
            }
        }
    }

    /// The Metal view sits at the fitted rect, so the picture's pixel P is
    /// exactly where the mapping and the cursor layer put pixel P, zoomed or
    /// not.
    func testMetalViewIsTheFittedRectAndLinesUpWithTheCursorAtEveryZoom() throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 1920, height: 1080)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endMessage()
        let canvas = makeCanvas()
        canvas.attach(renderer: feed.renderer)
        let pixel = CGPoint(x: 1500, y: 300)
        canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: pixel), controlEnabled: false)
        canvas.presentFrame(at: CACurrentMediaTime())
        XCTAssertEqual(canvas.presentedContentSize, content)
        XCTAssertFalse(canvas.metalView.isHidden)

        let container = canvas.imageView.bounds.size
        let fitted = VNCPointMapping.fittedRect(content: content, in: container)
        XCTAssertEqual(canvas.metalView.frame, fitted)
        XCTAssertEqual(fitted, CGRect(x: 0, y: 337.5, width: 400, height: 225))
        XCTAssertEqual(canvas.metalView.metalLayer.drawableSize, content, "the drawable is full resolution")

        let cursorLayer = try XCTUnwrap(canvas.imageView.layer.sublayers?.first { $0.zPosition == 10 })
        XCTAssertGreaterThan(cursorLayer.zPosition, canvas.metalView.layer.zPosition, "the cursor draws above the picture")
        for zoom in [1.0, 2.0, 4.0] as [CGFloat] {
            canvas.setZoomScale(zoom, animated: false)
            canvas.layoutIfNeeded()
            XCTAssertEqual(canvas.metalView.frame, fitted, "laid out in imageView's unzoomed space")
            // Where the picture draws the pixel…
            let inMetal = CGPoint(x: pixel.x / content.width * canvas.metalView.bounds.width,
                                  y: pixel.y / content.height * canvas.metalView.bounds.height)
            let picture = canvas.metalView.convert(inMetal, to: canvas)
            // …is where the cursor's hotspot is (the fallback arrow's is its
            // top-left corner).
            let hotspot = canvas.imageView.layer.convert(cursorLayer.frame.origin, to: canvas.layer)
            XCTAssertEqual(picture.x, hotspot.x, accuracy: 1e-3, "zoom \(zoom)")
            XCTAssertEqual(picture.y, hotspot.y, accuracy: 1e-3, "zoom \(zoom)")
            XCTAssertEqual(canvas.metalView.convert(canvas.metalView.bounds, to: canvas).width, fitted.width * zoom,
                           accuracy: 1e-3)
        }
    }

    /// The link runs only on screen and in the foreground, idles when nothing
    /// arrives, wakes on the next frame, and never keeps the canvas alive.
    func testDisplayLinkFollowsTheWindowTheAppAndTheFrames() async throws {
        let metal = try metalOrSkip()
        let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 64, height: 48)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        weak var weakCanvas: VNCCanvasScrollView?
        do {
            let canvas = makeCanvas()
            weakCanvas = canvas
            canvas.attach(renderer: feed.renderer)
            XCTAssertFalse(canvas.isDisplayLinkRunning, "not on screen")
            window.addSubview(canvas)
            XCTAssertTrue(canvas.isDisplayLinkRunning, "on screen")

            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            XCTAssertFalse(canvas.isDisplayLinkRunning, "backgrounded")
            NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
            XCTAssertTrue(canvas.isDisplayLinkRunning, "foreground again")

            // A still screen: the link idles…
            canvas.presentFrame(at: CACurrentMediaTime() + 1)
            XCTAssertFalse(canvas.isDisplayLinkRunning, "idle with no frame")
            // …and the next frame wakes it.
            feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
            feed.endMessage()
            for _ in 0..<50 where !canvas.isDisplayLinkRunning {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTAssertTrue(canvas.isDisplayLinkRunning, "a new frame wakes the link")

            canvas.removeFromSuperview()
            XCTAssertFalse(canvas.isDisplayLinkRunning, "off screen: invalidated")
        }
        // A run loop turn, so UIKit's autoreleased references go too.
        for _ in 0..<50 where weakCanvas != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(weakCanvas, "the display link does not keep the canvas alive")
        withExtendedLifetime(window) {}
    }

    // MARK: Z. A fold keeps the zoom (design 6.6)

    /// The iPhone Duo flat, and above the fold in the laptop pose: the window
    /// of 669 by 951, and its upper pane down to the band.
    private let flat = CGSize(width: 669, height: 951)
    private let top = CGSize(width: 669, height: 455.5)

    /// The order in which a fold reaches the canvas: the laptop flag (with
    /// the keyboard the pose counts as up) and the new size, as
    /// `VNCFramebufferCanvas.updateUIView` and SwiftUI's layout bring them.
    private enum FoldOrder: CaseIterable {
        case together, flagFirst, sizeFirst, sizeFirstAndOneMorePass
    }

    /// What `updateUIView` and SwiftUI's layout do to the canvas at a fold.
    private func fold(_ canvas: VNCCanvasScrollView, to size: CGSize, laptop: Bool, order: FoldOrder = .together) {
        func flag() {
            canvas.laptopLayout = laptop
            canvas.input = VNCCanvasScrollView.InputState(pointerMode: canvas.input.pointerMode, keyboardUp: laptop)
        }
        func resize() {
            canvas.frame = CGRect(origin: canvas.frame.origin, size: size)
        }
        switch order {
        case .together:
            flag()
            resize()
        case .flagFirst:
            flag()
            canvas.layoutIfNeeded()
            resize()
        case .sizeFirst:
            resize()
            canvas.layoutIfNeeded()
            flag()
        case .sizeFirstAndOneMorePass:
            resize()
            canvas.layoutIfNeeded()
            canvas.setNeedsLayout()
            canvas.layoutIfNeeded()
            flag()
        }
        canvas.layoutIfNeeded()
    }

    /// The remote pixel in the middle of what the canvas shows. Not clamped
    /// to the picture: a middle in the margin reads as a pixel outside it.
    private func middlePixel(of canvas: VNCCanvasScrollView, content: CGSize) -> CGPoint {
        let fitted = VNCPointMapping.fittedRect(content: content, in: canvas.imageView.bounds.size)
        let middle = canvas.convert(CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY), to: canvas.imageView)
        return CGPoint(x: (middle.x - fitted.minX) / fitted.width * content.width,
                       y: (middle.y - fitted.minY) / fitted.height * content.height)
    }

    /// How many points of the glass one remote pixel covers.
    private func pointsPerPixel(of canvas: VNCCanvasScrollView, content: CGSize) -> CGFloat {
        VNCPointMapping.fitScale(content: content, in: canvas.imageView.bounds.size) * canvas.zoomScale
    }

    /// Where the canvas shows a remote pixel, in its own coordinates (its
    /// content's, zoom applied).
    private func shownPoint(of pixel: CGPoint, in canvas: VNCCanvasScrollView, content: CGSize) -> CGPoint {
        let inImage = VNCPointMapping.viewPoint(from: pixel, content: content, container: canvas.imageView.bounds.size)
        return canvas.imageView.convert(inImage, to: canvas)
    }

    /// A canvas of `size` zoomed to `zoom` around the middle of the picture,
    /// with Control on and the pointer `below` points under that middle, or
    /// view-only (`below` nil).
    private func zoomedCanvas(_ size: CGSize, content: CGSize, zoom: CGFloat, mode: VNCPointerMode,
                              pointerBelow below: CGFloat?) -> (canvas: VNCCanvasScrollView, pointer: CGPoint?) {
        let canvas = VNCCanvasScrollView(frame: CGRect(origin: .zero, size: size))
        canvas.layoutIfNeeded()
        canvas.input = VNCCanvasScrollView.InputState(pointerMode: mode, keyboardUp: false)
        canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: nil), controlEnabled: false)
        canvas.setZoomScale(zoom, animated: false)
        canvas.layoutIfNeeded()
        canvas.contentOffset = CGPoint(x: size.width * (zoom - 1) / 2, y: size.height * (zoom - 1) / 2)
        canvas.layoutIfNeeded()
        guard let below else { return (canvas, nil) }
        let middle = middlePixel(of: canvas, content: content)
        let pointer = CGPoint(x: middle.x, y: middle.y + below / pointsPerPixel(of: canvas, content: content))
        let offset = canvas.contentOffset
        canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: pointer), controlEnabled: true)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.contentOffset, offset, "flat, the pointer \(below) points below the middle is in view")
        return (canvas, pointer)
    }

    /// Z1. An iPhone Duo folding into the laptop pose while zoomed resizes
    /// the canvas in place (the Monitor never rebuilds it). One remote pixel
    /// stays as large on the glass, the remote pixel in the middle stays in
    /// the middle, the cursor follows, and the same display link keeps
    /// presenting. Unfolded, the canvas shows what it showed before. In
    /// view-only, and with Control on and the pointer in the middle, in both
    /// pointer modes. (Step 2 went back to the whole remote screen here.)
    func testAFoldResizesTheCanvasInPlaceAndItKeepsPresenting() throws {
        let metal = try metalOrSkip()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        // The Monitor's whole screen below the bars, and above the fold. On a
        // 1920 by 1080 screen the picture is then narrower in the pose: its
        // height decides.
        let upright = CGSize(width: 669, height: 835)
        let laptop = CGSize(width: 669, height: 353.5)
        for (mode, control) in [(VNCPointerMode.touch, false), (.trackpad, true), (.touch, true)] {
            let label = "\(mode), Control \(control)"
            let feed = VNCRendererFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 1920, height: 1080)
            feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
            feed.endMessage()
            let canvas = VNCCanvasScrollView(frame: CGRect(origin: .zero, size: upright))
            // In the app the canvas sits below the bars; here, at the window's
            // top, the status bar's safe area would offset the content.
            canvas.contentInsetAdjustmentBehavior = .never
            canvas.attach(renderer: feed.renderer)
            window.addSubview(canvas)
            canvas.layoutIfNeeded()
            canvas.input = VNCCanvasScrollView.InputState(pointerMode: mode, keyboardUp: false)
            canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: nil), controlEnabled: false)
            canvas.presentFrame(at: CACurrentMediaTime())
            XCTAssertEqual(canvas.presentedContentSize, content)
            canvas.setZoomScale(2.5, animated: false)
            canvas.layoutIfNeeded()
            XCTAssertEqual(canvas.zoomScale, 2.5, accuracy: 1e-6, "no new size, no refit: the zoom stays")
            canvas.contentOffset = CGPoint(x: 669 * 1.5 / 2, y: 835 * 1.5 / 2)
            canvas.layoutIfNeeded()
            let middle = middlePixel(of: canvas, content: content)
            XCTAssertEqual(middle.x, 960, accuracy: 1, label)
            XCTAssertEqual(middle.y, 540, accuracy: 1, label)
            let pointer = control ? middle : nil
            canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: pointer),
                           controlEnabled: control)
            let glass = pointsPerPixel(of: canvas, content: content)
            XCTAssertTrue(canvas.isDisplayLinkRunning)

            // The laptop pose: the canvas now ends at the fold.
            fold(canvas, to: laptop, laptop: true)
            let wanted = 2.5 * VNCPointMapping.fitScale(content: content, in: upright)
                / VNCPointMapping.fitScale(content: content, in: laptop)
            XCTAssertEqual(canvas.zoomScale, wanted, accuracy: 1e-6, "the zoom keeps a pixel's size: \(label)")
            XCTAssertGreaterThan(canvas.zoomScale, 2.6, "and is larger in the shorter canvas: \(label)")
            XCTAssertEqual(pointsPerPixel(of: canvas, content: content), glass, accuracy: 1e-6, label)
            let posed = middlePixel(of: canvas, content: content)
            XCTAssertEqual(posed.x, middle.x, accuracy: 1, "the same pixel in the middle: \(label)")
            XCTAssertEqual(posed.y, middle.y, accuracy: 1, "the same pixel in the middle: \(label)")
            XCTAssertEqual(canvas.imageView.bounds.size, laptop, "laid out for the area above the fold")
            XCTAssertEqual(canvas.contentSize.width, laptop.width * canvas.zoomScale, accuracy: 0.01)
            XCTAssertEqual(canvas.contentSize.height, laptop.height * canvas.zoomScale, accuracy: 0.01)
            XCTAssertEqual(canvas.metalView.frame, VNCPointMapping.fittedRect(content: content, in: laptop),
                           "aspect-fit in the area above the fold")
            if let pointer {
                let cursorLayer = try XCTUnwrap(canvas.imageView.layer.sublayers?.first { $0.zPosition == 10 })
                let anchor = VNCPointMapping.viewPoint(from: pointer, content: content, container: laptop)
                XCTAssertEqual(cursorLayer.frame.origin.x, anchor.x, accuracy: 1e-3, "the cursor follows the refit")
                XCTAssertEqual(cursorLayer.frame.origin.y, anchor.y, accuracy: 1e-3)
                XCTAssertTrue(canvas.bounds.contains(shownPoint(of: pointer, in: canvas, content: content)),
                              "the pointer is in view: \(label)")
            }

            XCTAssertTrue(canvas.isDisplayLinkRunning, "still in its window: the same link runs on")
            feed.write(feed.full, pattern: rendererTestPattern(seed: 2))
            feed.endMessage()
            XCTAssertTrue(feed.renderer.debugState.frameReady)
            canvas.presentFrame(at: CACurrentMediaTime())
            XCTAssertFalse(feed.renderer.debugState.frameReady, "the next frame was presented after the fold")
            XCTAssertFalse(canvas.metalView.isHidden)
            XCTAssertEqual(canvas.metalView.metalLayer.drawableSize, content, "still full resolution")

            // Unfolded: the zoom and the place it had.
            fold(canvas, to: upright, laptop: false)
            XCTAssertEqual(canvas.zoomScale, 2.5, accuracy: 1e-6, "back to the zoom it had: \(label)")
            let back = middlePixel(of: canvas, content: content)
            XCTAssertEqual(back.x, middle.x, accuracy: 1, "and the same pixel in the middle: \(label)")
            XCTAssertEqual(back.y, middle.y, accuracy: 1, "and the same pixel in the middle: \(label)")
            XCTAssertEqual(canvas.imageView.bounds.size, upright)
            canvas.removeFromSuperview()
        }
        withExtendedLifetime(window) {}
    }

    /// Z1, with the pointer low. Control on, zoom 4 on a remote screen of
    /// 2560 by 1600: the pose shows half the height, and the picture moves
    /// at the fold just far enough to keep the pointer in view, by design
    /// 6.6's table. The zoom stays 4, and the unfold leaves the picture
    /// where the fold put it. Trackpad and Touch mode alike: in the pose a
    /// keyboard is up, the drawn one.
    func testAFoldWithThePointerLowMovesThePictureJustFarEnoughAndTheUnfoldLeavesIt() {
        let screen = CGSize(width: 2560, height: 1600)
        for mode in [VNCPointerMode.trackpad, .touch] {
            for (below, moves) in [(CGFloat(0), CGFloat(0)), (150, 0), (250, 70), (350, 170), (420, 240)] {
                let label = "\(mode), the pointer \(below) points below the middle"
                let (canvas, pointer) = zoomedCanvas(flat, content: screen, zoom: 4, mode: mode, pointerBelow: below)
                let middle = middlePixel(of: canvas, content: screen)
                let glass = pointsPerPixel(of: canvas, content: screen)

                fold(canvas, to: top, laptop: true)
                XCTAssertEqual(canvas.zoomScale, 4, accuracy: 1e-6, "the zoom is the same: \(label)")
                XCTAssertEqual(pointsPerPixel(of: canvas, content: screen), glass, accuracy: 1e-6, label)
                let posed = middlePixel(of: canvas, content: screen)
                XCTAssertEqual(posed.x, middle.x, accuracy: 1, label)
                XCTAssertEqual((posed.y - middle.y) * glass, moves, accuracy: 1, "the picture moves: \(label)")
                let seen = shownPoint(of: pointer ?? .zero, in: canvas, content: screen).y - canvas.contentOffset.y
                XCTAssertGreaterThanOrEqual(seen, 47.9, "the pointer is in view in the pose: \(label)")
                XCTAssertLessThanOrEqual(seen, top.height - 47.9, "the pointer is in view in the pose: \(label)")

                fold(canvas, to: flat, laptop: false)
                XCTAssertEqual(canvas.zoomScale, 4, accuracy: 1e-6, "unfolded: \(label)")
                let back = middlePixel(of: canvas, content: screen)
                XCTAssertEqual(back.x, middle.x, accuracy: 1, label)
                XCTAssertEqual((back.y - middle.y) * glass, moves, accuracy: 1, "the unfold leaves it: \(label)")
            }
        }
    }

    /// Z2. The laptop flag and the new size can reach the canvas in either
    /// order, and with another layout pass between them: the size alone is
    /// no fold, the flag that follows refits it, and every order ends alike,
    /// in the pose and unfolded again. In view-only, and with Control on and
    /// the pointer low, in both pointer modes.
    func testAFoldRefitsWhicheverOfTheFlagAndTheSizeArrivesFirst() {
        let screen = CGSize(width: 2560, height: 1600)
        let alone = zoomedCanvas(flat, content: screen, zoom: 2.5, mode: .touch, pointerBelow: nil).canvas
        alone.frame = CGRect(origin: .zero, size: top)
        alone.layoutIfNeeded()
        XCTAssertEqual(alone.zoomScale, 2.5, accuracy: 1e-6, "the size alone is not a fold")
        XCTAssertEqual(alone.imageView.bounds.size, flat, "and lays nothing out again")
        alone.laptopLayout = true
        alone.layoutIfNeeded()
        XCTAssertEqual(alone.zoomScale, 2.5, accuracy: 1e-6, "the flag that follows refits it, and keeps the zoom")
        XCTAssertEqual(alone.imageView.bounds.size, top)

        for (mode, below) in [(VNCPointerMode.touch, CGFloat?.none), (.trackpad, 420), (.touch, 420)] {
            for zoom in [CGFloat(2.5), 4] {
                var first: (order: FoldOrder, end: [CGFloat])?
                for order in FoldOrder.allCases {
                    let label = "\(order), \(mode), zoom \(zoom), pointer \(String(describing: below))"
                    let (canvas, pointer) = zoomedCanvas(flat, content: screen, zoom: zoom, mode: mode,
                                                         pointerBelow: below)
                    let middle = middlePixel(of: canvas, content: screen)
                    fold(canvas, to: top, laptop: true, order: order)
                    XCTAssertEqual(canvas.zoomScale, zoom, accuracy: 1e-6, "the zoom is kept: \(label)")
                    XCTAssertEqual(canvas.imageView.bounds.size, top, "laid out for the pose: \(label)")
                    let posed = middlePixel(of: canvas, content: screen)
                    if let pointer {
                        let seen = shownPoint(of: pointer, in: canvas, content: screen).y - canvas.contentOffset.y
                        XCTAssertTrue(seen >= 47.9 && seen <= top.height - 47.9, "the pointer is in view: \(label), \(seen)")
                    } else {
                        XCTAssertEqual(posed.x, middle.x, accuracy: 1, "the same pixel in the middle: \(label)")
                        XCTAssertEqual(posed.y, middle.y, accuracy: 1, "the same pixel in the middle: \(label)")
                    }
                    fold(canvas, to: flat, laptop: false, order: order)
                    XCTAssertEqual(canvas.zoomScale, zoom, accuracy: 1e-6, "unfolded: \(label)")
                    XCTAssertEqual(canvas.imageView.bounds.size, flat, "laid out flat again: \(label)")
                    let back = middlePixel(of: canvas, content: screen)
                    let end = [posed.x, posed.y, back.x, back.y]
                    guard let first else {
                        first = (order, end)
                        continue
                    }
                    for (index, value) in end.enumerated() {
                        XCTAssertEqual(value, first.end[index], accuracy: 1,
                                       "\(label) ends as \(first.order) does: \(end) and \(first.end)")
                    }
                }
            }
        }
    }

    /// Any phone rotating while zoomed: the zoom stays, and the picture is
    /// laid out for the new width. (It used to keep the layout of the old
    /// one: a strip with black around it until it was pinched back.)
    func testARotationWhileZoomedKeepsTheZoom() {
        let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 780))
        canvas.layoutIfNeeded()
        canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: nil), controlEnabled: false)
        canvas.setZoomScale(3, animated: false)
        canvas.layoutIfNeeded()

        canvas.frame = CGRect(x: 0, y: 0, width: 874, height: 340)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.zoomScale, 3, accuracy: 1e-6)
        XCTAssertEqual(canvas.imageView.bounds.size, CGSize(width: 874, height: 340))
        XCTAssertEqual(canvas.contentSize, CGSize(width: 874 * 3, height: 340 * 3))

        // A new height alone (the keyboard) is no rotation: nothing is laid
        // out again.
        canvas.frame = CGRect(x: 0, y: 0, width: 874, height: 200)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.zoomScale, 3, accuracy: 1e-6)
        XCTAssertEqual(canvas.imageView.bounds.size, CGSize(width: 874, height: 340))
    }
}

// MARK: - Release after close

@MainActor
final class VNCMonitorReleaseTests: XCTestCase {
    /// The adapter as in the app, driven through the SDK's own receive step
    /// (scripted bytes, no socket), copying into the renderer: once the
    /// owners let go, nothing is left: adapter, renderer, framebuffer, surface.
    private final class WeakReferences {
        weak var session: VNCMonitorSession?
        weak var adapter: RoyalVNCConnectionAdapter?
        weak var renderer: VNCFramebufferRenderer?
        weak var framebuffer: VNCFramebuffer?
        weak var surface: IOSurface?

        var allGone: Bool { session == nil && adapter == nil && renderer == nil && framebuffer == nil && surface == nil }
    }

    /// Polls for up to 5 s: the SDK's and the adapter's tasks let go on their
    /// own schedule.
    private func waitUntilReleased(_ references: WeakReferences) async throws {
        for _ in 0..<100 where !references.allGone {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func copyOneMessage(into references: WeakReferences) async throws {
        let server = Server(name: "studio", host: "example.invalid", username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none)
        let adapter = RoyalVNCConnectionAdapter(server: server)
        let renderer = VNCFramebufferRenderer()
        adapter.frameSink = renderer
        let sdk = VNCFramebufferUpdateFixture.makeConnection()
        adapter.installFramebufferUpdateHandler(on: sdk)
        let framebuffer = try VNCFramebufferUpdateFixture.makeFramebuffer(for: sdk)
        sdk.delegate = adapter
        adapter.connection(sdk, didCreateFramebuffer: framebuffer)
        try await sdk.receiveFramebufferUpdate(from: ScriptedVNCReader(VNCFramebufferUpdateFixture.messageBody()),
                                               framebuffer: framebuffer)
        if VNCMetalContext.shared != nil {
            XCTAssertNotNil(renderer.debugState.presentationTexture, "the message was copied")
            XCTAssertTrue(renderer.debugState.hasSurfaceTexture, "through a texture on the IOSurface")
        }
        references.adapter = adapter
        references.renderer = renderer
        references.framebuffer = framebuffer
        references.surface = framebuffer.ioSurface
    }

    /// The adapter as in the app, driven through the SDK's own receive step
    /// (scripted bytes, no socket), copying into the renderer: once the
    /// owners let go, nothing is left: adapter, renderer, framebuffer, and
    /// the IOSurface the renderer's texture wrapped.
    func testAdapterRendererFramebufferAndSurfaceAreReleased() async throws {
        let references = WeakReferences()
        try await copyOneMessage(into: references)
        try await waitUntilReleased(references)
        XCTAssertNil(references.adapter)
        XCTAssertNil(references.renderer)
        XCTAssertNil(references.framebuffer)
        XCTAssertNil(references.surface, "no texture keeps the IOSurface alive")
    }

    private func connectAndClose(into references: WeakReferences) async throws {
        // Port 1 on loopback: refused at once, nothing listens there.
        let server = Server(name: "dead", host: "127.0.0.1", port: 1, username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(
            server: server, passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { [references] server in
                let adapter = RoyalVNCConnectionAdapter(server: server)
                references.adapter = adapter
                return adapter
            }
        )
        references.session = session
        references.renderer = session.framebufferRenderer
        session.connect()
        XCTAssertTrue(references.adapter?.frameSink === session.framebufferRenderer,
                      "the session hands its renderer to the connection before connecting")
        for _ in 0..<100 {
            if case .failed = session.state { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard case .failed = session.state else {
            return XCTFail("a refused connection fails, got \(session.state)")
        }
        session.close()
    }

    /// A whole session with the real adapter and SDK, through a refused
    /// connection to close: session, adapter and renderer all go.
    func testSessionAdapterAndRendererAreReleasedAfterClose() async throws {
        let references = WeakReferences()
        try await connectAndClose(into: references)
        try await waitUntilReleased(references)
        XCTAssertNil(references.session)
        XCTAssertNil(references.adapter)
        XCTAssertNil(references.renderer)
    }

    /// A closed session can outlive its close: on the simulator, after the
    /// Monitor's Close, SwiftUI still held the last full-screen cover's
    /// session (heap, this build and the one before it). Closing lets go of
    /// the renderer's textures at once (59 MB at 5K), and a late message
    /// from the closed connection brings nothing back.
    func testClosingTheSessionReleasesTheRenderersTextures() throws {
        let metal = try metalOrSkip()
        let renderer = VNCFramebufferRenderer(metal: metal)
        let session = VNCMonitorSession(
            server: Server(name: "studio", host: "example.invalid", username: "", kind: .vncMonitor,
                           vncAuthMethod: VNCAuthMethod.none),
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { RoyalVNCConnectionAdapter(server: $0) },
            framebufferRenderer: renderer
        )
        let feed = VNCRendererFeed(renderer: renderer, width: 64, height: 48)
        weak var texture: MTLTexture?
        autoreleasepool {
            feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
            feed.endMessage()
            texture = renderer.debugState.presentationTexture
        }
        XCTAssertNotNil(texture)

        autoreleasepool { session.close() }
        XCTAssertNil(renderer.debugState.presentationTexture)
        XCTAssertNil(texture, "nothing else holds the texture")
        XCTAssertFalse(renderer.debugState.frameReady)

        feed.write(feed.full, pattern: rendererTestPattern(seed: 2))
        feed.endMessage()
        XCTAssertNil(renderer.debugState.presentationTexture, "a late message from the closed connection")
        withExtendedLifetime(session) {}
    }
}
