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

/// Where a pointer action came from.
enum VNCPointerSurface: Sendable {
    /// The remote picture itself: the canvas's gestures, in either mode.
    case canvas
    /// The trackpad below the fold, in the iPhone Duo's laptop pose.
    case deckTrackpad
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

/// A backend's disconnect error → the session's human-readable failure and
/// its retry rule. The sentence is the backend's own, with one exception:
/// `passwordKeptBack`.
enum VNCErrorMapper {
    /// The host asked for a VNC password and the monitor holds an account's,
    /// which is not sent for one (`VNCMonitorSession.credential(for:)`). The
    /// backend only knows that it got no password; what was kept back, and
    /// where to say otherwise, the app knows. It does not know what else the
    /// host offered: an account sign-in this app does not speak (MS-Logon II)
    /// can be beside the VNC password, so the sentence is about what the app
    /// can use. The two choices are named as the edit form labels them.
    static let passwordKeptBack = "The only sign-in this app can use with this host asks for a VNC password, not for an account. "
        + "Your account's password was not sent. If the saved password is a VNC password, "
        + "open Edit Monitor and choose Other computer (VNC) and VNC Password."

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

/// The one clock and the one way to wait that a monitor's input uses: the
/// time every call into the keyboard is stamped with, and the sleep before
/// its next wake-up (and before the manager closes a connection it has just
/// sent releases on). Tests pass a clock they set by hand and a sleep they
/// release themselves.
struct VNCInputClock {
    /// Seconds on a clock that does not run backwards.
    var now: @MainActor () -> TimeInterval
    /// Returns after that many seconds; throws when its task is cancelled.
    var sleep: @Sendable (TimeInterval) async throws -> Void

    static let system = VNCInputClock(
        now: { ProcessInfo.processInfo.systemUptime },
        sleep: { try await Task.sleep(for: .seconds($0)) }
    )
}

/// A line about what a backend gave up to reach its session's mode
/// (`RemoteSessionMode.notice`), shown under the pill for a few seconds. The
/// serial tells one notice from the next with the same words.
struct VNCModeNotice: Equatable {
    let text: String
    let serial: Int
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
        bridgeIsPointerSource = true
        cursorPosition = VNCCursorBridge.framebufferPoint(for: sample, framebuffer: framebufferSize)
    }
    /// The cursor bridge has placed the pointer on this connection: from
    /// then on it is the pointer's source, and a backend's reports are not
    /// used. A bridge that never reports (another computer, where its
    /// script cannot run; SSH down) leaves the backend's reports in place.
    @ObservationIgnored private var bridgeIsPointerSource = false
    /// Draws the remote screen: fed straight from the client's threads by every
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
    /// The last mode notice of the current connection, for the line under
    /// the pill.
    private(set) var modeNotice: VNCModeNotice?
    @ObservationIgnored private var modeNoticeSerial = 0
    #if MESHYY
    // Beta only until 6f: what only PlusARD has (its kinds of session, the
    // host's displays, the offer of a session that is not encrypted). In the
    // App Store build none of it could ever happen, so none of it is there.

    /// The kind of session the current connection runs, as its backend
    /// reported it; nil until the first report. The pill's menu keeps its
    /// notice.
    private(set) var mode: RemoteSessionMode?
    /// The host's displays and the one shown (nil: all of them), as a
    /// backend with `.displayChoice` reports them.
    private(set) var displays: [RemoteDisplay] = []
    private(set) var currentDisplay: UInt32?
    /// The pill offers the displays: the backend can choose one, and the
    /// host has two or more.
    private(set) var canChooseDisplay = false
    /// The failure on the card came with the backend's offer of a session
    /// that is not encrypted (`RemoteBackendError.offersUnencryptedRetry`):
    /// the card then offers it, for one connection.
    private(set) var failureOffersUnencryptedRetry = false
    /// The host's sound arrives, or would with the switch on: the backend
    /// can bring it in the kind of session it runs now. The pill then offers
    /// the switch.
    private(set) var hasSound = false
    /// The switch: the person wants to hear this host. Off at first and
    /// never saved. It stays on over a new connection and over a kind of
    /// session without sound, so that the sound is back when it can be, and
    /// ends with the monitor.
    private(set) var soundOn = false
    /// Plays one monitor at a time, so all of them share it (the manager's).
    @ObservationIgnored var soundPlayer: VNCSoundPlayer?
    /// What the backend writes and the player reads, while the switch is on.
    @ObservationIgnored private var soundBuffer: RemoteSoundBuffer?
    #endif

