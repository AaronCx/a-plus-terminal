import XCTest

/// Mirror of `MonitorKindFormUITests` against the App Store candidate: the
/// same form asks whether the computer is a Mac, and a Mac has no Session
/// picker here, because PlusARD, which the picker pins, is beta-only until
/// 6f. The beta mirror finds the picker, so "not found" means something.
/// Nothing is saved: the form is cancelled.
final class MonitorKindFormAppStoreUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testAMacHasNoSessionPickerInTheAppStoreBuild() throws {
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
        XCTAssertTrue(kind.waitForExistence(timeout: 5), "the kind is in every build")
        XCTAssertTrue(kind.buttons["Mac"].isSelected)
        XCTAssertTrue(app.textFields["Username"].exists, "a Mac signs in with its account")
        XCTAssertFalse(app.buttons["vnc.sessionMode"].firstMatch.exists, "the Session picker is beta-only")
        XCTAssertFalse(app.staticTexts["VNC, not encrypted"].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'PlusARD'")).firstMatch.exists,
                       "PlusARD is named nowhere in the App Store build")

        kind.buttons["Other computer (VNC)"].tap()
        XCTAssertTrue(app.buttons["VNC Password"].waitForExistence(timeout: 3), "another computer has the method picker")
        app.buttons["Cancel"].tap()
    }
}
