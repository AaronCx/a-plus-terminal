import UIKit
import XCTest

final class ClaudeUsageUITests: XCTestCase {
    private enum Layout: String { case regular, reset, laptop, long, narrow, narrowApp, values }

    private func launchFixture(_ layout: Layout = .regular) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["APLUSTERMINAL_TEST_CLAUDE_USAGE"] = UUID().uuidString
        app.launchEnvironment["APLUSTERMINAL_TEST_USAGE_LAYOUT"] = layout.rawValue
        app.launchEnvironment["APLUSTERMINAL_TEST_DUO_FOLD"] = layout == .laptop ? "laptop" : "flat"
        let category: UIContentSizeCategory = layout == .narrow ? .accessibilityExtraExtraExtraLarge : .large
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-UIPreferredContentSizeCategoryName", category.rawValue]
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic usage"].waitForExistence(timeout: 5))
        let expectedSize: String
        switch layout {
        case .narrow: expectedSize = "System maximum, chip maximum"
        case .long, .narrowApp: expectedSize = "System standard, chip app maximum"
        case .regular, .reset, .laptop, .values: expectedSize = "System standard, chip standard"
        }
        XCTAssertEqual(app.staticTexts["Synthetic usage"].value as? String, expectedSize)
        return app
    }

    /// The whole reading in one accessibility query. Separate exists, label
    /// and value lookups can outlast a poll on a slow runner.
    private func reading(in app: XCUIApplication, label: String, value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label == %@ AND value == %@",
            "terminal.claudeUsage", label, value)).firstMatch
    }

    private func noReading(in app: XCUIApplication) -> XCUIElement {
        reading(in: app, label: "Claude Code usage", value: "No Claude Code reading for this pane")
    }

    /// The real server form, for a server that is in no list. Save stores the
    /// consent in this run's own defaults.
    func testServerFormSwitchesUsageOnWithSaveAndShowsTheSetUp() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["APLUSTERMINAL_TEST_CLAUDE_USAGE"] = UUID().uuidString
        app.launchEnvironment["APLUSTERMINAL_TEST_USAGE_LAYOUT"] = "server"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let toggle = app.switches["server.claudeUsage"].firstMatch
        func openForm() {
            app.launch()
            XCTAssertTrue(app.navigationBars["Edit Server"].waitForExistence(timeout: 10))
            for _ in 0..<8 where !toggle.isHittable { app.swipeUp() }
        }

        openForm()
        setSwitch(toggle, on: true)
        // Nothing is stored without Save.
        app.terminate()
        openForm()
        setSwitch(toggle, on: true)

        let setUp = app.buttons["server.claudeUsageSetup"].firstMatch
        for _ in 0..<4 where !setUp.isHittable { app.swipeUp() }
        setUp.tap()
        XCTAssertTrue(app.navigationBars["Claude Code Usage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "aplus_in=$(cat)")).firstMatch.waitForExistence(timeout: 5))
        let copy = app.buttons["copyClaudeUsageSnippet"].firstMatch
        for _ in 0..<4 where !copy.isHittable { app.swipeUp() }
        copy.tap()
        XCTAssertTrue(copy.wait(for: \.label, toEqual: "Copied", timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Going there and back keeps what was chosen in the form.
        XCTAssertTrue(app.navigationBars["Edit Server"].waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Save"].tap()
        app.terminate()
        openForm()
        setSwitch(toggle, on: false)
        app.buttons["Save"].tap()
        app.terminate()
        openForm()
        XCTAssertEqual(toggle.value as? String, "0")
    }

    private func setSwitch(_ row: XCUIElement, on: Bool) {
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, on ? "0" : "1")
        // SwiftUI can expose the full row as a switch with the actual
        // control nested at its trailing edge. The row's center is inert.
        let control = row.switches.firstMatch
        let target = control.exists ? control : row
        XCTAssertTrue(target.isHittable)
        target.tap()
        let changed = NSPredicate { element, _ in
            (element as? XCUIElement)?.value as? String == (on ? "1" : "0")
        }
        expectation(for: changed, evaluatedWith: row)
        waitForExpectations(timeout: 5)
    }

    func testUsageWarningOptInAndRevocationSurviveRelaunch() {
        let app = launchFixture()
        XCTAssertTrue(app.descendants(matching: .any)["terminal.claudeUsage"].firstMatch.waitForExistence(timeout: 5))
        let toggle = app.switches["settings.claudeUsageLiveActivity"].firstMatch
        setSwitch(toggle, on: true)
        app.buttons["Expire sample"].tap()
        XCTAssertTrue(noReading(in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1", "Revocation must remain available without a sample")
        app.terminate()
        app.launch()
        setSwitch(toggle, on: false)
        app.terminate()
        app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["Expire sample"].tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5), "No opt-in without a source")
    }

    func testScheduledLimitResetKeepsOnlyTheRemainingFields() {
        let app = launchFixture(.reset)
        let chip = app.descendants(matching: .any)["terminal.claudeUsage"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        let warning = "Claude Code near usage limit"
        let fullReading = "5-hour 97%, Weekly 32%, Context 58%"
        XCTAssertTrue(reading(in: app, label: warning, value: fullReading).waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, warning)
        XCTAssertEqual(chip.value as? String, fullReading)
        app.buttons["Schedule limit reset"].tap()

        // No further sample or gesture should be needed to drop the warning.
        let reset = reading(in: app, label: "Claude Code usage", value: "Weekly 32%, Context 58%")
        XCTAssertTrue(reset.waitForExistence(timeout: 12))
    }

    /// The terminal is what the strip leaves. A change of the strip's height
    /// would resize it on the host and mute the agent's bell for a moment.
    func testTheTerminalKeepsItsHeightWhateverTheReading() {
        let app = launchFixture(.values)
        let chip = app.descendants(matching: .any)["terminal.claudeUsage"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        let prompt = app.staticTexts["usage.testPrompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        let terminal = prompt.frame
        let strip = chip.frame

        let long = String(repeating: "W", count: 64)
        for (label, value) in [
            ("Claude Code usage limit reached", "Weekly 100%, 5-hour 12%"),
            ("Claude Code usage", "\(long), $1,234.56"),
            ("Claude Code usage", "Context 7%"),
            // Near and at the limit, and no warning: it is not this terminal's.
            ("Claude Code usage", "Other session, 5-hour 95%, Weekly 100%"),
            ("Claude Code usage", "No Claude Code reading for this pane")
        ] {
            app.buttons["Next reading"].tap()
            XCTAssertTrue(reading(in: app, label: label, value: value).waitForExistence(timeout: 5), value)
            assertSame(prompt.frame, terminal, value)
            assertSame(chip.frame, strip, value)
        }
    }

    /// The same place and size but for the rounding of the frames' own
    /// arithmetic, which showed in the 13th decimal.
    private func assertSame(_ frame: CGRect, _ expected: CGRect, _ message: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        for (name, side) in [("x", \CGRect.minX), ("y", \.minY), ("width", \.width), ("height", \.height)] {
            XCTAssertEqual(frame[keyPath: side], expected[keyPath: side], accuracy: 0.01,
                           "\(name): \(message)", file: file, line: line)
        }
    }

    func testLongPortraitReadingScrollsThroughCost() throws {
        let app = launchFixture(.long)
        let chip = app.descendants(matching: .any)["terminal.claudeUsage"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(chip.frame.width, 375)
        let details = try XCTUnwrap(chip.value as? String)
        XCTAssertTrue(details.hasPrefix("Weekly 98%, 5-hour 32%, Context 57%, "))
        XCTAssertTrue(details.contains(String(repeating: "W", count: 64)))
        XCTAssertTrue(details.hasSuffix("$1.25"))
        try scrollThroughDetails(in: app, chip: chip, details: details)
        keepCrop(of: chip, named: "Synthetic long reading at trailing edge")
    }

    func testNarrowWeeklyWarningAtMaximumTextSize() throws {
        try checkNarrowWarning(.narrow, prefix: "Synthetic narrow")
    }

    func testNarrowWeeklyWarningAtLargestAppFont() throws {
        try checkNarrowWarning(.narrowApp, prefix: "Synthetic app maximum")
    }

    private func checkNarrowWarning(_ layout: Layout, prefix: String) throws {
        let app = launchFixture(layout)
        let chip = app.descendants(matching: .any)["terminal.claudeUsage"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(chip.frame.width, 320)
        XCTAssertEqual(chip.label, "Claude Code usage limit reached")
        let details = try XCTUnwrap(chip.value as? String)
        XCTAssertEqual(details, "Weekly 100%, 5-hour 32%, Context 57%, Sample Model, $1.25")
        keepCrop(of: chip, named: "\(prefix) weekly warning")
        try scrollThroughDetails(in: app, chip: chip, details: details)
        keepCrop(of: chip, named: "\(prefix) trailing cost")
    }

    private func scrollThroughDetails(in app: XCUIApplication, chip: XCUIElement, details: String) throws {
        let position = app.staticTexts["usage.readingPosition"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        func remainingWidth() throws -> Int {
            try XCTUnwrap((position.value as? String).flatMap(Int.init))
        }
        var remaining = try remainingWidth()
        XCTAssertGreaterThan(remaining, 0)
        // Page through the complete reading. Every drag must reveal
        // more of the line, even when the system adds very little momentum.
        let from = chip.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.72))
        let to = chip.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.72))
        for _ in 0..<7 where remaining > 0 {
            let previous = remaining
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
            let advanced = NSPredicate { element, _ in
                guard let text = (element as? XCUIElement)?.value as? String,
                      let width = Int(text) else { return false }
                return width >= 0 && width < previous
            }
            expectation(for: advanced, evaluatedWith: position)
            waitForExpectations(timeout: 5)
            let next = try remainingWidth()
            XCTAssertLessThan(next, remaining)
            remaining = next
        }
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(position.label, "End of reading")
        XCTAssertEqual(chip.value as? String, details)
    }

    private func keepCrop(of chip: XCUIElement, named name: String) {
        let attachment = XCTAttachment(screenshot: chip.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testUsageDockKeepsAccessibleDetailsAboveCompactDeckAndExpires() throws {
        let app = launchFixture(.laptop)

        let chip = app.descendants(matching: .any)["terminal.claudeUsage"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, "Claude Code near usage limit")
        let details = try XCTUnwrap(chip.value as? String)
        XCTAssertTrue(details.hasPrefix("5-hour 93%, Weekly 41%"))
        for field in ["5-hour 93%", "Weekly 41%", "Context 57%", "Sample Model", "1.25"] {
            XCTAssertTrue(details.contains(field), "Missing usage detail \(field)")
        }

        let deck = app.staticTexts["usage.testDeck"]
        XCTAssertTrue(deck.waitForExistence(timeout: 5))
        let prompt = app.staticTexts["usage.testPrompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(prompt.frame.maxY, chip.frame.minY)
        let deckFrame = deck.frame
        // TestSeed's 40-point band is centered on the window. The fixture's
        // 44-point deck, in the key bar's place, belongs immediately outside
        // the band on either side.
        let fold = app.windows.firstMatch.frame.midY
        XCTAssertEqual(deckFrame.midY, fold + 20 + 22, accuracy: 1)
        let compactHeight = chip.frame.height
        XCTAssertGreaterThan(compactHeight, 0)
        XCTAssertLessThanOrEqual(chip.frame.maxY, fold - 20 + 1)
        XCTAssertLessThanOrEqual(chip.frame.maxY, deckFrame.minY)
        XCTAssertEqual(chip.value as? String, details)

        // Exercise the system category through the app root, including the
        // app's own font-size override, without changing device preferences.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraLarge.rawValue]
        app.launch()
        XCTAssertTrue(deck.waitForExistence(timeout: 5))
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["Synthetic usage"].value as? String,
                       "System accessibility, chip accessibility")
        let grew = NSPredicate { element, _ in
            guard let chip = element as? XCUIElement, chip.exists else { return false }
            return chip.frame.height > compactHeight
        }
        expectation(for: grew, evaluatedWith: chip)
        waitForExpectations(timeout: 5)
        assertSame(deck.frame, deckFrame, "deck")
        XCTAssertLessThanOrEqual(chip.frame.maxY, fold - 20 + 1)
        XCTAssertLessThanOrEqual(chip.frame.maxY, deckFrame.minY)
        XCTAssertEqual(chip.label, "Claude Code near usage limit")
        XCTAssertEqual(chip.value as? String, details)
        XCTAssertLessThanOrEqual(prompt.frame.maxY, chip.frame.minY)
        keepCrop(of: chip, named: "Synthetic compact warning at accessibility size")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .textClipped, .contrast])

        let largeHeight = chip.frame.height
        app.buttons["Move keys above fold"].tap()
        XCTAssertTrue(app.buttons["Move keys below fold"].waitForExistence(timeout: 5))
        XCTAssertEqual(deck.frame.midY, fold - 20 - 22, accuracy: 1)
        XCTAssertEqual(chip.frame.height, largeHeight, accuracy: 1)
        XCTAssertLessThanOrEqual(chip.frame.maxY, fold - 20 - 44 + 1)
        XCTAssertEqual(chip.value as? String, details)
        app.buttons["Move keys below fold"].tap()
        XCTAssertTrue(app.buttons["Move keys above fold"].waitForExistence(timeout: 5))
        assertSame(deck.frame, deckFrame, "deck")

        let withUsage = prompt.frame
        app.buttons["Show empty session"].tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5))
        assertSame(deck.frame, deckFrame, "deck")
        let withoutUsage = prompt.frame
        XCTAssertGreaterThan(withoutUsage.maxY, withUsage.maxY)
        XCTAssertLessThanOrEqual(withoutUsage.maxY, fold - 20 + 1)
        app.buttons["Show sampled session"].tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        assertSame(prompt.frame, withUsage, "prompt")
        // An expired reading leaves the strip, so the terminal keeps its size.
        app.buttons["Expire sample"].tap()
        XCTAssertTrue(noReading(in: app).waitForExistence(timeout: 5))
        assertSame(deck.frame, deckFrame, "deck")
        assertSame(prompt.frame, withUsage, "prompt")
    }
}