    /// Remote cursor shape from the server (nil until one arrives).
    private(set) var cursorShape: CGImage?
    private(set) var cursorHotspot: CGPoint = .zero
    /// Best-known remote cursor position (framebuffer pixels): the last
    /// injected position, a sample of the cursor bridge, or a backend's own
    /// report. Of the backends only PlusARD reports one. PlusRFB asks no host
    /// for its pointer's place: the pseudo-encoding for it (-232), which the
    /// client before it read, has no layout written down that the package may
    /// rely on (docs/protocol/rfb.md 8.5 there). So a view-only monitor
    /// without the bridge shows no pointer unless the host paints one. Nil
    /// until a source produces one (overlay hidden).
    private(set) var cursorPosition: CGPoint?
    /// The pointer was last moved from the trackpad below the fold, and not
    /// by a touch on the remote picture: the canvas then follows it in Touch
    /// mode too (`VNCPointerFollow`).
    private(set) var pointerMovedByTrackpad = false
    /// The pointer buttons this connection's host has down. Today that is
    /// the left button during a drag (the canvas's or the trackpad's) and
    /// nothing else: a right click is a press and a release in one, and the
    /// backend releases the wheel itself.
    @ObservationIgnored private var heldButtons: RemotePointerButtons = []

    /// Off releases everything that is down on the host first: the gates
    /// below would drop a drag's own release and a held key's own up, and
    /// the host would keep them down.
    func setControlEnabled(_ enabled: Bool) {
        if !enabled {
            releaseAllInput()
        }
        controlEnabled = enabled
    }

    /// Clamp + forward a pointer action; remembers the position so the
    /// cursor overlay tracks the finger.
    func sendPointer(_ action: VNCPointerAction, at point: CGPoint, from surface: VNCPointerSurface = .canvas) {
        guard controlEnabled, state == .connected, let connection,
              framebufferSize.width > 0 else { return }
        let clamped = CGPoint(
            x: min(max(point.x, 0), framebufferSize.width - 1),
            y: min(max(point.y, 0), framebufferSize.height - 1)
        )
        // Before the position: whoever sees the new position sees whose it is.
        if pointerMovedByTrackpad != (surface == .deckTrackpad) {
            pointerMovedByTrackpad = surface == .deckTrackpad
        }
        cursorPosition = clamped
        inputPriorityUntil = Date().addingTimeInterval(0.5)
        // The backend is told the whole button state with every event.
        let before = heldButtons
        let presses = action == .leftDown || action == .rightClick
        // A drawn modifier that a finger is on goes down before a click or a
        // wheel step made under it. A move alone does not bring it down.
        if action != .move, action != .leftUp {
            commitDrawnModifiers()
        }
        // A modifier armed on the key bar goes down before the press it is
        // for...
        if before.isEmpty, presses {
            drive { $0.pointerButtonsWillGoDown(at: $1) }
        }
        action.send(to: connection, x: Int(clamped.x), y: Int(clamped.y), held: &heldButtons)
        if action != .move {
            lastSentAt = inputClock.now()
        }
        // ...and comes up after the last button has.
        if heldButtons.isEmpty, !before.isEmpty || action == .rightClick {
            drive { $0.pointerButtonsDidGoUp(at: $1) }
        }
    }

    /// A full tap: move there, press, release.
    func sendTap(at point: CGPoint) {
        sendPointer(.move, at: point)
        sendPointer(.leftDown, at: point)
        sendPointer(.leftUp, at: point)
    }

    // MARK: Live keys
    //
    // Every source of keys ends in one of these calls. Each is dropped unless
    // Control is on and the connection is up, before the keyboard is touched,
    // so the keyboard never records as down a key that was not sent.

    /// The remote keyboard: turns the calls below into key events, keeps the
    /// record of what is down on the host, repeats held keys and paces text.
    /// A value with no clock of its own: `drive` stamps every call with
    /// `inputClock`, and `scheduleWake` calls it back when it asks.
    @ObservationIgnored private var keyboard: RemoteKeyboard
    /// The sleep until the keyboard's next deadline (a repeat, the next
    /// slice of text). At most one.
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    private let inputClock: VNCInputClock
    /// When a key, a button or a wheel step was last handed to this
    /// connection. Nil: never.
    @ObservationIgnored private var lastSentAt: TimeInterval?
    /// The drawn modifier keys that have a finger on them and whose down has
    /// not been sent yet: nobody knows yet whether the finger taps the key or
    /// holds it.
    @ObservationIgnored private var drawnModifiers = RemoteDrawnModifiers()
    /// Counts the times everything a finger held was let go of here. The
    /// drawn keyboard's fingers are nobody's then (`RemoteDeckInput.Model`):
    /// it must not show a key as held that the host no longer has.
    private(set) var drawnKeyReleases = 0
    /// Something on screen shows the sticky modifiers and can let go of them:
    /// the key bar, or the drawn keyboard. The screen says so whenever that
    /// may have changed (`MonitorKeyFocus.showsModifiers`). While nothing
    /// does, none is on, and a tap turns none on: a modifier that stayed
    /// locked with nothing on screen to unlock it would be a trap. Text that
    /// is being typed goes on.
    @ObservationIgnored var modifiersAreShown = true {
        didSet {
            guard oldValue, !modifiersAreShown else { return }
            drive { $0.releaseStickyModifiers(at: $1) }
        }
    }

