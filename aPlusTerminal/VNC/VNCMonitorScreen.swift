import Metal
import QuartzCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Full-screen monitor of a remote screen: a pinch-zoom/pan canvas that runs
/// edge to edge, state overlays and a floating pill (the way out, the
/// keyboard, the Control switch, Quality, the pop-out) — plus opt-in Control
/// mode (tap = click, drag = drag, long-press = right-click, a live keyboard
/// with a key bar) with a client-rendered cursor. Presented as a full-screen
/// cover so the terminal tab's NavigationStack (and its delicate tab-bar
/// ownership) stays untouched. It has no navigation bar of its own: the pill
/// is the only way out, so it is always there.
/// On an iPhone Duo in the laptop pose the remote screen sits above the fold
/// and a trackpad (or, view-only, the connection info) below it.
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
    /// Text the keyboard refused as too long; the notice goes after three
    /// seconds.
    @State private var tooLongNotice = false
    /// Whether the pill has faded to its resting state (the pill reports it).
    @State private var pillResting = false
    /// iPhone Duo laptop mode: the fold, read as the terminal reads it
    /// (`DuoLaptopProbes`); see `laptopLayout`.
    @State private var fold = DuoFold.flat
    /// The software keyboard's top edge while it is up (`DuoLaptopProbes`).
    /// For laptop mode's strip only: the Standard layout asks the key bar
    /// where it is (`keyboardCover`).
    @State private var keyboardTop: CGFloat?

    /// iPhone Duo laptop mode: the remote screen above the fold, the deck
    /// (trackpad or connection info) below it. nil is the normal layout, for
    /// every other pose, every other phone and the setting off.
    ///
    /// Only values change with it, never the view tree around the canvas:
    /// a fold keeps the same canvas (and its display link), connection,
    /// Control mode, key views and keyboard, and only resizes the canvas.
    private var laptopLayout: VNCMonitorLaptopLayout? {
        VNCMonitorLaptopLayout(fold: fold, enabled: settings.laptopLayoutWhenHalfFolded)
    }

    /// Which key view should be first responder now.
    private var focusTarget: MonitorKeyFocus {
        MonitorKeyFocus.target(
            // While reconnecting the keyboard stays up, so a short drop does
            // not take it down and raise it again; the session drops keys
            // meanwhile.
            connectedOrReconnecting: session.state == .connected || session.state == .reconnecting,
            controlEnabled: session.controlEnabled,
            keyboardWanted: focus.keyboardWanted,
            sceneActive: scenePhase == .active,
            sheetPresented: showDictation
        )
    }

    /// First responder is moved here, by explicit calls at the moments that
    /// can change the answer, and never from a view update.
    private func applyFocus() {
        focus.apply(focusTarget)
    }

    private var keyHandlers: RemoteKeyCaptureView.Handlers {
        let session = session
        return RemoteKeyCaptureView.Handlers(
            keyDown: { session.keyDown($0) },
            keyUp: { session.keyUp($0) },
            shortcut: { session.perform($0) },
            text: { typeOnHost($0) },
            backspace: { session.tapKey(.named(.backspace)) },
            // Whatever is down is let go with the keys' focus: a modifier
            // that stayed locked with no bar on screen to unlock it would be
            // a trap.
            resigned: { session.releaseAllInput() }
        )
    }

    /// Text from the system keyboard or from dictation. Text longer than
    /// the keyboard types at all is refused whole, and the user is told.
    private func typeOnHost(_ text: String) {
        if !session.typeText(text) {
            tooLongNotice = true
        }
    }

    var body: some View {
        let laptop = laptopLayout
        ZStack {
            Color.black.ignoresSafeArea()

            // Edge to edge: under the Dynamic Island and the home indicator,
            // and above the keyboard and its key bar. In laptop mode it ends
            // at the fold: the deck below is the screen's bottom inset.
            GeometryReader { proxy in
                VNCFramebufferCanvas(session: session, laptopLayout: laptop != nil, onTouch: applyFocus)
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
                    if tooLongNotice {
                        Text("Too long to type (10,000 characters at most).")
                            .font(.footnote)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 12)
                            .transition(.opacity)
                            .task {
                                try? await Task.sleep(for: .seconds(3))
                                tooLongNotice = false
                            }
                    }
                }
                .frame(width: room.width, height: room.height)
                VNCMonitorPill(
                    session: session,
                    area: CGRect(origin: .zero, size: room),
                    keyboardUp: focus.current == .systemKeyboard,
                    resting: $pillResting,
                    onKeyboard: { focus.keyboardWanted.toggle() },
                    onLeave: { leave() }
                )
            }

            #if DEBUG
            if TestSeed.recordsMonitorInput {
                MonitorInputProbe(pillResting: pillResting, focus: focus.current)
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
        // Laptop mode only: the band and the deck, from the fold's top
        // edge to the bottom of the window (`DuoLaptopProbes` lets the
        // screen run there). The canvas, the status cards, the telemetry
        // overlay and the pill above all end at the fold.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let laptop {
                VStack(spacing: 0) {
                    // Whatever part of the keyboard reaches above the band
                    // (its key bar, if the system puts it there): a clear
                    // strip it comes up over, so it never sits on the remote
                    // picture.
                    Color.clear
                        .frame(height: keyboardStrip(above: laptop))
                    VNCMonitorLaptopDeck(session: session, layout: laptop) {
                        focus.keyboardWanted.toggle()
                    }
                }
            }
        }
        .modifier(DuoLaptopProbes(fold: $fold, keyboardTop: $keyboardTop, laptop: laptop != nil))
        .sheet(isPresented: $showDictation, onDismiss: applyFocus) {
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
        // user out of the app.
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .bottom)
        .animation(.easeOut(duration: 0.2), value: tooLongNotice)
        // Who has the keys follows these five, and nothing else.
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
            // is let go. Text that is being typed, locked modifiers and the
            // keyboard itself stay.
            session.releaseTouchInput()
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

    /// Laptop mode: how much of the keyboard reaches above the fold's band.
    /// Zero when the keyboard is down, or starts at or below the band. Never
    /// more than the key bar is tall: UIKit sends scaled keyboard frames in
    /// the middle of a rotation, and one of those must not swallow the canvas.
    private func keyboardStrip(above laptop: VNCMonitorLaptopLayout) -> CGFloat {
        let overlap = keyboardTop.map { max(0, laptop.split.band.minY - $0) } ?? 0
        return min(overlap, RemoteBarLayout(width: laptop.split.band.width).height)
    }

    /// The bar's Dictate key. The keyboard is let go first, by `apply`, so
    /// that it comes back when the sheet is gone.
    private func dictate() {
        focus.apply(.none)
        showDictation = true
    }

    /// Leaves the Monitor; the session stays as it is. The keys' focus goes
    /// first: a first responder must not outlive its screen.
    private func leave() {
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

/// Failure/paused card matching the terminal screen's card treatment.
private struct VNCStateCard: View {
    let systemImage: String
    let title: String
    let message: String
    let primaryLabel: String
    var onPrimary: () -> Void
    var onClose: () -> Void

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
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(24)
    }
}

