import RemoteCore
import SwiftUI
import UIKit

// The Monitor's key bar: the keys a phone keyboard lacks, above the system
// keyboard. Ten fixed keys (esc, tab, the four modifiers, the four arrows)
// and a strip that pages sideways through shortcuts, the function keys, the
// navigation keys and three keyboard controls. The keys are data; the bar's
// content knows the session and nothing about where it is hosted.

/// The bar on the system keyboard's ten-column grid: two rows while one row
/// cannot hold the ten fixed keys and at least four more, one row otherwise.
/// From the bar's own width and nothing else.
struct RemoteBarLayout: Equatable {
    static let fixedKeys = 10
    /// One key and its gap, when the row is not limited by the width.
    static let minimumPitch: CGFloat = 44
    static let oneRowHeight: CGFloat = 52
    static let twoRowHeight: CGFloat = 94

    /// 1 or 2.
    var rows: Int
    /// Keys on one page of the paged strip.
    var pageColumns: Int
    var height: CGFloat

    init(width: CGFloat) {
        let oneRowFits = width >= CGFloat(Self.fixedKeys + 4) * Self.minimumPitch   // 616 points
        rows = oneRowFits ? 1 : 2
        pageColumns = oneRowFits
            ? max(4, Int((width - CGFloat(Self.fixedKeys) * Self.minimumPitch) / Self.minimumPitch))
            : Self.fixedKeys
        height = oneRowFits ? Self.oneRowHeight : Self.twoRowHeight
    }

    /// Each group's keys cut into pages; every group starts a new page.
    func pages<Key>(of groups: [[Key]]) -> [[Key]] {
        groups.flatMap { group in
            stride(from: 0, to: group.count, by: pageColumns).map { Array(group[$0..<min($0 + pageColumns, group.count)]) }
        }
    }

    /// The page of this layout that holds the first key of page `page` of
    /// `old`: where the strip goes when the bar changes its width, so that
    /// the keys the user was looking at are still in view.
    func page<Key>(showing page: Int, of old: RemoteBarLayout, in groups: [[Key]]) -> Int {
        let before = old.pages(of: groups).prefix(max(0, page)).reduce(0) { $0 + $1.count }
        var counted = 0
        for (index, keys) in pages(of: groups).enumerated() {
            counted += keys.count
            if before < counted { return index }
        }
        return 0
    }
}

/// One key of the bar.
struct RemoteBarKey: Identifiable, Equatable {
    /// What is drawn on the key.
    enum Face: Equatable {
        case text(String)
        /// The name of a system symbol.
        case symbol(String)
    }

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

    /// Also the key's accessibility identifier.
    var id: String
    var face: Face
    /// What VoiceOver says, and what the large content viewer shows.
    var label: String
    var action: Action

    static func key(_ name: String, _ face: Face, _ label: String, _ action: Action) -> RemoteBarKey {
        RemoteBarKey(id: "monitor.key.\(name)", face: face, label: label, action: action)
    }

