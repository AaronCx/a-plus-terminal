import XCTest

/// The Monitor's Standard layout and its input, driven in the simulator with
/// no server: `APLUSTERMINAL_TEST_VNC_RECORDER=1` gives every monitor a
/// Debug-only backend that connects to nothing, reports a 1280 by 800 screen
/// and records what it is asked to send (`TestSeed+Monitor.swift`). The
/// Monitor shows that record, and the pill's state, as the value of the
/// one-point element `monitor.inputLog` (`MonitorInputLog`).
///
/// Everything is set on the launched app itself, so these run in CI like any
/// other UI test: nothing is forwarded through the scheme.
final class MonitorInputUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let monitorName = "Recorder Mac"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_RECORDER"] = "1"
        // The address is never used: the recording backend opens nothing.
        // Port 1 all the same, so that a launch which lost the line above
        // could not reach anything either.
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_SERVER"] =
            #"{"name":"\#(Self.monitorName)","host":"127.0.0.1","port":1,"username":""}"#
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_AUTOOPEN_MS"] = "1500"
        // The pill's corner is saved in the simulator's copy of the app: start
        // every test from the default one, whatever an earlier run left.
        app.launchArguments = ["-monitorPillCorner", "topTrailing"]
    }

    // MARK: - Elements

    private var pill: XCUIElement { app.descendants(matching: .any)["monitor.pill"].firstMatch }
    private var closeItem: XCUIElement { app.buttons["monitor.pill.close"].firstMatch }
    private var keyboardItem: XCUIElement { app.buttons["monitor.pill.keyboard"].firstMatch }
    private var pointerItem: XCUIElement { app.buttons["monitor.pill.pointer"].firstMatch }
    private var qualityItem: XCUIElement { app.buttons["monitor.pill.quality"].firstMatch }
    private var canvas: XCUIElement { app.descendants(matching: .any)["monitor.canvas"].firstMatch }
    private var window: CGRect { app.windows.firstMatch.frame }

    /// Launches and waits for the recording monitor to be open and connected.
    private func launchMonitor(file: StaticString = #filePath, line: UInt = #line) {
        app.launch()
        // A launch has arrived without its launch environment on the
        // simulator (see `launchProvingAgentSeed`): the monitor then never
        // opens. Once more in that case.
        if !pill.waitForExistence(timeout: 15) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the Monitor never opened", file: file, line: line)
        XCTAssertTrue(pointerItem.waitForExistence(timeout: 10), "the recording monitor never connected",
                      file: file, line: line)
    }

    private func log(file: StaticString = #filePath, line: UInt = #line) -> MonitorInputLog {
        guard let log = MonitorInputLog.read(from: app) else {
            XCTFail("no monitor.inputLog: did the launch get APLUSTERMINAL_TEST_VNC_RECORDER?", file: file, line: line)
            return MonitorInputLog(value: "")
        }
        return log
    }

    /// Waits until the pill's own value is `state` ("visible" or "resting").
    private func waitForPill(_ state: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if pill.value as? String == state { return true }
            usleep(100_000)
        }
        return pill.value as? String == state
    }

    private enum Quarter { case topTrailing, bottomLeading }

    /// The pill's frame once it has stopped moving: after a drag it travels
    /// to its corner for a third of a second, and a frame read on the way is
    /// neither where it was nor where it is going.
    private func settledPillFrame() -> CGRect {
        var frame = pill.frame
        for _ in 0..<15 {
            usleep(200_000)
            let next = pill.frame
            if next == frame { return next }
            frame = next
        }
        return frame
    }

    /// In portrait, where the window's sides are its safe area's: the pill
    /// sits twelve points inside the side its corner names, and in the half
    /// of the window that corner is in. Its width is not asked about: with
    /// more items it is wider than half the window.
    private func assertPill(in quarter: Quarter, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let frame = settledPillFrame()
        let window = self.window
        XCTAssertTrue(window.contains(frame), "the pill is not wholly on screen: \(frame). \(message)", file: file, line: line)
        switch quarter {
        case .topTrailing:
            XCTAssertEqual(frame.maxX, window.maxX - 12, accuracy: 0.5, "\(message): \(frame)", file: file, line: line)
            XCTAssertLessThan(frame.midY, window.midY, "\(message): \(frame)", file: file, line: line)
        case .bottomLeading:
            XCTAssertEqual(frame.minX, window.minX + 12, accuracy: 0.5, "\(message): \(frame)", file: file, line: line)
            XCTAssertGreaterThan(frame.midY, window.midY, "\(message): \(frame)", file: file, line: line)
        }
    }

    /// Drags the pill by its grip, the twenty points at its leading end, to
    /// `point` (in the window, 0 to 1).
    private func dragPill(to point: CGVector) {
        let from = pill.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 10, dy: 22))
        let to = app.windows.firstMatch.coordinate(withNormalizedOffset: point)
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    // MARK: - Tests

    /// U1. The Monitor opens view-only, with no navigation bar and the canvas
    /// edge to edge; the pill is there with the way out, the Control switch
    /// and Quality.
    func testTheMonitorOpensViewOnlyWithThePillAndAnEdgeToEdgeCanvas() throws {
        launchMonitor()

        XCTAssertTrue(closeItem.exists, "the way out")
        XCTAssertEqual(closeItem.label, "Close")
        XCTAssertEqual(pointerItem.label, "Enable Control")
        // By its label, as the live VNC UI tests find it.
        XCTAssertTrue(app.buttons["Enable Control"].firstMatch.exists)
        XCTAssertTrue(qualityItem.exists)
        XCTAssertEqual(qualityItem.value as? String, "Balanced")
        XCTAssertFalse(keyboardItem.exists, "no keyboard item while view-only")

        // Edge to edge: the canvas is the window.
        let canvasFrame = canvas.frame
        let window = self.window
        XCTAssertEqual(canvasFrame.minX, window.minX, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertEqual(canvasFrame.minY, window.minY, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertEqual(canvasFrame.width, window.width, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertEqual(canvasFrame.height, window.height, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertTrue(window.contains(pill.frame), "the pill is not wholly on screen: \(pill.frame)")

        // What the navigation bar had is gone, and no sheet is up. (The
        // session list's own bar is still in the tree behind the Monitor.)
        XCTAssertFalse(app.navigationBars[Self.monitorName].exists, "the Monitor has a navigation bar")
        XCTAssertFalse(app.buttons["Done"].exists)
        XCTAssertFalse(app.buttons["Type on the Host"].exists)
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertFalse(app.textFields.firstMatch.exists, "a text field: is a sheet up?")
        XCTAssertFalse(app.secureTextFields.firstMatch.exists, "a text field: is a sheet up?")

        // View-only: a tap on the canvas sends nothing.
        XCTAssertEqual(log().connections, 1)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).tap()
        XCTAssertEqual(log().words, [], "a view-only monitor sent input")
    }

    /// U6. The pill rests after three seconds and still acts on the first
    /// tap; a drag parks it in another corner, and the corner is remembered.
    func testThePillRestsStillActsAndRemembersItsCorner() throws {
        launchMonitor()
        assertPill(in: .topTrailing, "the default corner")

        XCTAssertTrue(waitForPill("resting", timeout: 6), "the pill never rested: \(String(describing: pill.value))")
        XCTAssertEqual(log().pill, "resting")
        // Resting, it acts at once: one tap turns Control on.
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "the tap on a resting pill did not act")
        XCTAssertEqual(pill.value as? String, "visible", "a tap wakes the pill")
        XCTAssertEqual(pointerItem.label, "Pointer Mode")

        dragPill(to: CGVector(dx: 0.25, dy: 0.75))
        XCTAssertTrue(keyboardItem.exists, "the pill lost its items in the drag")
        assertPill(in: .bottomLeading, "after the drag")
        XCTAssertFalse(app.buttons["Back to Sessions"].exists, "the drag opened a menu")

        // Relaunched without the launch argument that names a corner: what
        // was saved is what comes back.
        app.terminate()
        app.launchArguments = []
        launchMonitor()
        assertPill(in: .bottomLeading, "after a relaunch")

        // And back, so the next launch of this copy of the app starts where
        // it always does.
        dragPill(to: CGVector(dx: 0.75, dy: 0.25))
        assertPill(in: .topTrailing, "dragged back")
    }

    /// U7. Close has two ways out: Back to Sessions keeps the monitor
    /// connected in the list, Disconnect ends it.
    func testCloseLeavesTheMonitorConnectedOrDisconnectsIt() throws {
        launchMonitor()
        // Control on, so the monitor that comes back can be told from a new
        // one: a new one would open view-only.
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2))

        closeItem.tap()
        let back = app.buttons["Back to Sessions"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the Close menu")
        XCTAssertTrue(app.buttons["Disconnect"].firstMatch.exists, "the Close menu's second entry")
        back.tap()

        // The session list, with the monitor still in it.
        let row = app.buttons["Close Monitor"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the monitor left the Monitors list")
        XCTAssertFalse(pill.exists, "the Monitor is still on screen")

        // Opened again from its row: the same connection, Control still on.
        app.staticTexts[Self.monitorName].firstMatch.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the Monitor did not come back")
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 5), "not the monitor that was left: Control is off")
        XCTAssertEqual(log().connections, 1, "the monitor reconnected")

        closeItem.tap()
        let disconnect = app.buttons["Disconnect"].firstMatch
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5), "the Close menu")
        disconnect.tap()

        // The session list again, and the monitor is gone from it.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: pill)
        expectation(for: gone, evaluatedWith: row)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.navigationBars["Terminal"].firstMatch.exists, "not back on the session list")
        XCTAssertEqual(app.state, .runningForeground)
    }
}