    /// The modifiers that are armed or locked, on the key bar or on the drawn
    /// keyboard. A modifier that is off has no entry.
    private(set) var modifierStates: [RemoteModifier: RemoteModifierState] = [:]
    /// Caps Lock as the hardware keyboard last reported it, or as the drawn
    /// key left it. It is never sent to the host: letters are sent as
    /// capitals.
    private(set) var capsLockOn = false
    /// Characters accepted by `typeText` and not typed yet.
    private(set) var pendingTextCount = 0

    /// The keyboard's settings for a saved monitor.
    static func keyboardConfiguration(for server: Server) -> RemoteKeyboard.Configuration {
        var configuration = RemoteKeyboard.Configuration()
        configuration.commandSendsControl = server.effectiveVNCCommandSendsControl
        // Held keys are repeated by the keyboard for every host, until a
        // host is seen to repeat them by itself as well.
        #if DEBUG
        if let window = TestSeed.doubleTapWindow { configuration.doubleTapWindow = window }
        #endif
        return configuration
    }

    private var acceptsInput: Bool {
        controlEnabled && state == .connected && connection != nil
    }

    /// Every call into the keyboard goes through here: the events it returns
    /// go to the backend in order, in this turn of the main actor; what the
    /// key bar observes is refreshed; and the next wake-up is scheduled.
    private func drive(_ body: (inout RemoteKeyboard, TimeInterval) -> [RemoteKeyEvent]) {
        let events = body(&keyboard, inputClock.now())
        if let connection, state == .connected, !events.isEmpty {
            for event in events {
                connection.key(event.keysym, down: event.down)
            }
            lastSentAt = inputClock.now()
        }
        refreshKeyboardMirrors()
        scheduleWake()
    }

    /// Each mirror is assigned only when it changed, so that a key which
    /// changes none of them redraws nothing.
    private func refreshKeyboardMirrors() {
        var states: [RemoteModifier: RemoteModifierState] = [:]
        for modifier in RemoteModifier.allCases {
            let state = keyboard.state(of: modifier)
            if state != .off {
                states[modifier] = state
            }
        }
        if states != modifierStates {
            modifierStates = states
        }
        if keyboard.isCapsLockOn != capsLockOn {
            capsLockOn = keyboard.isCapsLockOn
        }
        let pending = keyboard.pendingTextCount
        if pending != pendingTextCount {
            pendingTextCount = pending
        }
    }

    /// One cancellable sleep until the keyboard's next deadline. A task on
    /// the main actor, which the main run loop serves in every mode, so a
    /// held key goes on repeating while a finger tracks on the canvas.
    private func scheduleWake() {
        wakeTask?.cancel()
        wakeTask = nil
        guard let deadline = [keyboard.nextDeadline, drawnModifiers.nextDeadline].compactMap({ $0 }).min() else {
            return
        }
        let delay = max(0, deadline - inputClock.now())
        let sleep = inputClock.sleep
        wakeTask = Task { @MainActor [weak self] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            self?.advanceKeyboard()
        }
    }

    /// The wake-up: lets the keyboard's time pass (a drawn modifier held long
    /// enough, a repeat of a held key, the next slice of text). Tests call it
    /// with a clock they moved.
    func advanceKeyboard() {
        commitDrawnModifiers(somethingFollows: false)
        drive { $0.advance(to: $1) }
    }

    /// What became of a text.
    enum TypedText: Equatable {
        /// It is being typed.
        case typed
        /// Nothing of it was sent: Control is off, or the connection is not
        /// up at the moment.
        case notSent
        /// Nothing of it was sent: it is longer than the keyboard types.
        case tooLong
    }

