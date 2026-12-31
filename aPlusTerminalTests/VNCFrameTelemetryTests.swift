#if MESHYY
import CoreGraphics
import XCTest
import RemoteCore
@testable import aPlusTerminal

/// A clock the test moves by hand.
private final class ManualClock: @unchecked Sendable {
    var now: TimeInterval = 1_000
}

// For the tests that are not about where a message's time went: an update
// whose whole time is decoding (no socket wait, no callback).
private extension VNCFrameTelemetry.Core {
    mutating func recordUpdate(rectangleEncodings: [Int32], decode: TimeInterval, byteCount: Int, at now: TimeInterval) {
        recordUpdate(rectangleEncodings: rectangleEncodings, duration: decode, readWait: 0, callbackTime: 0,
                     byteCount: byteCount, at: now)
    }
}

private extension VNCFrameTelemetry {
    func recordUpdate(rectangleEncodings: [Int32], decode: TimeInterval, byteCount: Int) {
        recordUpdate(rectangleEncodings: rectangleEncodings, duration: decode, readWait: 0, callbackTime: 0,
                     byteCount: byteCount)
    }
}

// MARK: - The arithmetic (timestamps passed in: nothing here sleeps)

final class VNCFrameTelemetryCoreTests: XCTestCase {
    private typealias Core = VNCFrameTelemetry.Core

    func testIdleCollectorReportsZeros() {
        var core = Core(now: 100)
        XCTAssertEqual(core.retainedEventCount, 0)
        XCTAssertEqual(core.snapshot(at: 100), VNCFrameTelemetry.Snapshot())
        XCTAssertEqual(core.snapshot(at: 250), VNCFrameTelemetry.Snapshot(), "still zero after a long idle stretch")
        let snapshot = core.snapshot(at: 250)
        XCTAssertEqual(snapshot.updatesPerSecond, 0)
        XCTAssertEqual(snapshot.decodeMeanMs, 0, "no updates must not divide by zero")
        XCTAssertEqual(snapshot.encodings, [:])
        XCTAssertEqual(snapshot.dominantEncoding, "none")

        var expected = VNCFrameTelemetry.Totals()
        expected.elapsedSeconds = 150
        XCTAssertEqual(core.totals(at: 250), expected)
    }

    func testRatesAndTimesOverTheWindow() {
        var core = Core(now: 10)
        // Three messages of 10, 20 and 12 ms. Their decode share is what the
        // socket wait and the callbacks leave: 2, 4 and 9 ms.
        core.recordUpdate(rectangleEncodings: [7, 7, 1], duration: 0.010, readWait: 0.004, callbackTime: 0.004,
                          byteCount: 1_000, at: 10.0)
        core.recordPresentedFrame(at: 10.1)
        core.recordUpdate(rectangleEncodings: [7], duration: 0.020, readWait: 0.010, callbackTime: 0.006,
                          byteCount: 3_000, at: 10.25)
        core.recordUpdate(rectangleEncodings: [], duration: 0.012, readWait: 0.001, callbackTime: 0.002,
                          byteCount: 4, at: 10.5)
        core.recordPresentedFrame(at: 10.6)

        let snapshot = core.snapshot(at: 10.75)
        XCTAssertEqual(snapshot.updatesPerSecond, 3, "messages, including one that carried no frame rectangle")
        XCTAssertEqual(snapshot.rectanglesPerSecond, 4)
        XCTAssertEqual(snapshot.bytesPerSecond, 4_004)
        XCTAssertEqual(snapshot.presentedPerSecond, 2)
        XCTAssertEqual(snapshot.decodeMeanMs, 5, accuracy: 1e-9)
        XCTAssertEqual(snapshot.decodeMaxMs, 9, accuracy: 1e-9)
        XCTAssertEqual(snapshot.readWaitMeanMs, 5, accuracy: 1e-9)
        XCTAssertEqual(snapshot.callbackMeanMs, 4, accuracy: 1e-9)
        XCTAssertEqual(snapshot.updateMeanMs, 14, accuracy: 1e-9, "the total: decode + read wait + callbacks")
        XCTAssertEqual(snapshot.encodings, [7: 3, 1: 1])
        XCTAssertEqual(snapshot.dominantEncoding, "tight")
    }

    /// The three timings of one 59-byte message that showed the old single
    /// "decode" number measuring the wrong thing: a fast socket with a no-op
    /// delegate (0.1 ms), a delegate that spends 30 ms in each of two
    /// rectangle callbacks (62.3 ms), and a socket that stalls for 50 ms
    /// mid-message (51.3 ms). Decoding took about the same each time.
    func testDecodeIsWhatTheSocketWaitAndTheCallbacksLeaveOfAMessage() {
        func soleUpdate(duration: TimeInterval, readWait: TimeInterval, callbackTime: TimeInterval) -> VNCFrameTelemetry.Snapshot {
            var core = Core(now: 0)
            core.recordUpdate(rectangleEncodings: [0, 1], duration: duration, readWait: readWait,
                              callbackTime: callbackTime, byteCount: 60, at: 0.5)
            return core.snapshot(at: 0.6)
        }

        let plain = soleUpdate(duration: 0.0001, readWait: 0, callbackTime: 0)
        XCTAssertEqual(plain.decodeMeanMs, 0.1, accuracy: 1e-9)
        XCTAssertEqual(plain.updateMeanMs, 0.1, accuracy: 1e-9)

        let slowDelegate = soleUpdate(duration: 0.0623, readWait: 0, callbackTime: 0.060)
        XCTAssertEqual(slowDelegate.callbackMeanMs, 60, accuracy: 1e-9, "the delegate's time is callback time")
        XCTAssertEqual(slowDelegate.decodeMeanMs, 2.3, accuracy: 1e-9, "not decode time")
        XCTAssertEqual(slowDelegate.decodeMaxMs, 2.3, accuracy: 1e-9)
        XCTAssertEqual(slowDelegate.readWaitMeanMs, 0)
        XCTAssertEqual(slowDelegate.updateMeanMs, 62.3, accuracy: 1e-9)

        let stalledSocket = soleUpdate(duration: 0.0513, readWait: 0.050, callbackTime: 0)
        XCTAssertEqual(stalledSocket.readWaitMeanMs, 50, accuracy: 1e-9, "the stall is socket wait")
        XCTAssertEqual(stalledSocket.decodeMeanMs, 1.3, accuracy: 1e-9, "not decode time")
        XCTAssertEqual(stalledSocket.decodeMaxMs, 1.3, accuracy: 1e-9)
        XCTAssertEqual(stalledSocket.callbackMeanMs, 0)
        XCTAssertEqual(stalledSocket.updateMeanMs, 51.3, accuracy: 1e-9)
    }

