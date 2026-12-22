import ActivityKit
import XCTest
import Citadel
import CryptoKit
import NIOCore
import NIOSSH
@testable import aPlusTerminal

final class MultiplexerControllerTests: XCTestCase {
    private let tmux = MultiplexerProfile(
        id: "tmux", displayName: "tmux",
        listSessionsCommand: "tmux list-sessions -F '#S'",
        attachTemplate: "tmux attach -t {target} || tmux new -s {target}",
        currentTargetCommand: "tmux list-sessions -F '#{session_attached} #{session_activity} #{session_name}' | sort -rnk2 | awk '$1>0{print $3; exit}'",
        mouseHintCommand: "tmux set -g mouse on")

    func testAttachCommandTemplatingClearsThenAttaches() {
        // A leading `clear` wipes the login banner/MOTD before the multiplexer
        // redraws (prevents bleed-in), then runs the templated attach.
        // The target is shell-quoted so a name with spaces/metacharacters stays
        // one literal argument.
        XCTAssertEqual(
            MultiplexerController.attachCommand(tmux, target: "main"),
            "clear 2>/dev/null; tmux attach -t 'main' || tmux new -s 'main'\n")
        let zellij = MultiplexerProfile(id: "zellij", displayName: "zellij", attachTemplate: "zellij attach {target}")
        XCTAssertEqual(MultiplexerController.attachCommand(zellij, target: "work"), "clear 2>/dev/null; zellij attach 'work'\n")
    }

    func testNoneProfileHasNoAttach() {
        let none = MultiplexerProfile(id: "none", displayName: "None")
        XCTAssertNil(MultiplexerController.attachCommand(none, target: "x"))
        XCTAssertNil(none.attachCommand(target: "x"))
    }

    func testFirstTargetParsing() {
        XCTAssertNil(MultiplexerController.firstTarget(fromOutput: ""))
        XCTAssertNil(MultiplexerController.firstTarget(fromOutput: "\n   \n"))
        XCTAssertEqual(MultiplexerController.firstTarget(fromOutput: "main\nwork\n"), "main")
        XCTAssertEqual(MultiplexerController.firstTarget(fromOutput: "  spaced  \n"), "spaced")
    }

    func testDiscoveryCommandAugmentsPathForNonLoginExec() {
        // Regression: target discovery runs over a non-interactive SSH exec
        // channel whose PATH omits Homebrew/Nix/per-user bins, so a bare `tmux`
        // is "command not found" → no target → reattach silently falls back to
        // a fresh shell. The discovery command must prepend a PATH covering the
        // usual multiplexer locations and suppress the binary's stderr.
        let c = try! XCTUnwrap(MultiplexerController.discoveryCommand(tmux))
        XCTAssertTrue(c.contains("/opt/homebrew/bin"), "Apple-Silicon Homebrew path must be on PATH")
        XCTAssertTrue(c.contains("/usr/local/bin"), "Intel Homebrew / common path must be on PATH")
        XCTAssertTrue(c.contains("$HOME/bin"), "per-user bin must be on PATH")
        XCTAssertTrue(c.contains("session_attached"), "must run the profile's attached-session selector")
        XCTAssertTrue(c.contains("2>/dev/null"), "must suppress 'no server' stderr so it can't pollute the target")
        XCTAssertTrue(c.contains("|| true"), "must stay exit-0 when no server/session")

        // A profile with no target command discovers nothing.
        let none = MultiplexerProfile(id: "none", displayName: "None")
        XCTAssertNil(MultiplexerController.discoveryCommand(none))
    }

    func testDiscoverySelectsAttachedNotMostRecent() {
        // The selection (keep *attached* sessions, newest first, take one) lives
        // in the profile's currentTargetCommand shell pipeline — the "reattached
        // to session 4 instead of my session 1" fix. Assert the real command
        // encodes it, rather than re-implementing the logic in the test.
        let command = try! XCTUnwrap(MultiplexerController.discoveryCommand(tmux))
        XCTAssertTrue(command.contains("$1>0"), "must keep only attached sessions (col 1 > 0)")
        XCTAssertTrue(command.contains("sort -rnk2"), "must order by activity, newest first")
        XCTAssertTrue(command.contains("exit"), "must take just the first (the attached, newest) name")
    }
}

@MainActor
final class ProfileStoreTests: XCTestCase {
    func testUserProfilesOverrideBuiltInsByID() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let userURL = dir.appendingPathComponent("profiles.json")
        // A user file that overrides claude-code's name and adds a new agent.
        let json = """
        {"agents":[
          {"id":"claude-code","displayName":"My Claude","detectionMarkers":["claude code"],"attachTemplate":"{path} "},
          {"id":"my-bot","displayName":"My Bot","detectionMarkers":["my-bot"],"attachTemplate":"{path} "}
        ],"multiplexers":[]}
        """
        try json.data(using: .utf8)!.write(to: userURL)

