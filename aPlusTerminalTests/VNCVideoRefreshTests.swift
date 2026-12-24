#if MESHYY
import QuartzCore
import RemoteCore
import UIKit
import XCTest
@testable import aPlusTerminal

/// Video, the canvas and the glass, refresh by refresh: however often the
/// canvas moves in one turn of the main thread, one drawing goes out for it
/// and for the last place, no edge is left bare, nobody waits for a drawable,
/// and every picture is counted for what became of it.
@MainActor
final class VNCVideoRefreshTests: XCTestCase {
    private static let refresh = 1.0 / 60
    private let screen = CGSize(width: 1920, height: 1080)
    private let clock = RendererTestClock()
    private let telemetry = VNCFrameTelemetry()
    private var feed: PlainSurfaceFeed!
    private var glass: TestGlass!
    private var canvas: VNCCanvasScrollView!
    private var pictures: UInt32 = 0
    private var renderer: VNCFramebufferRenderer { feed.renderer }
    private var counts: VNCFrameTelemetry.VideoCounts { telemetry.totals().video }

    override func setUp() async throws {
        guard let device = VNCMetalContext.shared?.device else { throw XCTSkip("no Metal device here") }
        let gpu = TestCommandQueue(try XCTUnwrap(device.makeCommandQueue()))
        let metal = VNCMetalContext(device: device, commandQueue: gpu.queue)
        let renderer = VNCFramebufferRenderer(metal: metal, clock: { [clock] in clock.now }, scheduleAfter: { _, _ in })
        renderer.frameTelemetry = telemetry
        feed = try PlainSurfaceFeed(renderer: renderer, width: 1920, height: 1080)
        canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 900))
        canvas.layoutIfNeeded()
        canvas.attach(renderer: renderer)
        point(at: CGPoint(x: 960, y: 540))
        glass = TestGlass(device: metal.device)
        glass.takeOver(canvas.videoView.metalLayer)
    }

    /// The pointer goes there, moved from the trackpad: zoomed in, the canvas
    /// follows it.
    private func point(at place: CGPoint) {
        canvas.display(size: screen, cursor: .init(shape: nil, hotspot: .zero, position: place, movedByTrackpad: true),
                       controlEnabled: true)
    }

    private func sendPicture() throws {
        pictures += 1
        renderer.videoPictureDidArrive(
            try makeVideoPicture(96, 54, y: 80, timeStamp: pictures, arrivalTime: clock.now), source: feed.source)
    }

    /// The glass of the plain picture, on which a drawable comes two
    /// refreshes after it was handed over, as on an iPhone.
    private func makePlainGlass() throws -> TestGlass {
        let device = try XCTUnwrap(renderer.metal).device
        let plain = TestGlass(device: device, takes: 2 * Self.refresh - 0.002, clock: clock)
        plain.takeOver(canvas.metalView.metalLayer)
        return plain
    }

    /// The tick of a refresh that begins a moment later.
    private func tick(_ glass: TestGlass) {
        clock.now += Self.refresh
        glass.refreshIsComing(at: clock.now)
        canvas.presentFrame(at: clock.now, target: clock.now + Self.refresh)
        canvas.layoutIfNeeded()
    }

    /// One whole update of the plain picture.
    private func updateSurface(_ number: Int) {
        feed.write(VNCPixelRect(x: 0, y: 0, width: 8, height: 8), pattern: rendererTestPattern(seed: number))
        feed.endUpdate()
    }

    private func handedOver() async throws {
        try await glass.handedOver()
        XCTAssertFalse(glass.drawables.contains { $0.presentations.isEmpty }, "every drawable that is taken is presented")
    }

    /// One turn of the main thread at a refresh: the glass moves on, the link
    /// ticks, `during` happens, and the layout pass ends the turn.
    private func turn(glassLate: Bool = false, _ during: () throws -> Void = {}) async throws {
        try await handedOver()
        clock.now += Self.refresh
        if !glassLate { glass.refresh(at: clock.now) }
        canvas.presentFrame(at: clock.now, target: clock.now + Self.refresh)
        try during()
        canvas.layoutIfNeeded()
    }

    /// Where video belongs with the canvas as it is now, by drawing nothing:
    /// the surface's rule.
    private func checkPlace(_ label: String, within pixels: CGFloat = 0.6, line: UInt = #line) throws {
        let shown = try XCTUnwrap(canvas.videoShownAt, line: line)
        let glassScale = max(1, canvas.traitCollection.displayScale)
        let fitted = VNCPointMapping.fittedRect(content: screen, in: canvas.imageView.bounds.size)
        let right = canvas.imageView.convert(fitted, to: canvas)
        let layer = canvas.videoView.convert(canvas.videoView.bounds, to: canvas)
        let perPixel = layer.width / CGFloat(shown.placement.paneWidth)
        let left = layer.minX + shown.placement.picture.minX * perPixel
        let width = shown.placement.picture.width * perPixel
        XCTAssertEqual(left, right.minX, accuracy: pixels / glassScale, label, line: line)
        XCTAssertEqual(width, right.width, accuracy: 1.1 / glassScale, label, line: line)
        XCTAssertEqual(layer.minY + shown.placement.picture.minY * perPixel, right.minY, accuracy: pixels / glassScale,
                       label, line: line)
    }

    /// How far the layer falls short of what the canvas shows of the picture,
    /// at the worst of its sides.
    private var bareEdge: CGFloat {
        let fitted = VNCPointMapping.fittedRect(content: screen, in: canvas.imageView.bounds.size)
        let seen = canvas.imageView.convert(fitted, to: canvas).intersection(canvas.bounds)
        let layer = canvas.videoView.convert(canvas.videoView.bounds, to: canvas)
        return max(0, layer.minX - seen.minX, seen.maxX - layer.maxX, layer.minY - seen.minY, seen.maxY - layer.maxY)
    }

    /// The last drawing is for the canvas as it is, and it is what the glass
    /// shows.
    private func checkGlass(_ label: String, line: UInt = #line) throws {
        try checkPlace(label, line: line)
        XCTAssertEqual(glass.onGlass?.number, glass.drawables.last?.number, "\(label): the last drawing is on top", line: line)
        let shown = try XCTUnwrap(canvas.videoShownAt)
        XCTAssertEqual(glass.onGlass?.texture.width, shown.placement.paneWidth, label, line: line)
        XCTAssertEqual(canvas.convert(canvas.videoView.bounds, from: canvas.videoView).minX, canvas.contentOffset.x
                       + (canvas.zoomScale > 1 ? 0 : canvas.videoView.frame.minX), accuracy: 0.6, "\(label): where it was drawn for",
                       line: line)
    }

    // MARK: One drawing for each turn

    /// Zoomed in, the pointer moves the canvas in every refresh, after the
    /// tick, while pictures come at 60: one drawing and one drawable each
    /// time, for the last place, and every picture is shown.
    func testTheTickAndThePointerDrawOnce() async throws {
        try sendPicture()
        try await turn()
        canvas.setZoomScale(3, animated: false)
        canvas.layoutIfNeeded()
        try await turn()
        let before = glass.drawables.count
        for index in 0..<60 {
            try sendPicture()
            try await turn { point(at: CGPoint(x: 700 + index * 8, y: 540)) }
            XCTAssertEqual(glass.drawables.count, before + index + 1, "refresh \(index)")
            try checkPlace("refresh \(index)")
        }
        try await turn()
        try checkGlass("at the end")
        try await turn()
        XCTAssertEqual(glass.waits, 0)
        XCTAssertEqual(counts, .init(decoded: 61, shown: 61, dropped: 0, doubled: 1), "one refresh had no new picture")
    }

    /// Zoomed in, with the link at half the rate at which the canvas moves,
    /// as in Low Power Mode: what moves between two ticks is drawn then, and
    /// no edge of the picture is ever bare.
    func testNoEdgeIsBareWhenTheCanvasMovesBetweenTwoTicks() async throws {
        try sendPicture()
        try await turn()
        canvas.setZoomScale(3, animated: false)
        canvas.layoutIfNeeded()
        try await turn()
        func move() { canvas.contentOffset.x += 8 }
        for index in 0..<30 {
            try sendPicture()
            try await turn { move() }
            XCTAssertEqual(bareEdge, 0, accuracy: 0.5, "with a tick, \(index)")
            try await handedOver()
            clock.now += Self.refresh
            glass.refresh(at: clock.now)
            move()
            canvas.layoutIfNeeded()
            XCTAssertEqual(bareEdge, 0, accuracy: 0.5, "without a tick, \(index)")
            try checkPlace("without a tick, \(index)")
        }
        try await turn()
        try checkGlass("at the end")
        try await turn()
        XCTAssertEqual(glass.waits, 0)
        XCTAssertEqual(counts.dropped, 0, "every picture was shown")
        XCTAssertEqual(counts.shown, counts.decoded)
    }

    /// The canvas moves again and again after the drawing of this refresh went
    /// out, each time in a later turn of the main thread. That is drawn while
    /// a drawable is free. Then the layer stays on its picture, and the last
    /// place is drawn at the next refresh, also when no new picture comes.
    func testMovesAfterTheDrawingAreDrawnWhileADrawableIsFree() async throws {
        try sendPicture()
        try await turn()
        canvas.setZoomScale(3, animated: false)
        canvas.layoutIfNeeded()
        try await turn()
        try sendPicture()
        try await turn()
        let drawn = glass.drawables.count
        for step in 1...3 {
            canvas.contentOffset.x += 20
            canvas.layoutIfNeeded()
            // Then one is on the glass and two are on their way.
            XCTAssertEqual(glass.drawables.count, drawn + 1, "move \(step)")
            try checkPlace("on its picture, move \(step)")
        }
        try await turn()
        XCTAssertEqual(glass.drawables.count, drawn + 2)
        try await turn()
        try checkGlass("the last place")
        XCTAssertEqual(glass.drawables.count, drawn + 2, "and once")
        XCTAssertEqual(counts, .init(decoded: 2, shown: 2, dropped: 0, doubled: 1), "one refresh had no new picture")
        XCTAssertEqual(glass.waits, 0)
    }

    /// The canvas changes its shape when no drawable is free, and when video
    /// is over and the surface not drawn yet: the layer goes with its picture,
    /// which is drawn sharp at the next refresh, or never again.
    func testTheLayerGoesWithItsPictureUntilThatIsDrawnAgain() async throws {
        for _ in 0..<3 {
            try sendPicture()
            try await turn(glassLate: true)
        }
        XCTAssertEqual(glass.drawables.count, 3)
        for size in [CGSize(width: 400, height: 600), CGSize(width: 700, height: 390)] {
            canvas.frame.size = size
            canvas.layoutIfNeeded()
            XCTAssertEqual(glass.drawables.count, 3)
            // Drawn on whole pixels, and enlarged with what that is off by.
            try checkPlace("\(size)", within: 1)
        }
        try await turn()
        try await turn()
        XCTAssertEqual(glass.drawables.count, 4)
        try checkPlace("drawn again")

        renderer.videoDidEnd(source: feed.source)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
        XCTAssertFalse(renderer.showsVideo)
        canvas.frame.size = CGSize(width: 400, height: 900)
        canvas.layoutIfNeeded()
        XCTAssertEqual(glass.drawables.count, 4)
        try checkPlace("the surface is not drawn yet", within: 1)
    }

    /// The keyboard comes and goes over a dozen refreshes, and the canvas
    /// bounces, fitted and zoomed in, there in several turns between two
    /// ticks: no turn draws twice, nobody waits, and no picture is lost.
    func testTheKeyboardAndABounceDrawOnceForEachTurn() async throws {
        for zoom in [1, 3] as [CGFloat] {
            try sendPicture()
            try await turn()
            canvas.setZoomScale(zoom, animated: false)
            canvas.layoutIfNeeded()
            try await turn()
            let before = glass.drawables.count, ticks = 24
            for index in 0..<ticks {
                try sendPicture()
                try await turn {
                    let up = index < ticks / 2 ? index : ticks - index
                    canvas.frame.size.height = 900 - CGFloat(up) * 25
                    if zoom > 1 {
                        for step in 0..<3 {
                            canvas.contentOffset = CGPoint(x: 300 + index * 2 + step, y: 850 - step)
                            canvas.layoutIfNeeded()
                        }
                    }
                }
                XCTAssertLessThanOrEqual(glass.drawables.count, before + (index + 1) * (zoom > 1 ? 3 : 1),
                                         "zoom \(zoom), refresh \(index)")
                try checkPlace("zoom \(zoom), refresh \(index)")
            }
            try await turn()
            try await turn()
            try checkGlass("zoom \(zoom)")
            canvas.setZoomScale(1, animated: false)
            canvas.layoutIfNeeded()
            try await turn()
            try await turn()
        }
        XCTAssertEqual(glass.waits, 0)
        XCTAssertEqual(counts.dropped, 0, "every picture was shown")
        XCTAssertEqual(counts.shown, counts.decoded)
    }

    /// While a finger moves the canvas, as at any other time, the tick itself
    /// draws nothing: where the picture belongs is known when the turn ends.
    func testTheDrawingWaitsForTheEndOfTheTurn() async throws {
        try sendPicture()
        try await turn()
        try sendPicture()
        let before = glass.drawables.count
        try await handedOver()
        clock.now += Self.refresh
        glass.refresh(at: clock.now)
        canvas.presentFrame(at: clock.now, target: clock.now + Self.refresh)
        XCTAssertEqual(glass.drawables.count, before, "not in the tick")
        canvas.layoutIfNeeded()
        XCTAssertEqual(glass.drawables.count, before + 1, "in the layout pass that ends its turn")
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        XCTAssertEqual(glass.drawables.count, before + 1, "once")
    }

    // MARK: Drawables that are really in use

    /// As on an iPhone, where a drawing takes two refreshes to the glass: at
    /// the tick all three drawables are in use, two on their way and one on
    /// the glass. Nobody waits. The drawing goes out in the same refresh, as
    /// soon as one comes back, and no picture is lost.
    func testALateDrawableIsNotWaitedForAndCostsNoPicture() async throws {
        for _ in 0..<3 {
            try sendPicture()
            try await turn()
        }
        for index in 0..<30 {
            try sendPicture()
            // From here on the glass is a refresh behind, and says so just
            // after the tick.
            let before = glass.drawables.count
            try await turn(glassLate: true)
            if index > 0 {
                XCTAssertEqual(glass.drawables.count, before, "none is free, refresh \(index)")
                glass.refresh(at: clock.now - Self.refresh)
                // No layout pass from here: UIKit's own would come with the
                // next refresh, and a third of the pictures would be lost.
                for _ in 0..<100 where glass.drawables.count == before {
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            }
            XCTAssertEqual(glass.drawables.count, before + 1, "drawn in its own refresh, \(index)")
        }
        // It catches up, one refresh after the other.
        glass.refresh(at: clock.now)
        try await turn()
        try await turn()
        try await turn()
        XCTAssertEqual(glass.waits, 0)
        XCTAssertEqual(counts, .init(decoded: 33, shown: 33, dropped: 0, doubled: 0))
    }

    /// The picture of every other monitor, on the same iPhone: an update at
    /// every refresh is drawn at every refresh. Two drawables were too few:
    /// one is on the glass and the other two refreshes away from it.
    func testAPlainPictureIsDrawnAtEveryRefreshToo() async throws {
        let plain = try makePlainGlass()
        for index in 1...30 {
            updateSurface(index)
            tick(plain)
            try await plain.handedOver()
            plain.refresh(at: clock.now)
            XCTAssertEqual(plain.drawables.count, index, "refresh \(index)")
        }
        XCTAssertEqual(plain.waits, 0, "never for longer than until the refresh begins")
    }

    /// The glass says nothing at all (it is off, or the app is on its way
    /// out): the drawings stop at what the layer has, no wait, and go on when
    /// it moves again.
    func testNoMoreDrawingsThanTheLayerHasDrawables() async throws {
        for _ in 0..<8 {
            try sendPicture()
            try await turn(glassLate: true)
            canvas.setZoomScale(canvas.zoomScale + 0.1, animated: false)
            canvas.layoutIfNeeded()
        }
        XCTAssertLessThanOrEqual(glass.drawables.count, 3)
        XCTAssertEqual(glass.waits, 0)
        let before = glass.drawables.count
        for _ in 0..<4 { try await turn() }
        XCTAssertGreaterThan(glass.drawables.count, before)
        XCTAssertEqual(glass.waits, 0)
    }

    /// The account itself: on its way, on the glass, skipped, given back, and
    /// never heard of again.
    func testWhichDrawablesAreInUse() {
        let drawables = VNCVideoDrawables()
        let returned = VNCDebugCounter()
        drawables.setReturnHandler { returned.increment() }
        XCTAssertEqual((0..<4).map { _ in drawables.take(at: 0) }, [1, 2, 3, nil])
        XCTAssertFalse(drawables.wasPresented(1, time: 0.01, at: 0.01))
        XCTAssertEqual(returned.value, 1, "somebody waits for one")
        XCTAssertNil(drawables.take(at: 0.01), "it is on the glass now")
        XCTAssertFalse(drawables.wasPresented(2, time: 0.02, at: 0.02))
        XCTAssertEqual(drawables.take(at: 0.02), 4, "and is free when another has its place")
        XCTAssertFalse(drawables.wasPresented(3, time: 0, at: 0.03))
        XCTAssertEqual(returned.value, 2, "nobody waited")
        XCTAssertNil(drawables.take(at: 0.031), "a skipped one is free at the next refresh")
        XCTAssertEqual(drawables.take(at: 0.045), 5)
        XCTAssertNil(drawables.take(at: 0.045))
        drawables.giveBack(4)
        XCTAssertEqual(drawables.take(at: 0.045), 6)
        XCTAssertFalse(drawables.wasPresented(6, time: 0.05, at: 0.05))
        XCTAssertTrue(drawables.wasPresented(5, time: 0.051, at: 0.051), "the older one is on top")
        XCTAssertEqual([drawables.take(at: 0.06), drawables.take(at: 0.06), drawables.take(at: 0.9)], [7, 8, nil])
        XCTAssertEqual(drawables.take(at: 1.1), 9, "the glass has said nothing for a second")
    }

    // MARK: What became of a picture

    /// The same picture drawn twice, and the glass shows only the second
    /// drawing: it was shown.
    func testAPictureShownByItsSecondDrawingIsNotDropped() async throws {
        try sendPicture()
        try await turn(glassLate: true)
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        try await turn(glassLate: true)
        XCTAssertEqual(glass.drawables.count, 2, "drawn again for the new place")
        try await turn()
        XCTAssertEqual(glass.onGlass?.number, 1)
        try sendPicture()
        try await turn()
        try await turn()
        XCTAssertEqual(counts, .init(decoded: 2, shown: 2, dropped: 0, doubled: 2), "two refreshes had no new picture")
    }

    /// Two drawings on the way when the glass moves on: the first is skipped
    /// (its presented time is 0), and that picture was not shown.
    func testASkippedPictureIsDroppedAndNotShown() async throws {
        for _ in 0..<2 {
            try sendPicture()
            try await turn(glassLate: true)
        }
        XCTAssertEqual(glass.drawables.count, 2)
        try await turn()
        XCTAssertEqual(counts, .init(decoded: 2, shown: 1, dropped: 1, doubled: 0))
        XCTAssertEqual(glass.drawables.first?.presentedTime, 0)
    }

    /// The drawing for the old place comes on the glass after the one for the
    /// new place, and the picture stands still: it is drawn once more.
    func testAnOlderDrawingOnTopOfANewerOneIsCorrected() async throws {
        try sendPicture()
        try await turn(glassLate: true)
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        try await turn(glassLate: true)
        try await handedOver()
        clock.now += Self.refresh
        glass.refresh(at: clock.now, reversed: true)
        XCTAssertEqual(glass.onGlass?.number, 0, "the old place is on the glass")
        try await turn()
        try await turn()
        try checkGlass("corrected")
        XCTAssertEqual(glass.drawables.count, 3)
        for _ in 0..<3 { try await turn() }
        XCTAssertEqual(glass.drawables.count, 3, "once")
    }

    // MARK: Going out

    /// A steady picture is asked to come on the glass at its refresh and not
    /// at an earlier one, which a 120 Hz screen has.
    func testASteadyDrawingIsMeantForItsRefresh() async throws {
        try sendPicture()
        try await turn()
        try sendPicture()
        try await turn()
        try await handedOver()
        XCTAssertEqual(glass.drawables.count, 2)
        let asked = try XCTUnwrap(glass.drawables[1].presentations.first ?? nil, "a time was asked for")
        let target = clock.now + Self.refresh
        XCTAssertLessThan(asked, target)
        XCTAssertGreaterThan(asked, target - Self.refresh / 2, "not at the refresh before, of a 120 Hz screen")
    }

    /// In both turns the first drawable goes out with the transaction that
    /// changes the layers, and it does go out.
    func testTheFirstDrawableOfEitherTurnIsPresented() async throws {
        let surface = TestGlass(device: try XCTUnwrap(renderer.metal).device, maximum: 2)
        surface.takeOver(canvas.metalView.metalLayer)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        for round in 0..<2 {
            glass.takeOver(canvas.videoView.metalLayer)
            let before = glass.drawables.count, surfacesBefore = surface.drawables.count
            try sendPicture()
            try await turn()
            XCTAssertEqual(glass.drawables.count, before + 1)
            XCTAssertEqual(glass.drawables.last?.presentations, [nil], "to video, round \(round)")

            renderer.videoDidEnd(source: feed.source)
            feed.write(feed.full, pattern: rendererTestPattern(seed: round))
            feed.endUpdate()
            try await turn()
            XCTAssertEqual(surface.drawables.count, surfacesBefore + 1)
            XCTAssertEqual(surface.drawables.last?.presentations, [nil], "to the surface, round \(round)")
            surface.refresh(at: clock.now)
        }
    }
}
#endif
