import GameController
import RemoteCore
import SwiftUI
import UIKit
import XCTest
@testable import aPlusTerminal

/// The real Monitor screen in a window, with a backend that only records:
/// what the pill's keyboard item says there, and what a press on it does.
/// The rules are `RemoteKeyViewTests`' to check. This is about the lines of
/// `VNCMonitorScreen` that make the pill go by them.
@MainActor
final class MonitorKeyboardScreenTests: XCTestCase {
    /// The scene's phase, in the test's hands.
    @Observable
    final class Scene {
        var phase = ScenePhase.active
    }

    private struct Screen: View {
        let session: VNCMonitorSession
        let scene: Scene

        var body: some View {
            VNCMonitorScreen(session: session).environment(\.scenePhase, scene.phase)
        }
    }

    private let scene = Scene()
    private let backends = RecordingBackendFactory()
    private var window: UIWindow?
    private var keyWindowBefore: UIWindow?
    /// The pill as the screen last made it.
    private var pill: VNCMonitorPill?
    private var hadHardwareKeyboard = false

    override func setUp() async throws {
        try await super.setUp()
        hadHardwareKeyboard = HardwareKeyboardMonitor.shared.isConnected
        VNCMonitorPill.made = { [weak self] in self?.pill = $0 }
    }

    override func tearDown() async throws {
        VNCMonitorPill.made = nil
        pill = nil
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        keyWindowBefore?.makeKey()
        keyWindowBefore = nil
        hardwareKeyboard(attached: hadHardwareKeyboard)
        try await super.tearDown()
    }

    /// Runs the main loop until `holds` is true, ten seconds at most.
    private func wait(_ what: String, line: UInt = #line, until holds: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !holds(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(holds(), what, line: line)
    }

    /// Lets everything happen that a change has set off.
    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    /// What GameController says when the first keyboard comes or the last one
    /// goes.
    private func hardwareKeyboard(attached: Bool) {
        NotificationCenter.default.post(name: attached ? .GCKeyboardDidConnect : .GCKeyboardDidDisconnect, object: nil)
        XCTAssertEqual(HardwareKeyboardMonitor.shared.isConnected, attached)
    }

    private struct Monitor {
        let session: VNCMonitorSession
        let backend: RecordingBackend
        let capture: RemoteKeyCaptureView
        let text: RemoteTextInputView
        /// What the key bar tells the screen when the keyboard has come to
        /// rest.
        let keyboardRested: (_ underBar: Bool) -> Void
    }