    /// The parts are timed separately from the total, so they can add up to a
    /// hair more than it. Decode time then reads zero, never negative, and
    /// the parts are kept as measured.
    func testDecodeTimeIsNeverNegative() {
        var core = Core(now: 0)
        core.recordUpdate(rectangleEncodings: [7], duration: 0.005, readWait: 0.004, callbackTime: 0.003,
                          byteCount: 10, at: 0.1)
        let snapshot = core.snapshot(at: 0.2)
        XCTAssertEqual(snapshot.decodeMeanMs, 0)
        XCTAssertEqual(snapshot.decodeMaxMs, 0)
        XCTAssertEqual(snapshot.readWaitMeanMs, 4, accuracy: 1e-9)
        XCTAssertEqual(snapshot.callbackMeanMs, 3, accuracy: 1e-9)
        XCTAssertEqual(snapshot.updateMeanMs, 5, accuracy: 1e-9)

        // A clamped message does not pull the sum of the others down.
        core.recordUpdate(rectangleEncodings: [7], duration: 0.010, readWait: 0.002, callbackTime: 0.002,
                          byteCount: 10, at: 0.3)
        XCTAssertEqual(core.totals(at: 0.4).decodeSeconds, 0.006, accuracy: 1e-9)
        XCTAssertEqual(core.snapshot(at: 0.4).decodeMeanMs, 3, accuracy: 1e-9)
    }

    func testEventsRollOutOfTheWindowAfterOneSecond() {
        var core = Core(now: 10)
        core.recordUpdate(rectangleEncodings: [16], duration: 0.010, readWait: 0.001, callbackTime: 0.002,
                          byteCount: 100, at: 10.0)
        core.recordPresentedFrame(at: 10.0)
        core.recordUpdate(rectangleEncodings: [0], duration: 0.050, readWait: 0.015, callbackTime: 0.005,
                          byteCount: 300, at: 10.5)
        core.recordPresentedFrame(at: 10.5)

        XCTAssertEqual(core.snapshot(at: 10.999).updatesPerSecond, 2)

        // Exactly one second old is out: the window is the last second, open
        // at its old end.
        let afterFirstExpired = core.snapshot(at: 11.0)
        XCTAssertEqual(afterFirstExpired.updatesPerSecond, 1)
        XCTAssertEqual(afterFirstExpired.presentedPerSecond, 1)
        XCTAssertEqual(afterFirstExpired.bytesPerSecond, 300)
        XCTAssertEqual(afterFirstExpired.decodeMeanMs, 30, accuracy: 1e-9)
        XCTAssertEqual(afterFirstExpired.decodeMaxMs, 30, accuracy: 1e-9, "the max belongs to the window, not the run")
        XCTAssertEqual(afterFirstExpired.readWaitMeanMs, 15, accuracy: 1e-9)
        XCTAssertEqual(afterFirstExpired.callbackMeanMs, 5, accuracy: 1e-9)
        XCTAssertEqual(afterFirstExpired.updateMeanMs, 50, accuracy: 1e-9)
        XCTAssertEqual(afterFirstExpired.encodings, [0: 1])
        XCTAssertEqual(afterFirstExpired.dominantEncoding, "raw")

        XCTAssertEqual(core.snapshot(at: 11.5), VNCFrameTelemetry.Snapshot(), "everything expired")

        core.recordUpdate(rectangleEncodings: [5], decode: 0.001, byteCount: 10, at: 20)
        XCTAssertEqual(core.snapshot(at: 20).updatesPerSecond, 1)

        let totals = core.totals(at: 20)
        XCTAssertEqual(totals.updates, 3, "totals never roll over")
        XCTAssertEqual(totals.framesPresented, 2)
        XCTAssertEqual(totals.updateSeconds, 0.061, accuracy: 1e-9)
    }

    /// With the overlay off nothing ever takes a snapshot, yet the session
    /// still feeds the collector. So each record call has to trim the window
    /// itself, or the arrays grow for as long as the Monitor is open. A
    /// snapshot trims too, which is why this reads the count and not a
    /// snapshot.
    func testRecordingDropsExpiredEventsWithoutASnapshot() {
        func coreHoldingOneOfEach() -> Core {
            var core = Core(now: 0)
            core.recordUpdate(rectangleEncodings: [7], decode: 0.001, byteCount: 10, at: 0)
            core.recordPresentedFrame(at: 0)
            core.recordPresentWait(seconds: 0.001, at: 0)
            return core
        }
        XCTAssertEqual(coreHoldingOneOfEach().retainedEventCount, 3)

        var core = coreHoldingOneOfEach()
        core.recordUpdate(rectangleEncodings: [7], decode: 0.001, byteCount: 10, at: 5)
        XCTAssertEqual(core.retainedEventCount, 1, "recording an update drops everything that expired")

        core = coreHoldingOneOfEach()
        core.recordPresentedFrame(at: 5)
        XCTAssertEqual(core.retainedEventCount, 1, "recording a presented frame drops everything that expired")

        core = coreHoldingOneOfEach()
        core.recordPresentWait(seconds: 0.001, at: 5)
        XCTAssertEqual(core.retainedEventCount, 1, "recording a present wait drops everything that expired")

        // A long session that is never read holds one window's worth: here
        // 1024 updates and as many frames a second, for 5 seconds.
        core = Core(now: 0)
        for tick in 0..<(5 * 1024) {
            let now = TimeInterval(tick) / 1024
            core.recordUpdate(rectangleEncodings: [7], decode: 0.0001, byteCount: 10, at: now)
            core.recordPresentedFrame(at: now)
        }
        XCTAssertEqual(core.retainedEventCount, 2 * 1024)
        XCTAssertEqual(core.totals(at: 5).updates, 5 * 1024, "the totals still count everything")
    }

    func testHistogramAndDominantEncoding() {
        var core = Core(now: 0)
        core.recordUpdate(rectangleEncodings: [1, 7, 7, 16], decode: 0, byteCount: 0, at: 0.1)
        core.recordUpdate(rectangleEncodings: [16, 16, 99], decode: 0, byteCount: 0, at: 0.2)
        var snapshot = core.snapshot(at: 0.3)
        XCTAssertEqual(snapshot.encodings, [1: 1, 7: 2, 16: 3, 99: 1])
        XCTAssertEqual(snapshot.dominantEncoding, "zrle")

        // A tie goes to the lower encoding number, so the label cannot flap.
        core.recordUpdate(rectangleEncodings: [7], decode: 0, byteCount: 0, at: 0.3)
        snapshot = core.snapshot(at: 0.4)
        XCTAssertEqual(snapshot.encodings[7], 3)
        XCTAssertEqual(snapshot.dominantEncoding, "tight")
    }

    func testEncodingNames() {
        let names = [0: "raw", 1: "copyRect", 2: "rre", 4: "coRRE", 5: "hextile", 6: "zlib", 7: "tight", 16: "zrle"]
        for (type, name) in names {
            XCTAssertEqual(VNCFrameTelemetry.encodingName(Int32(type)), name)
        }
        XCTAssertEqual(VNCFrameTelemetry.encodingName(3), "3", "an encoding with no name shows as its number")
        XCTAssertEqual(VNCFrameTelemetry.encodingName(-260), "-260")
        XCTAssertEqual(VNCFrameTelemetry.dominantEncodingName(in: [:]), "none")
        XCTAssertEqual(VNCFrameTelemetry.namedHistogram([7: 4, 21: 1]), ["tight": 4, "21": 1])
    }

