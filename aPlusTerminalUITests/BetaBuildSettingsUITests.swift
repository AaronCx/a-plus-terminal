import XCTest

/// Mirror of `AppStoreBuildSettingsUITests` against the BETA app (MESHYY set):
/// the same form walk must find the meshyy toggle (and the Diagnostics rows:
/// Scroll trace, the Monitor telemetry overlay toggle and the Monitor VNC
/// backend picker) here. This is what
/// makes the App Store test's "found nothing" mean something — a walk that
/// cannot see the row would pass there for the wrong reason.
///
/// Needs no SSH and no environment, so it is not LIVE_QA-gated: CI runs it.
final class BetaBuildSettingsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "system alert") { alert in
            for title in ["Allow", "Allow While Using App", "OK", "Don't Allow"] {
                let button = alert.buttons[title]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launch()
    }

    func testSettingsShowsTheMeshyyToggle() throws {
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10), "Settings tab present at launch")
        settingsTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings is open")

        let pages = try SettingsFormWalker(app: app).walk()

        let texts = Set(pages.flatMap(\.texts))
        XCTAssertTrue(texts.contains("settings.meshyyTransport"), "meshyy toggle not found by the walk")
        XCTAssertFalse(pages.flatMap(\.meshyyHits).isEmpty, "walk saw no meshyy text in the beta build")
        // Positive control for the App Store test's "no Connection section"
        // check, matched the same (case-insensitive) way.
        XCTAssertTrue(texts.contains { $0.caseInsensitiveCompare("Connection") == .orderedSame },
                      "walk never saw the meshyy \"Connection\" section header")
        // Positive control for the App Store test's scroll-trace checks: the
        // beta build compiles the trace in, and the same walk must see the
        // Diagnostics header and its Scroll trace row.
        XCTAssertTrue(texts.contains { $0.caseInsensitiveCompare("Diagnostics") == .orderedSame },
                      "walk never saw the \"Diagnostics\" section header")
        XCTAssertTrue(texts.contains { $0.localizedCaseInsensitiveContains("scroll trace") },
                      "walk never saw the Scroll trace row")
        XCTAssertTrue(texts.contains("settings.scrollTrace"), "Scroll trace row identifier not found by the walk")
        // The Monitor telemetry overlay toggle is the section's other
        // beta-only row. The App Store test needs no matching negative: it
        // already asserts there is no Diagnostics section at all.
        XCTAssertTrue(texts.contains("settings.vncTelemetry"), "Monitor telemetry toggle identifier not found by the walk")
        XCTAssertTrue(texts.contains { $0.localizedCaseInsensitiveContains("Monitor telemetry overlay") },
                      "walk never saw the Monitor telemetry overlay row")
        // The Monitor's VNC backend picker (RoyalVNC or PlusRFB, our own
        // client) is the section's third beta-only row. The App Store test
        // asserts that neither its identifier nor its label is there.
        XCTAssertTrue(texts.contains("settings.vncBackend"), "Monitor VNC backend picker identifier not found by the walk")
        XCTAssertTrue(texts.contains { $0.localizedCaseInsensitiveContains("Monitor VNC backend") },
                      "walk never saw the Monitor VNC backend row")
        // The Mac monitor's switch to PlusARD sits under it; the App Store
        // test asserts that neither its identifier nor its label is there.
        XCTAssertTrue(texts.contains("settings.vncMacBackend"), "Mac monitor backend picker identifier not found by the walk")
        XCTAssertTrue(texts.contains { $0.localizedCaseInsensitiveContains("Mac monitor backend") },
                      "walk never saw the Mac monitor backend row")
        XCTAssertTrue(texts.contains { $0.localizedCaseInsensitiveContains("PlusARD is our own Apple Screen Sharing client") },
                      "the Diagnostics footer does not say what PlusARD is")
        // Where the choice is made, the footer says what PlusRFB is and when
        // a change takes effect.
        XCTAssertTrue(texts.contains { $0.localizedCaseInsensitiveContains("applies the next time a Monitor connects. PlusRFB is our own VNC client, under test.") },
                      "the Diagnostics footer does not say what the backend choice does")
        // Same coverage landmarks as the App Store test.
        for landmark in ["Capture console output", "Customize key bar", "Third-Party Notices"] {
            XCTAssertTrue(texts.contains(landmark), "walk never reached \"\(landmark)\"")
        }
        XCTAssertTrue(texts.contains("settings.laptopLayout"), "no Display → Laptop layout row")
    }
}
