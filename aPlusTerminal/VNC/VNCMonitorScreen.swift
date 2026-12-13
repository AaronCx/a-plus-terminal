import Metal
import QuartzCore
import SwiftUI
import UIKit

/// Full-screen monitor of a remote screen: a pinch-zoom/pan canvas that runs
/// edge to edge, state overlays and a floating pill (the way out, the Control
/// switch, Quality, the pop-out) — plus opt-in Control mode (tap = click,
/// drag = drag, long-press = right-click, keyboard sheet) with a
/// client-rendered cursor. Presented as a full-screen cover so the terminal
/// tab's NavigationStack (and its delicate tab-bar ownership) stays
/// untouched. It has no navigation bar of its own: the pill is the only way
/// out, so it is always there.
/// On an iPhone Duo in the laptop pose the remote screen sits above the fold
/// and a trackpad (or, view-only, the connection info) below it.
struct VNCMonitorScreen: View {
    @Environment(VNCMonitorManager.self) private var vncManager
    @Environment(PiPCoordinator.self) private var pip
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let session: VNCMonitorSession

    @State private var showKeyboard = false
    /// Whether the pill has faded to its resting state (the pill reports it).
    @State private var pillResting = false
    /// iPhone Duo laptop mode: the fold, read as the terminal reads it
    /// (`DuoLaptopProbes`); see `laptopLayout`.
    @State private var fold = DuoFold.flat

    /// iPhone Duo laptop mode: the remote screen above the fold, the deck
    /// (trackpad or connection info) below it. nil is the normal layout, for
    /// every other pose, every other phone and the setting off.
    ///
    /// Only values change with it, never the view tree around the canvas:
    /// a fold keeps the same canvas (and its display link), connection,
    /// Control mode and keyboard sheet, and only resizes the canvas.
    private var laptopLayout: VNCMonitorLaptopLayout? {
        VNCMonitorLaptopLayout(fold: fold, enabled: settings.laptopLayoutWhenHalfFolded)
    }

    var body: some View {
        let laptop = laptopLayout
        ZStack {
            Color.black.ignoresSafeArea()

            // Edge to edge: under the Dynamic Island and the home indicator,
            // and above the keyboard. In laptop mode it ends at the fold: the
            // deck below is the screen's bottom inset.
            VNCFramebufferCanvas(session: session, laptopLayout: laptop != nil)
                .ignoresSafeArea(.container, edges: laptop == nil ? .all : [])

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

            // The pill's room is what is left of the screen for content: the
            // safe area, less the keyboard, and in laptop mode only what is
            // above the fold. So it is never under the Dynamic Island, on
            // the home indicator or on the band.
            GeometryReader { proxy in
                VNCMonitorPill(
                    session: session,
                    area: CGRect(origin: .zero, size: proxy.size),
                    keyboardUp: showKeyboard,
                    resting: $pillResting,
                    onKeyboard: { showKeyboard = true },
                    onLeave: { dismiss() }
                )
            }

            #if DEBUG
            if TestSeed.recordsMonitorInput {
                MonitorInputProbe(pillResting: pillResting)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            #endif
        }
        // Laptop mode only: the band and the deck, from the fold's top
        // edge to the bottom of the window (`DuoLaptopProbes` lets the
        // screen run there). The canvas, the status cards, the telemetry
        // overlay and the pill above all end at the fold.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let laptop {
                VNCMonitorLaptopDeck(session: session, layout: laptop) {
                    showKeyboard = true
                }
            }
        }
        // The keyboard comes up only in the keyboard sheet, so the
        // keyboard's top edge is not needed here.
        .modifier(DuoLaptopProbes(fold: $fold, keyboardTop: .constant(nil), laptop: laptop != nil))
        .sheet(isPresented: $showKeyboard) {
            VNCKeyboardSheet(session: session)
                .presentationDetents([.height(280)])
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
        .onAppear { pip.vncScreenAppeared(session) }
        .onDisappear {
            // "Back to Sessions" leaves the session connected: nothing may
            // stay down on its host while nobody is looking at it.
            session.releaseAllInput()
            pip.vncScreenDisappeared(session)
        }
    }

    private func closeSession() {
        vncManager.close(session)
        dismiss()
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

/// Text entry forwarded to the host — the way past a locked Mac's password
/// field from the phone. Secure by default (passwords are the primary use).
private struct VNCKeyboardSheet: View {
    let session: VNCMonitorSession

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var secure = true
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Text("Type on \(session.server.name)")
                .font(.headline)
            HStack {
                Group {
                    if secure {
                        SecureField("Text to send", text: $text)
                    } else {
                        TextField("Text to send", text: $text)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { sendWithReturn() }
                Button {
                    secure.toggle()
                    // Swapping SecureField/TextField drops first-responder;
                    // re-focus so typing continues uninterrupted.
                    focused = true
                } label: {
                    Image(systemName: secure ? "eye.slash" : "eye")
                }
                .accessibilityLabel(secure ? "Show text" : "Hide text")
            }
            HStack(spacing: 10) {
                Button("Send") { send(appendReturn: false) }
                    .buttonStyle(.bordered)
                    .disabled(text.isEmpty)
                Button("Send + Return") { sendWithReturn() }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty)
            }
            HStack(spacing: 10) {
                Button("Esc") { session.sendSpecialKey(.escape) }
                Button("Tab") { session.sendSpecialKey(.tab) }
                Button("Delete") { session.sendSpecialKey(.delete) }
                Button("Return") { session.sendSpecialKey(.return) }
            }
            .buttonStyle(.bordered)
            .font(.callout)
        }
        .padding(20)
        .onAppear { focused = true }
    }

    private func sendWithReturn() {
        send(appendReturn: true)
    }

    private func send(appendReturn: Bool) {
        guard !text.isEmpty else { return }
        session.sendText(text)
        if appendReturn {
            session.sendSpecialKey(.return)
        }
        text = ""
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
