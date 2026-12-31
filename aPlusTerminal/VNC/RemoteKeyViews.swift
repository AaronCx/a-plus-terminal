import RemoteCore
import SwiftUI
import UIKit

// How keys reach a monitor's host from the phone: two invisible views that
// can be first responder, and the one object that moves focus between them.
// One takes hardware keys and raises no keyboard; the other is also what the
// system keyboard types into, with the key bar (`RemoteKeyBar`) above it.
// Both hand plain values to `VNCMonitorSession`, which owns the keyboard
// layer (`RemoteKeyboard`).

/// One keystroke of a hardware keyboard can reach a first responder as a
/// press, as a key command, or as both, in either order: the SDK does not
/// say which. This pairs them by key, by time and by whether the key is
/// still down, so the host gets the keystroke exactly once. Pure, so the
/// rule is tested without UIKit.
///
/// A key command can fire again and again while its keys are held
/// (UIMenuLeaf.h: "Menu leaves can repeatedly perform their primary actions
/// on prolonged interactions, such as by holding down their keyboard
/// shortcut"). When the press arrived too, the keyboard layer already
/// repeats the held key, so every command that fires while that press is
/// down is the same keystroke and is dropped. When only commands arrive,
/// each one is sent, and the system's repeat is the key's repeat.
struct KeyCommandPairing {
    /// A key command and a press of the same key this close together are one
    /// keystroke, also when the press has already ended (a quick tap).
    static let window: TimeInterval = 0.05

    private var lastPress: (name: String, time: TimeInterval)?
    private var lastCommand: (name: String, time: TimeInterval)?
    /// The forwarded presses that are still down, counted by name.
    private var down: [String: Int] = [:]

    /// A press began. False: a key command has just sent this keystroke, so
    /// the press and its end are swallowed.
    mutating func pressShouldForward(name: String, at time: TimeInterval) -> Bool {
        if let command = lastCommand, command.name == name, time - command.time < Self.window {
            lastCommand = nil
            return false
        }
        lastPress = (name, time)
        down[name, default: 0] += 1
        return true
    }

    /// A press that was forwarded ended or was cancelled.
    mutating func pressEnded(name: String) {
        guard let count = down[name] else { return }
        down[name] = count > 1 ? count - 1 : nil
    }

    /// A key command fired. False: the press path carries this keystroke,
    /// with its real up and its repeat.
    mutating func commandShouldSend(name: String, at time: TimeInterval) -> Bool {
        if down[name] != nil { return false }
        if let press = lastPress, press.name == name, time - press.time < Self.window {
            return false
        }
        lastCommand = (name, time)
        return true
    }
}

/// Takes hardware keys for the host. It is not a text input, so making it
/// first responder raises no keyboard (the system ties the keyboard to
/// responders that adopt UIKeyInput), and it still receives presses, which
/// belong to every responder.
class RemoteKeyCaptureView: UIView {
    struct Handlers {
        var keyDown: (RemoteKeyPress) -> Void = { _ in }
        var keyUp: (RemoteKeyPress.ID) -> Void = { _ in }
        var shortcut: (RemoteShortcut) -> Void = { _ in }
        var text: (String) -> Void = { _ in }
        var backspace: () -> Void = {}
        /// First responder was given up, for whatever reason.
        var resigned: () -> Void = {}
    }

    var handlers = Handlers()
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Set by the focus controller, which has to hear of every resignation
    /// to tell the ones it did not start.
    var focusLost: (() -> Void)?
    /// The same for every time this view becomes first responder.
    var focusTaken: (() -> Void)?
    /// Whether this view may become first responder: only while the focus
    /// controller wants it to be. UIKit can make a view first responder by
    /// itself too, one that it took the focus from earlier, and it asks here
    /// first. A keyboard that was put away must not come back like that, with
    /// its key bar on the screen and the focus controller sure that nothing
    /// is there.
    var mayTakeFocus = false
    #if DEBUG
    /// One line for every call the system makes on this view (a press, a key
    /// command, inserted text, a delete, focus), for looking at what a
    /// keyboard really delivers. Set only while the Debug recording backend
    /// is in use (`MonitorKeyInput`), when nothing typed reaches any host.
    var trace: ((String) -> Void)?
    #endif

