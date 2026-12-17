import XCTest

/// The Add Monitor form asks first whether the computer is a Mac. A Mac
/// signs in with its account (no method picker) and, in this beta build,
/// can pin a session mode; another computer keeps the method picker. Nothing
/// is saved: the form is cancelled.
///
/// Needs no host and no environment, so it is not LIVE_QA-gated.
final class MonitorKindFormUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testAMacHasNoMethodPickerAndAPinnableSession() throws {
        let terminalTab = app.tabBars.buttons["Terminal"]
        XCTAssertTrue(terminalTab.waitForExistence(timeout: 10))
        terminalTab.tap()
        let add = app.buttons["Add Server"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "the add menu")
        add.tap()
        let addMonitor = app.buttons["Add Monitor (VNC)"].firstMatch
        XCTAssertTrue(addMonitor.waitForExistence(timeout: 5))
        addMonitor.tap()
        XCTAssertTrue(app.navigationBars["Add Monitor"].waitForExistence(timeout: 5))

        let kind = app.segmentedControls["vnc.hostKind"].firstMatch
        XCTAssertTrue(kind.waitForExistence(timeout: 5), "the kind comes first")
        XCTAssertTrue(kind.buttons["Mac"].isSelected, "a new monitor is a Mac")
        XCTAssertFalse(app.buttons["VNC Password"].exists, "a Mac has no method picker")
        XCTAssertTrue(app.textFields["Username"].exists, "a Mac signs in with its account")
        XCTAssertTrue(app.buttons["vnc.sessionMode"].firstMatch.exists, "the beta Session picker")

        kind.buttons["Other computer (VNC)"].tap()
        XCTAssertTrue(app.buttons["VNC Password"].waitForExistence(timeout: 3), "another computer has the method picker")
        XCTAssertTrue(app.buttons["VNC Password"].isSelected, "and starts from the VNC password")
        XCTAssertFalse(app.textFields["Username"].exists)
        XCTAssertFalse(app.buttons["vnc.sessionMode"].firstMatch.exists, "no session mode for another computer")

        app.buttons["Cancel"].tap()
    }
}
