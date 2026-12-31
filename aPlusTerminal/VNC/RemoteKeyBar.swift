import RemoteCore
import SwiftUI
import UIKit

// The Monitor's key bar: the keys a phone keyboard lacks, above the system
// keyboard. Ten fixed keys (esc, tab, the four modifiers, the four arrows)
// and a strip that pages sideways through shortcuts, the function keys, the
// navigation keys and three keyboard controls. The keys are data; the bar's
// content knows the session and nothing about where it is hosted. Its grid,
// its strip and the look of a key are those of the terminal's bar too: Keys/.

/// One key of the bar.
struct RemoteBarKey: BarKey, Equatable {
    enum Action: Equatable {
        /// A sticky modifier: one tap arms it, two lock it, one more lets go.
        case modifier(RemoteModifier)
        /// Down when the finger lands, up when it lifts: a drawn key, named
        /// by its USB key number, which the host sees held and which repeats.
        case hold(usage: Int)
        /// Pressed and released when the finger lifts inside the key.
        case tap(RemoteKey)
        case shortcut(RemoteShortcut)
        /// The three keyboard controls: they act on the phone, not the host.
        case secureTyping
        case dictate
        case hideKeyboard
    }

    var id: String
    var face: KeyFace
    var label: String
    var action: Action

    static func key(_ name: String, _ face: KeyFace, _ label: String, _ action: Action) -> RemoteBarKey {
        RemoteBarKey(id: "monitor.key.\(name)", face: face, label: label, action: action)
    }

    static func shortcut(_ name: String, _ face: KeyFace, _ label: String, _ modifiers: [RemoteModifier],
                         _ key: RemoteKey?) -> RemoteBarKey {
        RemoteBarKey(id: "monitor.shortcut.\(name)", face: face, label: label,
                     action: .shortcut(RemoteShortcut(modifiers, key)))
    }
}

/// The bar's keys for a kind of host. `pc` is the monitor's "⌘ sends Ctrl":
/// on for Windows and Linux, off for a Mac.
enum RemoteBarKeys {
    /// The ten keys that never page, leading to trailing.
    static func fixed(pc: Bool) -> [RemoteBarKey] {
        let modifiers: [RemoteBarKey] = pc
            ? [.key("control", .text("ctrl"), "Control", .modifier(.control)),
               .key("option", .text("alt"), "Alt", .modifier(.option)),
               // Command no longer reaches Super on such a host; this does.
               .key("windows", .text("win"), "Windows", .modifier(.windows))]
            : [.key("control", .text("⌃"), "Control", .modifier(.control)),
               .key("option", .text("⌥"), "Option", .modifier(.option)),
               .key("command", .text("⌘"), "Command", .modifier(.command))]
        return [.key("esc", .text("esc"), "Escape", .tap(.named(.escape))),
                .key("tab", .text("tab"), "Tab", .tap(.named(.tab)))]
            + modifiers
            + [.key("shift", .text("⇧"), "Shift", .modifier(.shift)),
               .key("left", .symbol("arrow.left"), "Left Arrow", .hold(usage: 0x50)),
               .key("down", .symbol("arrow.down"), "Down Arrow", .hold(usage: 0x51)),
               .key("up", .symbol("arrow.up"), "Up Arrow", .hold(usage: 0x52)),
               .key("right", .symbol("arrow.right"), "Right Arrow", .hold(usage: 0x4F))]
    }

    /// The paged strip's four groups: shortcuts, the function keys, the
    /// keys a phone keyboard lacks, and the keyboard's own controls.
    static func groups(pc: Bool) -> [[RemoteBarKey]] {
        [shortcuts(pc: pc), function, more, keyboard]
    }

