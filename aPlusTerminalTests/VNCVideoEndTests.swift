#if MESHYY
import CoreVideo
import IOSurface
import QuartzCore
import RemoteCore
import UIKit
import XCTest
@testable import aPlusTerminal

/// What is given back when video ends or the screen goes away, what the last
/// picture looks like until then, what a GPU that is late or fails does to a
/// picture, and which colours both ways to the screen have.
@MainActor
final class VNCVideoEndTests: XCTestCase {
    private static let refresh = 1.0 / 60
    private let screen = CGSize(width: 1920, height: 1080)
    private let clock = RendererTestClock()
    private let telemetry = VNCFrameTelemetry()
    private var gpu: TestCommandQueue!
    private var feed: PlainSurfaceFeed!
    private var glass: TestGlass!
    private var canvas: VNCCanvasScrollView!
    private var renderer: VNCFramebufferRenderer { feed.renderer }

    override func setUp() async throws {
        guard let device = VNCMetalContext.shared?.device else { throw XCTSkip("no Metal device here") }
        gpu = TestCommandQueue(try XCTUnwrap(device.makeCommandQueue()))
        let renderer = VNCFramebufferRenderer(metal: VNCMetalContext(device: device, commandQueue: gpu.queue),
                                              clock: { [clock] in clock.now }, scheduleAfter: { _, _ in })
        renderer.frameTelemetry = telemetry
        feed = try PlainSurfaceFeed(renderer: renderer, width: 1920, height: 1080)
        canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 900))
        canvas.layoutIfNeeded()
        canvas.attach(renderer: renderer)
        show(screen)
        glass = TestGlass(device: device)
        glass.takeOver(canvas.videoView.metalLayer)
    }

    private func show(_ size: CGSize) {
        canvas.display(size: size, cursor: .init(shape: nil, hotspot: .zero, position: nil), controlEnabled: false)
    }

    private func turn() async throws {
        try await glass.handedOver()
        clock.now += Self.refresh
        glass.refresh(at: clock.now)
        canvas.presentFrame(at: clock.now, target: clock.now + Self.refresh)
        canvas.layoutIfNeeded()
    }

    private func sendUpdate() {
        feed.write(VNCPixelRect(x: 0, y: 0, width: 8, height: 8), pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
    }

    private func waitUntil(_ message: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<4_000 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), message, line: line)
    }

    // MARK: The decoder's surfaces

    /// The memory behind a decoder's buffers, and not the buffers: a texture
    /// keeps it after the buffer object has gone, and the decoder has it back
    /// only when nobody does.
    private struct WeakSurface {
        weak var surface: IOSurface?
    }
    private var surfaces: [WeakSurface] = []
    private var alive: Int { surfaces.filter { $0.surface != nil }.count }

    /// `count` pictures of two strips, each in memory of its own, all drawn.
    private func playPictures(_ count: Int, line: UInt = #line) async throws {
        for index in 0..<count {
            try autoreleasepool {
                let picture = try makeVideoPicture(width: 96, strips: [32, 22], timeStamp: UInt32(index)) { _, _ in
                    VideoTexel(y: 90)
                }
                for strip in picture.strips {
                    let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(strip.pixels)?.takeUnretainedValue())
                    surfaces.append(WeakSurface(surface: unsafeBitCast(surface, to: IOSurface.self)))
                }
                renderer.videoPictureDidArrive(picture, source: feed.source)
            }
            try await turn()
        }
        XCTAssertGreaterThan(alive, 0, "the control: the one on the screen is held", line: line)
    }

    /// The session is closed over a running video: nothing is kept.
    func testAClosedSessionGivesTheDecoderItsSurfacesBack() async throws {
        try await playPictures(6)
        renderer.releaseResources()
        try await waitUntil("\(alive) of \(surfaces.count) surfaces are still held") { alive == 0 }
    }

    /// The host goes back to updates: nothing is kept once one is copied, and
    /// the layer that showed video goes with its drawables, but only a while
    /// after the surface has taken its place, so that the glass never has
    /// nothing to show.
    func testTheEndOfVideoGivesTheSurfacesAndTheLayerBack() async throws {
        func layers() -> [UIView] { canvas.imageView.subviews.filter { $0 is VNCVideoLayerView } }
        sendUpdate()
        try await turn()
        for round in 0..<2 {
            glass.takeOver(canvas.videoView.metalLayer)
            weak let layer: CAMetalLayer? = canvas.videoView.metalLayer
            try await playPictures(6)
            renderer.videoDidEnd(source: feed.source)
            try await turn()
            XCTAssertEqual(layers().map(\.isHidden), [false], "the last picture stays, round \(round)")
            sendUpdate()
            try await waitUntil("\(alive) of \(surfaces.count) surfaces are still held, round \(round)") { alive == 0 }
            XCTAssertEqual(layers().map(\.isHidden), [false], "until the surface is drawn, round \(round)")
            try await turn()
            XCTAssertFalse(canvas.metalView.isHidden)
            XCTAssertEqual(layers().map(\.isHidden), [true], "hidden, and still there, round \(round)")
            try await turn()
            XCTAssertEqual(layers().count, 1, "for the refreshes the turn may take, round \(round)")
            for _ in 0..<12 { try await turn() }
            XCTAssertEqual(layers().count, 0, "then it goes, round \(round)")
            try await waitUntil("and its drawables with it, round \(round)") { layer == nil }
        }
    }

    /// Video comes back while the layer of the last one is still there, runs,
    /// and ends again. The surface cannot be drawn at once: video stays until
    /// it can.
    func testAShortBreakDoesNotTakeTheNextVideosLayer() async throws {
        sendUpdate()
        try await playPictures(2)
        renderer.videoDidEnd(source: feed.source)
        sendUpdate()
        try await turn()
        XCTAssertTrue(canvas.videoView.isHidden)
        try await playPictures(12)
        XCTAssertFalse(canvas.videoView.isHidden)
        renderer.videoDidEnd(source: feed.source)
        sendUpdate()
        let layer = canvas.videoView
        renderer.setGPUAllowed(false)
        try await turn()
        XCTAssertTrue(layer.superview === canvas.imageView && !layer.isHidden)
        renderer.setGPUAllowed(true)
        try await turn()
        XCTAssertTrue(layer.superview === canvas.imageView && layer.isHidden)
        XCTAssertFalse(canvas.metalView.isHidden)
    }

    /// A connection that is lost leaves its last picture on the screen, and
    /// only that one is held.
    func testALostConnectionHoldsOnlyThePictureOnTheScreen() async throws {
        try await playPictures(6)
        renderer.detach(source: feed.source)
        for _ in 0..<3 { try await turn() }
        try await waitUntil("\(alive) of \(surfaces.count) surfaces are still held") { alive == 2 }
        XCTAssertNotNil(canvas.videoShownAt)
        // The canvas can still draw it again.
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        try await turn()
        try await waitUntil("\(alive) held after a pinch") { alive == 2 }
    }

    /// The Monitor is left while the session goes on: of the pictures only
    /// the newest stays, for the pop-out and for the way back, and the layer
    /// goes. Back on the screen the picture is there with the first layout
    /// pass.
    func testAScreenThatGoesAwayHoldsOnlyTheNewestPicture() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        try await playPictures(6)
        // In the window only while this test does not wait: there the canvas's
        // own link ticks, by the real clock, and takes pictures and drawables.
        window.addSubview(canvas)
        weak let layer: CAMetalLayer? = canvas.videoView.metalLayer
        canvas.removeFromSuperview()
        XCTAssertNil(canvas.videoShownAt)
        XCTAssertFalse(canvas.imageView.subviews.contains { $0 is VNCVideoLayerView })
        try await waitUntil("the layer and its drawables") { layer == nil }
        try await waitUntil("\(alive) of \(surfaces.count) surfaces are still held") { alive == 2 }
        // More of them come while nobody looks.
        for index in 0..<4 {
            renderer.videoPictureDidArrive(try makeVideoPicture(96, 54, y: 9, timeStamp: 100 + UInt32(index)), source: feed.source)
        }
        try await waitUntil("\(alive) of \(surfaces.count) surfaces are still held") { alive == 0 }
        XCTAssertNotNil(renderer.snapshotNow(), "the pop-out has a picture")

        window.addSubview(canvas)
        glass.takeOver(canvas.videoView.metalLayer)
        canvas.layoutIfNeeded()
        XCTAssertNotNil(canvas.videoShownAt, "with the first layout pass, not a refresh later")
        XCTAssertFalse(canvas.videoView.isHidden)
        canvas.removeFromSuperview()
    }

    // MARK: The last picture's shape

    /// Video ends because the screen gets another shape. Its last picture is
    /// drawn again before the first update of the new screen: as it was, and
    /// not squeezed into the new shape. The pop-out's still too.
    func testTheLastPictureKeepsItsShapeInAnotherScreen() async throws {
        sendUpdate()
        renderer.videoPictureDidArrive(try makeVideoPicture(1920, 1080, y: 90), source: feed.source)
        try await turn()
        func shape() throws -> CGSize {
            let shown = try XCTUnwrap(canvas.videoShownAt)
            let layer = canvas.imageView.convert(canvas.videoView.frame, to: canvas)
            return CGSize(width: shown.placement.picture.width / CGFloat(shown.placement.paneWidth) * layer.width,
                          height: shown.placement.picture.height / CGFloat(shown.placement.paneHeight) * layer.height)
        }
        XCTAssertEqual(try shape().height, 225, accuracy: 1)

        renderer.videoDidEnd(source: feed.source)
        try feed.resize(width: 400, height: 712)
        show(CGSize(width: 400, height: 712))
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        try await turn()
        XCTAssertEqual(try shape().width, 400, accuracy: 1)
        XCTAssertEqual(try shape().height, 225, accuracy: 1)
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        try await turn()
        XCTAssertEqual(try shape().height, 450, accuracy: 1, "zoomed in")
        let still = try XCTUnwrap(renderer.snapshotNow())
        XCTAssertEqual(Double(still.width) / Double(still.height), 16.0 / 9, accuracy: 0.02, "\(still.width)x\(still.height)")
        canvas.setZoomScale(1, animated: false)
        canvas.layoutIfNeeded()
        try await turn()

        // Video of the new screen has the new screen's place.
        renderer.videoPictureDidArrive(try makeVideoPicture(400, 712, y: 90, timeStamp: 1), source: feed.source)
        try await turn()
        XCTAssertEqual(try shape().height, 712, accuracy: 1)
    }

    /// A connection that replaces another without a detach, as the contract
    /// allows: the video of the first is over.
    func testAnAttachWithoutADetachEndsVideo() async throws {
        renderer.videoPictureDidArrive(try makeVideoPicture(96, 54, y: 90), source: feed.source)
        XCTAssertTrue(renderer.showsVideo)
        let next = try PlainSurfaceFeed(renderer: renderer, width: 1920, height: 1080)
        XCTAssertTrue(renderer.showsVideo, "until it has a picture")
        next.write(next.full, pattern: rendererTestPattern(seed: 1))
        next.endUpdate()
        XCTAssertFalse(renderer.showsVideo, "its first update takes over")
    }

    // MARK: A GPU that is late, and one that fails

    /// The buffers stay as long as the GPU reads them, whatever else lets go
    /// of the picture: the decoder would write the next one into them.
    func testAPictureIsHeldUntilTheGPUIsDone() async throws {
        weak var pixels: CVPixelBuffer?
        gpu.hold()
        try autoreleasepool {
            let picture = try makeVideoPicture(96, 54, y: 90)
            pixels = picture.strips[0].pixels
            renderer.videoPictureDidArrive(picture, source: feed.source)
        }
        try await turn()
        XCTAssertEqual(glass.drawables.count, 1)
        renderer.releaseResources()
        for _ in 0..<20 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertNotNil(pixels, "the GPU still reads it")
        gpu.finish()
        try await waitUntil("and then it goes") { pixels == nil }
    }

    /// The GPU refused a drawing (the app was on its way to the background
    /// and back). The picture stands still, and is drawn again.
    func testAFailedDrawingIsRepeated() async throws {
        try await playPictures(2)
        XCTAssertEqual(glass.drawables.count, 2)
        try await waitUntil("those before it are done") { gpu.running == 0 }
        gpu.failNext()
        renderer.videoPictureDidArrive(try makeVideoPicture(96, 54, y: 90, timeStamp: 9), source: feed.source)
        try await turn()
        XCTAssertEqual(glass.drawables.count, 3)
        try await waitUntil("the failure is known") { renderer.video.hasWork }
        XCTAssertFalse(renderer.consumerWillIdle(), "the link runs on for it")
        try await turn()
        XCTAssertEqual(glass.drawables.count, 4, "drawn again")
        for _ in 0..<3 { try await turn() }
        XCTAssertEqual(glass.drawables.count, 4, "once")
        XCTAssertEqual(telemetry.totals().video.dropped, 0)
        XCTAssertEqual(telemetry.totals().video.shown, 3)
    }

    // MARK: Colours

    private func server(_ kind: VNCHostKind) -> Server {
        var server = Server(name: "Desk", host: "127.0.0.1", username: "someone")
        server.vncHostKind = kind
        return server
    }

    /// One place says which colours a session's numbers mean: a Mac client's
    /// are Display P3 like its video, plain VNC's are sRGB.
    func testWhichSessionHasWhichColours() {
        let mac = VNCMacBackendChoice.makePlusARD(for: server(.mac))
        let other = VNCBackendFactory.makeBackend(for: server(.mac))
        XCTAssertEqual(VNCMacBackendChoice.surfaceColourSpace(of: mac).name, CGColorSpace.displayP3)
        XCTAssertEqual(VNCMacBackendChoice.surfaceColourSpace(of: other).name, CGColorSpace.sRGB)
        XCTAssertEqual(canvas.videoView.metalLayer.colorspace?.name, CGColorSpace.displayP3)
    }

    /// The same numbers as a surface, as video, as stills of both and in the
    /// pop-out: the same colours in a Mac client's session, in front and in
    /// the background, so nothing jumps at a turn. A plain session's surface
    /// stays sRGB.
    func testNothingChangesItsColourAtATurn() async throws {
        let red = VideoTexel(y: 54, cb: 99, cr: 255)
        for space in [CGColorSpace.displayP3, CGColorSpace.sRGB] {
            for inFront in [true, false] {
                let label = "\(space), \(inFront ? "in front" : "in the background")"
                renderer.surfaceColourSpace = try XCTUnwrap(CGColorSpace(name: space))
                renderer.setSnapshotsWanted(true)
                renderer.attach(source: feed.source)
                renderer.framebufferDidChange(feed.surface, source: feed.source)
                renderer.setGPUAllowed(inFront)
                feed.write(feed.full) { _, _ in (0, 0, 254) }
                feed.endUpdate()
                let surface = try XCTUnwrap(renderer.snapshotNow())
                XCTAssertEqual(surface.colorSpace?.name, space, label)
                renderer.setGPUAllowed(true)
                try await turn()
                XCTAssertEqual(canvas.metalView.metalLayer.colorspace?.name, space, label)

                renderer.setGPUAllowed(inFront)
                renderer.videoPictureDidArrive(
                    try makeVideoPicture(width: 1920, strips: [1080]) { _, _ in red }, source: feed.source)
                let video = try XCTUnwrap(renderer.snapshotNow())
                XCTAssertEqual(video.colorSpace?.name, CGColorSpace.displayP3, label)
                if space == CGColorSpace.displayP3 {
                    let one = rgba(of: surface, x: 20, y: 20), other = rgba(of: video, x: 20, y: 20)
                    for channel in 0..<3 {
                        XCTAssertEqual(Int(one[channel]), Int(other[channel]), accuracy: 1, "\(label): \(one), \(other)")
                    }
                }
                renderer.setGPUAllowed(true)
                try await turn()
                renderer.videoDidEnd(source: feed.source)
                renderer.framebufferDidChange(feed.surface, source: feed.source)
                feed.write(feed.full) { _, _ in (0, 0, 254) }
                feed.endUpdate()
                try await turn()
                XCTAssertEqual(canvas.metalView.metalLayer.colorspace?.name, space, label)
            }
        }
    }

    /// The session tells the renderer when it builds a connection. What a
    /// connection before it left on the screen keeps its own colours until
    /// the new one has a picture.
    func testAConnectionsColoursComeWithItsFirstPicture() async throws {
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
        try await turn()
        XCTAssertEqual(canvas.metalView.metalLayer.colorspace?.name, CGColorSpace.sRGB)
        renderer.detach(source: feed.source)
        renderer.surfaceColourSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        renderer.requestRedisplay()
        try await turn()
        XCTAssertEqual(canvas.metalView.metalLayer.colorspace?.name, CGColorSpace.sRGB, "still the old one's picture")
        XCTAssertEqual(renderer.snapshotNow()?.colorSpace?.name, CGColorSpace.sRGB)
        let next = try PlainSurfaceFeed(renderer: renderer, width: 1920, height: 1080)
        next.write(next.full, pattern: rendererTestPattern(seed: 2))
        next.endUpdate()
        try await turn()
        XCTAssertEqual(canvas.metalView.metalLayer.colorspace?.name, CGColorSpace.displayP3)
    }

    func testTheSessionSaysWhoseColoursTheyAre() {
        for (backend, wanted) in [(VNCMacBackendChoice.makePlusARD(for: server(.mac)), CGColorSpace.displayP3),
                                  (VNCBackendFactory.makeBackend(for: server(.vnc)), CGColorSpace.sRGB)] {
            // Port 1 of this device: nobody listens there.
            var here = server(.mac)
            here.port = 1
            let session = VNCMonitorSession(server: here, passwords: PasswordStore(secrets: InMemorySecretStore()),
                                            makeConnection: { _ in backend }, framebufferRenderer: renderer)
            session.connect()
            XCTAssertEqual(renderer.surfaceColourSpace.name, wanted)
            session.suspend()
        }
    }
}
#endif