    func testPresentWaitIsAveragedOverTheWindow() {
        var core = Core(now: 0)
        XCTAssertEqual(core.snapshot(at: 0).presentWaitMaxMs, 0)
        core.recordPresentWait(seconds: 0.0005, at: 0.1)
        core.recordPresentWait(seconds: 0.0015, at: 0.6)
        var snapshot = core.snapshot(at: 0.7)
        XCTAssertEqual(snapshot.presentWaitMeanMs, 1, accuracy: 1e-9)
        XCTAssertEqual(snapshot.presentWaitMaxMs, 1.5, accuracy: 1e-9)
        snapshot = core.snapshot(at: 1.2)
        XCTAssertEqual(snapshot.presentWaitMeanMs, 1.5, accuracy: 1e-9)
        XCTAssertEqual(core.snapshot(at: 5).presentWaitMaxMs, 0)
    }

    func testCumulativeTotalsAndReset() {
        var core = Core(now: 50)
        core.recordUpdate(rectangleEncodings: [7, 1], duration: 0.25, readWait: 0.1, callbackTime: 0.05,
                          byteCount: 2_000, at: 51)
        core.recordPresentedFrame(at: 51)
        core.recordUpdate(rectangleEncodings: [7], duration: 0.5, readWait: 0.2, callbackTime: 0.1,
                          byteCount: 500, at: 55)
        core.recordPresentedFrame(at: 55)
        core.recordPresentedFrame(at: 58)
        // One of each kind a moment before the reset, so they are still in
        // the window when it comes: only the reset can remove them.
        core.recordUpdate(rectangleEncodings: [16], duration: 0.125, readWait: 0.0625, callbackTime: 0.03125,
                          byteCount: 100, at: 59.9)
        core.recordPresentedFrame(at: 59.9)
        core.recordPresentWait(seconds: 0.002, at: 59.9)

        var totals = core.totals(at: 60)
        XCTAssertEqual(totals.updates, 3)
        XCTAssertEqual(totals.rectangles, 4)
        XCTAssertEqual(totals.framesPresented, 4)
        XCTAssertEqual(totals.bytes, 2_600)
        XCTAssertEqual(totals.updateSeconds, 0.875, accuracy: 1e-9)
        XCTAssertEqual(totals.readWaitSeconds, 0.3625, accuracy: 1e-9)
        XCTAssertEqual(totals.callbackSeconds, 0.18125, accuracy: 1e-9)
        XCTAssertEqual(totals.decodeSeconds, 0.33125, accuracy: 1e-9, "the total less the other two")
        XCTAssertEqual(totals.elapsedSeconds, 10, accuracy: 1e-9)
        XCTAssertEqual(totals.encodings, [7: 2, 1: 1, 16: 1])

        let beforeReset = core.snapshot(at: 60)
        XCTAssertEqual(beforeReset.updatesPerSecond, 1, "the last update is still in the window")
        XCTAssertEqual(beforeReset.presentedPerSecond, 1)
        XCTAssertEqual(beforeReset.presentWaitMaxMs, 2, accuracy: 1e-9)

        core.reset(at: 60)
        XCTAssertEqual(core.retainedEventCount, 0, "a reset empties the window")
        var zero = VNCFrameTelemetry.Totals()
        XCTAssertEqual(core.totals(at: 60), zero)
        XCTAssertEqual(core.snapshot(at: 60), VNCFrameTelemetry.Snapshot(),
                       "nothing recorded before the reset shows after it, however recent")
        zero.elapsedSeconds = 4
        XCTAssertEqual(core.totals(at: 64), zero, "elapsed restarts at the reset")

        core.recordUpdate(rectangleEncodings: [0], decode: 0.1, byteCount: 9, at: 61)
        totals = core.totals(at: 62)
        XCTAssertEqual(totals.updates, 1)
        XCTAssertEqual(totals.bytes, 9)
    }

    /// A present counts a server frame when the marker read at the last end
    /// of an update shows another index than the last one counted.
    func testServerFramesAreDistinctIndicesThatReachTheScreen() {
        var core = Core(now: 10)
        core.recordPresentedFrame(at: 10.0)
        XCTAssertEqual(core.totals(at: 10).serverFrames, 0, "no marker read yet: nothing to count")

        core.recordFrameMarker(VNCFrameMarker.Reading(index: 5, torn: false))
        core.recordPresentedFrame(at: 10.1)
        core.recordPresentedFrame(at: 10.2)   // the same picture again
        XCTAssertEqual(core.totals(at: 10.2).serverFrames, 1)

        // A refresh update that carries the same frame: presented, not new.
        core.recordFrameMarker(VNCFrameMarker.Reading(index: 5, torn: false))
        core.recordPresentedFrame(at: 10.3)
        XCTAssertEqual(core.totals(at: 10.3).serverFrames, 1)

        // Two updates before one present: only the newest reaches the screen.
        core.recordFrameMarker(VNCFrameMarker.Reading(index: 6, torn: false))
        core.recordFrameMarker(VNCFrameMarker.Reading(index: 7, torn: false))
        core.recordPresentedFrame(at: 10.4)
        XCTAssertEqual(core.totals(at: 10.4).serverFrames, 2)

        // A torn marker leaves the last presented index unchanged.
        core.recordFrameMarker(VNCFrameMarker.Reading(index: 9, torn: true))
        core.recordPresentedFrame(at: 10.5)
        var totals = core.totals(at: 10.5)
        XCTAssertEqual(totals.serverFrames, 2)
        XCTAssertEqual(totals.tornMarkers, 1)

        // After the loop the index starts again at 0: a new frame.
        core.recordFrameMarker(VNCFrameMarker.Reading(index: 0, torn: false))
        core.recordPresentedFrame(at: 10.6)
        totals = core.totals(at: 10.6)
        XCTAssertEqual(totals.serverFrames, 3)
        XCTAssertEqual(totals.framesPresented, 7)

        XCTAssertEqual(core.snapshot(at: 10.95).serverFramesPerSecond, 3, "all three in the last second")
        XCTAssertEqual(core.snapshot(at: 11.45).serverFramesPerSecond, 1, "the first two have left the window")
        XCTAssertEqual(core.snapshot(at: 11.7).serverFramesPerSecond, 0)
        XCTAssertEqual(core.retainedEventCount, 0, "expired server frames are dropped too")

        core.reset(at: 12)
        core.recordPresentedFrame(at: 12.1)
        XCTAssertEqual(core.totals(at: 12.1).serverFrames, 0, "a reset forgets the last marker")
    }
}

// MARK: - The lock-guarded collector

