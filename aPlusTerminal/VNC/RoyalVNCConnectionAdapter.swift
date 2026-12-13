import CoreGraphics
import CoreImage
import Foundation
import RemoteCore
import RoyalVNCKit

/// Thread-safe frame pacing with a trailing edge, on an injectable clock:
/// at most one emit per `minInterval`, and a frame suppressed inside the
/// window is never lost. The FIRST suppression asks the caller to schedule
/// one trailing pass for when the window ends, so a burst never leaves a
/// stale frame behind (the build-31 "very laggy" review finding:
/// leading-edge-only dropping). Paces the Monitor's PiP snapshots.
final class VNCFrameThrottle: @unchecked Sendable {
    enum Decision: Equatable {
        case emit
        /// Not now. `scheduleTrailingAfter`: call `trailingGate()` this many
        /// seconds from now; nil when a trailing pass is already scheduled.
        case suppressed(scheduleTrailingAfter: TimeInterval?)
    }

    enum TrailingDecision: Equatable {
        case emit
        /// Nothing was suppressed since the last emit.
        case skip
        /// A frame is owed but the window (moved by a later emit) has not
        /// passed: call `trailingGate()` again after this many seconds.
        case retry(after: TimeInterval)
    }

    private let lock = NSLock()
    private let clock: () -> TimeInterval
    private var last = -TimeInterval.infinity
    private var trailingScheduled = false
    /// A frame was suppressed after the last emit.
    private var owed = false
    let minInterval: TimeInterval

    /// `clock`: seconds on any monotonic clock (default system uptime).
    init(minInterval: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.minInterval = minInterval
        self.clock = clock
    }

    /// `force`: emit regardless of the window (it still counts as an emit).
    func decide(force: Bool) -> Decision {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        if force || now - last >= minInterval {
            last = now
            owed = false
            return .emit
        }
        owed = true
        if trailingScheduled {
            return .suppressed(scheduleTrailingAfter: nil)
        }
        trailingScheduled = true
        return .suppressed(scheduleTrailingAfter: last + minInterval - now)
    }

    /// The scheduled trailing pass fired.
    func trailingGate() -> TrailingDecision {
        lock.lock()
        defer { lock.unlock() }
        trailingScheduled = false
        // An emit since the suppression already showed everything.
        guard owed else { return .skip }
        let now = clock()
        let wait = last + minInterval - now
        guard wait <= 0 else {
            trailingScheduled = true
            return .retry(after: wait)
        }
        last = now
        owed = false
        return .emit
    }
}

/// Single-slot main-actor delivery: only the NEWEST frame ever hops, and
/// only one hop is in flight — a slow 5K commit can no longer back up a
/// queue of SwiftUI passes (one Task per frame, the build-31 behavior).
final class VNCLatestFrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: (image: CGImage, size: CGSize)?
    private var inFlight = false

    /// Stores the frame as latest. Returns true when the caller should start
    /// a delivery hop (none is currently in flight).
    func submit(_ image: CGImage, size: CGSize) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        latest = (image, size)
        if inFlight { return false }
        inFlight = true
        return true
    }

    /// Next frame to deliver, or nil when drained (clears the in-flight flag).
    func take() -> (image: CGImage, size: CGSize)? {
        lock.lock()
        defer { lock.unlock() }
        if let value = latest {
            latest = nil
            return value
        }
        inFlight = false
        return nil
    }
}

/// Lock-guarded strong reference, readable from the SDK's background
/// callbacks while the main actor owns the property it backs.
private final class LockedRendererBox: @unchecked Sendable {
    private let lock = NSLock()
    private var renderer: (any RemoteFrameSink)?

    func set(_ renderer: (any RemoteFrameSink)?) {
        lock.lock()
        defer { lock.unlock() }
        self.renderer = renderer
    }

    func get() -> (any RemoteFrameSink)? {
        lock.lock()
        defer { lock.unlock() }
        return renderer
    }
}

/// RoyalVNCKit behind `RemoteDesktopBackend`: the Monitor's one backend
/// today. Bridges the SDK's background-queue delegate callbacks onto the main
/// actor (state, credentials, cursor, framebuffer size), converts the SDK's
/// credential and error types to RemoteCore's, and feeds the session's frame
/// sink (its `VNCFramebufferRenderer`) directly from the SDK's threads: the
/// framebuffer and its dirty rectangles from the delegate callbacks, and the
/// copy into the presentation texture from the SDK's per-message handler
/// (vendor patch), the one point where the surface is consistent. Frames
/// never hop to the main actor or through SwiftUI.
@MainActor
final class RoyalVNCConnectionAdapter: NSObject, RemoteDesktopBackend {
    weak var delegate: (any RemoteDesktopBackendDelegate)?

