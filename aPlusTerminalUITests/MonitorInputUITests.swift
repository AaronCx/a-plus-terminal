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
        // A double tap synthesized on a busy runner can take longer than a
        // person's 0.35 seconds to be handled (`TestSeed.doubleTapWindow`).
        app.launchEnvironment["APLUSTERMINAL_TEST_DOUBLE_TAP_WINDOW"] = "1.0"
        // A simulator can behave as if a hardware keyboard were connected and
        // leave the key bar alone at the bottom, and GameController may know
        // of none (`docs/qa/remote-keyboard.md`). The pill's item asks
        // GameController whether the bar alone is right, and these tests
        // have to hold on such a simulator too. With a software keyboard
        // under the bar nobody asks.
        app.launchEnvironment["APLUSTERMINAL_TEST_HARDWARE_KEYBOARD"] = "1"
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
    private var keyBar: MonitorKeyBar { MonitorKeyBar(app: app) }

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

    /// Waits until the probe says the keys' focus is `focus`.
    private func waitForFocus(_ focus: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if log().focus == focus { return true }
            usleep(100_000)
        }
        return log().focus == focus
    }

    /// Waits until the log has `count` words, and returns it.
    private func logWith(words count: Int, timeout: TimeInterval = 5) -> MonitorInputLog {
        let deadline = Date().addingTimeInterval(timeout)
        var latest = log()
        while latest.words.count < count, Date() < deadline {
            usleep(100_000)
            latest = log()
        }
        return latest
    }

    /// An element's frame once it has stopped moving: the keyboard and its
    /// bar slide in, and the canvas follows them.
    private func settledFrame(of element: XCUIElement) -> CGRect {
        var frame = element.frame
        for _ in 0..<15 {
            usleep(200_000)
            let next = element.frame
            if next == frame { return next }
            frame = next
        }
        return frame
    }

    /// The items of the pill, from left to right: each says it is 44 points
    /// square and beside the one before it. VoiceOver activates the middle of
    /// what an element says. On iOS 27.2 Close said it was the whole pill.
    private func assertItemsSayTheirOwnPlace(_ items: [XCUIElement], file: StaticString = #filePath, line: UInt = #line) {
        let frames = items.map(\.frame)
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.width, 44, accuracy: 0.5, "\(frames)", file: file, line: line)
            XCTAssertEqual(frame.height, 44, accuracy: 0.5, "\(frames)", file: file, line: line)
            if index > 0 {
                XCTAssertGreaterThan(frame.minX, frames[index - 1].maxX - 0.5, "\(frames)", file: file, line: line)
            }
        }
    }

    /// Waits until `holds` is true, five seconds at most. On a busy machine
    /// the app pages and lays out well after the event that asked for it.
    private func waitUntil(_ holds: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if holds() { return true }
            usleep(200_000)
        }
        return holds()
    }

    /// Turns the simulator and waits until `turned` says the app followed.
    private func turn(to orientation: UIDeviceOrientation, until turned: () -> Bool) -> Bool {
        XCUIDevice.shared.orientation = orientation
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if turned() { return true }
            usleep(250_000)
        }
        return turned()
    }

    /// Every window's frame, for a failure message.
    private var windowFrames: [CGRect] {
        app.windows.allElementsBoundByIndex.map(\.frame)
    }

    /// Control on, and the system keyboard up with the key bar.
    private func raiseKeyboard(file: StaticString = #filePath, line: UInt = #line) {
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on", file: file, line: line)
        keyboardItem.tap()
        XCTAssertTrue(keyBar.bar.waitForExistence(timeout: 5), "no key bar", file: file, line: line)
        XCTAssertTrue(waitForFocus("systemKeyboard"), "the keys' focus is \(log().focus ?? "nil")", file: file, line: line)
        _ = settledFrame(of: keyBar.bar)
        keyBar.dismissKeyboardTip()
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

    /// Drags the pill by its grip, at its leading end, to `point` (in the
    /// window, 0 to 1). It snaps to the corner nearest to its middle, so a
    /// drag to the leading side ends near the edge: with four items the
    /// middle is a hundred points to the right of the finger.
    private func dragPill(to point: CGVector) {
        let from = pill.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 10, dy: 22))
        let to = app.windows.firstMatch.coordinate(withNormalizedOffset: point)
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    // MARK: - FPS counter

    /// The FPS counter is there when its switch is on, in the corner the pill
    /// is not in. The recording backend sends no pictures, so it reads 0.
    func testFPSCounterStaysOutOfThePillsWay() {
        assertFPSCounterIsClearOfThePill(parkedAt: "topTrailing")
    }

    /// With the pill parked where the counter usually is, the counter goes to
    /// the other side.
    func testFPSCounterMakesRoomForAPillAtTheTopLeft() {
        assertFPSCounterIsClearOfThePill(parkedAt: "topLeading")
    }

    /// The telemetry overlay has the same number, so with both switches on
    /// only the overlay is shown.
    func testTheTelemetryOverlayTakesThePlaceOfTheFPSCounter() {
        app.launchArguments += ["-vncFPSCounter", "YES", "-vncTelemetryOverlay", "YES"]
        launchMonitor()
        XCTAssertTrue(app.descendants(matching: .any)["vnc.telemetry"].firstMatch.waitForExistence(timeout: 5), "no overlay")
        XCTAssertFalse(app.descendants(matching: .any)["monitor.vncFPSCounter"].firstMatch.exists, "both are shown")
    }

    private func assertFPSCounterIsClearOfThePill(parkedAt corner: String, file: StaticString = #filePath, line: UInt = #line) {
        app.launchArguments += ["-vncFPSCounter", "YES", "-vncTelemetryOverlay", "NO", "-monitorPillCorner", corner]
        launchMonitor()
        let counter = app.descendants(matching: .any)["monitor.vncFPSCounter"].firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 5), "no FPS counter", file: file, line: line)
        XCTAssertEqual(counter.value as? String, "0 fps", file: file, line: line)
        XCTAssertEqual(pill.frame.midX < window.midX, corner == "topLeading", "the pill is not at \(corner): \(pill.frame)", file: file, line: line)
        XCTAssertFalse(counter.frame.intersects(pill.frame), "\(counter.frame) is under the pill, \(pill.frame)", file: file, line: line)
        XCTAssertTrue(window.contains(counter.frame), "\(counter.frame) is not on the screen, \(window)", file: file, line: line)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "fps-counter-\(corner)"
        picture.lifetime = .keepAlways
        add(picture)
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
        assertItemsSayTheirOwnPlace([closeItem, pointerItem, qualityItem])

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
        // Resting, it acts at once: one tap turns Control on. That it also
        // woke is read from the probe's count and not from the pill's state,
        // which is "resting" again three seconds after the tap.
        let wakes = try XCTUnwrap(log().wakes)
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "the tap on a resting pill did not act")
        XCTAssertGreaterThan(try XCTUnwrap(log().wakes), wakes, "a tap wakes the pill")
        XCTAssertEqual(pointerItem.label, "Pointer Mode")
        assertItemsSayTheirOwnPlace([closeItem, keyboardItem, pointerItem, qualityItem])

        dragPill(to: CGVector(dx: 0.1, dy: 0.75))
        XCTAssertTrue(keyboardItem.exists, "the pill lost its items in the drag")
        assertPill(in: .bottomLeading, "after the drag")
        XCTAssertFalse(app.buttons["Back to Sessions"].exists, "the drag opened a menu")

        // An item that acts on a tap can be dragged too, and does not act.
        let focus = log().focus
        let from = keyboardItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let upperRight = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.25))
        from.press(forDuration: 0.1, thenDragTo: upperRight, withVelocity: .slow, thenHoldForDuration: 0.2)
        assertPill(in: .topTrailing, "dragged by its keyboard item")
        XCTAssertEqual(log().focus, focus, "the drag pressed the item")
        XCTAssertEqual(keyboardItem.label, "Show Keyboard")
        dragPill(to: CGVector(dx: 0.1, dy: 0.75))
        assertPill(in: .bottomLeading, "and by its grip again")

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

    /// U2. The keyboard item raises the system keyboard with the key bar,
    /// the canvas ends at the bar's top edge, and the bar's hide key puts it
    /// all away again.
    func testTheKeyboardComesUpWithItsBarAndTheCanvasEndsAboveIt() throws {
        launchMonitor()
        XCTAssertEqual(log().focus, "none", "view-only: no key view has the keys")

        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2))
        XCTAssertTrue(waitForFocus("hardwareKeys"), "Control on: the view for hardware keys, got \(log().focus ?? "nil")")
        XCTAssertEqual(keyboardItem.label, "Show Keyboard")
        XCTAssertFalse(keyBar.bar.exists, "no bar before the keyboard is asked for")
        XCTAssertEqual(app.keyboards.count, 0, "Control alone raised a keyboard")

        keyboardItem.tap()
        XCTAssertTrue(keyBar.bar.waitForExistence(timeout: 5), "no key bar")
        XCTAssertTrue(waitForFocus("systemKeyboard"), "the keys' focus is \(log().focus ?? "nil")")
        XCTAssertEqual(keyboardItem.label, "Hide Keyboard")
        // With a hardware keyboard connected to the simulator there is no
        // software keyboard and the bar is alone at the bottom: the canvas
        // ends at the bar's top edge either way.
        let bar = settledFrame(of: keyBar.bar)
        let canvasFrame = settledFrame(of: canvas)
        print("U2: software keyboard \(keyBar.softwareKeyboardShown ? "shown" : "not shown: the bar is alone"), bar \(bar)")
        XCTAssertEqual(canvasFrame.minY, window.minY, accuracy: 0.5)
        XCTAssertEqual(canvasFrame.maxY, bar.minY, accuracy: 0.5, "the canvas \(canvasFrame) does not end at the bar \(bar)")
        XCTAssertEqual(bar.width, window.width, accuracy: 0.5)
        XCTAssertTrue(window.contains(pill.frame), "the pill left the screen: \(pill.frame)")
        XCTAssertLessThanOrEqual(pill.frame.maxY, bar.minY, "the pill is behind the bar")

        // The bar's own hide key, on the last page of its strip.
        let hide = keyBar.key("hideKeyboard")
        keyBar.bringIntoView(hide)
        XCTAssertTrue(window.contains(hide.frame), "Hide Keyboard never came into view: \(hide.frame)")
        hide.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: keyBar.bar)
        // One look at the screen has taken four seconds on a busy machine.
        waitForExpectations(timeout: 15)
        XCTAssertTrue(waitForFocus("hardwareKeys"), "hardware keys still go to the host, got \(log().focus ?? "nil")")
        XCTAssertEqual(keyboardItem.label, "Show Keyboard")
        let after = settledFrame(of: canvas)
        XCTAssertEqual(after.height, window.height, accuracy: 0.5, "the canvas is the window again: \(after)")
        XCTAssertEqual(log().words, [], "raising and hiding the keyboard sent input")
    }

    /// U20. However the keyboard was put away, the pill then says "Show
    /// Keyboard" and one tap on it brings the software keyboard back: by the
    /// pill's item, by the bar's hide key and by the keyboard's own dismiss
    /// key, which only a large phone's keyboard has, each also with the app
    /// left and opened again in between.
    func testShowKeyboardBringsTheKeyboardBackHoweverItWasPutAway() throws {
        // Without the hardware keyboard that `setUp` makes up: the bar alone
        // must not pass for a keyboard that is up.
        app.launchEnvironment["APLUSTERMINAL_TEST_HARDWARE_KEYBOARD"] = nil
        launchMonitor()
        raiseKeyboard()
        try XCTSkipUnless(waitUntil { self.keyBar.softwareKeyboardShown },
                          "no software keyboard on this simulator: it takes the Mac's for one that is attached")

        // By its label, whatever kind of element it is, and not the bar's
        // key of the same name.
        let dismissKey = app.keyboards.firstMatch.descendants(matching: .any).matching(NSPredicate(
            format: "(label ==[c] 'hide keyboard' OR label ==[c] 'dismiss') AND NOT identifier BEGINSWITH 'monitor.'")).firstMatch
        var ways: [(name: String, putAway: () -> Void)] = [
            ("the pill's item", { self.keyboardItem.tap() }),
            ("the bar's hide key", {
                let hide = self.keyBar.key("hideKeyboard")
                self.keyBar.bringIntoView(hide)
                hide.tap()
            }),
        ]
        if dismissKey.exists {
            ways.append(("the keyboard's own dismiss key", { dismissKey.tap() }))
        }
        print("U20: the keyboard \(dismissKey.exists ? "has" : "has no") dismiss key of its own")

        for way in ways {
            for leaves in [false, true] {
                let name = "\(way.name)\(leaves ? ", then the Home screen and back" : "")"
                way.putAway()
                XCTAssertTrue(waitUntil { self.keyboardItem.label == "Show Keyboard" },
                              "\(name): the pill says \(keyboardItem.label), the keys are with \(log().focus ?? "nil")")
                XCTAssertTrue(waitUntil { !self.keyBar.softwareKeyboardShown }, "\(name): the keyboard stayed")
                if leaves { leaveTheAppAndComeBack() }
                XCTAssertEqual(keyboardItem.label, "Show Keyboard", name)
                XCTAssertTrue(waitUntil { !self.keyBar.bar.exists || self.log().focus == "systemKeyboard" },
                              "\(name): the bar is on the screen and nobody knows of it")
                keyboardItem.tap()
                XCTAssertTrue(waitUntil { self.keyBar.softwareKeyboardShown }, "\(name): one tap did not bring the keyboard back")
                XCTAssertTrue(waitForFocus("systemKeyboard"), "\(name): \(log().focus ?? "nil")")
                // The item goes by where the bar is once the keyboard has
                // come to rest, which can be after it is first seen.
                XCTAssertTrue(waitUntil { self.keyboardItem.label == "Hide Keyboard" },
                              "\(name): the pill says \(keyboardItem.label) with the keyboard up")
                _ = settledFrame(of: keyBar.bar)
            }
        }
        XCTAssertEqual(log().words, [], "putting the keyboard away and bringing it back sent input")
    }

    /// The Home screen and back, to a monitor that is connected with Control
    /// on.
    private func leaveTheAppAndComeBack() {
        XCUIDevice.shared.press(.home)
        let away = NSPredicate { app, _ in (app as? XCUIApplication)?.state != .runningForeground }
        expectation(for: away, evaluatedWith: app)
        waitForExpectations(timeout: 30)
        app.activate()
        XCTAssertTrue(pill.waitForExistence(timeout: 30), "the Monitor is not in front")
        // A stay of more than five seconds pauses the monitor.
        let reconnect = app.buttons["Reconnect"].firstMatch
        if reconnect.waitForExistence(timeout: 1) { reconnect.tap() }
        XCTAssertTrue(pointerItem.waitForExistence(timeout: 10), "the monitor is not connected")
        if pointerItem.label == "Enable Control" { pointerItem.tap() }
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 5), "Control is off")
    }

    /// U3. Text from the keyboard, the delete key, an armed and a locked
    /// modifier, keys of the bar's fixed row and of its pages, and secure
    /// typing all reach the host as keys.
    func testTheKeyboardAndTheBarTypeIntoTheHost() throws {
        launchMonitor()
        raiseKeyboard()
        let bar = keyBar

        // Text: what was typed, whichever way the simulator delivers it.
        app.typeText("Hi!")
        var seen = logWith(words: 10)
        XCTAssertEqual(seen.typedText, "Hi!", "\(seen.words)")
        XCTAssertEqual(seen.keysLeftDown, [], "\(seen.words)")
        // The capital and the exclamation mark under a Shift of their own.
        XCTAssertEqual(seen.words, ["K+ffe1", "K+48", "K-48", "K-ffe1", "K+69", "K-69", "K+ffe1", "K+21", "K-21",
                                    "K-ffe1"])

        // The delete key is BackSpace.
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        seen = logWith(words: 12)
        XCTAssertEqual(Array(seen.words.dropFirst(10)), ["K+ff08", "K-ff08"])

        // One tap arms Shift for the next key.
        let shift = bar.key("shift")
        XCTAssertEqual(shift.value as? String, "off")
        shift.tap()
        XCTAssertEqual(shift.value as? String, "on for the next key")
        XCTAssertEqual(log().words.count, 12, "an armed modifier is not sent until it is used")
        app.typeText("a")
        seen = logWith(words: 16)
        XCTAssertEqual(Array(seen.words.dropFirst(12)), ["K+ffe1", "K+41", "K-41", "K-ffe1"], "an A under the armed Shift")
        XCTAssertEqual(shift.value as? String, "off", "used up by one key")

        // Two taps lock Command: it is down on the host until the next tap.
        let command = bar.key("command")
        XCTAssertTrue(bar.lock(command), "Command did not lock: \(String(describing: command.value))")
        seen = logWith(words: 17)
        XCTAssertEqual(command.value as? String, "locked")
        XCTAssertEqual(Array(seen.words.dropFirst(16)), ["K+ffeb"])
        XCTAssertEqual(seen.keysLeftDown, [0xFFEB])
        command.tap()
        seen = logWith(words: 18)
        XCTAssertEqual(command.value as? String, "off")
        XCTAssertEqual(Array(seen.words.dropFirst(17)), ["K-ffeb"])

        // The strip's second page: F5.
        bar.pageStrip()
        let f5 = bar.key("f5")
        XCTAssertTrue(window.contains(f5.frame), "the strip did not page to the function keys: \(f5.frame)")
        f5.tap()
        // The fixed row: esc, and an arrow, which is a key with a real down and up.
        bar.key("esc").tap()
        bar.key("left").tap()
        seen = logWith(words: 24)
        XCTAssertEqual(Array(seen.words.dropFirst(18)), ["K+ffc2", "K-ffc2", "K+ff1b", "K-ff1b", "K+ff51", "K-ff51"])

        // Secure typing, on the last page: on for this sitting of the
        // keyboard, every key still arrives, and off again.
        let secure = bar.key("secureTyping")
        bar.bringIntoView(secure)
        XCTAssertEqual(secure.value as? String, "off")
        secure.tap()
        XCTAssertEqual(secure.value as? String, "on")
        XCTAssertTrue(bar.bar.exists, "the bar went away with secure typing")
        XCTAssertEqual(log().focus, "systemKeyboard")
        app.typeText("x")
        seen = logWith(words: 26)
        XCTAssertEqual(Array(seen.words.dropFirst(24)), ["K+78", "K-78"])
        secure.tap()
        XCTAssertEqual(secure.value as? String, "off")

        seen = log()
        XCTAssertEqual(seen.typedText, "Hi!Ax")
        XCTAssertEqual(seen.keysLeftDown, [])
        XCTAssertEqual(seen.words.count, 26, "something else was sent: \(seen.words)")
    }

    /// U4. An armed Command goes down before one click on the canvas and
    /// comes up after it.
    func testAnArmedCommandWrapsOneClick() throws {
        launchMonitor()
        raiseKeyboard()
        let command = keyBar.key("command")
        command.tap()
        XCTAssertEqual(command.value as? String, "on for the next key")
        XCTAssertEqual(log().words, [], "nothing is sent for a modifier that is only armed")

        // A tap on the canvas's centre: above the bar, and on the remote
        // picture, which is centred in the canvas. The monitor signs in the
        // way a Mac does, so its canvas is a trackpad and the tap clicks
        // where the pointer is; in Touch mode it would click where it landed,
        // after a move there. Either way the click is inside the key.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        var seen = logWith(words: 4)
        // Whatever is still on its way.
        usleep(400_000)
        seen = log()
        let down = try XCTUnwrap(seen.words.firstIndex(of: "K+ffeb"), "Command never went down: \(seen.words)")
        let up = try XCTUnwrap(seen.words.firstIndex(of: "K-ffeb"), "Command never came up: \(seen.words)")
        // Between the key's down and its up: the press, then the release.
        let between = MonitorInputLog(value: "| " + seen.words[(down + 1)..<up].joined(separator: " "))
        XCTAssertEqual(between.words.count, 2, "\(seen.words)")
        XCTAssertEqual(between.pointers.map(\.buttons), [1, 0], "\(seen.words)")
        // Before it, at most the move to the place; after it, nothing.
        let before = MonitorInputLog(value: "| " + seen.words[..<down].joined(separator: " "))
        XCTAssertLessThanOrEqual(before.words.count, 1, "\(seen.words)")
        XCTAssertEqual(before.pointers.map(\.buttons), Array(repeating: 0, count: before.words.count), "\(seen.words)")
        XCTAssertEqual(up, seen.words.count - 1, "something was sent after the key came up: \(seen.words)")
        XCTAssertEqual(Set(seen.pointers.map { "\($0.x),\($0.y)" }).count, 1, "one click, at one place: \(seen.words)")
        XCTAssertEqual(seen.keys.count, 2, "\(seen.words)")
        XCTAssertEqual(command.value as? String, "off", "used up by the click")
        XCTAssertEqual(seen.keysLeftDown, [])
    }

    /// Touch mode: a finger held still for about a second is one right click.
    /// It was a left click too when it lifted, on the menu the right click
    /// had just opened. A quick tap is still a left click.
    func testAHeldPressInTouchModeIsOneRightClickAndNothingElse() throws {
        launchMonitor()
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on")
        pick("Touch")
        XCTAssertEqual(canvas.value as? String, "Touch")
        let place = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))

        var count = 0
        for duration in [0.7, 0.9, 1.3] {
            place.press(forDuration: duration)
            _ = logWith(words: count + 3)
            // Whatever the lifted finger would still send.
            usleep(600_000)
            let sent = Array(log().pointers.dropFirst(count))
            XCTAssertEqual(sent.map(\.buttons), [0, 4, 0], "a press of \(duration) s: \(log().words)")
            count += sent.count
        }
        place.tap()
        _ = logWith(words: count + 3)
        usleep(600_000)
        XCTAssertEqual(log().pointers.dropFirst(count).map(\.buttons), [0, 1, 0], "a tap: \(log().words)")
    }

    /// The last thing every way out of typing sends is the release of a
    /// Command that was locked on the bar: hiding the keyboard, View Only,
    /// Back to Sessions, and leaving the app. With the keyboard gone there
    /// would be no bar to unlock it on.
    func testEveryWayOutLetsGoOfALockedCommand() throws {
        launchMonitor()
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on")
        let command = keyBar.key("command")

        /// The keyboard up and Command locked: down on the host.
        func lockCommand(_ way: String) {
            if !keyBar.bar.exists {
                keyboardItem.tap()
                XCTAssertTrue(keyBar.bar.waitForExistence(timeout: 5), "no key bar, before \(way)")
            }
            XCTAssertTrue(waitForFocus("systemKeyboard"), "before \(way): \(log().focus ?? "nil")")
            XCTAssertTrue(keyBar.lock(command), "Command did not lock, before \(way)")
            XCTAssertEqual(log().keysLeftDown, [0xFFEB], "before \(way): \(log().words)")
        }
        /// And now up again, once.
        func assertReleased(after way: String) {
            let deadline = Date().addingTimeInterval(5)
            while log().keysLeftDown != [], Date() < deadline { usleep(100_000) }
            let seen = log()
            XCTAssertEqual(seen.keysLeftDown, [], "\(way) left Command down: \(seen.words)")
            XCTAssertEqual(seen.words.last, "K-ffeb", "\(way): \(seen.words)")
            XCTAssertEqual(seen.words.filter { $0 == "K+ffeb" }.count, seen.words.filter { $0 == "K-ffeb" }.count)
        }

        lockCommand("the hide key")
        let hide = keyBar.key("hideKeyboard")
        keyBar.bringIntoView(hide)
        hide.tap()
        assertReleased(after: "the hide key")
        XCTAssertTrue(waitForFocus("hardwareKeys"))

        lockCommand("the pill's keyboard item")
        keyboardItem.tap()
        assertReleased(after: "the pill's keyboard item")

        lockCommand("View Only")
        pick("View Only")
        assertReleased(after: "View Only")
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on again")

        lockCommand("Back to Sessions")
        closeItem.tap()
        let back = app.buttons["Back to Sessions"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the Close menu")
        back.tap()
        XCTAssertTrue(app.buttons["Close Monitor"].firstMatch.waitForExistence(timeout: 5), "not back on the list")
        // The record is read once the Monitor is open again: opening it
        // sends nothing.
        app.staticTexts[Self.monitorName].firstMatch.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the Monitor did not come back")
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 5), "not the monitor that was left")
        assertReleased(after: "Back to Sessions")
        XCTAssertEqual(log().connections, 1)

        lockCommand("leaving the app")
        XCUIDevice.shared.press(.home)
        // Away from the front, in the background or suspended already. By an
        // expectation: the app's state only moves on while XCTest's run loop
        // runs, which a loop that sleeps keeps from happening.
        let away = NSPredicate { app, _ in (app as? XCUIApplication)?.state != .runningForeground }
        expectation(for: away, evaluatedWith: app)
        waitForExpectations(timeout: 30)
        app.activate()
        XCTAssertTrue(pill.waitForExistence(timeout: 30), "the Monitor is not in front")
        assertReleased(after: "leaving the app")
        // A stay of more than five seconds pauses the monitor, and then
        // there is no key bar to ask.
        if command.exists {
            XCTAssertEqual(command.value as? String, "off", "nothing is locked on the bar either")
        }
    }

    /// The connection drops while one of the pill's menus is open, and the
    /// item goes away with it, so the menu never says that it closed. The
    /// keys, which were given up for the menu, come back all the same.
    func testHardwareKeysComeBackWhenAMenusItemGoesAwayWithTheConnection() throws {
        launchMonitor()
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on")
        XCTAssertTrue(waitForFocus("hardwareKeys"), "\(log().focus ?? "nil")")

        qualityItem.tap()
        XCTAssertTrue(app.buttons["Sharp"].firstMatch.waitForExistence(timeout: 5), "the Quality menu")
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.aaroncx.aplusterminal.test.monitor-drop" as CFString), nil, nil, true)

        // The item is gone for as long as the reconnect takes (two seconds).
        var itemWentAway = false
        let deadline = Date().addingTimeInterval(10)
        while !(itemWentAway && qualityItem.exists), Date() < deadline {
            if !qualityItem.exists { itemWentAway = true }
            usleep(50_000)
        }
        XCTAssertTrue(itemWentAway, "the Quality item never went away: was the connection cut?")
        XCTAssertTrue(qualityItem.exists, "the Monitor did not come back")
        XCTAssertEqual(log().connections, 2, "the Monitor reconnects once")
        XCTAssertTrue(waitForFocus("hardwareKeys"), "nobody has the keys: \(log().focus ?? "nil")")
        XCTAssertTrue(waitForPill("resting", timeout: 6), "and the pill rests again")
    }

    /// The pill's pointer menu, opened, and one of its entries chosen.
    private func pick(_ entry: String, file: StaticString = #filePath, line: UInt = #line) {
        pointerItem.tap()
        let button = app.buttons[entry].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(entry) in the pointer menu", file: file, line: line)
        button.tap()
        // The menu closes.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.buttons["View Only"].firstMatch)
        waitForExpectations(timeout: 5)
    }

    /// The saved monitor's row in the server list, scrolled into view. Not
    /// the row of the open monitor above it, which has the same name and,
    /// beside it, the button that closes it.
    private func savedMonitorRow() -> XCUIElement? {
        let named = app.staticTexts.matching(NSPredicate(format: "label == %@", Self.monitorName))
        let closeButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Close Monitor"))
        for _ in 0..<12 {
            let closing = closeButtons.allElementsBoundByIndex.filter(\.exists).map(\.frame.midY)
            for row in named.allElementsBoundByIndex where row.exists && row.isHittable {
                let frame = row.frame
                if !closing.contains(where: { abs($0 - frame.midY) < 24 }) { return row }
            }
            app.swipeUp(velocity: .slow)
        }
        return nil
    }

    /// U5. The pointer item is the Control switch and the pointer mode: a
    /// monitor that signs in the way a Mac does starts as a trackpad, Touch
    /// acts where a finger lands, two fingers right-click, View Only sends
    /// nothing, and the mode is saved with the monitor without reconnecting.
    func testTouchTrackpadAndViewOnlyActOnTheCanvasAsTheyAreNamed() throws {
        launchMonitor()
        XCTAssertEqual(canvas.value as? String, "View only")
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on")
        // The Mac login's default: the canvas is a trackpad.
        XCTAssertEqual(pointerItem.label, "Pointer Mode")
        XCTAssertEqual(pointerItem.value as? String, "Trackpad")
        XCTAssertEqual(canvas.value as? String, "Trackpad")

        // The menu: the two modes, the one in effect ticked, and View Only.
        pointerItem.tap()
        XCTAssertTrue(app.buttons["View Only"].firstMatch.waitForExistence(timeout: 5), "the pointer menu")
        XCTAssertTrue(app.buttons["Trackpad"].firstMatch.isSelected, "the mode in effect is ticked")
        XCTAssertFalse(app.buttons["Touch"].firstMatch.isSelected)
        XCTAssertEqual(app.keyboards.count, 0, "the menu brought a keyboard up")
        app.buttons["Touch"].firstMatch.tap()
        let menuGone = NSPredicate(format: "exists == false")
        expectation(for: menuGone, evaluatedWith: app.buttons["View Only"].firstMatch)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(pointerItem.value as? String, "Touch")
        XCTAssertEqual(canvas.value as? String, "Touch")
        XCTAssertTrue(waitForFocus("hardwareKeys"), "the keys go back to the host after a menu: \(log().focus ?? "nil")")
        XCTAssertEqual(log().words, [], "choosing a mode sent input")

        // Touch: a tap clicks where it lands. The canvas's centre is the
        // middle of the 1280 by 800 screen.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        var seen = logWith(words: 3)
        XCTAssertEqual(seen.words.count, 3, "\(seen.words)")
        XCTAssertEqual(seen.pointers.map(\.buttons), [0, 1, 0], "a move, the press, the release: \(seen.words)")
        for pointer in seen.pointers {
            XCTAssertEqual(Double(pointer.x), 640, accuracy: 2, "\(seen.words)")
            XCTAssertEqual(Double(pointer.y), 400, accuracy: 2, "\(seen.words)")
        }

        // Two fingers: a right click under the middle of them, and no left one.
        canvas.twoFingerTap()
        seen = logWith(words: 5)
        XCTAssertEqual(seen.words.count, 5, "\(seen.words)")
        let right = Array(seen.pointers.dropFirst(3))
        XCTAssertEqual(right.map(\.buttons), [4, 0], "the right button down and up: \(seen.words)")
        for pointer in right {
            XCTAssertEqual(Double(pointer.x), 640, accuracy: 40, "\(seen.words)")
            XCTAssertEqual(Double(pointer.y), 400, accuracy: 40, "\(seen.words)")
        }

        // Trackpad: a finger moves the pointer from where it is, and a tap
        // clicks where the pointer is, not where the finger is.
        pick("Trackpad")
        XCTAssertEqual(pointerItem.value as? String, "Trackpad")
        XCTAssertEqual(canvas.value as? String, "Trackpad")
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6))
        let to = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        seen = logWith(words: 7)
        usleep(500_000)
        seen = log()
        let moves = Array(seen.pointers.dropFirst(5))
        XCTAssertGreaterThan(moves.count, 1, "the drag did not move the pointer: \(seen.words)")
        XCTAssertEqual(Set(moves.map(\.buttons)), [0], "a finger on a trackpad holds no button: \(seen.words)")
        let start = try XCTUnwrap(moves.first), end = try XCTUnwrap(moves.last)
        // From where the pointer was (the right click), not from under the finger.
        XCTAssertEqual(Double(start.x), Double(right[1].x), accuracy: 12, "\(seen.words)")
        XCTAssertEqual(Double(start.y), Double(right[1].y), accuracy: 12, "\(seen.words)")
        XCTAssertGreaterThan(end.x, start.x, "the pointer follows the finger to the right: \(seen.words)")
        XCTAssertGreaterThan(end.y, start.y, "and down: \(seen.words)")
        let wordsAfterDrag = seen.words.count

        // A tap far from there, near the top right of the picture.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.42)).tap()
        seen = logWith(words: wordsAfterDrag + 2)
        XCTAssertEqual(seen.words.count, wordsAfterDrag + 2, "\(seen.words)")
        let click = Array(seen.pointers.suffix(2))
        XCTAssertEqual(click.map(\.buttons), [1, 0], "the press and the release: \(seen.words)")
        for pointer in click {
            XCTAssertEqual(pointer.x, end.x, "the click is where the pointer was: \(seen.words)")
            XCTAssertEqual(pointer.y, end.y, "the click is where the pointer was: \(seen.words)")
        }
        // Under the finger was another place altogether (about 1088, 177).
        XCTAssertGreaterThan(abs(Double(end.x) - 1088), 100, "the pointer happened to be under the tap: \(seen.words)")

        // View Only: nothing a touch does reaches the host, and no keyboard.
        pick("View Only")
        XCTAssertEqual(pointerItem.label, "Enable Control")
        XCTAssertEqual(canvas.value as? String, "View only")
        XCTAssertFalse(keyboardItem.exists, "no keyboard item while view-only")
        let wordsBefore = log().words.count
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55)).tap()
        usleep(500_000)
        XCTAssertEqual(log().words.count, wordsBefore, "a view-only monitor sent input: \(log().words)")

        // Left, and opened again from its saved entry in the server list:
        // the same connection, in the mode that was saved.
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2))
        // View Only took its menu away while it was open: the keys must not
        // wait for that menu to close.
        XCTAssertTrue(waitForFocus("hardwareKeys"), "Control is on again and nobody has the keys: \(log().focus ?? "nil")")
        pick("Touch")
        XCTAssertEqual(log().connections, 1)
        closeItem.tap()
        let back = app.buttons["Back to Sessions"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the Close menu")
        back.tap()
        XCTAssertTrue(app.buttons["Close Monitor"].firstMatch.waitForExistence(timeout: 5), "the monitor left the list")
        let saved = try XCTUnwrap(savedMonitorRow(), "the saved monitor's row is not in the server list")
        saved.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the Monitor did not open again")
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 5), "not the monitor that was left: Control is off")
        XCTAssertEqual(log().connections, 1, "the monitor connected again: its saved entry and its own differ")
        XCTAssertEqual(pointerItem.value as? String, "Touch", "the saved mode")
        XCTAssertEqual(canvas.value as? String, "Touch")
    }

    /// Whether a key of the strip is in view: wholly on screen, and not
    /// paged away behind the ten fixed keys.
    private func shows(_ element: XCUIElement, on screen: CGRect) -> Bool {
        element.exists && screen.contains(settledFrame(of: element)) && element.isHittable
    }

    private func shows(_ key: String, of bar: MonitorKeyBar, on screen: CGRect) -> Bool {
        shows(bar.key(key), on: screen)
    }

    private static let fixedKeys = ["esc", "tab", "control", "option", "command", "shift", "left", "down", "up", "right"]

    /// U8, upright. Two rows: the paged strip, and under it the ten fixed
    /// keys on the keyboard's own ten columns. The canvas ends above the bar.
    func testTheBarHasTwoRowsOnTheKeyboardsColumnsInPortrait() throws {
        launchMonitor()
        raiseKeyboard()
        let bar = keyBar
        let frame = settledFrame(of: bar.bar)
        let keys = Self.fixedKeys.map { bar.key($0).frame }
        if bar.softwareKeyboardShown {
            XCTAssertEqual(frame.height, 94, accuracy: 0.5, "two rows above the keyboard: \(frame)")
        } else {
            // Alone at the bottom: taller by the home indicator's inset.
            XCTAssertEqual(frame.maxY, window.maxY, accuracy: 0.5, "\(frame)")
            XCTAssertGreaterThan(frame.height, 94)
            XCTAssertLessThanOrEqual(frame.height, 94 + 40)
        }
        // The fixed row is the lower one, and its keys are the keyboard's
        // ten columns: equal widths, side by side, across the bar.
        for key in keys {
            XCTAssertEqual(key.width, keys[0].width, accuracy: 0.5, "\(keys)")
            XCTAssertEqual(key.maxY, frame.minY + 89, accuracy: 0.5, "\(keys)")
        }
        for (left, right) in zip(keys, keys.dropFirst()) {
            XCTAssertEqual(left.maxX, right.minX, accuracy: 0.5, "\(keys)")
        }
        // Across the bar, a few points in from each side like the keyboard's
        // own keys.
        XCTAssertEqual(keys[9].maxX, frame.maxX - (keys[0].minX - frame.minX), accuracy: 0.5, "\(keys)")
        XCTAssertLessThan(keys[0].minX - frame.minX, 8, "\(keys)")
        XCTAssertLessThan(bar.shortcut("copy").frame.maxY, keys[0].minY + 0.5, "the strip is the upper row")
        XCTAssertEqual(settledFrame(of: canvas).maxY, frame.minY, accuracy: 0.5)
    }

    /// U8, turned. One row in landscape: the fixed keys, then the strip.
    /// The canvas ends above the bar, and the keyboard survives the turn.
    func testTheBarHasOneRowInLandscape() throws {
        try assertOneRowInLandscape()
    }

    /// The same with a hardware keyboard: the bar is alone at the bottom.
    /// On iOS 26 it once kept the two rows of the portrait bar there, in the
    /// height of one, because its content was drawn before the new layout
    /// was stored.
    func testTheBarAloneHasOneRowInLandscape() throws {
        app.launchEnvironment["APLUSTERMINAL_TEST_NO_SYSTEM_KEYBOARD"] = "1"
        try assertOneRowInLandscape()
        XCTAssertFalse(keyBar.softwareKeyboardShown, "this is the bar without a keyboard")
    }

    private func assertOneRowInLandscape() throws {
        // Whatever happens below, the next test starts upright.
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }
        launchMonitor()
        raiseKeyboard()
        let bar = keyBar
        XCTAssertEqual(bar.page, "1 of 4")
        // The drag is aimed at where the bar is: not while it still rises.
        _ = settledFrame(of: bar.bar)
        bar.pageStrip()
        XCTAssertTrue(waitUntil { shows("fn", of: bar, on: window) }, "the strip did not page")
        XCTAssertEqual(bar.page, "2 of 4")

        // A simulator can stop turning apps altogether until it is
        // restarted (seen once on iOS 26.5, after the app had crashed while
        // a system permission prompt was up). That fails here too, and the
        // message says what was on screen.
        XCTAssertTrue(turn(to: .landscapeLeft) { self.app.frame.width > self.app.frame.height },
                      "the app did not turn: app \(app.frame), bar \(bar.bar.frame), windows \(windowFrames)")
        let screen = app.frame
        // The keys take their landscape size a moment after the app has
        // turned. Whether they do is asserted below, key by key.
        _ = waitUntil { bar.key("right").frame.width < 50 }
        var frame = settledFrame(of: bar.bar)
        let keys = Self.fixedKeys.map { bar.key($0).frame }
        if bar.softwareKeyboardShown {
            XCTAssertEqual(frame.height, 52, accuracy: 0.5, "one row above the keyboard: \(frame)")
        } else {
            XCTAssertEqual(frame.maxY, screen.maxY, accuracy: 0.5, "\(frame)")
            XCTAssertGreaterThan(frame.height, 52)
            XCTAssertLessThanOrEqual(frame.height, 52 + 40)
        }
        XCTAssertEqual(frame.width, screen.width, accuracy: 0.5, "the bar runs edge to edge: \(frame)")
        for key in keys {
            XCTAssertEqual(key.width, 44, accuracy: 0.5, "\(keys)")
            XCTAssertEqual(key.maxY, frame.minY + 50, accuracy: 0.5, "\(keys)")
        }
        // Inside the side insets, and the strip follows the fixed keys in
        // the same row.
        XCTAssertGreaterThan(keys[0].minX, 0, "the first key is under the Dynamic Island's side: \(keys[0])")
        let fn = bar.key("fn").frame
        XCTAssertGreaterThanOrEqual(fn.minX, keys[9].maxX - 0.5, "\(fn)")
        XCTAssertEqual(fn.midY, keys[9].midY, accuracy: 0.5, "one row: \(fn) beside \(keys[9])")
        let canvasFrame = settledFrame(of: canvas)
        XCTAssertEqual(canvasFrame.maxY, frame.minY, accuracy: 0.5, "the canvas \(canvasFrame) does not end at the bar \(frame)")
        XCTAssertEqual(canvasFrame.width, screen.width, accuracy: 0.5)
        // The strip shows the keys it showed before the turn, the function
        // keys, and the dots say the page it shows.
        XCTAssertTrue(shows("fn", of: bar, on: screen), "fn is not in view: \(bar.key("fn").frame)")
        XCTAssertFalse(shows(bar.shortcut("copy"), on: screen), "the strip is back on its first page")
        XCTAssertEqual(bar.page, "3 of 7")

        // And upright again: two rows.
        XCTAssertTrue(turn(to: .portrait) { self.app.frame.height > self.app.frame.width },
                      "the app did not turn back: app \(app.frame), bar \(bar.bar.frame), windows \(windowFrames)")
        frame = settledFrame(of: bar.bar)
        XCTAssertEqual(bar.key("esc").frame.maxY, frame.minY + 89, accuracy: 0.5, "two rows again")
        XCTAssertTrue(shows("fn", of: bar, on: app.frame), "fn is not in view: \(bar.key("fn").frame)")
        XCTAssertEqual(bar.page, "2 of 4")
        // A page the user goes to now is kept as well, and the strip starts
        // from its first page when the keyboard comes up again.
        bar.pageStrip()
        XCTAssertEqual(bar.page, "3 of 4")
        keyboardItem.tap()
        XCTAssertTrue(waitForFocus("hardwareKeys"), "the keyboard did not go: \(log().focus ?? "nil")")
        keyboardItem.tap()
        XCTAssertTrue(waitForFocus("systemKeyboard"), "the keyboard did not come back: \(log().focus ?? "nil")")
        XCTAssertTrue(shows(bar.shortcut("copy"), on: app.frame), "not the first page: \(bar.shortcut("copy").frame)")
        XCTAssertEqual(bar.page, "1 of 4")
        XCTAssertEqual(settledFrame(of: canvas).maxY, frame.minY, accuracy: 0.5)
        XCTAssertEqual(log().focus, "systemKeyboard", "the keyboard survives a rotation")
    }
}