    private var pairing = KeyCommandPairing()
    private var forwarded: [ObjectIdentifier: (id: RemoteKeyPress.ID, name: String)] = [:]
    private var swallowed: Set<ObjectIdentifier> = []
    /// This view became first responder and has not been told to give it up
    /// since. UIKit asks a text input to resign twice for one resignation
    /// (seen on iOS 26.5), and answers yes to a view that never had focus:
    /// the owner hears of a resignation once, and only of a real one.
    private var holdsFocus = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var canBecomeFirstResponder: Bool { mayTakeFocus }
    /// The three-finger editing gestures belong to the canvas's pan.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        #if DEBUG
        trace?("becomeFirstResponder \(became)")
        #endif
        if became, !holdsFocus {
            holdsFocus = true
            focusTaken?()
        }
        return became
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        #if DEBUG
        trace?("resignFirstResponder \(resigned)\(holdsFocus ? "" : " (had no focus)")")
        #endif
        if resigned, holdsFocus {
            holdsFocus = false
            // Presses in flight will not be reported to this view again.
            // Either the owner releases everything that is down, or it keeps
            // what something else on screen still holds, and only this view's
            // own keys come up: keys that type first, then modifiers, whose
            // key numbers are the highest. After a release of everything
            // these ups send nothing.
            let down = forwarded.values.map(\.id).sorted { $0.usage < $1.usage }
            forwarded.removeAll()
            swallowed.removeAll()
            pairing = KeyCommandPairing()
            handlers.resigned()
            down.forEach(handlers.keyUp)
            focusLost?()
        }
        return resigned
    }

    // MARK: Presses. A press with a key is not passed to super, so UIKit
    // does not turn the same key into insertText as well (seen on iOS 26.5
    // and 27.2: only the press arrives). That goes for an accent key (a dead
    // key) too: it reports no character, and the key after it reports the
    // composed letter, so nothing has to be left to the system. The keyboard
    // layer decides who composes: an accent made with Option has gone to the
    // host as Alt and its key, so the letter after it is sent as itself.

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var toSystem: Set<UIPress> = []
        for press in presses {
            guard let key = press.key else {
                #if DEBUG
                trace?("pressesBegan with no key, type \(press.type.rawValue)")
                #endif
                toSystem.insert(press)
                continue
            }
            let identity = ObjectIdentifier(press)
            let value = RemoteKeyPress(hardware: key)
            let name = Self.pairingName(of: key)
            guard pairing.pressShouldForward(name: name, at: now()) else {
                swallowed.insert(identity)
                #if DEBUG
                trace?("pressesBegan \(Self.describe(key)) -> swallowed (its key command was sent)")
                #endif
                continue
            }
            forwarded[identity] = (value.id, name)
            #if DEBUG
            trace?("pressesBegan \(Self.describe(key)) -> keyDown")
            #endif
            handlers.keyDown(value)
        }
        if !toSystem.isEmpty { super.pressesBegan(toSystem, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        finish(presses, as: "pressesEnded") { super.pressesEnded($0, with: event) }
    }

    /// "You must handle cancelled presses" (UIResponder.h): a key whose
    /// release never came would stay down on the host.
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        finish(presses, as: "pressesCancelled") { super.pressesCancelled($0, with: event) }
    }

    private func finish(_ presses: Set<UIPress>, as phase: String, passOn: (Set<UIPress>) -> Void) {
        var toSystem: Set<UIPress> = []
        for press in presses {
            let identity = ObjectIdentifier(press)
            #if DEBUG
            trace?("\(phase) \(press.key.map(Self.describe) ?? "with no key")")
            #endif
            if let entry = forwarded.removeValue(forKey: identity) {
                pairing.pressEnded(name: entry.name)
                handlers.keyUp(entry.id)
            } else if swallowed.remove(identity) == nil, press.key == nil {
                toSystem.insert(press)
            }
        }
        if !toSystem.isEmpty { passOn(toSystem) }
    }

    // MARK: Key commands. Only the focus and text-editing combinations the
    // flag is documented for (UIKeyCommand.h). The list grows only for a
    // combination that a run has shown not to arrive as a press.

    struct CommandRow {
        var input: String
        var flags: UIKeyModifierFlags
        var shortcut: RemoteShortcut
    }

    static let commandRows: [CommandRow] = [
        CommandRow(input: "\t", flags: [], shortcut: RemoteShortcut([], .named(.tab))),
        CommandRow(input: "\t", flags: .shift, shortcut: RemoteShortcut([.shift], .named(.tab))),
        CommandRow(input: "a", flags: .command, shortcut: RemoteShortcut([.command], .character("a"))),
        CommandRow(input: "c", flags: .command, shortcut: RemoteShortcut([.command], .character("c"))),
        CommandRow(input: "v", flags: .command, shortcut: RemoteShortcut([.command], .character("v"))),
        CommandRow(input: "x", flags: .command, shortcut: RemoteShortcut([.command], .character("x"))),
        CommandRow(input: "z", flags: .command, shortcut: RemoteShortcut([.command], .character("z"))),
        CommandRow(input: "z", flags: [.command, .shift], shortcut: RemoteShortcut([.command, .shift], .character("z"))),
    ]

    override var keyCommands: [UIKeyCommand]? {
        Self.commandRows.map { row in
            let command = UIKeyCommand(input: row.input, modifierFlags: row.flags, action: #selector(keyCommandFired(_:)))
            command.wantsPriorityOverSystemBehavior = true
            command.allowsAutomaticLocalization = false
            command.allowsAutomaticMirroring = false
            return command
        }
    }

    @objc private func keyCommandFired(_ sender: UIKeyCommand) {
        guard let input = sender.input,
              let row = Self.commandRows.first(where: { $0.input == input && $0.flags == sender.modifierFlags }) else {
            return
        }
        let sends = pairing.commandShouldSend(name: input, at: now())
        #if DEBUG
        trace?("keyCommand \(input.debugDescription) flags \(sender.modifierFlags.rawValue) -> "
            + (sends ? "sent as a shortcut" : "dropped (its press carries the keystroke)"))
        #endif
        // The press never came: the whole shortcut, as a tap. A modifier the
        // user is holding is already down on the host and is not sent twice.
        if sends { handlers.shortcut(row.shortcut) }
    }

    /// The name a press is paired under: what a key command's `input` holds
    /// for the same key.
    static func pairingName(of key: UIKey) -> String {
        if key.keyCode == .keyboardTab { return "\t" }
        return key.charactersIgnoringModifiers.lowercased()
    }

    #if DEBUG
    private static func describe(_ key: UIKey) -> String {
        "usage 0x\(String(key.keyCode.rawValue, radix: 16)) characters \(key.characters.debugDescription) "
            + "ignoringModifiers \(key.charactersIgnoringModifiers.debugDescription) flags \(key.modifierFlags.rawValue)"
    }
    #endif
}

