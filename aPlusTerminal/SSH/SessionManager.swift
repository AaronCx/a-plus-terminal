import SwiftUI
import SwiftTerm
import Observation
import Citadel
import WidgetKit

enum SessionState: Equatable {
    case connecting
    case connected
    /// Socket closed (backgrounded too long, network drop, or connect
    /// failure). Reconnect is possible.
    case suspended
    case reconnecting
    case closed

    /// Whether this state counts toward the Live Activity (§4.5). Every
    /// *open* session counts — including `.suspended`, whose socket is gone
    /// but whose app session is still open and reattachable (it renders as
    /// "Paused"). PR #76 excluded `.suspended`, which wound the Activity down
    /// ~60s after backgrounding even though the in-app session persisted as a
    /// reattachable paused card; the Activity must instead end only when the
    /// last session actually closes. Orphan cleanup for a process that dies
    /// while suspended is handled by the staleDate + launch-time reconcile in
    /// `SessionActivityController`, not by dropping paused sessions here.
    var representsOpenSession: Bool { self != .closed }
}

/// One terminal session: owns the SSH connection, the persistent SwiftTerm
/// view (so scrollback survives leaving the screen), and the reconnect logic.
@MainActor
@Observable
final class TerminalSession: Identifiable, Hashable {
    nonisolated let id = UUID()

    nonisolated static func == (lhs: TerminalSession, rhs: TerminalSession) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    let startedAt = Date()
    private(set) var server: Server
    private(set) var state: SessionState = .connecting {
        didSet {
            guard oldValue != state else { return }
            claudeUsage.setConnected(state == .connected)
            onStateChange?()
            // Keepalive runs only while genuinely connected.
            if state == .connected { startKeepalive() } else { stopKeepalive() }
        }
    }
    private(set) var lastError: String?
    /// Set when a (re)connect failed on a host-key mismatch: both
    /// fingerprints plus the full presented key line, so the user can review
    /// and *explicitly* re-pin after a legitimate server reinstall. There is
    /// still no silent-accept path (§4.1); this is review-then-decide only.
    private(set) var hostKeyConflict: (expectedFingerprint: String, presentedFingerprint: String, presentedKey: String)?
    /// SessionManager hook for Live Activity updates (§4.5).
    @ObservationIgnored var onStateChange: (() -> Void)?
    /// Fired when the remote shell ends on its own (the user typed `exit`).
    @ObservationIgnored var onShellExit: (() -> Void)?
    /// The session's single pop-out slot: fired on every output chunk and —
    /// via SessionManager's multicast — on state/agent transitions, while a
    /// PiP surface mirrors this session. Owned by PiPCoordinator; do NOT
    /// repurpose (`onStateChange`/`agentMonitor.onChange` stay reserved for
    /// the Live Activity).
    @ObservationIgnored var pipInvalidate: (() -> Void)?

    let bridge = TerminalBridge()
    let terminalView = TerminalEmulatorView(frame: .zero)
    let claudeUsage = ClaudeUsageSession()
    /// Agent working/waiting heuristic for the Live Activity (§4.5). Built from
    /// the resolved agent candidates — never names an agent in code.
    let agentMonitor: AgentActivityMonitor
    /// Candidate dev-server ports for this session — the output scrape, OSC 8
    /// hyperlinks, and `lsof`/`ss` ground truth, fused. Feeds the preview
    /// sheet's port picker.
    let portDetector = PortDetector()
    /// One-time "enable mouse" hint banner trigger (§4.3).
    var showMultiplexerHint = false

    private(set) var connection = SSHConnection()
    #if MESHYY
    /// The meshyy transport, when the toggle is on and the host has a daemon.
    /// The SSH connection above stays live regardless; this replaces only the pty.
    private(set) var meshyy: MeshyyTransport? {
        didSet {
            // Scroll trace: frames belong to the daemon that sent them. Kept
            // across `rebuilt()` (meshyy is replaced, never nil'd), dropped
            // when meshyy stops carrying the pty — SSH fallback, clean exit,
            // a closed tab — so a later record never reports another
            // transport's far side as this one's.
            if meshyy == nil {
                lastModesFrame = nil
                lastScreenModeFrame = nil
            }
        }
    }
    /// Why meshyy is not carrying this session, when it was asked to.
    private(set) var meshyyUnavailable: String?
    /// True when meshyy is carrying this session's pty — the transport survives a
    /// suspend, so this stays true across the background/foreground cycle and is
    /// what decides whether returning is automatic or a question.
    var usesMeshyy: Bool { meshyy != nil }

    /// A daemon session NAME this tab must resume — set by a notification's
    /// deep link before connect. Names outlive tabs; honored exactly once.
    @ObservationIgnored var requestedMeshyySession: String?

    /// The daemon's current one-tap offer, empty when nothing is waiting.
    /// Rendered as the palette above the accessory bar; labels are from the
    /// agent profile, never from remote output.
    var offeredQuickActions: [MeshyyQuickAction] = []
    /// Why the last palette tap was refused, nil after a success. The refusal
    /// is quiet in the UI by design; the reason must still exist somewhere a
    /// debugger (and a test) can read, or dead buttons ship undiagnosable.
    private(set) var lastQuickActionRefusal: String?

    /// The daemon's read of the agent, when meshyy carries this session.
    /// Ground truth (termios- and alt-screen-aware) where the byte-burst
    /// heuristic is a guess; nil over SSH or before the first event.
    private(set) var daemonAgentStatus: AgentActivityMonitor.Status?
    private(set) var daemonAgentName: String?
    private(set) var daemonAgentID: String?
    #endif

    /// The NAMED agent running here — a profile matched its marker (or the
    /// daemon named it), never the generic "Agent" guess.
    var namedAgentID: String? {
        #if MESHYY
        let id = (usesMeshyy ? daemonAgentID : nil) ?? agentMonitor.detected?.id
        #else
        let id = agentMonitor.detected?.id
        #endif
        guard let id, id != "generic" else { return nil }
        return id
    }

    /// Log-safe agent name: a profile id this app knows. Under meshyy the
    /// id comes from the remote daemon, so one that matches no local
    /// profile logs as "other" — never the remote's string. A custom agent
    /// logs as "custom" (its id carries the name the user typed).
    var agentLogName: String {
        guard let id = namedAgentID else { return speaksProgramStatus ? "osc7501" : "nil" }
        return profiles.agent(id: id) != nil ? AgentProfile.logName(forID: id) : "other"
    }

    /// The app has recognised Claude Code here. Safe to read in a view body,
    /// which `namedAgentID` alone is not: see `agentPresentationRevision`.
    var namesClaudeCode: Bool {
        _ = agentPresentationRevision
        return namedAgentID == "claude-code"
    }

    /// Bumped whenever the monitor's status or latched agent changes. The
    /// monitor is not observable, so without this a row that read the agent
    /// icon/label kept whatever it last drew until something unrelated
    /// redrew it. Read by the `effectiveAgent*` accessors to register the
    /// dependency.
    private(set) var agentPresentationRevision = 0

    func agentPresentationDidChange() {
        agentPresentationRevision &+= 1
    }

    /// Asset name for the detected agent's mascot mark, when one is detected.
    /// A custom agent's name ("agent-custom-…") has no bundled asset; every
    /// renderer resolves it through `CustomAgentIconStore.source`, which
    /// falls back to the user's PNG, then the generic doodle.
    var effectiveAgentIconName: String? {
        _ = agentPresentationRevision
        return namedAgentID.map { "agent-\($0)" }
    }

    /// What the surfaces show: the daemon's read when there is one, the
    /// heuristic otherwise (the SSH path's fallback, per the brief).
    var effectiveAgentStatus: AgentActivityMonitor.Status {
        _ = agentPresentationRevision
        #if MESHYY
        if usesMeshyy, let daemonAgentStatus { return daemonAgentStatus }
        #endif
        return agentMonitor.status
    }
    var effectiveAgentName: String? {
        _ = agentPresentationRevision
        #if MESHYY
        if usesMeshyy, let daemonAgentName { return daemonAgentName }
        #endif
        return agentMonitor.detected?.displayName
    }

    /// Last agent status the funnel noted — bookkeeping and logs only.
    @ObservationIgnored private var alertedAgentStatus: AgentActivityMonitor.Status = .none
    /// An agent signal got through to the user and they have not answered
    /// since.
    @ObservationIgnored private var signalPending = false
    /// True once the user has LOOKED at this session while a signal was
    /// pending — and until they actually answer. The user's report was
    /// notifications for a session they had already checked out and
    /// deliberately not answered. Seeing it is the mute; SENDING INPUT is
    /// what re-arms alerts, because a response is the only signal that the
    /// next ring is news.
    @ObservationIgnored private var currentWaitSeen = false
    /// The last real pty size change or app scene-phase change. Every one of
    /// them makes a TUI repaint, and for a moment afterwards nothing the
    /// session says is about the user — leaving the app dismisses the
    /// keyboard, resizes the pty, and the agent redraws.
    @ObservationIgnored private(set) var lastDisruptionAt: Date?
    /// Signals inside this window after a disruption are dropped.
    static let disruptionQuietPeriod: TimeInterval = 2
    /// The program here answered the OSC 7501 probe's promise with a record:
    /// it announced itself, so it counts as an agent with or without a
    /// marker match.
    @ObservationIgnored private(set) var speaksProgramStatus = false
    /// The one-time "how to get notified" card, raised when Claude Code is
    /// detected and the card has never been ON SCREEN (the flag persists
    /// when it appears — `SessionManager.notificationSetupCardAppeared` — so
    /// a detection in a session the user never opens does not use it up).
    var showNotificationSetupCard = false
    /// Test seam: every write to the pty, and whether it counted as the
    /// user's answer.
    @ObservationIgnored var onSendInput: ((Data, Bool) -> Void)?
    /// Seams for the alert shell, injectable so tests never touch
    /// UNUserNotificationCenter. Defaults post through AgentAlertCenter.
    @ObservationIgnored var postAgentAlert: (AgentAlertPolicy.Trigger) -> Void = { _ in }
    @ObservationIgnored var appIsActive: () -> Bool = {
        UIApplication.shared.applicationState == .active
    }
    /// Asks for notification permission (once per process, in the shell).
    /// A seam so tests can see WHEN it is asked without a system dialog.
    /// Without AGENT_NOTIFY (agent notifications compiled out) it asks nothing:
    /// `AgentAlertCenter.agentDetected()` is compiled out too, so a default
    /// that still called it would not build.
    @ObservationIgnored var requestAlertAuthorization: () -> Void = {
        #if AGENT_NOTIFY
        AgentAlertCenter.shared.agentDetected()
        #endif
    }

    /// Every observed agent-status change funnels here — from the SSH byte
    /// heuristic and from meshyy's daemon events alike. It NEVER posts a
    /// notification. Inferring "needs you" from output timing posted one
    /// every time the user left the app (keyboard dismissal → resize →
    /// repaint burst → quiet → "waiting"), and two rounds of filters on the
    /// guess did not stop it. The heuristic still drives the badge, the
    /// server-row count, the Live Activity and the pop-out chip, where a
    /// wrong guess is cheap; notifications come from `noteAgentSignal`.
    func noteAgentStatus(_ status: AgentActivityMonitor.Status, now: Date = Date()) {
        defer { alertedAgentStatus = status }
        agentAlertLog.debug("note session=\(self.id.logTag, privacy: .public) status=\(status.rawValue, privacy: .public) alerted=\(self.alertedAgentStatus.rawValue, privacy: .public) agent=\(self.agentLogName, privacy: .public) waitSeen=\(self.currentWaitSeen, privacy: .public) wouldPost=false")
        #if DEBUG
        AgentAlertProbe.shared.noteAgent(namedAgentID)
        #endif
        if let agent = namedAgentID {
            noteNamedAgent(agent)
        }
    }

    /// A named agent is running here: the moment notifications become
    /// meaningful, so ask for permission now (once per process), and show
    /// Claude Code users the one setting that makes it ring.
    private func noteNamedAgent(_ agent: String) {
        requestAlertAuthorization()
        #if AGENT_NOTIFY
        // Runs per output chunk: write only on the edge, since an
        // @Observable setter notifies observers even when the value is
        // unchanged and would re-render the terminal screen every chunk.
        if agent == "claude-code", !settings.notificationSetupCardShown,
           !showNotificationSetupCard {
            showNotificationSetupCard = true
        }
        #endif
    }

    /// Why a signal did or did not reach the alert policy.
    enum SignalOutcome: Equatable {
        case forwarded(AgentAlertPolicy.Trigger)
        /// A status update, not a request (7501 working/idle/…).
        case notARequest
        /// No agent evidently running here: a plain shell's BEL is tab
        /// completion or a script's `\a`, even on a server with an agent picked.
        case noAgent
        /// Within the quiet period after a resize or scene-phase change.
        case disruption
        /// The user saw the pending signal and has not answered yet.
        case seenUnanswered

        /// Log-safe: a forwarded trigger by its slug, never its text.
        var logName: String {
            switch self {
            case .forwarded(let trigger): return "forwarded-\(trigger.slug)"
            case .notARequest: return "notARequest"
            case .noAgent: return "noAgent"
            case .disruption: return "disruption"
            case .seenUnanswered: return "seenUnanswered"
            }
        }
    }