final class VNCFrameTelemetryTests: XCTestCase {
    func testCollectorStampsEventsWithItsInjectedClock() {
        let clock = ManualClock()
        let telemetry = VNCFrameTelemetry(clock: { clock.now })
        XCTAssertEqual(telemetry.snapshot(), VNCFrameTelemetry.Snapshot(), "idle")

        telemetry.recordUpdate(rectangleEncodings: [7, 7], duration: 0.010, readWait: 0.004, callbackTime: 0.003,
                               byteCount: 2_048)
        telemetry.recordPresentedFrame()
        telemetry.recordPresentWait(seconds: 0.0004)
        clock.now += 0.5
        telemetry.recordUpdate(rectangleEncodings: [1], decode: 0.001, byteCount: 16)

        var snapshot = telemetry.snapshot()
        XCTAssertEqual(snapshot.updatesPerSecond, 2)
        XCTAssertEqual(snapshot.rectanglesPerSecond, 3)
        XCTAssertEqual(snapshot.presentedPerSecond, 1)
        XCTAssertEqual(snapshot.bytesPerSecond, 2_064)
        XCTAssertEqual(snapshot.presentWaitMaxMs, 0.4, accuracy: 1e-9)
        // Each part of the first message's time arrives as the part it is.
        XCTAssertEqual(snapshot.readWaitMeanMs, 2, accuracy: 1e-9)
        XCTAssertEqual(snapshot.callbackMeanMs, 1.5, accuracy: 1e-9)
        XCTAssertEqual(snapshot.decodeMeanMs, 2, accuracy: 1e-9)
        XCTAssertEqual(snapshot.decodeMaxMs, 3, accuracy: 1e-9)
        XCTAssertEqual(snapshot.updateMeanMs, 5.5, accuracy: 1e-9)

        clock.now += 0.75
        snapshot = telemetry.snapshot()
        XCTAssertEqual(snapshot.updatesPerSecond, 1, "the first update is now older than the window")
        XCTAssertEqual(snapshot.presentedPerSecond, 0)
        XCTAssertEqual(snapshot.dominantEncoding, "copyRect")

        let totals = telemetry.totals()
        XCTAssertEqual(totals.updates, 2)
        XCTAssertEqual(totals.framesPresented, 1)
        XCTAssertEqual(totals.bytes, 2_064)
        XCTAssertEqual(totals.readWaitSeconds, 0.004, accuracy: 1e-9)
        XCTAssertEqual(totals.callbackSeconds, 0.003, accuracy: 1e-9)
        XCTAssertEqual(totals.decodeSeconds, 0.004, accuracy: 1e-9)
        XCTAssertEqual(totals.updateSeconds, 0.011, accuracy: 1e-9)
        XCTAssertEqual(totals.elapsedSeconds, 1.25, accuracy: 1e-9)
    }

    /// The session resets the collector before every new connection, so the
    /// overlay must not show the previous connection's rates for the first
    /// second. The events are recorded right before the reset and read
    /// without leaving the window: only the reset can have removed them.
    func testResetEmptiesTheWindowAndZeroesTotalsButKeepsTheFramebufferSize() {
        let clock = ManualClock()
        let telemetry = VNCFrameTelemetry(clock: { clock.now })
        telemetry.recordFramebufferSize(width: 2560, height: 1440)
        telemetry.recordQuality(.sharp)
        telemetry.recordBackend("vnc")
        telemetry.readsFrameMarker = true
        telemetry.recordUpdate(rectangleEncodings: [16], decode: 0.002, byteCount: 100)
        telemetry.recordPresentedFrame()
        telemetry.recordPresentWait(seconds: 0.0004)
        let live = telemetry.snapshot()
        XCTAssertEqual(live.updatesPerSecond, 1)
        XCTAssertEqual(live.presentedPerSecond, 1)
        XCTAssertEqual(live.presentWaitMaxMs, 0.4, accuracy: 1e-9)

        telemetry.reset()
        var report = telemetry.report()
        XCTAssertEqual(report.snapshot, VNCFrameTelemetry.Snapshot(), "the window is empty at once, not a second later")
        XCTAssertEqual(report.totals, VNCFrameTelemetry.Totals())

        clock.now += 0.5
        report = telemetry.report()
        XCTAssertEqual(report.snapshot, VNCFrameTelemetry.Snapshot(), "and stays empty while those events would still be in it")
        XCTAssertEqual(report.totals.updates, 0)
        XCTAssertEqual(report.totals.framesPresented, 0)
        XCTAssertEqual(report.totals.elapsedSeconds, 0.5, accuracy: 1e-9)
        XCTAssertEqual(report.framebufferWidth, 2560)
        XCTAssertEqual(report.framebufferHeight, 1440)
        XCTAssertEqual(report.quality, .sharp, "the quality is the connection's, not the window's")
        XCTAssertEqual(report.backend, "vnc", "the backend too, recorded by the session after each reset")
        XCTAssertTrue(report.readsFrameMarker, "the probe stays on for the next connection of a perf run")
    }

    func testPerUpdateCallbackTimesAreNotCarriedIntoTheNextMessage() {
        let telemetry = VNCFrameTelemetry()
        let sink: any RemoteStatsSink = telemetry
        for elapsed in [0.042, 0, 0.005] {
            sink.backendDidFinishUpdate(.init(rectangleEncodings: [], duration: elapsed, readWait: 0,
                                              callbackTime: elapsed, byteCount: 4, framebufferSize: nil))
        }
        XCTAssertEqual(telemetry.totals().updates, 3)
        XCTAssertEqual(telemetry.totals().bytes, 12)
        XCTAssertEqual(telemetry.totals().callbackSeconds, 0.047, accuracy: 1e-9)
        XCTAssertEqual(telemetry.totals().decodeSeconds, 0, accuracy: 1e-9)
        telemetry.reset()
        XCTAssertEqual(telemetry.totals().callbackSeconds, 0)
    }

    /// Smoke test for the lock: the receive task and the main thread record
    /// at the same time while the overlay reads. Every event must be counted.
    func testConcurrentRecordingLosesNothing() {
        let telemetry = VNCFrameTelemetry()
        let writers = 8
        let perWriter = 500
        DispatchQueue.concurrentPerform(iterations: writers) { writer in
            for index in 0..<perWriter {
                telemetry.recordUpdate(rectangleEncodings: [Int32(writer % 2 == 0 ? 7 : 16), 1],
                                       decode: 0.001, byteCount: 10)
                telemetry.recordPresentedFrame()
                telemetry.recordPresentWait(seconds: 0.0001)
                if index % 50 == 0 {
                    _ = telemetry.report()
                    telemetry.recordFramebufferSize(width: 1920, height: 1080)
                }
            }
        }
        let totals = telemetry.totals()
        XCTAssertEqual(totals.updates, writers * perWriter)
        XCTAssertEqual(totals.rectangles, writers * perWriter * 2)
        XCTAssertEqual(totals.framesPresented, writers * perWriter)
        XCTAssertEqual(totals.bytes, writers * perWriter * 10)
        XCTAssertEqual(totals.encodings, [1: writers * perWriter, 7: writers * perWriter / 2, 16: writers * perWriter / 2])
    }
}

// MARK: - Video