    /// Text from the system keyboard or from dictation. One character is a
    /// key press and takes the key bar's modifiers; more are typed exactly
    /// as given.
    @discardableResult
    func typeText(_ text: String) -> TypedText {
        guard acceptsInput else { return .notSent }
        guard text.count <= keyboard.configuration.maximumTextLength else { return .tooLong }
        drive { $0.insertText(text, at: $1) }
        return .typed
    }

    /// A key of the key bar, or the system keyboard's delete key: pressed
    /// and released at once.
    func tapKey(_ key: RemoteKey) {
        guard acceptsInput else { return }
        commitDrawnModifiers()
        drive { $0.tap(key, at: $1) }
    }

    /// A physical key went down: a key of a hardware keyboard, or one the
    /// app draws. It stays down, and repeats, until `keyUp` with its id.
    func keyDown(_ press: RemoteKeyPress) {
        guard acceptsInput else { return }
        commitDrawnModifiers()
        // While text is still being typed, a tap on a modifier waits behind
        // it and `modifierStates` does not show it yet: the key counts as
        // typing then, which can only make a brushed modifier a miss.
        let sticky = pendingTextCount == 0 ? Set(modifierStates.keys) : []
        drawnModifiers.keyWentDown(press.id, sticky: sticky, at: inputClock.now())
        drive { $0.keyDown(press, at: $1) }
    }

    /// A physical key came up, or its press was cancelled. Never gated: an
    /// up for a key that is not down sends nothing.
    func keyUp(_ id: RemoteKeyPress.ID) {
        drawnModifiers.keyCameUp(id, at: inputClock.now())
        drive { $0.keyUp(id, at: $1) }
    }

    /// A finger landed on a modifier key the app draws. Such a key is two
    /// things: a real key that is down on the host while a finger holds it,
    /// and a sticky modifier when it is only tapped, as on the key bar.
    /// Nothing is sent yet (`RemoteDrawnModifiers` has the rule).
    func modifierKeyDown(_ press: RemoteKeyPress, _ modifier: RemoteModifier) {
        guard acceptsInput else { return }
        drawnModifiers.down(press, modifier, isOn: modifierStates[modifier] != nil, at: inputClock.now())
        scheduleWake()
    }

    /// The finger lifted, or the system took its touch (`cancelled`). Never
    /// gated, like `keyUp`.
    func modifierKeyUp(_ id: RemoteKeyPress.ID, cancelled: Bool = false) {
        // A wake-up that comes late does not turn a hold into a tap.
        commitDrawnModifiers(somethingFollows: false)
        switch drawnModifiers.up(id, cancelled: cancelled) {
        case .tap(let modifier): tapModifier(modifier)
        case .release: keyUp(id)
        case .nothing: scheduleWake()
        }
    }

    /// Sends the downs of the drawn modifiers that wait and were held long
    /// enough, and, when something they modify is about to be sent, of the
    /// others too.
    private func commitDrawnModifiers(somethingFollows: Bool = true) {
        for press in drawnModifiers.take(at: inputClock.now(), somethingFollows: somethingFollows) {
            drive { $0.keyDown(press, at: $1) }
        }
    }

    /// Everything a finger holds on the drawn keyboard is being let go of.
    private func forgetDrawnKeys() {
        // A modifier that still waits was never sent.
        drawnModifiers.removeAll()
        drawnKeyReleases += 1
    }

    /// A tap on a modifier of the key bar, or on a drawn one: off, armed,
    /// locked, off. Nothing while no such modifier is on screen: a finger
    /// may still lift off a key of the bar while the bar slides away.
    func tapModifier(_ modifier: RemoteModifier) {
        guard acceptsInput, modifiersAreShown else { return }
        drive { $0.tapModifier(modifier, at: $1) }
    }

    /// Locks `modifier` for one activation that cannot be the two taps that
    /// lock (VoiceOver's "Lock", on the key bar and on the drawn keys): two
    /// taps from off; from armed one more, or three when the first came too
    /// long ago to count as a double tap (that one then lets go). Each tap is
    /// read back before the next. Not while text is still being typed: a tap
    /// then waits behind the text and cannot be read back, and three taps
    /// that run later lock and let go again, a lone press of the key on the
    /// host. True only when the modifier is locked afterwards, which one that
    /// is locked already is, text or no text.
    @discardableResult
    func lockModifier(_ modifier: RemoteModifier) -> Bool {
        guard acceptsInput, modifiersAreShown else { return false }
        if modifierStates[modifier] == .locked { return true }
        guard pendingTextCount == 0 else { return false }
        for _ in 0..<3 where modifierStates[modifier] != .locked {
            tapModifier(modifier)
        }
        return modifierStates[modifier] == .locked
    }