/// UIScrollView-hosted canvas showing the remote screen, with the
/// client-rendered cursor overlay and (in Control mode) tap/drag/long-press
/// forwarding. View-only unless the session's Control mode is enabled.
///
/// Frames do not come through SwiftUI: the canvas registers with the
/// session's renderer here and presents from its own display link.
/// `updateUIView` only carries the framebuffer size, the cursor and Control
/// mode.
struct VNCFramebufferCanvas: UIViewRepresentable {
    let session: VNCMonitorSession
    /// iPhone Duo laptop mode: the canvas ends at the fold.
    var laptopLayout = false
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
        view.attach(renderer: session.framebufferRenderer)
        return view
    }

    func updateUIView(_ view: VNCCanvasScrollView, context: Context) {
        view.onTouch = onTouch
        view.laptopLayout = laptopLayout
        view.display(
            size: session.framebufferSize,
            cursor: VNCCanvasScrollView.CursorState(
                shape: session.cursorShape,
                hotspot: session.cursorHotspot,
                position: session.cursorPosition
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
    }

    /// Pointer events mapped to framebuffer pixels (Control mode only).
    var onPointer: ((VNCPointerAction, CGPoint) -> Void)?
    var onTap: ((CGPoint) -> Void)?
    /// A touch began on the canvas, in any mode. The screen makes sure the
    /// keys' focus is where it should be: a cheap net under everything that
    /// can move first responder without telling it.
    var onTouch: (() -> Void)?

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
    /// iPhone Duo laptop mode (the canvas ends at the fold). Folding into or
    /// out of it while zoomed refits the whole remote screen; any other size
    /// change (a rotation) keeps today's behaviour.
    var laptopLayout = false {
        didSet {
            if laptopLayout != oldValue { setNeedsLayout() }
        }
    }
    /// `laptopLayout` when the content was last fitted.
    private var fittedForLaptopLayout = false
    private var controlEnabled = false
    /// True between our leftDown and leftUp — the release must fire exactly
    /// once even across off-content exits and gesture cancellation.
    private var dragButtonHeld = false

    private var renderer: VNCFramebufferRenderer?
    private var displayLink: CADisplayLink?
    private var isInBackground = false
    /// Last tick that had (or was waiting for) a frame; the link pauses
    /// after `idleInterval` without one, and the renderer wakes it.
    private var lastActiveTick: CFTimeInterval = 0
    private static let idleInterval: CFTimeInterval = 0.5

    private let touchReporter = VNCTouchBeganReporter()
    private lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))
    private lazy var longPressRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress))
    private lazy var dragRecognizer: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDrag))
        pan.maximumNumberOfTouches = 1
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

        tapRecognizer.delegate = self
        longPressRecognizer.delegate = self
        dragRecognizer.delegate = self
        imageView.addGestureRecognizer(tapRecognizer)
        imageView.addGestureRecognizer(longPressRecognizer)
        imageView.addGestureRecognizer(dragRecognizer)
        imageView.isUserInteractionEnabled = true
        setControlRecognizers(enabled: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if contentSizeSet, bounds.size != fittedSize, laptopLayout != fittedForLaptopLayout,
           zoomScale != minimumZoomScale {
            // An iPhone Duo folding into or out of laptop mode while zoomed:
            // start again from the whole remote screen, fitted to the new
            // size, rather than keep a zoomed image laid out for the old one.
            // The flag and the new size can arrive in either order; the
            // flag's setter asks for this layout pass again.
            setZoomScale(minimumZoomScale, animated: false)
            contentOffset = .zero
        }
        if !contentSizeSet || zoomScale == minimumZoomScale {
            imageView.frame = bounds
            contentSize = bounds.size
            contentSizeSet = true
            fittedSize = bounds.size
            fittedForLaptopLayout = laptopLayout
        }
        layoutMetalView()
        // Rotation/size changes arrive without a new frame — the overlay
        // must re-map or it drifts (review finding).
        layoutCursor()
    }

    /// In `imageView`'s own (unzoomed) coordinates, like the cursor layer,
    /// so the zoom transform scales both together.
    private func layoutMetalView() {
        let fitted = VNCPointMapping.fittedRect(content: presentedContentSize, in: imageView.bounds.size)
        if metalView.frame != fitted { metalView.frame = fitted }
    }

    func display(size: CGSize, cursor: CursorState, controlEnabled: Bool) {
        framebufferSize = size
        self.cursor = cursor
        if self.controlEnabled != controlEnabled {
            self.controlEnabled = controlEnabled
            setControlRecognizers(enabled: controlEnabled)
        }
        layoutCursor()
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
    /// not per frame). Built nonisolated: the renderer calls it on the SDK's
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

    /// One display-link tick (`timestamp`: the link's, in media time).
    func presentFrame(at timestamp: CFTimeInterval) {
        guard let renderer else { return }
        switch renderer.present(in: metalView.metalLayer) {
        case .presented(let size):
            lastActiveTick = timestamp
            if metalView.isHidden || imageView.layer.contents != nil {
                imageView.layer.contents = nil
                metalView.isHidden = false
            }
            if size != presentedContentSize {
                presentedContentSize = size
                layoutMetalView()
            }
        case .image(let image):
            lastActiveTick = timestamp
            metalView.isHidden = true
            imageView.layer.contents = image
        case .busy:
            lastActiveTick = timestamp
        case .nothingNew:
            // Nothing for a while (a still remote screen): stop ticking until
            // the renderer has a frame again.
            if timestamp - lastActiveTick > Self.idleInterval, renderer.consumerWillIdle() {
                displayLink?.isPaused = true
            }
        }
    }

    // MARK: - Control gestures

    /// In Control mode a single finger belongs to the host (tap/drag); the
    /// canvas itself pans with two fingers. View-only restores one-finger
    /// panning.
    private func setControlRecognizers(enabled: Bool) {
        tapRecognizer.isEnabled = enabled
        longPressRecognizer.isEnabled = enabled
        dragRecognizer.isEnabled = enabled
        panGestureRecognizer.minimumNumberOfTouches = enabled ? 2 : 1
    }

    private func framebufferPoint(for gesture: UIGestureRecognizer) -> CGPoint? {
        VNCPointMapping.framebufferPoint(
            from: gesture.location(in: imageView),
            content: framebufferSize,
            container: imageView.bounds.size
        )
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let point = framebufferPoint(for: gesture) else { return }
        onTap?(point)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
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
            dragRecognizer.isEnabled = controlEnabled
        default:
            break
        }
    }

    @objc private func handleDrag(_ gesture: UIPanGestureRecognizer) {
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Tap + long-press can coexist; the one-finger drag must not fight
        // the two-finger scroll pan.
        !(gestureRecognizer === dragRecognizer && other === panGestureRecognizer)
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
        layer.maximumDrawableCount = 2
        layer.presentsWithTransaction = false
        // The framebuffer is untagged DeviceRGB, which iOS treats as sRGB
        // (as the old CGImage layer contents were): colour-match it.
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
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
        canvas.presentFrame(at: link.timestamp)
    }
}
