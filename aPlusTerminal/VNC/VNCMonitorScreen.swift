import Metal
import QuartzCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Full-screen monitor of a remote screen: a pinch-zoom/pan canvas that runs
/// edge to edge, state overlays and a floating pill (the way out, the
/// keyboard, the Control switch with the pointer mode, Quality, the pop-out,
/// and with a Mac in beta builds its displays and its sound) — plus opt-in
/// Control mode with a client-rendered cursor: a live keyboard with a key
/// bar, and the canvas as a trackpad (Trackpad mode: the pointer
/// moves relatively, a tap clicks where it is) or as the remote screen itself
/// (Touch mode: tap = click, drag = drag, long-press = right-click), with a
/// two-finger tap to right-click and two fingers to scroll in both.
/// Presented as a full-screen cover so the terminal tab's NavigationStack
/// (and its delicate tab-bar ownership) stays untouched. It has no navigation
/// bar of its own: the pill is the only way out, so it is always there.
/// On an iPhone Duo in the laptop pose the remote screen sits above the fold
/// and a drawn keyboard with its trackpad below it (`VNCLaptopDeck`).
struct VNCMonitorScreen: View {
    @Environment(VNCMonitorManager.self) private var vncManager
    @Environment(PiPCoordinator.self) private var pip
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let session: VNCMonitorSession

    /// Which of the two key views has the keys, and whether the user wants
    /// the system keyboard. New with every Monitor that appears, so a
    /// keyboard never comes up by surprise.
    @State private var focus = MonitorKeyboardFocus()
    @State private var showDictation = false
    /// Why a text was not typed; the notice goes after a few seconds.
    @State private var notTyped: MonitorNotTypedNotice?
    /// The serial of the last mode notice whose few seconds are over.
    @State private var modeNoticeDone = 0
    /// Whether the pill has faded to its resting state (the pill reports it).
    @State private var pillResting = false
    /// One of the pill's menus is open (the pill reports it).
    @State private var pillMenuOpen = false
    /// The Monitor is being left: nothing takes the keys any more.
    @State private var leaving = false
    /// iPhone Duo laptop pose: the fold, read as the terminal reads it
    /// (`DuoLaptopProbes`); see `laptopPose`.
    @State private var fold = DuoFold.flat
    /// The window's own safe-area insets, without any keyboard
    /// (`MonitorWindowInsets`). Nil until they have been read once.
    @State private var windowInsets: RemoteDeckInsets?
    /// The page the drawn keyboard's top row shows. Here and not in the deck,
    /// so that it outlives a fold.
    @State private var deckTopRow = RemoteDeckTopRow.shortcuts

    /// iPhone Duo laptop pose: the remote screen above the fold, the drawn
    /// keyboard and its trackpad below it. nil is the Standard layout, for
    /// every other pose, every other phone, the setting off and a pane too
    /// small for the keyboard.
    ///
    /// Only values change with it, never the view tree around the canvas:
    /// a fold keeps the same canvas (and its display link), connection,
    /// Control mode, key views and zoom, and only resizes the canvas.
    private var laptopPose: VNCLaptopPose? {
        var fold = fold
        #if DEBUG
        fold = TestSeed.seamFold(fold)
        #endif
        return VNCLaptopPose(fold: fold, enabled: settings.laptopLayoutWhenHalfFolded, insets: windowInsets)
    }

    /// Which key view should be first responder now.
    private func focusTarget(menuOpen: Bool) -> MonitorKeyFocus {
        let target = MonitorKeyFocus.target(
            // While reconnecting the keyboard stays up, so a short drop does
            // not take it down and raise it again; the session drops keys
            // meanwhile.
            connectedOrReconnecting: session.state == .connected || session.state == .reconnecting,
            controlEnabled: session.controlEnabled,
            keyboardWanted: focus.keyboardWanted,
            laptopPose: laptopPose != nil,
            sceneActive: scenePhase == .active,
            sheetPresented: showDictation
        )
        // While the view for hardware keys is first responder, an open menu
        // of the pill brings up the system keyboard, bare, for as long as it
        // is open (seen on iOS 26.5; with no first responder it does not).
        // So that view gives the keys up for the menu and takes them again
        // after it. With the system keyboard up nothing changes: it and its
        // key bar stay through a menu.
        return menuOpen && target == .hardwareKeys ? .none : target
    }

    /// First responder is moved here, by explicit calls at the moments that
    /// can change the answer, and never from a view update.
    private func applyFocus(menuOpen: Bool? = nil) {
        guard !leaving else { return }
        let inPose = laptopPose != nil, inFront = focusTarget(menuOpen: false) != .none
        func shown(with focus: MonitorKeyFocus) -> Bool {
            MonitorKeyFocus.showsModifiers(focus, laptopPose: inPose, monitorInFront: inFront)
        }
        let next = focusTarget(menuOpen: menuOpen ?? pillMenuOpen)
        // Locked modifiers and text that is still being typed outlive a move
        // of the focus from one thing that shows the modifiers to another
        // (the key bar, the drawn keyboard), and no other move.
        focus.apply(next, keepingInput: MonitorKeyFocus.keepsInput(
            shownNow: session.modifiersAreShown, next: next, laptopPose: inPose, monitorInFront: inFront))
        // What came of it, not what was wanted.
        session.modifiersAreShown = shown(with: focus.current)
    }

    private var keyHandlers: RemoteKeyCaptureView.Handlers {
        let session = session
        let focus = focus
        return RemoteKeyCaptureView.Handlers(
            keyDown: { session.keyDown($0) },
            keyUp: { session.keyUp($0) },
            shortcut: { session.perform($0) },
            text: { typeOnHost($0) },
            backspace: { session.tapKey(.named(.backspace)) },
            // Whatever is down is let go with the keys' focus: a modifier
            // that stayed locked with nothing on screen to unlock it would be
            // a trap. Not when a fold hands it from the key bar to the drawn
            // keyboard or back (`applyFocus`): then the move takes only the
            // hardware keys the view had down, which it releases itself.
            resigned: { if !focus.keepsInput { session.releaseAllInput() } }
        )
    }

    /// Text from the system keyboard or from dictation. The user is told of
    /// a text that is not typed (`MonitorNotTypedNotice`).
    private func typeOnHost(_ text: String) {
        if let notice = MonitorNotTypedNotice(result: session.typeText(text), text: text) {
            notTyped = notice
        }
    }