    /// The ONLY path to a notification: the program in the terminal said
    /// something meant for the user (BEL, OSC 9/777, OSC 7501). Gates, in
    /// order: a named agent is evidently running (or a 7501 speaker is); no resize or
    /// scene-phase change in the last 2 s; the user has not seen-and-left an
    /// earlier signal unanswered. The policy (floor, app active, pop-out)
    /// gets the last word.
    @discardableResult
    func noteAgentSignal(_ signal: AgentSignal, now: Date = Date()) -> SignalOutcome {
        let outcome = signalOutcome(signal, now: now)
        agentAlertLog.notice("signal session=\(self.id.logTag, privacy: .public) kind=\(signal.logName, privacy: .public) agent=\(self.agentLogName, privacy: .public) outcome=\(outcome.logName, privacy: .public)")
        if case .forwarded(let trigger) = outcome {
            signalPending = true
            postAgentAlert(trigger)
        }
        return outcome
    }

    private func signalOutcome(_ signal: AgentSignal, now: Date) -> SignalOutcome {
        guard let trigger = signal.trigger else { return .notARequest }
        guard agentEvidentlyRunning || speaksProgramStatus else { return .noAgent }
        if let last = lastDisruptionAt, now.timeIntervalSince(last) < Self.disruptionQuietPeriod {
            return .disruption
        }
        guard !currentWaitSeen else { return .seenUnanswered }
        return .forwarded(trigger)
    }

    /// Positive evidence that a named agent is running here NOW — the
    /// notification gate. Naming alone is not enough: an explicit pick is
    /// named before anything runs, so a build script's bell at a bare shell
    /// prompt would have posted "Claude Code wants your attention".
    private var agentEvidentlyRunning: Bool {
        #if MESHYY
        if usesMeshyy, let id = daemonAgentID, id != "generic" { return true }
        #endif
        return agentMonitor.hasRunningAgentEvidence
    }

    /// The program behind the pty is gone (suspend, close, reconnect): forget
    /// what it was — the heuristic's latch and its 7501 announcement alike.
    private func resetAgentDetection() {
        agentMonitor.reset()
        speaksProgramStatus = false
    }

    /// A real pty size change or app scene-phase change (see
    /// `lastDisruptionAt`).
    func noteDisruption(_ reason: String, now: Date = Date()) {
        lastDisruptionAt = now
        agentAlertLog.notice("disruption session=\(self.id.logTag, privacy: .public) reason=\(reason, privacy: .public)")
    }

    /// The session screen is in front of the user's eyes. If a signal is
    /// pending right now, it is officially seen.
    func markViewed() {
        if signalPending {
            currentWaitSeen = true
        }
        agentAlertLog.notice("viewed session=\(self.id.logTag, privacy: .public) pending=\(self.signalPending, privacy: .public) waitSeen=\(self.currentWaitSeen, privacy: .public)")
    }

    #if MESHYY
    /// Answers a palette tap through MeshyyKit's tested gate. Returns whether
    /// the send actually happened — a tap that lands after the prompt moved
    /// on is refused QUIETLY: the palette just goes away, nothing was typed
    /// into whatever the agent went on to do, and no dialog interrupts.
    func performQuickAction(id: String) async -> Bool {
        guard let meshyy else { return false }
        // The tap must name an action that is CURRENTLY offered: a tap is
        // only ever born from a visible button, so if the offer is gone by
        // the time the tap runs, the moment has passed — refuse quietly.
        // MeshyyKit's status gate stays underneath as defense-in-depth; this
        // guard is the one that tracks what the user could actually see.
        guard offeredQuickActions.contains(where: { $0.id == id }) else {
            lastQuickActionRefusal = "the offer was already withdrawn"
            return false
        }
        do {
            try await meshyy.performQuickAction(id: id)
            lastQuickActionRefusal = nil
            currentWaitSeen = false
            signalPending = false
            return true
        } catch {
            lastQuickActionRefusal = "\(error)"
            offeredQuickActions = []
            return false
        }
    }

    /// Everything a freshly adopted transport must be wired to. One place,
    /// because the transport is born in three places (new, resumed,
    /// remembered) and rebuilt in a fourth (reattach) — a callback wired at
    /// two of the four is a bug that looks like a flaky feature.
    private func wire(_ transport: MeshyyTransport) {
        transport.onQuickActions = { [weak self] actions in
            self?.offeredQuickActions = actions
        }
        transport.onAgentStatus = { [weak self] status, id, name in
            guard let self else { return }
            self.daemonAgentStatus = status
            self.daemonAgentID = id
            self.daemonAgentName = name
            self.noteAgentStatus(status)
            self.onStateChange?()   // repaint the rows that show it
        }
        // Scroll trace: frames the pump saw before this wiring (the attach
        // handshake delivers both) are adopted; later ones arrive by callback.
        // Kept on the session so they survive `rebuilt()`.
        if let frame = transport.lastModesFrame,
           frame.at > (lastModesFrame?.at ?? .distantPast) {
            lastModesFrame = frame
        }
        if let frame = transport.lastScreenModeFrame,
           frame.at > (lastScreenModeFrame?.at ?? .distantPast) {
            lastScreenModeFrame = frame
        }
        transport.onModesFrame = { [weak self] active, at in
            self?.lastModesFrame = (active, at)
        }
        transport.onScreenModeFrame = { [weak self] alt, at in
            self?.lastScreenModeFrame = (alt, at)
        }
    }
    private var meshyyPumpTask: Task<Void, Never>?

    // MARK: Scroll trace telemetry (observation only)

    /// When the emulator was last fed bytes, by either pump.
    @ObservationIgnored private(set) var lastInboundBytesAt: Date?
    /// The last `.modes` / `.screenMode` frame from the daemon (meshyy only).
    @ObservationIgnored private(set) var lastModesFrame: (active: Set<Int>, at: Date)?
    @ObservationIgnored private(set) var lastScreenModeFrame: (alt: Bool, at: Date)?
    @ObservationIgnored private var scrollTracer: ScrollGestureTracer?
    /// The store this session's swipes are recorded into (live tests read it).
    @ObservationIgnored private(set) var scrollTraceStoreForTesting: ScrollTraceStore?
    /// The last pty resize a transport was actually handed, and how it went.
    /// A lost resize leaves tmux's pty smaller than the emulator, and wheel
    /// events aimed below tmux's last row are dropped.
    @ObservationIgnored private(set) var lastPtyResize: ScrollTraceContext.PtyResize?

    /// Detached sessions the daemon holds for this server, set while the connect is
    /// parked waiting for the user to choose — drives the survivor picker overlay.
    /// Nil the rest of the time.
    private(set) var meshyySurvivors: [MeshyyTransport.RemoteSession]?
    /// What the user decided about the survivors.
    enum MeshyyChoice {
        case new
        case resume(String)
        /// The tab went away while the picker was up. Nothing to open.
        case abort
    }
    @ObservationIgnored private var meshyyChoice: CheckedContinuation<MeshyyChoice, Never>?
    /// A survivor this tab has chosen but not finished opening. The transport's own
    /// name covers the claim once the bootstrap succeeds; this covers the seconds in
    /// between, so a second tab resolving the same survivor sees it taken.
    private(set) var meshyyPendingClaim: String?
    /// Session names other live tabs are already drawing, injected by the manager.
    /// Used twice: to keep an adopted survivor out of a second tab's picker, and to
    /// re-check at resolve time (two pickers can be up at once).
    @ObservationIgnored var meshyyNamesInUse: @MainActor () -> Set<String> = { [] }
    #endif
    /// The config the winning candidate connected with, so the SSH shell can still be
    /// opened if the meshyy probe comes back empty.
    private var lastCandidateConfig: SSHConnection.Configuration?
    private let keyStore: KeyStore
    private let serverStore: ServerStore
    private let passwords: PasswordStore
    private let settings: AppSettings
    private let profiles: ProfileStore
    private var io: SessionIO?
    /// Visible (read-only) so the SSH-oracle harness can drive real swipes.
    private(set) var scrollBridge: ScrollBridge?
    private var pumpTask: Task<Void, Never>?
    private var reconnectLoop: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    /// Idle keepalive cadence. A foreground PTY with no typing produces no
    /// traffic, so NAT/router idle timeouts AND the server's sshd ClientAlive
    /// check (often only a few minutes) silently drop the connection; we tick
    /// well under that. Citadel exposes no protocol-level keepalive, so this is
    /// app-level — and the liveness ping rides the *existing* PTY channel (a
    /// no-op window-change) rather than a separate exec channel. A separate
    /// exec channel can be server-restricted and, per build-5 on-device
    /// evidence, did not hold the link; the PTY channel is the one the user is
    /// already typing on, so a packet on it is guaranteed to traverse the wire.
    static let defaultKeepaliveInterval: TimeInterval = 25
    /// First tick fires fast so the link is held through the initial idle
    /// window AND `lastMultiplexerTarget` is recorded early — a drop within the
    /// first minute must still reattach to the live session.
    static let defaultFirstKeepaliveDelay: TimeInterval = 10
    /// Multiplexer-target refresh cadence: the first keepalive tick, then
    /// every Nth. The liveness ping is free (it rides the PTY); the target
    /// refresh opens an exec channel, so it runs far less often.
    static let recordEveryNthTick = 4
    /// Overridable in tests for fast, deterministic keepalive assertions.
    var keepaliveInterval = TerminalSession.defaultKeepaliveInterval
    var firstKeepaliveDelay = TerminalSession.defaultFirstKeepaliveDelay
    /// How long a failed reconnect attempt waits for the network path to
    /// return before falling back to plain backoff — long enough to ride out
    /// an elevator or a walk between access points.
    static let defaultPathWaitBudget: TimeInterval = 60
    var pathWaitBudget = TerminalSession.defaultPathWaitBudget
    /// Test seam: replaced in unit tests to simulate path loss/restoration
    /// without a live NWPathMonitor.
    var awaitNetworkPath: (TimeInterval) async -> NetworkPathWaiter.Result = {
        await NetworkPathWaiter.awaitPath(timeout: $0)
    }
    /// Per-candidate connect budget when a server derives several candidate
    /// hosts (discovered ".local" servers). Short on purpose: a dead ".local"
    /// name on LTE must not eat the whole attempt before the VPN-resolvable
    /// bare name gets its turn. Single-candidate servers keep the transport
    /// default (today's behavior, untouched).
    static let defaultCandidateConnectTimeout: TimeInterval = 4
    /// Overridable in tests (same pattern as `keepaliveInterval`).
    var candidateConnectTimeout = TerminalSession.defaultCandidateConnectTimeout
    /// In-memory winner of the last successful candidate walk — reconnects
    /// within this session try it first. Never persisted; reset when the
    /// network path changes (the best candidate likely changed with it).
    private var preferredCandidateHost: String?
    /// One row per candidate actually attempted in the most recent establish
    /// run, in order — a deterministic test seam for candidate ordering and
    /// the per-candidate timeout budget (nil = transport default).
    struct CandidateAttempt: Equatable {
        let host: String
        let timeout: TimeInterval?
    }
    private(set) var lastCandidateAttempts: [CandidateAttempt] = []
    private(set) var lastRequestedSize: (cols: Int, rows: Int)?

    /// Outbound writes (keystrokes, resizes) flow through one FIFO stream
    /// consumed by a single task. Spawning a Task per keystroke gives no
    /// ordering guarantee: fast typing transposes bytes, and the resize burst
    /// during the keyboard-show animation can land out of order, leaving the
    /// server painting an intermediate geometry — corrupted rendering that
    /// starts "the second you type".
    private enum Outbound {
        case data(Data)
        #if MESHYY
        /// Scroll bytes that belong to a scroll-trace record: sent exactly
        /// like `.data`, but the send's outcome is reported to the trace.
        case tracedData(Data, recordID: UUID, enqueuedAt: Date)
        #endif
        case resize(cols: Int, rows: Int)
    }

    private let outboxStream: AsyncStream<Outbound>
    private let outboxContinuation: AsyncStream<Outbound>.Continuation
    private var outboxTask: Task<Void, Never>?

    /// How long a layout-driven grid change waits for the next one before
    /// it reaches the pty. A fold (or the keyboard animating) walks the view
    /// through intermediate sizes; each one sent would make the far side
    /// (shell, tmux, an agent's TUI) reflow and repaint for a size that is
    /// gone a frame later.
    static let layoutResizeDelay: TimeInterval = 0.12
    /// Trailing debounce for `requestLayoutResize`, yielding to the outbox.
    /// Its scheduler is swappable for tests.
    @ObservationIgnored let layoutResizeDebouncer: TrailingDebouncer<(cols: Int, rows: Int)>

