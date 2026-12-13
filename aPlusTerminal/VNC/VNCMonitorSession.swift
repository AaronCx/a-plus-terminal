import CoreGraphics
import Foundation
import Observation
import RemoteCore

/// Session states for a VNC monitor, mirroring the SSH session model
/// (brief §4.2). `suspended` is the background-disconnect analog of the SSH
/// paused state; `failed` carries the human-readable reason.
enum VNCMonitorSessionState: Equatable {
    case idle
    case connecting
    case authenticating
    case connected
    case reconnecting
    case suspended
    case failed(String)
    case closed

    var isOpen: Bool {
        self != .closed
    }

    /// A connection (or attempt) that would be interrupted by suspension.
    /// Includes `.reconnecting`: the quiet retry or a Quality save has a new
    /// handshake in flight, which would otherwise finish in the background
    /// and be left open when iOS freezes the app.
    var isActiveConnection: Bool {
        self == .connecting || self == .authenticating || self == .connected
            || self == .reconnecting
    }
}

/// A pointer event the app can inject when the user enables Control mode.
/// This is the vocabulary of the Monitor's views (the canvas's gestures, the
/// laptop trackpad). The session turns each one into `RemoteDesktopBackend`
/// calls with `send(to:x:y:held:)`.
enum VNCPointerAction: Equatable {
    case move
    case leftDown
    case leftUp
    case rightClick
    /// One wheel step.
    case scroll(VNCScrollDirection)
}

/// Which way a wheel step turns, as the host's wheel buttons name it: `.up`
/// (X button 4) shows what is above, `.down` (5) what is below, `.left` (6)
/// what is to the left and `.right` (7) what is to the right.
enum VNCScrollDirection: Equatable {
    case up
    case down
    case left
    case right

    /// One step this way as `RemoteDesktopBackend.scroll` counts it: `dy`
    /// above zero shows what is below, `dx` above zero what is to the right.
    var wheelStep: (dx: Int, dy: Int) {
        switch self {
        case .up: (0, -1)
        case .down: (0, 1)
        case .left: (-1, 0)
        case .right: (1, 0)
        }
    }
}

extension VNCPointerAction {
    /// The backend calls for this action at (`x`, `y`), in framebuffer pixels
    /// the caller has clamped. `held` is the caller's record of the buttons
    /// that are down on the host: a move carries it, so a drag keeps its
    /// button, and a press or a release updates it. A right click is a press
    /// and a release in one. A scroll is one whole wheel step; the backend
    /// releases the wheel itself and keeps `held` down.
    @MainActor
    func send(to backend: any RemoteDesktopBackend, x: Int, y: Int, held: inout RemotePointerButtons) {
        switch self {
        case .move:
            backend.pointer(x: x, y: y, buttons: held)
        case .leftDown:
            held.insert(.left)
            backend.pointer(x: x, y: y, buttons: held)
        case .leftUp:
            held.remove(.left)
            backend.pointer(x: x, y: y, buttons: held)
        case .rightClick:
            backend.pointer(x: x, y: y, buttons: held.union(.right))
            backend.pointer(x: x, y: y, buttons: held)
        case .scroll(let direction):
            let step = direction.wheelStep
            backend.scroll(x: x, y: y, dx: step.dx, dy: step.dy)
        }
    }
}

/// Non-character keys the Control keyboard exposes.
enum VNCSpecialKey: Equatable {
    case `return`
    case escape
    case tab
    case delete

    /// The key as the backend is told it. "Delete" is the key above Return:
    /// BackSpace on the host.
    var keysym: RemoteKeysym {
        switch self {
        case .return: .return
        case .escape: .escape
        case .tab: .tab
        case .delete: .backspace
        }
    }
}

/// A backend's disconnect error → the session's human-readable failure and
/// its retry rule. The sentence is the backend's own (for RoyalVNC, the SDK's
/// LocalizedError description, brief §4.2).
enum VNCErrorMapper {
    static func isAuthenticationFailure(_ error: RemoteBackendError?) -> Bool {
        error?.category == .authentication
    }

    static func message(for error: RemoteBackendError?) -> String {
        guard let error else { return "Connection closed." }
        if error.category == .authentication {
            return "Authentication failed — check the username and password. \(error.message)"
        }
        return error.message
    }
}