// MARK: - The laptop pose (U11 to U17, U19)

/// The iPhone Duo laptop pose through the fold seam (`APLUSTERMINAL_TEST_DUO_FOLD`),
/// which fabricates a 40-point band across the middle of the window on any
/// simulator: the remote screen above it, the drawn keyboard and its
/// trackpad below it (`MonitorDeck`). `APLUSTERMINAL_TEST_DUO_FOLD_FLIPS_MS`
/// makes the app fold or unfold itself, once for each number, that long
/// after a key went down on the recording backend: XCUITest cannot fold a
/// phone, and while it presses a key it can do nothing else. Nothing here
/// turns the device, and a modifier is never assumed to lock on the first
/// double tap: its value is read, and the taps made again.
extension MonitorInputUITests {
    private var deck: MonitorDeck { MonitorDeck(app: app) }

    /// The seam's band: 40 points across the middle of the window.
    private var band: CGRect {
        let window = self.window
        return CGRect(x: window.minX, y: window.midY - 20, width: window.width, height: 40)
    }

    /// Launches into the pose (or flat, `start`), with the app folding
    /// itself `flips` times, and waits for the recording monitor.
    private func launchPose(start: String = "laptop", flips: String? = nil,
                            file: StaticString = #filePath, line: UInt = #line) {
        app.launchEnvironment["APLUSTERMINAL_TEST_DUO_FOLD"] = start
        if let flips { app.launchEnvironment["APLUSTERMINAL_TEST_DUO_FOLD_FLIPS_MS"] = flips }
        launchMonitor(file: file, line: line)
    }