    /// The letter of a shortcut is a small one: a capital with no Shift down
    /// is what makes an X host switch its Caps Lock on.
    static func shortcuts(pc: Bool) -> [RemoteBarKey] {
        if pc {
            return [
                .shortcut("copy", .text("^C"), "Copy", [.control], .character("c")),
                .shortcut("paste", .text("^V"), "Paste", [.control], .character("v")),
                .shortcut("cut", .text("^X"), "Cut", [.control], .character("x")),
                .shortcut("undo", .text("^Z"), "Undo", [.control], .character("z")),
                .shortcut("selectAll", .text("^A"), "Select All", [.control], .character("a")),
                .shortcut("altTab", .text("alt⇥"), "Alt Tab", [.option], .named(.tab)),
                .shortcut("altF4", .text("altF4"), "Alt F4", [.option], .named(.f4)),
                // The Windows key alone: pressed and released.
                .shortcut("start", .text("start"), "Start", [.windows], nil),
                .shortcut("ctrlAltDel", .text("c-a-d"), "Control Alt Delete", [.control, .option],
                          .named(.forwardDelete)),
                .shortcut("screenshot", .symbol("camera.viewfinder"), "Screenshot", [.windows, .shift],
                          .character("s")),
            ]
        }
        return [
            .shortcut("copy", .text("⌘C"), "Copy", [.command], .character("c")),
            .shortcut("paste", .text("⌘V"), "Paste", [.command], .character("v")),
            .shortcut("cut", .text("⌘X"), "Cut", [.command], .character("x")),
            .shortcut("undo", .text("⌘Z"), "Undo", [.command], .character("z")),
            .shortcut("selectAll", .text("⌘A"), "Select All", [.command], .character("a")),
            .shortcut("spotlight", .text("⌘␣"), "Spotlight", [.command], .character(" ")),
            .shortcut("appSwitcher", .text("⌘⇥"), "App Switcher", [.command], .named(.tab)),
            .shortcut("quit", .text("⌘Q"), "Quit", [.command], .character("q")),
            .shortcut("missionControl", .symbol("rectangle.3.group"), "Mission Control", [.control],
                      .named(.upArrow)),
            .shortcut("screenshot", .symbol("camera.viewfinder"), "Screenshot", [.command, .shift],
                      .character("5")),
        ]
    }

    static let function: [RemoteBarKey] = [.key("fn", .text("fn"), "Function", .modifier(.function))]
        + functionKeys(1...9)

    static let more: [RemoteBarKey] = functionKeys(10...12) + [
        .key("forwardDelete", .symbol("delete.right"), "Forward Delete", .tap(.named(.forwardDelete))),
        .key("home", .text("home"), "Home", .tap(.named(.home))),
        .key("end", .text("end"), "End", .tap(.named(.end))),
        .key("pageUp", .text("pgup"), "Page Up", .tap(.named(.pageUp))),
        .key("pageDown", .text("pgdn"), "Page Down", .tap(.named(.pageDown))),
    ]

    static let keyboard: [RemoteBarKey] = [
        .key("secureTyping", .symbol("lock"), "Secure Typing", .secureTyping),
        .key("dictate", .symbol("mic.fill"), "Dictate", .dictate),
        .key("hideKeyboard", .symbol("keyboard.chevron.compact.down"), "Hide Keyboard", .hideKeyboard),
    ]

    private static func functionKeys(_ numbers: ClosedRange<Int>) -> [RemoteBarKey] {
        let named: [RemoteNamedKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]
        return numbers.map { .key("f\($0)", .text("F\($0)"), "F\($0)", .tap(.named(named[$0 - 1]))) }
    }
}

/// The bar's content. It draws whatever layout it is given and calls the
/// session; it does not know where it is hosted.
struct RemoteKeyBar: View {
    let session: VNCMonitorSession
    let focus: MonitorKeyboardFocus
    var layout: KeyBarLayout
    let feedback: KeyFeedback
    /// The Dictate key: the owner lets go of the keyboard and presents the
    /// dictation sheet.
    var onDictate: () -> Void

    /// The page of the strip the user is on: where the last scroll of
    /// theirs ended, or the first one when the keyboard comes up.
    @State private var place = 0

    var body: some View {
        let pc = session.server.effectiveVNCCommandSendsControl
        PagedKeyBar(fixed: RemoteBarKeys.fixed(pc: pc), groups: RemoteBarKeys.groups(pc: pc), layout: layout,
                    place: $place, pageIdentifier: "monitor.keybar.page", keyView: keyView)
            // Like the keyboard it sits on, the bar is dark whatever the app's
            // theme: the Monitor is a black surface.
            .environment(\.colorScheme, .dark)
            .onChange(of: focus.current == .systemKeyboard, initial: true) { _, up in
                guard up else { return }
                // Each time the keyboard comes up: the Shortcuts page.
                place = 0
                feedback.prepare()
            }
    }

    // MARK: - One key

    @ViewBuilder
    private func keyView(_ key: RemoteBarKey) -> some View {
        switch key.action {
        case .modifier(let modifier):
            modifierKey(key, modifier)
        case .hold(let usage):
            holdKey(key, RemoteKeyPress(source: .drawn, usage: usage))
        case .tap(let remoteKey):
            plainKey(key) { session.tapKey(remoteKey) }
        case .shortcut(let shortcut):
            plainKey(key) { session.perform(shortcut) }
        case .secureTyping:
            let on = focus.secureTyping
            KeyButton(key: key, face: .symbol(on ? "lock.fill" : "lock"), highlighted: on) {
                focus.setSecureTyping(!on)
                feedback.keyActed()
            }
            .accessibilityValue(on ? "on" : "off")
            .accessibilityAddTraits(on ? .isSelected : [])
            .disabled(!sends)
            .opacity(sends ? 1 : Self.disabledOpacity)
        case .dictate:
            plainKey(key, action: onDictate)
        case .hideKeyboard:
            // Acts on the phone only, so it also works while the host is away.
            KeyButton(key: key) {
                feedback.keyActed()
                focus.keyboardWanted = false
            }
        }
    }