    /// A whole key combination, from the key bar's shortcuts or from a key
    /// command.
    func perform(_ shortcut: RemoteShortcut) {
        guard acceptsInput else { return }
        commitDrawnModifiers()
        drive { $0.perform(shortcut, at: $1) }
    }

    // MARK: Letting go

    /// Releases everything that is down on the host, and forgets what was
    /// pending (text not typed yet, a repeat, armed and locked modifiers).
    /// Buttons first, where the pointer is, so a drag made with a modifier
    /// ends as that kind of drag; then the keys that type; then modifiers.
    /// True: something was sent, and it needs time to be written before the
    /// connection may be closed (`VNCMonitorManager.afterReleasingInput`).
    /// The trackpad below the fold leads the picture no longer either: the
    /// screen may be going away, and the next one may open flat, with no
    /// fold to report. The trackpad's next move takes the lead again.
    @discardableResult
    func releaseAllInput() -> Bool {
        endTrackpadLead()
        guard let connection, state == .connected else {
            forgetInput()
            return false
        }
        forgetDrawnKeys()
        var sent = false
        if !heldButtons.isEmpty {
            let position = cursorPosition ?? .zero
            connection.pointer(x: Int(position.x), y: Int(position.y), buttons: [])
            heldButtons = []
            sent = true
        }
        let events = keyboard.releaseAll(at: inputClock.now())
        for event in events {
            connection.key(event.keysym, down: event.down)
        }
        if sent || !events.isEmpty { lastSentAt = inputClock.now() }
        refreshKeyboardMirrors()
        scheduleWake()
        return sent || !events.isEmpty
    }

    /// Input went out so shortly before now that it may not be written yet.
    /// With nothing down that matters too: while text is typed out, nothing
    /// is recorded as down between two characters, but the last of them are
    /// on their way, and a connection closed between a key's down and its up
    /// leaves that key down on the host.
    var sentInputJustNow: Bool {
        guard let lastSentAt else { return false }
        return inputClock.now() - lastSentAt < VNCMonitorManager.releaseDrain
    }

    private func endTrackpadLead() {
        if pointerMovedByTrackpad {
            pointerMovedByTrackpad = false
        }
    }

    /// Nothing can be sent (the connection is gone), or nothing is down (a
    /// new one has just opened).
    private func forgetInput() {
        forgetDrawnKeys()
        keyboard.reset()
        heldButtons = []
        lastSentAt = nil
        refreshKeyboardMirrors()
        scheduleWake()
    }

    /// The hardware keyboard went away: its keys come up. The key bar's
    /// modifiers and text that is still being typed are not touched.
    func releaseHardwareKeys() {
        drive { $0.releaseKeys(from: .hardware, at: $1) }
    }

    /// The screen changed shape under the fingers (a fold): what a touch
    /// holds is let go, pointer buttons and keys the app draws. Text that is
    /// still being typed, locked modifiers and hardware keys are not touched.
    /// The trackpad below the fold leads the picture no longer: after an
    /// unfold there is none, and in Touch mode the Standard layout follows
    /// no move of the pointer, whoever reports it.
    func releaseTouchInput() {
        forgetDrawnKeys()
        endTrackpadLead()
        if let connection, state == .connected, !heldButtons.isEmpty {
            let position = cursorPosition ?? .zero
            connection.pointer(x: Int(position.x), y: Int(position.y), buttons: [])
            heldButtons = []
            lastSentAt = inputClock.now()
            // An armed modifier the click was holding down.
            drive { $0.pointerButtonsDidGoUp(at: $1) }
        }
        drive { $0.releaseKeys(from: .drawn, at: $1) }
    }