    /// The Monitor, connected and with Control on, and no hardware keyboard.
    private func openMonitor() throws -> Monitor {
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: "MonitorKeyboardScreenTests")))
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: backends.make)
        let session = manager.open(server: Server(name: "studio", host: "example.invalid", port: 5900, username: "u",
                                                  kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none))
        backends.latest.comeUp()
        session.setControlEnabled(true)
        let host = UIHostingController(rootView: Screen(session: session, scene: scene)
            .environment(manager)
            .environment(ServerStore(fileURL: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)))
            .environment(PiPCoordinator(settings: settings))
            .environment(settings))
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        keyWindowBefore = windowScene.keyWindow
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window

        func keyViews(in view: UIView) -> MonitorKeyInput.Container? {
            (view as? MonitorKeyInput.Container) ?? view.subviews.lazy.compactMap(keyViews).first
        }
        wait("the view for hardware keys has the keys") { keyViews(in: host.view)?.captureView.isFirstResponder == true }
        let views = try XCTUnwrap(keyViews(in: host.view))
        let bar = try XCTUnwrap(views.textView.accessoryBar as? RemoteKeyBarHost)
        // The test speaks for the bar from here on. Whether a keyboard really
        // comes up here depends on the machine, and nothing hears of it.
        let keyboardRested = bar.onKeyboardRest
        bar.onKeyboardRest = { _ in }
        bar.onRestingLayout = { _ in }
        hardwareKeyboard(attached: false)
        return Monitor(session: session, backend: backends.latest, capture: views.captureView, text: views.textView,
                       keyboardRested: keyboardRested)
    }

    private func assertPill(offersToHide: Bool, _ what: String, line: UInt = #line) {
        wait("the pill offers to \(offersToHide ? "hide" : "show") the keyboard: \(what)", line: line) {
            pill?.keyboardUp == offersToHide
        }
    }

    private func pressKeyboardItem(line: UInt = #line) throws {
        try XCTUnwrap(pill, line: line).onKeyboard()
    }

    /// The app's own screens would hear of the keyboard that these tests
    /// bring up.
    func testNothingOfTheAppIsOnTheScreenBesideTheTests() {
        XCTAssertTrue(TestSeed.isHostOfUnitTests)
    }

    /// The software keyboard has gone and the bar is alone at the bottom: the
    /// pill says "Show Keyboard", and every press lets go of the focus and
    /// takes it anew, once. The wish was true all along, so nothing but the
    /// press itself can tell the screen to.
    func testEveryPressOnShowKeyboardRaisesItAnewWhileTheBarIsAlone() throws {
        let monitor = try openMonitor()
        assertPill(offersToHide: false, "before it was asked for")
        try pressKeyboardItem()
        XCTAssertTrue(monitor.text.isFirstResponder)
        assertPill(offersToHide: true, "on its way")
        monitor.keyboardRested(true)
        settle()
        assertPill(offersToHide: true, "under the bar")
        monitor.session.tapModifier(.command)
        monitor.session.tapModifier(.command)
        XCTAssertEqual(monitor.session.modifierStates[.command], .locked)
        _ = monitor.backend.take()

        var moves: [String] = []
        let lost = monitor.text.focusLost, taken = monitor.text.focusTaken
        monitor.text.focusLost = {
            moves.append("lost")
            lost?()
        }
        monitor.text.focusTaken = {
            moves.append("taken")
            taken?()
        }
        for press in 1...2 {
            monitor.keyboardRested(false)
            assertPill(offersToHide: false, "the bar alone, before press \(press)")
            XCTAssertTrue(monitor.text.isFirstResponder)
            moves = []
            try pressKeyboardItem()
            assertPill(offersToHide: true, "on its way after press \(press)")
            settle()
            XCTAssertEqual(moves, ["lost", "taken"], "press \(press)")
        }
        XCTAssertTrue(monitor.text.isFirstResponder)
        XCTAssertEqual(monitor.session.modifierStates[.command], .locked, "the bar shows it before and after")
        XCTAssertEqual(monitor.backend.take(), "")

        // It came up, and the next press takes it down.
        monitor.keyboardRested(true)
        settle()
        try pressKeyboardItem()
        assertPill(offersToHide: false, "hidden")
        XCTAssertTrue(monitor.capture.isFirstResponder)
    }

    /// The app is left and opened again, and the bar comes back alone.
    func testTheBarThatComesBackAloneWithTheAppIsNoKeyboard() throws {
        let monitor = try openMonitor()
        try pressKeyboardItem()
        monitor.keyboardRested(true)
        scene.phase = .inactive
        wait("the app is not in front: nobody has the keys") {
            !monitor.text.isFirstResponder && !monitor.capture.isFirstResponder
        }
        scene.phase = .active
        wait("the keyboard is still wanted") { monitor.text.isFirstResponder }
        assertPill(offersToHide: true, "on its way")
        monitor.keyboardRested(false)
        assertPill(offersToHide: false, "the bar alone")
        try pressKeyboardItem()
        XCTAssertTrue(monitor.text.isFirstResponder)
        assertPill(offersToHide: true, "raised anew")
    }

    /// With a hardware keyboard the bar alone is all there is to hide. The
    /// moment that keyboard goes, the pill offers the other one.
    func testThePillAnswersAtOnceWhenTheHardwareKeyboardGoes() throws {
        let monitor = try openMonitor()
        hardwareKeyboard(attached: true)
        try pressKeyboardItem()
        monitor.keyboardRested(false)
        settle()
        assertPill(offersToHide: true, "the bar alone is right")
        hardwareKeyboard(attached: false)
        assertPill(offersToHide: false, "it went, and no keyboard came")
        try pressKeyboardItem()
        XCTAssertTrue(monitor.text.isFirstResponder)
        assertPill(offersToHide: true, "raised anew")
    }
}
