import Foundation
import Observation
import RemoteCore
import UIKit

/// Registry of open VNC monitor sessions plus their app-lifecycle
/// choreography, mirroring SessionManager's contract in miniature: on
/// backgrounding without a live pop-out the monitors disconnect cleanly
/// (VNC has no reattach concept — the user reconnects with one tap), and
/// foregrounding never auto-reconnects.
@MainActor
@Observable
final class VNCMonitorManager {
    private(set) var sessions: [VNCMonitorSession] = []
    /// The monitor currently presented full-screen (fullScreenCover item).
    var presented: VNCMonitorSession?

    private let passwords: PasswordStore
    private let makeConnection: (Server) -> any RemoteDesktopBackend
    /// Resolves the linked SSH server + builds the cursor bridge; seams for
    /// tests. Nil resolver disables bridging entirely.
    private let resolveServer: (UUID) -> Server?
    /// All saved SSH servers (for auto-matching a cursor bridge by host).
    private let sshServers: () -> [Server]
    private let makeBridge: (Server) -> VNCCursorBridge

    /// Keeps what a Mac proved about itself with its monitor, at once
    /// (`ServerStore.saveMacHostRecord`): the entry as the connection used it.
    private let saveHostRecord: (MacHostRecord, Server) -> Void

    /// The clock and the sleep every session's input uses, and the sleep in
    /// `afterReleasingInput`. A seam for tests.
    private let inputClock: VNCInputClock

    /// Mirrors `SessionManager.pipKeepsProcessAlive` — wired at app init.
    @ObservationIgnored var pipKeepsProcessAlive: () -> Bool = { false }

    #if MESHYY
    /// Plays the sound of one of the sessions, the one whose switch is on.
    /// Replaced by tests, before the first session.
    @ObservationIgnored var soundPlayer = VNCSoundPlayer()
    #endif

    init(
        passwords: PasswordStore,
        keyStore: KeyStore? = nil,
        serverStore: ServerStore? = nil,
        makeConnection: ((Server) -> any RemoteDesktopBackend)? = nil,
        makeBridge: ((Server) -> VNCCursorBridge)? = nil,
        sshServers: (() -> [Server])? = nil,
        inputClock: VNCInputClock = .system
    ) {
        self.passwords = passwords
        self.inputClock = inputClock
        self.makeConnection = makeConnection ?? { server in
            #if MESHYY
            // Beta builds: a Mac can have its own backend, chosen in
            // Settings and read anew for every connect a person starts
            // (`VNCMacBackendChoice.backend(for:)`). The session's one quiet
            // retry after a drop does not come here: it rebuilds the backend
            // that dropped.
            return VNCMacBackendChoice.backend(for: server)
            #else
            return VNCBackendFactory.makeBackend(for: server)
            #endif
        }
        self.resolveServer = { [weak serverStore] id in serverStore?.server(for: id) }
        self.saveHostRecord = { [weak serverStore] record, server in
            serverStore?.saveMacHostRecord(record, learntWith: server)
        }
        self.sshServers = sshServers ?? { [weak serverStore] in
            (serverStore?.servers ?? []).filter { $0.kind == .ssh }
        }
        self.makeBridge = makeBridge ?? { [weak keyStore] sshServer in
            guard let keyStore else {
                return VNCCursorBridge { AsyncThrowingStream { $0.finish() } }
            }
            return VNCCursorBridge.forLinkedServer(sshServer, keyStore: keyStore, passwords: passwords)
        }
    }

    /// The SSH server to drive the cursor bridge for this monitor: an
    /// explicit link if set and still valid, otherwise a saved SSH server on
    /// the SAME host (so the physical-mouse cursor "just works" for anyone
    /// who already has the machine saved as an SSH server). `cursorBridge...`
    /// resolving to a deleted/None entry disables the bridge deliberately.
    func cursorBridgeServer(for monitor: Server) -> Server? {
        if let linkID = monitor.cursorBridgeSSHServerID {
            let linked = resolveServer(linkID)
            return (linked?.kind == .ssh) ? linked : nil
        }
        let host = monitor.host.lowercased()
        return sshServers().first { ssh in
            ssh.connectionCandidates.contains { $0.lowercased() == host }
                || monitor.connectionCandidates.contains { $0.lowercased() == ssh.host.lowercased() }
        }
    }

