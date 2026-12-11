#if MESHYY
import CoreGraphics
import XCTest
@testable import aPlusTerminal

// MARK: - The arithmetic (timestamps passed in: nothing here sleeps)

final class VNCFrameTelemetryCoreTests: XCTestCase {
    private typealias Core = VNCFrameTelemetry.Core

    func testIdleCollectorReportsZeros() {
        var core = Core(now: 100)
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

    func testRatesAndDecodeTimesOverTheWindow() {
        var core = Core(now: 10)
        core.recordUpdate(rectangleEncodings: [7, 7, 1], duration: 0.002, byteCount: 1_000, at: 10.0)
        core.recordPresentedFrame(at: 10.1)
        core.recordUpdate(rectangleEncodings: [7], duration: 0.004, byteCount: 3_000, at: 10.25)
        core.recordUpdate(rectangleEncodings: [], duration: 0.012, byteCount: 4, at: 10.5)
        core.recordPresentedFrame(at: 10.6)

        let snapshot = core.snapshot(at: 10.75)
        XCTAssertEqual(snapshot.updatesPerSecond, 3, "messages, including one that carried no frame rectangle")
        XCTAssertEqual(snapshot.rectanglesPerSecond, 4)
        XCTAssertEqual(snapshot.bytesPerSecond, 4_004)
        XCTAssertEqual(snapshot.presentedPerSecond, 2)
        XCTAssertEqual(snapshot.decodeMeanMs, 6, accuracy: 1e-9)
        XCTAssertEqual(snapshot.decodeMaxMs, 12, accuracy: 1e-9)
        XCTAssertEqual(snapshot.encodings, [7: 3, 1: 1])
        XCTAssertEqual(snapshot.dominantEncoding, "tight")
    }

    func testEventsRollOutOfTheWindowAfterOneSecond() {
        var core = Core(now: 10)
        core.recordUpdate(rectangleEncodings: [16], duration: 0.010, byteCount: 100, at: 10.0)
        core.recordPresentedFrame(at: 10.0)
        core.recordUpdate(rectangleEncodings: [0], duration: 0.030, byteCount: 300, at: 10.5)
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
        XCTAssertEqual(afterFirstExpired.encodings, [0: 1])
        XCTAssertEqual(afterFirstExpired.dominantEncoding, "raw")

        XCTAssertEqual(core.snapshot(at: 11.5), VNCFrameTelemetry.Snapshot(), "everything expired")

        // Recording (not only reading) drops expired events too.
        core.recordUpdate(rectangleEncodings: [5], duration: 0.001, byteCount: 10, at: 20)
        XCTAssertEqual(core.snapshot(at: 20).updatesPerSecond, 1)

        let totals = core.totals(at: 20)
        XCTAssertEqual(totals.updates, 3, "totals never roll over")
        XCTAssertEqual(totals.framesPresented, 2)
    }

    func testHistogramAndDominantEncoding() {
        var core = Core(now: 0)
        core.recordUpdate(rectangleEncodings: [1, 7, 7, 16], duration: 0, byteCount: 0, at: 0.1)
        core.recordUpdate(rectangleEncodings: [16, 16, 99], duration: 0, byteCount: 0, at: 0.2)
        var snapshot = core.snapshot(at: 0.3)
        XCTAssertEqual(snapshot.encodings, [1: 1, 7: 2, 16: 3, 99: 1])
        XCTAssertEqual(snapshot.dominantEncoding, "zrle")

        // A tie goes to the lower encoding number, so the label cannot flap.
        core.recordUpdate(rectangleEncodings: [7], duration: 0, byteCount: 0, at: 0.3)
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
        core.recordUpdate(rectangleEncodings: [7, 1], duration: 0.25, byteCount: 2_000, at: 51)
        core.recordPresentedFrame(at: 51)
        core.recordUpdate(rectangleEncodings: [7], duration: 0.5, byteCount: 500, at: 55)
        core.recordPresentedFrame(at: 55)
        core.recordPresentedFrame(at: 58)

        var totals = core.totals(at: 60)
        XCTAssertEqual(totals.updates, 2)
        XCTAssertEqual(totals.rectangles, 3)
        XCTAssertEqual(totals.framesPresented, 3)
        XCTAssertEqual(totals.bytes, 2_500)
        XCTAssertEqual(totals.decodeSeconds, 0.75, accuracy: 1e-9)
        XCTAssertEqual(totals.elapsedSeconds, 10, accuracy: 1e-9)
        XCTAssertEqual(totals.encodings, [7: 2, 1: 1])

        core.reset(at: 60)
        var zero = VNCFrameTelemetry.Totals()
        XCTAssertEqual(core.totals(at: 60), zero)
        XCTAssertEqual(core.snapshot(at: 60), VNCFrameTelemetry.Snapshot())
        zero.elapsedSeconds = 4
        XCTAssertEqual(core.totals(at: 64), zero, "elapsed restarts at the reset")

        core.recordUpdate(rectangleEncodings: [0], duration: 0.1, byteCount: 9, at: 61)
        totals = core.totals(at: 62)
        XCTAssertEqual(totals.updates, 1)
        XCTAssertEqual(totals.bytes, 9)
    }
}

// MARK: - The lock-guarded collector

final class VNCFrameTelemetryTests: XCTestCase {
    /// A clock the test moves by hand.
    private final class ManualClock: @unchecked Sendable {
        var now: TimeInterval = 1_000
    }