    /// The saved monitor changed in its two input settings only (the pointer
    /// mode, "⌘ sends Ctrl"): take them on the connection that is up. Neither
    /// is part of the handshake. Whatever is down is released first when one
    /// of them really changed: a gesture of the old pointer mode must not
    /// leave a button down, and keys that are down were sent under the old
    /// mapping. The session's copy of the entry then equals the saved one in
    /// these two fields, so `VNCMonitorManager.open(server:)` goes on reusing
    /// this session.
    func adoptInputSettings(from saved: Server) {
        guard saved.id == server.id, state != .closed else { return }
        let modeBefore = server.effectiveVNCPointerMode
        server.vncPointerMode = saved.vncPointerMode
        server.vncCommandSendsControl = saved.vncCommandSendsControl
        let configuration = Self.keyboardConfiguration(for: server)
        if server.effectiveVNCPointerMode != modeBefore || configuration != keyboard.configuration {
            releaseAllInput()
        }
        drive { $0.setConfiguration(configuration, at: $1) }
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
    /// Keeps a Mac's host record with the saved monitor (set by the
    /// manager): the record, and the entry as the connection that learnt it
    /// used it.
    @ObservationIgnored var onHostRecordLearnt: ((MacHostRecord, Server) -> Void)?

    private let passwords: PasswordStore
    private let makeConnection: (Server) -> any RemoteDesktopBackend
    private var connection: (any RemoteDesktopBackend)?
    /// The one automatic reconnect after an unexpected drop (mirrors the SSH
    /// retry spirit without a full backoff loop) has been used. A connect a
    /// person starts gives it back; so does a connection that stayed up for
    /// `quietRetryRenewal`. Coming up alone does not: a host that closes
    /// every session right after it starts one would be connected to for
    /// ever.
    private var reconnectAttempted = false
    /// How long a connection has to have been up before its drop earns
    /// another quiet retry. Longer than the client's own attempts on a host
    /// that closes before its first byte (up to 20 seconds). A choice, not a
    /// measurement.
    static let quietRetryRenewal: TimeInterval = 30
    /// When the connection in hand first came up, on `inputClock`. Nil until
    /// it does.
    @ObservationIgnored private var connectionUpSince: TimeInterval?
    /// This connection's host asked for a VNC password, and the monitor's
    /// password is an account's: it was kept back.
    @ObservationIgnored private var keptPasswordBack = false
    #if MESHYY
    /// Beta builds: the backend the one quiet retry connects with, a new one
    /// of the kind that dropped (`VNCMacBackendChoice.rebuilt`). So a Monitor
    /// that is up never moves to another backend by itself, whatever Settings
    /// has named since it connected; every connect a person starts (open,
    /// Retry, Reconnect, a Quality save) asks the factory, which reads
    /// Settings. Nil for a backend of a test's own: the factory builds that.
    @ObservationIgnored private var quietRetryBackend: (any RemoteDesktopBackend)?
    #endif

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
        framebufferRenderer: VNCFramebufferRenderer = VNCFramebufferRenderer(),
        inputClock: VNCInputClock = .system
    ) {
        self.server = server
        self.passwords = passwords
        self.makeConnection = makeConnection
        self.framebufferRenderer = framebufferRenderer
        self.inputClock = inputClock
        self.keyboard = RemoteKeyboard(configuration: Self.keyboardConfiguration(for: server))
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
        // While the old connection is still up. Whoever needs these releases
        // to arrive sends them a moment before the disconnect
        // (`VNCMonitorManager.afterReleasingInput`).
        releaseAllInput()
        guard server.id == self.server.id, state != .closed else { return }
        self.server = server
        // The entry may carry another "⌘ sends Ctrl". Nothing is down.
        _ = keyboard.setConfiguration(Self.keyboardConfiguration(for: server), at: inputClock.now())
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
        // Best effort, as in `reconnect(applying:)`.
        releaseAllInput()
        retireConnection()
        state = .suspended
    }

    func close() {
        // Best effort, as in `reconnect(applying:)`.
        releaseAllInput()
        #if MESHYY
        setSoundOn(false)
        #endif
        state = .closed
        cursorBridge?.stop()
        cursorBridge = nil
        cursorBridgeSource = nil
        retireConnection()
        // Terminal: the textures go now, even if something (SwiftUI's last
        // full-screen cover item) keeps this object a while longer.
        framebufferRenderer.releaseResources()
    }

    #if MESHYY
    private func forgetDisplays() {
        displays = []
        currentDisplay = nil
        canChooseDisplay = false
    }

    /// Whether the pill offers the displays, from the report and the
    /// backend's capabilities now: a backend may grant `.displayChoice`
    /// after its report, so this is read again at `.connected` too.
    private func updateDisplayChoice() {
        canChooseDisplay = displays.count >= 2 && connection?.capabilities.contains(.displayChoice) == true
    }

    /// The end card's "Try VNC without encryption": one connection to this
    /// Mac in plain VNC, which the person chose, and nothing saved. Only
    /// after a failure whose backend offered it.
    func retryWithoutEncryption() {
        guard isFailed, failureOffersUnencryptedRetry else { return }
        reconnectAttempted = false
        quietRetryBackend = VNCMacBackendChoice.unencryptedRetry(for: server)
        openConnection(as: .connecting)
    }

    /// Shows one display of the host, or all of them with nil.
    func chooseDisplay(_ id: UInt32?) {
        guard state == .connected, canChooseDisplay else { return }
        _ = connection?.chooseDisplay(id)
    }

