import RemoteCore
import UIKit
import XCTest
@testable import aPlusTerminal

/// The Monitor's two key views, the rule that says which of them has the
/// keys, the object that moves focus between them, and the rule that makes
/// a key command and its press one keystroke. What a real keyboard delivers
/// to these views is not a unit test's to say: the UI tests and
/// `docs/qa/remote-keyboard.md` have that.
@MainActor
final class RemoteKeyViewTests: XCTestCase {
    private var window: UIWindow?
    private var keyWindowBefore: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        keyWindowBefore?.makeKey()
        keyWindowBefore = nil
        try await super.tearDown()
    }

    /// The two views in a key window, wired to a focus object as
    /// `MonitorKeyInput` wires them.
    private func makeFocus() throws -> (focus: MonitorKeyboardFocus, capture: RemoteKeyCaptureView, text: RemoteTextInputView) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        keyWindowBefore = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        self.window = window
        let capture = RemoteKeyCaptureView()
        let text = RemoteTextInputView()
        window.rootViewController?.view.addSubview(capture)
        window.rootViewController?.view.addSubview(text)
        let focus = MonitorKeyboardFocus()
        focus.captureView = capture
        focus.textView = text
        capture.focusLost = { [weak focus, weak capture] in
            if let capture { focus?.viewResigned(capture) }
        }
        text.focusLost = { [weak focus, weak text] in
            if let text { focus?.viewResigned(text) }
        }
        return (focus, capture, text)
    }

    // MARK: - A9, the views

    func testTheTextViewSwitchesOffEverythingThatChangesWhatWasTyped() {
        let view = RemoteTextInputView()
        XCTAssertEqual(view.autocapitalizationType, .none)
        XCTAssertEqual(view.autocorrectionType, .no)
        XCTAssertEqual(view.spellCheckingType, .no)
        XCTAssertEqual(view.smartQuotesType, .no)
        XCTAssertEqual(view.smartDashesType, .no)
        XCTAssertEqual(view.smartInsertDeleteType, .no)
        XCTAssertEqual(view.inlinePredictionType, .no)
        XCTAssertEqual(view.mathExpressionCompletionType, .no)
        XCTAssertEqual(view.writingToolsBehavior, .none)
        XCTAssertEqual(view.keyboardType, .default, "emoji and other languages stay available")
        XCTAssertEqual(view.keyboardAppearance, .dark)
        XCTAssertEqual(view.returnKeyType, .default)
        XCTAssertFalse(view.enablesReturnKeyAutomatically, "Return is always a key")
        XCTAssertFalse(view.isSecureTextEntry, "secure typing is off until the user turns it on")
        XCTAssertTrue(view.hasText, "so the delete key always calls deleteBackward")
    }

    func testInsertedTextAndDeleteReachTheHandlers() {
        let view = RemoteTextInputView()
        var typed: [String] = []
        var deletes = 0
        view.handlers.text = { typed.append($0) }
        view.handlers.backspace = { deletes += 1 }
        view.insertText("x")
        view.insertText("two words")
        view.deleteBackward()
        XCTAssertEqual(typed, ["x", "two words"])
        XCTAssertEqual(deletes, 1)
    }

    func testTheBarIsTheTextViewsAccessoryView() {
        let view = RemoteTextInputView()
        XCTAssertNil(view.inputAccessoryView)
        let bar = UIView()
        view.accessoryBar = bar
        XCTAssertTrue(view.inputAccessoryView === bar)
        XCTAssertNil(RemoteKeyCaptureView().inputAccessoryView, "the view for hardware keys has no bar")
    }

    func testBothViewsTakeFocusDrawNothingAndLeaveThreeFingerGesturesAlone() {
        let capture = RemoteKeyCaptureView()
        let text = RemoteTextInputView()
        for view in [capture, text] {
            XCTAssertTrue(view.canBecomeFirstResponder)
            XCTAssertEqual(view.editingInteractionConfiguration, .none, "the canvas's three-finger pan")
            XCTAssertFalse(view.isUserInteractionEnabled)
            XCTAssertFalse(view.isAccessibilityElement)
        }
        // The system ties the keyboard to responders that adopt UIKeyInput.
        XCTAssertFalse((capture as UIResponder) is UIKeyInput, "this view must never raise a keyboard")
        XCTAssertTrue((text as UIResponder) is UIKeyInput)
    }

    func testResigningTellsTheOwnerAndTheFocusObject() throws {
        let (_, capture, text) = try makeFocus()
        for view in [capture, text] {
            var resigned = 0
            var lost = 0
            view.handlers.resigned = { resigned += 1 }
            view.focusLost = { lost += 1 }
            XCTAssertTrue(view.becomeFirstResponder())
            XCTAssertTrue(view.isFirstResponder)
            XCTAssertEqual(resigned, 0)
            XCTAssertTrue(view.resignFirstResponder())
            XCTAssertEqual(resigned, 1, "whatever is down is released with the keys' focus")
            XCTAssertEqual(lost, 1)
            XCTAssertFalse(view.isFirstResponder)
            // A view that has no focus has none to give up.
            view.resignFirstResponder()
            XCTAssertEqual(resigned, 1)
            XCTAssertEqual(lost, 1)
        }
    }

    func testSecureEntryIsSetAndCleared() {
        let view = RemoteTextInputView()
        view.setSecureEntry(true)
        XCTAssertTrue(view.isSecureTextEntry)
        view.setSecureEntry(true)
        XCTAssertTrue(view.isSecureTextEntry)
        view.setSecureEntry(false)
        XCTAssertFalse(view.isSecureTextEntry)
    }

    // MARK: - A10, focus

    /// F1. 64 combinations, and in the laptop pose never the system
    /// keyboard, whatever is wanted.
    func testTheFocusRuleOverEveryCombinationOfItsInputs() {
        for bits in 0..<64 {
            let connected = bits & 1 != 0
            let control = bits & 2 != 0
            let wanted = bits & 4 != 0
            let active = bits & 8 != 0
            let sheet = bits & 16 != 0
            let pose = bits & 32 != 0
            let target = MonitorKeyFocus.target(connectedOrReconnecting: connected, controlEnabled: control,
                                                keyboardWanted: wanted, laptopPose: pose, sceneActive: active,
                                                sheetPresented: sheet)
            let expected: MonitorKeyFocus = connected && control && active && !sheet
                ? (wanted && !pose ? .systemKeyboard : .hardwareKeys)
                : .none
            XCTAssertEqual(target, expected, """
                connected \(connected), Control \(control), keyboard wanted \(wanted), active \(active), \
                sheet \(sheet), laptop pose \(pose)
                """)
            if pose {
                XCTAssertNotEqual(target, .systemKeyboard, "the system keyboard in the laptop pose, \(bits)")
            }
        }
        // The five that matter most, spelled out.
        XCTAssertEqual(MonitorKeyFocus.target(connectedOrReconnecting: true, controlEnabled: false, keyboardWanted: true,
                                              laptopPose: false, sceneActive: true, sheetPresented: false),
                       .none, "view-only")
        XCTAssertEqual(MonitorKeyFocus.target(connectedOrReconnecting: true, controlEnabled: true, keyboardWanted: false,
                                              laptopPose: false, sceneActive: true, sheetPresented: false), .hardwareKeys)
        XCTAssertEqual(MonitorKeyFocus.target(connectedOrReconnecting: true, controlEnabled: true, keyboardWanted: true,
                                              laptopPose: false, sceneActive: true, sheetPresented: false), .systemKeyboard)
        XCTAssertEqual(MonitorKeyFocus.target(connectedOrReconnecting: true, controlEnabled: true, keyboardWanted: true,
                                              laptopPose: false, sceneActive: true, sheetPresented: true),
                       .none, "a sheet has the keys")
        XCTAssertEqual(MonitorKeyFocus.target(connectedOrReconnecting: true, controlEnabled: true, keyboardWanted: true,
                                              laptopPose: true, sceneActive: true, sheetPresented: false),
                       .hardwareKeys, "the pose draws its own keyboard: the wish waits for the unfold")
    }

    func testApplyMakesExactlyTheWantedViewFirstResponder() throws {
        let (focus, capture, text) = try makeFocus()
        XCTAssertEqual(focus.current, .none)

        focus.apply(.hardwareKeys)
        XCTAssertTrue(capture.isFirstResponder)
        XCTAssertFalse(text.isFirstResponder)
        XCTAssertEqual(focus.current, .hardwareKeys)

        // The swap.
        focus.apply(.systemKeyboard)
        XCTAssertFalse(capture.isFirstResponder)
        XCTAssertTrue(text.isFirstResponder)
        XCTAssertEqual(focus.current, .systemKeyboard)

        // The same again changes nothing.
        var resigned = 0
        text.handlers.resigned = { resigned += 1 }
        focus.apply(.systemKeyboard)
        XCTAssertTrue(text.isFirstResponder)
        XCTAssertEqual(resigned, 0, "a net that is cast again must not release anything")

        focus.apply(.hardwareKeys)
        XCTAssertTrue(capture.isFirstResponder)
        XCTAssertEqual(focus.current, .hardwareKeys)
        XCTAssertEqual(resigned, 1)

        focus.apply(.none)
        XCTAssertFalse(capture.isFirstResponder)
        XCTAssertFalse(text.isFirstResponder)
        XCTAssertEqual(focus.current, .none)
    }

    func testAViewOutsideAWindowIsNotRecordedAsHavingFocus() {
        let focus = MonitorKeyboardFocus()
        let capture = RemoteKeyCaptureView()
        focus.captureView = capture
        focus.apply(.hardwareKeys)
        XCTAssertFalse(capture.isFirstResponder)
        XCTAssertEqual(focus.current, .none, "tried again when the view has a window")
    }

    func testAResignationApplyDidNotStartPutsTheRecordRight() throws {
        let (focus, capture, text) = try makeFocus()

        // The text view: the keyboard was taken down by something else, so
        // it is no longer wanted, and secure typing goes with it.
        focus.keyboardWanted = true
        focus.apply(.systemKeyboard)
        focus.setSecureTyping(true)
        XCTAssertTrue(focus.secureTyping)
        XCTAssertTrue(text.isSecureTextEntry)
        text.resignFirstResponder()
        XCTAssertEqual(focus.current, .none)
        XCTAssertFalse(focus.keyboardWanted, "the next touch on the canvas must not raise it again")
        XCTAssertFalse(focus.secureTyping)
        XCTAssertFalse(text.isSecureTextEntry)

        // The capture view: the wish for a keyboard is not its to clear.
        focus.apply(.hardwareKeys)
        focus.keyboardWanted = true
        capture.resignFirstResponder()
        XCTAssertEqual(focus.current, .none)
        XCTAssertTrue(focus.keyboardWanted)
    }

    func testAResignationInsideApplyChangesNoWish() throws {
        let (focus, _, text) = try makeFocus()
        focus.keyboardWanted = true
        focus.apply(.systemKeyboard)
        XCTAssertTrue(text.isFirstResponder)

        // The dictation sheet: the keyboard is let go by apply, and comes
        // back when the sheet is gone because it is still wanted.
        focus.apply(.none)
        XCTAssertFalse(text.isFirstResponder)
        XCTAssertTrue(focus.keyboardWanted)
        XCTAssertEqual(focus.current, .none)

        // The swap to hardware keys keeps it as well.
        focus.apply(.systemKeyboard)
        focus.apply(.hardwareKeys)
        XCTAssertTrue(focus.keyboardWanted)
    }

    // MARK: - What a move of the keys' focus keeps (the laptop pose)

    /// A hardware key as a press, which UIKit hands a responder and a test
    /// cannot get from a keyboard.
    private final class ScriptedKey: UIKey {
        private let usage: UIKeyboardHIDUsage
        private let text: String

        init(_ usage: UIKeyboardHIDUsage, _ text: String) {
            self.usage = usage
            self.text = text
            super.init()
        }

        required init?(coder: NSCoder) { nil }

        override var keyCode: UIKeyboardHIDUsage { usage }
        override var characters: String { text }
        override var charactersIgnoringModifiers: String { text }
        override var modifierFlags: UIKeyModifierFlags { [] }
    }

    private final class ScriptedPress: UIPress {
        private let scripted: UIKey

        init(_ key: UIKey) {
            scripted = key
            super.init()
        }

        override var key: UIKey? { scripted }
    }

    /// What a key view tells its owner, one line per call, in order.
    private func record(_ view: RemoteKeyCaptureView, focus: MonitorKeyboardFocus) -> () -> [String] {
        var lines: [String] = []
        view.handlers.keyDown = { lines.append("down \(String($0.id.usage, radix: 16))") }
        view.handlers.keyUp = { lines.append("up \(String($0.usage, radix: 16))") }
        view.handlers.resigned = { [weak focus] in lines.append("resigned keepsInput=\(focus?.keepsInput == true)") }
        return { lines }
    }

    /// F2. A fold with the system keyboard up hands the keys from the text
    /// view to the view for hardware keys and keeps what something on screen
    /// still shows: the owner hears of the resignation while `keepsInput` is
    /// true, and the text view then sends the ups of its own keys that were
    /// down, keys first and modifiers last. Their late lifts send nothing.
    /// The wish for the keyboard is kept for the unfold.
    func testAMoveThatKeepsInputResignsWithTheFlagAndSendsTheViewsOwnUps() throws {
        let (focus, capture, text) = try makeFocus()
        focus.keyboardWanted = true
        focus.apply(.systemKeyboard)
        XCTAssertTrue(text.isFirstResponder)
        let lines = record(text, focus: focus)
        let presses = [ScriptedPress(ScriptedKey(.keyboardLeftShift, "")),
                       ScriptedPress(ScriptedKey(.keyboardA, "a")),
                       ScriptedPress(ScriptedKey(.keyboardLeftArrow, UIKeyCommand.inputLeftArrow))]
        text.pressesBegan(Set(presses), with: nil)
        XCTAssertEqual(Set(lines()), ["down e1", "down 4", "down 50"])
        let downs = lines().count

        focus.apply(.hardwareKeys, keepingInput: true)
        XCTAssertEqual(Array(lines().dropFirst(downs)), ["resigned keepsInput=true", "up 4", "up 50", "up e1"])
        XCTAssertFalse(focus.keepsInput, "only inside the apply that was told so")
        XCTAssertTrue(capture.isFirstResponder)
        XCTAssertEqual(focus.current, .hardwareKeys)
        XCTAssertTrue(focus.keyboardWanted, "the keyboard comes back after the unfold")

        text.pressesEnded(Set(presses), with: nil)
        XCTAssertEqual(lines().count, downs + 4, "the fingers' late lifts send nothing: \(lines())")
    }

    /// F3. Every other resignation is as in step 2: an apply that was not
    /// told to keep, and one that UIKit starts, both reach the owner with
    /// `keepsInput` false, and the view's own ups follow, which send nothing
    /// after a release of everything.
    func testEveryOtherResignationHasTheFlagOff() throws {
        let (focus, capture, text) = try makeFocus()
        focus.keyboardWanted = true
        focus.apply(.systemKeyboard)
        var lines = record(text, focus: focus)
        let key = ScriptedPress(ScriptedKey(.keyboardB, "b"))
        text.pressesBegan([key], with: nil)
        focus.apply(.hardwareKeys)
        XCTAssertEqual(lines(), ["down 5", "resigned keepsInput=false", "up 5"], "the keyboard put away by hand")
        XCTAssertFalse(focus.keepsInput)

        lines = record(capture, focus: focus)
        let other = ScriptedPress(ScriptedKey(.keyboardC, "c"))
        capture.pressesBegan([other], with: nil)
        XCTAssertTrue(capture.resignFirstResponder(), "UIKit takes the keys: a presentation")
        XCTAssertEqual(lines(), ["down 6", "resigned keepsInput=false", "up 6"])
        XCTAssertEqual(focus.current, .none)
        XCTAssertFalse(focus.keepsInput)
        XCTAssertTrue(focus.keyboardWanted, "the capture view's resignation is no answer about the keyboard")
    }

    /// F4. What shows the sticky modifiers: the key bar, which is up with
    /// the system keyboard, or the laptop pose's drawn keyboard while the
    /// Monitor is in front. And from that, what each move of the focus
    /// keeps: locked modifiers and text that is being typed outlive a move
    /// from one thing that shows them to another, and no other move.
    func testWhatShowsTheModifiersAndWhatEachMoveKeeps() {
        func shows(_ focus: MonitorKeyFocus, pose: Bool, front: Bool = true) -> Bool {
            MonitorKeyFocus.showsModifiers(focus, laptopPose: pose, monitorInFront: front)
        }
        for focus in [MonitorKeyFocus.none, .hardwareKeys, .systemKeyboard] {
            for pose in [false, true] {
                for front in [false, true] {
                    XCTAssertEqual(shows(focus, pose: pose, front: front),
                                   focus == .systemKeyboard || (pose && front), "\(focus), pose \(pose), front \(front)")
                }
            }
        }
        // What each move keeps, by the rule the screen calls
        // (`MonitorKeyFocus.keepsInput`): what showed the modifiers before
        // the move, and the focus, pose and front after it.
        let bar = shows(.systemKeyboard, pose: false)
        let deck = shows(.hardwareKeys, pose: true)
        let bare = shows(.hardwareKeys, pose: false)
        let moves: [(String, shownNow: Bool, next: MonitorKeyFocus, pose: Bool, front: Bool, kept: Bool)] = [
            ("a fold with the keyboard up", bar, .hardwareKeys, true, true, true),
            ("an unfold that brings the keyboard back", deck, .systemKeyboard, false, true, true),
            ("an unfold with no keyboard wanted", deck, .hardwareKeys, false, true, false),
            ("a pill menu in the pose", deck, .none, true, true, true),
            ("a pill menu in the Standard layout", bare, .none, false, true, false),
            ("the keyboard put away by hand", bar, .hardwareKeys, false, true, false),
            ("the keyboard brought up from the pill in the Standard layout, as in step 2", bare, .systemKeyboard,
             false, true, false),
            ("the app going inactive in the pose", deck, .none, true, false, false),
        ]
        for move in moves {
            let kept = MonitorKeyFocus.keepsInput(shownNow: move.shownNow, next: move.next,
                                                  laptopPose: move.pose, monitorInFront: move.front)
            XCTAssertEqual(kept, move.kept, move.0)
        }
    }

    func testSecureTypingNeedsTheSystemKeyboardAndGoesOffWithIt() throws {
        let (focus, _, text) = try makeFocus()
        focus.setSecureTyping(true)
        XCTAssertFalse(focus.secureTyping, "no keyboard is up")
        XCTAssertFalse(text.isSecureTextEntry)

        focus.apply(.hardwareKeys)
        focus.setSecureTyping(true)
        XCTAssertFalse(focus.secureTyping, "the view for hardware keys has no keyboard")

        focus.apply(.systemKeyboard)
        focus.setSecureTyping(true)
        XCTAssertTrue(focus.secureTyping)
        XCTAssertTrue(text.isSecureTextEntry)
        XCTAssertTrue(text.isFirstResponder, "switching it on does not take the keys away")
        XCTAssertEqual(focus.current, .systemKeyboard)

        // It goes off when the keyboard goes away, by whatever road.
        focus.apply(.hardwareKeys)
        XCTAssertFalse(focus.secureTyping)
        XCTAssertFalse(text.isSecureTextEntry)
        focus.apply(.systemKeyboard)
        XCTAssertFalse(focus.secureTyping, "off each time the keyboard comes up")
        focus.setSecureTyping(true)
        focus.apply(.none)
        XCTAssertFalse(focus.secureTyping)
        XCTAssertFalse(text.isSecureTextEntry)
    }

    func testTheFocusObjectKeepsWhereTheBarIs() {
        let focus = MonitorKeyboardFocus()
        XCTAssertNil(focus.barTop)
        focus.barPlaced(top: 472)
        XCTAssertEqual(focus.barTop, 472)
        focus.barPlaced(top: 190)
        XCTAssertEqual(focus.barTop, 190)
        focus.barPlaced(top: nil)
        XCTAssertNil(focus.barTop)
    }

    // MARK: - Command-period

    /// What iOS reports for the Escape key, and for Command-period.
    private let escape = UIKeyCommand.inputEscape

    private func reported(_ usage: Int, _ characters: String, _ flags: RemoteModifierFlags = []) -> RemoteKeyPress {
        .hardware(usage: usage, characters: characters, charactersIgnoringModifiers: characters, modifiers: flags)
    }

    /// Shift, Command and the period key, as iOS reports that.
    private var shiftCommandPeriod: RemoteKeyPress {
        .hardware(usage: 0x37, characters: ".", charactersIgnoringModifiers: escape, modifiers: [.shift])
    }

    func testThePeriodKeyWithEscapesCharactersIsCommandPeriod() {
        XCTAssertEqual(reported(0x37, escape),
                       RemoteKeyPress(source: .hardware, usage: 0x37, characters: ".",
                                      charactersIgnoringModifiers: ".", modifiers: [.command]))
        // With Shift held iOS says "." and names Escape in the other string
        // only. The other flags are as reported.
        XCTAssertEqual(shiftCommandPeriod,
                       RemoteKeyPress(source: .hardware, usage: 0x37, characters: ".",
                                      charactersIgnoringModifiers: ".", modifiers: [.shift, .command]))
        XCTAssertEqual(reported(0x37, escape, [.capsLock, .option]).modifiers, [.capsLock, .option, .command])
        // Were iOS ever to report the flag too, the press is the same.
        XCTAssertEqual(reported(0x37, escape, [.command]), reported(0x37, escape))
    }

    func testEveryOtherKeyIsAsReported() {
        XCTAssertEqual(reported(0x29, escape),
                       RemoteKeyPress(source: .hardware, usage: 0x29, characters: escape,
                                      charactersIgnoringModifiers: escape), "the Escape key itself")
        XCTAssertEqual(reported(0x29, escape, [.command]).modifiers, [.command])
        XCTAssertEqual(reported(0x37, "."),
                       RemoteKeyPress(source: .hardware, usage: 0x37, characters: ".",
                                      charactersIgnoringModifiers: "."), "a plain period")
        let shifted = RemoteKeyPress.hardware(usage: 0x37, characters: ">", charactersIgnoringModifiers: ".",
                                              modifiers: [.shift])
        XCTAssertEqual(shifted.characters, ">")
        XCTAssertEqual(shifted.modifiers, [.shift])
        XCTAssertEqual(reported(0x06, "c", [.command]).characters, "c")
    }

    /// Through the keyboard layer: Command goes down once and comes up once,
    /// when the user lets go of it, and the period is typed under it.
    func testCommandPeriodReachesTheHostAsPressed() {
        func sent(_ events: [RemoteKeyEvent]) -> String {
            keyText(events.map { (keysym: $0.keysym, down: $0.down) })
        }
        var keyboard = RemoteKeyboard()
        XCTAssertEqual(sent(keyboard.keyDown(reported(0xE3, "", [.command]), at: 1)), "Super_L↓")
        XCTAssertEqual(sent(keyboard.keyDown(reported(0x37, escape), at: 1.1)), ".↓",
                       "Command stays down and the period is typed")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0x37), at: 1.2)), ".↑")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0xE3), at: 1.3)), "Super_L↑")

        // With Shift, the same key under the same modifiers the user holds.
        XCTAssertEqual(sent(keyboard.keyDown(reported(0xE1, "", [.shift]), at: 2)), "Shift_L↓")
        XCTAssertEqual(sent(keyboard.keyDown(reported(0xE3, "", [.shift, .command]), at: 2.1)), "Super_L↓")
        XCTAssertEqual(sent(keyboard.keyDown(shiftCommandPeriod, at: 2.2)), ">↓")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0x37), at: 2.3)), ">↑")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0xE3), at: 2.4)), "Super_L↑")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0xE1), at: 2.5)), "Shift_L↑")

        // A host that takes Command for Control.
        var pc = RemoteKeyboard.Configuration()
        pc.commandSendsControl = true
        _ = keyboard.setConfiguration(pc, at: 3)
        XCTAssertEqual(sent(keyboard.keyDown(reported(0xE3, "", [.command]), at: 3.1)), "Control_L↓")
        XCTAssertEqual(sent(keyboard.keyDown(reported(0x37, escape), at: 3.2)), ".↓")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0x37), at: 3.3)), ".↑")
        XCTAssertEqual(sent(keyboard.keyUp(hardwareKeyID(0xE3), at: 3.4)), "Control_L↑")
    }

    // MARK: - A11, a key command and its press

    func testAPressThenItsCommandIsOneKeystrokeByThePress() {
        var pairing = KeyCommandPairing()
        XCTAssertTrue(pairing.pressShouldForward(name: "c", at: 10))
        XCTAssertFalse(pairing.commandShouldSend(name: "c", at: 10.01), "the press carries it")
        pairing.pressEnded(name: "c")
        // Still inside the window after a quick tap.
        XCTAssertFalse(pairing.commandShouldSend(name: "c", at: 10.04))
    }

    func testACommandThenItsPressSwallowsThePress() {
        var pairing = KeyCommandPairing()
        XCTAssertTrue(pairing.commandShouldSend(name: "c", at: 10), "nothing else has sent it")
        XCTAssertFalse(pairing.pressShouldForward(name: "c", at: 10.02), "the command was sent as a shortcut")
        // Swallowed presses are not counted as down.
        pairing.pressEnded(name: "c")
        XCTAssertTrue(pairing.commandShouldSend(name: "c", at: 11))
        // Only one press is swallowed per command.
        XCTAssertFalse(pairing.pressShouldForward(name: "c", at: 11.01))
        XCTAssertTrue(pairing.pressShouldForward(name: "c", at: 11.02))
    }

    func testACommandAloneIsSentEveryTime() {
        var pairing = KeyCommandPairing()
        // The system's own repeat, when only commands arrive.
        for step in 0..<5 {
            XCTAssertTrue(pairing.commandShouldSend(name: "\t", at: 20 + Double(step) * 0.1))
        }
    }

    func testAnotherKeyInsideTheWindowIsNotSwallowed() {
        var pairing = KeyCommandPairing()
        XCTAssertTrue(pairing.commandShouldSend(name: "c", at: 10))
        XCTAssertTrue(pairing.pressShouldForward(name: "v", at: 10.01), "a fast second key")
        XCTAssertTrue(pairing.pressShouldForward(name: "x", at: 10.02))
        XCTAssertTrue(pairing.commandShouldSend(name: "z", at: 10.03), "a press of another key does not hold this back")
    }

    func testAfterTheWindowBothForward() {
        var pairing = KeyCommandPairing()
        XCTAssertEqual(KeyCommandPairing.window, 0.05)
        XCTAssertTrue(pairing.commandShouldSend(name: "c", at: 10))
        XCTAssertTrue(pairing.pressShouldForward(name: "c", at: 10.06), "a new keystroke")
        pairing.pressEnded(name: "c")
        XCTAssertTrue(pairing.commandShouldSend(name: "c", at: 10.12), "a new keystroke")
    }

    func testACommandIsDroppedForAsLongAsItsPressIsDown() {
        var pairing = KeyCommandPairing()
        XCTAssertTrue(pairing.pressShouldForward(name: "z", at: 10))
        // The command fires again and again while the keys are held: the
        // keyboard layer already repeats the held key.
        for time in [10.2, 10.5, 11.0, 12.0] {
            XCTAssertFalse(pairing.commandShouldSend(name: "z", at: time), "at \(time)")
        }
        pairing.pressEnded(name: "z")
        XCTAssertTrue(pairing.commandShouldSend(name: "z", at: 12.2), "the press has ended and the window has passed")
    }

    func testTwoPressesOfOneNameNeedTwoEnds() {
        var pairing = KeyCommandPairing()
        // The left and the right key of a pair report one name.
        XCTAssertTrue(pairing.pressShouldForward(name: "z", at: 10))
        XCTAssertTrue(pairing.pressShouldForward(name: "z", at: 10.5))
        pairing.pressEnded(name: "z")
        XCTAssertFalse(pairing.commandShouldSend(name: "z", at: 12), "one of the two is still down")
        pairing.pressEnded(name: "z")
        XCTAssertTrue(pairing.commandShouldSend(name: "z", at: 12.1))
        // An end with nothing down changes nothing.
        pairing.pressEnded(name: "z")
        pairing.pressEnded(name: "never pressed")
        XCTAssertTrue(pairing.pressShouldForward(name: "z", at: 13))
    }

    func testTheEightKeyCommands() throws {
        for view in [RemoteKeyCaptureView(), RemoteTextInputView()] {
            let commands = try XCTUnwrap(view.keyCommands)
            XCTAssertEqual(commands.count, 8)
            for command in commands {
                XCTAssertTrue(command.wantsPriorityOverSystemBehavior, "\(command.input ?? "?")")
                XCTAssertFalse(command.allowsAutomaticLocalization, "\(command.input ?? "?")")
                XCTAssertFalse(command.allowsAutomaticMirroring, "\(command.input ?? "?")")
                // Not "never repeats": when the command is all that arrives,
                // the system's repeat is the key's only repeat.
                XCTAssertEqual(command.repeatBehavior, .automatic, "\(command.input ?? "?")")
            }
            let found = commands.map { "\($0.input ?? "?")|\($0.modifierFlags.rawValue)" }
            let command = UIKeyModifierFlags.command.rawValue
            let shift = UIKeyModifierFlags.shift.rawValue
            XCTAssertEqual(found, [
                "\t|0", "\t|\(shift)", "a|\(command)", "c|\(command)", "v|\(command)", "x|\(command)",
                "z|\(command)", "z|\(command | shift)",
            ])
        }
        // What each one sends when its press never comes.
        let rows = RemoteKeyCaptureView.commandRows
        XCTAssertEqual(rows.map(\.shortcut), [
            RemoteShortcut([], .named(.tab)),
            RemoteShortcut([.shift], .named(.tab)),
            RemoteShortcut([.command], .character("a")),
            RemoteShortcut([.command], .character("c")),
            RemoteShortcut([.command], .character("v")),
            RemoteShortcut([.command], .character("x")),
            RemoteShortcut([.command], .character("z")),
            RemoteShortcut([.command, .shift], .character("z")),
        ])
    }
}
