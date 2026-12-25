#if MESHYY
import QuartzCore
import RemoteCore
import UIKit
import XCTest
@testable import aPlusTerminal

/// Video in the Monitor's canvas: at the surface's place at every zoom and
/// in every shape of the canvas, drawn once for each pixel of the glass.
@MainActor
final class VNCVideoCanvasTests: XCTestCase {
    private let screen = CGSize(width: 1920, height: 1080)
    private var feed: PlainSurfaceFeed!
    private var renderer: VNCFramebufferRenderer { feed.renderer }

    override func setUp() async throws {
        guard let metal = VNCMetalContext.shared else { throw XCTSkip("no Metal device here") }
        feed = try PlainSurfaceFeed(renderer: VNCFramebufferRenderer(metal: metal), width: 1920, height: 1080)
    }

    private func makeCanvas(_ size: CGSize = CGSize(width: 400, height: 900)) -> VNCCanvasScrollView {
        let canvas = VNCCanvasScrollView(frame: CGRect(origin: .zero, size: size))
        canvas.layoutIfNeeded()
        canvas.attach(renderer: renderer)
        canvas.display(size: screen, cursor: .init(shape: nil, hotspot: .zero, position: CGPoint(x: 1500, y: 300)),
                       controlEnabled: false)
        return canvas
    }

    /// Of other proportions than the surface, as a host may send it.
    private func sendPicture(timeStamp: UInt32 = 0) throws {
        renderer.videoPictureDidArrive(try makeVideoPicture(200, 141, y: 80, timeStamp: timeStamp), source: feed.source)
    }

