import XCTest

/// Reads the Monitor's frame telemetry off a live VNC session, once a second,
/// so a run can be turned into a row of `docs/qa/vnc-perf.md`. Modelled on
/// `VNCScreenshotUITests`: `TestSeed.applyVNCIfRequested` seeds the monitor and
/// opens it, and `APLUSTERMINAL_TEST_VNC_TELEMETRY=1` switches the beta-only
/// overlay on (Settings → Diagnostics → Monitor telemetry overlay). The
/// numbers come from the overlay's accessibility value, which is one line of
/// JSON, not from its display text.
///
/// That launch variable changes a setting that persists: after this test the
/// overlay stays switched on in this simulator's copy of the app, for manual
/// launches too, until it is switched off in Settings or a launch passes
/// `APLUSTERMINAL_TEST_VNC_TELEMETRY=0`. `VNCScreenshotUITests` passes exactly
/// that, so a Monitor screenshot taken after a perf run does not show the
/// overlay.
///
/// What the time keys in each sample mean, per FramebufferUpdate message
/// (`…MeanMs` and `decodeMaxMs` cover the last second, `total…Sec` the whole
/// connection, so two samples' totals give an average over a run):
///   - `updateMeanMs`, `totalUpdateSec`: the whole message as the SDK times
///     it, from starting to read it to the end of its last delegate callback.
///     It is the sum of the three below.
///   - `readWaitMeanMs`, `totalReadWaitSec`: waiting on the socket for the
///     message's bytes. It is the time inside the SDK's reads: the wait for
///     data to arrive plus the cost of the read calls themselves.
///   - `callbackMeanMs`, `totalCallbackSec`: the app's own work in the SDK's
///     delegate callbacks, which run on the receive task. With the CoreImage
///     renderer this is the full-frame render.
///   - `decodeMeanMs`, `decodeMaxMs`, `totalDecodeSec`: what is left, which is
///     the SDK decoding the rectangles. This is the "decode time per update"
///     of the perf table.
///
/// This test only samples. Whatever should be on screen while it does (a
/// scrolling page, a window being dragged) has to be driven on the VNC host by
/// the caller, for the whole sampling window.
///
/// Live QA only: skipped unless `APLUSTERMINAL_LIVE_QA=1` and a server seed are
/// passed, so CI never runs it.
///   xcodebuild test -project aPlusTerminal.xcodeproj -scheme aPlusTerminal \
///     -only-testing:aPlusTerminalUITests/VNCPerfLiveUITests \
///     -destination 'platform=iOS Simulator,id=<udid>' \
///     APLUSTERMINAL_LIVE_QA=1 APLUSTERMINAL_VNC_PERF_SECONDS=24 \
///     APLUSTERMINAL_TEST_VNC_SERVER='{"name":"perf","host":"127.0.0.1","port":5901,"username":""}'
/// Add `"quality":"sharp"` (or `"balanced"`, `"fast"`) to the seed to run the
/// monitor at that Quality preset; omitted, it runs Balanced. Each sample's
/// `quality` key says which preset ran. Add `"backend":"plusrfb"` to run the
/// monitor on PlusRFB, our own client; omitted, it runs RoyalVNC. Each
/// sample's `backend` key names the backend that was built, and the test
/// fails unless every sample names the one it asked for: a mistake in the
/// switch would otherwise measure RoyalVNC twice and look like a tie. Add
/// `"frameMarker":true` against our test server (`scripts/vnc-perf`) only:
/// `serverFramesPerSec` then counts the distinct frames of its animation
/// that reach the screen, read from the frame marker in its picture, and
/// `tornMarkers` the markers that were not whole.
/// Every sample is printed as a `VNCPERF: {…}` line: grep the xcodebuild log
/// for it. The whole series is also attached as `vnc-perf` (JSON), with one
/// screenshot.
///
/// A server with no authentication needs nothing else. For one that asks for a
/// password the seam is the same as the screenshot test's: the host copies the
/// credential file into the app's container and only its NAME travels here
/// (see `TestSeed`); the credential itself never goes through xcodebuild.
final class VNCPerfLiveUITests: XCTestCase {
    private var app: XCUIApplication!
    private var sampleCount = 24
    /// The backend the seed asks for, as the overlay names it.
    private var expectedBackend = "royalvnc"

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["APLUSTERMINAL_LIVE_QA"] == "1", "live QA disabled (set APLUSTERMINAL_LIVE_QA=1)")
        let seed = env["APLUSTERMINAL_TEST_VNC_SERVER"] ?? ""
        try XCTSkipUnless(!seed.isEmpty, "no VNC host seeded")
        continueAfterFailure = false
        // The scheme forwards an unset setting as "", which is not a number.
        if let seconds = Int(env["APLUSTERMINAL_VNC_PERF_SECONDS"] ?? ""), seconds > 0 {
            sampleCount = seconds
        }
        let seedObject = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(seed.utf8)) as? [String: Any],
                                       "the seed is not a JSON object")
        expectedBackend = seedObject["backend"] as? String ?? "royalvnc"

        app = XCUIApplication()
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_SERVER"] = seed
        // A file NAME, never the credential itself — see TestSeed.
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_PASSWORD_FILE"] =
            env["APLUSTERMINAL_TEST_VNC_PASSWORD_FILE"] ?? "vncqa-pass"
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_AUTOOPEN_MS"] = "2500"
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_TELEMETRY"] = "1"
        app.launch()
    }

    func testSampleMonitorTelemetry() throws {
        // Connected = the monitor's own toolbar is up (as VNCScreenshotUITests).
        let enableControl = app.buttons["Enable Control"].firstMatch
        XCTAssertTrue(enableControl.waitForExistence(timeout: 60),
                      "monitor never connected — check the seeded host and credential")

        let overlay = app.descendants(matching: .any)["vnc.telemetry"].firstMatch
        XCTAssertTrue(overlay.waitForExistence(timeout: 10),
                      "no telemetry overlay — is this the beta target, and did the launch get APLUSTERMINAL_TEST_VNC_TELEMETRY?")

        var samples: [[String: Any]] = []
        let start = Date()
        for index in 0..<sampleCount {
            // One sample per second on the wall clock, however long each
            // accessibility query takes.
            let due = start.addingTimeInterval(Double(index + 1))
            let wait = due.timeIntervalSinceNow
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }

            guard let json = overlay.value as? String,
                  let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                print("VNCPERF: sample \(index) unreadable: \(String(describing: overlay.value))")
                continue
            }
            print("VNCPERF: \(json)")
            samples.append(object)
        }

        let series = try JSONSerialization.data(withJSONObject: samples, options: [.sortedKeys])
        let attachment = XCTAttachment(data: series, uniformTypeIdentifier: "public.json")
        attachment.name = "vnc-perf"
        attachment.lifetime = .keepAlways
        add(attachment)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "vnc-perf-monitor"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        XCTAssertFalse(samples.isEmpty, "no telemetry sample could be read")
        let peak = samples.compactMap { ($0["updatesPerSec"] as? NSNumber)?.doubleValue }.max() ?? 0
        print("VNCPERF: \(samples.count) samples, backend \(expectedBackend), peak updatesPerSec \(peak)")
        XCTAssertGreaterThan(peak, 0, "the server sent no framebuffer update in any sample")
        // Every sample from the backend the seed asked for.
        let backends = samples.map { $0["backend"] as? String ?? "<none>" }
        XCTAssertEqual(backends.filter { $0 != expectedBackend }, [],
                       "samples from another backend than \(expectedBackend)")
    }
}