    init(server: Server, keyStore: KeyStore, serverStore: ServerStore, passwords: PasswordStore, settings: AppSettings, profiles: ProfileStore) {
        self.server = server
        self.keyStore = keyStore
        self.serverStore = serverStore
        self.passwords = passwords
        self.settings = settings
        self.profiles = profiles
        self.agentMonitor = AgentActivityMonitor(
            candidates: Self.resolveAgentCandidates(server: server, settings: settings, profiles: profiles)
        )
        (outboxStream, outboxContinuation) = AsyncStream.makeStream(of: Outbound.self)
        let outbox = outboxContinuation
        layoutResizeDebouncer = TrailingDebouncer(delay: Self.layoutResizeDelay) { size in
            outbox.yield(.resize(cols: size.cols, rows: size.rows))
        }
        startOutbox()

        let io = SessionIO(session: self)
        self.io = io
        terminalView.terminalDelegate = io
        terminalView.inputAccessoryView = nil
        terminalView.pasteText = { [weak bridge] text in bridge?.paste(text) }
        terminalView.interceptInsert = { [weak bridge] text in
            bridge?.handleInsert(text) ?? false
        }
        bridge.terminalView = terminalView
        bridge.sendData = { [weak self] data in
            self?.sendInput(data)
        }
        registerAgentSignalHandlers()
        // A bare shell prompt means the program that announced itself over
        // OSC 7501 has exited, even if it never sent its root `clear`; a
        // later shell bell is not its.
        agentMonitor.onIdleShellPrompt = { [weak self] in
            self?.speaksProgramStatus = false
        }

        let scrollBridge = ScrollBridge(
            sendData: { [weak self] data in self?.sendInput(data, countsAsResponse: false) },
            wheelBridgeEnabled: { [weak settings] in settings?.scrollWheelBridge ?? true }
        )
        scrollBridge.onModeBTriggered = { [weak self] in
            guard let self, !self.settings.multiplexerHintShown,
                  // Only multiplexers that advertise a mouse-hint command (tmux)
                  // show the banner; zellij/screen/none stay silent.
                  self.resolvedMultiplexer.mouseHintCommand != nil else { return }
            self.settings.multiplexerHintShown = true
            self.showMultiplexerHint = true
        }
        scrollBridge.attach(to: terminalView)
        self.scrollBridge = scrollBridge
    }

    #if MESHYY
    /// Beta builds: the same session, its swipes recorded into `scrollTrace`
    /// (nil records nothing, exactly like the plain init). An overload rather
    /// than a defaulted parameter so App Store candidates carry no trace type.
    convenience init(server: Server, keyStore: KeyStore, serverStore: ServerStore, passwords: PasswordStore, settings: AppSettings, profiles: ProfileStore, scrollTrace: ScrollTraceStore?) {
        self.init(server: server, keyStore: keyStore, serverStore: serverStore, passwords: passwords, settings: settings, profiles: profiles)
        guard let scrollTrace, let scrollBridge else { return }
        let tracer = ScrollGestureTracer(store: scrollTrace) { [weak self] in
            self?.scrollTraceContext()
        }
        scrollBridge.tracer = tracer
        scrollBridge.sendTraced = { [weak self] data, recordID in
            // Same path as sendInput(_, countsAsResponse: false): the
            // FIFO outbox, nothing else.
            self?.outboxContinuation.yield(.tracedData(data, recordID: recordID, enqueuedAt: Date()))
        }
        scrollTracer = tracer
        scrollTraceStoreForTesting = scrollTrace
    }

    /// The session half of a scroll-trace record.
    private func scrollTraceContext() -> ScrollTraceContext {
        var transportState: ScrollTrace.TransportState = switch state {
        case .connected: .connected
        case .connecting, .reconnecting: .reconnecting
        case .suspended, .closed: .dead
        }
        // A tab can sit `.connected` on a sealed meshyy transport (it finished
        // inside establish()'s window-size await, before the pump could react):
        // every byte sent there goes nowhere, so the transport is dead whatever
        // the tab says. `rawSessionState` keeps what the tab said.
        if transportState == .connected, meshyy?.isFinished == true {
            transportState = .dead
        }
        let session: String?
        let sessionSource: ScrollTrace.SessionSource?
        if let name = meshyy?.sessionName {
            (session, sessionSource) = (name, .meshyy)
        } else {
            (session, sessionSource) = (server.lastMultiplexerTarget, .serverLastMultiplexerTarget)
        }
        return ScrollTraceContext(
            tabID: id,
            server: server.name,
            session: session,
            sessionSource: sessionSource,
            transport: usesMeshyy ? .meshyy : .ssh,
            meshyyUnavailableReason: meshyyUnavailable,
            transportState: transportState,
            rawSessionState: String(describing: state),
            meshyyTransportFinished: meshyy?.isFinished,
            lastInboundBytesAt: lastInboundBytesAt,
            lastPtyResize: lastPtyResize,
            // Pong-inclusive (meshyy 0.1.22): an idle healthy session is still
            // answered every heartbeat, so a large age here means the path went
            // silent — the 3-4 s before the heartbeat declares death. Nil over
            // SSH, which has no equivalent signal.
            lastInboundFrameAt: meshyy?.lastInboundFrameAt,
            // Only while meshyy carries the pty (see `meshyy`'s didSet).
            lastModesFrame: meshyy != nil ? lastModesFrame : nil,
            lastScreenModeFrame: meshyy != nil ? lastScreenModeFrame : nil
        )
    }

    /// Uploads a diagnostics export (Settings → Diagnostics) to this server's
    /// SFTP inbox over the session's existing SSH connection. User-initiated
    /// only; returns the remote path. Nothing is typed into the terminal.
    ///
    /// Bounded by `timeout`: under meshyy nothing probes the SSH socket, so
    /// after a network change it can be half-open while the tab says
    /// connected, and SFTP on it would hang until TCP gives up — minutes, at
    /// exactly the moment someone is sending a trace after a dead swipe.
    func uploadDiagnostic(_ data: Data, filename: String, timeout: Duration = .seconds(20)) async throws -> String {
        let connection = self.connection
        return try await DiagnosticUploadRace.run(timeout: timeout) {
            try await connection.uploadToInbox(data, filename: filename)
        }
    }
    #endif

    /// `countsAsResponse: false` marks machine-generated traffic — scroll
    /// wheel events, internal multiplexer commands, focus reports, the
    /// terminal's replies to queries — which must not re-arm notifications:
    /// only the USER answering does.
    func sendInput(_ data: Data, countsAsResponse: Bool = true) {
        if countsAsResponse {
            if currentWaitSeen {
                agentAlertLog.notice("answered session=\(self.id.logTag, privacy: .public) bytes=\(data.count, privacy: .public) — seen-wait mute cleared")
            }
            currentWaitSeen = false
            signalPending = false
            // Output leaves a scrolled-up view where it is, so what the user
            // sends has to bring its effect into view. Typing does that in
            // SwiftTerm; the key bar, Paste and dictation go round that.
            terminalView.showNewestLine()
        }
        onSendInput?(data, countsAsResponse)
        outboxContinuation.yield(.data(data))
    }