    func testCollectorStampsEventsWithItsInjectedClock() {
        let clock = ManualClock()
        let telemetry = VNCFrameTelemetry(clock: { clock.now })
        XCTAssertEqual(telemetry.snapshot(), VNCFrameTelemetry.Snapshot(), "idle")

        telemetry.recordUpdate(rectangleEncodings: [7, 7], duration: 0.003, byteCount: 2_048)
        telemetry.recordPresentedFrame()
        telemetry.recordPresentWait(seconds: 0.0004)
        clock.now += 0.5
        telemetry.recordUpdate(rectangleEncodings: [1], duration: 0.001, byteCount: 16)

        var snapshot = telemetry.snapshot()
        XCTAssertEqual(snapshot.updatesPerSecond, 2)
        XCTAssertEqual(snapshot.rectanglesPerSecond, 3)
        XCTAssertEqual(snapshot.presentedPerSecond, 1)
        XCTAssertEqual(snapshot.bytesPerSecond, 2_064)
        XCTAssertEqual(snapshot.presentWaitMaxMs, 0.4, accuracy: 1e-9)

        clock.now += 0.75
        snapshot = telemetry.snapshot()
        XCTAssertEqual(snapshot.updatesPerSecond, 1, "the first update is now older than the window")
        XCTAssertEqual(snapshot.presentedPerSecond, 0)
        XCTAssertEqual(snapshot.dominantEncoding, "copyRect")

        let totals = telemetry.totals()
        XCTAssertEqual(totals.updates, 2)
        XCTAssertEqual(totals.framesPresented, 1)
        XCTAssertEqual(totals.bytes, 2_064)
        XCTAssertEqual(totals.elapsedSeconds, 1.25, accuracy: 1e-9)
    }