final class VNCVideoTelemetryTests: XCTestCase {
    /// A shown picture is a new frame on the screen like any other: the FPS
    /// counter counts it, and only it. The window forgets, the totals do not.
    func testVideoIsCountedInTheWindowAndInTheTotals() {
        let clock = ManualClock()
        let telemetry = VNCFrameTelemetry(clock: { clock.now })
        for index in 0..<30 {
            clock.now += 1.0 / 60
            telemetry.recordVideo(.init(decoded: 1))
            telemetry.recordVideo(.init(shown: 1), age: index == 7 ? 0.040 : 0.020)
        }
        telemetry.recordVideo(.init(dropped: 2))
        telemetry.recordVideo(.init(doubled: 3))
        telemetry.recordVideo(.init())
        let report = telemetry.report()
        let counts = VNCFrameTelemetry.VideoCounts(decoded: 30, shown: 30, dropped: 2, doubled: 3)
        XCTAssertEqual(report.snapshot.video, counts)
        XCTAssertEqual(report.totals.video, counts)
        XCTAssertEqual(report.fpsText, "30 fps")
        XCTAssertEqual(report.totals.framesPresented, 30)
        XCTAssertEqual(report.snapshot.videoAgeMeanMs, (29 * 20 + 40) / 30, accuracy: 1e-6)
        XCTAssertEqual(report.snapshot.videoAgeMaxMs, 40, accuracy: 1e-6)

        clock.now += 2
        XCTAssertEqual(telemetry.report().snapshot.video, .init())
        XCTAssertEqual(telemetry.report().snapshot.videoAgeMeanMs, 0)
        XCTAssertEqual(telemetry.report().totals.video, counts)
        telemetry.reset()
        XCTAssertEqual(telemetry.report().totals.video, .init())
    }

    /// With the overlay off nothing takes a snapshot: recording itself has to
    /// forget what is older than the window.
    func testRecordingAloneKeepsTheWindowSmall() {
        var core = VNCFrameTelemetry.Core(now: 0)
        for index in 0..<6_000 {
            core.recordVideo(.init(decoded: 1), age: nil, at: Double(index) / 60)
        }
        XCTAssertLessThanOrEqual(core.retainedEventCount, 61)
    }
}

// MARK: - What the overlay shows and what a UI test reads

final class VNCFrameTelemetryReportTests: XCTestCase {
    /// Every number carries more digits than the overlay or the JSON keeps,
    /// so a value that is passed through unrounded cannot look right.
    private func makeReport() -> VNCFrameTelemetry.Report {
        var report = VNCFrameTelemetry.Report()
        report.snapshot.updatesPerSecond = 58.249
        report.snapshot.rectanglesPerSecond = 131.04
        report.snapshot.decodeMeanMs = 3.14159
        report.snapshot.decodeMaxMs = 9.8049
        report.snapshot.readWaitMeanMs = 12.004
        report.snapshot.callbackMeanMs = 6.2468
        report.snapshot.updateMeanMs = 21.39239
        report.snapshot.presentedPerSecond = 14.93
        report.snapshot.bytesPerSecond = 1_840_000.4
        report.snapshot.presentWaitMeanMs = 0.4219
        report.snapshot.presentWaitMaxMs = 1.2049
        report.snapshot.encodings = [7: 120, 1: 11]
        report.snapshot.dominantEncoding = "tight"
        report.totals.updates = 1_400
        report.totals.rectangles = 3_100
        report.totals.framesPresented = 360
        report.totals.bytes = 44_000_000
        report.totals.decodeSeconds = 4.56789
        report.totals.readWaitSeconds = 16.80004
        report.totals.callbackSeconds = 8.74551
        report.totals.updateSeconds = 30.11344
        report.totals.elapsedSeconds = 24.0004
        report.totals.encodings = [7: 2_900, 1: 200]
        report.framebufferWidth = 1920
        report.framebufferHeight = 1080
        report.quality = .fast
        report.backend = "vnc"
        report.snapshot.serverFramesPerSecond = 41.06
        report.totals.serverFrames = 902
        report.totals.tornMarkers = 3
        report.snapshot.video = .init(decoded: 60, shown: 58, dropped: 2, doubled: 1)
        report.snapshot.videoAgeMeanMs = 21.4169
        report.snapshot.videoAgeMaxMs = 33.0451
        report.totals.video = .init(shown: 3_580, dropped: 12, doubled: 9)
        return report
    }

    private static let pace = VNCVideoPace(delay: 0.112_04, lateness: 0.096_333, latest: 0.131_2)
    private static let network = VNCFrameTelemetry.VideoNetwork(
        stats: RemoteVideoStats(
            packetsLost: 1_210,
            keyPicturesRequested: [.partLeftOut: 230, .pictureUnfinished: 105, .packetsMissing: 1, .decoderFellBehind: 1],
            keyPicturesReceived: 336, jitterMilliseconds: 12.4444, longestSilenceMilliseconds: 94.0099),
        keyPicturesAskedLately: 3, longestSilenceMs: 412.3)

    func testDisplayLines() {
        var report = makeReport()
        XCTAssertEqual(report.lines, [
            "updates 58.2/s  rects 131/s",
            "decode 3.1 ms (max 9.8)",
            "wait 12.0 ms  app 6.2 ms",
            "presented 14.9 fps",
            "1.84 MB/s  tight",
            "present wait 0.42 ms (max 1.20)",
            "1920x1080  fast  vnc",
        ])

        // The present-wait line is only there once the renderer reports a wait.
        report.snapshot.presentWaitMeanMs = 0
        report.snapshot.presentWaitMaxMs = 0
        XCTAssertEqual(report.lines, [
            "updates 58.2/s  rects 131/s",
            "decode 3.1 ms (max 9.8)",
            "wait 12.0 ms  app 6.2 ms",
            "presented 14.9 fps",
            "1.84 MB/s  tight",
            "1920x1080  fast  vnc",
        ])

        // The server-frames line only while a perf run reads the marker.
        report.readsFrameMarker = true
        XCTAssertEqual(report.lines, [
            "updates 58.2/s  rects 131/s",
            "decode 3.1 ms (max 9.8)",
            "wait 12.0 ms  app 6.2 ms",
            "presented 14.9 fps",
            "server frames 41.1/s  torn 3",
            "1.84 MB/s  tight",
            "1920x1080  fast  vnc",
        ])

        // The video lines only once a connection has sent video.
        report.readsFrameMarker = false
        report.totals.video.decoded = 3_600
        XCTAssertEqual(report.lines, [
            "updates 58.2/s  rects 131/s",
            "decode 3.1 ms (max 9.8)",
            "wait 12.0 ms  app 6.2 ms",
            "presented 14.9 fps",
            "video 60 in  58 shown",
            "dropped 2  doubled 1",
            "age 21.4 ms (max 33.0)",
            "1.84 MB/s  tight",
            "1920x1080  fast  vnc",
        ])

        // What evens video out, and what the network does to it.
        report.snapshot.videoPace = Self.pace
        report.snapshot.videoNetwork = Self.network
        XCTAssertEqual(Array(report.lines[6..<12]), [
            "age 21.4 ms (max 33.0)",
            "delay 112 ms  late 96 ms (max 131)",
            "silence 94 ms (max 412)",
            "packets lost 1210  jitter 12.4 ms",
            "key pictures 337 asked (3/s)  336 came",
            "230 left out  105 unfinished  1 decoder late",
        ])
        XCTAssertLessThanOrEqual(report.lines.map(\.count).max() ?? 0, 44, "an iPhone's width")
        report.snapshot.videoNetwork?.stats.keyPicturesRequested = [:]
        XCTAssertEqual(report.lines[10], "key pictures 0 asked (3/s)  336 came")
        XCTAssertEqual(report.lines[11], "1.84 MB/s  tight", "no reasons")
        report.snapshot.videoNetwork?.stats.picturesCut = 123
        report.snapshot.videoNetwork?.picturesCutLately = 16
        XCTAssertEqual(report.lines[11], "pictures cut 123 (16/s)")
        // Behind a loss, and once the client has asked for a lower data rate.
        report.snapshot.videoNetwork?.stats.picturesPatched = 45
        report.snapshot.videoNetwork?.picturesPatchedLately = 6
        XCTAssertEqual(report.lines[12], "pictures patched 45 (6/s)")
        report.snapshot.videoNetwork?.stats.packetsLost = 81_627
        report.snapshot.videoNetwork?.stats.isRateLowered = true
        XCTAssertEqual(report.lines[9], "packets lost 81627  jitter 12.4 ms  low rate")
        XCTAssertLessThanOrEqual(report.lines.map(\.count).max() ?? 0, 44, "an iPhone's width")

        XCTAssertEqual(VNCFrameTelemetry.Report().lines, [
            "updates 0.0/s  rects 0/s",
            "decode 0.0 ms (max 0.0)",
            "wait 0.0 ms  app 0.0 ms",
            "presented 0.0 fps",
            "0 B/s  none",
            "0x0  balanced",
        ])
    }