/// One VNC monitor of a remote screen. Owns the connection (via
/// `RemoteDesktopBackend`), the renderer that draws its frames, the client-rendered
/// cursor state, and the state machine. Opens view-only: every input path
/// is gated on the per-session Control mode, which defaults off.
@MainActor
@Observable
final class VNCMonitorSession: Identifiable, Hashable {
    nonisolated let id = UUID()
    let startedAt = Date()
    /// When the current connection came up (each reconnect starts it again);
    /// nil while not connected.
    private(set) var connectedAt: Date?
    private(set) var server: Server
    private(set) var state: VNCMonitorSessionState = .idle {
        didSet {
            guard state != oldValue else { return }
            connectedAt = state == .connected ? Date() : nil
            onStateChange?()
            pipInvalidate?()
            // The cursor bridge lives exactly as long as the monitor is
            // connected — a dead monitor must not hold an SSH channel open.
            if state == .connected {
                cursorBridge?.start()
            } else {
                cursorBridge?.stop()
            }
        }
    }

    /// Optional SSH-backed source of the host's real pointer position
    /// (assigned by the manager when the server links an SSH server).
    @ObservationIgnored var cursorBridge: VNCCursorBridge? {
        didSet {
            oldValue?.stop()
            cursorBridge?.onSample = { [weak self] sample in
                self?.applyBridgeSample(sample)
            }
            if state == .connected {
                cursorBridge?.start()
            }
        }
    }
    /// The saved SSH server `cursorBridge` was built from, as it was then
    /// (set with the bridge by the manager), so a later save can tell whether
    /// a fresh session would get a different bridge.
    @ObservationIgnored var cursorBridgeSource: Server?
    /// Freshly injected input outranks bridge samples briefly — a pre-tap
    /// sample arriving late must not yank the overlay backwards.
    @ObservationIgnored private var inputPriorityUntil = Date.distantPast

    private func applyBridgeSample(_ sample: VNCCursorBridge.Sample) {
        guard state == .connected, framebufferSize.width > 0,
              Date() >= inputPriorityUntil else { return }
        cursorPosition = VNCCursorBridge.framebufferPoint(for: sample, framebuffer: framebufferSize)
    }
    /// Draws the remote screen: fed straight from the SDK's threads by every
    /// connection this session opens, presented by the Monitor's canvas with
    /// Metal. One for the session's whole life, so a reconnect keeps showing
    /// the last frame until the new connection has one.
    let framebufferRenderer: VNCFramebufferRenderer

    /// A downscaled snapshot of the remote screen, for the PiP pop-out only
    /// (the Monitor itself presents through `framebufferRenderer`). Refreshed
    /// by the renderer at most 5 times a second, and only while PiP wants
    /// frames (`pipInvalidate` is set); rendered on the spot when PiP binds,
    /// so the pop-out's first frame is the remote screen.
    private(set) var lastFrame: CGImage?
    private(set) var framebufferSize: CGSize = .zero

    #if MESHYY
    /// Beta-only frame statistics (Settings → Diagnostics → Monitor telemetry
    /// overlay). One collector for the session's whole life: every connection
    /// the session opens feeds it, and each new connection starts it from
    /// zero. It is not observed: the overlay polls it on its own clock.
    let frameTelemetry = VNCFrameTelemetry()
    #endif

    // MARK: Control mode (touch + keyboard input; off = classic view-only)

    /// Whether taps/keys are forwarded to the host. Per-session, defaults
    /// off — the monitor stays view-only until the user opts in.
    private(set) var controlEnabled = false
    /// Remote cursor shape from the server (nil until one arrives).
    private(set) var cursorShape: CGImage?
    private(set) var cursorHotspot: CGPoint = .zero
    /// Best-known remote cursor position (framebuffer pixels): last
    /// injected position, or server-reported when the host sends PointerPos.
    /// Nil until either source produces one (overlay hidden).
    private(set) var cursorPosition: CGPoint?
    /// Whether this connection's host has the left button down: a drag (the
    /// canvas's or the trackpad's) is under way.
    @ObservationIgnored private var leftButtonHeld = false

    func setControlEnabled(_ enabled: Bool) {
        if !enabled && leftButtonHeld {
            // Off in the middle of a drag: the drag's own release would be
            // dropped by the gate below, leaving the host's button down for
            // every later move. Release it now, where the pointer is.
            sendPointer(.leftUp, at: cursorPosition ?? .zero)
            leftButtonHeld = false
        }
        controlEnabled = enabled
    }