    func testResetZeroesTotalsButKeepsTheFramebufferSize() {
        let clock = ManualClock()
        let telemetry = VNCFrameTelemetry(clock: { clock.now })
        telemetry.recordFramebufferSize(width: 2560, height: 1440)
        telemetry.recordUpdate(rectangleEncodings: [16], duration: 0.002, byteCount: 100)
        telemetry.recordPresentedFrame()
        clock.now += 3

        telemetry.reset()
        clock.now += 2
        let report = telemetry.report()
        XCTAssertEqual(report.snapshot, VNCFrameTelemetry.Snapshot())
        XCTAssertEqual(report.totals.updates, 0)
        XCTAssertEqual(report.totals.framesPresented, 0)
        XCTAssertEqual(report.totals.elapsedSeconds, 2, accuracy: 1e-9)
        XCTAssertEqual(report.framebufferWidth, 2560)
        XCTAssertEqual(report.framebufferHeight, 1440)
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
                                       duration: 0.001, byteCount: 10)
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

// MARK: - What the overlay shows and what a UI test reads

final class VNCFrameTelemetryReportTests: XCTestCase {
    private func makeReport() -> VNCFrameTelemetry.Report {
        var report = VNCFrameTelemetry.Report()
        report.snapshot.updatesPerSecond = 58.2
        report.snapshot.rectanglesPerSecond = 131
        report.snapshot.decodeMeanMs = 3.14159
        report.snapshot.decodeMaxMs = 9.8
        report.snapshot.presentedPerSecond = 14.9
        report.snapshot.bytesPerSecond = 1_840_000
        report.snapshot.encodings = [7: 120, 1: 11]
        report.snapshot.dominantEncoding = "tight"
        report.totals.updates = 1_400
        report.totals.rectangles = 3_100
        report.totals.framesPresented = 360
        report.totals.bytes = 44_000_000
        report.totals.decodeSeconds = 4.56789
        report.totals.elapsedSeconds = 24.0004
        report.totals.encodings = [7: 2_900, 1: 200]
        report.framebufferWidth = 1920
        report.framebufferHeight = 1080
        return report
    }

    func testDisplayLines() {
        var report = makeReport()
        XCTAssertEqual(report.lines, [
            "updates 58.2/s  rects 131/s",
            "decode 3.1 ms (max 9.8)",
            "presented 14.9 fps",
            "1.84 MB/s  tight",
            "1920x1080",
        ])

        // The present-wait line appears once the renderer reports a wait.
        report.snapshot.presentWaitMeanMs = 0.42
        report.snapshot.presentWaitMaxMs = 1.2
        XCTAssertEqual(report.lines[4], "present wait 0.42 ms (max 1.20)")
        XCTAssertEqual(report.lines.count, 6)

        XCTAssertEqual(VNCFrameTelemetry.Report().lines, [
            "updates 0.0/s  rects 0/s",
            "decode 0.0 ms (max 0.0)",
            "presented 0.0 fps",
            "0 B/s  none",
            "0x0",
        ])
    }

    func testRateFormatting() {
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 0), "0 B/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 999), "999 B/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 1_000), "1.0 kB/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 256_400), "256.4 kB/s")
        XCTAssertEqual(VNCFrameTelemetry.Report.formatRate(bytesPerSecond: 12_345_678), "12.35 MB/s")
    }

    func testJSONIsOneLineWithEveryKey() throws {
        let json = makeReport().json
        XCTAssertFalse(json.contains("\n"), "one line: it is an accessibility value and a log line")
        XCTAssertFalse(json.contains(" "), "compact")
        // Numbers are rounded for reading, not dumped at full precision.
        for fragment in [#""updatesPerSec":58.2"#, #""decodeMeanMs":3.14"#, #""decodeMaxMs":9.8"#,
                         #""bytesPerSec":1840000"#, #""totalDecodeSec":4.5679"#, #""totalElapsedSec":24"#,
                         #""encodings":{"copyRect":11,"tight":120}"#] {
            XCTAssertTrue(json.contains(fragment), "\(fragment) not in \(json)")
        }

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), [
            "updatesPerSec", "rectsPerSec", "decodeMeanMs", "decodeMaxMs", "presentedPerSec", "bytesPerSec",
            "presentWaitMeanMs", "presentWaitMaxMs", "encoding", "encodings", "fbWidth", "fbHeight",
            "totalUpdates", "totalRects", "totalFrames", "totalBytes", "totalDecodeSec", "totalElapsedSec",
            "totalEncodings",
        ])
        XCTAssertEqual(object["rectsPerSec"] as? Double, 131)
        XCTAssertEqual(object["presentedPerSec"] as? Double, 14.9)
        XCTAssertEqual(object["encoding"] as? String, "tight")
        XCTAssertEqual(object["fbWidth"] as? Int, 1920)
        XCTAssertEqual(object["fbHeight"] as? Int, 1080)
        XCTAssertEqual(object["totalUpdates"] as? Int, 1_400)
        XCTAssertEqual(object["totalRects"] as? Int, 3_100)
        XCTAssertEqual(object["totalFrames"] as? Int, 360)
        XCTAssertEqual(object["totalBytes"] as? Int, 44_000_000)
        XCTAssertEqual(object["totalEncodings"] as? [String: Int], ["tight": 2_900, "copyRect": 200])

        let idle = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(VNCFrameTelemetry.Report().json.utf8)) as? [String: Any])
        XCTAssertEqual(idle.count, object.count, "an idle report has the same keys")
        XCTAssertEqual(idle["updatesPerSec"] as? Double, 0)
        XCTAssertEqual(idle["encoding"] as? String, "none")
        XCTAssertEqual(idle["encodings"] as? [String: Int], [:])
    }
}