        let store = ProfileStore(userFileURL: userURL)
        XCTAssertEqual(store.agent(id: "claude-code")?.displayName, "My Claude", "user entry overrides built-in by id")
        XCTAssertEqual(store.agent(id: "claude-code")?.builtIn, false)
        XCTAssertNotNil(store.agent(id: "my-bot"), "user entry adds a new agent")
        XCTAssertNotNil(store.multiplexer(id: "tmux"), "bundled tmux still present")
    }

    func testBundledMultiplexersCanListAndAttach() {
        // Guards the shipped profiles.json: every multiplexer that offers a
        // reconnect picker needs both a list and an attach command.
        let store = ProfileStore()
        for id in ["tmux", "screen", "zellij"] {
            let m = store.multiplexer(id: id)
            XCTAssertNotNil(m, "\(id) profile must ship")
            XCTAssertNotNil(m?.listSessionsCommand, "\(id) must list sessions for the picker")
            XCTAssertNotNil(m?.attachTemplate, "\(id) must support attach")
        }
        // `none` is intentionally inert.
        XCTAssertNil(store.multiplexer(id: "none")?.attachTemplate)
    }

    func testAttachTemplatePerAgent() {
        let aider = AgentProfile(id: "aider", displayName: "aider", detectionMarkers: ["aider"], attachTemplate: "/add {path}\n")
        XCTAssertEqual(aider.formatAttachment(path: "/x/y.png"), "/add /x/y.png\n")
        let generic = AgentProfile(id: "generic", displayName: "Agent", detectionMarkers: [], attachTemplate: "{path} ")
        XCTAssertEqual(generic.formatAttachment(path: "/x/y.png"), "/x/y.png ")
    }
}

/// Shell that records everything it receives, so tests can assert on what the
/// app sent after (re)connecting.
final class RecordingShell: ShellDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _received = ""
    private var _windowSizes: [(cols: Int, rows: Int)] = []

    var received: String {
        lock.withLock { _received }
    }

    var windowSizes: [(cols: Int, rows: Int)] {
        lock.withLock { _windowSizes }
    }

    func startShell(
        inbound: AsyncStream<ShellClientEvent>,
        outbound: ShellOutboundWriter,
        context: SSHShellContext
    ) async throws {
        outbound.write("aplusterminal-TEST-READY\n")
        let windowTask = Task { [lock] in
            for await size in context.windowSize {
                lock.withLock { self._windowSizes.append((size.columns, size.rows)) }
            }
        }
        defer { windowTask.cancel() }
        for await event in inbound {
            if case .stdin(let buffer) = event {
                let text = String(buffer: buffer)
                lock.withLock { _received += text }
                // Simulates the remote end dying mid-session (network drop).
                if text.contains("DROP-CHANNEL") { return }
                outbound.write(ByteBuffer(string: text))
            }
        }
    }
}

@MainActor
final class SessionManagerTests: XCTestCase {
    private var server: SSHServer!
    private var shell: RecordingShell!
    private var hostKey: Curve25519.Signing.PrivateKey!
    private var clientKey: Curve25519.Signing.PrivateKey!
    private var port: Int!

    private var keyStore: KeyStore!
    private var serverStore: ServerStore!
    private var settings: AppSettings!
    private var profiles: ProfileStore!
    private var manager: SessionManager!
    private var storedKey: SSHKey!

    override func setUp() async throws {
        try await super.setUp()
        hostKey = Curve25519.Signing.PrivateKey()
        clientKey = Curve25519.Signing.PrivateKey()
        shell = RecordingShell()
        try await startServer()

        let suffix = UUID().uuidString
        keyStore = KeyStore(
            secrets: InMemorySecretStore(),
            metadataURL: FileManager.default.temporaryDirectory.appendingPathComponent("keys-\(suffix).json")
        )
        serverStore = ServerStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(suffix).json")
        )
        let defaults = UserDefaults(suiteName: "SessionManagerTests-\(suffix)")!
        settings = AppSettings(defaults: defaults)
        // Deterministic profiles: tmux multiplexer + generic/claude-code agents.
        profiles = ProfileStore(
            agents: [
                AgentProfile(id: "generic", displayName: "Agent", detectionMarkers: [], attachTemplate: "{path} "),
                AgentProfile(id: "claude-code", displayName: "Claude Code", detectionMarkers: ["claude code"], attachTemplate: "{path} ")
            ],
            multiplexers: [
                MultiplexerProfile(id: "tmux", displayName: "tmux",
                                   attachTemplate: "tmux attach -t {target} || tmux new -s {target}",
                                   currentTargetCommand: "tmux list-sessions -F '#{session_attached} #{session_activity} #{session_name}' | sort -rnk2 | awk '$1>0{print $3; exit}'",
                                   mouseHintCommand: "tmux set -g mouse on"),
                MultiplexerProfile(id: "none", displayName: "None (raw shell)")
            ]
        )
        manager = SessionManager(
            keyStore: keyStore,
            serverStore: serverStore,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            settings: settings,
            profiles: profiles
        )