    /// Waits until the probe says the pose is `pose` ("under", "beside" or
    /// "none").
    private func waitForPose(_ pose: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if log().pose == pose { return true }
            usleep(100_000)
        }
        return log().pose == pose
    }

    /// "Turn On Control", in the trackpad's place while view-only.
    private func turnOnControlOnTheDeck(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(deck.enableControl.waitForExistence(timeout: 5), "no Turn On Control below the fold",
                      file: file, line: line)
        deck.enableControl.tap()
        XCTAssertTrue(deck.trackpad.waitForExistence(timeout: 5), "Control on shows the trackpad", file: file, line: line)
        XCTAssertTrue(waitForFocus("hardwareKeys"), "the keys' focus is \(log().focus ?? "nil")", file: file, line: line)
    }

    /// Neither the system keyboard nor its key bar, and the keys go to the
    /// view that raises none. The simulator can behave as if a hardware
    /// keyboard were connected, so the probe's focus is asked as well.
    private func assertNoSystemKeyboard(_ what: String, focus: String = "hardwareKeys",
                                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(keyBar.softwareKeyboardShown, "a software keyboard: \(what)", file: file, line: line)
        XCTAssertFalse(keyBar.bar.exists, "the key bar: \(what)", file: file, line: line)
        XCTAssertEqual(log().focus, focus, what, file: file, line: line)
    }

    /// The words since the first `count`, once at least `expected` of them,
    /// repeats taken out, have arrived and nothing more came for half a
    /// second.
    private func words(since count: Int, expecting expected: Int, timeout: TimeInterval = 10) -> [String] {
        let deadline = Date().addingTimeInterval(timeout)
        var seen = log()
        var quietSince = Date()
        var last = seen.words.count
        while Date() < deadline {
            let new = MonitorDeckCaps.withoutRepeats(Array(seen.words.dropFirst(count)))
            if new.count >= expected, Date().timeIntervalSince(quietSince) >= 0.5 { break }
            usleep(100_000)
            seen = log()
            if seen.words.count != last {
                last = seen.words.count
                quietSince = Date()
            }
        }
        MonitorDeck.assertRoom(in: seen)
        return Array(seen.words.dropFirst(count))
    }

    /// U11. View-only in the pose: the remote screen ends at the band, every
    /// cap and the notice are below it, nothing is on it, and nothing leaves
    /// the window. A dimmed key sends nothing. "Turn On Control" brings the
    /// trackpad, gives the keys to the view that raises no keyboard, and
    /// neither the pill nor anything else offers the system keyboard.
    func testTheLaptopPoseDrawsItsKeyboardBelowTheFoldAndNeverTheSystems() throws {
        launchPose()
        XCTAssertTrue(waitForPose("under"), "the pose: \(log().pose ?? "nil")")
        let window = self.window
        guard window.width >= 389 else {
            XCTFail("the window is \(window.width) points wide: the drawn keyboard fits the seam's band from 389")
            return
        }
        let band = self.band
        XCTAssertTrue(deck.deck.waitForExistence(timeout: 5), "no drawn keyboard below the fold")
        let canvasFrame = settledFrame(of: canvas)
        XCTAssertGreaterThanOrEqual(canvasFrame.minY, window.minY, "\(canvasFrame)")
        XCTAssertEqual(canvasFrame.width, window.width, accuracy: 0.5, "\(canvasFrame)")
        XCTAssertEqual(canvasFrame.maxY, band.minY, accuracy: 0.5, "the canvas \(canvasFrame) ends at the band \(band)")
        let frames = deck.frames()
        XCTAssertEqual(frames.count, 78, "every cap: \(frames.keys.sorted())")
        for (id, frame) in frames {
            XCTAssertGreaterThanOrEqual(frame.minY, band.maxY - 0.5, "\(id) \(frame) is on the band or above it")
            XCTAssertTrue(window.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(id) \(frame) leaves the window")
        }
        let notice = settledFrame(of: deck.enableControl)
        XCTAssertGreaterThanOrEqual(notice.minY, band.maxY, "Turn On Control \(notice) is not below the band")
        XCTAssertTrue(window.contains(notice), "\(notice)")
        let pillFrame = settledPillFrame()
        XCTAssertLessThanOrEqual(pillFrame.maxY, band.minY + 0.5, "the pill \(pillFrame) is not above the fold")
        XCTAssertTrue(window.contains(pillFrame), "the pill is not wholly on screen: \(pillFrame)")
        XCTAssertFalse(keyboardItem.exists, "no keyboard item while view-only")

        // Dimmed: a key does nothing.
        deck.tap("key.a", in: frames)
        usleep(500_000)
        XCTAssertEqual(log().words, [], "a dimmed key sent something")
        XCTAssertEqual(log().focus, "none")

        turnOnControlOnTheDeck()
        let trackpad = settledFrame(of: deck.trackpad)
        XCTAssertGreaterThanOrEqual(trackpad.minY, band.maxY, "the trackpad \(trackpad) is not below the band")
        XCTAssertTrue(window.contains(trackpad), "\(trackpad)")
        XCTAssertFalse(deck.enableControl.exists, "the notice stayed")
        XCTAssertFalse(keyboardItem.exists, "the pill offers the system keyboard in the pose")
        // Nothing of the deck that raised the system keyboard over the fold.
        XCTAssertFalse(app.buttons["monitorTrackpad.keyboard"].exists, "the old deck's keyboard button")
        XCTAssertFalse(app.buttons["monitorInfo.enableControl"].exists, "the old deck's connection info")
        assertNoSystemKeyboard("Control on in the pose")
        XCTAssertEqual(log().pose, "under")
        XCTAssertEqual(log().words, [], "turning Control on sent input")
    }

    /// The walk of U12: every cap of `rows` that acts on the host, row by
    /// row, each row compared with the table once its words have arrived.
    private func walk(_ rows: [[MonitorDeckCaps.Cap]], _ what: String) {
        let frames = deck.frames()
        for (index, row) in rows.enumerated() {
            let before = log().words.count
            let expected = deck.press(row: row, in: frames) { value in
                XCTAssertEqual(value, "on", "\(what): Caps Lock after one press")
            }
            if row.contains(where: { $0.id == "key.capsLock" }) {
                XCTAssertEqual(deck.cap("key.capsLock").value as? String, "off", "\(what): Caps Lock after two")
            }
            let seen = words(since: before, expecting: expected.count)
            XCTAssertEqual(MonitorDeckCaps.withoutRepeats(seen), expected, "\(what), row \(index): \(seen)")
        }
    }

    /// U12. Every cap but Dictate, through the running app: for a Mac the
    /// whole shortcuts page and then the top row of the function page (the
    /// rows below are the same on both); on a second launch, for a monitor
    /// that is not a Mac, the top and the bottom rows. Modifiers are held
    /// for 0.6 seconds. Each row sends exactly what the table says, repeats
    /// taken out; Caps Lock twice, its value read between; the Windows key
    /// and then D arrive as D under Super. Nothing is left down.
    func testEveryCapOfTheDrawnKeyboardSendsWhatTheTableSays() throws {
        launchPose()
        turnOnControlOnTheDeck()
        walk(MonitorDeckCaps.rows(pc: false, functionPage: false), "a Mac, shortcuts")
        deck.tap("key.rowSwitch", in: deck.frames())
        XCTAssertTrue(deck.cap("key.f1").waitForExistence(timeout: 5), "the row switch did not turn the page")
        walk([MonitorDeckCaps.rows(pc: false, functionPage: true)[0]], "a Mac, F1 to F12")
        XCTAssertEqual(log().keysLeftDown, [], "\(log().words)")

        app.terminate()
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_SERVER"] =
            #"{"name":"Recorder PC","host":"127.0.0.1","port":1,"username":"","auth":"none"}"#
        launchPose()
        turnOnControlOnTheDeck()
        let pc = MonitorDeckCaps.rows(pc: true, functionPage: false)
        walk([pc[0], pc[5]], "a PC")
        XCTAssertEqual(log().keysLeftDown, [], "\(log().words)")
    }

    /// U13. A held arrow repeats, and stops when the finger lifts.
    func testAHeldArrowRepeatsAndStopsAtTheLift() throws {
        launchPose()
        turnOnControlOnTheDeck()
        deck.press("key.left", in: deck.frames(), for: 1.5)
        let lifted = log().words.count
        usleep(1_000_000)
        let seen = log()
        XCTAssertGreaterThanOrEqual(seen.words.filter { $0 == "K+ff51" }.count, 4, "at least three repeats: \(seen.words)")
        XCTAssertEqual(seen.words.last, "K-ff51", "\(seen.words)")
        XCTAssertEqual(seen.words.count, lifted, "something was sent after the lift: \(seen.words)")
        XCTAssertEqual(Set(seen.words), ["K+ff51", "K-ff51"], "\(seen.words)")
        XCTAssertEqual(seen.keysLeftDown, [])
    }

    /// U14. A held on the drawn keys, and the app unfolds under it 650 ms
    /// after its down: the deck leaves the screen, A comes up while the
    /// finger is still there, and the finger's own lift sends nothing.
    func testAnUnfoldUnderAHeldKeyLetsItGo() throws {
        launchPose(flips: "650")
        turnOnControlOnTheDeck()
        deck.press("key.a", in: deck.frames(), for: 2)
        let lifted = log().words.count
        usleep(1_000_000)
        let seen = log()
        XCTAssertEqual(seen.pose, "none", "the app did not unfold")
        XCTAssertEqual(seen.words.last, "K-61", "\(seen.words)")
        let downs = seen.words.filter { $0 == "K+61" }.count
        // A hold that nobody ended has 17 downs in two seconds.
        XCTAssertGreaterThanOrEqual(downs, 1, "\(seen.words)")
        XCTAssertLessThan(downs, 10, "A was not let go at the unfold: \(seen.words)")
        XCTAssertEqual(seen.words.count, lifted, "something was sent after the lift: \(seen.words)")
        XCTAssertEqual(seen.keysLeftDown, [], "\(seen.words)")
        XCTAssertEqual(seen.connections, 1)
        assertNoSystemKeyboard("after an unfold with no keyboard wanted")
    }

    /// U15. The trackpad below the fold moves the pointer with no button and
    /// clicks where the pointer is, in Trackpad mode and in Touch mode alike;
    /// an armed Command goes down around its click.
    func testTheTrackpadBelowTheFoldMovesClicksAndTakesAnArmedCommand() throws {
        launchPose()
        turnOnControlOnTheDeck()
        let pad = deck.trackpad
        for mode in ["Trackpad", "Touch"] {
            if mode == "Touch" {
                pick("Touch")
                XCTAssertTrue(waitForFocus("hardwareKeys"), "\(log().focus ?? "nil")")
            }
            XCTAssertEqual(pointerItem.value as? String, mode)
            let before = log().pointers.count
            let from = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            let to = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
            usleep(600_000)
            let moves = Array(log().pointers.dropFirst(before))
            XCTAssertGreaterThan(moves.count, 1, "\(mode): the drag did not move the pointer: \(log().words)")
            XCTAssertEqual(Set(moves.map(\.buttons)), [0], "\(mode): a finger on a trackpad holds no button")
            let end = try XCTUnwrap(moves.last)
            XCTAssertGreaterThan(end.x, try XCTUnwrap(moves.first).x, "\(mode): the pointer follows the finger")

            let count = log().words.count
            pad.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.3)).tap()
            let click = MonitorInputLog(value: "| " + words(since: count, expecting: 2).joined(separator: " "))
            XCTAssertEqual(click.pointers.map(\.buttons), [1, 0], "\(mode): \(click.words)")
            for pointer in click.pointers {
                XCTAssertEqual(pointer.x, end.x, "\(mode): the click is where the pointer was: \(click.words)")
                XCTAssertEqual(pointer.y, end.y, "\(mode): the click is where the pointer was: \(click.words)")
            }
            usleep(600_000)
        }

        // Command armed on the drawn keys, then a tap on the trackpad.
        let command = deck.cap("key.leftCommand")
        XCTAssertTrue(deck.tap("key.leftCommand", until: "on for the next key", in: deck.frames()),
                      "Command did not arm: \(String(describing: command.value)) \(log().words)")
        let count = log().words.count
        pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let seen = words(since: count, expecting: 4)
        XCTAssertEqual(seen.first, "K+ffeb", "\(seen)")
        XCTAssertEqual(seen.last, "K-ffeb", "\(seen)")
        let between = MonitorInputLog(value: "| " + seen.dropFirst().dropLast().joined(separator: " "))
        XCTAssertEqual(between.pointers.map(\.buttons), [1, 0], "Super around one click: \(seen)")
        XCTAssertEqual(between.keys, [], "\(seen)")
        XCTAssertEqual(command.value as? String, "off", "used up by the click")
        XCTAssertEqual(log().keysLeftDown, [])
    }

    /// U16. Each of the pill's menus, opened and closed in the pose with
    /// Command locked on the drawn keys: no keyboard comes up at any point,
    /// nobody has the keys while a menu is open and the view for hardware
    /// keys has them again after it, and Command stays locked throughout.
    func testThePillsMenusInThePoseBringNoKeyboardAndKeepALockedCommand() throws {
        launchPose()
        turnOnControlOnTheDeck()
        XCTAssertTrue(deck.lock("key.leftCommand"), "Command did not lock: \(String(describing: deck.cap("key.leftCommand").value))")
        XCTAssertEqual(log().keysLeftDown, [0xFFEB], "\(log().words)")
        let command = deck.cap("key.leftCommand")
        let nowhere = deck.at(band)
        for (item, entry) in [(closeItem, "Back to Sessions"), (pointerItem, "View Only"), (qualityItem, "Sharp")] {
            item.tap()
            let menuEntry = app.buttons[entry].firstMatch
            XCTAssertTrue(menuEntry.waitForExistence(timeout: 5), "the menu with \(entry)")
            XCTAssertTrue(waitForFocus("none"), "\(entry) open: \(log().focus ?? "nil")")
            assertNoSystemKeyboard("the menu with \(entry) open", focus: "none")
            XCTAssertEqual(command.value as? String, "locked", "the menu with \(entry) open")
            // Closed without a choice: a tap on the band, where nothing is.
            nowhere.tap()
            let gone = NSPredicate(format: "exists == false")
            expectation(for: gone, evaluatedWith: menuEntry)
            waitForExpectations(timeout: 5)
            XCTAssertTrue(waitForFocus("hardwareKeys"), "after the menu with \(entry): \(log().focus ?? "nil")")
            assertNoSystemKeyboard("after the menu with \(entry)")
            XCTAssertEqual(command.value as? String, "locked", "after the menu with \(entry)")
        }
        let seen = log()
        XCTAssertEqual(seen.keys, [MonitorInputLog.Key(keysym: 0xFFEB, down: true)], "\(seen.words)")
        XCTAssertEqual(seen.connections, 1)
        XCTAssertTrue(deck.tap("key.leftCommand", until: "off", in: deck.frames()), "Command did not unlock")
        XCTAssertEqual(words(since: 0, expecting: 2), ["K+ffeb", "K-ffeb"])
    }

    /// U17. Two flips. Flat, the system keyboard up, Command locked on its
    /// bar: that down folds the app. In the pose the keys go to the view that
    /// raises no keyboard, and Command is locked on the drawn keys, never up
    /// in between; C on the caps arrives under it and unfolds the app. Flat
    /// again, the keyboard and its bar are back with Command still locked.
    func testAFoldAndAnUnfoldWithTheKeyboardUpKeepALockedCommand() throws {
        launchPose(start: "flat", flips: "650,650")
        XCTAssertEqual(log().pose, "none")
        raiseKeyboard()
        // Locked once its down has reached the host, and 650 ms later the
        // bar is gone with the keyboard. Until that down nothing can fold the
        // app, so the bar's key is read only while the record does not have
        // it yet, as U19 does on the drawn keys.
        let barCommand = keyBar.key("command")
        for _ in 0..<6 where !log().words.contains("K+ffeb") {
            let value = barCommand.value as? String
            if value == "locked" { break }
            if value == "on for the next key" {
                // Armed by a double tap that came too slowly: one tap more
                // locks it within the double-tap window, or lets it go.
                barCommand.tap()
                usleep(500_000)
                continue
            }
            barCommand.doubleTap()
            usleep(200_000)
        }
        XCTAssertTrue(log().words.contains("K+ffeb"), "Command did not lock on the bar: \(log().words)")
        XCTAssertTrue(waitForPose("under"), "the lock did not fold the app: \(log().pose ?? "nil")")
        XCTAssertTrue(waitForFocus("hardwareKeys"), "\(log().focus ?? "nil")")
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: keyBar.bar)
        // One look at the screen has taken four seconds on a busy machine.
        waitForExpectations(timeout: 15)
        assertNoSystemKeyboard("folded with the keyboard up")
        let command = deck.cap("key.leftCommand")
        XCTAssertTrue(command.waitForExistence(timeout: 5), "no drawn keyboard")
        XCTAssertEqual(command.value as? String, "locked", "the bar's lock is lit on the drawn keys")
        XCTAssertEqual(log().words, ["K+ffeb"], "Command came up in between")

        deck.tap("key.c", in: deck.frames())
        XCTAssertTrue(waitForPose("none"), "C did not unfold the app: \(log().pose ?? "nil")")
        XCTAssertTrue(waitForFocus("systemKeyboard"), "the keyboard did not come back: \(log().focus ?? "nil")")
        XCTAssertTrue(keyBar.bar.waitForExistence(timeout: 5), "no key bar after the unfold")
        XCTAssertEqual(keyBar.key("command").value as? String, "locked", "Command after the unfold")
        let seen = log()
        XCTAssertEqual(seen.words, ["K+ffeb", "K+63", "K-63"], "C under Command, and Command never up")
        XCTAssertEqual(seen.connections, 1)
        keyBar.key("command").tap()
        XCTAssertEqual(words(since: 3, expecting: 1), ["K-ffeb"])
    }

    /// U19. One flip. Opened in the pose and the system keyboard never
    /// raised; Command locked on the drawn keys, and its down unfolds the
    /// app. With nothing on screen to show it any more, Command comes up, no
    /// keyboard appears, and a tap on the picture is a plain click.
    func testAnUnfoldWithNoKeyboardLetsGoOfACommandLockedOnTheDrawnKeys() throws {
        launchPose(flips: "650")
        turnOnControlOnTheDeck()
        let command = deck.cap("key.leftCommand")
        let frame = command.frame
        // Locked once its down has reached the host, and then the cap is
        // gone 650 ms later. Until that down nothing can unfold the app, so
        // the cap is there whenever the record does not have it yet.
        for _ in 0..<6 where !log().words.contains("K+ffeb") {
            if command.value as? String == "on for the next key" {
                // Armed by a double tap that came too slowly: one tap more
                // locks it within the double-tap window, or lets it go and
                // sends nothing. The record says which.
                deck.at(frame).tap()
                usleep(500_000)
                continue
            }
            deck.at(frame).doubleTap()
            usleep(200_000)
        }
        XCTAssertTrue(log().words.contains("K+ffeb"), "Command did not lock on the drawn keys: \(log().words)")
        XCTAssertTrue(waitForPose("none"), "the lock did not unfold the app: \(log().pose ?? "nil")")
        let released = words(since: 0, expecting: 2)
        XCTAssertEqual(released, ["K+ffeb", "K-ffeb"], "Command comes up with nothing to show it")
        XCTAssertTrue(waitForFocus("hardwareKeys"), "\(log().focus ?? "nil")")
        assertNoSystemKeyboard("an unfold with no keyboard wanted")

        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let seen = log()
        let tap = MonitorInputLog(value: "| " + words(since: 2, expecting: 2).joined(separator: " "))
        XCTAssertEqual(tap.keys, [], "a key around the tap: \(seen.words)")
        XCTAssertEqual(Array(tap.pointers.map(\.buttons).suffix(2)), [1, 0], "a press and a release: \(tap.words)")
        XCTAssertEqual(tap.pointers.count, tap.words.count, "\(tap.words)")
        XCTAssertLessThanOrEqual(tap.pointers.count, 3, "a move, a press and a release at most: \(tap.words)")
        XCTAssertEqual(log().keys.map(\.keysym), [0xFFEB, 0xFFEB], "the last key words are Command's")
        XCTAssertEqual(log().connections, 1)
    }
}