// MARK: - Wiring: session → connection, canvas → collector

/// A connection that takes the collector, as `RoyalVNCConnectionAdapter` does.
@MainActor
private final class TelemetryFeedingConnection: VNCConnecting, VNCFrameTelemetryFeeding {
    weak var delegate: VNCConnectingDelegate?
    var frameTelemetry: VNCFrameTelemetry?
    /// The collector as it was when `connect()` ran: the adapter installs the
    /// SDK hook there, so a hand-over after it would be too late.
    private(set) var telemetryAtConnect: VNCFrameTelemetry?
    private(set) var totalsAtConnect: VNCFrameTelemetry.Totals?

    func connect() {
        telemetryAtConnect = frameTelemetry
        totalsAtConnect = frameTelemetry?.totals()
    }

    func disconnect() {}
    func sendPointer(_ action: VNCPointerAction, x: UInt16, y: UInt16) {}
    func sendText(_ text: String) {}
    func sendSpecialKey(_ key: VNCSpecialKey) {}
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
        session.frameTelemetry.recordUpdate(rectangleEncodings: [7], duration: 0.001, byteCount: 64)
        session.frameTelemetry.recordPresentedFrame()
        XCTAssertEqual(session.frameTelemetry.totals().updates, 1)

        // …do not carry into the next one: same collector, started from zero.
        created[0].delegate?.vncConnection(created[0], didChangeState: .connected)
        session.suspend()
        session.retry()
        XCTAssertEqual(created.count, 2)
        XCTAssertTrue(created[1].telemetryAtConnect === session.frameTelemetry)
        XCTAssertEqual(created[1].totalsAtConnect?.updates, 0)
        XCTAssertEqual(created[1].totalsAtConnect?.framesPresented, 0)
    }

    func testCanvasCountsEachNewImageOnce() {
        func image() -> CGImage {
            let context = CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            )!
            return context.makeImage()!
        }
        let telemetry = VNCFrameTelemetry()
        let canvas = VNCCanvasScrollView()
        canvas.frameTelemetry = telemetry
        let size = CGSize(width: 2, height: 2)
        let noCursor = VNCCanvasScrollView.CursorState(shape: nil, hotspot: .zero, position: nil)
        let movedCursor = VNCCanvasScrollView.CursorState(shape: nil, hotspot: .zero, position: CGPoint(x: 1, y: 1))

        canvas.display(frame: nil, size: .zero, cursor: noCursor, controlEnabled: false)
        XCTAssertEqual(telemetry.totals().framesPresented, 0, "no image, no frame")

        let first = image()
        canvas.display(frame: first, size: size, cursor: noCursor, controlEnabled: false)
        XCTAssertEqual(telemetry.totals().framesPresented, 1)

        // SwiftUI calls display again for cursor and Control-mode changes,
        // with the image it already has: not a new frame.
        canvas.display(frame: first, size: size, cursor: movedCursor, controlEnabled: true)
        XCTAssertEqual(telemetry.totals().framesPresented, 1)

        canvas.display(frame: image(), size: size, cursor: movedCursor, controlEnabled: true)
        XCTAssertEqual(telemetry.totals().framesPresented, 2)
    }
}
#endif