/// The same, and the system keyboard types into it.
final class RemoteTextInputView: RemoteKeyCaptureView, UIKeyInput {
    /// The key bar. Set before the view first becomes first responder.
    var accessoryBar: UIView?

    // UITextInputTraits: nothing may change what the user typed. The
    // grammar-checking trait is iOS 27 only and is deliberately not named:
    // the iOS 26 SDK has no such type.
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var autocorrectionType: UITextAutocorrectionType = .no
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var mathExpressionCompletionType: UITextMathExpressionCompletionType = .no
    var writingToolsBehavior: UIWritingToolsBehavior = .none
    var keyboardType: UIKeyboardType = .default
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .default
    var enablesReturnKeyAutomatically = false
    /// Off unless the user switched secure typing on for this sitting of the
    /// keyboard. Changed only through `setSecureEntry`, which also tells the
    /// keyboard. (The protocol requires the setter to be visible.)
    var isSecureTextEntry = false

    /// Secure entry on or off. The keyboard is asked to read the traits
    /// again when it is up.
    func setSecureEntry(_ on: Bool) {
        guard on != isSecureTextEntry else { return }
        isSecureTextEntry = on
        if isFirstResponder { reloadInputViews() }
    }

    /// Always true, so the delete key always calls `deleteBackward`.
    var hasText: Bool { true }

    func insertText(_ text: String) {
        #if DEBUG
        trace?("insertText \(text.debugDescription)")
        #endif
        handlers.text(text)
    }

    func deleteBackward() {
        #if DEBUG
        trace?("deleteBackward")
        #endif
        handlers.backspace()
    }

    override var inputAccessoryView: UIView? { accessoryBar }

    #if DEBUG
    private let noKeyboard = UIView(frame: .zero)
    override var inputView: UIView? { TestSeed.hidesSystemKeyboard ? noKeyboard : nil }
    #endif
}

