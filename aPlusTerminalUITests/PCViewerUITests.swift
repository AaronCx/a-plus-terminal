import XCTest

/// Only deliberately invalid text is typed. No invite, server, screenshot
/// attachment or recorded Monitor input is needed for these assertions.
final class PCViewerUITests: XCTestCase {
    private let app = XCUIApplication()

    private func item(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func open() {
        let add = app.navigationBars["Terminal"].buttons["Add Server"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let viewer = item("pc.join")
        XCTAssertTrue(viewer.waitForExistence(timeout: 5))
        XCTAssertTrue(item("Add Monitor (VNC)").exists)
        viewer.tap()
        XCTAssertTrue(item("pc.invitation").waitForExistence(timeout: 5))
        XCTAssertTrue(item("pc.viewOnly").exists)
        XCTAssertFalse(item("monitor.pill.control").exists)
    }

    func testPrivateEntryRejectsIncompleteTextWithoutSavingOrOpeningAMonitor() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        open()
        let entry = item("pc.invitation")
        XCTAssertEqual(entry.value as? String, "Empty")
        let request = app.buttons["pc.request"].firstMatch
        XCTAssertFalse(request.isEnabled)
        entry.tap()
        // The secure UIKeyInput exposes only a count on a button. Tap the
        // actual keys so typeText doesn't need an editable accessibility node.
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        for letter in ["a", "b", "c"] {
            let key = keyboard.keys.matching(
                NSPredicate(format: "label ==[c] %@ OR identifier ==[c] %@", letter, letter)
            ).firstMatch
            XCTAssertTrue(key.wait(for: \.isHittable, toEqual: true, timeout: 5))
            key.tap()
        }
        let counted = NSPredicate(format: "value == %@", "3 characters entered")
        let entered = XCTNSPredicateExpectation(predicate: counted, object: entry)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 5), .completed)
        XCTAssertEqual(entry.label, "Private invitation")
        XCTAssertFalse(item("monitor.keybar").exists)
        XCTAssertFalse(item("monitor.inputLog").exists)
        let done = keyboard.descendants(matching: .any).matching(
            NSPredicate(format: "label ==[c] 'Done' OR identifier ==[c] 'Done' OR "
                + "label ==[c] 'Return' OR identifier ==[c] 'Return'")
        ).firstMatch
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        done.tap()
        XCTAssertTrue(request.wait(for: \.isHittable, toEqual: true, timeout: 5))
        request.tap()
        XCTAssertTrue(item("pc.invalid").waitForExistence(timeout: 5))
        XCTAssertEqual(entry.value as? String, "Empty")
        XCTAssertFalse(item("pc.screen").exists)
        XCTAssertFalse(item("pc.progress").exists)
        app.buttons["pc.close"].tap()
        open()
        XCTAssertEqual(item("pc.invitation").value as? String, "Empty")
        XCTAssertFalse(item("pc.invalid").exists)
        app.buttons["pc.close"].tap()
    }
}