    static func shortcut(_ name: String, _ face: Face, _ label: String, _ modifiers: [RemoteModifier],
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

/// What a key of the bar feels and sounds like. One light and one rigid
/// impact generator, attached to the view the keys are in.
@MainActor
final class MonitorKeyFeedback {
    private var light: UIImpactFeedbackGenerator?
    private var rigid: UIImpactFeedbackGenerator?

    func attach(to view: UIView) {
        light = UIImpactFeedbackGenerator(style: .light, view: view)
        rigid = UIImpactFeedbackGenerator(style: .rigid, view: view)
    }

    /// The keys are about to be used: the keyboard came up.
    func prepare() {
        light?.prepare()
        rigid?.prepare()
    }

    /// A key acted. `click` also plays the keyboard's own click, which the
    /// system plays only from an input or accessory view that asks for it,
    /// and only when the user has key clicks on.
    func keyActed(click: Bool = true) {
        light?.impactOccurred()
        light?.prepare()
        if click { UIDevice.current.playInputClick() }
    }

    /// A modifier went from armed to locked.
    func modifierLocked(click: Bool = true) {
        rigid?.impactOccurred()
        rigid?.prepare()
        if click { UIDevice.current.playInputClick() }
    }
}

/// The bar's content. It draws whatever layout it is given and calls the
/// session; it does not know where it is hosted.
struct RemoteKeyBar: View {
    let session: VNCMonitorSession
    let focus: MonitorKeyboardFocus
    var layout: RemoteBarLayout
    let feedback: MonitorKeyFeedback
    /// The Dictate key: the owner lets go of the keyboard and presents the
    /// dictation sheet.
    var onDictate: () -> Void

    /// The page of the strip the user is on: where the last scroll of
    /// theirs ended, or the first one when the keyboard comes up.
    @State private var place = 0
    /// The page that is in view, as the strip itself measures it: the dots.
    @State private var shownPage = 0
    /// The user's scroll is under way.
    @State private var scrolling = false

    static let rowHeight: CGFloat = 38
    static let dotsHeight: CGFloat = 7
    /// Two rows: how far the ten columns stand in from the bar's sides, so
    /// that a key sits over the keyboard's key in its column. The keyboard's
    /// own top row starts 6⅔ points in (measured on iOS 26.5 and 27.2 at 402
    /// points wide), and a key is its cell less 3 points.
    static let gridInset: CGFloat = 11.0 / 3

    var body: some View {
        let pc = session.server.effectiveVNCCommandSendsControl
        let fixed = RemoteBarKeys.fixed(pc: pc)
        let pages = layout.pages(of: RemoteBarKeys.groups(pc: pc))
        Group {
            if layout.rows == 2 {
                // The paged strip on top, the fixed keys next to the keyboard.
                VStack(spacing: 0) {
                    pageDots(count: pages.count)
                        .padding(.top, 2)
                    strip(pages)
                        .padding(.horizontal, Self.gridInset)
                    fixedRow(fixed)
                        .padding(.horizontal, Self.gridInset)
                        .padding(.top, 4)
                        .padding(.bottom, 5)
                }
            } else {
                HStack(spacing: 0) {
                    fixedRow(fixed)
                        .frame(width: CGFloat(RemoteBarLayout.fixedKeys) * RemoteBarLayout.minimumPitch)
                        .padding(.top, 5 + Self.dotsHeight)
                        .padding(.bottom, 2)
                    // A hairline between the keys that stay and the strip.
                    Color(.separator)
                        .frame(width: 0.5, height: 24)
                        .padding(.top, 5 + Self.dotsHeight)
                        .accessibilityHidden(true)
                    VStack(spacing: 0) {
                        pageDots(count: pages.count)
                            .padding(.top, 5)
                        strip(pages)
                            .padding(.bottom, 2)
                    }
                }
            }
        }
        .frame(height: layout.height)
        // Like the keyboard it sits on, the bar is dark whatever the app's
        // theme: the Monitor is a black surface.
        .environment(\.colorScheme, .dark)
        .onChange(of: focus.current == .systemKeyboard, initial: true) { _, up in
            guard up else { return }
            // Each time the keyboard comes up: the Shortcuts page.
            place = 0
            feedback.prepare()
        }
        .onChange(of: layout) { old, new in
            // A rotation: pages of another width. The user stays with the
            // keys they were looking at (`strip` goes there).
            place = new.page(showing: place, of: old, in: RemoteBarKeys.groups(pc: pc))
        }
    }

    // MARK: - Rows

    private func fixedRow(_ keys: [RemoteBarKey]) -> some View {
        HStack(spacing: 0) {
            ForEach(keys) { key in
                keyView(key)
            }
        }
        .frame(height: Self.rowHeight)
    }

    /// The paged strip: one page per group while a page holds ten keys, more
    /// when it holds fewer. A page that is not full keeps the grid.
    ///
    /// The strip is another scroll view in portrait than in landscape, and a
    /// new one starts at its first page, whatever it is told before it has a
    /// size. So it goes to `place` whenever its own geometry says that it
    /// shows another page and the user is not the one who is scrolling.
    private func strip(_ pages: [[RemoteBarKey]]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, keys in
                        HStack(spacing: 0) {
                            ForEach(keys) { key in
                                keyView(key)
                            }
                            ForEach(keys.count..<max(keys.count, layout.pageColumns), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase, context in
                // A new scroll view says once that it is idle, before
                // anybody has scrolled it.
                let ended = scrolling && phase == .idle
                scrolling = phase != .idle
                if ended { place = Self.page(in: context.geometry) }
            }
            .onScrollGeometryChange(for: StripView.self) { geometry in
                StripView(width: geometry.containerSize.width, contentWidth: geometry.contentSize.width,
                          page: Self.page(in: geometry))
            } action: { _, now in
                shownPage = now.page
                if !scrolling, now.page != place { proxy.scrollTo(place, anchor: .leading) }
            }
            .onChange(of: place) {
                if !scrolling, shownPage != place { proxy.scrollTo(place, anchor: .leading) }
            }
        }
        .frame(height: Self.rowHeight)
    }

    /// What of the strip's geometry can move it to another page.
    private struct StripView: Equatable {
        var width: CGFloat
        var contentWidth: CGFloat
        var page: Int
    }

    private static func page(in geometry: ScrollGeometry) -> Int {
        guard geometry.containerSize.width > 0 else { return 0 }
        return max(0, Int((geometry.contentOffset.x / geometry.containerSize.width).rounded()))
    }

    private func pageDots(count: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(Color.primary.opacity(index == shownPage ? 0.8 : 0.25))
                    .frame(width: 4, height: 4)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.dotsHeight)
        // Said as a page control is.
        .accessibilityElement()
        .accessibilityIdentifier("monitor.keybar.page")
        .accessibilityLabel("Key Page")
        .accessibilityValue("\(shownPage + 1) of \(count)")
    }

    // MARK: - One key

    @ViewBuilder
    private func keyView(_ key: RemoteBarKey) -> some View {
        switch key.action {
        case .modifier(let modifier):
            modifierKey(key, modifier)
        case .hold(let usage):
            HoldKey(key: key, session: session, feedback: feedback, usage: usage)
                .disabled(!sends)
                .opacity(sends ? 1 : Self.disabledOpacity)
        case .tap(let remoteKey):
            plainKey(key) { session.tapKey(remoteKey) }
        case .shortcut(let shortcut):
            plainKey(key) { session.perform(shortcut) }
        case .secureTyping:
            let on = focus.secureTyping
            RemoteKeyButton(key: key, face: .symbol(on ? "lock.fill" : "lock"), highlighted: on) {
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
            RemoteKeyButton(key: key) {
                feedback.keyActed()
                focus.keyboardWanted = false
            }
        }
    }

    /// The session drops keys unless it is connected: the keys say so.
    private var sends: Bool { session.state == .connected }

    private static let disabledOpacity = 0.4

    private func plainKey(_ key: RemoteBarKey, action: @escaping () -> Void) -> some View {
        RemoteKeyButton(key: key) {
            feedback.keyActed()
            action()
        }
        .disabled(!sends)
        .opacity(sends ? 1 : Self.disabledOpacity)
    }

    private func modifierKey(_ key: RemoteBarKey, _ modifier: RemoteModifier) -> some View {
        let state = session.modifierStates[modifier] ?? .off
        return RemoteKeyButton(key: key, highlighted: state != .off, locked: state == .locked,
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

    /// Locks `modifier` from whatever state it is in: two taps from off; from
    /// armed one more, or three when the first came too long ago to count as
    /// a double tap (that one then lets go).
    private func lock(_ modifier: RemoteModifier) {
        for _ in 0..<3 where session.modifierStates[modifier] != .locked {
            session.tapModifier(modifier)
        }
        feedback.modifierLocked()
    }
}

/// A key as it is drawn: the terminal bar's key, on the keyboard's grid. The
/// key fills its grid cell less three points on each side; the whole cell
/// takes the touch.
private struct RemoteKeyCap: ButtonStyle {
    var highlighted = false
    var locked = false
    var dot = false
    /// Told when a finger lands on the key and when it leaves.
    var onPressChange: ((Bool) -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(highlighted
                        ? Color.accentColor
                        : Color(configuration.isPressed ? .secondarySystemFill : .tertiarySystemFill))
            }
            .overlay(alignment: .bottom) {
                // Locked is told by shape, not by a second colour.
                if locked {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 14, height: 2)
                        .padding(.bottom, 4)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Caps Lock is on, on the hardware keyboard.
                if dot {
                    Circle()
                        .fill(highlighted ? Color.white : Color.accentColor)
                        .frame(width: 4, height: 4)
                        .padding(4)
                }
            }
            .padding(3)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                onPressChange?(pressed)
            }
    }
}

/// A key that acts when the finger lifts inside it. On release, because a
/// swipe across the paged strip must not type the key it started on.
private struct RemoteKeyButton: View {
    let key: RemoteBarKey
    /// Another face than the key's own (Secure Typing, when it is on).
    var face: RemoteBarKey.Face?
    var highlighted = false
    var locked = false
    var dot = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            RemoteKeyFace(face: face ?? key.face)
        }
        .buttonStyle(RemoteKeyCap(highlighted: highlighted, locked: locked, dot: dot))
        .accessibilityLabel(key.label)
        .accessibilityIdentifier(key.id)
        .accessibilityShowsLargeContentViewer { RemoteKeyLargeContent(key: key) }
    }
}