extension RemoteKeyPress {
    /// A hardware key as plain values. `UIKey` cannot be made in a test, so
    /// this initializer is the one line of the key path that only a run
    /// covers.
    @MainActor
    init(hardware key: UIKey) {
        var flags: RemoteModifierFlags = []
        let reported = key.modifierFlags
        if reported.contains(.alphaShift) { flags.insert(.capsLock) }
        if reported.contains(.shift) { flags.insert(.shift) }
        if reported.contains(.control) { flags.insert(.control) }
        if reported.contains(.alternate) { flags.insert(.option) }
        if reported.contains(.command) { flags.insert(.command) }
        if reported.contains(.numericPad) { flags.insert(.numericPad) }
        self = .hardware(usage: key.keyCode.rawValue, characters: key.characters,
                         charactersIgnoringModifiers: key.charactersIgnoringModifiers, modifiers: flags)
    }

    /// The key the user pressed, from what iOS reported of it: the same,
    /// except for one combination. iOS takes Command-period for Escape (the
    /// Mac's old way to say "cancel"): it reports the period key without the
    /// Command flag and with the characters of Escape, in both strings, or
    /// with Shift held in `charactersIgnoringModifiers` alone (seen on iOS
    /// 26.5 and 27.2). Handed on like that, the keyboard layer would take
    /// Command for released, and the host would get neither a Command-period
    /// nor Escape. What the combination means is for the host to say, so the
    /// press gets its period and its Command back. The other flags are as
    /// reported, and so is the Escape key itself, which is another key.
    @MainActor
    static func hardware(usage: Int, characters: String, charactersIgnoringModifiers: String,
                         modifiers: RemoteModifierFlags) -> RemoteKeyPress {
        var press = RemoteKeyPress(source: .hardware, usage: usage, characters: characters,
                                   charactersIgnoringModifiers: charactersIgnoringModifiers, modifiers: modifiers)
        let escape = UIKeyCommand.inputEscape
        if usage == UIKeyboardHIDUsage.keyboardPeriod.rawValue,
           characters == escape || charactersIgnoringModifiers == escape {
            press.characters = "."
            press.charactersIgnoringModifiers = "."
            press.modifiers.insert(.command)
        }
        return press
    }
}

/// Which of the two key views should be first responder. Pure.
enum MonitorKeyFocus: Equatable, Sendable {
    /// Neither: nothing may reach the host, or the Monitor is not in front.
    case none
    /// `RemoteKeyCaptureView`: hardware keys, nothing on screen.
    case hardwareKeys
    /// `RemoteTextInputView`: the system keyboard with the key bar.
    case systemKeyboard

    /// `laptopPose`: the Monitor draws its own keyboard below the fold, so
    /// the system keyboard never comes up, whatever is wanted. The wish is
    /// kept: the keyboard comes back when the pose ends.
    static func target(connectedOrReconnecting: Bool, controlEnabled: Bool, keyboardWanted: Bool,
                       laptopPose: Bool, sceneActive: Bool, sheetPresented: Bool) -> MonitorKeyFocus {
        guard connectedOrReconnecting, controlEnabled, sceneActive, !sheetPresented else { return .none }
        return keyboardWanted && !laptopPose ? .systemKeyboard : .hardwareKeys
    }

    /// Whether something on screen shows the sticky modifiers, and can let go
    /// of them, while the keys' focus is `focus`: the key bar, which is up
    /// with the system keyboard, or the laptop pose's drawn keyboard, which
    /// is there whoever has the keys. `monitorInFront`: the Monitor may send
    /// keys at all (connected, Control on, active, no sheet over it).
    static func showsModifiers(_ focus: MonitorKeyFocus, laptopPose: Bool, monitorInFront: Bool) -> Bool {
        focus == .systemKeyboard || (laptopPose && monitorInFront)
    }

    /// Whether a move of the keys' focus to `next` keeps locked modifiers and
    /// text that is still being typed: only a move from one thing that shows
    /// the sticky modifiers to another. `shownNow`: something shows them
    /// before the move (`VNCMonitorSession.modifiersAreShown`). `laptopPose`
    /// and `monitorInFront` are as they are after it.
    static func keepsInput(shownNow: Bool, next: MonitorKeyFocus, laptopPose: Bool, monitorInFront: Bool) -> Bool {
        shownNow && showsModifiers(next, laptopPose: laptopPose, monitorInFront: monitorInFront)
    }
}