    /// The agent-signal escape sequences SwiftTerm does not deliver on iOS.
    /// Registered once: the handlers live on the parser, which survives
    /// `resetToInitialState()` on every (re)connect. They run synchronously
    /// inside `feed`, on the main actor.
    private func registerAgentSignalHandlers() {
        let terminal = terminalView.getTerminal()
        // OSC 777 notify;title;body. SwiftTerm parses it but forwards it to a
        // delegate method the iOS view never implements.
        terminal.registerOscHandler(code: 777) { [weak self] data in
            MainActor.assumeIsolated {
                guard let self, let signal = AgentSignal.parseOSC777(data) else { return }
                self.noteAgentSignal(signal)
            }
        }
        // OSC 9. Installing a handler replaces SwiftTerm's built-in, which
        // only understood 9;4 progress — so progress is parsed here and
        // handed back to the view's public progress API, keeping the bar.
        terminal.registerOscHandler(code: 9) { [weak self, weak terminal] data in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch AgentSignal.parseOSC9(data) {
                case .progress(let report):
                    if let terminal {
                        self.terminalView.progressReport(source: terminal, report: report)
                    }
                case .notification(let message):
                    self.noteAgentSignal(.osc9(message: message))
                case .ignored:
                    break
                }
            }
        }
        // OSC 7501 Program Status. A program only reports after its probe is
        // answered; the answer is the terminal speaking, not the user.
        terminal.registerOscHandler(code: ProgramStatus.oscCode) { [weak self] data in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch ProgramStatus.parse(data) {
                case .probe:
                    agentAlertLog.notice("osc7501 probe answered session=\(self.id.logTag, privacy: .public)")
                    self.sendInput(ProgramStatus.probeReply, countsAsResponse: false)
                case .record(let record):
                    // A root `clear` is the program withdrawing all its
                    // records — it is leaving; a later shell bell is not its.
                    let speaks = !(record.state == .clear && record.id == nil)
                    // It may post without ever matching a profile marker, so
                    // the permission ask cannot wait for a named agent —
                    // unasked, its first `blocked` would be dropped silently.
                    if speaks, !self.speaksProgramStatus {
                        self.requestAlertAuthorization()
                    }
                    self.speaksProgramStatus = speaks
                    self.noteAgentSignal(.programStatus(record))
                case nil:
                    break
                }
            }
        }
    }

    func resize(cols: Int, rows: Int) {
        // Immediate, and newer than any layout resize still waiting in the
        // debounce: drop that one so it cannot land after this and win.
        // (The keepalive's ping resends `lastRequestedSize`, which is that
        // waiting size anyway.)
        layoutResizeDebouncer.cancel()
        // Remember the size even when not connected yet — the PTY may open
        // before the view lays out, and a dropped resize leaves the server
        // rendering 80 columns into a phone-width screen (wrapped/doubled
        // text). `syncWindowSize` replays this after every (re)connect.
        lastRequestedSize = (cols, rows)
        outboxContinuation.yield(.resize(cols: cols, rows: rows))
    }

    /// A grid change from layout (`SessionIO.sizeChanged`). The size is
    /// remembered at once, so a (re)connect or keepalive in the meantime
    /// already sends it, but the outbox gets it only after
    /// `layoutResizeDelay` without a newer one: the latest size always wins
    /// and the intermediate sizes of a fold never reach the pty.
    func requestLayoutResize(cols: Int, rows: Int) {
        lastRequestedSize = (cols, rows)
        layoutResizeDebouncer.submit((cols, rows))
    }

    // MARK: - Attachments (image or file)

    enum AttachmentKind { case image, file }
    /// Drives the transient "Uploading…" indicator in the terminal screen.
    private(set) var isAttaching = false

    /// Uploads a picked image or file to the remote inbox over SFTP (the
    /// existing authenticated session, nowhere else), then types the absolute
    /// remote path — plus a trailing space, no Enter — into the PTY so the user
    /// can wrap it for whichever agent they run. Agent-agnostic by design.
    func attach(_ raw: Data, suggestedName: String, kind: AttachmentKind) async {
        guard state == .connected else { return }
        isAttaching = true
        defer { isAttaching = false }
        do {
            let payload: Data
            let name: String
            switch kind {
            case .image:
                let (data, ext) = ImageNormalizer.normalize(
                    raw, sourceExt: (suggestedName as NSString).pathExtension
                )
                payload = data
                name = "img-\(Self.stamp())-\(Self.shortID()).\(ext)"
            case .file:
                payload = raw
                name = "\(Self.shortID())-\(Self.sanitize(suggestedName))"
            }
            let path = try await connection.uploadToInbox(payload, filename: name)
            // Insert using the resolved agent's template (aider → `/add {path}\n`,
            // everyone else → bare path + space). Ordered via the FIFO outbox.
            let insertion = resolvedAttachAgent?.formatAttachment(path: path)
                ?? Self.formatAttachment(path: path)
            sendInput(Data(insertion.utf8))
        } catch {
            lastError = "Attachment failed: \(error.localizedDescription)"
        }
    }

    /// Default agent-agnostic insertion: bare path + trailing space, no newline.
    static func formatAttachment(path: String) -> String { "\(path) " }

    /// Collapses anything outside a safe, space-free set to `_` so the inserted
    /// path never needs shell quoting; preserves the extension.
    static func sanitize(_ name: String) -> String {
        let ok = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let cleaned = String(name.map { ok.contains($0) ? $0 : "_" })
        return cleaned.isEmpty ? "file" : cleaned
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    private static func shortID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    // MARK: - Localhost preview

    /// The one live port forward, or nil. Deliberately single: the sheet shows
    /// one preview at a time, and making a second forward require tearing the
    /// first down means a listener can never stay bound on the phone behind
    /// the user's back.
    private(set) var previewForward: SSHPortForward?
    /// Surfaced in the preview sheet; nil when the last attempt succeeded.
    var previewError: String?
    /// Set when the terminal reports an OSC 8 hyperlink on a loopback host.
    /// The terminal screen observes this and presents the preview sheet — the
    /// replacement for handing `http://localhost:5173` to Safari, where it
    /// resolves to the *phone* and fails.
    var pendingPreviewPort: Int?

    /// Forward `remotePort` to a loopback listener on this device. Any
    /// existing forward is torn down first (see `previewForward`).
    func startPreview(remotePort: Int) async {
        await stopPreview()
        guard state == .connected else {
            previewError = "Reconnect this session before opening a preview."
            return
        }
        let forward = SSHPortForward(remotePort: remotePort, connection: connection)
        do {
            try await forward.start()
            previewForward = forward
            previewError = nil
        } catch {
            // Leave no half-open listener behind on a failed start.
            await forward.stop()
            previewError = error.localizedDescription
        }
    }

    func stopPreview() async {
        guard let forward = previewForward else { return }
        previewForward = nil
        await forward.stop()
    }

    /// Synchronous teardown for the paths that must not await — the
    /// background-task expiration handler in particular, where any network
    /// I/O is itself the 0x8badf00d kill (see `suspendAbruptly`). Cancelling
    /// a listener and its connections is non-blocking, so this is safe there.
    private func stopPreviewImmediately() {
        guard let forward = previewForward else { return }
        previewForward = nil
        forward.stopImmediately()
    }

    /// Ground truth for the port picker. Runs over the existing exec-channel
    /// helper, on demand only — the preview sheet drives the cadence while it
    /// is visible, and nothing polls in the background.
    /// One listener snapshot. Returns whether a snapshot actually landed, so
    /// the picker can tell "still looking" from "looked, found nothing" —
    /// which it previously could not, and so showed the empty-state text while
    /// the very first check was still in flight.
    ///
    /// The timeout is the other half of that report: an exec channel that
    /// stalls (a busy transport, a half-dead link) never returns, so the poll
    /// loop simply stopped. `runBounded` really ends at its timeout. It asks
    /// nothing more of a host that has left two of these unanswered, and goes
    /// on when they end or, for channels that never opened, after a minute.
    @discardableResult
    func refreshListenerSnapshot(timeout: Duration = .seconds(6)) async -> Bool {
        guard state == .connected else { return false }
        // A megabyte: `netstat -an` of a busy host is long, but not that long.
        guard let output = await connection.runBounded(
            PortDetector.listenerCommand, for: .portPicker, maxBytes: 1 << 20, timeout: timeout
        ) else { return false }
        portDetector.applyListenerSnapshot(output)
        return true
    }

    /// The usage chip's source, for a server the person switched it on for.
    /// `TerminalScreen` runs this while the terminal is on screen.
    func followClaudeUsage() async {
        await claudeUsage.follow {
            self.settings.claudeUsageServers.contains(self.server.id)
        } look: {
            await self.connection.runBounded(
                ClaudeUsageHost.lookCommand,
                for: .usageLook,
                maxBytes: ClaudeUsageHost.maximumAnswerBytes,
                timeout: ClaudeUsageHost.lookTimeout
            )
        } claudeNamed: {
            self.namesClaudeCode
        }
    }

    // MARK: - Profile resolution (per-server override → global default)

    /// Agent candidates fed to the monitor. "auto" → every profile (generic
    /// fallback included); a specific id → just that profile; "none"/unknown
    /// "none" → empty (detection disabled).
    static func resolveAgentCandidates(server: Server, settings: AppSettings, profiles: ProfileStore) -> [AgentProfile] {
        let id = server.agentProfileID ?? settings.defaultAgentProfileID
        switch id {
        case "auto": return profiles.agents
        case "none": return []
        default:
            if let profile = profiles.agent(id: id) { return [profile] }
            return profiles.agents  // unknown id behaves like auto rather than going dark
        }
    }

    /// The multiplexer profile for this session (per-server → default → `none`).
    var resolvedMultiplexer: MultiplexerProfile {
        let id = server.multiplexerProfileID ?? settings.defaultMultiplexerProfileID
        return profiles.multiplexer(id: id)
            ?? profiles.multiplexer(id: "none")
            ?? MultiplexerProfile(id: "none", displayName: "None (raw shell)")
    }

    /// The agent whose attach template to use: in "auto" mode, whichever one was
    /// detected (nil → default template); otherwise the explicitly chosen one.
    private var resolvedAttachAgent: AgentProfile? {
        let id = server.agentProfileID ?? settings.defaultAgentProfileID
        if id == "auto" { return agentMonitor.detected }
        return profiles.agent(id: id)
    }

    /// How a (re)connect should resume the multiplexer.
    enum ReattachIntent {
        case auto              // best-guess, if auto-reattach is on (drop/foreground/retry)
        case session(String)   // attach this exact session (explicit pick)
        case freshShell        // no attach
        case choose            // query live sessions, then attach one / offer a fresh picker
    }

    /// Initial connection for a freshly-opened session: always a fresh shell,
    /// never an auto-reattach. Opening a server is "give me a new terminal";
    /// reattaching is for *resuming* after a drop (the reconnect paths), not for
    /// a deliberate new session. (Otherwise every new session lands in the last
    /// tmux — the "it booted me into session 1/12" bug.)
    /// Single-flight, same contract as the reconnect loop below: open()
    /// starts a connect, and a deep link, a Live Activity tap, or the
    /// foreground auto-resume can each ask again around the same moment. Two
    /// attempt loops racing into the survivor-picker park can resume its
    /// continuation twice — a fatalError, seen live as a crash on tapping an
    /// agent notification. The second caller now awaits the first instead.
    func connect() async {
        if let connectLoop {
            await connectLoop.value
            return
        }
        guard state == .connecting || state == .suspended else { return }
        state = .connecting
        let loop = Task { await attemptLoop(maxAttempts: 1, intent: .freshShell) }
        connectLoop = loop
        defer { connectLoop = nil }
        await loop.value
    }
    @ObservationIgnored private var connectLoop: Task<Void, Never>?

    /// Reconnect contract (§4.1): exponential backoff 0.5s → 1s → 2s.
    /// Single-flight: a dropped channel, the foreground handler, and the retry
    /// button can all request a reconnect around the same moment — running two
    /// loops opens two PTYs that paint over each other on one screen.
    /// Uses the default attach behavior (auto-reattach the best-guess session if
    /// enabled). Used by the drop/foreground/retry paths.
    func reconnect(maxAttempts: Int = 3) async {
        await reconnect(intent: .auto, maxAttempts: maxAttempts)
    }

    /// Reconnect and attach to a *specific* session (or `nil` for a fresh
    /// shell). Used for explicit picks made over a live list.
    func reconnect(attachTo session: String?, maxAttempts: Int = 3) async {
        await reconnect(intent: session.map(ReattachIntent.session) ?? .freshShell, maxAttempts: maxAttempts)
    }

    /// Reconnect, then decide from the *live* session list: attach the only one,
    /// or surface a fresh picker if several exist. The paused card's "Reconnect"
    /// uses this so the choices are never stale (a session closed since the drop
    /// won't appear). Honors the "Auto-reattach multiplexer" master switch — when
    /// it's off, reconnecting lands in a fresh shell and never reattaches.
    func reconnectChoosingSession(maxAttempts: Int = 3) async {
        await reconnect(intent: reattachEnabled ? .choose : .freshShell, maxAttempts: maxAttempts)
    }

    /// The "Auto-reattach multiplexer" setting: the master on/off for the whole
    /// reattach feature (auto on connect/drop AND the paused-card picker).
    var reattachEnabled: Bool { settings.autoReattachMultiplexer }

    /// Count of reconnect runs actually started — a deterministic test seam so
    /// "must not auto-reconnect" assertions don't depend on a fixed sleep.
    private(set) var reconnectAttempts = 0

    private func reconnect(intent: ReattachIntent, maxAttempts: Int) async {
        guard state == .suspended || state == .reconnecting else { return }
        if let reconnectLoop {
            await reconnectLoop.value
            return
        }
        reconnectAttempts += 1
        state = .reconnecting
        let loop = Task { await attemptLoop(maxAttempts: maxAttempts, intent: intent) }
        reconnectLoop = loop
        await loop.value
        reconnectLoop = nil
    }

    /// The best-guess multiplexer session to reattach to — nil when none is
    /// recorded or the active profile can't attach (e.g. the `none` profile).
    var reattachTarget: String? {
        guard let target = server.lastMultiplexerTarget,
              resolvedMultiplexer.attachCommand(target: target) != nil else { return nil }
        return target
    }

    /// Set while connected when several live sessions exist and the user must
    /// pick which to reattach — drives the picker overlay. Always reflects a
    /// fresh `availableSessions` query (no stale entries).
    var reattachChoicePending = false

    /// Attach to a user-picked session over the already-open connection.
    func attachToChosen(_ session: String) {
        reattachChoicePending = false
        guard state == .connected,
              let attach = MultiplexerController.attachCommand(resolvedMultiplexer, target: session) else { return }
        sendInput(Data(attach.utf8))
    }

    /// Dismiss the picker and stay in the plain shell.
    func dismissReattachChoice() { reattachChoicePending = false }

    /// Explicit user decision after reviewing a host-key change on the
    /// conflict sheet: re-pin the exact presented key that was reviewed,
    /// persist it, and reconnect. NEVER called automatically — the only call
    /// site is the destructive confirm button.
    func acceptRotatedHostKey() async {
        guard let conflict = hostKeyConflict else { return }
        server.knownHostKey = conflict.presentedKey
        serverStore.update(server)
        hostKeyConflict = nil
        await reconnectChoosingSession()
    }

    #if DEBUG
    /// Test-only: inject a conflict so accept-path assertions don't need a
    /// live mismatching server.
    func _setHostKeyConflictForTesting(expected: String, presented: String, presentedKey: String) {
        hostKeyConflict = (expected, presented, presentedKey)
    }
    #endif

    /// Cleanly close the socket while backgrounded; tmux survives.
    func suspend() async {
        guard state == .connected else { return }
        pumpTask?.cancel()
        pumpTask = nil
        // Before the socket goes: a forward that outlives its SSHClient leaves
        // a listener bound on the phone with nothing behind it, so every
        // teardown path has to take it down (preview brief §Phase 1).
        await stopPreview()
        #if MESHYY
        // DETACH, not shut down: the daemon keeps holding the pty and its ring buffer
        // keeps filling, so what the shell says while the phone is asleep is still there
        // to replay. Shutting down would end the session, which is what meshyy exists to
        // avoid.
        meshyyPumpTask?.cancel()
        meshyyPumpTask = nil
        await meshyy?.detach()
        #endif
        await connection.disconnect()
        resetAgentDetection()
        state = .suspended
    }

    /// Last-resort suspension for the background-task expiration handler:
    /// mark the session suspended WITHOUT the network teardown.
    /// `connection.disconnect()` is SSH channel teardown — network I/O the
    /// expiration handler must never wait on (a slow handler is exactly the
    /// watchdog kill this exists to avoid). Skipping it is safe: iOS closes
    /// the sockets when it suspends the process, the server-side multiplexer
    /// session survives just as it does after a clean disconnect, and every
    /// reconnect path already tears down the old connection first
    /// (`establish()` disconnects before dialing). Synchronous by design —
    /// never awaits.
    func suspendAbruptly() {
        guard state == .connected else { return }
        pumpTask?.cancel()
        pumpTask = nil
        // Synchronous variant only — cancelling a listener and its connections
        // never blocks, so this respects the handler's no-I/O contract while
        // still not leaking the bind across a suspend.
        stopPreviewImmediately()
        resetAgentDetection()
        state = .suspended
    }

    /// All sessions available to reattach, captured live so the paused card can
    /// offer a picker (we can't query once the socket is gone). Empty for
    /// profiles that can't list/attach (e.g. `none`).
    private(set) var availableSessions: [String] = []

    /// Record the multiplexer session this PTY is attached to (best-guess
    /// auto-reattach target) plus the full session list for the picker. No-op
    /// for the `none` profile.
    private var recordTask: Task<Void, Never>?

    func recordMultiplexerTarget() async {
        // Single-flight (like reconnect): the keepalive tick and the
        // background-grace task can both call this, and each has `await`
        // suspension points where their read-modify-write of `server` would
        // otherwise interleave. Coalesce concurrent callers onto one run.
        if let recordTask {
            await recordTask.value
            return
        }
        let task = Task { await self.performRecordMultiplexerTarget() }
        recordTask = task
        await task.value
        recordTask = nil
    }

    private func performRecordMultiplexerTarget() async {
        guard state == .connected else { return }
        availableSessions = await MultiplexerController.availableSessions(resolvedMultiplexer, on: connection)
        guard let target = await MultiplexerController.currentTarget(resolvedMultiplexer, on: connection) else { return }
        server.lastMultiplexerTarget = target
        serverStore.update(server)
    }

    /// Periodic keepalive + multiplexer-target refresh while connected. The
    /// liveness ping is a no-op window-change on the live PTY channel (see the
    /// keepalive constants); separately, every Nth tick refreshes
    /// `lastMultiplexerTarget` over a side channel so any later reconnect
    /// reattaches to the live session instead of a fresh login shell. Recording
    /// must happen *while still attached* — once the socket drops, the session
    /// reads as detached and can't be identified.
    private func startKeepalive() {
        keepaliveTask?.cancel()
        let interval = keepaliveInterval
        let firstDelay = firstKeepaliveDelay
        keepaliveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(firstDelay))
            var tick = 0
            while !Task.isCancelled {
                guard let self, self.state == .connected else { return }
                tick += 1
                // Liveness ping on the already-open PTY channel: a no-op
                // window-change emits a real SSH packet that resets NAT idle
                // timers and the server's ClientAlive counter, without opening
                // a new channel or injecting visible input. A same-size
                // window-change is a no-op to tmux/readline, so nothing redraws.
                self.sendKeepalivePing()
                // Refresh the multiplexer reattach target on the first tick
                // (a drop within the first minute must still reattach) and
                // every Nth thereafter (~100s at the default cadence). This
                // opens an exec channel — the code previously ran it every
                // 25s while the doc claimed "every Nth tick"; the doc wins.
                if tick == 1 || tick % Self.recordEveryNthTick == 0 {
                    await self.recordMultiplexerTarget()
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// No-op window-change on the live PTY channel — see `startKeepalive`.
    /// Routed through the FIFO outbox so it always targets the current
    /// connection and serializes with any in-flight keystrokes/resizes.
    private func sendKeepalivePing() {
        let size = currentWindowSize()
        resize(cols: size.cols, rows: size.rows)
    }

    private func stopKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = nil
    }

    func close() async {
        // .closed FIRST, before any await: a connect that has not yet reached the
        // survivor picker checks this before parking, and a park that began after
        // this line would otherwise wait on a continuation nobody will ever
        // resume — with a live SSH connection leaked behind it.
        state = .closed
        #if MESHYY
        // A connect already parked on the picker must not outlive its tab.
        chooseMeshyySession(.abort)
        #endif
        pumpTask?.cancel()
        pumpTask = nil
        layoutResizeDebouncer.cancel()
        outboxTask?.cancel()
        outboxContinuation.finish()
        await stopPreview()
        #if MESHYY
        // The user closed the tab, so end the session. Detaching would leave the daemon
        // holding a shell nobody will reattach to, one per closed tab, forever.
        await stopMeshyy(endSession: true)
        #endif
        resetAgentDetection()
        portDetector.reset()
        await connection.disconnect()
    }

    private func attemptLoop(maxAttempts: Int, intent: ReattachIntent) async {
        var delay = 0.5
        for attempt in 1...max(1, maxAttempts) {
            do {
                reattachChoicePending = false
                try await establish()
                // close() can interleave anywhere in establish's awaits. Setting
                // .connected past it would resurrect a tab the manager already
                // discarded — a zombie with a live connection and keepalive. The
                // meshyy teardown here is NOT redundant with close()'s: close()
                // ran while the bootstrap was still in flight and saw meshyy nil,
                // so the transport establish just opened is exactly the one only
                // this line knows about — left alone it keeps a live QUIC attach
                // (and a daemon session pinned "attached") under a dead tab.
                if state == .closed {
                    #if MESHYY
                    await stopMeshyy(endSession: true)
                    #endif
                    await connection.disconnect()
                    return
                }
                state = .connected
                lastError = nil
                hostKeyConflict = nil
                // Make the PTY match the on-screen size before anything
                // (especially a multiplexer attach) draws into it.
                await syncWindowSize()
                await applyReattach(intent)
                return
            } catch is CancellationError {
                // The user closed the tab mid-connect (survivor picker up, or the
                // park guard fired). Not an error, not retryable. The teardown in
                // close() ran, but if it ran while the dial was still in flight it
                // disconnected the PREVIOUS connection object — the one establish
                // assigned afterwards is this loop's to release, or the socket and
                // its server-side login outlive the tab until the app exits.
                await connection.disconnect()
                return
            } catch {
                lastError = error.localizedDescription
                if case SSHConnectionError.hostKeyMismatch(let expected, let presented, let presentedKey) = error {
                    hostKeyConflict = (expected, presented, presentedKey)
                    break  // MITM warning — never retry past it silently
                }
                if attempt < maxAttempts {
                    // Don't burn retries against a dead radio (§4.1): when
                    // the path is down, wait — bounded — for it to come back
                    // and retry immediately with backoff reset. When the path
                    // is already up (a server-side failure), plain backoff
                    // applies exactly as before.
                    switch await awaitNetworkPath(pathWaitBudget) {
                    case .restored:
                        delay = 0.5
                        // The network changed under us (Wi-Fi → LTE, VPN up):
                        // the previous winner is likely the wrong candidate
                        // now, so the next attempt re-runs candidate selection
                        // from the top in derived order.
                        preferredCandidateHost = nil
                    case .alreadySatisfied, .timedOut:
                        try? await Task.sleep(for: .seconds(delay))
                        delay = min(delay * 2, 2.0)
                    }
                    // The user may have closed the session while this loop was
                    // suspended in the gap above — close() does not cancel it,
                    // and the path wait holds a gap open for up to 60s (≈10
                    // minutes across a full run). Bail instead of letting the
                    // next establish() resurrect a torn-down session. `.closed`
                    // is the only bail state: the gap otherwise runs under
                    // .reconnecting (reconnect flow) or .connecting (initial
                    // connect), both of which must keep retrying.
                    if state == .closed { return }
                }
            }
        }
        // A close() that landed mid-loop must win — stomping .closed with
        // .suspended would revive a session the manager already discarded.
        if state != .closed { state = .suspended }
    }

    /// Resume the multiplexer after a (re)connect per `intent`. `.choose` (and a
    /// stale explicit/auto target) consults the *live* session list so the user
    /// never sees or lands in a session that was closed since the drop.
    private func applyReattach(_ intent: ReattachIntent) async {
        #if MESHYY
        // NOTHING to reattach under meshyy. The daemon held the shell the whole
        // time and the transport's own reattach just restored it, scrollback and
        // all — so the multiplexer is already exactly where the user left it.
        //
        // Sending the attach command anyway is not a harmless no-op: it starts
        // ANOTHER multiplexer client inside the session on every reconnect. That
        // is how one server ended up with six tmux clients on one session, and a
        // multiplexer sizes itself to its smallest client, so the extras clamp
        // the terminal for the live one.
        guard meshyy == nil else { return }
        #endif

        func attach(_ session: String) async {
            guard let cmd = MultiplexerController.attachCommand(resolvedMultiplexer, target: session) else { return }
            // Through the outbox, which routes to whichever transport carries the
            // pty. Writing to `connection` directly sent this to the SSH connection
            // — and under meshyy that connection is deliberately opened with NO
            // pty, so the multiplexer attach was swallowed on every meshyy
            // reconnect: the user came back to a bare login shell instead of their
            // session, with nothing logged and nothing to see.
            sendInput(Data(cmd.utf8), countsAsResponse: false)
        }

        switch intent {
        case .freshShell:
            return
        case .session(let s):
            // Explicit pick from a list the user just saw — attach directly.
            await attach(s)
        case .auto:
            guard settings.autoReattachMultiplexer, let target = reattachTarget else { return }
            await attach(target)
        case .choose:
            // Build the picker from a live query so closed sessions never show.
            let live = await MultiplexerController.availableSessions(resolvedMultiplexer, on: connection)
            availableSessions = live
            if live.count == 1, let only = live.first {
                await attach(only)            // unambiguous — just go there
            } else if live.count > 1 {
                reattachChoicePending = true  // let the user pick from the fresh list
            }
            // live empty → stay in the plain shell
        }
    }

    private func establish() async throws {
        let auth: SSHConnection.AuthMethod
        if let keyID = server.keyID {
            do {
                auth = .key(try keyStore.storedPrivateKey(for: keyID))
            } catch {
                // A configured key that won't load (deleted, Keychain failure,
                // decode error) must be reported — not silently downgraded to a
                // password attempt that masks why the key failed.
                throw SessionError.keyUnavailable(error.localizedDescription)
            }
        } else if let ref = server.passwordRef, let password = passwords.password(for: ref) {
            auth = .password(password)
        } else {
            throw SessionError.noCredentials
        }
        pumpTask?.cancel()
        // The forward is bound to the connection we are about to replace.
        await stopPreview()
        await connection.disconnect()

        // ONE SHELL. Which transport carries the terminal is decided here, before any
        // shell exists, and only the winner spawns one.
        #if MESHYY
        let wantsMeshyy = settings.meshyyTransport
        let fresh = try await connectBestCandidate(auth: auth, openShell: !wantsMeshyy)
        #else
        let fresh = try await connectBestCandidate(auth: auth, openShell: true)
        #endif
        connection = fresh
        // Clear whatever the dead PTY left on screen before the new shell and
        // tmux attach repaint — otherwise old and new frames overlay.
        terminalView.getTerminal().resetToInitialState()

        if server.knownHostKey == nil, let presented = await fresh.serverHostKey {
            // TOFU: pin what the server presented on first contact.
            server.knownHostKey = presented
            serverStore.update(server)
        }
        // Re-arm agent detection from a clean slate: a reconnect — or a tmux
        // reattach to a different window — must not inherit the previous
        // shell's working/waiting reading.
        resetAgentDetection()

        #if MESHYY
        await stopMeshyy(endSession: false)
        meshyyUnavailable = nil
        if wantsMeshyy {
            let size = currentWindowSize()
            let result: Result<Void, MeshyyTransport.Unavailable>
            if let existing = meshyy {
                // Reattach keeps consumedOffset, which is what makes the daemon replay
                // what was missed rather than showing a fresh screen. But a transport
                // whose streams have finished — every suspend/detach and every QUIC
                // failure seals them — must be REBUILT around the session first:
                // reattaching the sealed one succeeds on the daemon's side and then
                // delivers the replay into a stream nobody consumes, a terminal that
                // never paints again under a tab that says connected.
                let transport = existing.isFinished ? existing.rebuilt() : existing
                meshyy = transport
                wire(transport)
                result = await transport.reattach(
                    over: fresh, sshHost: server.host, cols: size.cols, rows: size.rows
                )
            } else {
                result = try await openMeshyyChoosingSession(over: fresh, size: size)
            }
            switch result {
            case .success:
                if let transport = meshyy {
                    startMeshyyPump(reading: transport)
                    // Push the CURRENT size now that meshyy exists.
                    //
                    // The outbox routes a resize to meshyy if it is set and to the SSH
                    // connection otherwise — and while the bootstrap is in flight,
                    // meshyy is not set yet and that connection has no pty, so any
                    // resize SwiftTerm reports in that window is thrown at a channel
                    // that cannot take it and is swallowed. The session then keeps
                    // whatever size the handshake carried, for good: `sizeChanged` only
                    // fires when the size CHANGES, so nothing ever corrects it.
                    //
                    // The daemon applies resizes correctly — verified with `stty size`
                    // across a resize — so this is purely about the app not losing one.
                    await syncWindowSize()
                    return
                }
            case .failure(let reason):
                // A link that named a session the daemon no longer holds does
                // NOT fall back: the user tapped a notification about a
                // specific session, and opening any shell under that tap is
                // the silent swap this refusal exists to prevent. Say so and
                // stop.
                if case .linkedSessionGone = reason {
                    meshyy = nil
                    throw SessionError.meshyyLinkGone(reason.errorDescription
                        ?? "That session has ended.")
                }
                // No daemon here, or it refused. Open the SSH shell that was
                // deliberately not opened above. A CONNECT-time decision, not a
                // mid-session switch: still exactly one shell.
                meshyy = nil
                meshyyUnavailable = reason.errorDescription
                guard let config = lastCandidateConfig else {
                    // Cannot open a shell without the config the candidate used, and
                    // pumping a connection that has no pty ends the session instantly —
                    // which the user sees as being bounced straight back to the list.
                    throw SessionError.noCredentials
                }
                try await fresh.openShell(config)
            }
        }
        #endif
        startPump(reading: fresh)
    }

    #if MESHYY
    /// Opens meshyy for a tab that has no transport yet: ask the daemon what it holds,
    /// let the user choose when there is a choice, then open exactly what was chosen.
    ///
    /// The deleted alternative computed a slot from this app's OPEN TABS. The sessions
    /// live on the daemon and outlive both tabs and app launches, so after a force-quit
    /// "new session" resolved to whichever old shell the app had forgotten first — the
    /// user was silently dropped into a different session per tab, which read as
    /// random. The daemon's table is the only truth about what exists, the daemon
    /// itself allocates what is genuinely new, and a surviving session is only ever
    /// entered because the user tapped it.
    private func openMeshyyChoosingSession(
        over fresh: SSHConnection,
        size: (cols: Int, rows: Int)
    ) async throws -> Result<Void, MeshyyTransport.Unavailable> {
        // close() cannot cancel a dial already in flight; it can only mark the tab.
        // Checking here — before the list, not just before the park — keeps a
        // closed tab from allocating a daemon session it will immediately have to
        // tear back down (the attemptLoop guard would catch it, but creating a
        // shell just to kill it is work a race should not get to cause).
        guard state != .closed else { throw CancellationError() }
        let remote: [MeshyyTransport.RemoteSession]
        switch await MeshyyTransport.listGroup(over: fresh, serverID: server.id) {
        case .failure(let reason):
            return .failure(reason)
        case .success(let sessions):
            remote = sessions
        }

        let survivors = MeshyyTransport.offerableSurvivors(in: remote, claimed: meshyyNamesInUse())

        // A deep link named a specific session (a notification tap). It is
        // honored or REFUSED — never silently downgraded to a fresh shell:
        // sessions live on the daemon and outlive tabs, so a link can
        // outlive its session, and opening something else under the user's
        // tap is the slot bug's failure class worn as a convenience.
        if let requested = requestedMeshyySession {
            requestedMeshyySession = nil
            if survivors.contains(where: { $0.name == requested }) {
                return await openRemembered(requested, over: fresh, size: size)
            }
            return .failure(.linkedSessionGone(requested))
        }

        var choice: MeshyyChoice = .new
        // The session this server was last on, if it is still sitting there
        // detached: resume it without asking. That is what "put me back where I
        // was" means after a relaunch, and the picker's whole purpose — not
        // guessing which shell is the user's — is served better by a name the
        // user's own last session wrote down than by a prompt.
        //
        // The picker still appears for everything else: no remembered session, a
        // remembered one that is gone, or other survivors alongside it that the
        // user may have meant instead.
        if let remembered = server.lastMeshyySession,
           survivors.count == 1, survivors[0].name == remembered {
            return await openRemembered(remembered, over: fresh, size: size)
        }
        if !survivors.isEmpty {
            // A close() can land between the SSH connect and this point. Its
            // `.abort` resume has already come and gone, so parking NOW would wait
            // on a continuation nobody will ever resume, holding a leaked SSH
            // connection under a tab that no longer exists. close() sets .closed
            // before anything else precisely so this check is race-free.
            guard state != .closed else { throw CancellationError() }
            meshyySurvivors = survivors
            choice = await withCheckedContinuation { meshyyChoice = $0 }
            meshyySurvivors = nil
        }
        // Two tabs can show pickers offering the same survivor; the first resolve
        // claims it. Re-check here so the second silently gets a fresh session
        // instead of a shared shell — and CLAIM before the awaits below, or the
        // second tab's re-check races straight through the first tab's re-list
        // window and both adopt one shell.
        if case .resume(let name) = choice {
            if meshyyNamesInUse().contains(name) {
                choice = .new
            } else {
                meshyyPendingClaim = name
            }
        }
        defer { meshyyPendingClaim = nil }
        // The other device is the claim this app cannot see: an iPad can adopt the
        // same survivor between this picker appearing and the tap. Ask the daemon
        // once more — one exec on the open connection — and fall back to a fresh
        // session rather than silently sharing a shell across devices.
        if case .resume(let name) = choice {
            if case .success(let now) = await MeshyyTransport.listGroup(
                over: fresh, serverID: server.id
            ), !now.contains(where: { $0.name == name && $0.isResumable }) {
                choice = .new
            }
        }

        let opened: Result<MeshyyTransport, MeshyyTransport.Unavailable>
        switch choice {
        case .abort:
            // The tab was closed while the picker was up. NOT a transport failure:
            // the failure path would open the fallback SSH shell — a stray login on
            // the server under a tab that is already gone.
            throw CancellationError()
        case .new:
            opened = await MeshyyTransport.bootstrapNew(
                over: fresh, serverID: server.id,
                sshHost: server.host, cols: size.cols, rows: size.rows
            )
        case .resume(let name):
            // Already claimed above, synchronously at resolve; the transport's own
            // name carries the claim from success onward (the defer that clears
            // the pending claim runs after `meshyy` is set below).
            opened = await MeshyyTransport.bootstrap(
                resuming: name, over: fresh,
                sshHost: server.host, cols: size.cols, rows: size.rows
            )
        }
        switch opened {
        case .success(let transport):
            meshyy = transport
            wire(transport)
            // Remember it, so the next LAUNCH can come back here without asking.
            // The tab is gone after a force-quit; this is the only thing that
            // survives to say which of a server's sessions was the user's.
            if server.lastMeshyySession != transport.sessionName {
                server.lastMeshyySession = transport.sessionName
                serverStore.update(server)
            }
            return .success(())
        case .failure(let reason):
            return .failure(reason)
        }
    }

    /// Resumes a remembered session directly, with the same claim discipline the
    /// picker path uses.
    private func openRemembered(
        _ name: String, over fresh: SSHConnection, size: (cols: Int, rows: Int)
    ) async -> Result<Void, MeshyyTransport.Unavailable> {
        meshyyPendingClaim = name
        defer { meshyyPendingClaim = nil }
        switch await MeshyyTransport.bootstrap(
            resuming: name, over: fresh,
            sshHost: server.host, cols: size.cols, rows: size.rows
        ) {
        case .success(let transport):
            meshyy = transport
            wire(transport)
            return .success(())
        case .failure(let reason):
            return .failure(reason)
        }
    }

    /// The picker's answer. Safe to call spuriously; only the parked connect listens.
    func chooseMeshyySession(_ choice: MeshyyChoice) {
        meshyyChoice?.resume(returning: choice)
        meshyyChoice = nil
    }

    /// Tears down the meshyy transport without touching the SSH connection.
    ///
    /// `endSession: true` ends the remote shell too — for a tab the user closed. False
    /// only drops the local pump, which a reconnect does before re-attaching.
    private func stopMeshyy(endSession: Bool) async {
        meshyyPumpTask?.cancel()
        meshyyPumpTask = nil
        guard endSession, let transport = meshyy else { return }
        meshyy = nil
        await transport.disconnect()
    }

    /// Reads pty bytes from meshyy into the emulator.
    ///
    /// Deliberately separate from `startPump`: an SSH channel ending means the shell
    /// exited or the transport died, and drives reconnect. meshyy ending means the
    /// resumable transport gave up, and there is no SSH shell behind it — that was the
    /// point — so it is a dropped session like any other.
    private func startMeshyyPump(reading transport: MeshyyTransport) {
        meshyyPumpTask = Task { [weak self] in
            for await chunk in transport.output {
                guard let self, !Task.isCancelled else { return }
                let bytes = [UInt8](chunk)
                self.lastInboundBytesAt = Date()
                self.scrollTracer?.noteInbound(byteCount: bytes.count)
                self.terminalView.feed(byteArray: ArraySlice(bytes))
                self.agentMonitor.observe(bytes)
                // No noteAgentStatus here: under meshyy the daemon's agent
                // events drive the alert funnel — feeding the heuristic too
                // would race two readers of the same shell into double edges.
                self.portDetector.observe(bytes)
                self.pipInvalidate?()
            }
            guard let self, !Task.isCancelled, self.meshyy === transport else { return }
            guard self.state == .connected else { return }
            self.stopPreviewImmediately()
            // The stream ends for two opposite reasons, and only the transport
            // knows which: the user's shell EXITED (a finished session — close
            // the tab, exactly like SSH's clean channel close), or the
            // transport died under a live shell (a drop — win it back).
            // Reconnecting after an exit bootstrapped a brand-new daemon
            // session, so `exit` respawned instead of closing.
            if transport.cleanExitStatus != nil {
                self.meshyy = nil
                // A dead session offers nothing. Leaving the palette up wires
                // a live-looking button to a shell that no longer exists.
                self.offeredQuickActions = []
                // The session this name pointed at is gone; a relaunch must
                // not try to walk back into it.
                if self.server.lastMeshyySession != nil {
                    self.server.lastMeshyySession = nil
                    self.serverStore.update(self.server)
                }
                self.state = .closed
                return
            }
            self.offeredQuickActions = []   // stale until the reattach re-offers
            self.state = .reconnecting
            Task { await self.reconnect(maxAttempts: 10) }
        }
    }
    #endif

    /// Walks the server's candidate hosts in order (last winner first within
    /// this session) and returns the first connection that completes an SSH
    /// handshake under the pinned host key.
    ///
    /// Security rule (non-negotiable): a host-key MISMATCH on a candidate
    /// other than the stored primary host means "wrong machine behind an
    /// untrusted resolver" — that candidate is skipped silently, WITHOUT
    /// recording `hostKeyConflict` or offering the re-pin sheet. The
    /// review-then-re-pin flow (PR #78) stays reserved for the stored primary
    /// host, where it still aborts the walk immediately (never quietly
    /// connect elsewhere past a MITM warning). A first connect with no pinned
    /// key does TOFU on whichever candidate connects first, exactly as today.
    private func connectBestCandidate(
        auth: SSHConnection.AuthMethod,
        openShell: Bool
    ) async throws -> SSHConnection {
        var candidates = server.connectionCandidates
        if let preferred = preferredCandidateHost,
           let index = candidates.firstIndex(of: preferred), index > 0 {
            candidates.remove(at: index)
            candidates.insert(preferred, at: 0)
        }
        // The short per-candidate budget applies only when there is a queue
        // behind the current candidate; a single-candidate (manually-entered)
        // server keeps the transport default exactly as before.
        let perCandidateTimeout: TimeInterval? = candidates.count > 1 ? candidateConnectTimeout : nil
        let size = currentWindowSize()

        lastCandidateAttempts = []
        var firstFailure: Error?
        for candidate in candidates {
            lastCandidateAttempts.append(CandidateAttempt(host: candidate, timeout: perCandidateTimeout))
            var config = SSHConnection.Configuration(
                host: candidate,
                port: server.port,
                username: server.username,
                auth: auth,
                knownHostKey: server.knownHostKey,
                cols: size.cols,
                rows: size.rows
            )
            if let perCandidateTimeout { config.connectTimeout = perCandidateTimeout }

            let fresh = SSHConnection()
            do {
                try await fresh.connect(config, openShell: openShell)
                preferredCandidateHost = candidate
                lastCandidateConfig = config
                return fresh
            } catch {
                if case SSHConnectionError.hostKeyMismatch = error {
                    // Primary host → surface the mismatch for review (PR #78)
                    // and stop the walk. Fallback → skip silently (see doc).
                    if candidate == server.host { throw error }
                    continue
                }
                if firstFailure == nil { firstFailure = error }
            }
        }
        if candidates.count > 1 {
            throw SessionError.allCandidatesFailed(lastCandidateAttempts.map(\.host))
        }
        // Single candidate: rethrow the underlying error untouched — today's
        // behavior and error copy, exactly.
        throw firstFailure ?? SessionError.allCandidatesFailed(candidates)
    }

    /// Best-known terminal dimensions: what the layout last reported, falling
    /// back to the emulator's current grid.
    private func currentWindowSize() -> (cols: Int, rows: Int) {
        if let lastRequestedSize {
            return (max(2, lastRequestedSize.cols), max(2, lastRequestedSize.rows))
        }
        let terminal = terminalView.getTerminal()
        return (max(2, terminal.cols), max(2, terminal.rows))
    }

    /// Replays the real window size after connecting (§4.2 SIGWINCH contract).
    private func syncWindowSize() async {
        let size = currentWindowSize()
        #if MESHYY
        if let meshyy {
            // Under meshyy the SSH connection has no pty, so resizing it alone would
            // send this nowhere — and this call's whole job is making the pty match the
            // screen before a multiplexer draws into it.
            await deliverResize(cols: size.cols, rows: size.rows, via: meshyy, else: connection)
            return
        }
        await deliverResize(cols: size.cols, rows: size.rows, via: nil, else: connection)
        #else
        try? await connection.resize(cols: size.cols, rows: size.rows)
        #endif
    }

    #if MESHYY
    /// Hands a resize to the transport carrying the pty (meshyy if given,
    /// else the SSH connection). Errors are swallowed exactly as before; the
    /// outcome is only remembered for the scroll trace.
    private func deliverResize(
        cols: Int, rows: Int, via meshyy: MeshyyTransport?, else connection: SSHConnection
    ) async {
        var failure: String?
        do {
            if let meshyy {
                try await meshyy.resize(cols: cols, rows: rows)
            } else {
                try await connection.resize(cols: cols, rows: rows)
            }
        } catch {
            failure = String(describing: error)
        }
        lastPtyResize = .init(
            cols: cols, rows: rows, via: meshyy != nil ? .meshyy : .ssh, error: failure, at: Date()
        )
    }
    #endif

    /// Single consumer for all outbound traffic — strict FIFO per session,
    /// always targeting the current connection.
    private func startOutbox() {
        outboxTask = Task { [weak self] in
            guard let self else { return }
            for await item in self.outboxStream {
                guard !Task.isCancelled else { return }
                // Whichever transport is carrying the pty.
                #if MESHYY
                let meshyy = self.meshyy
                #endif
                let connection = self.connection
                switch item {
                case .data(let data):
                    #if MESHYY
                    if let meshyy {
                        try? await meshyy.send(data)
                    } else {
                        try? await connection.send(data)
                    }
                    #else
                    try? await connection.send(data)
                    #endif
                #if MESHYY
                case .tracedData(let data, let recordID, let enqueuedAt):
                    var failure: String?
                    do {
                        if let meshyy {
                            try await meshyy.send(data)
                        } else {
                            try await connection.send(data)
                        }
                    } catch {
                        failure = String(describing: error)
                    }
                    self.scrollTracer?.noteSend(
                        recordID: recordID, via: meshyy != nil ? .meshyy : .ssh, error: failure,
                        enqueuedAt: enqueuedAt
                    )
                #endif
                case .resize(let cols, let rows):
                    #if MESHYY
                    await self.deliverResize(cols: cols, rows: rows, via: meshyy, else: connection)
                    #else
                    try? await connection.resize(cols: cols, rows: rows)
                    #endif
                }
            }
        }
    }

    private func startPump(reading connection: SSHConnection) {
        pumpTask = Task { [weak self] in
            for await chunk in await connection.output {
                guard let self, !Task.isCancelled else { return }
                let bytes = [UInt8](chunk)
                #if MESHYY
                self.lastInboundBytesAt = Date()
                self.scrollTracer?.noteInbound(byteCount: bytes.count)
                #endif
                self.terminalView.feed(byteArray: ArraySlice(bytes))
                self.agentMonitor.observe(bytes)
                self.noteAgentStatus(self.agentMonitor.status)
                // Source A of the preview's port detection. Cheap by
                // construction: it byte-scans for "://" and only then does
                // any String work, so a firehose costs a memchr per chunk.
                self.portDetector.observe(bytes)
                self.pipInvalidate?()
            }
            guard let self, !Task.isCancelled else { return }
            self.channelEnded(connection)
        }
    }

    /// The PTY ended without the user closing the session. A transport error
    /// means a drop — retry patiently enough to ride out a Wi-Fi blip (§4.1).
    /// A clean end means the remote shell exited (`exit`): close the session
    /// like a terminal should, instead of resurrecting the connection.
    private func channelEnded(_ endedConnection: SSHConnection) {
        guard state == .connected else { return }
        // The transport under the forward is gone either way (drop or clean
        // `exit`), so drop the listener now rather than after the reconnect
        // decision below — a bound port with a dead tunnel behind it just
        // hangs the browser.
        stopPreviewImmediately()
        Task {
            var transportError: Error?
            if case .disconnected(let error) = await endedConnection.state {
                transportError = error
            }
            // The user may have closed or suspended this session during the
            // await above; never resurrect a connection they tore down.
            guard state == .connected else { return }
            // A non-zero shell exit surfaces as CommandFailed — still `exit`.
            if let transportError, !(transportError is SSHClient.CommandFailed) {
                state = .reconnecting
                await reconnect(maxAttempts: 10)
            } else {
                state = .closed
                onShellExit?()
            }
        }
    }

    enum SessionError: LocalizedError {
        case noCredentials
        case keyUnavailable(String)
        /// Every candidate host failed — carries the addresses tried, in
        /// order, so the user sees exactly what was attempted.
        case allCandidatesFailed([String])
        #if MESHYY
        /// A deep link named a daemon session that no longer exists. Not a
        /// connection failure — the honest message, with nothing opened.
        case meshyyLinkGone(String)
        #endif

        var errorDescription: String? {
            switch self {
            case .noCredentials:
                return "No credentials are set for this server. Edit the server and pick a key or set a password."
            case .keyUnavailable(let detail):
                return "Couldn't load the configured SSH key (\(detail)). Re-import it in Settings → Manage Keys."
            case .allCandidatesFailed(let hosts):
                return "Tried \(hosts.joined(separator: ", ")) — none reachable."
            #if MESHYY
            case .meshyyLinkGone(let message):
                return message
            #endif
            }
        }
    }
}

/// Strongly-held TerminalViewDelegate (SwiftTerm keeps it weak). SwiftTerm
/// calls these on the main thread.
private final class SessionIO: TerminalViewDelegate {
    weak var session: TerminalSession?

    init(session: TerminalSession) {
        self.session = session
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let payload = Data(data)
        let focus = Self.focusReport(payload)
        if let focus {
            agentAlertLog.notice("focus-\(focus, privacy: .public) report leaving via send")
        }
        MainActor.assumeIsolated {
            guard let session else { return }
            // Focus in/out (mode 1004, sent when the terminal view gains or
            // loses first responder — e.g. every app switch) and SwiftTerm's
            // replies to queries are the terminal talking. Counting them as
            // the user's answer cleared the seen-signal mute on every return
            // to the app. Typing, paste and dictation still count, and so
            // does a mouse report: SwiftTerm writes those through the same
            // emulator path, but a tap on a TUI's option is the user
            // choosing. (Wheel scrolling never gets here — ScrollBridge
            // sends it as non-response itself.)
            let emulatorReply = session.terminalView.isEmulatorWriting && !Self.isMouseReport(payload)
            let machine = focus != nil || emulatorReply
            session.sendInput(payload, countsAsResponse: !machine)
        }
    }

    /// "in"/"out" when `data` is exactly a mode-1004 focus report.
    static func focusReport(_ data: Data) -> String? {
        switch Array(data) {
        case [0x1B, 0x5B, 0x49]: return "in"
        case [0x1B, 0x5B, 0x4F]: return "out"
        default: return nil
        }
    }

    /// A mouse report in any encoding SwiftTerm emits: X10/UTF-8
    /// (`ESC [ M …`), SGR (`ESC [ < …`), urxvt (`ESC [ b;x;y M`). No query
    /// reply has those shapes (DA ends in `c`, cursor position in `R`).
    static func isMouseReport(_ data: Data) -> Bool {
        let bytes = Array(data)
        guard bytes.count >= 3, bytes[0] == 0x1B, bytes[1] == 0x5B else { return false }
        if bytes[2] == 0x4D || bytes[2] == 0x3C { return true }
        guard bytes.last == 0x4D else { return false }
        let body = bytes[2..<(bytes.count - 1)]
        return body.split(separator: 0x3B, omittingEmptySubsequences: false).count == 3
            && body.allSatisfy { $0 == 0x3B || (0x30...0x39).contains($0) }
    }

    /// SwiftTerm calls this only when cols/rows actually change — a real
    /// resize, never the keepalive's same-size ping (that goes straight to
    /// `TerminalSession.resize`). The disruption mark and the probe stay
    /// synchronous; only the pty resize is debounced (`requestLayoutResize`).
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        agentAlertLog.notice("resize \(newCols, privacy: .public)x\(newRows, privacy: .public)")
        MainActor.assumeIsolated {
            #if DEBUG
            AgentAlertProbe.shared.noteResize()
            #endif
            session?.noteDisruption("resize")
            session?.requestLayoutResize(cols: newCols, rows: newRows)
        }
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
    }

    /// An OSC 52 query: the host asks what is on the clipboard. Never told:
    /// the clipboard of a phone holds passwords and one-time codes.
    func clipboardRead(source: TerminalView) -> Data? { nil }

    /// SwiftTerm parses OSC 8 hyperlinks, which Vite and friends emit. A
    /// loopback host is the one case where handing the URL to Safari is
    /// actively wrong: `localhost` on the phone is the phone, not the server
    /// the user is looking at, so the tap has always just failed. Route those
    /// into the preview instead; every other host keeps today's behavior.
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme) else { return }
        MainActor.assumeIsolated {
            guard let host = url.host, PortDetector.isLoopbackHost(host) else {
                UIApplication.shared.open(url)
                return
            }
            guard let session else { return }
            session.portDetector.note(url: url)
            session.pendingPreviewPort = url.port ?? (url.scheme == "https" ? 443 : 80)
        }
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func bell(source: TerminalView) {
        // Claude Code with the terminal_bell channel rings when a permission
        // prompt waits and after a finished turn. Gated like every signal: a
        // plain shell's BEL (tab completion) never reaches the policy.
        agentAlertLog.notice("bell")
        MainActor.assumeIsolated { session?.noteAgentSignal(.bell) }
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// A lookup into the manager's current sessions, never a second registry.
@MainActor
struct ClaudeUsageRouter {
    let settings: AppSettings
    let connectedSession: (UUID) -> ClaudeUsageSession?

    func warningUntil(for id: UUID) -> Date? {
        guard settings.showClaudeUsageInLiveActivity else { return nil }
        return connectedSession(id)?.sample?.activityWarningUntil(at: .now, isEnabled: true)
    }
}

/// Registry of live sessions plus the app-lifecycle choreography: background
/// grace window, clean suspend, foreground reconnect (§4.1).
@MainActor
@Observable
final class SessionManager {
    private(set) var sessions: [TerminalSession] = []

    #if MESHYY
    /// Daemon session names live tabs are drawing right now. What keeps two tabs from
    /// adopting one survivor; the daemon itself keeps "new" sessions distinct.
    private func meshyyNamesInUse() -> Set<String> {
        Set(sessions.compactMap { $0.meshyy?.sessionName })
            .union(sessions.compactMap(\.meshyyPendingClaim))
    }
    #endif

    private let keyStore: KeyStore
    private let serverStore: ServerStore
    private let passwords: PasswordStore
    private let settings: AppSettings
    private let profiles: ProfileStore
    private let activityController = SessionActivityController()
    private var usageRouter: ClaudeUsageRouter {
        ClaudeUsageRouter(settings: settings) { [weak self] id in
            guard let session = self?.session(for: id), session.state == .connected else { return nil }
            return session.claudeUsage
        }
    }
    private let diagnostics: BackgroundExitDiagnostics
    #if MESHYY
    /// On-device swipe trace, shared by every session (nil = not traced).
    /// Set once by the beta-only init overload below.
    @ObservationIgnored private var scrollTrace: ScrollTraceStore?
    #endif
    private var graceTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    /// Safety margin against the background watchdog. While backgrounded, the
    /// sockets are deliberately held open for nearly the entire background
    /// allowance (build-6 intent: a quick app-switch keeps the live session).
    /// But the wind-down itself — `session.suspend()` is SSH channel teardown,
    /// i.e. network I/O, plus the final ActivityKit flush — must NOT run
    /// inside the `beginBackgroundTask` expiration handler: Apple's contract
    /// is that the handler returns fast and calls `endBackgroundTask`
    /// promptly, and a handler that dawdles gets the process killed with
    /// 0x8badf00d. So the manager polls `backgroundTimeRemaining` and starts
    /// the wind-down *proactively* once the remaining allowance drops below
    /// this margin: late enough that the sessions still get the allowance
    /// minus only these ~10s, early enough that suspend + flush comfortably
    /// finish before the watchdog ever looks our way.
    static let windDownSafetyMargin: TimeInterval = 10
    /// Poll cadence for `backgroundTimeRemaining` while parked in the
    /// background — a plain Task.sleep loop, valid for as long as the
    /// background task assertion keeps the process running.
    static let backgroundRemainingPollInterval: TimeInterval = 2

    /// Remaining background allowance. UIApplication's number on device;
    /// injected in tests — the simulator doesn't enforce the watchdog this
    /// margin guards against, so the proactive path must be provable without it.
    @ObservationIgnored var backgroundTimeRemaining: @MainActor () -> TimeInterval = {
        UIApplication.shared.backgroundTimeRemaining
    }
    /// Overridable in tests for fast, deterministic wind-down assertions.
    @ObservationIgnored var windDownPollInterval: TimeInterval = SessionManager.backgroundRemainingPollInterval
    /// Single-flight guard for the wind-down: the proactive poll, the
    /// expiration handler, and a foreground return can race (same discipline
    /// as `graceTask` cancellation). First starter wins; everyone else no-ops.
    @ObservationIgnored private var windDownStarted = false

    /// Budget for the background grace preamble (the per-session multiplexer
    /// target recording below). Recording opens an exec channel per session
    /// with no deadline of its own, so a single stalled channel could
    /// otherwise pin the grace task for the entire background stay. Long
    /// enough for a healthy round-trip, small next to the ~30s allowance.
    /// Overridable in tests for fast, deterministic assertions.
    static let defaultBackgroundPreambleBudget: TimeInterval = 5
    @ObservationIgnored var backgroundPreambleBudget = SessionManager.defaultBackgroundPreambleBudget
    /// Test seam: replaced to simulate a hanging exec channel in the grace
    /// preamble without a wedgeable live server.
    @ObservationIgnored var recordTargetForGrace: (TerminalSession) async -> Void = { session in
        await session.recordMultiplexerTarget()
    }
    /// Test seam: flips true once the grace preamble has finished — or been
    /// abandoned by its budget — i.e. the moment the grace path is unblocked.
    @ObservationIgnored private(set) var gracePreambleFinished = false

    /// Awaits `operation`, but gives up after `seconds` and returns anyway.
    /// The abandoned work is cancelled best-effort (a truly wedged exec
    /// channel ignores cooperative cancellation) and left to finish or die on
    /// its own — the caller must treat the operation as fire-and-forget-safe.
    private static func raceAgainstTimeout(
        seconds: TimeInterval,
        operation: @escaping @MainActor () async -> Void
    ) async {
        final class ResumeOnce: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            func claim() -> Bool {
                lock.withLock {
                    if resumed { return false }
                    resumed = true
                    return true
                }
            }
        }
        let once = ResumeOnce()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let work = Task {
                await operation()
                if once.claim() { continuation.resume() }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                work.cancel()
                if once.claim() { continuation.resume() }
            }
        }
    }

    init(keyStore: KeyStore, serverStore: ServerStore, passwords: PasswordStore, settings: AppSettings, profiles: ProfileStore, diagnostics: BackgroundExitDiagnostics? = nil) {
        self.keyStore = keyStore
        self.serverStore = serverStore
        self.passwords = passwords
        self.settings = settings
        self.profiles = profiles
        self.diagnostics = diagnostics ?? BackgroundExitDiagnostics()
        activityController.usageWarningForSession = usageRouter.warningUntil(for:)
        // Here and not where the button is, so no way to delete a server
        // leaves its consent behind. An open terminal of it is looked at no more.
        serverStore.onRemove = { [weak self] id in
            MainActor.assumeIsolated {
                self?.settings.claudeUsageServers.remove(id)
                self?.claudeUsageServersChanged()
            }
        }
        // A surviving Live Activity from a previous launch must reflect this
        // process's truth (no sessions yet) instead of stale ones (§4.5).
        // The controller adopts one survivor in its init; this zero push then
        // takes the end path on it — the cleanup for an Activity orphaned by
        // a force-quit while suspended, whose sessions no longer exist.
        refreshActivity()
    }

    #if MESHYY
    /// Beta builds: every session this manager opens records its swipes into
    /// `scrollTrace`. An overload rather than a defaulted parameter so App
    /// Store candidates carry no trace type.
    convenience init(keyStore: KeyStore, serverStore: ServerStore, passwords: PasswordStore, settings: AppSettings, profiles: ProfileStore, diagnostics: BackgroundExitDiagnostics? = nil, scrollTrace: ScrollTraceStore?) {
        self.init(keyStore: keyStore, serverStore: serverStore, passwords: passwords, settings: settings, profiles: profiles, diagnostics: diagnostics)
        self.scrollTrace = scrollTrace
    }
    #endif

    @discardableResult
    func open(server: Server) -> TerminalSession {
        #if MESHYY
        let session = TerminalSession(
            server: server,
            keyStore: keyStore,
            serverStore: serverStore,
            passwords: passwords,
            settings: settings,
            profiles: profiles,
            scrollTrace: scrollTrace
        )
        #else
        let session = TerminalSession(
            server: server,
            keyStore: keyStore,
            serverStore: serverStore,
            passwords: passwords,
            settings: settings,
            profiles: profiles
        )
        #endif
        #if MESHYY
        session.meshyyNamesInUse = { [weak self] in self?.meshyyNamesInUse() ?? [] }
        #endif
        #if AGENT_NOTIFY
        // Without AGENT_NOTIFY the seam keeps its no-op default: signals are
        // still parsed and gated (the tests drive them), but nothing reaches
        // AgentAlertCenter, so nothing posts.
        session.postAgentAlert = { [weak self, weak session] trigger in
            guard let self, let session else { return }
            #if MESHYY
            let daemonSessionName = session.meshyy?.sessionName
            #else
            let daemonSessionName: String? = nil
            #endif
            self.alertCenter.agentNeedsYou(
                sessionID: session.id,
                serverID: session.server.id,
                serverName: session.server.name,
                daemonSessionName: daemonSessionName,
                agentName: session.agentMonitor.detected?.displayName,
                trigger: trigger,
                appIsActive: session.appIsActive(),
                pipShowsThisSession: self.pipShowsTerminal(session.id)
            )
        }
        #endif
        session.onStateChange = { [weak self, weak session] in
            self?.refreshActivity()
            // State drives the pop-out's chip too — multicast into the
            // session's PiP slot rather than letting PiP claim this closure.
            session?.pipInvalidate?()
        }
        session.claudeUsage.onChange = { [weak self, weak session] in
            guard let self, let session, session.state == .connected,
                  self.session(for: session.id) != nil else { return }
            self.refreshClaudeUsageActivity()
        }
        session.agentMonitor.onChange = { [weak self, weak session] in
            session?.agentPresentationDidChange()
            self?.refreshActivity()
            session?.pipInvalidate?()
        }
        // A marker can name the agent without any status transition; the
        // row icon and the Live Activity's icon must follow it anyway.
        session.agentMonitor.onDetectedChange = { [weak self, weak session] in
            session?.agentPresentationDidChange()
            self?.refreshActivity()
        }
        session.onShellExit = { [weak self, weak session] in
            guard let self, let session else { return }
            self.sessions.removeAll { $0.id == session.id }
            session.claudeUsage.setConnected(false)
            self.refreshActivity()
            self.pipSessionClosed?(session)
            // Tear the session down like the X button does. Dropping it from
            // the list alone leaks the SSH connection (its socket is never
            // disconnected) and the outbox Task — which holds the session
            // strongly for the life of its never-finished stream — so every
            // natural `exit` would accumulate a leaked session + live socket.
            Task { await session.close() }
        }
        sessions.append(session)
        Task { await session.connect() }
        refreshActivity()
        return session
    }

    /// Wired at app init: a closing session must also end any pop-out that
    /// is mirroring it (a dead session's PiP window would otherwise linger,
    /// frozen on its last frame).
    @ObservationIgnored var pipSessionClosed: ((TerminalSession) -> Void)?

    func close(_ session: TerminalSession) {
        sessions.removeAll { $0.id == session.id }
        session.claudeUsage.setConnected(false)
        Task { await session.close() }
        alertCenter.sessionClosed(session.id)
        refreshActivity()
        pipSessionClosed?(session)
    }

    func closeAll() {
        let closing = sessions
        sessions.removeAll()
        for session in closing {
            session.claudeUsage.setConnected(false)
            Task { await session.close() }
            pipSessionClosed?(session)
        }
        refreshActivity()
    }

    /// Live Activity mirror of the session list (§4.5).
    private func refreshActivity() {
        let summaries = sessions
            // Every open session counts (§4.5), paused ones included — the
            // Activity mirrors open app sessions, not live sockets. A
            // `.closed` session is on its way out of `sessions` this same
            // tick and is the only state that leaves the summary.
            .filter { $0.state.representsOpenSession }
            .map { session -> SessionActivityAttributes.SessionSummary in
                let stateString: String = {
                    switch session.state {
                    case .connected: return "connected"
                    case .connecting: return "connecting"
                    case .reconnecting: return "reconnecting"
                    case .suspended: return "suspended"
                    case .closed: return "closed"
                    }
                }()
                let monitorStatus = session.agentMonitor.status == .none
                    ? nil
                    : session.agentMonitor.status.rawValue
                return SessionActivityAttributes.SessionSummary(
                    id: session.id,
                    name: session.server.name,
                    state: stateString,
                    startedAt: session.startedAt,
                    // Never surface a stale agent label on a session that
                    // isn't currently connected.
                    agentStatus: SessionActivityAttributes.resolvedAgentStatus(
                        sessionState: stateString,
                        monitorStatus: monitorStatus
                    ),
                    agentName: session.agentMonitor.detected?.displayName,
                    // Only carried when the toggle is on: the widget renders
                    // whatever it is handed, so the setting is enforced here.
                    agentIconName: settings.agentMascotIcons
                        ? session.effectiveAgentIconName : nil
                )
            }
        activityController.update(with: summaries)
        // Same summaries, mirrored to the App Group so the home-screen widget
        // can show live sessions. Piggy-backing on this method rather than
        // adding another observer means the widget can never disagree with the
        // Live Activity: one computation, two consumers.
        SessionSnapshotStore.write(summaries)
        WidgetCenter.shared.reloadTimelines(ofKind: LiveSessionsWidgetKind)
    }

    func session(for id: UUID) -> TerminalSession? {
        sessions.first { $0.id == id }
    }

    /// Switched off acts at once, also on a terminal that is not on screen
    /// and on the Live Activity.
    func claudeUsageServersChanged() {
        for session in sessions where !settings.claudeUsageServers.contains(session.server.id) {
            session.claudeUsage.clear()
        }
    }

    func refreshClaudeUsageActivity() {
        // Usage is Activity-only. Keep it out of the file-backed widget
        // snapshots and avoid touching those snapshots on consent or expiry.
        activityController.refreshUsageWarning()
    }

    /// Hold sockets open for *nearly* the entire background allowance iOS
    /// grants (~30s) so a quick app-switch keeps the live session, then close
    /// cleanly — proactively, while there is still comfortably enough time —
    /// once the allowance runs down to `windDownSafetyMargin`. The multiplexer
    /// target is recorded up front so even a forced suspend can reattach. The
    /// session survives the disconnect server-side; the user chooses
    /// reattach-vs-fresh on return.
    ///
    /// Watchdog history: builds 6–26 triggered the whole wind-down FROM the
    /// expiration handler, i.e. network teardown + ActivityKit flush racing
    /// the very deadline the handler announces — structurally 0x8badf00d
    /// bait on device (the simulator never enforces it). The handler is now
    /// a synchronous last resort only.
    /// Seam: true while a pop-out (PiP) window keeps the process running in
    /// the background. While true, the grace/wind-down machinery must NOT
    /// suspend sessions — live monitoring is the feature. Wired to
    /// PiPCoordinator at app init; tests override.
    @ObservationIgnored var pipKeepsProcessAlive: () -> Bool = { false }
    /// Seam: true while an active pop-out is showing THIS session's terminal
    /// — the user is watching that agent, so its alerts are noise. A pop-out
    /// of another session, a preview or a VNC monitor mutes nothing: it only
    /// keeps the app running, which is what lets those alerts arrive at all.
    /// Wired to PiPCoordinator at app init.
    @ObservationIgnored var pipShowsTerminal: (UUID) -> Bool = { _ in false }
    /// Where agent alerts are decided and posted. Tests inject one that
    /// records requests instead of handing them to iOS.
    @ObservationIgnored var alertCenter: AgentAlertCenter = .shared

    func appDidEnterBackground() {
        guard sessions.contains(where: { $0.state == .connected }) else { return }
        windDownStarted = false
        diagnostics.markBackgrounded()
        // A pop-out is up: iOS keeps the process (and its sockets) alive for
        // the PiP window, so no background task or wind-down. If the pop-out
        // ends while still backgrounded, PiPCoordinator re-enters this method
        // and the normal grace window starts then.
        guard !pipKeepsProcessAlive() else { return }
        // A grace cycle is already in flight (double entry via the PiP-stopped
        // path) — starting a second one would overwrite and leak the task and
        // race two wind-down loops.
        guard backgroundTaskID == .invalid else { return }
        // LAST RESORT — should never fire, because the proactive poll below
        // winds down before the allowance expires. If it does fire, it must
        // be fast, synchronous, and end the task immediately (Apple's
        // contract); anything slower is itself the watchdog kill.
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "aplusterminal.session-grace") { [weak self] in
            self?.handleBackgroundTaskExpiration()
        }
        gracePreambleFinished = false
        graceTask = Task { [weak self] in
            guard let self else { return }
            // Record targets immediately, while definitely still attached —
            // but never unbounded: each recording opens an exec channel, and
            // one stalled channel would otherwise pin this preamble (and the
            // session's record single-flight) for the whole background stay.
            // Abandoning a slow refresh is harmless: the keepalive recorded a
            // target recently and records again on the next connected tick,
            // so the reattach guess is at worst slightly stale.
            let budget = self.backgroundPreambleBudget
            let record = self.recordTargetForGrace
            let connected = self.sessions.filter { $0.state == .connected }
            await Self.raceAgainstTimeout(seconds: budget) {
                for session in connected where session.state == .connected {
                    await record(session)
                }
            }
            self.gracePreambleFinished = true
            // Hold the sockets while watching the allowance; wind down
            // proactively once it drops below the safety margin. Cancelled
            // by a foreground return (sockets stay live — the quick-switch
            // window) or preempted by the expiration handler.
            while !Task.isCancelled {
                // Auto-pop-out can engage a beat AFTER backgrounding (the
                // system starts PiP as part of the app switch): hand the
                // background stay over to PiP and relinquish the task.
                if self.pipKeepsProcessAlive() {
                    self.endBackgroundTask()
                    return
                }
                if self.backgroundTimeRemaining() <= Self.windDownSafetyMargin {
                    await self.windDownProactively()
                    return
                }
                try? await Task.sleep(for: .seconds(self.windDownPollInterval))
            }
        }
    }

    /// The setup card is on screen: it has now been shown, for good. Any
    /// other session that also raised it lets it go, so it shows once.
    func notificationSetupCardAppeared(in shown: TerminalSession) {
        settings.notificationSetupCardShown = true
        for session in sessions where session !== shown {
            session.showNotificationSetupCard = false
        }
    }

    /// Every scene-phase change (.active, .inactive, .background) makes the
    /// sessions repaint; agent signals in the next moments are not news.
    func scenePhaseChanged(to phase: String) {
        for session in sessions {
            session.noteDisruption("scene-\(phase)")
        }
    }

    func appWillEnterForeground() {
        // Back within the grace window: sockets are still open, nothing to do.
        graceTask?.cancel()
        graceTask = nil
        endBackgroundTask()
        diagnostics.markForegrounded()
        // The system may have ended the Live Activity while we were suspended
        // (user swipe-dismiss, system cap): the controller's state-stream
        // observer only runs once the process resumes, so reconcile against
        // ActivityKit's ground truth FIRST — a dead handle is dropped, and
        // the refresh below then takes the needsStart path and re-requests
        // the card for the still-open sessions.
        activityController.reconcileExternalEnd()
        for session in sessions { session.claudeUsage.expire() }
        // Push the Activity's stale horizon out — content only goes stale
        // when the process is killed or frozen long enough to stop updating.
        // refreshActivity() coalesces when the session list is unchanged (the
        // common case after a background freeze), so also force a stale-date
        // bump that bypasses that coalescing.
        refreshActivity()
        activityController.refreshStaleHorizon()

        #if MESHYY
        // meshyy sessions resume themselves.
        //
        // The paused card asks a question that only exists over SSH: the shell
        // died with the connection, so the user must choose between reattaching a
        // multiplexer and starting fresh. Under meshyy the daemon held THEIR shell
        // the whole time — same scrollback, same cursor, same running command —
        // so there is nothing to decide and a tap to make. Coming back should just
        // put them back.
        //
        // SSH sessions keep the card: over there the choice is real.
        for session in sessions where session.state == .suspended && session.usesMeshyy {
            Task { await session.reconnect(maxAttempts: 3) }
        }
        #endif
    }

    /// Proactive wind-down, run INSIDE `graceTask` when the remaining
    /// allowance hits the safety margin: suspend sessions cleanly (real SSH
    /// disconnects), flush ActivityKit, then relinquish the background task —
    /// all while there are still ~10s of runway, instead of inside the
    /// expiration handler where this work used to race the watchdog.
    private func windDownProactively() async {
        guard !windDownStarted else { return }
        windDownStarted = true
        diagnostics.markWindDownStarted(trigger: .proactive)
        for session in sessions where session.state == .connected {
            await session.suspend()
        }
        // Each suspend() fires onStateChange → refreshActivity(), whose
        // final push carries the sessions as *paused* (they still count —
        // the app session is open and reattachable) with the hours-long
        // pausedStaleWindow horizon, since nothing runs after iOS
        // suspends us. That mutation must reach ActivityKit before the
        // suspension, or the lock screen keeps claiming connected
        // sessions whose sockets are gone — same flush criticality as
        // PR #76's zero-state wind-down, different final content.
        await activityController.flushActivityUpdates()
        diagnostics.markWindDownCompleted()
        endBackgroundTask()
    }

    /// LAST RESORT — the `beginBackgroundTask` expiration handler. Apple's
    /// contract: be fast and call `endBackgroundTask` promptly; a slow handler
    /// IS the 0x8badf00d kill this redesign eliminates. So this never awaits
    /// anything: it synchronously marks state (`suspendAbruptly` — no network
    /// teardown; iOS closes the sockets with the suspension and reconnect
    /// already handles dead sockets) and ends the task immediately. The
    /// ActivityKit updates enqueued by the state changes are best-effort.
    /// Internal (not private) so the last-resort path is unit-testable —
    /// production's only caller is the expiration handler.
    func handleBackgroundTaskExpiration() {
        graceTask?.cancel()
        graceTask = nil
        // With a pop-out live the allowance never realistically expires; if
        // it somehow does, PiP is what keeps us running — do not kill the
        // monitored sessions, just relinquish the task (fast + synchronous).
        if pipKeepsProcessAlive() {
            endBackgroundTask()
            return
        }
        if !windDownStarted {
            windDownStarted = true
            diagnostics.markWindDownStarted(trigger: .expiration)
        }
        // Also covers an expiration that lands mid-proactive-wind-down: any
        // session the cancelled proactive pass hadn't reached yet is marked
        // suspended here, synchronously; already-suspended ones no-op.
        for session in sessions where session.state == .connected {
            session.suspendAbruptly()
        }
        diagnostics.markWindDownCompleted()
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }
}