    var body: some View {
        let laptop = laptopPose
        ZStack {
            Color.black.ignoresSafeArea()

            MonitorWindowInsets { windowInsets = $0 }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            // Edge to edge: under the Dynamic Island and the home indicator,
            // and above the keyboard and its key bar. In the laptop pose it
            // ends at the fold: the deck below is the screen's bottom inset,
            // and its drawn keyboard counts as a keyboard that is up.
            GeometryReader { proxy in
                VNCFramebufferCanvas(session: session, laptopLayout: laptop != nil,
                                     keyboardUp: laptop != nil || focus.current == .systemKeyboard,
                                     onTouch: { applyFocus() })
                    .padding(.bottom, laptop == nil ? keyboardCover(of: proxy) : 0)
            }
            .ignoresSafeArea([.container, .keyboard], edges: laptop == nil ? .all : [])

            // The two key views. Outside every `if` and `switch`: a view
            // that is made anew is not first responder.
            MonitorKeyInput(
                focus: focus,
                handlers: keyHandlers,
                makeBar: {
                    RemoteKeyBarHost.accessory(session: session, focus: focus, onDictate: dictate)
                },
                // On the next turn: the view enters its window in the middle
                // of a view update.
                onWindow: { Task { @MainActor in applyFocus() } }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            #if MESHYY
            // Beta-only frame statistics, switched on in Settings →
            // Diagnostics. Drawn over the canvas, never part of it. Top
            // leading, and out of the pill's way when it is parked there.
            if settings.vncTelemetryOverlay && session.state == .connected {
                VNCTelemetryOverlay(telemetry: session.frameTelemetry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: settings.monitorPillCorner == .topLeading ? .topTrailing : .topLeading)
            } else if settings.vncFPSCounter && session.state == .connected {
                VNCFPSCounter(telemetry: session.frameTelemetry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: settings.monitorPillCorner == .topLeading ? .topTrailing : .topLeading)
            }
            #endif

            // What is left of the screen for content: the safe area, less
            // the keyboard and its key bar, and in laptop mode only what is
            // above the fold. The status cards are centred in it, and it is
            // the pill's room, so the pill is never under the Dynamic
            // Island, on the home indicator, behind the key bar or on the
            // band.
            GeometryReader { proxy in
                let room = CGSize(
                    width: proxy.size.width,
                    height: proxy.size.height - (laptop == nil ? keyboardCover(of: proxy) : 0)
                )
                ZStack {
                    statusOverlay
                    // What the session gave up to reach its mode, for six
                    // seconds; the pill's Quality menu keeps it.
                    if let notice = session.modeNotice, notice.serial > modeNoticeDone {
                        Text(notice.text)
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, 60)
                            .padding(.horizontal, 12)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("monitor.modeNotice")
                            .task(id: notice) {
                                try? await Task.sleep(for: .seconds(6))
                                guard !Task.isCancelled else { return }
                                modeNoticeDone = notice.serial
                            }
                    }
                    if let notTyped {
                        Text(notTyped.message)
                            .font(.footnote)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 12)
                            .transition(.opacity)
                            .accessibilityIdentifier("monitor.notTyped")
                            .task(id: notTyped) {
                                try? await Task.sleep(for: .seconds(notTyped.seconds))
                                guard !Task.isCancelled else { return }
                                self.notTyped = nil
                            }
                    }
                }
                .frame(width: room.width, height: room.height)
                VNCMonitorPill(
                    session: session,
                    area: CGRect(origin: .zero, size: room),
                    keyboardUp: focus.keyboardIsUp,
                    laptopPose: laptop != nil,
                    resting: $pillResting,
                    onKeyboard: {
                        focus.toggleKeyboard()
                        // Here and not only in `onChange` below, which does
                        // not see a wish that was true already.
                        applyFocus()
                    },
                    onMenu: { open in
                        pillMenuOpen = open
                        // A menu also closes because its entry left the
                        // Monitor: then the keys go to nobody.
                        applyFocus(menuOpen: open)
                    },
                    onLeave: { leave() }
                )
            }

            #if DEBUG
            if TestSeed.recordsMonitorInput {
                MonitorInputProbe(pillResting: pillResting, focus: focus.current,
                                  arrangement: laptop?.deck.arrangement)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            #endif
        }
        // Where the keyboard begins is the key bar's own word
        // (`keyboardCover`), not SwiftUI's keyboard safe area, which was
        // seen to be off by the home indicator's inset under a view that
        // ignores the container's safe area, and stale after a rotation
        // with the key bar alone at the bottom (iOS 26.5 and 27.2).
        .ignoresSafeArea(.keyboard)
        // Laptop pose only: the empty band and the deck, from the fold's top
        // edge to the bottom of the window (`DuoLaptopProbes` lets the
        // screen run there). The canvas, the status cards, the telemetry
        // overlay and the pill above all end at the fold.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let laptop {
                VNCLaptopDeck(session: session, pose: laptop, topRow: $deckTopRow,
                              onTouch: { applyFocus() }, onDictate: dictate)
            }
        }
        // The system keyboard's own edge is of no use here: the pose never
        // has that keyboard, and the Standard layout asks the key bar.
        .modifier(DuoLaptopProbes(fold: $fold, keyboardTop: .constant(nil), laptop: laptop != nil))
        .sheet(isPresented: $showDictation, onDismiss: { applyFocus() }) {
            DictationSheet { text, appendReturn in
                typeOnHost(appendReturn ? text + "\n" : text)
            }
        }
        // The navigation bar that sat under the status bar is gone, and its
        // clock would sit on the remote picture.
        .statusBarHidden(true)
        // Asks the system to dim the home indicator and to let the first
        // swipe up from the bottom edge only show it, so that a drag near
        // the remote screen's lower edge (a Mac's Dock) does not throw the
        // user out of the app. In the laptop pose at the sides too: the
        // drawn Tab, Caps Lock, Shift and fn are there, and a touch the
        // system looks at first would make them late.
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: laptop == nil ? .bottom : [.bottom, .horizontal])
        .animation(.easeOut(duration: 0.2), value: notTyped)
        // Who has the keys follows these five and the fold (below), and
        // nothing else.
        .onChange(of: session.state) { _, state in
            if state != .connected && state != .reconnecting {
                focus.keyboardWanted = false
            }
            applyFocus()
        }
        .onChange(of: session.controlEnabled) { _, enabled in
            if !enabled {
                focus.keyboardWanted = false
            }
            applyFocus()
        }
        .onChange(of: focus.keyboardWanted) { applyFocus() }
        // A sheet takes first responder and nothing gives it back.
        .onChange(of: showDictation) { applyFocus() }
        .onChange(of: scenePhase) { applyFocus() }
        .onChange(of: HardwareKeyboardMonitor.shared.isConnected) { _, connected in
            // Its keys' releases will never be reported.
            if !connected {
                session.releaseHardwareKeys()
            }
        }
        .onChange(of: laptop != nil) {
            // The screen changed shape under the fingers: what a touch holds
            // is let go. Text that is being typed stays.
            session.releaseTouchInput()
            // Into the pose the system keyboard goes away; out of it, it
            // comes back if it is still wanted. Locked modifiers stay when it
            // does; with no keyboard of either kind they go off.
            applyFocus()
        }
        .onAppear { pip.vncScreenAppeared(session) }
        .onDisappear {
            // "Back to Sessions" leaves the session connected: nothing may
            // stay down on its host while nobody is looking at it.
            session.releaseAllInput()
            pip.vncScreenDisappeared(session)
        }
    }

    /// How much of a view's bottom the keyboard and its key bar cover: the
    /// view is `proxy`'s, and the top edge is where the key bar says it is
    /// on the screen. Nothing while the system keyboard is not up, and
    /// never so much that less than a strip of the view is left.
    private func keyboardCover(of proxy: GeometryProxy) -> CGFloat {
        guard focus.current == .systemKeyboard, let top = focus.barTop else { return 0 }
        let frame = proxy.frame(in: .global)
        return min(max(0, frame.maxY - top), max(0, frame.height - 80))
    }

    /// The bar's Dictate key, and the drawn keyboard's. The keys' focus is
    /// let go first, by `apply`, so that it comes back when the sheet is
    /// gone.
    private func dictate() {
        focus.apply(.none)
        showDictation = true
    }

    /// Leaves the Monitor; the session stays as it is. The keys' focus goes
    /// first: a first responder must not outlive its screen.
    private func leave() {
        leaving = true
        focus.apply(.none)
        dismiss()
    }

    private func closeSession() {
        vncManager.close(session)
        leave()
    }

    /// The card for a session that is not connected.
    @ViewBuilder
    private var statusOverlay: some View {
        switch session.state {
        case .idle, .connecting:
            statusCard {
                ProgressView("Connecting to \(session.server.name)…")
            }
        case .authenticating:
            statusCard {
                ProgressView("Authenticating…")
            }
        case .reconnecting:
            statusCard {
                ProgressView("Reconnecting…")
            }
        case .suspended:
            VNCStateCard(
                systemImage: "pause.circle.fill",
                title: "Monitor Paused",
                message: "The connection was closed while the app was in the background.",
                primaryLabel: "Reconnect",
                onPrimary: { session.retry() },
                onClose: { closeSession() }
            )
        case .failed(let message):
            VNCStateCard(
                systemImage: "exclamationmark.triangle.fill",
                title: "Connection Failed",
                message: message,
                primaryLabel: "Retry",
                onPrimary: { session.retry() },
                onClose: { closeSession() }
            )
            #if MESHYY
            // Only when the backend's error carried the offer (PlusARD).
            .offering(unencryptedRetry: session.failureOffersUnencryptedRetry
                ? { session.retryWithoutEncryption() } : nil)
            #endif
        case .connected, .closed:
            EmptyView()
        }
    }

    private func statusCard(@ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Why the Monitor did not type a text, for the line that says so.
enum MonitorNotTypedNotice: Equatable {
    /// Longer than the keyboard types: refused whole.
    case tooLong
    /// The connection was not up. Only for a text of several characters: a
    /// dictated passage would otherwise be gone without a word (the Dictate
    /// sheet stays open while the Monitor reconnects). A single key that is
    /// dropped meanwhile needs no notice: "Reconnecting…" is on screen.
    case notConnected

    init?(result: VNCMonitorSession.TypedText, text: String) {
        switch result {
        case .typed: return nil
        case .tooLong: self = .tooLong
        case .notSent:
            guard text.count > 1 else { return nil }
            self = .notConnected
        }
    }

    var message: String {
        switch self {
        case .tooLong: "Too long to type (10,000 characters at most)."
        case .notConnected: "Not typed: the monitor was not connected."
        }
    }

    /// How long it stays. The second comes up behind the dictation sheet,
    /// which takes a moment to leave.
    var seconds: TimeInterval {
        switch self {
        case .tooLong: 3
        case .notConnected: 5
        }
    }
}

/// Failure/paused card matching the terminal screen's card treatment.
private struct VNCStateCard: View {
    let systemImage: String
    let title: String
    let message: String
    let primaryLabel: String
    var onPrimary: () -> Void
    var onClose: () -> Void
    #if MESHYY
    /// Set: the card also offers one connection without encryption.
    var unencryptedRetry: (() -> Void)?

    func offering(unencryptedRetry: (() -> Void)?) -> VNCStateCard {
        var card = self
        card.unencryptedRetry = unencryptedRetry
        return card
    }
    #endif

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                Button("Close", role: .cancel, action: onClose)
                    .buttonStyle(.bordered)
                Button(primaryLabel, action: onPrimary)
                    .buttonStyle(.borderedProminent)
            }
            #if MESHYY
            if let unencryptedRetry {
                VStack(spacing: 8) {
                    Button("Try VNC without encryption", action: unencryptedRetry)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("monitor.tryUnencrypted")
                    Text("Once: the password and everything on the screen then travel without the encrypted session, to a computer that has not proved who it is. Nothing is saved.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
            #endif
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(24)
    }
}

/// UIScrollView-hosted canvas showing the remote screen, with the
/// client-rendered cursor overlay and, in Control mode, the pointer: the
/// monitor's pointer mode decides whether its touches are a trackpad's or act
/// where they land. View-only unless the session's Control mode is enabled.
///
/// Frames do not come through SwiftUI: the canvas registers with the
/// session's renderer here and presents from its own display link.
/// `updateUIView` only carries the framebuffer size, the cursor, Control
/// mode, the pointer mode and whether the keyboard is up.
struct VNCFramebufferCanvas: UIViewRepresentable {
    let session: VNCMonitorSession
    /// iPhone Duo laptop mode: the canvas ends at the fold.
    var laptopLayout = false
    /// A keyboard is up: the system's with its key bar, or the laptop pose's
    /// drawn one.
    var keyboardUp = false
    /// A touch began on the canvas.
    var onTouch: () -> Void = {}

    func makeUIView(context: Context) -> VNCCanvasScrollView {
        let view = VNCCanvasScrollView()
        view.onPointer = { [weak session] action, point in
            session?.sendPointer(action, at: point)
        }
        view.onTap = { [weak session] point in
            session?.sendTap(at: point)
        }
        view.hostCursor = { [weak session] in
            session?.cursorPosition
        }
        view.attach(renderer: session.framebufferRenderer)
        return view
    }

    func updateUIView(_ view: VNCCanvasScrollView, context: Context) {
        view.onTouch = onTouch
        view.laptopLayout = laptopLayout
        view.input = VNCCanvasScrollView.InputState(pointerMode: session.server.effectiveVNCPointerMode,
                                                    keyboardUp: keyboardUp)
        view.display(
            size: session.framebufferSize,
            cursor: VNCCanvasScrollView.CursorState(
                shape: session.cursorShape,
                hotspot: session.cursorHotspot,
                position: session.cursorPosition,
                movedByTrackpad: session.pointerMovedByTrackpad
            ),
            controlEnabled: session.controlEnabled
        )
    }
}

final class VNCCanvasScrollView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    struct CursorState {
        var shape: CGImage?
        var hotspot: CGPoint
        var position: CGPoint?
        /// The trackpad below the fold put it there, not a touch on the canvas.
        var movedByTrackpad = false
    }

    /// What decides whose a touch is, beyond Control mode itself.
    struct InputState: Equatable {
        /// The monitor's pointer mode. It only matters with Control on.
        var pointerMode = VNCPointerMode.touch
        /// A keyboard is up: the system's, or the laptop pose's drawn one.
        var keyboardUp = false
    }

    /// Pointer events mapped to framebuffer pixels (Control mode only).
    var onPointer: ((VNCPointerAction, CGPoint) -> Void)?
    var onTap: ((CGPoint) -> Void)?
    /// A touch began on the canvas, in any mode. The screen makes sure the
    /// keys' focus is where it should be: a cheap net under everything that
    /// can move first responder without telling it.
    var onTouch: (() -> Void)?
    /// The session's cursor position now, which a trackpad gesture starts
    /// from. Without it (tests), the position the canvas was last shown.
    var hostCursor: (() -> CGPoint?)?

    /// Set before `display(size:cursor:controlEnabled:)`.
    var input = InputState() {
        didSet {
            guard input != oldValue else { return }
            if input.pointerMode != oldValue.pointerMode {
                applyInput()
            }
            if input.keyboardUp, !oldValue.keyboardUp {
                // The canvas is about to end above the keyboard (`layoutSubviews`
                // asks again once it has).
                followPointer(.viewportChanged)
            }
        }
    }

    /// The zooming container: its bounds are the coordinate space of
    /// `VNCPointMapping`, the cursor layer and the Metal view, whatever the
    /// zoom. Holds the fallback image as layer contents when there is no
    /// Metal.
    let imageView = UIView()
    /// The remote screen, at `VNCPointMapping.fittedRect` inside `imageView`,
    /// with a drawable of the framebuffer's full pixel size: zooming in
    /// samples full resolution.
    let metalView = VNCMetalLayerView()
    private let cursorLayer = CALayer()
    private var contentSizeSet = false
    private var framebufferSize: CGSize = .zero
    /// Pixel size of what the Metal layer shows (the presentation texture),
    /// which lags `framebufferSize` across a resize until the new
    /// framebuffer has content.
    private(set) var presentedContentSize: CGSize = .zero
    private var cursor = CursorState(shape: nil, hotspot: .zero, position: nil)
    /// The bounds size the content was last fitted to.
    private var fittedSize: CGSize = .zero
    /// iPhone Duo laptop pose (the canvas ends at the fold). Folding into or
    /// out of it while zoomed keeps what was in the middle, at the size it
    /// had on the glass; a rotation keeps what was in the middle, and the
    /// zoom (`VNCCanvasRefit`). The keyboard changes nothing but the visible
    /// part, unless the canvas outgrows its picture when it goes.
    var laptopLayout = false {
        didSet {
            guard laptopLayout != oldValue else { return }
            // The screen changed shape under the fingers: the session lets go
            // of what a touch holds, and no gesture that was in flight may
            // send its own release later.
            releaseGestures()
            setNeedsLayout()
        }
    }
    /// `laptopLayout` when the content was last fitted.
    private var fittedForLaptopLayout = false
    /// The bounds size at the last layout pass: a new one is a new visible
    /// part (the keyboard came or went, a rotation, a fold).
    private var laidOutSize: CGSize = .zero
    private typealias Shown = (view: VNCCanvasRefit.View, size: CGSize)
    /// What the canvas showed at the last layout pass. Kept for a refit: when
    /// the bounds change their size, the scroll view has already moved the
    /// offset to one the new size allows.
    private var shown: Shown = (VNCCanvasRefit.View(zoom: 1, offset: .zero), .zero)
    /// What it showed before its size last changed: where a fold starts from.
    /// The fold's flag and its new size can arrive in either order with other
    /// passes between them (following the pointer asks for one), so `shown`
    /// can be of the new size already when the flag comes.
    private var shownBefore: Shown = (VNCCanvasRefit.View(zoom: 1, offset: .zero), .zero)
    private var controlEnabled = false
    /// True between our leftDown and leftUp — the release must fire exactly
    /// once even across off-content exits and gesture cancellation.
    private var dragButtonHeld = false
    /// Touch mode's two-finger scroll: finger travel that has not made a
    /// whole wheel step yet, per axis.
    private var scrollRemainder = CGVector.zero
    /// The most fingers the scroll view's own pan takes in view-only: what
    /// UIKit set before Control narrowed it to three (for a scroll view that
    /// zooms, two).
    private var viewOnlyPanTouches = Int.max

    /// Trackpad mode's surface: the whole canvas, margins included, feeding
    /// raw touches to the pointer model (the view the laptop deck uses). It
    /// is hit only in Control mode with the Trackpad pointer mode; otherwise
    /// touches reach `imageView` and its recognizers.
    let trackpadSurface = VNCTrackpadView(identifier: "monitor.canvas.trackpad", label: "Remote Screen Trackpad")

    private var renderer: VNCFramebufferRenderer?
    private var displayLink: CADisplayLink?
    private var isInBackground = false
    /// Last tick that had (or was waiting for) a frame; the link pauses
    /// after `idleInterval` without one, and the renderer wakes it.
    private var lastActiveTick: CFTimeInterval = 0
    private static let idleInterval: CFTimeInterval = 0.5

    #if MESHYY
    /// Beta-only: a Mac's video, in a layer of its own under `metalView`,
    /// which is hidden while video shows. Made when the first picture is
    /// drawn, and gone soon after video ends: its drawables are as large as
    /// the canvas on the glass.
    private var videoLayerView: VNCVideoLayerView?
    var videoView: VNCVideoLayerView {
        if let videoLayerView { return videoLayerView }
        let view = VNCVideoLayerView(device: renderer?.metal?.device)
        view.drawables.setReturnHandler(Self.drawableHandler(for: self))
        imageView.insertSubview(view, belowSubview: metalView)
        videoLayerView = view
        videoEndedAt = nil
        return view
    }
    /// Where the picture on the screen is. Nil while no video shows.
    private(set) var videoShownAt: VNCVideoPlace?
    /// The display's refresh now, until something has been drawn for it.
    private var videoRefresh: VNCVideoRefresh?
    /// The last tick's, and whether the layout pass that ends its turn is
    /// still to come.
    private var videoTick: (refresh: VNCVideoRefresh, isOpen: Bool)?
    /// The tick at which the surface took over from video.
    private var videoEndedAt: CFTimeInterval?
    /// How long the hidden video layer stays: the transaction that puts the
    /// surface in its place needs a few refreshes to reach the glass.
    private static let videoLayerStays: CFTimeInterval = 0.1
    #endif

    private let touchReporter = VNCTouchBeganReporter()
    // Touch mode's recognizers, on `imageView`. Not private: the tests ask
    // about each of them by identity.
    private(set) lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))
    private(set) lazy var longPressRecognizer = UILongPressGestureRecognizer(target: self,
                                                                             action: #selector(handleLongPress))
    private(set) lazy var dragRecognizer: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDrag))
        pan.maximumNumberOfTouches = 1
        return pan
    }()
    /// A tap with two fingers: a right click under the middle of them.
    private(set) lazy var twoFingerTapRecognizer: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap))
        tap.numberOfTouchesRequired = 2
        return tap
    }()
    /// Two fingers moving together: the host's wheel, under the middle of
    /// them.
    private(set) lazy var twoFingerScrollRecognizer: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerScroll))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        return pan
    }()

    /// Default arrow drawn once — shown until the server sends a shape
    /// (macOS Screen Sharing never does; probe-verified).
    private static let defaultArrow: CGImage? = {
        let size = CGSize(width: 12, height: 19)
        let renderer = UIGraphicsImageRenderer(size: size, format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            return format
        }())
        return renderer.image { context in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: 16))
            path.addLine(to: CGPoint(x: 4, y: 12.5))
            path.addLine(to: CGPoint(x: 7, y: 19))
            path.addLine(to: CGPoint(x: 9.5, y: 17.8))
            path.addLine(to: CGPoint(x: 6.5, y: 11.5))
            path.addLine(to: CGPoint(x: 11.5, y: 11))
            path.close()
            UIColor.black.setFill()
            path.fill()
            UIColor.white.setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }.cgImage
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        // The canvas runs under the Dynamic Island and the home indicator,
        // and the picture is fitted to all of it: no inset of the system's
        // moves or shrinks the content.
        contentInsetAdjustmentBehavior = .never
        accessibilityIdentifier = "monitor.canvas"
        imageView.layer.contentsGravity = .resizeAspect
        imageView.layer.contentsScale = 1
        // Linear, not trilinear: trilinear regenerates a full mip chain for
        // the (large) remote-screen texture on EVERY frame.
        imageView.layer.minificationFilter = .linear
        imageView.layer.magnificationFilter = .linear
        addSubview(imageView)
        // Touches belong to imageView's recognizers.
        metalView.isUserInteractionEnabled = false
        imageView.addSubview(metalView)
        cursorLayer.isHidden = true
        // Above the Metal view's layer (zPosition 0).
        cursorLayer.zPosition = 10
        imageView.layer.addSublayer(cursorLayer)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)

        touchReporter.onTouch = { [weak self] in self?.onTouch?() }
        addGestureRecognizer(touchReporter)

        for recognizer in [tapRecognizer, longPressRecognizer, dragRecognizer,
                           twoFingerTapRecognizer, twoFingerScrollRecognizer] {
            recognizer.delegate = self
            imageView.addGestureRecognizer(recognizer)
        }
        imageView.isUserInteractionEnabled = true

        // Above the Metal view, so it is what a touch hits while it is on.
        trackpadSurface.frame = imageView.bounds
        trackpadSurface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        trackpadSurface.onPointer = { [weak self] action, point in
            self?.onPointer?(action, point)
        }
        trackpadSurface.cursor = { [weak self] in
            self?.pointerPosition
        }
        trackpadSurface.pinchMayBegin = { [weak self] in
            self?.pinchMayBegin() ?? true
        }
        imageView.addSubview(trackpadSurface)

        viewOnlyPanTouches = panGestureRecognizer.maximumNumberOfTouches
        applyInput()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize { shownBefore = shown }
        // An iPhone Duo folded into or out of the laptop pose. The flag and
        // the new size can arrive in either order; the flag's setter asks for
        // this layout pass again.
        let folded = laptopLayout != fittedForLaptopLayout && bounds.size != fittedSize
        // The phone turned, or the canvas grew taller than the zoomed layout
        // (the keyboard went away). Laid out for the old width the picture
        // would be a strip with black around it, and in Trackpad mode the
        // surface, which is as large as the layout, would leave a part of the
        // canvas that no finger can use. A canvas that grows in the laptop
        // pose is being unfolded: the flag that says so is on its way.
        let outgrown = !isZooming && (bounds.width != fittedSize.width
            || (!laptopLayout && imageView.frame.height < bounds.height))
        var kept: VNCCanvasRefit.View?
        if contentSizeSet, zoomScale != minimumZoomScale, folded || outgrown {
            // Lay the content out for the new size (below, at zoom 1), then
            // show the same place of the remote screen again.
            let from = folded ? shownBefore : shown
            kept = VNCCanvasRefit.keeping(from.view, scale: folded ? .onTheGlass : .zoom,
                                          viewport: from.size, laidOutFor: fittedSize, to: bounds.size,
                                          content: framebufferSize, limits: minimumZoomScale...maximumZoomScale)
            setZoomScale(minimumZoomScale, animated: false)
            contentOffset = .zero
        }
        if !contentSizeSet || zoomScale == minimumZoomScale {
            // All of the canvas, from the content's origin: after a pinch back
            // from a canvas that changed size while it was zoomed (the
            // keyboard, a rotation), `bounds` still starts at the old offset,
            // and a picture fitted there is out of sight once the offset is
            // put right.
            if contentOffset != .zero { contentOffset = .zero }
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
            contentSizeSet = true
            fittedSize = bounds.size
            fittedForLaptopLayout = laptopLayout
        }
        if let kept {
            setZoomScale(kept.zoom, animated: false)
            contentOffset = kept.offset
        }
        layoutMetalView()
        #if MESHYY
        layoutVideo()
        #endif
        // Rotation/size changes arrive without a new frame — the overlay
        // must re-map or it drifts (review finding).
        layoutCursor()
        if bounds.size != laidOutSize || kept != nil {
            laidOutSize = bounds.size
            // This is where the keyboard's arrival, or a fold, actually
            // shrinks the canvas: bring the pointer back into what is left
            // to see.
            followPointer(.viewportChanged)
        }
        shown = (VNCCanvasRefit.View(zoom: zoomScale, offset: contentOffset), bounds.size)
    }

    /// In `imageView`'s own (unzoomed) coordinates, like the cursor layer,
    /// so the zoom transform scales both together.
    private func layoutMetalView() {
        let fitted = VNCPointMapping.fittedRect(content: presentedContentSize, in: imageView.bounds.size)
        if metalView.frame != fitted { metalView.frame = fitted }
        // The trackpad surface is all of `imageView`, margins included.
        if trackpadSurface.frame != imageView.bounds { trackpadSurface.frame = imageView.bounds }
    }

    func display(size: CGSize, cursor: CursorState, controlEnabled: Bool) {
        framebufferSize = size
        trackpadSurface.framebufferSize = size
        let moved = cursor.position != self.cursor.position
        self.cursor = cursor
        if self.controlEnabled != controlEnabled {
            self.controlEnabled = controlEnabled
            applyInput()
        }
        layoutCursor()
        if moved {
            followPointer(.pointerMoved)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    // MARK: - Presentation (display link)

    /// Called once, from `makeUIView`.
    func attach(renderer: VNCFramebufferRenderer) {
        self.renderer = renderer
        metalView.configure(device: renderer.metal?.device)
        renderer.setFrameReadyHandler(Self.wakeHandler(for: self))
        // A still remote screen sends nothing: show the frame already copied.
        renderer.requestRedisplay()
    }

    /// A frame became ready while the link idled: wake it (one hop per wake,
    /// not per frame). Built nonisolated: the renderer calls it on the backend's
    /// receive task.
    private nonisolated static func wakeHandler(for canvas: VNCCanvasScrollView) -> () -> Void {
        { [weak canvas] in
            Task { @MainActor in canvas?.resumeDisplayLink() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            isInBackground = UIApplication.shared.applicationState == .background
            resumeDisplayLink()
        } else {
            // Off screen (the Monitor was dismissed): no ticks, and the run
            // loop's reference to the link goes.
            displayLink?.invalidate()
            displayLink = nil
            #if MESHYY
            videoShownAt = nil
            dropVideoLayer()
            renderer?.videoScreenWentAway()
            #endif
        }
    }

    @objc private func appDidEnterBackground() {
        isInBackground = true
        displayLink?.isPaused = true
    }

    @objc private func appWillEnterForeground() {
        isInBackground = false
        resumeDisplayLink()
    }

    /// Runs the link if the Monitor is on screen and the app in front.
    private func resumeDisplayLink() {
        guard window != nil, !isInBackground, renderer != nil else { return }
        if displayLink == nil {
            // The proxy holds this view weakly: the run loop retains the link
            // and the link its target, which must not keep the view alive.
            let link = CADisplayLink(target: VNCDisplayLinkProxy(self), selector: #selector(VNCDisplayLinkProxy.tick(_:)))
            // VNC servers rarely exceed 60 updates a second; 120 Hz would
            // only burn battery.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            // Common modes: keep presenting while a pinch or pan tracks.
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        lastActiveTick = CACurrentMediaTime()
        displayLink?.isPaused = false
    }

    /// Whether the display link exists and is ticking (tests).
    var isDisplayLinkRunning: Bool {
        displayLink.map { !$0.isPaused } ?? false
    }

    #if MESHYY
    /// How fast the display link may tick (tests).
    var displayLinkRange: CAFrameRateRange? { displayLink?.preferredFrameRateRange }
    #endif

    /// One display-link tick (`timestamp`: the link's, in media time;
    /// `target`: when the refresh it is for will be on the glass).
    func presentFrame(at timestamp: CFTimeInterval, target: CFTimeInterval? = nil) {
        guard let renderer else { return }
        #if MESHYY
        let showsVideo = renderer.showsVideo
        // Updates get by with 30. Video is even at 60 or not at all.
        let slowest: Float = showsVideo ? 60 : 30
        if let displayLink, displayLink.preferredFrameRateRange.minimum != slowest {
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: slowest, maximum: 60, preferred: 60)
        }
        if showsVideo {
            // Not here: something may still move the canvas in this turn (a
            // finger, the pointer, a bounce, the keyboard). The layout pass
            // that ends the turn knows the last place and draws once, or, with
            // no drawable free and the canvas at rest, the one when the first
            // comes back (`drawableHandler`).
            renderer.videoRefreshBegins()
            let refresh = VNCVideoRefresh(timestamp: timestamp, target: target)
            videoRefresh = refresh
            videoTick = (refresh, true)
            setNeedsLayout()
            pauseIfIdle(at: timestamp)
            return
        }
        if let videoEndedAt, timestamp - videoEndedAt > Self.videoLayerStays { dropVideoLayer() }
        // Back from video: the surface's picture and the layers change
        // together (`endVideo`).
        metalView.metalLayer.presentsWithTransaction = metalView.isHidden
        #endif
        switch renderer.present(in: metalView.metalLayer) {
        case .presented(let size):
            lastActiveTick = timestamp
            if metalView.isHidden || imageView.layer.contents != nil {
                imageView.layer.contents = nil
                metalView.isHidden = false
            }
            #if MESHYY
            endVideo(at: timestamp)
            #endif
            if size != presentedContentSize {
                presentedContentSize = size
                layoutMetalView()
            }
        case .image(let image):
            lastActiveTick = timestamp
            metalView.isHidden = true
            imageView.layer.contents = image
            #if MESHYY
            endVideo(at: timestamp)
            #endif
        case .busy:
            lastActiveTick = timestamp
        case .nothingNew:
            pauseIfIdle(at: timestamp)
        }
    }

    /// Nothing for a while (a still remote screen): stop ticking until the
    /// renderer has a frame again.
    private func pauseIfIdle(at timestamp: CFTimeInterval) {
        if timestamp - lastActiveTick > Self.idleInterval, renderer?.consumerWillIdle() == true {
            displayLink?.isPaused = true
        }
    }

    #if MESHYY
    // MARK: - Video

    /// Where a picture of a screen of this size goes: the place its surface
    /// has, which is the one pointer positions are worked out for, whatever
    /// the picture's own size.
    ///
    /// The layer is as large as the picture while all of it shows, and moves
    /// and turns with `imageView` like the surface's. Zoomed in it is the
    /// visible part, so that no more is drawn than can be seen. The canvas is
    /// then taken as large as it was fitted: the keyboard's coming and going
    /// uncovers nothing that is not drawn.
    private func videoPlace(of screen: CGSize) -> VNCVideoPlace {
        let glass = max(1, traitCollection.displayScale)
        let fitted = VNCPointMapping.fittedRect(content: screen, in: imageView.bounds.size)
        guard zoomScale > minimumZoomScale else {
            func whole(_ value: CGFloat) -> CGFloat { (value * glass).rounded() / glass }
            let frame = CGRect(x: whole(fitted.minX), y: whole(fitted.minY),
                               width: whole(fitted.maxX) - whole(fitted.minX),
                               height: whole(fitted.maxY) - whole(fitted.minY))
            return VNCVideoPlace(screen: screen, fitted: fitted, frame: frame, placement: VNCVideoPlacement(
                pane: frame.size, picture: CGRect(origin: .zero, size: frame.size), scale: glass))
        }
        let visible = CGRect(origin: bounds.origin, size: CGSize(width: max(bounds.width, fittedSize.width),
                                                                 height: max(bounds.height, fittedSize.height)))
        let picture = imageView.convert(fitted, to: self).offsetBy(dx: -visible.minX, dy: -visible.minY)
        return VNCVideoPlace(screen: screen, fitted: fitted, frame: imageView.convert(visible, from: self),
                             placement: VNCVideoPlacement(pane: visible.size, picture: picture, scale: glass))
    }

    /// Draws what this refresh owes: a new picture, or the one on the screen
    /// for the place a pinch, a pan or a rotation gave it, or both in one.
    ///
    /// A move after the tick's turn waits for the next tick. Drawn at once it
    /// would take the drawable that tick needs, and come on the glass a
    /// refresh later than the tick's own: from then on every third picture
    /// was lost. But it is drawn while a drawable is free when the next tick
    /// is further away than that. In Low Power Mode the link ticks less
    /// often than the canvas moves, and zoomed in the layer is no larger than
    /// what can be seen: moved on without a drawing, it leaves an edge bare.
    /// For the same reason a canvas of another size does not wait.
    private func layoutVideo() {
        let isTicksTurn = videoTick?.isOpen == true
        videoTick?.isOpen = false
        guard let renderer, renderer.showsVideo, framebufferSize != .zero, !bounds.isEmpty,
              isTicksTurn || !ticksAtEveryRefresh || !hasMovedFromVideo else {
            return keepVideoOnItsPicture()
        }
        let refresh = videoRefresh
        switch renderer.presentVideo(in: videoView, for: refresh, shownAt: videoShownAt, placing: videoPlace(of:)) {
        case .nothingNew:
            videoRefresh = nil
        case .busy:
            // Still owed: a drawable that comes back brings another layout
            // pass, and the next tick one in any case.
            keepVideoOnItsPicture()
            if let refresh { lastActiveTick = refresh.timestamp } else { resumeDisplayLink() }
        case .drawn(let place):
            videoRefresh = nil
            videoEndedAt = nil
            // Over a still picture the link may be paused: the next move
            // needs its tick.
            if let refresh { lastActiveTick = refresh.timestamp } else { resumeDisplayLink() }
            moveVideoLayer(to: place)
            if videoView.isHidden {
                videoView.isHidden = false
                metalView.isHidden = true
                imageView.layer.contents = nil
            }
        }
    }

    /// The next tick is no further away than a sixtieth of a second.
    private var ticksAtEveryRefresh: Bool {
        guard let videoTick, displayLink?.isPaused != true else { return false }
        return videoTick.refresh.duration < 1.0 / 40
    }

    /// The picture on the screen was drawn for another place, but for as many
    /// pixels.
    private var hasMovedFromVideo: Bool {
        guard let shown = videoShownAt else { return false }
        let place = videoPlace(of: shown.screen)
        return place != shown && place.placement.paneWidth == shown.placement.paneWidth
            && place.placement.paneHeight == shown.placement.paneHeight
    }

    /// The canvas has moved and nothing can be drawn now. The layer moves with
    /// what it shows until the next tick draws it for its new place.
    private func keepVideoOnItsPicture() {
        guard var shown = videoShownAt else { return }
        let place = videoPlace(of: shown.screen)
        guard place != shown else { return }
        if place.fitted != shown.fitted, shown.fitted.width > 0, shown.fitted.height > 0 {
            let scale = CGSize(width: place.fitted.width / shown.fitted.width,
                               height: place.fitted.height / shown.fitted.height)
            shown.frame = CGRect(x: place.fitted.minX + (shown.frame.minX - shown.fitted.minX) * scale.width,
                                 y: place.fitted.minY + (shown.frame.minY - shown.fitted.minY) * scale.height,
                                 width: shown.frame.width * scale.width, height: shown.frame.height * scale.height)
            shown.fitted = place.fitted
            moveVideoLayer(to: shown)
        }
        resumeDisplayLink()
    }

    private func moveVideoLayer(to place: VNCVideoPlace) {
        videoShownAt = place
        guard videoView.frame != place.frame else { return }
        if zoomScale > minimumZoomScale {
            // Its shape changes with the canvas's: stretched from the old one
            // to the new it would show a distorted picture.
            UIView.performWithoutAnimation { videoView.frame = place.frame }
        } else {
            videoView.frame = place.frame
        }
    }

    /// The surface is on the screen again.
    private func endVideo(at timestamp: CFTimeInterval) {
        guard videoShownAt != nil else { return }
        videoShownAt = nil
        videoRefresh = nil
        videoTick = nil
        videoView.isHidden = true
        videoEndedAt = timestamp
    }

    /// Gives the video layer's drawables back.
    private func dropVideoLayer() {
        videoLayerView?.removeFromSuperview()
        videoLayerView = nil
        videoRefresh = nil
        videoTick = nil
        videoEndedAt = nil
    }

    /// A drawable has come back for which this refresh's drawing waits: it
    /// goes out now, if the canvas is at rest (`layoutVideo`). Left to UIKit's
    /// next layout pass, which comes with the next refresh, it was too late.
    /// Most drawings need no second try: the tick itself knows of a drawable
    /// that is about to be free (`VNCVideoDrawables.take`).
    /// Built nonisolated: the glass answers on a thread of Metal's.
    private nonisolated static func drawableHandler(for canvas: VNCCanvasScrollView) -> @Sendable () -> Void {
        { [weak canvas] in
            Task { @MainActor in
                guard let canvas, canvas.videoRefresh != nil else { return }
                canvas.setNeedsLayout()
                canvas.layoutIfNeeded()
            }
        }
    }
    #endif

    // MARK: - Control gestures

    /// Control on in Touch mode: a touch acts where it lands, through the
    /// recognizers on `imageView`.
    private var touchModeActive: Bool {
        controlEnabled && input.pointerMode == .touch
    }

    /// Control on in Trackpad mode: every touch on the canvas is the
    /// trackpad surface's.
    private var trackpadModeActive: Bool {
        controlEnabled && input.pointerMode == .trackpad
    }

    /// Whose a touch is, whenever Control or the pointer mode changes.
    ///
    /// | | View-only | Control, Touch | Control, Trackpad |
    /// |---|---|---|---|
    /// | The canvas's own pan | one finger (two at most, UIKit's own limit) | three fingers | three fingers |
    /// | Tap, long press, drag, two-finger tap and scroll | off | on | off |
    /// | The trackpad surface | off | off | on |
    ///
    /// In Control mode one and two fingers belong to the host, a pinch zooms
    /// the canvas and three fingers pan it when it is zoomed in.
    private func applyInput() {
        // A gesture of the mode that ends here must not strand its button.
        releaseGestures()
        if controlEnabled {
            panGestureRecognizer.minimumNumberOfTouches = 3
            panGestureRecognizer.maximumNumberOfTouches = 3
        } else {
            panGestureRecognizer.minimumNumberOfTouches = 1
            panGestureRecognizer.maximumNumberOfTouches = viewOnlyPanTouches
        }
        let touch = touchModeActive
        for recognizer in [tapRecognizer, longPressRecognizer, dragRecognizer,
                           twoFingerTapRecognizer, twoFingerScrollRecognizer] {
            recognizer.isEnabled = touch
        }
        let trackpad = trackpadModeActive
        trackpadSurface.isUserInteractionEnabled = trackpad
        trackpadSurface.isAccessibilityElement = trackpad
        // A touch reaches the trackpad at once, and not after the scroll
        // view's wait to see whether it is a scroll of its own.
        delaysContentTouches = !trackpad
        accessibilityValue = !controlEnabled ? "View only" : (trackpad ? "Trackpad" : "Touch")
    }

    /// Ends whatever gesture is in flight as if the system had taken its
    /// touches: a held button is released, once, and nothing of it is a tap
    /// any more. When the pointer mode or Control changes, and on a fold. The
    /// session has let go already at those moments; its gates drop or absorb
    /// the release sent here.
    private func releaseGestures() {
        trackpadSurface.cancel()
        scrollRemainder = .zero
        if dragButtonHeld {
            dragButtonHeld = false
            onPointer?(.leftUp, pointerPosition ?? .zero)
        }
    }

    /// Where the host's pointer is, as well as the canvas can know: the
    /// session's word now, or else the position it was last shown.
    private var pointerPosition: CGPoint? {
        hostCursor?() ?? cursor.position
    }

    private func framebufferPoint(for gesture: UIGestureRecognizer) -> CGPoint? {
        VNCPointMapping.framebufferPoint(
            from: gesture.location(in: imageView),
            content: framebufferSize,
            container: imageView.bounds.size
        )
    }

    // The handlers are not private: the tests call them with recognizers
    // whose state and location they script.

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let point = framebufferPoint(for: gesture) else { return }
        onTap?(point)
    }

    /// Touch mode: a right click at the pixel under the middle of the two
    /// fingers. Nothing in the margin around the picture.
    @objc func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let point = framebufferPoint(for: gesture) else { return }
        onPointer?(.rightClick, point)
    }

    /// Touch mode: the host's wheel, at the pixel under the middle of the
    /// two fingers, one step per `VNCTrackpadModel.pointsPerScrollStep` of
    /// travel on each axis with the remainder kept, in the trackpad's
    /// direction: fingers moving up show what is below.
    @objc func handleTwoFingerScroll(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            scrollRemainder = .zero
            fallthrough
        case .changed:
            let translation = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            scrollRemainder.dx += translation.x
            scrollRemainder.dy += translation.y
            let vertical = VNCTrackpadModel.takeSteps(from: &scrollRemainder.dy)
            let horizontal = VNCTrackpadModel.takeSteps(from: &scrollRemainder.dx)
            guard vertical != 0 || horizontal != 0, let point = framebufferPoint(for: gesture) else { return }
            for _ in 0..<abs(vertical) {
                onPointer?(.scroll(vertical < 0 ? .down : .up), point)
            }
            for _ in 0..<abs(horizontal) {
                onPointer?(.scroll(horizontal < 0 ? .right : .left), point)
            }
        default:
            break
        }
    }

    @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard let point = framebufferPoint(for: gesture) else { return }
            // A held touch is a right-click, never also a drag: cancel the
            // pan (disable/enable resets its tracking) so "hold then move"
            // can't chase the right-click with a left-drag through the
            // just-opened context menu (review finding). Movement before
            // the hold threshold fails the long-press naturally, so real
            // drags are unaffected.
            dragRecognizer.isEnabled = false
            onPointer?(.move, point)
            onPointer?(.rightClick, point)
        case .ended, .cancelled, .failed:
            dragRecognizer.isEnabled = touchModeActive
        default:
            break
        }
    }

    @objc func handleDrag(_ gesture: UIPanGestureRecognizer) {
        guard let point = framebufferPoint(for: gesture) else {
            if dragButtonHeld, gesture.state == .ended || gesture.state == .cancelled {
                // Finger left the content mid-drag: release where we last were.
                dragButtonHeld = false
                onPointer?(.leftUp, cursor.position ?? .zero)
            }
            return
        }
        switch gesture.state {
        case .began:
            dragButtonHeld = true
            onPointer?(.move, point)
            onPointer?(.leftDown, point)
        case .changed:
            onPointer?(.move, point)
        case .ended, .cancelled:
            // Guarded so a cancel arriving after an off-content release (or
            // the long-press disabling us) can never double-release or
            // strand a phantom up-event.
            if dragButtonHeld {
                dragButtonHeld = false
                onPointer?(.leftUp, point)
            }
        default:
            break
        }
    }

    // MARK: - Which gestures share the canvas

    /// What a recognizer on the canvas is, for the table of gestures that may
    /// run together.
    func kind(of recognizer: UIGestureRecognizer) -> VNCCanvasGesture {
        if recognizer === tapRecognizer { return .tap }
        if recognizer === longPressRecognizer { return .longPress }
        if recognizer === dragRecognizer { return .drag }
        if recognizer === twoFingerTapRecognizer { return .twoFingerTap }
        if recognizer === twoFingerScrollRecognizer { return .twoFingerScroll }
        if recognizer === panGestureRecognizer { return .canvasPan }
        if let pinch = pinchGestureRecognizer, recognizer === pinch { return .canvasPinch }
        return .other
    }

    /// The canvas is the delegate of its own recognizers and, being the
    /// scroll view, of the scroll view's pan and pinch. UIKit asks about a
    /// pair in either order and one yes lets both run, so the answer comes
    /// from a table that does not know the order.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        VNCCanvasGesture.mayRunTogether(kind(of: gestureRecognizer), kind(of: other))
    }

    /// A two-finger scroll that has already reached the host.
    private var hostScrollActive: Bool {
        switch input.pointerMode {
        case .touch:
            twoFingerScrollRecognizer.state == .began || twoFingerScrollRecognizer.state == .changed
        case .trackpad:
            trackpadSurface.isScrolling
        }
    }

    /// How many fingers are down on the canvas: the trackpad surface counts
    /// its own touches, and in Touch mode the three-finger pan, which waits
    /// for that many, knows of every one of them.
    private var fingerCount: Int {
        trackpadModeActive ? trackpadSurface.fingerCount : panGestureRecognizer.numberOfTouches
    }

    /// What `VNCCanvasGesture.mayBegin` is asked with, now.
    private var beginMoment: VNCCanvasGesture.Moment {
        VNCCanvasGesture.Moment(controlEnabled: controlEnabled,
                                pointerMode: input.pointerMode,
                                hostScrolled: hostScrollActive,
                                fingerCount: fingerCount,
                                fingers: trackpadSurface.intent,
                                canvasZooming: isZooming,
                                zoomedIn: zoomScale > minimumZoomScale)
    }

    /// Two fingers scroll the host or zoom the canvas, and which it is is
    /// decided once, here, when the pinch asks to begin: a refusal fails the
    /// pinch for the rest of the touch sequence, and allowing it takes the
    /// touches from the pointer (`VNCCanvasGesture.mayBegin`).
    func pinchMayBegin() -> Bool {
        VNCCanvasGesture.canvasPinch.mayBegin(at: beginMoment) ?? true
    }

    /// Asked of the canvas as the delegate of its own recognizers and of the
    /// scroll view's pan and pinch. In Trackpad mode UIKit can ask the view
    /// the touches hit instead, the trackpad surface, which passes a pinch's
    /// question on to `pinchMayBegin`: one answer either way.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        kind(of: gestureRecognizer).mayBegin(at: beginMoment)
            ?? super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    // MARK: - Following the pointer

    /// Moves the content just far enough to bring the remote pointer back
    /// inside the visible part, when `VNCPointerFollow.follows` says this is
    /// a moment to do so. Not animated: it runs on every pointer move.
    private func followPointer(_ trigger: VNCPointerFollow.Trigger) {
        guard let position = cursor.position, framebufferSize.width > 0, contentSizeSet else { return }
        guard VNCPointerFollow.follows(trigger,
                                       zoomed: zoomScale > minimumZoomScale,
                                       controlEnabled: controlEnabled,
                                       touchMode: input.pointerMode == .touch,
                                       keyboardUp: input.keyboardUp,
                                       userMovingCanvas: isDragging || isZooming || isDecelerating,
                                       movedByTrackpad: cursor.movedByTrackpad) else { return }
        let anchor = VNCPointMapping.viewPoint(from: position, content: framebufferSize,
                                               container: imageView.bounds.size)
        // The scroll view's own coordinates are its content's, zoom applied.
        let point = imageView.convert(anchor, to: self)
        guard let next = VNCPointerFollow.offset(toShow: point, from: contentOffset, viewport: bounds.size,
                                                 content: contentSize) else { return }
        setContentOffset(next, animated: false)
    }

    // MARK: - Cursor overlay

    private func layoutCursor() {
        guard let position = cursor.position, framebufferSize.width > 0 else {
            cursorLayer.isHidden = true
            return
        }
        let container = imageView.bounds.size
        let scale = VNCPointMapping.fitScale(content: framebufferSize, in: container)
        let shape = cursor.shape ?? Self.defaultArrow
        guard let shape, scale > 0 else {
            cursorLayer.isHidden = true
            return
        }
        let anchor = VNCPointMapping.viewPoint(
            from: position, content: framebufferSize, container: container
        )
        // Server shapes are framebuffer pixels — scale them through the
        // fitted rect like any content. Our fallback arrow is a UI affordance
        // and draws at a FIXED view-point size: framebuffer-scaling it made
        // it ~3pt tall on a 1920px-wide desktop, imperceptible (review
        // finding — the field symptom that started all of this).
        let size: CGSize
        let hotspotOffset: CGPoint
        if cursor.shape != nil {
            size = CGSize(width: CGFloat(shape.width) * scale, height: CGFloat(shape.height) * scale)
            hotspotOffset = CGPoint(x: cursor.hotspot.x * scale, y: cursor.hotspot.y * scale)
        } else {
            // Fixed, deliberately compact — a subtle pointer, not a big
            // affordance (field feedback: the drawn cursor read too large).
            size = CGSize(width: 11, height: 17)
            hotspotOffset = .zero
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.contents = shape
        cursorLayer.frame = CGRect(
            x: anchor.x - hotspotOffset.x,
            y: anchor.y - hotspotOffset.y,
            width: size.width,
            height: size.height
        )
        cursorLayer.isHidden = false
        CATransaction.commit()
    }
}