    /// Not private: tests read what it has queued to send.
    let connection: VNCConnection
    private let rendererBox = LockedRendererBox()

    /// The session's renderer, handed over before `connect()`, which installs
    /// the SDK's per-message handler that drives it.
    var frameSink: (any RemoteFrameSink)? {
        get { rendererBox.get() }
        set { rendererBox.set(newValue) }
    }

    /// The session's frame-statistics collector, handed over before
    /// `connect()`. Read in beta builds only (see `capabilities`): there, nil
    /// means the SDK measures no reads and nothing is recorded.
    var statsSink: (any RemoteStatsSink)?

    #if MESHYY
    /// Beta-only: times this adapter's own work in the SDK delegate callbacks
    /// that a FramebufferUpdate message causes, so the collector can tell it
    /// apart from decoding. See the callbacks below.
    private let frameTelemetryCallbackTimer = VNCFrameTelemetry.CallbackTimer()
    #endif

    /// RoyalVNC has no call that sends or receives clipboard text and none
    /// that asks for a display size, so neither is listed and both requests
    /// keep the protocol's answer, false. Statistics exist in beta builds
    /// only: the code that measures is compiled out of the App Store build.
    var capabilities: RemoteBackendCapabilities {
        #if MESHYY
        return [.updateStatistics]
        #else
        return []
        #endif
    }

    /// The buttons RoyalVNC was last told are down: what `pointer` compares
    /// the next set with. A new adapter has a new SDK connection, which
    /// starts with none.
    private var sentButtons: RemotePointerButtons = []

    init(server: Server) {
        self.connection = VNCConnection(settings: Self.connectionSettings(for: server))
        super.init()
        connection.delegate = self
    }