    /// The session drops keys unless it is connected: the keys say so.
    private var sends: Bool { session.state == .connected }

    private static let disabledOpacity = 0.4

    private func plainKey(_ key: RemoteBarKey, action: @escaping () -> Void) -> some View {
        KeyButton(key: key) {
            feedback.keyActed()
            action()
        }
        .disabled(!sends)
        .opacity(sends ? 1 : Self.disabledOpacity)
    }

    /// An arrow key: down on the host when the finger lands, up when it lifts
    /// or the touch is cancelled, so the host sees a real hold and the key
    /// repeats.
    private func holdKey(_ key: RemoteBarKey, _ press: RemoteKeyPress) -> some View {
        HoldKeyButton(key: key) {
            feedback.keyActed()
            session.keyDown(press)
        } onUp: {
            session.keyUp(press.id)
        }
        .disabled(!sends)
        .opacity(sends ? 1 : Self.disabledOpacity)
    }

    private func modifierKey(_ key: RemoteBarKey, _ modifier: RemoteModifier) -> some View {
        let state = session.modifierStates[modifier] ?? .off
        return KeyButton(key: key, highlighted: state != .off, locked: state == .locked,
                         dot: modifier == .shift && session.capsLockOn) {
            session.tapModifier(modifier)
            if session.modifierStates[modifier] == .locked {
                feedback.modifierLocked()
            } else {
                feedback.keyActed()
            }
        }
        .accessibilityValue(Self.spoken(state))
        .accessibilityAddTraits(state == .off ? [] : .isSelected)
        // VoiceOver's own double tap is one activation, so it cannot be the
        // two taps that lock.
        .accessibilityAction(named: "Lock") { lock(modifier) }
        .disabled(!sends)
        .opacity(sends ? 1 : Self.disabledOpacity)
    }

    static func spoken(_ state: RemoteModifierState) -> String {
        switch state {
        case .off: "off"
        case .armed: "on for the next key"
        case .locked: "locked"
        }
    }

    /// Locks `modifier` from whatever state it is in
    /// (`VNCMonitorSession.lockModifier`), and plays the lock's haptic only
    /// when it did: not while text is still being typed, for one.
    private func lock(_ modifier: RemoteModifier) {
        if session.lockModifier(modifier) {
            feedback.modifierLocked()
        }
    }
}

/// The bar's container: a keyboard-styled input view that hosts the SwiftUI
/// bar, sizes itself from its own width, and lets the keys play the
/// keyboard's click.
final class RemoteKeyBarHost: UIInputView, UIInputViewAudioFeedback {
    private let host: UIHostingController<AnyView>
    private var height: NSLayoutConstraint?
    private var contentHeight: NSLayoutConstraint?
    private(set) var layout = KeyBarLayout(width: 0)
    /// Tells the SwiftUI bar which layout to draw.
    var onLayout: (KeyBarLayout) -> Void = { _ in }
    /// Tells where the bar's top edge is on the screen (in the screen's
    /// coordinates, as the interface is turned), and nil when the bar has
    /// left its window. The bar is the one thing that knows: with a hardware
    /// keyboard it is alone at the bottom, and UIKit's keyboard
    /// notifications then carry no frame that says where (seen on iOS 27.2).
    var onPlace: (CGFloat?) -> Void = { _ in }
    /// Tells, each time the keyboard has come to rest, whether there is a
    /// software keyboard under the bar. From where the bar is, for the same
    /// reason: without one it is at the bottom of its window, and on a
    /// keyboard that is not docked it stands higher still.
    var onKeyboardRest: (_ underBar: Bool) -> Void = { _ in }
    /// Tells the same when the bar is laid out while the keyboard rests. The
    /// last notification of a turn or a fold may come before the bar is at
    /// its place.
    var onRestingLayout: (_ underBar: Bool) -> Void = { _ in }
    /// The keyboard has said that it moves and not yet that it has arrived,
    /// or it has said nothing since the bar came into its window. Where the
    /// bar is then does not tell whether a keyboard is under it.
    private var keyboardMoves = true
    /// Lower than any keyboard, and more than the home indicator's inset.
    static let leastKeyboardHeight: CGFloat = 100
    private var placeObservers: [NSObjectProtocol] = []