    /// The pill's speaker. Nothing is sent to the host: its sound arrives
    /// either way, and with the switch off the backend does not decode it.
    func setSoundOn(_ on: Bool) {
        guard on != soundOn, hasSound || !on else { return }
        soundOn = on
        // A new one each time: the old one still holds the end of what was
        // heard before.
        soundBuffer = on ? RemoteSoundBuffer() : nil
        connection?.sound = soundBuffer
        // Last: a player that cannot play turns the switch off again.
        if let soundBuffer {
            soundPlayer?.turnOn(self, buffer: soundBuffer)
        } else {
            soundPlayer?.turnOff(self)
        }
    }

    /// The pop-out that shows this monitor was paused, goes on, or is gone.
    func popOutPaused(_ paused: Bool) {
        soundPlayer?.setPopOutPaused(paused, for: self)
    }

    /// Whether the host's sound arrives, from the backend's capabilities
    /// now: they change with the kind of session, so this is read again with
    /// every report of it and at `.connected`.
    private func updateSound() {
        hasSound = connection?.capabilities.contains(.sound) == true
        soundPlayer?.setArrives(hasSound, for: self)
    }

    private func forgetSound() {
        hasSound = false
        soundPlayer?.setArrives(false, for: self)
    }
    #endif

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// Lets go of the connection before its close, which takes a while and
    /// ends in one more report: by then the person may have reconnected, and
    /// that report must reach neither a paused session nor the next
    /// connection. Nothing it held down is held any more.
    private func retireConnection() {
        let retired = connection
        connection = nil
        retired?.delegate = nil
        #if MESHYY
        // A buffer has one writer, and the next connection may get this one.
        retired?.sound = nil
        forgetSound()
        #endif
        retired?.disconnect()
        forgetInput()
    }

    private func openConnection(as newState: VNCMonitorSessionState) {
        retireConnection()
        #if MESHYY
        let fresh = quietRetryBackend ?? makeConnection(server)
        quietRetryBackend = nil
        #else
        let fresh = makeConnection(server)
        #endif
        // Before connect(): a backend reads its sinks when it starts.
        fresh.frameSink = framebufferRenderer
        #if MESHYY
        framebufferRenderer.surfaceColourSpace = VNCMacBackendChoice.surfaceColourSpace(of: fresh)
        frameTelemetry.reset()
        // The preset this connection was built with, and the backend that
        // was built, so a perf log says which ran.
        frameTelemetry.recordQuality(server.effectiveVNCQuality)
        frameTelemetry.recordBackend(VNCMacBackendChoice.shortName(of: fresh))
        frameTelemetry.recordMode("")
        fresh.statsSink = frameTelemetry
        // What PlusARD learns about the Mac is kept the moment it is learnt,
        // not at `.connected`: a sign-in whose proof was right and that then
        // failed is remembered too, so the next connection treats the Mac
        // as proved and plain VNC never starts there by itself.
        let builtFor = server
        VNCMacBackendChoice.observeHostRecord(of: fresh) { [weak self] record in
            self?.hostRecordLearnt(record, builtFor: builtFor)
        }
        // The switch is still on: the same buffer, without what the last
        // connection left in it.
        soundBuffer?.clear()
        fresh.sound = soundBuffer
        #endif
        connection = fresh
        // A new connection starts with nothing down on the host (the old
        // one's input went with it), and its mode and displays are its own.
        connectionUpSince = nil
        keptPasswordBack = false
        modeNotice = nil
        bridgeIsPointerSource = false
        #if MESHYY
        mode = nil
        forgetDisplays()
        failureOffersUnencryptedRetry = false
        #endif
        fresh.delegate = self
        state = newState
        fresh.connect()
    }

    /// A connection to `builtFor` learnt the Mac's host record: the saved
    /// monitor keeps it (the store refuses it once the entry has moved to
    /// another address), and so does this session's copy while it names the
    /// same Mac, for the next connection it makes itself (the quiet retry)
    /// and so that the saved entry and this copy stay equal.
    func hostRecordLearnt(_ record: MacHostRecord, builtFor: Server) {
        onHostRecordLearnt?(record, builtFor)
        if server.sharesMacAddress(with: builtFor) {
            server.macHostRecord = record
        }
    }