    /// The SDK settings for a monitor: its address and its Quality preset
    /// (`VNCQualityPreset`), which the SDK sends once, at the handshake.
    nonisolated static func connectionSettings(for server: Server) -> VNCConnection.Settings {
        let preset = server.effectiveVNCQuality.preset
        return VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: server.host,
            port: UInt16(clamping: server.port),
            isShared: true,               // never kick the console session
            isScalingEnabled: false,
            useDisplayLink: false,
            // MUST be non-.none: the SDK's send queue silently DISCARDS
            // every key/pointer event under .none (VNCConnection+Queue.swift
            // guards) — .none shipped would make Control mode a convincing
            // no-op (review finding; the cursor overlay still moves locally).
            // The mode's shortcut-capture semantics only affect the SDK's
            // own macOS views; the app's input gate is Control mode in
            // VNCMonitorSession (default off — view-only stays true).
            inputMode: .forwardKeyboardShortcutsIfNotInUseLocally,
            isClipboardRedirectionEnabled: false,
            colorDepth: preset.colorDepth,
            frameEncodings: preset.frameEncodings,
            jpegQualityLevel: preset.jpegQualityLevel,
            compressionLevel: preset.compressionLevel
        )
    }

    func connect() {
        installFramebufferUpdateHandler(on: connection)
        connection.connect()
    }

    func disconnect() {
        frameSink?.detach(source: self)
        connection.disconnect()
    }

    /// Makes this connection the frame sink's source and installs the SDK's
    /// per-message handler: it drives the sink and, in beta builds, the
    /// frame statistics. Called on the main actor before the connection
    /// starts: the SDK reads the handler from its receive task without a
    /// lock, so it is set once here and never changed.
    ///
    /// `connection` is always this adapter's own. It is a parameter so that a
    /// test can install the handler on an SDK connection it drives with
    /// scripted bytes, without opening a socket.
    func installFramebufferUpdateHandler(on connection: VNCConnection) {
        let renderer = frameSink
        renderer?.attach(source: self)
        #if MESHYY
        if statsSink != nil {
            // Byte counts, and the socket wait that has to come out of the
            // message's total time before it can be called decode time.
            connection.measuresFramebufferUpdateReads = true
        }
        let observer = statsSink.map {
            Self.frameTelemetryHandler(telemetry: $0, callbackTimer: frameTelemetryCallbackTimer, connection: connection)
        }
        #else
        let observer: ((VNCConnection.FramebufferUpdateInfo) -> Void)? = nil
        #endif
        guard renderer != nil || observer != nil else { return }
        connection.framebufferUpdateHandler = Self.framebufferUpdateHandler(
            renderer: renderer, source: self, observer: observer
        )
    }

    /// Built in a nonisolated context on purpose: the SDK calls the handler
    /// on its receive task, so it must not inherit this class's main-actor
    /// isolation. `observer` (beta statistics) runs first; the renderer's copy
    /// runs after the SDK has stopped the message's clock.
    nonisolated static func framebufferUpdateHandler(
        renderer: (any RemoteFrameSink)?, source: AnyObject,
        observer: ((VNCConnection.FramebufferUpdateInfo) -> Void)?
    ) -> (VNCConnection.FramebufferUpdateInfo) -> Void {
        { [weak source] info in
            observer?(info)
            if let source { renderer?.framebufferUpdateDidEnd(source: source) }
        }
    }

    // MARK: Input

    /// RoyalVNC's public calls change one button at a time, and each one
    /// sends a pointer event carrying every button the SDK holds. So: no
    /// change is a move, and each changed button is its own down or up.
    func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {
        // RFB carries 16-bit positions; the session has already kept the
        // point inside the framebuffer, whose sides are 16-bit too.
        let column = UInt16(clamping: x)
        let row = UInt16(clamping: y)
        let held = buttons.intersection([.left, .middle, .right])
        let changed = held.symmetricDifference(sentButtons)
        sentButtons = held
        guard !changed.isEmpty else {
            connection.mouseMove(x: column, y: row)
            return
        }
        for (button, sdkButton) in Self.sdkButtons where changed.contains(button) {
            if held.contains(button) {
                connection.mouseButtonDown(sdkButton, x: column, y: row)
            } else {
                connection.mouseButtonUp(sdkButton, x: column, y: row)
            }
        }
    }

    private static let sdkButtons: [(RemotePointerButtons, VNCMouseButton)] = [
        (.left, .left), (.middle, .middle), (.right, .right),
    ]

    func scroll(x: Int, y: Int, dx: Int, dy: Int) {
        let column = UInt16(clamping: x)
        let row = UInt16(clamping: y)
        turnWheel(dy > 0 ? .down : .up, steps: dy.magnitude, x: column, y: row)
        turnWheel(dx > 0 ? .right : .left, steps: dx.magnitude, x: column, y: row)
    }

    /// One step per SDK call: `mouseWheel` sends the wheel button pressed and
    /// clears it only in its own state, so the release would go out with the
    /// next pointer event, whenever that is. A move to the same point is that
    /// event, now. It carries the buttons still held, so a drag in progress
    /// keeps its left button.
    private func turnWheel(_ wheel: VNCMouseWheel, steps: UInt, x: UInt16, y: UInt16) {
        for _ in 0..<steps {
            connection.mouseWheel(wheel, x: x, y: y, steps: 1)
            connection.mouseMove(x: x, y: y)
        }
    }

    /// The keysym goes to the SDK as it is. For a host that announces Apple's
    /// protocol version the SDK itself swaps the Alt and Super keysyms for
    /// the ones a Mac expects (VNCKeyCode.rawValue(forAppleRemoteDesktop:)),
    /// which is this backend's share of the rule in `RemoteDesktopBackend.key`.
    func key(_ keysym: RemoteKeysym, down: Bool) {
        let code = VNCKeyCode(keysym.rawValue)
        if down {
            connection.keyDown(code)
        } else {
            connection.keyUp(code)
        }
    }

    /// A RoyalVNC error as the backend interface carries it: whether it is an
    /// authentication failure (the session never retries one), and the SDK's
    /// own sentence, which the failure card shows.
    nonisolated static func backendError(for error: Error) -> RemoteBackendError {
        if let vncError = error as? VNCError {
            return RemoteBackendError(vncError.isAuthenticationError ? .authentication : .connection,
                                      message: vncError.localizedDescription)
        }
        return RemoteBackendError(.connection, message: error.localizedDescription)
    }

    /// What the session is asked for when RoyalVNC wants a credential of
    /// this type: Apple Remote Desktop and UltraVNC's MS-Logon II want an
    /// account, classic VNC authentication wants a password only. Nil for a
    /// type a later SDK might add: there is nothing to ask for.
    nonisolated static func credentialRequest(for type: VNCAuthenticationType) -> RemoteCredentialRequest? {
        switch type {
        case .vnc:
            return RemoteCredentialRequest(form: .password)
        case .appleRemoteDesktop, .ultraVNCMSLogonII:
            return RemoteCredentialRequest(form: .usernameAndPassword)
        @unknown default:
            return nil
        }
    }
}

