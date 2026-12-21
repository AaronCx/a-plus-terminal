import XCTest

/// Both targets use PlusRFB. Only the beta target offers invitations.
final class PCViewerAvailabilityTests: XCTestCase {
    func testTerminalMenuOmitsTheBetaPCViewer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let add = app.navigationBars["Terminal"].buttons["Add Server"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let menu = app.descendants(matching: .any)
        XCTAssertTrue(menu["Add Monitor (VNC)"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(menu["pc.join"].firstMatch.exists)
        XCTAssertFalse(menu["View Windows PC"].firstMatch.exists)
    }
}