    /// Clamp + forward a pointer action; remembers the position so the
    /// cursor overlay tracks the finger.
    func sendPointer(_ action: VNCPointerAction, at point: CGPoint) {
        guard controlEnabled, state == .connected, let connection,
              framebufferSize.width > 0 else { return }
        let clamped = CGPoint(
            x: min(max(point.x, 0), framebufferSize.width - 1),
            y: min(max(point.y, 0), framebufferSize.height - 1)
        )
        cursorPosition = clamped
        inputPriorityUntil = Date().addingTimeInterval(0.5)
        // The backend is told the whole button state with every event. Only
        // the left button is ever held: a right click is a press and a
        // release in one, and the backend releases the wheel itself.
        var held: RemotePointerButtons = leftButtonHeld ? [.left] : []
        action.send(to: connection, x: Int(clamped.x), y: Int(clamped.y), held: &held)
        leftButtonHeld = held.contains(.left)
    }

    /// A full tap: move there, press, release.
    func sendTap(at point: CGPoint) {
        sendPointer(.move, at: point)
        sendPointer(.leftDown, at: point)
        sendPointer(.leftUp, at: point)
    }

    func sendText(_ text: String) {
        guard controlEnabled, state == .connected, !text.isEmpty, let connection else { return }
        VNCComposeText.typeText(text, on: connection)
    }

    func sendSpecialKey(_ key: VNCSpecialKey) {
        guard controlEnabled, state == .connected, let connection else { return }
        VNCComposeText.pressKey(key, on: connection)
    }

    /// Single pop-out slot, mirroring `TerminalSession.pipInvalidate`. Set =
    /// PiP is bound and reads `lastFrame` (with auto pop-out on, from the
    /// moment the Monitor appears; a manual pop-out reads it synchronously
    /// right after binding), so it switches the renderer's snapshots on.
    @ObservationIgnored var pipInvalidate: (() -> Void)? {
        didSet {
            let wanted = pipInvalidate != nil
            framebufferRenderer.setSnapshotsWanted(wanted)
            if wanted, oldValue == nil, let image = framebufferRenderer.snapshotNow() {
                lastFrame = image
            }
        }
    }
    @ObservationIgnored var onStateChange: (() -> Void)?

    private let passwords: PasswordStore
    private let makeConnection: (Server) -> any RemoteDesktopBackend
    private var connection: (any RemoteDesktopBackend)?
    /// One automatic reconnect per unexpected drop (mirrors the SSH retry
    /// spirit without a full backoff loop); further failures surface.
    private var reconnectAttempted = false
    private var suspending = false

    nonisolated static func == (lhs: VNCMonitorSession, rhs: VNCMonitorSession) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    init(
        server: Server,
        passwords: PasswordStore,
        makeConnection: @escaping (Server) -> any RemoteDesktopBackend,
        framebufferRenderer: VNCFramebufferRenderer = VNCFramebufferRenderer()
    ) {
        self.server = server
        self.passwords = passwords
        self.makeConnection = makeConnection
        self.framebufferRenderer = framebufferRenderer
        framebufferRenderer.onSnapshot = { [weak self] image, _ in
            guard let self else { return }
            self.lastFrame = image
            self.pipInvalidate?()
        }
        #if MESHYY
        framebufferRenderer.frameTelemetry = frameTelemetry
        #endif
    }

    func connect() {
        guard state == .idle || state == .suspended || isFailed else { return }
        suspending = false
        // A fresh user-initiated connect earns a fresh quiet-retry budget,
        // same as retry().
        reconnectAttempted = false
        openConnection(as: .connecting)
    }

    /// User-initiated retry from a failure card.
    func retry() {
        guard isFailed || state == .suspended else { return }
        reconnectAttempted = false
        openConnection(as: .connecting)
    }

    /// The saved monitor was edited in a way that only takes effect at the
    /// handshake (its Quality): take the saved entry as this session's, and if
    /// a connection is up or on its way, close it and open a new one with it.
    /// The session itself stays (its renderer, pop-out and Control mode; the
    /// manager swaps the cursor bridge if the entry changed which SSH server
    /// drives it), so an open Monitor shows "Reconnecting…" and comes back
    /// with the new settings. A suspended or failed monitor only takes the
    /// entry: its Reconnect or Retry connects with it.
    func reconnect(applying server: Server) {
        guard server.id == self.server.id, state != .closed else { return }
        self.server = server
        switch state {
        case .connecting, .authenticating, .connected, .reconnecting:
            // A deliberate reconnect earns a fresh quiet-retry budget, as
            // connect() and retry() do.
            reconnectAttempted = false
            openConnection(as: .reconnecting)
        case .idle, .suspended, .failed, .closed:
            break
        }
    }

