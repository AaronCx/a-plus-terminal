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

    /// An iPhone's glass, as measured: it changes a little after the tick,
    /// and what was drawn for a tick comes on it two refreshes later, unless
    /// it was very late. A drawing that goes out with a transaction after the
    /// tick's turn, the second in its refresh, takes a refresh more.
    private func makePhoneGlass(for layer: CAMetalLayer) throws -> TestGlass {
        let device = try XCTUnwrap(renderer.metal).device, start = clock.now
        let glass = TestGlass(device: device, clock: clock) { now, inSecondTransaction in
            let refreshes = (now - start) / Self.refresh, late = (refreshes - refreshes.rounded(.down)) * Self.refresh
            let takes = late < 0.013 && !inSecondTransaction ? 2.0 : 3.0
            // Half a moment early: sums of refreshes are not exact.
            return start + (refreshes.rounded(.down) + takes) * Self.refresh + Self.glassAfterTick / 2
        }
        glass.takeOver(layer)
        phoneTick = start
        return glass
    }

    private nonisolated static let glassAfterTick = 0.0009
    /// When the last tick was due.
    private var phoneTick = 0.0

    /// One refresh of an iPhone. The main thread is `late`; `moves`: between
    /// this tick and the next the canvas moves as well.
    private func phoneRefresh(_ glass: TestGlass, late: TimeInterval = 0.0002, moves: Bool = false) async throws {
        phoneTick += Self.refresh
        clock.now = max(clock.now, phoneTick + min(late, Self.glassAfterTick / 2))
        if late > Self.glassAfterTick {
            glass.refresh(at: phoneTick + Self.glassAfterTick)
            await Task.yield()
            clock.now = phoneTick + late
        } else {
            glass.refreshIsComing(at: phoneTick + Self.glassAfterTick)
        }
        glass.ticksTurn(true)
        canvas.presentFrame(at: phoneTick, target: phoneTick + Self.refresh)
        canvas.layoutIfNeeded()
        glass.ticksTurn(false)
        try await glass.handedOver()
        glass.refresh(at: phoneTick + Self.glassAfterTick)
        clock.now = max(clock.now, phoneTick + 0.0017)
        // What the drawables that came back bring runs here.
        for _ in 0..<3 { try await Task.sleep(nanoseconds: 500_000) }
        try await glass.handedOver()
        if moves {
            clock.now = max(clock.now, phoneTick + Self.refresh / 2)
            canvas.contentOffset.x += 2
            canvas.layoutIfNeeded()
            try await glass.handedOver()
        }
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
    private func turn(glassLate: Bool = false, slowLink: Bool = false, _ during: () throws -> Void = {}) async throws {
        try await handedOver()
        clock.now += Self.refresh
        if !glassLate { glass.refresh(at: clock.now) }
        canvas.presentFrame(at: clock.now, target: clock.now + (slowLink ? 2 : 1) * Self.refresh)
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
            XCTAssertEqual(bareEdge, 0, accuracy: 0.5, "refresh \(index)")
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
            try await turn(slowLink: true) { move() }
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
    /// out, each time in a later turn of the main thread. The layer stays on
    /// its picture, and the last place is drawn at the next refresh, also when
    /// no new picture comes. A canvas of another size, as after a turn of the
    /// phone, is drawn at once: its sides would be bare.
    func testMovesAfterTheDrawingWaitForTheNextTick() async throws {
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
            XCTAssertEqual(glass.drawables.count, drawn, "move \(step)")
            try checkPlace("on its picture, move \(step)")
        }
        try await turn()
        XCTAssertEqual(glass.drawables.count, drawn + 1)
        try await turn()
        try checkGlass("the last place")
        XCTAssertEqual(glass.drawables.count, drawn + 1, "and once")
        XCTAssertEqual(counts, .init(decoded: 2, shown: 2, dropped: 0, doubled: 1), "one refresh had no new picture")
        canvas.frame.size = CGSize(width: 900, height: 400)
        canvas.layoutIfNeeded()
        XCTAssertEqual(glass.drawables.count, drawn + 2, "another size")
        XCTAssertEqual(bareEdge, 0, accuracy: 0.5)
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
                XCTAssertLessThanOrEqual(glass.drawables.count, before + index + 1, "zoom \(zoom), refresh \(index)")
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

    /// The same iPhone, and the canvas moves: such a drawing goes out with the
    /// transaction that moves the layer. Made after the tick's turn, when a
    /// drawable has come back, that is the second in its refresh, and comes on
    /// the glass a refresh later. So the tick itself draws when the next
    /// drawable is about to come on the glass, and nobody waits for longer
    /// than that. Also not when the main thread is busy at some of the ticks.
    func testAMovingCanvasIsDrawnByTheTickItself() async throws {
        let phone = try makePhoneGlass(for: canvas.videoView.metalLayer)
        for index in 1...70 {
            try sendPicture()
            if index == 5 { canvas.setZoomScale(3, animated: false) }
            if index > 5 { canvas.contentOffset.x += 5 }
            try await phoneRefresh(phone, late: index > 40 && index % 3 > 0 ? 0.005 : 0.0002, moves: index > 10)
            XCTAssertEqual(phone.drawables.count, index, "one drawing, refresh \(index)")
        }
        XCTAssertEqual(phone.waits, 0, "never for longer than until the glass changes")
        XCTAssertEqual(counts.dropped, 0)
        XCTAssertEqual(counts.doubled, 0)
    }

    /// Whatever throws a moving canvas off its beat, a finger that starts to
    /// move it between two ticks or a main thread that is late: nobody waits
    /// for the glass, and a few refreshes later every tick draws again.
    func testAMovingCanvasFindsBackToEveryRefresh() async throws {
        let phone = try makePhoneGlass(for: canvas.videoView.metalLayer)
        var index = 0
        func refreshes(_ count: Int, pictureEvery step: Int = 1, late: TimeInterval = 0.0002, moves: Bool = true) async throws {
            for _ in 0..<count {
                index += 1
                if index.isMultiple(of: step) { try sendPicture() }
                if moves { canvas.contentOffset.x += 2 }
                try await phoneRefresh(phone, late: late, moves: moves)
            }
        }
        func checkEveryTickDraws(_ label: String, line: UInt = #line) async throws {
            try await refreshes(8)
            let before = phone.drawables.count
            try await refreshes(20)
            XCTAssertEqual(phone.drawables.count, before + 20, label, line: line)
            XCTAssertEqual(phone.waits, 0, label, line: line)
        }
        try await refreshes(4, moves: false)
        canvas.setZoomScale(3, animated: false)
        try await refreshes(12, pictureEvery: 2, moves: false)
        canvas.contentOffset.x += 5
        canvas.layoutIfNeeded()
        try await checkEveryTickDraws("a finger starts to move it over video at 30")
        for late in [0.005, 0.0125, 0.015] {
            try await refreshes(1, late: late)
            try await checkEveryTickDraws("\(late) s late once")
        }
        // Its drawable came in time, and it was handed over too late.
        phone.nextDrawingTakes(0.015)
        try await checkEveryTickDraws("a slow drawing")
    }

    /// The glass stops while the ticks go on. The layer lets the main thread
    /// wait for a second then, and that must not happen again at once.
    func testAGlassThatStopsIsWaitedForNowAndThen() async throws {
        let phone = try makePhoneGlass(for: canvas.videoView.metalLayer)
        for _ in 0..<10 {
            try sendPicture()
            try await phoneRefresh(phone)
        }
        XCTAssertEqual(phone.waits, 0)
        phone.stop()
        let drawn = phone.drawables.count, stoppedAt = clock.now
        while clock.now < stoppedAt + 8 {
            try sendPicture()
            phoneTick = max(phoneTick, clock.now - Self.refresh)
            try await phoneRefresh(phone)
        }
        // Each takes a second, and is followed by one without.
        XCTAssertLessThanOrEqual(phone.waits, 4)
        XCTAssertLessThanOrEqual(phone.drawables.count, drawn + 1)
    }

    /// The picture of every other monitor, on the same iPhone: an update at
    /// every refresh is drawn at every refresh. Two drawables were too few:
    /// one is on the glass and the other two refreshes away from it.
    func testAPlainPictureIsDrawnAtEveryRefreshToo() async throws {
        let plain = try makePhoneGlass(for: canvas.metalView.metalLayer)
        for index in 1...30 {
            updateSurface(index)
            try await phoneRefresh(plain)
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

    /// The one on the glass counts as free when the next is about to take its
    /// place, as far as the last ones tell: for a drawing of a refresh, and
    /// not when the glass is late or says nothing.
    func testTheOneOnTheGlassIsFreeWhenTheNextIsDue() {
        let refresh = Self.refresh, way = 2 * refresh + 0.001
        let drawables = VNCVideoDrawables()
        XCTAssertEqual(drawables.take(at: 0, for: 0), 1)
        XCTAssertEqual(drawables.take(at: refresh, for: refresh), 2)
        XCTAssertFalse(drawables.wasPresented(1, time: way, at: way))
        XCTAssertEqual(drawables.take(at: way + 0.001, for: 2 * refresh), 3, "one was left")
        XCTAssertNil(drawables.take(at: 2.5 * refresh, for: 2 * refresh), "the next one is not due yet")
        XCTAssertNil(drawables.take(at: 3 * refresh), "between two refreshes nobody waits")
        XCTAssertEqual(drawables.take(at: 3 * refresh, for: 3 * refresh), 4, "the second is due")
        XCTAssertNil(drawables.take(at: 3 * refresh, for: 3 * refresh), "three are on their way")
        XCTAssertFalse(drawables.wasPresented(2, time: refresh + way, at: refresh + way))
        XCTAssertNil(drawables.take(at: 4 * refresh + 0.008, for: 4 * refresh), "the third is late: who knows for how long")
        // A glass that takes a refresh longer: the next is due by its time.
        XCTAssertFalse(drawables.wasPresented(3, time: 5 * refresh, at: 5 * refresh))
        XCTAssertEqual(drawables.take(at: 5 * refresh, for: 5 * refresh), 5, "one was left")
        XCTAssertNil(drawables.take(at: 5 * refresh, for: 5 * refresh), "the fourth comes with the refresh after this one")
        XCTAssertEqual(drawables.take(at: 6 * refresh, for: 6 * refresh), 6)
    }

    /// Nobody knows when a drawing that was made late comes on the glass, and
    /// it says nothing about the others. After one wait for nothing the next
    /// refresh does not wait either.
    func testALateDrawingTellsNothing() {
        let refresh = Self.refresh, way = 2 * refresh + 0.001
        let drawables = VNCVideoDrawables()
        func take(_ index: Double, late: Double = 0) -> Int? {
            let number = drawables.take(at: index * refresh, for: index * refresh)
            if let number { drawables.wasHandedOver(number, at: index * refresh + late) }
            return number
        }
        XCTAssertEqual([take(0), take(1, late: 0.01)], [1, 2])
        XCTAssertFalse(drawables.wasPresented(1, time: way, at: way))
        XCTAssertEqual(take(2.1), 3, "one was left")
        XCTAssertNil(take(3), "the second is due only if it was on time")
        // It took a refresh longer. That is not how long the third takes.
        XCTAssertFalse(drawables.wasPresented(2, time: 4 * refresh + 0.001, at: 4 * refresh + 0.001))
        XCTAssertEqual(take(4.1), 4)
        XCTAssertFalse(drawables.wasPresented(3, time: 4.1 * refresh + 0.001, at: 4.1 * refresh + 0.001))
        XCTAssertEqual([take(5), take(6)], [5, 6], "one was left, and then the fourth is due")
        for start in [6 * refresh, 6 * refresh + 2.1] {
            let end = start + 1
            drawables.wasRefused(6, askedAt: start, at: end)
            XCTAssertNil(drawables.take(at: end, for: end), "not again at once")
            XCTAssertNil(drawables.take(at: end + 0.9, for: end + 0.9), "nor for a second")
            XCTAssertNotNil(drawables.take(at: end + 1.1, for: end + 1.1))
        }
        drawables.wasRefused(8, askedAt: 10, at: 11)
        XCTAssertFalse(drawables.wasPresented(8, time: 11.1, at: 11.1))
        XCTAssertNotNil(drawables.take(at: 11.1), "the glass is back")
        drawables.wasRefused(9, askedAt: 20, at: 20.001)
        XCTAssertNotNil(drawables.take(at: 20.002), "the layer had none, but nobody waited")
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