/// An arrow key: down on the host when the finger lands, up when it lifts or
/// the touch is cancelled, so the host sees a real hold and the key repeats.
private struct HoldKey: View {
    let key: RemoteBarKey
    let session: VNCMonitorSession
    let feedback: MonitorKeyFeedback
    let usage: Int

    /// A finger went down on the key since the button last acted.
    @State private var pressSeen = false

    private var press: RemoteKeyPress { RemoteKeyPress(source: .drawn, usage: usage) }

    var body: some View {
        Button {
            // An activation that no finger made (VoiceOver's): one tap of
            // the key. One that ends a touch has been sent already.
            guard !pressSeen else { return }
            feedback.keyActed()
            session.keyDown(press)
            session.keyUp(press.id)
        } label: {
            RemoteKeyFace(face: key.face)
        }
        .buttonStyle(RemoteKeyCap(onPressChange: { pressed in
            if pressed {
                pressSeen = true
                feedback.keyActed()
                session.keyDown(press)
            } else {
                session.keyUp(press.id)
                // After the button's own action, which runs in this turn
                // when the finger lifted inside the key.
                Task { @MainActor in pressSeen = false }
            }
        }))
        .accessibilityLabel(key.label)
        .accessibilityIdentifier(key.id)
        .accessibilityShowsLargeContentViewer { RemoteKeyLargeContent(key: key) }
        .onDisappear {
            // The key went away under the finger (a rotation redraws the bar).
            session.keyUp(press.id)
        }
    }
}