    /// Backgrounded without a pop-out keeping the process alive: tear the
    /// socket down cleanly. The user reconnects on return (no auto path,
    /// matching the SSH contract).
    func suspend() {
        // The same set the manager's background path checks for.
        guard state.isActiveConnection else { return }
        suspending = true
        connection?.disconnect()
        state = .suspended
    }

    func close() {
        state = .closed
        cursorBridge?.stop()
        cursorBridge = nil
        cursorBridgeSource = nil
        connection?.delegate = nil
        connection?.disconnect()
        connection = nil
        // Terminal: the textures go now, even if something (SwiftUI's last
        // full-screen cover item) keeps this object a while longer.
        framebufferRenderer.releaseResources()
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private func openConnection(as newState: VNCMonitorSessionState) {
        connection?.delegate = nil
        connection?.disconnect()
        let fresh = makeConnection(server)
        // Before connect(): that is when the adapter makes itself the
        // renderer's source and installs the SDK's per-message handler.
        fresh.frameSink = framebufferRenderer
        #if MESHYY
        // Handed over before connect(): that is when the adapter installs the
        // SDK hook, which cannot be changed once the connection is running.
        frameTelemetry.reset()
        // The preset this connection was built with, so a perf log says
        // which one ran.
        frameTelemetry.recordQuality(server.effectiveVNCQuality)
        fresh.statsSink = frameTelemetry
        #endif
        connection = fresh
        // A new connection starts with no buttons down on the host.
        leftButtonHeld = false
        fresh.delegate = self
        state = newState
        fresh.connect()
    }

    /// Resolve the stored credential for the backend's request. An account
    /// login (ARD) wants username + password; classic VNC wants password only
    /// (the server uses just the first 8 characters — surfaced in the connect
    /// form's helper text). A request we have no credential for completes nil
    /// and the resulting auth failure surfaces normally.
    private func credential(for request: RemoteCredentialRequest) -> RemoteCredential? {
        let password = server.passwordRef.flatMap { passwords.password(for: $0) } ?? ""
        switch request.form {
        case .usernameAndPassword:
            guard !server.username.isEmpty, !password.isEmpty else { return nil }
            return .usernamePassword(username: server.username, password: password)
        case .password:
            guard !password.isEmpty else { return nil }
            return .password(password)
        }
    }
}

extension VNCMonitorSession: RemoteDesktopBackendDelegate {
    func backend(_ backend: any RemoteDesktopBackend, didChangeState wireState: RemoteConnectionState) {
        guard backend === self.connection else { return }
        switch wireState {
        case .connecting:
            if state != .authenticating && state != .reconnecting {
                state = .connecting
            }
        case .connected:
            reconnectAttempted = false
            state = .connected
        case .disconnecting:
            break
        case .disconnected(let error):
            handleDisconnect(error)
        }
    }

    func backend(
        _ backend: any RemoteDesktopBackend,
        didRequest request: RemoteCredentialRequest,
        completion: @escaping @MainActor (RemoteCredential?) -> Void
    ) {
        guard backend === self.connection else {
            completion(nil)
            return
        }
        if state == .connecting {
            state = .authenticating
        }
        completion(credential(for: request))
    }

    func backend(_ backend: any RemoteDesktopBackend, didChangeFramebufferSize size: CGSize) {
        guard backend === self.connection else { return }
        framebufferSize = size
    }

    func backend(_ backend: any RemoteDesktopBackend, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint) {
        guard backend === self.connection else { return }
        cursorShape = shape
        cursorHotspot = hotspot
    }

    func backend(_ backend: any RemoteDesktopBackend, didMovePointerTo position: CGPoint) {
        guard backend === self.connection else { return }
        cursorPosition = position
    }

    private func handleDisconnect(_ error: RemoteBackendError?) {
        if state == .closed { return }
        if suspending {
            suspending = false
            state = .suspended
            return
        }
        if let error {
            if VNCErrorMapper.isAuthenticationFailure(error) {
                state = .failed(VNCErrorMapper.message(for: error))
            } else if state == .connected && !reconnectAttempted {
                // One quiet retry for a transport blip on an established
                // monitor; a second failure lands on the failure card.
                reconnectAttempted = true
                openConnection(as: .reconnecting)
            } else {
                state = .failed(VNCErrorMapper.message(for: error))
            }
        } else if state == .connected {
            state = .failed("The host closed the connection.")
        } else {
            state = .failed(VNCErrorMapper.message(for: error))
        }
    }
}
