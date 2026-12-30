import SwiftUI

/// Keys the accessory bar can send (§4.2).
enum TerminalKey {
    case esc, tab, up, down, left, right, pipe, tilde, dash
    case slash, ctrlC, ctrlD, home, end, pageUp, pageDown

    /// Wire bytes; cursor keys (arrows + Home/End) honor DECCKM application
    /// cursor mode, matching what full-screen apps and multiplexers expect.
    func bytes(applicationCursor: Bool) -> [UInt8] {
        let esc: UInt8 = 0x1B
        switch self {
        case .esc: return [esc]
        case .tab: return [0x09]
        case .up: return [esc, applicationCursor ? 0x4F : 0x5B, 0x41]
        case .down: return [esc, applicationCursor ? 0x4F : 0x5B, 0x42]
        case .right: return [esc, applicationCursor ? 0x4F : 0x5B, 0x43]
        case .left: return [esc, applicationCursor ? 0x4F : 0x5B, 0x44]
        case .pipe: return [0x7C]
        case .tilde: return [0x7E]
        case .dash: return [0x2D]
        case .slash: return [0x2F]
        case .ctrlC: return [0x03]
        case .ctrlD: return [0x04]
        case .home: return [esc, applicationCursor ? 0x4F : 0x5B, 0x48]  // ESC O H / ESC[H
        case .end: return [esc, applicationCursor ? 0x4F : 0x5B, 0x46]   // ESC O F / ESC[F
        case .pageUp: return [esc, 0x5B, 0x35, 0x7E]    // ESC[5~
        case .pageDown: return [esc, 0x5B, 0x36, 0x7E]  // ESC[6~
        }
    }
}

/// The keys that the bar can have, by the names they are stored under. Eight
/// of them are always there. The others are on the strip that pages: which
/// ones, and in which order, the user says in Settings.
enum KeyBarItem: String, CaseIterable, Identifiable {
    case esc, tab, ctrl, prefix, up, down, left, right, pipe, tilde, dash, paste, attach
    case slash, ctrlC, ctrlD, home, end, pageUp, pageDown

    var id: String { rawValue }

    /// In the bar whatever the user chose, in the order they have there.
    static let alwaysThere: [KeyBarItem] = [.esc, .tab, .ctrl, .left, .down, .up, .right, .attach]

    /// What the user can put on the strip.
    static let forTheStrip = allCases.filter { !alwaysThere.contains($0) }

    /// The strip, used as the default and by "Reset to default". The first ten
    /// are one page of a phone held upright.
    static let defaultItems: [KeyBarItem] = [
        .prefix, .ctrlC, .ctrlD, .pipe, .tilde, .dash, .slash, .paste, .home, .end, .pageUp, .pageDown
    ]

    /// The default up to build 85, when all of the bar could be changed.
    private static let formerDefault: [KeyBarItem] = [
        .esc, .tab, .ctrl, .prefix, .up, .down, .left, .right, .pipe, .tilde, .dash, .paste, .attach
    ]

    /// The strip for a stored bar. A bar the user changed keeps its keys and
    /// their order, less those that are always there now, even when that
    /// leaves none. The former default is no choice of theirs, and gets
    /// today's. So does a list in which no key is known.
    static func strip(ofStoredBar names: [String]) -> [KeyBarItem] {
        let bar = names.compactMap(KeyBarItem.init(rawValue:))
        guard !bar.isEmpty, bar != formerDefault else { return defaultItems }
        return bar.filter { !alwaysThere.contains($0) }
    }

    /// What is stored for a strip: the whole bar. An earlier build, which
    /// knows no other keys than those in this list, still has its esc and its
    /// arrows then, and an empty strip is not mistaken for no list.
    static func storedBar(ofStrip strip: [KeyBarItem]) -> [String] {
        (alwaysThere + strip).map(\.rawValue)
    }