/// The "Type on Host" sheet's text and its four keys, as key events.
///
/// The sheet sends a whole string at once, so there is no real key timing to
/// carry: every key is a down followed at once by its up. Which characters
/// are typed, and as which keysym, is still RoyalVNC's own rule
/// (`VNCKeyCode.keyCodesFrom(characters:)`: no Shift for a capital, a line
/// break types nothing), so the sheet types exactly what it typed before.
/// That is why this lives in the RoyalVNC backend's file. The keys
/// themselves travel through `RemoteDesktopBackend.key` like any others.
///
/// The sheet, `VNCMonitorSession.sendText` and `sendSpecialKey`,
/// `VNCSpecialKey` and this type go together when the remote keyboard
/// replaces them.
enum VNCComposeText {
    static func keysyms(for text: String) -> [RemoteKeysym] {
        VNCKeyCode.keyCodesFrom(characters: text).map { RemoteKeysym($0.rawValue) }
    }

    /// Types `text`: each key down, then up, in order.
    @MainActor
    static func typeText(_ text: String, on backend: any RemoteDesktopBackend) {
        for keysym in keysyms(for: text) {
            backend.key(keysym, down: true)
            backend.key(keysym, down: false)
        }
    }

    /// Presses and releases one of the sheet's four keys.
    @MainActor
    static func pressKey(_ key: VNCSpecialKey, on backend: any RemoteDesktopBackend) {
        backend.key(key.keysym, down: true)
        backend.key(key.keysym, down: false)
    }
}

// RoyalVNCKit delivers these on its own background queues; every body hops
// to the main actor before touching the session. The framebuffer callbacks
// feed the renderer in place, on the SDK's thread (it is lock-guarded).
//
// Beta-only (`MESHYY`) timing: the SDK makes the framebuffer, cursor and
// pointer callbacks below synchronously on its receive task while it processes
// a FramebufferUpdate message, so whatever they do counts towards the time the
// SDK reports for that message. Each one is timed with
// `frameTelemetryCallbackTimer`, and the per-message handler takes the sum
// (see `frameTelemetryHandler`). `didCreateFramebuffer` is not timed: it comes
// from the handshake, before the first message.
extension RoyalVNCConnectionAdapter: VNCConnectionDelegate {
    nonisolated func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        let status = connectionState.status
        let error = connectionState.error
        Task { @MainActor [weak self] in
            guard let self else { return }
            let wire: RemoteConnectionState
            switch status {
            case .connecting: wire = .connecting
            case .connected: wire = .connected
            case .disconnecting: wire = .disconnecting
            case .disconnected: wire = .disconnected(error.map(RoyalVNCConnectionAdapter.backendError(for:)))
            @unknown default: wire = .disconnected(error.map(RoyalVNCConnectionAdapter.backendError(for:)))
            }
            self.delegate?.backend(self, didChangeState: wire)
        }
    }

    nonisolated func connection(_ connection: VNCConnection, credentialFor authenticationType: VNCAuthenticationType, completion: @escaping (VNCCredential?) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, let delegate = self.delegate else {
                completion(nil)
                return
            }
            guard let request = RoyalVNCConnectionAdapter.credentialRequest(for: authenticationType) else {
                completion(nil)
                return
            }
            delegate.backend(self, didRequest: request) { supplied in
                switch supplied {
                case .password(let password):
                    completion(VNCPasswordCredential(password: password))
                case .usernamePassword(let username, let password):
                    // ARD requires the username+password credential type —
                    // a password-only credential aborts the handshake.
                    completion(VNCUsernamePasswordCredential(username: username, password: password))
                case nil:
                    completion(nil)
                }
            }
        }
    }

    nonisolated func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        framebufferChanged(framebuffer)
    }

    nonisolated func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
        #if MESHYY
        let callbackStart = frameTelemetryCallbackTimer.begin()
        defer { frameTelemetryCallbackTimer.end(callbackStart) }
        #endif
        framebufferChanged(framebuffer)
    }

    nonisolated func connection(_ connection: VNCConnection, didUpdateFramebuffer framebuffer: VNCFramebuffer, x: UInt16, y: UInt16, width: UInt16, height: UInt16) {
        #if MESHYY
        let callbackStart = frameTelemetryCallbackTimer.begin()
        defer { frameTelemetryCallbackTimer.end(callbackStart) }
        #endif
        // Only collected here: the copy happens once per message, in the
        // per-message handler, after the last of these.
        rendererBox.get()?.framebufferDidUpdate(framebuffer, x: Int(x), y: Int(y), width: Int(width),
                                                height: Int(height), source: self)
    }

    nonisolated func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {
        #if MESHYY
        let callbackStart = frameTelemetryCallbackTimer.begin()
        defer { frameTelemetryCallbackTimer.end(callbackStart) }
        #endif
        let shape = cursor.isEmpty ? nil : cursor.cgImage
        let hotspot = cursor.cgHotspot
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.backend(self, didUpdateCursorShape: shape, hotspot: hotspot)
        }
    }

    nonisolated func connection(_ connection: VNCConnection, didMovePointerToX x: UInt16, y: UInt16) {
        #if MESHYY
        let callbackStart = frameTelemetryCallbackTimer.begin()
        defer { frameTelemetryCallbackTimer.end(callbackStart) }
        #endif
        // PointerPos (vendored patch). macOS Screen Sharing never sends it
        // (probe-verified 2026-07-24); other servers may.
        let position = CGPoint(x: CGFloat(x), y: CGFloat(y))
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.backend(self, didMovePointerTo: position)
        }
    }

    /// A new framebuffer (and IOSurface) from the handshake or a resize: the
    /// renderer rebuilds on it, and the session learns its size (one main-
    /// actor hop per framebuffer, not per frame).
    private nonisolated func framebufferChanged(_ framebuffer: VNCFramebuffer) {
        rendererBox.get()?.framebufferDidChange(framebuffer, source: self)
        let size = framebuffer.cgSize
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.backend(self, didChangeFramebufferSize: size)
        }
    }
}