/// The only code that moves first responder between the two key views, and
/// it does so by explicit calls, never from `updateUIView` (the terminal's
/// rule). UIKit moves it as well: it can take the focus away at any time, and
/// give it back only to the view that is wanted. Both are reported, so
/// `current` is always who really has the keys. Owned by the screen as
/// `@State`.
@MainActor
@Observable
final class MonitorKeyboardFocus {
    /// The user's wish: the pill's keyboard item and the bar's hide key
    /// change it. False each time a Monitor appears. The laptop pose never
    /// shows the system keyboard and leaves the wish as it is.
    var keyboardWanted = false
    private(set) var current = MonitorKeyFocus.none
    /// Secure entry for the system keyboard, switched by a key of the bar.
    /// Off whenever the system keyboard is not up.
    private(set) var secureTyping = false
    /// Where the key bar's top edge is on the screen while the bar is in a
    /// window, as the bar itself last found it (`RemoteKeyBarHost`). The
    /// screen ends its canvas there while `current` is `.systemKeyboard`.
    private(set) var barTop: CGFloat?
    /// What the key bar last said of the software keyboard while the text
    /// view had the keys: it is under the bar (true), or the bar is alone at
    /// the bottom (false). Nil from the moment the text view takes the focus
    /// until the keyboard has come to rest: not known yet.
    private(set) var keyboardUnderBar: Bool?
    /// The next `apply` of `.systemKeyboard` lets go of the focus first.
    @ObservationIgnored private var raisesAgain = false
    /// With one attached, the bar alone at the bottom is all that comes up.
    @ObservationIgnored var hardwareKeyboard: @MainActor () -> Bool = { HardwareKeyboardMonitor.shared.isConnected }

    @ObservationIgnored weak var captureView: RemoteKeyCaptureView?
    @ObservationIgnored weak var textView: RemoteTextInputView?
    @ObservationIgnored private var applying = false
    /// True only inside an `apply` that was told so: the resignation it
    /// causes takes the hardware keys along, and nothing else. Never for a
    /// resignation that UIKit started.
    @ObservationIgnored private(set) var keepsInput = false

    /// Takes charge of the two key views.
    func attach(capture: RemoteKeyCaptureView, text: RemoteTextInputView) {
        captureView = capture
        textView = text
        for view in [capture, text] {
            view.focusLost = { [weak self, weak view] in
                if let view { self?.viewResigned(view) }
            }
            view.focusTaken = { [weak self, weak view] in
                if let view { self?.viewTookFocus(view) }
            }
        }
    }

    /// Whether the system keyboard is up, as the pill's keyboard item says
    /// it: "Hide Keyboard" or "Show Keyboard". One of which nothing is known
    /// yet counts, because it is on its way. The bar alone counts only with a
    /// hardware keyboard attached. The price is a keyboard that floats: it
    /// leaves the bar alone too, and the item then says "Show Keyboard" with
    /// the keyboard on the screen. That is accepted, because the app is for
    /// the iPhone only and the bar's own Hide Keyboard key works all the same.
    /// That key is also what is left where iOS acts on a hardware keyboard
    /// that GameController does not report.
    var keyboardIsUp: Bool {
        current == .systemKeyboard && (keyboardUnderBar != false || hardwareKeyboard())
    }

    /// The pill's keyboard item does what it says. The wish alone does not
    /// tell: it can be true with no keyboard on the screen, and then showing
    /// the keyboard does not change it. So the caller applies the focus after
    /// this, whether the wish changed or not.
    func toggleKeyboard() {
        raisesAgain = !keyboardIsUp
        keyboardWanted = raisesAgain
    }

    /// Makes first responder what `target` says. A view that is not in a
    /// window yet is tried again from the container's `didMoveToWindow`.
    func apply(_ target: MonitorKeyFocus, keepingInput: Bool = false) {
        applying = true
        keepsInput = keepingInput
        defer {
            applying = false
            keepsInput = false
        }
        let wanted: UIView? = switch target {
        case .none: nil
        case .hardwareKeys: captureView
        case .systemKeyboard: textView
        }
        allowFocus(target)
        // "Show Keyboard" while the text view has the focus already: only a
        // view that takes the focus anew brings the software keyboard back.
        let again = raisesAgain && target == .systemKeyboard
        raisesAgain = false
        for view in [captureView as UIView?, textView as UIView?] {
            if let view, view !== wanted || again, view.isFirstResponder { view.resignFirstResponder() }
        }
        if again { settle(.none) }
        if let wanted, wanted.window != nil, !wanted.isFirstResponder, !wanted.becomeFirstResponder() {
            settle(.none)
            return
        }
        settle(wanted == nil || wanted?.isFirstResponder == true ? target : .none)
    }