    /// The key's name: in Settings, and what VoiceOver says of it in the bar.
    var label: String {
        switch self {
        case .esc: return "Esc"
        case .tab: return "Tab"
        case .ctrl: return "Control"
        case .prefix: return "C-b (tmux prefix)"
        case .up: return "Arrow Up"
        case .down: return "Arrow Down"
        case .left: return "Arrow Left"
        case .right: return "Arrow Right"
        case .pipe: return "Pipe |"
        case .tilde: return "Tilde ~"
        case .dash: return "Dash -"
        case .paste: return "Paste"
        case .attach: return "Attach image or file"
        case .slash: return "Slash /"
        case .ctrlC: return "Ctrl-C (^C)"
        case .ctrlD: return "Ctrl-D (^D)"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        }
    }
}

/// The terminal's key bar: the Monitor's (`PagedKeyBar`) with the terminal's
/// keys. Ten are always there, and the strip pages through those the user
/// chose (`AppSettings.keyBarItems`). Unlike the Monitor's it does not belong
/// to the keyboard: it is the screen's bottom inset and stays when the
/// keyboard goes, on the page the user left it on.
struct KeyAccessoryBar: View {
    let bridge: TerminalBridge
    var onMic: () -> Void
    var onAttach: (AttachSource) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var repeating = KeyRepeat()
    @State private var feedback = KeyFeedback()
    @State private var place = 0

    var body: some View {
        let strip = settings.keyBarItems.map(\.barKey)
        KeyBarSpace(hasStrip: !strip.isEmpty) {
            GeometryReader { space in
                PagedKeyBar(fixed: TerminalBarKey.fixed, groups: [strip],
                            layout: KeyBarLayout(width: space.size.width, hasStrip: !strip.isEmpty),
                            place: $place, pageIdentifier: "terminal.keybar.page", keyView: keyView)
            }
        }
        .background(FeedbackView(feedback: feedback))
        // The keys are drawn as on the Monitor's bar, in plain colours: on a
        // material the menu key would come out darker than the others.
        .environment(\.backgroundMaterial, nil)
        .background(.bar)
        // A keyboard's keys do not trade places in a language that is written
        // from right to left: the arrow on the left goes left.
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: settings.keyBarItems) { place = 0 }
        .onChange(of: scenePhase) { if scenePhase != .active { repeating.releaseAll() } }
        .onDisappear { repeating.releaseAll() }
    }

    private var touch: TerminalBarTouch {
        TerminalBarTouch(bridge: bridge, repeating: repeating, onDictate: onMic)
    }

    @ViewBuilder
    private func keyView(_ key: TerminalBarKey) -> some View {
        switch key.action {
        case .hold(let sent):
            HoldKeyButton(key: key) {
                acted()
                touch.press(key, sending: sent)
            } onUp: {
                touch.release(key)
            }
        case .attach:
            Menu {
                ForEach(AttachSource.allCases, id: \.self) { source in
                    Button { onAttach(source) } label: { Label(source.label, systemImage: source.systemImage) }
                }
            } label: {
                KeyFaceView(face: key.face)
            }
            .menuStyle(.button)
            .buttonStyle(KeyCap())
            .named(after: key)
        case .ctrl:
            stickyKey(key, isOn: bridge.ctrlActive)
        case .prefix:
            stickyKey(key, isOn: bridge.prefixActive)
        case .send, .paste, .dictate, .toggleKeyboard:
            KeyButton(key: key) { tapped(key) }
        }
    }

    private func stickyKey(_ key: TerminalBarKey, isOn: Bool) -> some View {
        KeyButton(key: key, highlighted: isOn) { tapped(key) }
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func tapped(_ key: TerminalBarKey) {
        acted()
        touch.tap(key)
    }

    /// Without the keyboard's click, which plays only from the keyboard's own
    /// input and accessory views.
    private func acted() { feedback.keyActed(click: false) }
}