    /// The FPS counter says what was put on screen, not what arrived.
    func testFPSText() {
        var report = makeReport()
        XCTAssertEqual(report.fpsText, "15 fps")
        report.snapshot.presentedPerSecond = 60
        XCTAssertEqual(report.fpsText, "60 fps")
        XCTAssertEqual(VNCFrameTelemetry.Report().fpsText, "0 fps")
    }

    func testRateFormatting() {
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 0), "0 B/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 999), "999 B/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 1_000), "1.0 kB/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 256_400), "256.4 kB/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 12_345_678), "12.35 MB/s")
    }

    func testJSONIsOneLineWithEveryKey() throws {
        var report = makeReport()
        report.totals.video.decoded = 3_600
        report.snapshot.videoPace = Self.pace
        report.snapshot.videoNetwork = Self.network
        report.snapshot.videoNetwork?.stats.picturesCut = 123
        report.snapshot.videoNetwork?.stats.picturesPatched = 45
        report.snapshot.videoNetwork?.stats.isRateLowered = true
        let json = report.json
        XCTAssertFalse(json.contains("\n"), "one line: it is an accessibility value and a log line")
        XCTAssertFalse(json.contains(" "), "compact")
        XCTAssertTrue(json.contains(#""encodings":{"copyRect":11,"tight":120}"#), "keys are sorted: \(json)")

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        // Numbers are rounded for reading, not dumped at full precision. They
        // are compared as parsed values: a substring such as "decodeMeanMs":3.14
        // would also match an unrounded 3.14159.
        let numbers: [String: Double] = [
            "updatesPerSec": 58.2, "rectsPerSec": 131,
            "decodeMeanMs": 3.14, "decodeMaxMs": 9.8,
            "readWaitMeanMs": 12, "callbackMeanMs": 6.25, "updateMeanMs": 21.39,
            "presentedPerSec": 14.9, "bytesPerSec": 1_840_000,
            "serverFramesPerSec": 41.1, "totalServerFrames": 902, "tornMarkers": 3,
            "presentWaitMeanMs": 0.42, "presentWaitMaxMs": 1.2,
            "fbWidth": 1920, "fbHeight": 1080,
            "totalUpdates": 1_400, "totalRects": 3_100, "totalFrames": 360, "totalBytes": 44_000_000,
            "totalDecodeSec": 4.5679, "totalReadWaitSec": 16.8, "totalCallbackSec": 8.7455,
            "totalUpdateSec": 30.1134, "totalElapsedSec": 24,
            "videoDecodedPerSec": 60, "videoShownPerSec": 58, "videoDroppedPerSec": 2, "videoDoubledPerSec": 1,
            "videoAgeMeanMs": 21.42, "videoAgeMaxMs": 33.05,
            "totalVideoDecoded": 3_600, "totalVideoShown": 3_580, "totalVideoDropped": 12, "totalVideoDoubled": 9,
            "videoDelayMs": 112.04, "videoLateMs": 96.33, "videoLateMaxMs": 131.2,
            "videoSilenceMs": 94.01, "videoSilenceMaxMs": 412.3, "videoJitterMs": 12.44,
            "videoKeyPicturesAskedPerSec": 3, "totalVideoPacketsLost": 1_210, "totalVideoKeyPicturesCame": 336,
            "totalVideoPicturesCut": 123, "totalVideoPicturesPatched": 45,
        ]
        for (key, expected) in numbers {
            let value = try XCTUnwrap((object[key] as? NSNumber)?.doubleValue, "\(key) is missing or not a number")
            XCTAssertEqual(value, expected, accuracy: 1e-9, key)
        }
        XCTAssertEqual(object["encoding"] as? String, "tight")
        XCTAssertEqual(object["quality"] as? String, "fast", "the preset that ran")
        XCTAssertEqual(object["backend"] as? String, "vnc", "the backend that ran")
        XCTAssertEqual(object["mode"] as? String, "", "a backend with one kind of session reports none")
        XCTAssertEqual(object["lastNote"] as? String, "")
        XCTAssertEqual(object["videoRateLowered"] as? Bool, true)
        XCTAssertEqual(object["encodings"] as? [String: Int], ["tight": 120, "copyRect": 11])
        XCTAssertEqual(object["totalEncodings"] as? [String: Int], ["tight": 2_900, "copyRect": 200])
        XCTAssertEqual(object["totalVideoKeyPicturesAsked"] as? [String: Int],
                       ["partLeftOut": 230, "pictureUnfinished": 105, "packetsMissing": 1, "decoderFellBehind": 1],
                       "by reason")
        XCTAssertEqual(Set(object.keys),
                       Set(numbers.keys).union(["encoding", "encodings", "totalEncodings", "quality", "backend",
                                                "mode", "lastNote", "totalVideoKeyPicturesAsked", "videoRateLowered"]),
                       "every key is accounted for above")
        // Whole numbers of things are written as integers.
        for key in ["bytesPerSec", "fbWidth", "fbHeight", "totalUpdates", "totalRects", "totalFrames", "totalBytes",
                    "totalServerFrames", "tornMarkers", "totalVideoPacketsLost", "totalVideoKeyPicturesCame",
                    "totalVideoPicturesCut", "totalVideoPicturesPatched"] {
            XCTAssertNotNil(object[key] as? Int, key)
        }
        XCTAssertTrue(json.contains(#""bytesPerSec":1840000,"#), "an integer, not 1840000.0: \(json)")

        let idle = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(VNCFrameTelemetry.Report().json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(idle.keys), Set(object.keys), "an idle report has the same keys")
        for key in numbers.keys {
            XCTAssertEqual((idle[key] as? NSNumber)?.doubleValue, 0, key)
        }
        XCTAssertEqual(idle["encoding"] as? String, "none")
        XCTAssertEqual(idle["quality"] as? String, "balanced")
        XCTAssertEqual(idle["backend"] as? String, "", "no connection has named one yet")
        XCTAssertEqual(idle["videoRateLowered"] as? Bool, false)
        XCTAssertEqual(idle["encodings"] as? [String: Int], [:])
        XCTAssertEqual(idle["totalVideoKeyPicturesAsked"] as? [String: Int], [:])
    }

    /// The backend tells once a second what it counted since the video began.
    /// How many key pictures it asked for in the last second, and the longest
    /// silence of all, is worked out here. A new session begins with nothing.
    func testWhatTheBackendSaysOfTheNetwork() throws {
        let telemetry = VNCFrameTelemetry()
        XCTAssertNil(telemetry.snapshot().videoNetwork)
        XCTAssertNil(telemetry.snapshot().videoPace)
        var stats = RemoteVideoStats(packetsLost: 2, keyPicturesRequested: [.packetsMissing: 2], keyPicturesReceived: 1,
                                     jitterMilliseconds: 3, longestSilenceMilliseconds: 40)
        for (asked, silence, lately, longest) in [(2, 40, 2, 40), (2, 300, 0, 300), (5, 20, 4, 300)] as [(Int, Double, Int, Double)] {
            stats.keyPicturesRequested[.packetsMissing] = asked
            if asked == 5 { stats.keyPicturesRequested[.partLeftOut] = 1 }
            stats.picturesCut = asked * 10
            stats.picturesPatched = asked * 100
            stats.longestSilenceMilliseconds = silence
            telemetry.backendDidMeasureVideo(stats)
            let network = try XCTUnwrap(telemetry.snapshot().videoNetwork)
            XCTAssertEqual(network.stats, stats)
            XCTAssertEqual(network.keyPicturesAskedLately, lately)
            XCTAssertEqual(network.picturesCutLately, [2: 20, 0: 0, 4: 30][lately])
            XCTAssertEqual(network.picturesPatchedLately, [2: 200, 0: 0, 4: 300][lately])
            XCTAssertEqual(network.longestSilenceMs, longest)
        }
        telemetry.recordVideoPace(Self.pace)
        XCTAssertEqual(telemetry.snapshot().videoPace, Self.pace)
        telemetry.reset()
        XCTAssertNil(telemetry.snapshot().videoNetwork)
        XCTAssertNil(telemetry.snapshot().videoPace)
    }
}

// MARK: - Wiring: session → connection, canvas → collector

/// Captures its sinks at connect time, just as PlusRFB does.
@MainActor
private final class TelemetryFeedingConnection: RemoteDesktopBackend {
    weak var delegate: (any RemoteDesktopBackendDelegate)?
    let capabilities: RemoteBackendCapabilities = [.updateStatistics]
    var frameSink: (any RemoteFrameSink)?
    var statsSink: (any RemoteStatsSink)?
    private(set) var telemetryAtConnect: VNCFrameTelemetry?
    private(set) var totalsAtConnect: VNCFrameTelemetry.Totals?

    func connect() {
        telemetryAtConnect = statsSink as? VNCFrameTelemetry
        totalsAtConnect = telemetryAtConnect?.totals()
    }

    func disconnect() {}
    func key(_ keysym: RemoteKeysym, down: Bool) {}
    func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {}
    func scroll(x: Int, y: Int, dx: Int, dy: Int) {}
}

@MainActor
final class VNCFrameTelemetryWiringTests: XCTestCase {
    func testSessionHandsItsCollectorToEveryConnectionBeforeConnecting() {
        var created: [TelemetryFeedingConnection] = []
        let server = Server(name: "studio", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(
            server: server,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { _ in
                let connection = TelemetryFeedingConnection()
                created.append(connection)
                return connection
            }
        )

        session.connect()
        XCTAssertEqual(created.count, 1)
        XCTAssertTrue(created[0].telemetryAtConnect === session.frameTelemetry,
                      "the collector must be in place before connect()")

        // Statistics from the first connection…
        session.frameTelemetry.recordUpdate(rectangleEncodings: [7], decode: 0.001, byteCount: 64)
        session.frameTelemetry.recordPresentedFrame()
        XCTAssertEqual(session.frameTelemetry.totals().updates, 1)

        // …do not carry into the next one: same collector, started from zero.
        created[0].delegate?.backend(created[0], didChangeState: .connected)
        session.suspend()
        session.retry()
        XCTAssertEqual(created.count, 2)
        XCTAssertTrue(created[1].telemetryAtConnect === session.frameTelemetry)
        XCTAssertEqual(created[1].totalsAtConnect?.updates, 0)
        XCTAssertEqual(created[1].totalsAtConnect?.framesPresented, 0)
    }

    /// The overlay's `quality` is the preset of the connection that is
    /// running: recorded for every connection the session opens, including
    /// the one a Quality change opens.
    func testSessionRecordsEachConnectionsQuality() {
        var server = Server(name: "studio", host: "h", username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none, vncQuality: .sharp)
        var created: [TelemetryFeedingConnection] = []
        let session = VNCMonitorSession(
            server: server,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { _ in
                let connection = TelemetryFeedingConnection()
                created.append(connection)
                return connection
            }
        )
        session.connect()
        XCTAssertEqual(session.frameTelemetry.report().quality, .sharp)

        created[0].delegate?.backend(created[0], didChangeState: .connected)
        server.vncQuality = .fast
        session.reconnect(applying: server)
        XCTAssertEqual(created.count, 2)
        XCTAssertEqual(session.frameTelemetry.report().quality, .fast)
    }

    /// The overlay's `backend` names the object each connection was built
    /// as, not the setting: a test's backend by its type.
    func testSessionNamesEachConnectionsBackend() {
        let server = Server(name: "studio", host: "h", username: "", kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        let session = VNCMonitorSession(
            server: server,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { _ in TelemetryFeedingConnection() }
        )
        XCTAssertEqual(session.frameTelemetry.report().backend, "")
        session.connect()
        XCTAssertEqual(session.frameTelemetry.report().backend, "TelemetryFeedingConnection")
    }

    func testStatsSinkSplitsEachMessagesTimeIntoReadWaitCallbacksAndDecode() {
        let telemetry = VNCFrameTelemetry()
        let sink: any RemoteStatsSink = telemetry
        sink.backendDidFinishUpdate(.init(rectangleEncodings: [0, 1], duration: 0.0623, readWait: 0.001,
                                          callbackTime: 0.060, byteCount: 60, framebufferSize: nil))

        var totals = telemetry.totals()
        XCTAssertEqual(totals.updates, 1)
        XCTAssertEqual(totals.rectangles, 2)
        XCTAssertEqual(totals.bytes, 60)
        XCTAssertEqual(totals.updateSeconds, 0.0623, accuracy: 1e-9)
        XCTAssertEqual(totals.callbackSeconds, 0.060, accuracy: 1e-9, "the slow delegate is callback time")
        XCTAssertEqual(totals.readWaitSeconds, 0.001, accuracy: 1e-9)
        XCTAssertEqual(totals.decodeSeconds, 0.0013, accuracy: 1e-9, "decode is what is left")

        // The next message waited 50 ms on the socket and made no callback:
        // the first one's callback time must not be counted again.
        sink.backendDidFinishUpdate(.init(rectangleEncodings: [], duration: 0.0513, readWait: 0.050,
                                          callbackTime: 0, byteCount: 4, framebufferSize: nil))

        totals = telemetry.totals()
        XCTAssertEqual(totals.updates, 2)
        XCTAssertEqual(totals.callbackSeconds, 0.060, accuracy: 1e-9, "callback time is per message")
        XCTAssertEqual(totals.readWaitSeconds, 0.051, accuracy: 1e-9, "the stall is read wait")
        XCTAssertEqual(totals.decodeSeconds, 0.0026, accuracy: 1e-9)
        XCTAssertEqual(totals.updateSeconds, 0.1136, accuracy: 1e-9)
    }

    /// PlusRFB reports its figures before the final frame-sink call. A
    /// renderer copy timed separately must not inflate the decode figures.
    func testFirstPartyStatsAndFrameSinksKeepCopyTimeSeparate() throws {
        let server = Server(name: "fixture", host: "127.0.0.1", port: 0, username: "", kind: .vncMonitor)
        let backend = VNCBackendFactory.makeBackend(for: server)
        let telemetry = VNCFrameTelemetry()
        let clock = ManualClock()
        let renderer = VNCFramebufferRenderer(metal: nil, clock: {
            defer { clock.now += 0.025 }
            return clock.now
        })
        renderer.frameTelemetry = telemetry
        backend.frameSink = renderer
        backend.statsSink = telemetry
        let frames = try XCTUnwrap(backend.frameSink)
        let stats = try XCTUnwrap(backend.statsSink)
        let surface = try PlainFrameSurface(width: 4, height: 4)
        frames.attach(source: backend)
        defer { frames.detach(source: backend) }
        frames.framebufferDidChange(surface, source: backend)
        XCTAssertEqual(telemetry.totals().updates, 0, "creation is outside an update")
        for y in [0, 2] {
            let rect = VNCPixelRect(x: 0, y: y, width: 4, height: 2)
            surface.write(rect, pattern: rendererTestPattern(seed: y))
            frames.framebufferDidUpdate(surface, x: 0, y: y, width: 4, height: 2, source: backend)
        }
        XCTAssertFalse(renderer.debugState.frameReady)
        stats.backendDidFinishUpdate(.init(rectangleEncodings: [0, 1], duration: 0.106, readWait: 0.1,
                                           callbackTime: 0.004, byteCount: 48,
                                           framebufferSize: .init(width: 4, height: 4)))
        XCTAssertEqual(telemetry.report().snapshot.presentWaitMaxMs, 0)
        frames.framebufferUpdateDidEnd(source: backend)
        XCTAssertTrue(renderer.debugState.frameReady)
        let report = telemetry.report()
        XCTAssertEqual(report.totals.updates, 1)
        XCTAssertEqual(report.totals.rectangles, 2)
        XCTAssertEqual(report.totals.bytes, 48)
        XCTAssertEqual(report.framebufferWidth, 4)
        XCTAssertEqual(report.framebufferHeight, 4)
        XCTAssertEqual(report.totals.readWaitSeconds, 0.1, accuracy: 1e-9)
        XCTAssertEqual(report.totals.callbackSeconds, 0.004, accuracy: 1e-9)
        XCTAssertEqual(report.totals.decodeSeconds, 0.002, accuracy: 1e-9)
        XCTAssertEqual(report.totals.updateSeconds, 0.106, accuracy: 1e-9)
        XCTAssertEqual(report.snapshot.presentWaitMaxMs, 25, accuracy: 1e-6)
    }

    func testSizeOnlyAndEmptyUpdatesHaveNoPixelRectangles() {
        let telemetry = VNCFrameTelemetry()
        for size in [RemotePixelSize(width: 80, height: 60), .init(width: 40, height: 32), nil] {
            telemetry.backendDidFinishUpdate(.init(rectangleEncodings: [], duration: 0.002, readWait: 0,
                                                   callbackTime: size == nil ? 0 : 0.001, byteCount: 4,
                                                   framebufferSize: size))
        }
        let report = telemetry.report()
        XCTAssertEqual(report.totals.updates, 3)
        XCTAssertEqual(report.totals.rectangles, 0)
        XCTAssertEqual(report.totals.callbackSeconds, 0.002, accuracy: 1e-9)
        XCTAssertEqual(report.framebufferWidth, 40)
        XCTAssertEqual(report.framebufferHeight, 32)
        XCTAssertEqual(report.totals.framesPresented, 0)
    }

    /// A frame counts as presented when a display-link tick puts a newly
    /// copied frame on the layer: ticks without a new frame, and the SwiftUI
    /// updates that carry only the cursor and Control mode, do not count.
    func testCanvasCountsEachNewImageOnce() throws {
        guard let metal = VNCMetalContext.shared else {
            throw XCTSkip("no Metal device in this simulator: MTLCreateSystemDefaultDevice() returned nil")
        }
        let telemetry = VNCFrameTelemetry()
        let renderer = VNCFramebufferRenderer(metal: metal)
        renderer.frameTelemetry = telemetry
        let feed = try PlainSurfaceFeed(renderer: renderer, width: 8, height: 8)
        let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 200))
        canvas.attach(renderer: renderer)
        let size = CGSize(width: 8, height: 8)
        let noCursor = VNCCanvasScrollView.CursorState(shape: nil, hotspot: .zero, position: nil)
        let movedCursor = VNCCanvasScrollView.CursorState(shape: nil, hotspot: .zero, position: CGPoint(x: 1, y: 1))

        canvas.display(size: .zero, cursor: noCursor, controlEnabled: false)
        canvas.presentFrame(at: 1)
        XCTAssertEqual(telemetry.totals().framesPresented, 0, "nothing copied, no frame")

        feed.write(feed.full, pattern: rendererTestPattern(seed: 1))
        feed.endUpdate()
        canvas.display(size: size, cursor: noCursor, controlEnabled: false)
        canvas.presentFrame(at: 2)
        XCTAssertEqual(telemetry.totals().framesPresented, 1)

        // SwiftUI updates for the cursor and Control mode, and more ticks
        // with no new frame: not a new frame.
        canvas.display(size: size, cursor: movedCursor, controlEnabled: true)
        canvas.presentFrame(at: 2.016)
        canvas.presentFrame(at: 2.033)
        XCTAssertEqual(telemetry.totals().framesPresented, 1)

        feed.write(VNCPixelRect(x: 0, y: 0, width: 2, height: 2), pattern: rendererTestPattern(seed: 2))
        feed.endUpdate()
        canvas.presentFrame(at: 2.05)
        XCTAssertEqual(telemetry.totals().framesPresented, 2)
    }
}
#endif