#if MESHYY
extension RoyalVNCConnectionAdapter {
    /// The statistics half of the SDK's per-message handler (see
    /// `installFramebufferUpdateHandler`). Built in a nonisolated context on
    /// purpose: the SDK calls it on its receive task, so it must not inherit
    /// this class's main-actor isolation.
    ///
    /// The handler runs after every delegate callback of its message, so what
    /// `callbackTimer` holds at that point is this message's callback time.
    nonisolated static func frameTelemetryHandler(
        telemetry: any RemoteStatsSink, callbackTimer: VNCFrameTelemetry.CallbackTimer, connection: VNCConnection
    ) -> (VNCConnection.FramebufferUpdateInfo) -> Void {
        { [weak connection] info in
            // The receive task is also the only writer of `framebuffer`, so
            // this read cannot race a resize.
            let size = connection?.framebuffer?.size
            telemetry.backendDidFinishUpdate(RemoteUpdateStats(
                rectangleEncodings: info.rectangleEncodings,
                duration: info.duration,
                readWait: info.readWaitDuration,
                callbackTime: callbackTimer.takeElapsed(),
                byteCount: info.byteCount,
                framebufferSize: size.map { RemotePixelSize(width: Int($0.width), height: Int($0.height)) }
            ))
        }
    }
}
#endif

// The SDK's framebuffer is this backend's frame surface: the very object the
// SDK decodes into, so the renderer keeps holding it weakly and comparing it
// by identity exactly as before, and nothing new has to stay alive.
// `ioSurface` is the SDK's own member. @retroactive: both the class and the
// protocol come from other modules, and both are ours to build (the vendored
// SDK and our own package), so neither will grow this conformance behind our
// back.
extension VNCFramebuffer: @retroactive RemoteFrameSurface {
    public var pixelWidth: Int { Int(size.width) }
    public var pixelHeight: Int { Int(size.height) }

    public func withReadAccess<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R {
        allocator.lockReadOnly()
        defer { allocator.unlockReadOnly() }
        return try body(UnsafeRawPointer(surfaceAddress))
    }
}

/// A frame surface that brings its own Core Image picture: RoyalVNC's
/// framebuffer, whose `ciImage` is nil until its first write and is built
/// with the SDK's own colour settings. The renderer's no-Metal path and its
/// snapshots ask a surface for this picture, so they show exactly what they
/// showed before. An app protocol on purpose: RemoteCore's surface requires
/// no picture, and this protocol goes when RoyalVNC goes.
protocol VNCCoreImageSurface: AnyObject {
    var ciImage: CIImage? { get }
}

// The SDK's own public property is the witness.
extension VNCFramebuffer: VNCCoreImageSurface {}