/// Gives the bar its height from the width it is offered, before anything in
/// it is laid out: the terminal above gets its size once, not first that over
/// a bar of another height.
private struct KeyBarSpace: Layout {
    var hasStrip: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: KeyBarLayout(width: width, hasStrip: hasStrip).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// The view that the haptics of the bar's keys belong to.
private struct FeedbackView: UIViewRepresentable {
    let feedback: KeyFeedback

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        feedback.attach(to: view)
        feedback.prepare()
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// iPhone Duo laptop mode with a hardware keyboard: no software keyboard
/// comes up, so the lower half carries the keys a hardware keyboard lacks or
/// buries, large enough to hit on a table: Esc, Tab, sticky Ctrl, the tmux
/// prefix, the arrows and dictation. Same bridge as the bar (`sendKey`, the
/// sticky Ctrl and prefix state) and the same dictation sheet (`onMic`).
/// `Color.primary`, because `.primary` in a button is the accent colour.
struct HardwareKeyPalette: View {
    @Bindable var bridge: TerminalBridge
    var onMic: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    key("esc", a11y: "Esc", id: "esc") { bridge.sendKey(.esc) }
                    key("tab", a11y: "Tab", id: "tab") { bridge.sendKey(.tab) }
                }
                GridRow {
                    sticky("ctrl", isOn: bridge.ctrlActive, a11y: "Control", id: "ctrl") {
                        bridge.ctrlActive.toggle()
                    }
                    sticky("C-b", isOn: bridge.prefixActive, a11y: "tmux prefix Control-B", id: "prefix") {
                        bridge.prefixActive.toggle()
                    }
                }
                GridRow {
                    Button(action: onMic) {
                        Label("Dictate", systemImage: "mic.fill")
                            .font(.system(size: 17, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: Self.keyHeight)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(Color.primary)
                    }
                    .accessibilityLabel("Dictate")
                    .accessibilityIdentifier("keyPalette.dictate")
                    .gridCellColumns(2)
                }
            }
            .frame(maxWidth: 2 * Self.keyWidth + 10)

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Color.clear.frame(width: Self.keyWidth, height: Self.keyHeight)
                    arrow(.up, "arrow.up", a11y: "Arrow Up")
                    Color.clear.frame(width: Self.keyWidth, height: Self.keyHeight)
                }
                GridRow {
                    arrow(.left, "arrow.left", a11y: "Arrow Left")
                    arrow(.down, "arrow.down", a11y: "Arrow Down")
                    arrow(.right, "arrow.right", a11y: "Arrow Right")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let keyWidth: CGFloat = 60
    private static let keyHeight: CGFloat = 50
    /// Three rows of keys, their spacing and the padding, plus room for the
    /// home indicator the lower half runs over.
    static let minimumHeight: CGFloat = 3 * keyHeight + 2 * 10 + 2 * 16 + 34

    private func key(_ label: String, a11y: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 17, weight: .medium, design: .monospaced))
                .frame(width: Self.keyWidth, height: Self.keyHeight)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Color.primary)
        }
        .accessibilityLabel(a11y)
        .accessibilityIdentifier("keyPalette.\(id)")
    }

    private func sticky(_ label: String, isOn: Bool, a11y: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 17, weight: .medium, design: .monospaced))
                .frame(width: Self.keyWidth, height: Self.keyHeight)
                .background(
                    isOn ? Color.accentColor : Color(.tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .foregroundStyle(isOn ? .white : .primary)
        }
        .accessibilityLabel(a11y)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("keyPalette.\(id)")
    }

    private func arrow(_ key: TerminalKey, _ symbol: String, a11y: String) -> some View {
        Button {
            bridge.sendKey(key)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: Self.keyWidth, height: Self.keyHeight)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Color.primary)
        }
        .accessibilityLabel(a11y)
        .accessibilityIdentifier("keyPalette.\(symbol)")
    }
}
