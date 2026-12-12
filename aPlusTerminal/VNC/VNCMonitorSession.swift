import CoreGraphics
import Foundation
import Observation
import RoyalVNCKit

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

/// Transport-level state reported by a VNC connection implementation.
enum VNCWireState {
    case connecting
    case connected
    case disconnecting
    case disconnected(Error?)
}

/// Credential the session supplies back to the wire on an auth request.
enum VNCSuppliedCredential: Equatable {
    case password(String)
    case usernamePassword(username: String, password: String)
}

/// A pointer event the app can inject when the user enables Control mode.
enum VNCPointerAction: Equatable {
    case move
    case leftDown
    case leftUp
    case rightClick
    /// One wheel step. The session follows it with a `.move` to the same
    /// point, which is what releases the wheel button on the host (see
    /// `VNCMonitorSession.sendPointer`).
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
}

/// Seam between the session state machine and RoyalVNCKit, so the state
/// machine is unit-testable against a mock (brief §4.7). All calls and
/// delegate events are main-actor.
@MainActor
protocol VNCConnecting: AnyObject {
    var delegate: VNCConnectingDelegate? { get set }
    func connect()
    func disconnect()
    /// Coordinates are framebuffer pixels, pre-clamped by the session.
    func sendPointer(_ action: VNCPointerAction, x: UInt16, y: UInt16)
    /// Types text on the host (character key events).
    func sendText(_ text: String)
    /// A special (non-character) key press.
    func sendSpecialKey(_ key: VNCSpecialKey)
}

/// Non-character keys the Control keyboard exposes.
enum VNCSpecialKey: Equatable {
    case `return`
    case escape
    case tab
    case delete
}

@MainActor
protocol VNCConnectingDelegate: AnyObject {
    func vncConnection(_ connection: VNCConnecting, didChangeState state: VNCWireState)
    func vncConnection(
        _ connection: VNCConnecting,
        credentialFor authenticationType: VNCAuthenticationType,
        completion: @escaping (VNCSuppliedCredential?) -> Void
    )
    /// A new framebuffer (at the handshake or on a resize), in pixels. The
    /// pixels themselves go to the session's renderer, never through here.
    func vncConnection(_ connection: VNCConnecting, didChangeFramebufferSize size: CGSize)
    /// The server sent a new cursor shape (nil = the empty cursor).
    func vncConnection(_ connection: VNCConnecting, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint)
    /// The server reported the remote pointer's position (PointerPos —
    /// framebuffer pixels). Only some servers send it.
    func vncConnection(_ connection: VNCConnecting, didMovePointerTo position: CGPoint)
}

/// RoyalVNCKit errors → human-readable session errors, using the SDK's
/// LocalizedError descriptions (brief §4.2).
enum VNCErrorMapper {
    static func isAuthenticationFailure(_ error: Error?) -> Bool {
        (error as? VNCError)?.isAuthenticationError ?? false
    }

    static func message(for error: Error?) -> String {
        guard let error else { return "Connection closed." }
        if let vncError = error as? VNCError {
            if vncError.isAuthenticationError {
                return "Authentication failed — check the username and password. \(vncError.localizedDescription)"
            }
            return vncError.localizedDescription
        }
        return error.localizedDescription
    }
}

/// One VNC monitor of a remote screen. Owns the connection (via the
/// `VNCConnecting` seam), the renderer that draws its frames, the client-rendered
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
        let x = UInt16(clamped.x), y = UInt16(clamped.y)
        connection.sendPointer(action, x: x, y: y)
        if action == .leftDown { leftButtonHeld = true }
        if action == .leftUp { leftButtonHeld = false }
        if case .scroll = action {
            // RoyalVNC's mouseWheel sends the wheel button pressed and clears
            // it only in its own state: the release goes out with the next
            // pointer event, whenever that is. A move to the same point is
            // that event, now. It carries the buttons still held, so a drag
            // in progress keeps its left button.
            connection.sendPointer(.move, x: x, y: y)
        }
    }

    /// A full tap: move there, press, release.
    func sendTap(at point: CGPoint) {
        sendPointer(.move, at: point)
        sendPointer(.leftDown, at: point)
        sendPointer(.leftUp, at: point)
    }

    func sendText(_ text: String) {
        guard controlEnabled, state == .connected, !text.isEmpty else { return }
        connection?.sendText(text)
    }

    func sendSpecialKey(_ key: VNCSpecialKey) {
        guard controlEnabled, state == .connected else { return }
        connection?.sendSpecialKey(key)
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
    private let makeConnection: (Server) -> VNCConnecting
    private var connection: VNCConnecting?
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
        makeConnection: @escaping (Server) -> VNCConnecting,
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
        (fresh as? VNCFramebufferRendererFeeding)?.framebufferRenderer = framebufferRenderer
        #if MESHYY
        // Handed over before connect(): that is when the adapter installs the
        // SDK hook, which cannot be changed once the connection is running.
        frameTelemetry.reset()
        // The preset this connection was built with, so a perf log says
        // which one ran.
        frameTelemetry.recordQuality(server.effectiveVNCQuality)
        (fresh as? VNCFrameTelemetryFeeding)?.frameTelemetry = frameTelemetry
        #endif
        connection = fresh
        // A new connection starts with no buttons down on the host.
        leftButtonHeld = false
        fresh.delegate = self
        state = newState
        fresh.connect()
    }

    /// Resolve the stored credential for the wire's auth request. ARD wants
    /// username + password; classic VNC wants password only (the server uses
    /// just the first 8 characters — surfaced in the connect form's helper
    /// text). A request we have no credential for completes nil and the
    /// resulting auth failure surfaces normally.
    private func credential(for authenticationType: VNCAuthenticationType) -> VNCSuppliedCredential? {
        let password = server.passwordRef.flatMap { passwords.password(for: $0) } ?? ""
        switch authenticationType {
        case .appleRemoteDesktop, .ultraVNCMSLogonII:
            guard !server.username.isEmpty, !password.isEmpty else { return nil }
            return .usernamePassword(username: server.username, password: password)
        case .vnc:
            guard !password.isEmpty else { return nil }
            return .password(password)
        @unknown default:
            return nil
        }
    }
}

extension VNCMonitorSession: VNCConnectingDelegate {
    func vncConnection(_ connection: VNCConnecting, didChangeState wireState: VNCWireState) {
        guard connection === self.connection else { return }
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

    func vncConnection(
        _ connection: VNCConnecting,
        credentialFor authenticationType: VNCAuthenticationType,
        completion: @escaping (VNCSuppliedCredential?) -> Void
    ) {
        guard connection === self.connection else {
            completion(nil)
            return
        }
        if state == .connecting {
            state = .authenticating
        }
        completion(credential(for: authenticationType))
    }

    func vncConnection(_ connection: VNCConnecting, didChangeFramebufferSize size: CGSize) {
        guard connection === self.connection else { return }
        framebufferSize = size
    }

    func vncConnection(_ connection: VNCConnecting, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint) {
        guard connection === self.connection else { return }
        cursorShape = shape
        cursorHotspot = hotspot
    }

    func vncConnection(_ connection: VNCConnecting, didMovePointerTo position: CGPoint) {
        guard connection === self.connection else { return }
        cursorPosition = position
    }

    private func handleDisconnect(_ error: Error?) {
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