        // Seed a key whose private bytes are the test client key.
        storedKey = try keyStore.importKey(
            named: "test",
            openSSHPrivateKey: OpenSSHFixture.privateKeyPEM(for: clientKey)
        )
    }

    override func tearDown() async throws {
        manager?.closeAll()
        try? await server?.close()
        try await super.tearDown()
    }

    private func startServer() async throws {
        for attempt in 0..<5 {
            let candidate = port ?? Int.random(in: 30000..<60000)
            do {
                server = try await SSHServer.host(
                    host: "127.0.0.1",
                    port: candidate,
                    hostKeys: [NIOSSHPrivateKey(ed25519Key: hostKey)],
                    authenticationDelegate: SingleKeyAuthDelegate(
                        allowedKey: NIOSSHPrivateKey(ed25519Key: clientKey).publicKey
                    )
                )
                server.enableShell(withDelegate: shell)
                port = candidate
                return
            } catch {
                port = nil
                if attempt == 4 { throw error }
            }
        }
    }

    private func makeServer(lastMultiplexerTarget: String? = nil) -> Server {
        var entry = Server(name: "test", host: "127.0.0.1", port: port, username: "aplusterminal-test", keyID: storedKey.id)
        entry.lastMultiplexerTarget = lastMultiplexerTarget
        serverStore.add(entry)
        return entry
    }

    private func waitFor(
        _ description: String,
        timeout: TimeInterval = 15,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("timed out waiting for \(description)")
    }

    func testOpenSessionConnects() async throws {
        let session = manager.open(server: makeServer())
        XCTAssertEqual(manager.sessions.count, 1)
        try await waitFor("session to connect") { session.state == .connected }
        XCTAssertNotNil(session.server.knownHostKey, "host key should be pinned after first connect")
    }

    /// The port picker stopped for good when the host never answered: its
    /// timeout waited for the command it was there to give up on.
    func testListenerSnapshotGivesUpOnAHostThatNeverAnswers() async throws {
        // This test only: elsewhere commands have to fail at once.
        server.enableExec(withDelegate: ScriptedExec())
        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }
        let begun = Date()
        let landed = await session.refreshListenerSnapshot(timeout: .seconds(1))
        XCTAssertFalse(landed)
        XCTAssertLessThan(Date().timeIntervalSince(begun), 5)
    }

    /// The whole way in the app: the command in the bundle, a real exec
    /// channel, the reader, and the terminal's own reading.
    func testUsageLookFillsTheTerminalsReadingAndSwitchingOffClearsIt() async throws {
        let answer = "P 10 ttys009\nT ttys009\nF 10\ncontext 34\nmodel Sample 5.6\n"
        let exec = ScriptedExec(replies: [ClaudeUsageHost.lookCommand: answer])
        server.enableExec(withDelegate: exec)
        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }

        // Another server is switched on, this one is not: it gets no command.
        settings.claudeUsageServers = [UUID()]
        await session.followClaudeUsage()
        XCTAssertFalse(exec.started.contains(ClaudeUsageHost.lookCommand))
        settings.claudeUsageServers = [session.server.id]

        let looks = Task { await session.followClaudeUsage() }
        defer { looks.cancel() }
        try await waitFor("the first reading") { session.claudeUsage.sample != nil }
        let usage = session.claudeUsage.sample?.presentation(at: .now)
        XCTAssertEqual(usage?.contextUsedPercentage, 34)
        XCTAssertEqual(usage?.modelDisplayName, "Sample 5.6")
        looks.cancel()

        manager.claudeUsageServersChanged()
        XCTAssertNotNil(session.claudeUsage.sample, "Still switched on for this server")
        settings.claudeUsageServers = []
        manager.claudeUsageServersChanged()
        XCTAssertNil(session.claudeUsage.sample)
        XCTAssertFalse(session.claudeUsage.hadReading)
    }

    /// The consent is for a server. It goes with it, and so do the looks at a
    /// terminal of it that is still open.
    func testDeletingAServerTakesItsUsageConsentAndItsReadingAway() async throws {
        let answer = "P 10 ttys009\nT ttys009\nF 10\ncontext 34\n"
        let exec = ScriptedExec(replies: [ClaudeUsageHost.lookCommand: answer])
        server.enableExec(withDelegate: exec)
        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }
        let other = UUID()
        settings.claudeUsageServers = [session.server.id, other]
        let looks = Task { await session.followClaudeUsage() }
        defer { looks.cancel() }
        try await waitFor("the first reading") { session.claudeUsage.sample != nil }

        serverStore.remove(id: session.server.id)
        XCTAssertEqual(settings.claudeUsageServers, [other])
        XCTAssertNil(session.claudeUsage.sample)
        XCTAssertFalse(session.claudeUsage.hadReading)
        XCTAssertEqual(session.state, .connected, "The terminal itself stays open")

        looks.cancel()
        func count() -> Int { exec.started.filter { $0 == ClaudeUsageHost.lookCommand }.count }
        let before = count()
        await session.followClaudeUsage()
        XCTAssertEqual(count(), before)
    }

    func testTOFUPinsHostKeyInStore() async throws {
        let entry = makeServer()
        let session = manager.open(server: entry)
        try await waitFor("session to connect") { session.state == .connected }
        let pinned = serverStore.server(for: entry.id)?.knownHostKey
        XCTAssertEqual(pinned, String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: hostKey).publicKey))
    }

    func testCloseAllRemovesSessions() async throws {
        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }
        manager.closeAll()
        XCTAssertTrue(manager.sessions.isEmpty)
        try await waitFor("session to close") { session.state == .closed }
    }

    func testFreshOpenIsAShellNotAReattach() async throws {
        // Opening a server is "new terminal": even with a recorded target and
        // auto-reattach on, the fresh open must NOT reattach (the "it booted me
        // into session 1/12" bug). Reattach is for resuming after a drop.
        settings.autoReattachMultiplexer = true
        let session = manager.open(server: makeServer(lastMultiplexerTarget: "main"))
        try await waitFor("session to connect") { session.state == .connected }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(shell.received.contains("tmux attach"),
                       "a freshly-opened session must land in a fresh shell, not reattach")
    }

    func testShellExitClosesSessionInsteadOfReconnecting() async throws {
        let session = manager.open(server: makeServer(lastMultiplexerTarget: "main"))
        try await waitFor("session to connect") { session.state == .connected }

        // The shell ending cleanly (the user typed `exit`) must close the
        // session — not resurrect/reattach it.
        session.sendInput(Data("DROP-CHANNEL\n".utf8))
        try await waitFor("session to close after shell exit", timeout: 15) {
            session.state == .closed && self.manager.sessions.isEmpty
        }
        XCTAssertFalse(shell.received.contains("tmux attach"),
                       "a clean shell exit must never trigger a reattach")
    }

    func testReconnectReattachesWhenEnabled() async throws {
        // After a drop, reconnect (.auto) DOES reattach the recorded session
        // when the toggle is on — the resume-after-disconnect behavior.
        settings.autoReattachMultiplexer = true
        let session = manager.open(server: makeServer(lastMultiplexerTarget: "main"))
        try await waitFor("session to connect") { session.state == .connected }
        await session.suspend()
        await session.reconnect(maxAttempts: 1)   // .auto → reattach best guess
        XCTAssertEqual(session.state, .connected)
        try await waitFor("reattach on reconnect") { self.shell.received.contains("tmux attach -t 'main'") }
    }

    func testWindowSizeReplayedAfterConnect() async throws {
        // Regression: a resize that lands before the PTY exists must not be
        // lost — the server otherwise renders at the 80x25 default and the
        // phone shows wrapped/doubled lines.
        let session = manager.open(server: makeServer())
        session.resize(cols: 101, rows: 42)
        try await waitFor("session to connect") { session.state == .connected }
        try await waitFor("window size to reach the shell") {
            self.shell.windowSizes.contains { $0.cols == 101 && $0.rows == 42 }
        }
    }

    func testLayoutResizesReachThePtyDebouncedAndTheLatestWins() async throws {
        // A fold walks the view through intermediate sizes in one burst. The
        // real chain (frame → SwiftTerm grid → SessionIO.sizeChanged →
        // requestLayoutResize → outbox) must send the pty only the size it
        // settles on, and must send it.
        let session = manager.open(server: makeServer())
        // Nothing but layout resizes the pty here.
        session.firstKeepaliveDelay = 3600
        session.keepaliveInterval = 3600
        try await waitFor("session to connect") { session.state == .connected }

        let view = session.terminalView
        func grid() -> (cols: Int, rows: Int) { (view.getTerminal().cols, view.getTerminal().rows) }
        var passed: [(cols: Int, rows: Int)] = []
        for height in [700.0, 560, 480] {
            view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
            view.layoutIfNeeded()
            passed.append(grid())
        }
        let settled = grid()
        passed.removeLast()
        XCTAssertEqual(Set(passed.map(\.rows)).count, 2, "the burst did not change the grid at each step")

        try await waitFor("the settled size to reach the pty") {
            self.shell.windowSizes.last.map { $0 == settled } ?? false
        }
        let sent = shell.windowSizes
        for size in passed {
            XCTAssertFalse(sent.contains { $0 == size },
                           "an intermediate size \(size) reached the pty: \(sent)")
        }
    }

    func testForegroundDoesNotAutoReconnectSuspendedSession() async throws {
        // New contract: a session paused in the background is NOT auto-revived
        // on foreground — the user is offered a reattach-vs-fresh choice (the
        // paused card), so it must stay suspended until they pick.
        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }

        await session.suspend()
        XCTAssertEqual(session.state, .suspended)

        manager.appWillEnterForeground()
        // Deterministic: foreground drives no reconnect, so the counter stays 0
        // (no fixed sleep needed to "prove the negative").
        XCTAssertEqual(session.reconnectAttempts, 0, "foreground must not auto-reconnect")
        XCTAssertEqual(session.state, .suspended, "must wait for the user's reconnect choice")

        // Explicitly choosing reconnect brings it back.
        await session.reconnect(attachTo: nil, maxAttempts: 1)
        XCTAssertEqual(session.state, .connected)
        XCTAssertEqual(session.reconnectAttempts, 1, "exactly the one explicit reconnect ran")
    }

    func testAutoReattachToggleOffSkipsReattachOnReconnect() async throws {
        // Master switch off → even a reconnect (.auto) must NOT reattach.
        settings.autoReattachMultiplexer = false
        let session = manager.open(server: makeServer(lastMultiplexerTarget: "main"))
        try await waitFor("session to connect") { session.state == .connected }
        XCTAssertFalse(session.reattachEnabled, "toggle off → reattach disabled")
        await session.suspend()
        await session.reconnect(maxAttempts: 1)   // .auto, but toggle off
        XCTAssertEqual(session.state, .connected)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(shell.received.contains("tmux attach"),
                       "with auto-reattach off, reconnect must not reattach")
    }

    func testReconnectFreshShellSkipsReattach() async throws {
        settings.autoReattachMultiplexer = true
        let session = manager.open(server: makeServer(lastMultiplexerTarget: "main"))
        try await waitFor("session to connect") { session.state == .connected }
        await session.suspend()
        // Explicit "fresh shell" reconnect must not reattach.
        await session.reconnect(attachTo: nil, maxAttempts: 1)
        XCTAssertEqual(session.state, .connected)
        XCTAssertFalse(shell.received.contains("tmux attach"),
                       "fresh-shell reconnect must not reattach the multiplexer")
    }

    func testReconnectAttachesToTheChosenSession() async throws {
        // The picker passes an explicit session — reconnect must attach to THAT
        // one, not the recorded best-guess (the multi-session fix). Auto-reattach
        // off so the only attach in the transcript is the explicit pick.
        settings.autoReattachMultiplexer = false
        let session = manager.open(server: makeServer(lastMultiplexerTarget: "main"))
        try await waitFor("session to connect") { session.state == .connected }
        await session.suspend()

        await session.reconnect(attachTo: "other", maxAttempts: 1)
        XCTAssertEqual(session.state, .connected)
        try await waitFor("attach to the chosen session") {
            self.shell.received.contains("tmux attach -t 'other'")
        }
        XCTAssertFalse(self.shell.received.contains("tmux attach -t 'main'"),
                       "must attach to the picked session, not the best-guess")
    }

    // MARK: - Host-key rotation review (explicit re-pin)

    /// Credential-less server with a pinned key: the auto-connect fails fast
    /// on `noCredentials` and lands `.suspended`, giving a session on which
    /// the accept path can be exercised without a live mismatching server.
    private func makeCredentiallessServer(knownHostKey: String) -> Server {
        let entry = Server(name: "pinned", host: "127.0.0.1", port: port,
                           username: "aplusterminal-test", knownHostKey: knownHostKey)
        serverStore.add(entry)
        return entry
    }

    func testHostKeyMismatchRecordsConflictOnSession() async throws {
        // Pin an impostor key so the real test server mismatches: the session
        // must record the conflict — both fingerprints plus the exact
        // presented key line — and stop retrying.
        let impostorLine = String(
            openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey()).publicKey
        )
        let entry = Server(name: "test", host: "127.0.0.1", port: port,
                           username: "aplusterminal-test", keyID: storedKey.id,
                           knownHostKey: impostorLine)
        serverStore.add(entry)
        let session = manager.open(server: entry)
        try await waitFor("mismatch to suspend the session") { session.state == .suspended }

        let conflict = try XCTUnwrap(session.hostKeyConflict, "mismatch must record the conflict for review")
        XCTAssertEqual(conflict.presentedKey,
                       String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: hostKey).publicKey),
                       "the recorded presented key must be the server's exact line")
        XCTAssertNotEqual(conflict.expectedFingerprint, conflict.presentedFingerprint)
        XCTAssertEqual(serverStore.server(for: entry.id)?.knownHostKey, impostorLine,
                       "a mismatch alone must never touch the pinned key")
    }

    func testAcceptRotatedHostKeyRePinsExactlyTheReviewedKey() async throws {
        let entry = makeCredentiallessServer(knownHostKey: "ssh-ed25519 OLD")
        let session = manager.open(server: entry)
        try await waitFor("credential-less connect to fail fast") { session.state == .suspended }

        session._setHostKeyConflictForTesting(
            expected: "SHA256:old", presented: "SHA256:new",
            presentedKey: "ssh-ed25519 NEWKEYLINE")
        await session.acceptRotatedHostKey()

        XCTAssertNil(session.hostKeyConflict, "accept must clear the conflict")
        XCTAssertEqual(serverStore.server(for: entry.id)?.knownHostKey, "ssh-ed25519 NEWKEYLINE",
                       "accept must pin exactly the reviewed presented key — nothing re-fetched")
        // The reconnect kicked off by accept fails fast on the credential-less
        // fixture and settles back to suspended.
        XCTAssertEqual(session.state, .suspended)
    }

    func testAcceptWithoutConflictIsANoOp() async throws {
        let originalPinnedLine = "ssh-ed25519 ORIGINALPIN"
        let entry = makeCredentiallessServer(knownHostKey: originalPinnedLine)
        let session = manager.open(server: entry)
        try await waitFor("credential-less connect to fail fast") { session.state == .suspended }

        let attemptsBefore = session.reconnectAttempts
        await session.acceptRotatedHostKey()

        XCTAssertEqual(serverStore.server(for: entry.id)?.knownHostKey, originalPinnedLine,
                       "no conflict → the pinned key must be untouched")
        XCTAssertEqual(session.reconnectAttempts, attemptsBefore,
                       "no conflict → accept must not trigger a reconnect")
    }

    // MARK: - Candidate-host fallback (discovered servers over VPN/LTE)

    /// 127.0.0.2 is loopback too (127/8 routes to lo0 on Darwin) but nothing
    /// listens there, so a connect is refused instantly — a fast, hermetic
    /// "dead primary host" fixture.
    private static let deadPrimaryHost = "127.0.0.2"

    private func makeMultiCandidateServer(knownHostKey: String? = nil) -> Server {
        let entry = Server(name: "test", host: Self.deadPrimaryHost, port: port,
                           username: "aplusterminal-test", keyID: storedKey.id,
                           knownHostKey: knownHostKey, lastKnownAddress: "127.0.0.1")
        serverStore.add(entry)
        return entry
    }

    func testFallbackCandidateConnectsWhenPrimaryIsDead() async throws {
        let session = manager.open(server: makeMultiCandidateServer())
        try await waitFor("fallback candidate to connect") { session.state == .connected }
        XCTAssertEqual(session.lastCandidateAttempts.map(\.host),
                       [Self.deadPrimaryHost, "127.0.0.1"],
                       "the walk must try the stored host first, then the recorded address")
        XCTAssertNotNil(session.server.knownHostKey,
                        "first connect TOFU-pins whichever candidate connected, as today")
    }

    func testReconnectTriesPreviousWinnerFirst() async throws {
        let session = manager.open(server: makeMultiCandidateServer())
        try await waitFor("fallback candidate to connect") { session.state == .connected }

        await session.suspend()
        await session.reconnect(attachTo: nil, maxAttempts: 1)
        XCTAssertEqual(session.state, .connected)
        XCTAssertEqual(session.lastCandidateAttempts.map(\.host), ["127.0.0.1"],
                       "a reconnect within the session must try the last winner first")
    }

    func testRestoredPathRerunsCandidateSelectionFromTheTop() async throws {
        let session = manager.open(server: makeMultiCandidateServer())
        try await waitFor("fallback candidate to connect") { session.state == .connected }

        // Suspend cleanly FIRST (closing the server under a live channel
        // would race the drop-triggered auto-reconnect), then kill the server
        // so every candidate fails, and reconnect with a seam that reports
        // the network path was restored between attempts.
        await session.suspend()
        try await server.close()
        session.awaitNetworkPath = { _ in .restored }
        await session.reconnect(attachTo: nil, maxAttempts: 2)

        XCTAssertEqual(session.state, .suspended)
        XCTAssertEqual(session.lastCandidateAttempts.map(\.host),
                       [Self.deadPrimaryHost, "127.0.0.1"],
                       "after a path change the walk must restart in derived order, not winner-first")
    }

    func testMismatchOnFallbackCandidateIsSkippedSilently() async throws {
        // Pin an impostor key. The primary is dead; the fallback reaches the
        // real test server, whose key does NOT match the pin. That reads as
        // "wrong machine behind an untrusted resolver": the candidate must be
        // skipped — no hostKeyConflict, no re-pin sheet — and the walk must
        // end in the multi-address failure.
        let impostorLine = String(
            openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey()).publicKey
        )
        let entry = makeMultiCandidateServer(knownHostKey: impostorLine)
        let session = manager.open(server: entry)
        try await waitFor("all candidates to fail") { session.state == .suspended }

        XCTAssertNil(session.hostKeyConflict,
                     "a mismatch on a NON-primary candidate must never surface the re-pin flow")
        XCTAssertEqual(serverStore.server(for: entry.id)?.knownHostKey, impostorLine,
                       "the pinned key must be untouched")
        let message = try XCTUnwrap(session.lastError)
        XCTAssertTrue(message.contains(Self.deadPrimaryHost) && message.contains("127.0.0.1"),
                      "the failure must list every address tried, got: \(message)")
    }

    func testMismatchOnPrimaryStillSurfacesRepinAndStopsTheWalk() async throws {
        // The primary IS the real server (with a mismatching pin) and a
        // fallback address exists. The primary mismatch must record the
        // conflict for review (PR #78) and abort the walk — never quietly
        // connect to another candidate past a MITM warning.
        let impostorLine = String(
            openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey()).publicKey
        )
        let entry = Server(name: "test", host: "127.0.0.1", port: port,
                           username: "aplusterminal-test", keyID: storedKey.id,
                           knownHostKey: impostorLine, lastKnownAddress: Self.deadPrimaryHost)
        serverStore.add(entry)
        let session = manager.open(server: entry)
        try await waitFor("mismatch to suspend the session") { session.state == .suspended }

        XCTAssertNotNil(session.hostKeyConflict, "the primary host keeps the review flow")
        XCTAssertEqual(session.lastCandidateAttempts.map(\.host), ["127.0.0.1"],
                       "the walk must stop at the primary mismatch, not try further candidates")
    }

    func testPerCandidateTimeoutBudgetAppliesOnlyWhenWalkingCandidates() async throws {
        // Multi-candidate: every attempt carries the short walk budget.
        let session = manager.open(server: makeMultiCandidateServer())
        try await waitFor("fallback candidate to connect") { session.state == .connected }
        XCTAssertEqual(session.lastCandidateAttempts.map(\.timeout),
                       [session.candidateConnectTimeout, session.candidateConnectTimeout])

        // Single candidate (manually-entered server): the transport default
        // stays in force — today's behavior, untouched.
        let single = manager.open(server: makeServer())
        try await waitFor("single-candidate server to connect") { single.state == .connected }
        XCTAssertEqual(single.lastCandidateAttempts.map(\.timeout), [nil])
    }

    func testKeepaliveEmitsPeriodicWindowChangesWhileIdle() async throws {
        // The drop-at-~3min regression: with no typing, the keepalive must keep
        // putting real packets on the *live PTY channel* (a no-op window-change)
        // so NAT and the server's ClientAlive timer never fire. Set fast,
        // deterministic timing before the async connect completes.
        let session = manager.open(server: makeServer())
        session.firstKeepaliveDelay = 0.1
        session.keepaliveInterval = 0.2
        try await waitFor("session to connect") { session.state == .connected }

        // Go idle (send nothing) and watch window-change events accumulate at
        // the server purely from the keepalive ping.
        let baseline = shell.windowSizes.count
        try await waitFor("keepalive window-changes to accumulate while idle", timeout: 5) {
            self.shell.windowSizes.count >= baseline + 3
        }
    }

    func testKeepaliveStopsAfterSuspend() async throws {
        let session = manager.open(server: makeServer())
        session.firstKeepaliveDelay = 0.1
        session.keepaliveInterval = 0.2
        try await waitFor("session to connect") { session.state == .connected }
        try await waitFor("at least one keepalive ping") { self.shell.windowSizes.count >= 1 }

        await session.suspend()
        let afterSuspend = shell.windowSizes.count
        // Give the (now-cancelled) keepalive several intervals to prove it is
        // quiescent — a leaked task would keep pinging a dead channel.
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(shell.windowSizes.count, afterSuspend, "keepalive must stop once suspended")
    }

    func testBackgroundGracePreambleIsBoundedDespiteHangingRecord() async throws {
        // The grace preamble records the multiplexer target per connected
        // session over an exec channel with no deadline of its own. A wedged
        // channel (never returns, ignores cancellation — the worst case) must
        // not pin the grace path for the whole background stay: the preamble
        // races a budget and is abandoned when it elapses.
        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }

        manager.backgroundPreambleBudget = 0.3
        manager.recordTargetForGrace = { _ in
            while true { try? await Task.sleep(for: .seconds(1)) }
        }

        manager.appDidEnterBackground()
        try await waitFor("grace preamble to be abandoned within its budget", timeout: 5) {
            self.manager.gracePreambleFinished
        }
        manager.appWillEnterForeground()  // release the background task
    }

    /// The row half of a status-less latch, through the wiring that ships:
    /// `SessionManager.open` hooks the monitor's `onDetectedChange` to the
    /// session's presentation revision, which the row's icon and label read.
    /// Without it a custom agent named by a short banner kept the row's old
    /// (blank) icon until something unrelated redrew it. No ActivityKit
    /// needed, so this runs wherever the in-process SSH tests run.
    func testCustomAgentLatchBumpsRowRevision() async throws {
        let custom = AgentProfile(
            id: "custom-echo-bot-r4t5y6", displayName: "Echo Bot",
            detectionMarkers: ["echobot v1 ready"], attachTemplate: "{path} ", builtIn: false)
        profiles = ProfileStore(agents: profiles.agents + [custom], multiplexers: profiles.multiplexers)
        manager = SessionManager(
            keyStore: keyStore, serverStore: serverStore,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            settings: settings, profiles: profiles)

        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }
        let before = session.agentPresentationRevision
        session.sendInput(Data("EchoBot v1 ready\n".utf8))
        try await waitFor("custom marker to latch") { session.agentMonitor.detected?.id == custom.id }
        XCTAssertEqual(session.agentMonitor.status, .none, "latched without any status transition")
        XCTAssertGreaterThan(session.agentPresentationRevision, before,
                             "the manager's wiring invalidated the row on the latch alone")
        XCTAssertEqual(session.effectiveAgentIconName, "agent-\(custom.id)")
        manager.closeAll()
    }

    /// Custom agents reach the Live Activity: a custom profile's marker in
    /// the session's OUTPUT latches it — with no status transition, the
    /// banner is far below the burst threshold — and the running Activity's
    /// content carries "agent-<id>", the name the widget resolves to the
    /// user's PNG (or the generic doodle). Real ActivityKit, in-process SSH.
    func testCustomAgentLatchReachesLiveActivityIconName() async throws {
        try XCTSkipUnless(
            ActivityAuthorizationInfo().areActivitiesEnabled,
            "Live Activities are not enabled in this simulator environment"
        )
        let custom = AgentProfile(
            id: "custom-echo-bot-q1w2e3", displayName: "Echo Bot",
            detectionMarkers: ["echobot v1 ready"], attachTemplate: "{path} ", builtIn: false)
        profiles = ProfileStore(agents: profiles.agents + [custom], multiplexers: profiles.multiplexers)
        manager = SessionManager(
            keyStore: keyStore, serverStore: serverStore,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            settings: settings, profiles: profiles)

        let session = manager.open(server: makeServer())
        try await waitFor("session to connect") { session.state == .connected }
        // The recording shell echoes stdin back as output.
        session.sendInput(Data("EchoBot v1 ready\n".utf8))
        try await waitFor("custom marker to latch") { session.agentMonitor.detected?.id == custom.id }
        XCTAssertEqual(session.agentMonitor.status, .none, "latched without any status transition")

        let expected = "agent-\(custom.id)"
        try await waitFor("Live Activity to carry the custom icon name") {
            Activity<SessionActivityAttributes>.activities.contains { activity in
                activity.content.state.sessions.contains { $0.id == session.id && $0.agentIconName == expected }
            }
        }
        manager.closeAll()
    }
}

