import XCTest

/// The Monitor's Standard layout, its live keyboard and the laptop pose's
/// drawn keyboard in the App Store candidate: the same screen and the same
/// keys as in the beta app, checked in the build that ships. The beta-side suite (`MonitorInputUITests`) has
/// the rest; this one proves that nothing of it is beta-only.
///
/// Driven with no server: `APLUSTERMINAL_TEST_VNC_RECORDER=1` gives the
/// monitor a Debug-only backend that connects to nothing and records what it
/// is asked to send (`TestSeed+Monitor.swift`), read back through
/// `monitor.inputLog` (`MonitorInputLog`). Everything is set on the launched
/// app, so CI runs it.
final class AppStoreMonitorInputUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let monitorName = "Recorder Mac"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_RECORDER"] = "1"
        // The address is never used: the recording backend opens nothing.
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_SERVER"] =
            #"{"name":"\#(Self.monitorName)","host":"127.0.0.1","port":1,"username":""}"#
        app.launchEnvironment["APLUSTERMINAL_TEST_VNC_AUTOOPEN_MS"] = "1500"
        app.launchArguments = ["-monitorPillCorner", "topTrailing"]
    }

    private var pill: XCUIElement { app.descendants(matching: .any)["monitor.pill"].firstMatch }
    private var closeItem: XCUIElement { app.buttons["monitor.pill.close"].firstMatch }
    private var keyboardItem: XCUIElement { app.buttons["monitor.pill.keyboard"].firstMatch }
    private var pointerItem: XCUIElement { app.buttons["monitor.pill.pointer"].firstMatch }
    private var qualityItem: XCUIElement { app.buttons["monitor.pill.quality"].firstMatch }
    private var canvas: XCUIElement { app.descendants(matching: .any)["monitor.canvas"].firstMatch }
    private var window: CGRect { app.windows.firstMatch.frame }

    private func launchMonitor() {
        app.launch()
        // A launch has arrived without its launch environment on the
        // simulator: the monitor then never opens. Once more in that case.
        if !pill.waitForExistence(timeout: 15) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the Monitor never opened")
        XCTAssertTrue(pointerItem.waitForExistence(timeout: 10), "the recording monitor never connected")
    }

    private func log(file: StaticString = #filePath, line: UInt = #line) -> MonitorInputLog {
        guard let log = MonitorInputLog.read(from: app) else {
            XCTFail("no monitor.inputLog: did the launch get APLUSTERMINAL_TEST_VNC_RECORDER?", file: file, line: line)
            return MonitorInputLog(value: "")
        }
        return log
    }

    /// U10. The Monitor opens view-only with the pill and an edge-to-edge
    /// canvas, and with Control on the keyboard types into the host.
    func testTheMonitorOpensViewOnlyAndTheKeyboardTypesIntoTheHost() throws {
        launchMonitor()

        // As in the beta app: the way out, the Control switch and Quality,
        // and no keyboard item while view-only.
        XCTAssertEqual(closeItem.label, "Close")
        XCTAssertEqual(pointerItem.label, "Enable Control")
        XCTAssertTrue(qualityItem.exists)
        XCTAssertFalse(keyboardItem.exists, "no keyboard item while view-only")
        let canvasFrame = canvas.frame
        XCTAssertEqual(canvasFrame.minY, window.minY, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertEqual(canvasFrame.width, window.width, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertEqual(canvasFrame.height, window.height, accuracy: 0.5, "\(canvasFrame) in \(window)")
        XCTAssertFalse(app.navigationBars[Self.monitorName].exists, "the Monitor has a navigation bar")
        XCTAssertFalse(app.buttons["Done"].exists)
        XCTAssertFalse(app.buttons["Type on the Host"].exists)
        XCTAssertFalse(app.textFields.firstMatch.exists, "a text field: is a sheet up?")
        XCTAssertFalse(app.secureTextFields.firstMatch.exists, "a text field: is a sheet up?")
        XCTAssertEqual(log().focus, "none")

        // View-only: a tap on the canvas sends nothing.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(log().words, [], "a view-only monitor sent input")

        // Control on, the keyboard up with its bar, and text arrives as keys.
        pointerItem.tap()
        XCTAssertTrue(keyboardItem.waitForExistence(timeout: 2), "Control did not come on")
        keyboardItem.tap()
        let bar = MonitorKeyBar(app: app)
        XCTAssertTrue(bar.bar.waitForExistence(timeout: 5), "no key bar")
        XCTAssertTrue(bar.key("esc").exists)
        XCTAssertTrue(bar.key("command").exists, "a Mac monitor's bar has Command")
        app.typeText("Hi!")
        var seen = log()
        let deadline = Date().addingTimeInterval(5)
        while seen.words.count < 10, Date() < deadline {
            usleep(100_000)
            seen = log()
        }
        XCTAssertEqual(seen.focus, "systemKeyboard")
        XCTAssertEqual(seen.typedText, "Hi!", "\(seen.words)")
        XCTAssertEqual(seen.keysLeftDown, [], "\(seen.words)")
    }

    /// U18. The iPhone Duo laptop pose through the fold seam: the same drawn
    /// keyboard in the build that ships. "Turn On Control" below the fold,
    /// "hi" on the caps, and a held A that comes up when the finger lifts;
    /// no system keyboard and no item that would raise one.
    func testTheLaptopPoseDrawsTheSameKeyboardInTheAppStoreBuild() throws {
        app.launchEnvironment["APLUSTERMINAL_TEST_DUO_FOLD"] = "laptop"
        launchMonitor()
        var deadline = Date().addingTimeInterval(5)
        while log().pose != "under", Date() < deadline { usleep(100_000) }
        XCTAssertEqual(log().pose, "under", "the fold seam did not bring the pose")
        let deck = MonitorDeck(app: app)
        XCTAssertTrue(deck.enableControl.waitForExistence(timeout: 5), "no Turn On Control below the fold")
        deck.enableControl.tap()
        XCTAssertTrue(deck.trackpad.waitForExistence(timeout: 5), "Control on shows the trackpad")
        XCTAssertFalse(keyboardItem.exists, "the pill offers the system keyboard in the pose")
        let frames = deck.frames()
        XCTAssertEqual(frames.count, 78, "every cap: \(frames.keys.sorted())")

        deck.tap("key.h", in: frames)
        deck.tap("key.i", in: frames)
        deck.press("key.a", in: frames, for: 1)
        var seen = log()
        deadline = Date().addingTimeInterval(5)
        while seen.words.last != "K-61", Date() < deadline {
            usleep(100_000)
            seen = log()
        }
        XCTAssertEqual(MonitorDeckCaps.withoutRepeats(seen.words), ["K+68", "K-68", "K+69", "K-69", "K+61", "K-61"],
                       "\(seen.words)")
        XCTAssertEqual(seen.keysLeftDown, [], "\(seen.words)")
        XCTAssertEqual(seen.focus, "hardwareKeys")
        XCTAssertFalse(MonitorKeyBar(app: app).bar.exists, "the key bar in the pose")
        XCTAssertFalse(MonitorKeyBar(app: app).softwareKeyboardShown, "a software keyboard in the pose")
    }
}