    /// A key view gave up first responder. When `apply` did not start that
    /// (UIKit did: a presentation, a keyboard's own dismiss key), the record
    /// is put right: nothing has focus, and a system keyboard that something
    /// else took down is no longer wanted, so the next touch on the canvas
    /// does not raise it again.
    func viewResigned(_ view: UIView) {
        guard !applying else { return }
        if view === textView {
            keyboardWanted = false
            allowFocus(.none)
        }
        settle(.none)
    }

    /// A key view became first responder. When `apply` did not do that, UIKit
    /// gave the focus back to the view that is still wanted.
    private func viewTookFocus(_ view: UIView) {
        guard !applying else { return }
        settle(view === textView ? .systemKeyboard : .hardwareKeys)
    }

    /// Lets the view that `target` names become first responder, and no other.
    private func allowFocus(_ target: MonitorKeyFocus) {
        captureView?.mayTakeFocus = target == .hardwareKeys
        textView?.mayTakeFocus = target == .systemKeyboard
    }

    /// The keyboard has come to rest, with a software keyboard under the key
    /// bar or with none.
    func keyboardRested(underBar: Bool) {
        guard current == .systemKeyboard else { return }
        if keyboardUnderBar != underBar { keyboardUnderBar = underBar }
    }

    /// The key bar was laid out while the keyboard rests. That puts right
    /// what is known. It says nothing of a keyboard that is on its way: the
    /// bar can be there before it.
    func barLaidOut(underBar: Bool) {
        if keyboardUnderBar != nil { keyboardRested(underBar: underBar) }
    }

    /// The key bar moved, or left its window (nil).
    func barPlaced(top: CGFloat?) {
        if barTop != top { barTop = top }
    }

    /// The bar's secure-typing key. Only while the system keyboard is up.
    func setSecureTyping(_ on: Bool) {
        let next = on && current == .systemKeyboard
        textView?.setSecureEntry(next)
        if secureTyping != next { secureTyping = next }
    }

    private func settle(_ next: MonitorKeyFocus) {
        if current != next { current = next }
        if next != .systemKeyboard {
            setSecureTyping(false)
            if keyboardUnderBar != nil { keyboardUnderBar = nil }
        }
    }
}

/// Hosts the two key views. An unconditional sibling of the canvas in the
/// screen's ZStack, outside every `if` and `switch`: a fold, a rotation or a
/// state change must never make new views, because a new view is not first
/// responder.
struct MonitorKeyInput: UIViewRepresentable {
    let focus: MonitorKeyboardFocus
    var handlers: RemoteKeyCaptureView.Handlers
    var makeBar: () -> UIView
    /// Called when the container enters a window: the first focus has to
    /// wait for one.
    var onWindow: () -> Void

    final class Container: UIView {
        let captureView = RemoteKeyCaptureView()
        let textView = RemoteTextInputView()
        var onWindow: () -> Void = {}

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            addSubview(captureView)
            addSubview(textView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("not used")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { onWindow() }
        }
    }

    func makeUIView(context: Context) -> Container {
        let container = Container()
        container.textView.accessoryBar = makeBar()
        focus.attach(capture: container.captureView, text: container.textView)
        #if DEBUG
        if TestSeed.recordsMonitorInput {
            container.captureView.trace = { MonitorKeyTrace.note("capture view: \($0)") }
            container.textView.trace = { MonitorKeyTrace.note("text view: \($0)") }
        }
        #endif
        return container
    }

    func updateUIView(_ container: Container, context: Context) {
        // Values only. First responder is never changed here.
        container.captureView.handlers = handlers
        container.textView.handlers = handlers
        container.onWindow = onWindow
    }

    static func dismantleUIView(_ container: Container, coordinator: ()) {
        // A first responder must not outlive its screen: UIKit would restore
        // the keyboard for it on the next activation.
        container.captureView.resignFirstResponder()
        container.textView.resignFirstResponder()
    }
}