    init(content: AnyView) {
        host = UIHostingController(rootView: content)
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: KeyBarLayout.twoRowHeight),
                   inputViewStyle: .keyboard)
        allowsSelfSizing = true
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "monitor.keybar"
        // This view places the keys inside its own safe area (below), so the
        // hosted SwiftUI view adds none of its own.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        let height = heightAnchor.constraint(equalToConstant: KeyBarLayout.twoRowHeight)
        height.priority = .defaultHigh
        self.height = height
        let contentHeight = host.view.heightAnchor.constraint(equalToConstant: KeyBarLayout.twoRowHeight)
        self.contentHeight = contentHeight
        NSLayoutConstraint.activate([
            height,
            contentHeight,
            // Sideways the keys stay inside the safe area, as the keyboard's
            // own keys do in landscape. The backdrop is this view and still
            // runs edge to edge.
            host.view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    deinit {
        placeObservers.forEach(NotificationCenter.default.removeObserver)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let insets = safeAreaInsets
        let next = KeyBarLayout(width: bounds.width - insets.left - insets.right)
        // With a keyboard under the bar the bottom inset is zero. With none
        // (a hardware keyboard) the bar is at the bottom of the screen and
        // grows by the inset, so its keys stay clear of the home indicator.
        let total = next.height + insets.bottom
        if height?.constant != total { height?.constant = total }
        if next != layout {
            layout = next
            contentHeight?.constant = next.height
            onLayout(next)
        }
        reportPlace()
        if !keyboardMoves { reportKeyboard(to: onRestingLayout) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let center = NotificationCenter.default
        placeObservers.forEach(center.removeObserver)
        placeObservers = []
        keyboardMoves = true
        guard window != nil else {
            onPlace(nil)
            return
        }
        // The keyboard slides in after this view is laid out: its place is
        // read again whenever the keyboard says it moved, and when it has
        // arrived.
        placeObservers = [
            UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
            UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
            UIResponder.keyboardDidHideNotification,
        ].map { name in
            let rests = name != UIResponder.keyboardWillShowNotification
                && name != UIResponder.keyboardWillChangeFrameNotification
            return center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardSpoke(rests: rests) }
            }
        }
        reportPlace()
    }

    private func reportPlace() {
        guard let window else { return }
        onPlace(convert(bounds, to: window.screen.coordinateSpace).minY)
    }

    private func keyboardSpoke(rests: Bool) {
        keyboardMoves = !rests
        reportPlace()
        if rests { reportKeyboard(to: onKeyboardRest) }
    }

    private func reportKeyboard(to report: (_ underBar: Bool) -> Void) {
        guard let window else { return }
        report(window.bounds.maxY - convert(bounds, to: window).maxY >= Self.leastKeyboardHeight)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    var enableInputClicksWhenVisible: Bool { true }
}

extension RemoteKeyBarHost {
    /// The bar as the text view's accessory view, for `session`.
    @MainActor
    static func accessory(session: VNCMonitorSession, focus: MonitorKeyboardFocus,
                          onDictate: @escaping () -> Void) -> RemoteKeyBarHost {
        let box = LayoutBox()
        let feedback = KeyFeedback()
        let host = RemoteKeyBarHost(content: AnyView(
            HostedBar(box: box, session: session, focus: focus, feedback: feedback, onDictate: onDictate)))
        // In the next turn of the main queue, not at once: the host measures
        // itself in `layoutSubviews`. On iOS 26, with the bar alone at the
        // bottom (a hardware keyboard) and the phone turning, SwiftUI draws
        // the bar the moment the box is about to change, with the old
        // layout, and not again after it. The bar was one layout behind:
        // two stretched rows in landscape (seen on iOS 26.2 and 26.5).
        host.onLayout = { layout in
            DispatchQueue.main.async { box.layout = layout }
        }
        host.onPlace = { [weak focus] top in focus?.barPlaced(top: top) }
        host.onKeyboardRest = { [weak focus] underBar in focus?.keyboardRested(underBar: underBar) }
        host.onRestingLayout = { [weak focus] underBar in focus?.barLaidOut(underBar: underBar) }
        feedback.attach(to: host)
        return host
    }

    /// The layout the host last measured, where the hosted bar reads it.
    @MainActor
    @Observable
    fileprivate final class LayoutBox {
        var layout = KeyBarLayout(width: 0)
    }

    private struct HostedBar: View {
        let box: LayoutBox
        let session: VNCMonitorSession
        let focus: MonitorKeyboardFocus
        let feedback: KeyFeedback
        var onDictate: () -> Void

        var body: some View {
            RemoteKeyBar(session: session, focus: focus, layout: box.layout, feedback: feedback,
                         onDictate: onDictate)
        }
    }
}