    /// Resolve the stored credential for the backend's request. An account
    /// login (ARD) wants username + password; classic VNC wants password only
    /// (the server uses just the first 8 characters — surfaced in the connect
    /// form's helper text). A request we have no credential for completes nil
    /// and the resulting auth failure surfaces normally.
    ///
    /// The password of an account is never the answer to a request for a VNC
    /// password. That login proves nothing about the host and protects the
    /// password poorly (DES, eight characters), and a host can ask for it
    /// only because someone on the way took the better methods off its list.
    /// So the monitor's own sign-in method decides, not what the host asks
    /// for (`Server.vncPasswordIsAnAccounts`).
    private func credential(for request: RemoteCredentialRequest) -> RemoteCredential? {
        let password = server.passwordRef.flatMap { passwords.password(for: $0) } ?? ""
        switch request.form {
        case .usernameAndPassword:
            guard !server.username.isEmpty, !password.isEmpty else { return nil }
            return .usernamePassword(username: server.username, password: password)
        case .password:
            guard !server.vncPasswordIsAnAccounts else {
                keptPasswordBack = true
                return nil
            }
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
            // A backend that starts another session inside the same
            // connection (PlusARD's basic session after Standard) reports
            // .connecting with no .disconnected first: the new session has
            // nothing down on the host and its own displays, as a new
            // connection would.
            if state == .connected {
                forgetInput()
                bridgeIsPointerSource = false
                #if MESHYY
                forgetDisplays()
                forgetSound()
                #endif
            }
            if state != .authenticating && state != .reconnecting {
                state = .connecting
            }
        case .connected:
            if connectionUpSince == nil { connectionUpSince = inputClock.now() }
            state = .connected
            #if MESHYY
            updateDisplayChoice()
            updateSound()
            #endif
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

    /// Until the cursor bridge reports on this connection: the bridge
    /// measures the host's real pointer, and a backend's report is a reading
    /// of what it was sent.
    func backend(_ backend: any RemoteDesktopBackend, didMovePointerTo position: CGPoint) {
        guard backend === self.connection, !bridgeIsPointerSource else { return }
        cursorPosition = position
    }

    func backend(_ backend: any RemoteDesktopBackend, didChangeMode mode: RemoteSessionMode) {
        guard backend === self.connection else { return }
        if let notice = mode.notice {
            modeNoticeSerial += 1
            modeNotice = VNCModeNotice(text: notice, serial: modeNoticeSerial)
        } else {
            // What the last one said is over: a host that was tried again
            // because it closed too early has answered.
            modeNotice = nil
        }
        #if MESHYY
        self.mode = mode
        frameTelemetry.recordMode(mode.name + (mode.isEncrypted ? ", encrypted" : ", not encrypted"))
        updateSound()
        #endif
    }

    #if MESHYY
    func backend(_ backend: any RemoteDesktopBackend, didUpdateDisplays displays: [RemoteDisplay], current: UInt32?) {
        guard backend === self.connection else { return }
        self.displays = displays
        currentDisplay = current
        updateDisplayChoice()
    }
    #endif

    private func handleDisconnect(_ error: RemoteBackendError?) {
        // The connection is gone: there is nobody to send a release to.
        forgetInput()
        #if MESHYY
        forgetSound()
        #endif
        if state == .closed { return }
        #if MESHYY
        // Before the state moves: the card reads both at once. Never for an
        // authentication failure, whatever the error says.
        failureOffersUnencryptedRetry = error.map { $0.offersUnencryptedRetry && $0.category != .authentication } ?? false
        #endif
        if VNCErrorMapper.isAuthenticationFailure(error) {
            state = .failed(keptPasswordBack ? VNCErrorMapper.passwordKeptBack : VNCErrorMapper.message(for: error))
        } else if state == .connected, takeQuietRetry() {
            #if MESHYY
            // Beta builds: the same backend as the connection that dropped,
            // not the one Settings may name by now.
            quietRetryBackend = connection.flatMap { dropped in
                VNCMacBackendChoice.rebuilt(like: dropped, for: server)
            }
            #endif
            openConnection(as: .reconnecting)
        } else if error == nil, state == .connected {
            state = .failed("The host closed the connection.")
        } else {
            state = .failed(VNCErrorMapper.message(for: error))
        }
    }

    /// One quiet retry for an established monitor whose connection ends,
    /// whether it broke or the host closed it in an orderly way; a second end
    /// soon after lands on the failure card. False when the retry has been
    /// used.
    private func takeQuietRetry() -> Bool {
        let lasted = connectionUpSince.map { inputClock.now() - $0 } ?? 0
        guard !reconnectAttempted || lasted >= Self.quietRetryRenewal else { return false }
        reconnectAttempted = true
        return true
    }
}

#if MESHYY
extension VNCMonitorSession: VNCSoundSource {
    func playerLetGoOfSound() {
        setSoundOn(false)
    }
}
#endif