@MainActor
final class ReconnectPathAwarenessTests: XCTestCase {
    final class Counter { var value = 0 }

    /// A session whose server deliberately has NO credentials: every connect
    /// attempt fails instantly with SessionError.noCredentials — no sockets,
    /// no live SSH server needed. Hermetic in-memory stores throughout.
    private func makeSession() -> TerminalSession {
        let suffix = UUID().uuidString
        let keyStore = KeyStore(
            secrets: InMemorySecretStore(),
            metadataURL: FileManager.default.temporaryDirectory.appendingPathComponent("keys-\(suffix).json")
        )
        let serverStore = ServerStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("servers-\(suffix).json")
        )
        let settings = AppSettings(defaults: UserDefaults(suiteName: "ReconnectPathAwarenessTests-\(suffix)")!)
        let profiles = ProfileStore(
            agents: [],
            multiplexers: [MultiplexerProfile(id: "none", displayName: "None (raw shell)")]
        )
        let entry = Server(name: "test", host: "127.0.0.1", username: "u")  // no keyID, no passwordRef
        serverStore.add(entry)
        return TerminalSession(
            server: entry,
            keyStore: keyStore,
            serverStore: serverStore,
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            settings: settings,
            profiles: profiles
        )
    }

    func testRetryGapsConsultThePathSeam() async {
        let session = makeSession()
        let consulted = Counter()
        session.awaitNetworkPath = { _ in consulted.value += 1; return .restored }

        await session.connect()               // maxAttempts 1 → no gap, no consult
        XCTAssertEqual(consulted.value, 0)

        await session.reconnect(maxAttempts: 3)
        XCTAssertEqual(consulted.value, 2, "one consult per inter-attempt gap")
        XCTAssertEqual(session.state, .suspended)

        await session.close()
    }

    func testTimedOutPathStillRunsPlainBackoff() async {
        let session = makeSession()
        session.pathWaitBudget = 0            // tiny budget: gap resolves instantly
        let consulted = Counter()
        session.awaitNetworkPath = { budget in
            consulted.value += 1
            XCTAssertEqual(budget, 0, "the seam must receive the session's budget")
            return .timedOut
        }

        await session.connect()
        await session.reconnect(maxAttempts: 2)
        XCTAssertEqual(consulted.value, 1, "the single inter-attempt gap consulted the seam")
        XCTAssertEqual(session.state, .suspended, "timed-out path falls back to backoff and exhausts attempts")

        await session.close()
    }

    /// close() does not cancel the reconnect loop, and the path wait can park
    /// a gap for up to 60s — a user close landing in that window must end the
    /// session for good. Before the fix, the loop ran further establish()
    /// attempts after the gap (resurrection to .connected on success) and its
    /// exit line stomped .closed with .suspended.
    func testCloseDuringPathWaitIsNotResurrected() async {
        let session = makeSession()
        let consulted = Counter()
        session.awaitNetworkPath = { [weak session] _ in
            // Simulate the user closing the session while the reconnect loop
            // is suspended in the inter-attempt path wait.
            consulted.value += 1
            await session?.close()
            return .restored
        }

        await session.connect()
        await session.reconnect(maxAttempts: 3)

        XCTAssertEqual(session.state, .closed,
                       "a session closed mid-gap must stay closed — never revived to .suspended or .connected")
        XCTAssertEqual(consulted.value, 1,
                       "the loop must bail at the first post-gap check instead of running further attempts")
    }
}