    @discardableResult
    func open(server: Server) -> VNCMonitorSession {
        // Reuse an open monitor only when its captured config is byte-for-byte
        // the saved one — an edited host/port/username must NOT re-present a
        // stale session whose Retry would reconnect with the old values.
        if let existing = sessions.first(where: { $0.server.id == server.id && $0.state.isOpen }) {
            if existing.server == server {
                presented = existing
                return existing
            }
            close(existing)
        }
        let session = VNCMonitorSession(
            server: server,
            passwords: passwords,
            makeConnection: makeConnection,
            inputClock: inputClock
        )
        session.onHostRecordLearnt = saveHostRecord
        #if MESHYY
        session.soundPlayer = soundPlayer
        #endif
        // Cursor bridge: an explicitly linked OR host-matched saved SSH
        // server streams the real pointer position (macOS reports none). The
        // session starts/stops it with its state.
        if let sshServer = cursorBridgeServer(for: server) {
            session.cursorBridge = makeBridge(sshServer)
            session.cursorBridgeSource = sshServer
        }
        sessions.append(session)
        session.connect()
        presented = session
        return session
    }

    /// The edit form saved this monitor. Other edits reach an open monitor
    /// the next time it is opened from the server list (`open(server:)`
    /// replaces a session whose config differs), but a Quality change has to
    /// apply to the monitor that is open now: its session reconnects with the
    /// saved entry (`VNCMonitorSession.reconnect(applying:)`).
    ///
    /// The session then holds the whole entry, so `open(server:)` reuses it
    /// instead of building a fresh one. So the session gets here the bridge a
    /// fresh session would have now: the one built from the SSH server the
    /// saved entry resolves to today, compared with the one its running
    /// bridge was built from (a host or link edit, or an SSH server saved,
    /// edited or deleted since the monitor opened). An unchanged source keeps
    /// the running bridge.
    ///
    /// The two input settings (the pointer mode, "⌘ sends Ctrl") are no part
    /// of the handshake. When they are all that changed, the open monitor
    /// takes them on the connection it has
    /// (`VNCMonitorSession.adoptInputSettings(from:)`), and its entry then
    /// equals the saved one again, so the next `open(server:)` still reuses
    /// it. A Quality change carries them along: the session takes the whole
    /// entry.
    func monitorSaved(_ server: Server) {
        for session in sessions where session.server.id == server.id {
            if session.server.effectiveVNCQuality != server.effectiveVNCQuality {
                session.reconnect(applying: server)
                // After the reconnect: the session is not connected at this
                // point, so a new bridge starts with the next connection, not now.
                let bridgeServer = cursorBridgeServer(for: server)
                if bridgeServer != session.cursorBridgeSource {
                    session.cursorBridge = bridgeServer.map(makeBridge)
                    session.cursorBridgeSource = bridgeServer
                }
            } else if session.server != server, session.server.equalsIgnoringInputSettings(server) {
                session.adoptInputSettings(from: server)
            }
        }
    }

    /// What the edit form's Save does with an edited monitor: store the
    /// entry, then let an open monitor of it pick up a changed Quality or a
    /// changed input setting. One call, so the form cannot store an edit and
    /// skip the open monitor.
    ///
    /// The open monitor gets the entry as stored, not the edit: the store
    /// keeps the Mac host record a connection learnt while the form was open
    /// (`ServerStore.update`), and the next connection needs it.
    func saveEdited(_ server: Server, in store: ServerStore) {
        store.update(server)
        monitorSaved(store.server(for: server.id) ?? server)
    }

    // MARK: Input that must be let go first

    /// How long releases get before the connection they were sent on is
    /// closed: a disconnect does not wait for what is still on its way out.
    /// A choice, not a measurement.
    static let releaseDrain: TimeInterval = 0.1

