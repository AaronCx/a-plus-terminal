#if MESHYY
import CoreVideo
import Metal
import QuartzCore
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The Monitor's renderer as a backend sees it when it sends video: the turns
/// between surface and video, what a detach leaves, and the pop-out's stills.
@MainActor
final class VNCVideoSinkTests: XCTestCase {
    private let clock = RendererTestClock()
    private var scheduled: [(due: TimeInterval, work: () -> Void)] = []
    private let telemetry = VNCFrameTelemetry()

    private func makeRenderer() throws -> VNCFramebufferRenderer {
        guard let metal = VNCMetalContext.shared else { throw XCTSkip("no Metal device here") }
        let renderer = VNCFramebufferRenderer(metal: metal, clock: { [clock] in clock.now }, scheduleAfter: {
            [weak self] delay, work in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scheduled.append((self.clock.now + delay, work))
            }
        })
        renderer.frameTelemetry = telemetry
        return renderer
    }

    private func runScheduled() {
        let due = scheduled.filter { $0.due <= clock.now + 1e-9 }
        scheduled.removeAll { $0.due <= clock.now + 1e-9 }
        due.forEach { $0.work() }
    }

    private func drainMainActor() async throws {
        for _ in 0..<5 { try await Task.sleep(nanoseconds: 2_000_000) }
    }

    private var glass: TestGlass!

    private func makeView() throws -> VNCVideoLayerView {
        let device = try XCTUnwrap(VNCMetalContext.shared?.device)
        let view = VNCVideoLayerView(device: device)
        glass = TestGlass(device: device)
        glass.takeOver(view.metalLayer)
        return view
    }

    private let place = VNCVideoPlace(
        screen: CGSize(width: 40, height: 20), fitted: CGRect(x: 0, y: 0, width: 40, height: 20),
        frame: CGRect(x: 0, y: 0, width: 40, height: 20),
        placement: VNCVideoPlacement(pane: CGSize(width: 40, height: 20),
                                     picture: CGRect(x: 0, y: 0, width: 40, height: 20), scale: 1))

    /// A refresh a sixtieth later, over a layer that does not move.
    @discardableResult
    private func refresh(_ renderer: VNCFramebufferRenderer,
                         _ view: VNCVideoLayerView) async throws -> VNCVideoPresenter.Outcome {
        try await glass.handedOver()
        clock.now += 1.0 / 60
        glass.refresh(at: clock.now)
        renderer.videoRefreshBegins()
        return renderer.presentVideo(in: view, for: VNCVideoRefresh(timestamp: clock.now), shownAt: place,
                                     placing: { _ in place })
    }

    private func expect(_ wanted: VNCVideoPresenter.Outcome, _ renderer: VNCFramebufferRenderer,
                        _ view: VNCVideoLayerView, _ label: String = "", line: UInt = #line) async throws {
        let outcome = try await refresh(renderer, view)
        XCTAssertEqual(outcome, wanted, label, line: line)
    }

    /// One picture is shown, and then the network holds up `count` more, which
    /// come at once a tenth of a second later. The host took them from `step`
    /// refreshes after the first on, `step` refreshes apart: each has its turn.
    /// (Of what comes at once at the very beginning only the newest has.)
    private func showOneAndHoldUp(_ count: Int, step: Int = 1, _ renderer: VNCFramebufferRenderer, _ view: VNCVideoLayerView,
                                  from source: AnyObject, keeping: (RemoteVideoPicture) -> Void = { _ in }) async throws {
        renderer.videoPictureDidArrive(try makeVideoPicture(40, 20, y: 1, timeStamp: 1_000, host: 0), source: source)
        try await expect(.drawn(place), renderer, view)
        for _ in 0..<6 { try await expect(.nothingNew, renderer, view) }
        clock.now += 0.003
        for index in 0..<count {
            try autoreleasepool {
                let picture = try makeVideoPicture(40, 20, y: UInt8(20 + index), timeStamp: UInt32(index),
                                                   host: Double((index + 1) * step) / 60)
                keeping(picture)
                renderer.videoPictureDidArrive(picture, source: source)
            }
        }
        clock.now -= 0.003
    }

    private func waitUntil(_ message: String, _ condition: () -> Bool) async throws {
        for _ in 0..<4_000 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), message)
    }

    // MARK: Whether video is wanted

    func testVideoIsWantedInFrontOnly() throws {
        let renderer = try makeRenderer()
        XCTAssertTrue(renderer.canShowVideo)
        renderer.setGPUAllowed(false)
        XCTAssertFalse(renderer.canShowVideo, "in the background there is no GPU")
        renderer.setGPUAllowed(true)
        XCTAssertTrue(renderer.canShowVideo)
        renderer.releaseResources()
        XCTAssertFalse(renderer.canShowVideo, "the session is closed")
        XCTAssertFalse(VNCFramebufferRenderer(metal: nil).canShowVideo, "no Metal")
    }

    // MARK: The turns

    /// Surface, video, surface, video: the screen shows one until the other
    /// has something, and the last picture of video until the next whole
    /// update.
    func testSurfaceAndVideoTakeTurns() async throws {
        let renderer = try makeRenderer()
        let feed = try PlainSurfaceFeed(renderer: renderer, width: 40, height: 20)
        let surfaceLayer = VNCMetalLayerView()
        surfaceLayer.configure(device: VNCMetalContext.shared?.device)
        let view = try makeView()
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
        XCTAssertFalse(renderer.showsVideo)

        for round in 0..<2 {
            renderer.videoPictureDidArrive(try makeVideoPicture(80, 40, y: 100), source: feed.source)
            XCTAssertTrue(renderer.showsVideo, "from the first picture on")
            try await expect(.drawn(place), renderer, view)
            try await expect(.nothingNew, renderer, view)

            renderer.videoDidEnd(source: feed.source)
            XCTAssertTrue(renderer.showsVideo, "the last picture stays")
            feed.write(feed.full, pattern: rendererTestPattern(seed: 2 + round))
            XCTAssertTrue(renderer.showsVideo, "half an update changes nothing")
            feed.endUpdate()
            XCTAssertFalse(renderer.showsVideo, "a whole one takes over")
            XCTAssertNil(renderer.video.newest, "and the decoder has its memory back")
            guard case .presented = renderer.present(in: surfaceLayer.metalLayer) else {
                return XCTFail("the surface is presented, round \(round)")
            }
        }
    }

    /// The copy of an update that was still under way when video began is
    /// older than video.
    func testAnUpdateCopiedWhileVideoRunsDoesNotTakeOver() throws {
        let renderer = try makeRenderer()
        let feed = try PlainSurfaceFeed(renderer: renderer, width: 40, height: 20)
        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        renderer.videoPictureDidArrive(try makeVideoPicture(40, 20, y: 1), source: feed.source)
        feed.endUpdate()
        XCTAssertTrue(renderer.showsVideo)
        XCTAssertNotNil(renderer.video.newest)
    }

    func testPicturesOfAnotherSourceAreIgnored() throws {
        let renderer = try makeRenderer()
        let old = NSObject(), new = NSObject()
        let picture = try makeVideoPicture(40, 20, y: 1)
        renderer.videoPictureDidArrive(picture, source: old)
        XCTAssertFalse(renderer.showsVideo, "before any attach")
        renderer.attach(source: old)
        renderer.attach(source: new)
        renderer.videoPictureDidArrive(picture, source: old)
        XCTAssertFalse(renderer.showsVideo, "a replaced connection's late picture")
        renderer.videoPictureDidArrive(picture, source: new)
        renderer.videoDidEnd(source: old)
        let feed = try PlainFrameSurface(width: 40, height: 20)
        renderer.framebufferDidChange(feed, source: new)
        renderer.framebufferDidUpdate(feed, x: 0, y: 0, width: 40, height: 20, source: new)
        renderer.framebufferUpdateDidEnd(source: new)
        XCTAssertTrue(renderer.showsVideo, "the old one's end does not end the new one's video")
    }

    /// A detach at every moment of a picture's way. What was on the screen or
    /// waiting stays to be shown, nothing later comes in, and the next
    /// connection takes over with its first update or its first picture.
    func testADetachAtEveryMoment() async throws {
        enum Moment: CaseIterable { case beforeAnything, oneWaits, twoWait, oneOnTheWayToTheGlass, shown, ended }
        for moment in Moment.allCases { for nextSendsVideo in [false, true] {
            let label = "\(moment), next sends \(nextSendsVideo ? "video" : "a surface")"
            let renderer = try makeRenderer()
            let view = try makeView()
            let source = NSObject()
            renderer.attach(source: source)
            let pictures = moment == .beforeAnything ? 0 : moment == .oneWaits ? 1 : 2
            if pictures == 1 {
                renderer.videoPictureDidArrive(try makeVideoPicture(40, 20, y: 90, timeStamp: 0), source: source)
            } else if pictures > 1 {
                try await showOneAndHoldUp(pictures, renderer, view, from: source)
            }
            switch moment {
            case .beforeAnything, .oneWaits, .twoWait: break
            case .oneOnTheWayToTheGlass: try await refresh(renderer, view)
            case .shown, .ended:
                try await refresh(renderer, view)
                try await refresh(renderer, view)
                if moment == .ended { renderer.videoDidEnd(source: source) }
            }
            renderer.detach(source: source)
            XCTAssertEqual(renderer.showsVideo, pictures > 0, label)
            XCTAssertEqual(renderer.video.newest?.picture.timeStamp, pictures == 0 ? nil : UInt32(pictures - 1), label)
            renderer.videoPictureDidArrive(try makeVideoPicture(40, 20, y: 90, timeStamp: 77), source: source)
            renderer.videoDidEnd(source: source)
            XCTAssertNotEqual(renderer.video.newest?.picture.timeStamp, 77, label)
            for _ in 0..<4 { try await refresh(renderer, view) }
            try await expect(.nothingNew, renderer, view, label)
            XCTAssertTrue(renderer.consumerWillIdle(), label)

            if nextSendsVideo {
                let next = NSObject()
                renderer.attach(source: next)
                // A connection takes a while.
                clock.now += 1
                let first = try makeVideoPicture(width: 40, strips: [20], timeStamp: 5,
                                                 hostTime: .init(stream: 2, seconds: 0)) { _, _ in VideoTexel(y: 90) }
                renderer.videoPictureDidArrive(first, source: next)
                // The delay that the video before it needed is not its own.
                try await expect(.drawn(place), renderer, view, label)
            } else {
                let feed = try PlainSurfaceFeed(renderer: renderer, width: 40, height: 20)
                XCTAssertEqual(renderer.showsVideo, pictures > 0, label)
                feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
                feed.endUpdate()
                XCTAssertFalse(renderer.showsVideo, label)
            }
        } }
    }

    /// The next connection's first picture is late, as they are, and the network
    /// is as good as before. What follows is on the glass as soon as it was.
    func testALateFirstPictureOfTheNextConnectionDelaysNothing() async throws {
        let renderer = try makeRenderer()
        let view = try makeView()
        var delays: [TimeInterval] = []
        for stream in 1...2 {
            let source = NSObject()
            renderer.attach(source: source)
            let begin = clock.now
            // Each is 5 ms on its way. The second stream's first took 105, and
            // what was behind it came with it.
            let arrivals = (0..<90).map { begin + max(Double($0) / 60 + 0.005, stream == 2 ? 0.105 : 0) }
            var next = 0
            for tick in 1...90 {
                try await glass.handedOver()
                let now = begin + Double(tick) / 60
                while next < arrivals.count, arrivals[next] <= now {
                    clock.now = arrivals[next]
                    let time = RemoteVideoPicture.HostTime(stream: stream, seconds: Double(next) / 60)
                    renderer.videoPictureDidArrive(
                        try makeVideoPicture(width: 40, strips: [20], hostTime: time) { _, _ in VideoTexel(y: 90) },
                        source: source)
                    next += 1
                }
                clock.now = now
                glass.refresh(at: now)
                renderer.videoRefreshBegins()
                _ = renderer.presentVideo(in: view, for: VNCVideoRefresh(timestamp: now), shownAt: place, placing: { _ in place })
            }
            delays.append(try XCTUnwrap(telemetry.snapshot().videoPace).delay)
            renderer.detach(source: source)
            clock.now += 0.3
        }
        XCTAssertLessThan(delays[0], 0.025)
        XCTAssertEqual(delays[1], delays[0], accuracy: 0.017, "a refresh at the most")
    }

    // MARK: Pictures are kept as long as needed and no longer

    func testAPictureIsLetGoWhenANewerOneIsDrawnAndTheGPUIsDone() async throws {
        let renderer = try makeRenderer()
        let view = try makeView()
        let source = NSObject()
        renderer.attach(source: source)
        weak var first: CVPixelBuffer?
        weak var second: CVPixelBuffer?
        try await showOneAndHoldUp(2, renderer, view, from: source) { picture in
            if picture.timeStamp == 0 { first = picture.strips[0].pixels } else { second = picture.strips[0].pixels }
        }
        try await expect(.drawn(place), renderer, view)
        XCTAssertNotNil(first, "it is on the screen: a pinch draws it again")
        try await expect(.drawn(place), renderer, view)
        try await waitUntil("the first is let go") { first == nil }
        XCTAssertNotNil(second)
        renderer.releaseResources()
        try await waitUntil("a closed session keeps nothing") { second == nil }
    }

    /// A link that idles is woken by the next picture, once, and the picture
    /// is there when it runs.
    func testTheNextPictureWakesAnIdleLinkAndIsNotLost() async throws {
        let renderer = try makeRenderer()
        let view = try makeView()
        let source = NSObject()
        let woken = VNCDebugCounter()
        renderer.setFrameReadyHandler { woken.increment() }
        renderer.attach(source: source)
        renderer.videoPictureDidArrive(try makeVideoPicture(40, 20, y: 1), source: source)
        XCTAssertFalse(renderer.consumerWillIdle(), "a picture waits")
        try await expect(.drawn(place), renderer, view)
        XCTAssertTrue(renderer.consumerWillIdle())
        XCTAssertEqual(woken.value, 0)
        for index in 0..<2 {
            renderer.videoPictureDidArrive(
                try makeVideoPicture(40, 20, y: 2, timeStamp: UInt32(index), host: Double(index) / 60), source: source)
        }
        XCTAssertEqual(woken.value, 1, "once for a wake, not for a picture")
        try await expect(.drawn(place), renderer, view)
        XCTAssertEqual(renderer.video.newest?.picture.timeStamp, 1)
        try await expect(.drawn(place), renderer, view, "both are shown")
    }

    /// Three pictures of a host that takes 30 a second come at once. Each goes
    /// out at its refresh. In between the link has to run on, though there is
    /// nothing to draw, and no drawable is taken for nothing.
    func testAPictureThatWaitsForItsTimeKeepsTheLinkAndTakesNoDrawable() async throws {
        let renderer = try makeRenderer()
        let view = try makeView()
        let source = NSObject()
        renderer.attach(source: source)
        try await showOneAndHoldUp(3, step: 2, renderer, view, from: source)
        for index in 0..<3 {
            XCTAssertFalse(renderer.consumerWillIdle(), "picture \(index) waits")
            try await expect(.drawn(place), renderer, view, "picture \(index)")
            XCTAssertEqual(glass.drawables.count, index + 2)
            guard index < 2 else { break }
            XCTAssertFalse(renderer.consumerWillIdle(), "after picture \(index)")
            try await expect(.nothingNew, renderer, view, "the refresh after picture \(index)")
            XCTAssertEqual(glass.drawables.count, index + 2)
        }
        XCTAssertTrue(renderer.consumerWillIdle())
        try await refresh(renderer, view)
        XCTAssertEqual(telemetry.totals().video, .init(decoded: 4, shown: 4, dropped: 0, doubled: 6 + 2))
        XCTAssertNotNil(telemetry.snapshot().videoPace, "the delay is reported")
    }

    /// What waits has a bound in bytes, and the pacer goes by what it is told:
    /// of nine pictures that come at once all wait at 1920 by 1080, and four at
    /// 3840 by 2160.
    func testTheMemoryOfWhatWaitsHasABound() throws {
        for (width, height, dropped) in [(1920, 1080, 0), (3840, 2160, 5)] {
            telemetry.reset()
            let renderer = try makeRenderer()
            let source = NSObject()
            renderer.attach(source: source)
            // One buffer for all of them, which nobody draws.
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_444YpCbCr8BiPlanarFullRange, nil, &buffer)
            let strip = RemoteVideoPicture.Strip(pixels: try XCTUnwrap(buffer), firstRow: 0, rowCount: height)
            for index in 0..<9 {
                let picture = try XCTUnwrap(RemoteVideoPicture(
                    pixelWidth: width, pixelHeight: height, strips: [strip], matrix: .itu709, timeStamp: UInt32(index),
                    arrivalTime: 0, hostTime: .init(stream: 1, seconds: Double(index) / 60)))
                renderer.videoPictureDidArrive(picture, source: source)
            }
            XCTAssertEqual(telemetry.totals().video, .init(decoded: 9, dropped: dropped), "\(width) by \(height)")
        }
    }

    /// The pacer has to know when a refresh began and how long it lasts, and
    /// the telemetry what the pacer says. So one that is asked directly, with
    /// the same arrivals, always gives the same answer: here every fifth
    /// picture brings the four before it.
    func testThePacerIsToldTheRefreshAndTheTelemetryItsPace() async throws {
        for link in [30.0, 60, 120] {
            telemetry.reset()
            let renderer = try makeRenderer()
            let view = try makeView()
            let source = NSObject()
            renderer.attach(source: source)
            var pacer = VNCVideoPacer<Int>()
            var next = 0, drawn = 0
            let begin = clock.now
            for tick in 1...Int(link) {
                try await glass.handedOver()
                let refresh = VNCVideoRefresh(timestamp: begin + Double(tick) / link, target: begin + Double(tick + 1) / link)
                while begin + Double(next / 5 * 5 + 4) / 60 + 0.003 <= refresh.timestamp {
                    clock.now = begin + Double(next / 5 * 5 + 4) / 60 + 0.003
                    let picture = try makeVideoPicture(40, 20, y: 90, timeStamp: UInt32(next), host: Double(next) / 60)
                    renderer.videoPictureDidArrive(picture, source: source)
                    _ = pacer.add(next, hostTime: picture.hostTime, byteCount: 40 * 20 * 3, at: clock.now)
                    next += 1
                }
                // The drawing begins a little later than the refresh.
                clock.now = refresh.timestamp + 0.002
                glass.refresh(at: clock.now)
                renderer.videoRefreshBegins()
                pacer.refreshBegins()
                let choice = pacer.take(at: refresh.timestamp, refresh: refresh.duration)
                let outcome = renderer.presentVideo(in: view, for: refresh, shownAt: place, placing: { _ in place })
                XCTAssertEqual(outcome, choice.next == nil ? .nothingNew : .drawn(place), "\(link) a second, refresh \(tick)")
                guard choice.next != nil else { continue }
                drawn += 1
                XCTAssertEqual(telemetry.snapshot().videoPace, pacer.pace, "\(link) a second, refresh \(tick)")
            }
            XCTAssertGreaterThan(drawn, link == 30 ? 24 : 48, "\(link) a second")
        }
    }

    /// The layer has no drawable after all. The picture waits on and goes out
    /// at the next refresh, or is let go there for one that is due by then.
    func testAPictureThatGotNoDrawableIsNotLost() async throws {
        for step in [1, 2] {
            telemetry.reset()
            let renderer = try makeRenderer()
            let view = try makeView()
            let source = NSObject()
            renderer.attach(source: source)
            try await showOneAndHoldUp(2, step: step, renderer, view, from: source)
            TestGlass(device: try XCTUnwrap(renderer.metal).device, maximum: 0).takeOver(view.metalLayer)
            try await expect(.busy, renderer, view)
            XCTAssertEqual(telemetry.totals().video.dropped, 0)
            XCTAssertFalse(renderer.consumerWillIdle(), "it waits on")
            glass.takeOver(view.metalLayer)
            try await expect(.drawn(place), renderer, view)
            if step == 2 { try await expect(.drawn(place), renderer, view, "the second one, in its turn") }
            try await expect(.nothingNew, renderer, view)
            let counts = telemetry.totals().video
            XCTAssertEqual(counts.shown, step == 2 ? 3 : 2)
            XCTAssertEqual(counts.dropped, step == 2 ? 0 : 1)
        }
    }

    /// Pictures from the backend's thread while the main thread draws: every
    /// one is accounted for.
    func testArrivingOnAnotherThreadWhileDrawing() async throws {
        // The real clock, for the refreshes too: a picture's place is known by
        // its arrival.
        guard let metal = VNCMetalContext.shared else { throw XCTSkip("no Metal device here") }
        let renderer = VNCFramebufferRenderer(metal: metal)
        renderer.frameTelemetry = telemetry
        let view = try makeView()
        let source = NSObject()
        renderer.attach(source: source)
        let pictures = try (0..<8).map { try makeVideoPicture(40, 20, y: UInt8($0 * 20)) }
        let count = 400
        let feeding = Task.detached {
            for index in 0..<count {
                renderer.videoPictureDidArrive(pictures[index % 8], source: source)
                if index % 3 == 0 { try? await Task.sleep(nanoseconds: 1_000_000) }
            }
        }
        var drawn = 0
        for _ in 0..<150 {
            clock.now = ProcessInfo.processInfo.systemUptime - 1.0 / 60
            if try await refresh(renderer, view) == .drawn(place) { drawn += 1 }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        await feeding.value
        for _ in 0..<20 {
            clock.now = ProcessInfo.processInfo.systemUptime - 1.0 / 60
            if try await refresh(renderer, view) == .drawn(place) { drawn += 1 }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertFalse(renderer.video.hasWork)
        let counts = telemetry.totals().video
        XCTAssertEqual(counts.decoded, count)
        XCTAssertGreaterThan(drawn, 10)
        XCTAssertGreaterThanOrEqual(counts.dropped, count - drawn, "what was not drawn was dropped")
    }

    /// The app went to the background with a picture on the screen: nothing
    /// goes to the GPU there, and the newest is drawn on the way back. It is
    /// the only one that is held: no refresh comes for those that wait.
    func testNoGPUInTheBackgroundAndTheNewestAfterwards() async throws {
        let renderer = try makeRenderer()
        let view = try makeView()
        let source = NSObject()
        renderer.attach(source: source)
        try await showOneAndHoldUp(5, renderer, view, from: source)
        try await expect(.drawn(place), renderer, view)
        renderer.setGPUAllowed(false)
        XCTAssertEqual(telemetry.totals().video.dropped, 3, "the fifth stays, and the first is on its way to the glass")
        let work = renderer.debugState.gpuWork
        for index in 1...10 {
            renderer.videoPictureDidArrive(try makeVideoPicture(40, 20, y: 2, timeStamp: UInt32(index)), source: source)
            try await expect(.busy, renderer, view)
        }
        XCTAssertEqual(renderer.debugState.gpuWork, work)
        XCTAssertEqual(telemetry.totals().video.dropped, 13, "and the tenth")
        renderer.setGPUAllowed(true)
        try await expect(.drawn(place), renderer, view)
        XCTAssertEqual(renderer.video.newest?.picture.timeStamp, 10)
        try await expect(.nothingNew, renderer, view)
        renderer.setGPUAllowed(false)
        renderer.setGPUAllowed(true)
        try await expect(.drawn(place), renderer, view, "a still picture too is drawn again")
    }

    /// The pictures that wait are let go in the background, whether or not
    /// somebody counts them.
    func testTheBackgroundHoldsOnePictureWithoutTelemetryToo() async throws {
        struct Held { weak var pixels: CVPixelBuffer? }
        let renderer = try makeRenderer()
        renderer.frameTelemetry = nil
        let view = try makeView()
        let source = NSObject()
        renderer.attach(source: source)
        var held: [Held] = []
        try await showOneAndHoldUp(5, renderer, view, from: source) { held.append(Held(pixels: $0.strips[0].pixels)) }
        XCTAssertEqual(held.filter { $0.pixels != nil }.count, 5, "the control: they wait")
        renderer.setGPUAllowed(false)
        try await waitUntil("only the newest is held") { held.filter { $0.pixels != nil }.count == 1 }
        XCTAssertNotNil(held.last?.pixels)
    }

    // MARK: Stills

    /// The pop-out gets the video, five a second at most, off the backend's
    /// thread, in front and in the background, where no GPU is used.
    func testThePopOutGetsStillsOfTheVideo() async throws {
        for inFront in [true, false] {
            let renderer = try makeRenderer()
            scheduled.removeAll()
            var images: [CGImage] = []
            renderer.onSnapshot = { image, _ in images.append(image) }
            let feed = try PlainSurfaceFeed(renderer: renderer, width: 60, height: 30)
            feed.write(feed.full, pattern: { _, _ in (0, 0, 0) })
            feed.endUpdate()
            XCTAssertNil(renderer.video.newest)
            renderer.setGPUAllowed(inFront)
            renderer.setSnapshotsWanted(true)
            let work = renderer.debugState.gpuWork
            clock.now += 1
            for index in 0..<60 {
                renderer.videoPictureDidArrive(
                    try makeVideoPicture(width: 120, strips: [32, 28]) { _, y in VideoTexel(y: y < 30 ? 200 : UInt8(index)) },
                    source: feed.source)
                if index == 0 { XCTAssertTrue(images.isEmpty, "never while the backend waits") }
                runScheduled()
                try await drainMainActor()
                clock.now += 1.0 / 60
            }
            clock.now += 1
            runScheduled()
            try await drainMainActor()
            XCTAssertTrue((4...7).contains(images.count), "\(images.count) stills in a second")
            XCTAssertEqual(renderer.debugState.gpuWork, work, "on the processor")
            let last = try XCTUnwrap(images.last)
            XCTAssertEqual(CGSize(width: last.width, height: last.height), CGSize(width: 60, height: 30),
                           "the surface's shape")
            let bytes = try XCTUnwrap(last.dataProvider?.data as Data?)
            XCTAssertEqual(Int(bytes[5 * last.bytesPerRow + 80]), 200, accuracy: 1, "the right way up")
            XCTAssertEqual(Int(bytes[25 * last.bytesPerRow + 80]), 59, accuracy: 1, "the last picture is not lost")
            XCTAssertNotNil(renderer.snapshotNow(), "and at once when the pop-out opens")
        }
    }

    /// The still is the mean of what each of its pixels covers, over the
    /// strips' borders and without their padding, in the picture's colours.
    func testAStillOfALargePicture() throws {
        let picture = try makeVideoPicture(width: 1920, strips: [400, 400, 400], padding: (64, 16), fullRange: false) { x, y in
            y < 600 ? VideoTexel(y: x % 2 == 0 ? 16 : 235) : VideoTexel(y: 63, cb: 102, cr: 240)
        }
        let started = ProcessInfo.processInfo.systemUptime
        let image = try XCTUnwrap(VNCVideoStill.make(from: picture, shape: CGSize(width: 1920, height: 1200)))
        print("VNCVIDEO: a still of 1920x1200 took",
              String(format: "%.1f ms", (ProcessInfo.processInfo.systemUptime - started) * 1000))
        XCTAssertEqual(CGSize(width: image.width, height: image.height), CGSize(width: 960, height: 600))
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
        let bytes = try XCTUnwrap(image.dataProvider?.data as Data?)
        for y in 0..<600 { for x in [0, 1, 480, 959] {
            let at = y * image.bytesPerRow + x * 4
            let wanted = y < 300 ? [128, 128, 128] : [0, 0, 255]
            for channel in 0..<3 {
                XCTAssertEqual(Int(bytes[at + channel]), wanted[channel], accuracy: 2, "(\(x), \(y)), channel \(channel)")
            }
        } }
    }
}
#endif