    private func sendUpdate() {
        feed.write(VNCPixelRect(x: 0, y: 0, width: 8, height: 8), pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
    }

    /// The canvas's own clock for its ticks.
    private var now: CFTimeInterval = 0
    private var glasses: [ObjectIdentifier: TestGlass] = [:]
    /// One refresh: the glass takes what was drawn, the link ticks, and the
    /// layout pass ends the turn.
    private func tick(_ canvas: VNCCanvasScrollView) async throws {
        now = max(now, CACurrentMediaTime()) + 1.0 / 60
        let layer = canvas.videoView.metalLayer
        if glasses[ObjectIdentifier(layer)] == nil {
            let glass = TestGlass(device: try XCTUnwrap(renderer.metal?.device))
            glass.takeOver(layer)
            glasses[ObjectIdentifier(layer)] = glass
        }
        for glass in glasses.values {
            try await glass.handedOver()
            glass.refresh(at: now)
        }
        canvas.presentFrame(at: now)
        canvas.layoutIfNeeded()
    }

    /// Where on the canvas video shows a point of the remote screen, from
    /// what was really drawn: the layer's place and the picture's in it.
    private func shownPlace(of point: CGPoint, in canvas: VNCCanvasScrollView) throws -> CGPoint {
        let shown = try XCTUnwrap(canvas.videoShownAt)
        XCTAssertEqual(canvas.videoView.frame.minX, shown.frame.minX, accuracy: 1e-6)
        XCTAssertEqual(canvas.videoView.frame.height, shown.frame.height, accuracy: 1e-6)
        let pixel = CGPoint(x: shown.placement.picture.minX + point.x / screen.width * shown.placement.picture.width,
                            y: shown.placement.picture.minY + point.y / screen.height * shown.placement.picture.height)
        let inLayer = CGPoint(x: pixel.x / CGFloat(shown.placement.paneWidth) * canvas.videoView.bounds.width,
                              y: pixel.y / CGFloat(shown.placement.paneHeight) * canvas.videoView.bounds.height)
        return canvas.videoView.convert(inLayer, to: canvas)
    }

    /// The surface's rule, which touches and the pointer follow.
    private func rightPlace(of point: CGPoint, in canvas: VNCCanvasScrollView) -> CGPoint {
        canvas.imageView.convert(VNCPointMapping.viewPoint(from: point, content: screen,
                                                           container: canvas.imageView.bounds.size), to: canvas)
    }

    private func checkPlaces(_ canvas: VNCCanvasScrollView, _ label: String, line: UInt = #line) throws {
        let glass = max(1, canvas.traitCollection.displayScale)
        for point in [CGPoint.zero, CGPoint(x: 1500, y: 300), CGPoint(x: 960, y: 540), CGPoint(x: 1920, y: 1080)] {
            let shown = try shownPlace(of: point, in: canvas), right = rightPlace(of: point, in: canvas)
            XCTAssertEqual(shown.x, right.x, accuracy: 0.51 / glass, "\(label), \(point)", line: line)
            XCTAssertEqual(shown.y, right.y, accuracy: 0.51 / glass, "\(label), \(point)", line: line)
        }
        // Drawn with as many pixels as it covers on the glass, on whole ones,
        // and everything of the picture that can be seen is in it.
        let shown = try XCTUnwrap(canvas.videoShownAt)
        let onCanvas = canvas.imageView.convert(shown.frame, to: canvas).offsetBy(dx: -canvas.bounds.minX, dy: -canvas.bounds.minY)
        XCTAssertEqual(CGFloat(shown.placement.paneWidth), onCanvas.width * glass, accuracy: 0.01, label, line: line)
        XCTAssertEqual(CGFloat(shown.placement.paneHeight), onCanvas.height * glass, accuracy: 0.01, label, line: line)
        XCTAssertEqual(onCanvas.minX * glass, (onCanvas.minX * glass).rounded(), accuracy: 0.01, label, line: line)
        XCTAssertEqual(canvas.videoView.metalLayer.drawableSize.width, CGFloat(shown.placement.paneWidth), label, line: line)
        let picture = canvas.imageView.convert(VNCPointMapping.fittedRect(content: screen, in: canvas.imageView.bounds.size),
                                               to: canvas).offsetBy(dx: -canvas.bounds.minX, dy: -canvas.bounds.minY)
        let visible = picture.intersection(CGRect(origin: .zero, size: canvas.bounds.size))
        XCTAssertTrue(onCanvas.insetBy(dx: -0.51, dy: -0.51).contains(visible), "\(label): \(visible) in \(onCanvas)", line: line)
    }

    /// Zoomed, panned, turned, above the fold, with the keyboard up: video is
    /// where the surface would be, though its own size is another.
    func testVideoIsWhereTheSurfaceIs() async throws {
        let canvas = makeCanvas()
        sendUpdate()
        try await tick(canvas)
        try sendPicture()
        try await tick(canvas)
        try checkPlaces(canvas, "fitted")
        for zoom in [1.5, 2, 4] as [CGFloat] {
            canvas.setZoomScale(zoom, animated: false)
            try await tick(canvas)
            try checkPlaces(canvas, "zoom \(zoom)")
            for offset in [CGPoint(x: 37, y: 300), CGPoint(x: 111, y: 450)] {
                canvas.contentOffset = offset
                try await tick(canvas)
                try checkPlaces(canvas, "zoom \(zoom) at \(offset)")
            }
        }
        // The keyboard takes the lower part.
        let drawable = canvas.videoView.metalLayer.drawableSize
        canvas.frame.size.height = 520
        try await tick(canvas)
        try checkPlaces(canvas, "with the keyboard")
        XCTAssertEqual(canvas.videoView.metalLayer.drawableSize, drawable, "the keyboard costs no new drawables")
        canvas.frame.size.height = 900
        try await tick(canvas)
        try checkPlaces(canvas, "without it")

        canvas.setZoomScale(1, animated: false)
        canvas.frame.size = CGSize(width: 900, height: 400)
        try await tick(canvas)
        try checkPlaces(canvas, "turned")
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        canvas.laptopLayout = true
        canvas.frame.size = CGSize(width: 669, height: 460)
        try await tick(canvas)
        try checkPlaces(canvas, "above the fold, zoomed")
        canvas.setZoomScale(1, animated: false)
        try await tick(canvas)
        try checkPlaces(canvas, "above the fold")
    }

    /// A pinch over a picture that stands still draws it again at its new
    /// size, in the same turn, and only when something moved.
    func testAPinchDrawsAStillPictureAgain() async throws {
        let canvas = makeCanvas()
        try sendPicture()
        try await tick(canvas)
        let work = renderer.debugState.gpuWork
        try await tick(canvas)
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        XCTAssertEqual(renderer.debugState.gpuWork, work, "nothing new, nothing moved: nothing drawn")
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        XCTAssertEqual(renderer.debugState.gpuWork, work + 1)
        try await tick(canvas)
        XCTAssertEqual(renderer.debugState.gpuWork, work + 1, "once")
    }

    /// The layers change with the first drawing and not before: from the
    /// surface to video, back, and to video again nothing is hidden before
    /// its successor is drawn.
    func testTheTurnsHideNothingBeforeItsSuccessorIsDrawn() async throws {
        let canvas = makeCanvas()
        sendUpdate()
        try await tick(canvas)
        XCTAssertFalse(canvas.metalView.isHidden)
        for _ in 0..<2 {
            try sendPicture()
            XCTAssertFalse(canvas.metalView.isHidden, "until the tick")
            try await tick(canvas)
            XCTAssertTrue(canvas.metalView.isHidden)
            XCTAssertFalse(canvas.videoView.isHidden)
            XCTAssertTrue(canvas.videoView.metalLayer.presentsWithTransaction, "drawing and layers in one step")
            try sendPicture()
            try await tick(canvas)
            XCTAssertFalse(canvas.videoView.metalLayer.presentsWithTransaction, "a steady picture goes out by itself")

            renderer.videoDidEnd(source: feed.source)
            try await tick(canvas)
            XCTAssertFalse(canvas.videoView.isHidden, "the last picture stays")
            sendUpdate()
            XCTAssertFalse(canvas.videoView.isHidden, "until the tick")
            try await tick(canvas)
            XCTAssertFalse(canvas.metalView.isHidden)
            XCTAssertTrue(canvas.videoView.isHidden)
            XCTAssertTrue(canvas.metalView.metalLayer.presentsWithTransaction)
            sendUpdate()
            try await tick(canvas)
            XCTAssertFalse(canvas.metalView.metalLayer.presentsWithTransaction)
        }
    }

    /// The pointer and the trackpad stay above video.
    func testThePointerAndTheTouchesStayAbove() async throws {
        let canvas = makeCanvas()
        try sendPicture()
        try await tick(canvas)
        let views = canvas.imageView.subviews
        let video = try XCTUnwrap(views.firstIndex(of: canvas.videoView))
        XCTAssertLessThan(video, try XCTUnwrap(views.firstIndex(of: canvas.trackpadSurface)))
        XCTAssertFalse(canvas.videoView.isUserInteractionEnabled)
        let pointer = try XCTUnwrap(canvas.imageView.layer.sublayers?.first { $0.zPosition == 10 })
        XCTAssertFalse(pointer.isHidden)
        XCTAssertLessThan(canvas.videoView.layer.zPosition, pointer.zPosition)
    }

    /// The Monitor was closed and opened again over a picture that stands
    /// still.
    func testANewCanvasShowsThePictureThatIsThere() async throws {
        let first = makeCanvas()
        sendUpdate()
        try sendPicture()
        try await tick(first)
        let second = makeCanvas()
        try await tick(second)
        XCTAssertNotNil(second.videoShownAt)
        XCTAssertTrue(second.metalView.isHidden)
        try checkPlaces(second, "the new canvas")
    }

    /// The size of the remote screen comes through the session and can be a
    /// moment late. The picture waits for it.
    func testAPictureBeforeTheScreensSizeWaits() async throws {
        let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 900))
        canvas.layoutIfNeeded()
        canvas.attach(renderer: renderer)
        try sendPicture()
        try await tick(canvas)
        XCTAssertNil(canvas.videoShownAt)
        canvas.display(size: screen, cursor: .init(shape: nil, hotspot: .zero, position: nil), controlEnabled: false)
        try await tick(canvas)
        XCTAssertNotNil(canvas.videoShownAt)
    }

    /// On screen: 60 while video runs, nothing half a second after the last
    /// picture, and the next one starts it again.
    func testTheLinkRunsAtSixtyAndStopsHalfASecondAfterTheLastPicture() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        let canvas = makeCanvas()
        window.addSubview(canvas)
        // From when a picture was sent, not from when this test saw that it was
        // drawn: on a busy machine that is long after.
        var last = CACurrentMediaTime()
        try sendPicture()
        for _ in 0..<100 where canvas.videoShownAt == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotNil(canvas.videoShownAt, "the link drew it")
        XCTAssertEqual(canvas.displayLinkRange, CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))
        for round in 1...2 {
            for _ in 0..<300 where canvas.isDisplayLinkRunning { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertFalse(canvas.isDisplayLinkRunning, "round \(round)")
            XCTAssertGreaterThan(CACurrentMediaTime() - last, 0.4)
            let work = renderer.debugState.gpuWork
            last = CACurrentMediaTime()
            try sendPicture(timeStamp: UInt32(round))
            for _ in 0..<100 where renderer.debugState.gpuWork == work { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertGreaterThan(renderer.debugState.gpuWork, work, "the picture that woke it is drawn, round \(round)")
        }
        // The link stands still, so no tick will draw a move: it is drawn at
        // once.
        canvas.setZoomScale(1.5, animated: false)
        canvas.layoutIfNeeded()
        for _ in 0..<300 where canvas.isDisplayLinkRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        let still = renderer.debugState.gpuWork
        canvas.contentOffset.x += 10
        canvas.layoutIfNeeded()
        XCTAssertEqual(renderer.debugState.gpuWork, still + 1, "at once")
        XCTAssertTrue(canvas.isDisplayLinkRunning, "for the next move")
        // Over the still picture a pinch finds the GPU not to be had: the
        // link runs until it is.
        for _ in 0..<300 where canvas.isDisplayLinkRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        renderer.setGPUAllowed(false)
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        XCTAssertTrue(canvas.isDisplayLinkRunning)
        let before = renderer.debugState.gpuWork
        renderer.setGPUAllowed(true)
        for _ in 0..<100 where renderer.debugState.gpuWork == before { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertGreaterThan(renderer.debugState.gpuWork, before)
        try checkPlaces(canvas, "drawn later")

        sendUpdate()
        renderer.videoDidEnd(source: feed.source)
        sendUpdate()
        for _ in 0..<100 where !canvas.videoView.isHidden { try await Task.sleep(nanoseconds: 10_000_000) }
        for _ in 0..<20 where canvas.displayLinkRange?.minimum != 30 {
            sendUpdate()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(canvas.displayLinkRange?.minimum, 30, "as before for a surface")
        canvas.removeFromSuperview()
    }
}
#endif