private struct RemoteKeyFace: View {
    let face: RemoteBarKey.Face

    var body: some View {
        switch face {
        case .text(let text):
            // The bar's metrics do not follow Dynamic Type, like the
            // keyboard's own key caps; the large content viewer does.
            if text.count >= 4 {
                Text(text)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(text)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .lineLimit(1)
            }
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 15, weight: .medium))
        }
    }
}

private struct RemoteKeyLargeContent: View {
    let key: RemoteBarKey

    var body: some View {
        switch key.face {
        case .text:
            Text(key.label)
        case .symbol(let name):
            Label(key.label, systemImage: name)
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
    private(set) var layout = RemoteBarLayout(width: 0)
    /// Tells the SwiftUI bar which layout to draw.
    var onLayout: (RemoteBarLayout) -> Void = { _ in }
    /// Tells where the bar's top edge is on the screen (in the screen's
    /// coordinates, as the interface is turned), and nil when the bar has
    /// left its window. The bar is the one thing that knows: with a hardware
    /// keyboard it is alone at the bottom, and UIKit's keyboard
    /// notifications then carry no frame that says where (seen on iOS 27.2).
    var onPlace: (CGFloat?) -> Void = { _ in }
    private var placeObservers: [NSObjectProtocol] = []

    init(content: AnyView) {
        host = UIHostingController(rootView: content)
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: RemoteBarLayout.twoRowHeight),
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
        let height = heightAnchor.constraint(equalToConstant: RemoteBarLayout.twoRowHeight)
        height.priority = .defaultHigh
        self.height = height
        let contentHeight = host.view.heightAnchor.constraint(equalToConstant: RemoteBarLayout.twoRowHeight)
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
        let next = RemoteBarLayout(width: bounds.width - insets.left - insets.right)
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
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let center = NotificationCenter.default
        placeObservers.forEach(center.removeObserver)
        placeObservers = []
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
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportPlace() }
            }
        }
        reportPlace()
    }

    private func reportPlace() {
        guard let window else { return }
        onPlace(convert(bounds, to: window.screen.coordinateSpace).minY)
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
        let feedback = MonitorKeyFeedback()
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
        feedback.attach(to: host)
        return host
    }

    /// The layout the host last measured, where the hosted bar reads it.
    @MainActor
    @Observable
    fileprivate final class LayoutBox {
        var layout = RemoteBarLayout(width: 0)
    }

    private struct HostedBar: View {
        let box: LayoutBox
        let session: VNCMonitorSession
        let focus: MonitorKeyboardFocus
        let feedback: MonitorKeyFeedback
        var onDictate: () -> Void

        var body: some View {
            RemoteKeyBar(session: session, focus: focus, layout: box.layout, feedback: feedback,
                         onDictate: onDictate)
        }
    }
}