/// Tells of the first touch of every touch sequence on the canvas, and then
/// fails: it never recognizes, so it never competes with a recognizer that
/// acts on the touch, and it holds no touch back from the views.
private final class VNCTouchBeganReporter: UIGestureRecognizer {
    var onTouch: (() -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?()
        state = .failed
    }
}

/// A view backed by a `CAMetalLayer`, into which the renderer blits each
/// frame. Core Animation scales it to the view's frame; the drawable is the
/// framebuffer's full pixel size.
final class VNCMetalLayerView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    // swiftlint:disable:next force_cast
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    func configure(device: MTLDevice?) {
        let layer = metalLayer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        // The drawable is a blit destination, not only a render target.
        layer.framebufferOnly = false
        // One is on the glass and two are on their way: an iPhone takes two
        // refreshes for a drawing. With two in all it shows 30 a second, and
        // `nextDrawable()` holds the main thread for a refresh each time.
        layer.maximumDrawableCount = 3
        layer.presentsWithTransaction = false
        // Until a session's first picture says otherwise (the renderer sets
        // it with each picture).
        layer.colorspace = VNCFramebufferRenderer.plainColourSpace
        // Linear, not trilinear: trilinear would need a mip chain of every
        // (large) frame.
        layer.minificationFilter = .linear
        layer.magnificationFilter = .linear
    }
}

/// `CADisplayLink` target that holds the canvas weakly (the link retains its
/// target, and the run loop the link). Invalidates the link if the canvas is
/// gone without having done it.
@MainActor
private final class VNCDisplayLinkProxy: NSObject {
    private weak var canvas: VNCCanvasScrollView?

    init(_ canvas: VNCCanvasScrollView) {
        self.canvas = canvas
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let canvas else {
            link.invalidate()
            return
        }
        canvas.presentFrame(at: link.timestamp, target: link.targetTimestamp)
    }
}