    /// Releases what is down on `session`'s host, then runs `action` once
    /// the releases have had time to be written, and so has whatever was sent
    /// in the moment before. With nothing down and nothing on its way,
    /// `action` runs at once.
    func afterReleasingInput(of session: VNCMonitorSession, _ action: @escaping @MainActor () -> Void) {
        let released = session.releaseAllInput()
        guard released || session.sentInputJustNow else { return action() }
        let sleep = inputClock.sleep
        Task { @MainActor in
            try? await sleep(Self.releaseDrain)
            action()
        }
    }

    /// The user disconnects a monitor: nothing stays down on its host.
    func disconnect(_ session: VNCMonitorSession) {
        afterReleasingInput(of: session) { [weak self] in
            self?.close(session)
        }
    }

    /// The user picks another Quality on an open monitor: saved like an edit
    /// in the form, so the monitor reconnects with it. Starts from the saved
    /// entry, not from the session's copy, so an edit made elsewhere is not
    /// overwritten.
    func setQuality(_ quality: VNCQuality, for session: VNCMonitorSession, in store: ServerStore) {
        afterReleasingInput(of: session) { [weak self] in
            var entry = store.server(for: session.server.id) ?? session.server
            entry.effectiveVNCQuality = quality
            self?.saveEdited(entry, in: store)
        }
    }

    /// The user picks another pointer mode on an open monitor. Saved, and
    /// taken by the session on the connection it has: the mode is no part of
    /// the handshake, so nothing reconnects.
    func setPointerMode(_ mode: VNCPointerMode, for session: VNCMonitorSession, in store: ServerStore) {
        var entry = store.server(for: session.server.id) ?? session.server
        entry.vncPointerMode = mode
        store.update(entry)
        session.adoptInputSettings(from: entry)
    }

    /// The app stops being active (the application switcher, a call, Control
    /// Centre): every monitor lets go of what is down on its host, at the
    /// earliest moment there is. The connections stay up.
    func appWillResignActive() {
        for session in sessions {
            session.releaseAllInput()
        }
    }

    /// Wired at app init: a closing session must also end any pop-out that
    /// is mirroring it (a dead session's PiP window would otherwise linger).
    @ObservationIgnored var pipSessionClosed: ((VNCMonitorSession) -> Void)?

    func close(_ session: VNCMonitorSession) {
        session.close()
        sessions.removeAll { $0.id == session.id }
        if presented === session {
            presented = nil
        }
        pipSessionClosed?(session)
    }

    func session(for id: UUID) -> VNCMonitorSession? {
        sessions.first { $0.id == id }
    }

    private var graceTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    /// Backgrounded: hold the monitors open briefly (auto-pop-out engages a
    /// beat after backgrounding), then disconnect cleanly under a background
    /// task so iOS never freezes us with sockets half-open. A live pop-out
    /// keeps everything running instead.
    func appDidEnterBackground() {
        // Before the early returns: a monitor that a pop-out keeps alive
        // must not keep a key or a button down either. The connection stays
        // up for the grace window, or for as long as the pop-out lives, so
        // the releases have time to leave.
        appWillResignActive()
        #if MESHYY
        // Before them too: without a pop-out the sound ends now, and not
        // with the grace window.
        soundPlayer.appDidEnterBackground()
        #endif
        guard sessions.contains(where: { $0.state.isActiveConnection }) else { return }
        guard !pipKeepsProcessAlive() else { return }
        // A grace cycle is already in flight (re-entry via the PiP-stopped
        // path) — starting a second one would overwrite and leak the task.
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "aplusterminal.vnc-grace") { [weak self] in
            // Expiration last resort: disconnect() is non-blocking, safe here.
            self?.suspendAllNow()
        }
        graceTask = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(0.5))
                guard let self, !Task.isCancelled else { return }
                if self.pipKeepsProcessAlive() {
                    self.endBackgroundTask()
                    return
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.suspendAllNow()
        }
    }

    func appWillEnterForeground() {
        graceTask?.cancel()
        graceTask = nil
        endBackgroundTask()
        #if MESHYY
        soundPlayer.appWillEnterForeground()
        #endif
        // Deliberately no auto-reconnect (same contract as SSH sessions).
    }

    private func suspendAllNow() {
        graceTask?.cancel()
        graceTask = nil
        for session in sessions {
            session.suspend()
        }
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }
}
