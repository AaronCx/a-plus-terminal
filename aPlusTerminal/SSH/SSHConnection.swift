import Citadel
import CryptoKit
import Foundation
import NIOCore
import NIOSSH

enum SSHConnectionError: LocalizedError {
    /// The server presented a host key that doesn't match the pinned one.
    /// There is deliberately no "accept anyway" path (§4.1 — MITM protection).
    /// `presentedKey` is the full OpenSSH line the server presented (public
    /// information) — carried so an explicit, reviewed re-pin can store the
    /// exact key the user saw, never a re-fetched one.
    case hostKeyMismatch(expectedFingerprint: String, presentedFingerprint: String, presentedKey: String)
    case notConnected

    var errorDescription: String? {
        switch self {
        case .hostKeyMismatch(let expected, let presented, _):
            return "Host key mismatch — possible man-in-the-middle attack. Expected \(expected) but the server presented \(presented). If the server was legitimately reinstalled, review the change before trusting the new key."
        case .notConnected:
            return "Not connected."
        }
    }
}

enum HostKeyFingerprint {
    /// OpenSSH-style fingerprint (`SHA256:` + unpadded base64) of an
    /// `algorithm base64blob` public key line.
    static func fingerprint(ofOpenSSHKey line: String) -> String {
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else {
            return "(invalid key)"
        }
        let base64 = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + base64.trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }
}

/// Trust-on-first-use host key validation. With no pinned key it accepts and
/// records whatever the server presents; with a pinned key it hard-fails on
/// any mismatch. First-connect acceptance is silent by deliberate design (the
/// common mobile-SSH TOFU model) — the protection is against a key *changing*
/// under you, which is hard-failed. See SECURITY.md ("Host-key verification").
final class TOFUHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let pinnedKey: String?
    private let lock = NSLock()
    private var _presentedKey: String?

    /// OpenSSH line (`ssh-ed25519 AAAA…`) the server presented, recorded
    /// during the handshake.
    var presentedKey: String? {
        lock.withLock { _presentedKey }
    }

    init(pinnedKey: String?) {
        self.pinnedKey = pinnedKey
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        lock.withLock { _presentedKey = presented }

        guard let pinnedKey else {
            validationCompletePromise.succeed(())
            return
        }
        if let pinned = try? NIOSSHPublicKey(openSSHPublicKey: pinnedKey), pinned == hostKey {
            validationCompletePromise.succeed(())
        } else {
            validationCompletePromise.fail(SSHConnectionError.hostKeyMismatch(
                expectedFingerprint: HostKeyFingerprint.fingerprint(ofOpenSSHKey: pinnedKey),
                presentedFingerprint: HostKeyFingerprint.fingerprint(ofOpenSSHKey: presented),
                presentedKey: presented
            ))
        }
    }
}

/// One SSH connection with an interactive PTY shell: async connect →
/// public-key auth → PTY (`xterm-256color`) → shell. Output is delivered on
/// `output`; input goes through `send`.
actor SSHConnection {
    enum AuthMethod {
        case key(StoredPrivateKey)
        case password(String)
    }

    struct Configuration {
        var host: String
        var port: Int = 22
        var username: String
        var auth: AuthMethod
        /// Pinned host key (OpenSSH line) from a previous connection, nil on first use.
        var knownHostKey: String?
        var terminal: String = "xterm-256color"
        var cols: Int = 80
        var rows: Int = 24
        /// TCP connect budget in seconds, forwarded to Citadel's
        /// `SSHClientSettings.connectTimeout` (whose default this mirrors).
        /// The candidate-host walk shortens it so one dead address can't eat
        /// the whole connect attempt.
        var connectTimeout: TimeInterval = 30
    }

    enum State {
        case idle
        case connecting
        case connected
        case disconnected(Error?)
    }

    private(set) var state: State = .idle
    /// OpenSSH line the server presented; persist this after first connect (TOFU).
    private(set) var serverHostKey: String?

    let output: AsyncStream<Data>
    private let outputContinuation: AsyncStream<Data>.Continuation

    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var ptyTask: Task<Void, Never>?

    /// What `runBounded` runs a command for. Each has channels of its own, so
    /// one whose commands hang cannot stop the other.
    enum BoundedUse { case usageLook, portPicker }

    /// The channels of one `BoundedUse`, among them those nobody waits for any
    /// more. A host allows only so many sessions on one connection (sshd: ten,
    /// unless its owner says otherwise), and the terminal and attachments need
    /// theirs. So both uses together never have more than six there.
    private struct BoundedChannels {
        /// In use, or lost and not yet given back.
        var taken = 0
        /// Those the host may still have open.
        var onHost = 0
        /// Asked for, and not open yet. Another one would only meet the same
        /// stall and be lost with it.
        var isOpening = false

        var hasRoom: Bool { !isOpening && taken < 2 && onHost < 3 }
    }
    private var boundedChannels: [BoundedUse: BoundedChannels] = [:]
    /// How long a lost channel keeps its place.
    private let lostChannelPause: Duration

    init(lostChannelPause: Duration = .seconds(60)) {
        self.lostChannelPause = lostChannelPause
        // Bounded so a runaway/hostile remote (`yes`, `cat /dev/urandom`) can't
        // grow this buffer without limit and OOM the app if the main-actor
        // consumer briefly stalls. The cap is deep enough that normal heavy
        // output (build logs, a big `cat`) never drops; only a sustained
        // firehose hits it, and the dropped bytes are the oldest backlog —
        // already scrolled off the screen the user sees.
        (output, outputContinuation) = AsyncStream.makeStream(
            of: Data.self, bufferingPolicy: .bufferingNewest(512)
        )
    }

    /// Connects, opening the interactive shell only if asked.
    ///
    /// `openShell: false` exists for meshyy. When the daemon is going to carry the
    /// terminal, opening an SSH pty as well would spawn a SECOND shell on the same host
    /// for one visible terminal. The connection is still needed for the bootstrap exec
    /// channel, SFTP, the preview forward and multiplexer discovery — it just does not
    /// get a pty.
    func connect(_ config: Configuration, openShell: Bool = true) async throws {
        state = .connecting
        let validator = TOFUHostKeyValidator(pinnedKey: config.knownHostKey)
        var settings = SSHClientSettings(
            host: config.host,
            port: config.port,
            authenticationMethod: { [auth = config.auth, username = config.username] in
                switch auth {
                case .key(.ed25519(let key)):
                    return .ed25519(username: username, privateKey: key)
                case .key(.p256(let key)):
                    return .p256(username: username, privateKey: key)
                case .key(.p384(let key)):
                    return .p384(username: username, privateKey: key)
                case .key(.p521(let key)):
                    return .p521(username: username, privateKey: key)
                case .password(let password):
                    return .passwordBased(username: username, password: password)
                }
            },
            hostKeyValidator: .custom(validator)
        )
        settings.connectTimeout = .milliseconds(Int64(config.connectTimeout * 1000))

        do {
            let client = try await SSHClient.connect(to: settings)
            self.client = client
            self.serverHostKey = validator.presentedKey
        } catch {
            // NIOSSH may wrap our validator error; resurface the mismatch directly.
            let resolved = (error as? SSHConnectionError) ?? Self.mismatch(in: validator, pinned: config.knownHostKey) ?? error
            state = .disconnected(resolved)
            throw resolved
        }

        if openShell {
            do {
                try await openPTY(config)
            } catch {
                state = .disconnected(error)
                await closeClient()
                throw error
            }
        }
        state = .connected
    }

    /// Opens the interactive shell on an already-connected client.
    ///
    /// Used when the meshyy probe comes back empty: which transport carries the terminal
    /// is decided ONCE, before any shell exists, and only the winner ever spawns one.
    func openShell(_ config: Configuration) async throws {
        guard client != nil else { throw SSHConnectionError.notConnected }
        try await openPTY(config)
    }

    func send(_ data: Data) async throws {
        guard let writer else { throw SSHConnectionError.notConnected }
        try await writer.write(ByteBuffer(bytes: data))
    }

    func send(_ text: String) async throws {
        try await send(Data(text.utf8))
    }

    /// Runs a one-off command on a separate exec channel; the PTY shell is
    /// untouched. Used for tmux session discovery (§4.1).
    func runCommand(_ command: String) async throws -> String {
        guard let client else { throw SSHConnectionError.notConnected }
        let buffer = try await client.executeCommand(command)
        return String(buffer: buffer)
    }

    /// `runCommand` for an answer nobody waits for at any price: nil when it is
    /// longer than `maxBytes`, takes longer than `timeout`, or the command
    /// fails. Returns early when the caller's task is cancelled.
    ///
    /// An abandoned channel is not closed from here: NIOSSH 0.3.6 traps when
    /// data still arrives on a channel this side has closed. It ends with its
    /// command, or with the connection. While `use` has no channel left the
    /// answer is nil at once and the host hears nothing.
    func runBounded(
        _ command: String, for use: BoundedUse, maxBytes: Int, timeout: Duration
    ) async -> String? {
        var channels = boundedChannels[use] ?? BoundedChannels()
        guard let client, channels.hasRoom else { return nil }
        channels.taken += 1
        channels.onHost += 1
        channels.isOpening = true
        boundedChannels[use] = channels
        let (answers, answer) = AsyncStream<String>.makeStream()
        // A task of its own: it stays with the channel after the caller has gone.
        Task { await read(command, for: use, on: client, maxBytes: maxBytes, into: answer) }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            answer.finish()
        }
        defer { timer.cancel() }
        for await text in answers { return text }
        return nil
    }

    /// Yields the whole answer, or finishes without one, and follows the
    /// channel to its end.
    private func read(
        _ command: String, for use: BoundedUse, on client: SSHClient, maxBytes: Int,
        into answer: AsyncStream<String>.Continuation
    ) async {
        defer { answer.finish() }
        var text = ByteBuffer()
        do {
            let output: AsyncThrowingStream<ExecCommandOutput, Error>
            do {
                defer { boundedChannels[use]?.isOpening = false }
                output = try await client.executeCommandStream(command)
            }
            for try await chunk in output {
                guard case .stdout(let part) = chunk else { continue }
                if text.readableBytes + part.readableBytes > maxBytes {
                    // Too long. The rest is read and dropped.
                    answer.finish()
                } else {
                    text.writeImmutableBuffer(part)
                }
            }
            answer.yield(String(buffer: text))
        } catch CitadelError.channelFailure, CitadelError.channelCreationFailed {
            // The host refused the command, or had not opened the channel after
            // 15 seconds. Citadel closes neither channel and then lets go of it,
            // and a host that was only slow opens the second one later. So it
            // counts as open there until the connection ends. Only its place
            // comes back, after a pause.
            Task { [weak self, lostChannelPause] in
                try? await Task.sleep(for: lostChannelPause)
                await self?.giveBackPlace(of: use)
            }
            return
        } catch {
            // The command failed, the host allows no more channels, or the
            // connection is gone. None of it leaves a channel open.
        }
        boundedChannels[use]?.onHost -= 1
        giveBackPlace(of: use)
    }

    private func giveBackPlace(of use: BoundedUse) {
        boundedChannels[use]?.taken -= 1
    }

    /// Runs a long-lived command on its own exec channel and streams its
    /// stdout as complete lines. Used by the VNC cursor bridge. The stream
    /// ends when the command exits or the connection drops; cancel the
    /// consuming task to stop.
    func streamCommandLines(_ command: String) async throws -> AsyncThrowingStream<String, Error> {
        guard let client else { throw SSHConnectionError.notConnected }
        let output = try await client.executeCommandStream(command)
        let (lines, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        let pump = Task {
            var pending = ""
            do {
                for try await chunk in output {
                    guard case .stdout(let buffer) = chunk else { continue }
                    pending += String(buffer: buffer)
                    while let newline = pending.firstIndex(of: "\n") {
                        let line = String(pending[..<newline])
                        pending = String(pending[pending.index(after: newline)...])
                        if !line.isEmpty {
                            continuation.yield(line)
                        }
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in pump.cancel() }
        return lines
    }

    /// Opens a direct-tcpip channel to `127.0.0.1:remotePort` **on the SSH
    /// server**, for the in-app localhost preview.
    ///
    /// The target is always the remote box's loopback, never the literal
    /// `0.0.0.0` a dev server may have printed: the server dials on our
    /// behalf, so loopback there is correct whether the dev server bound
    /// `127.0.0.1` or a wildcard.
    ///
    /// This deliberately hands back only the NIO `Channel`. `client` stays
    /// private, so PTY / exec / SFTP / forwards remain the complete list of
    /// ways out of this actor — widening `client` to internal for one feature
    /// would dissolve the isolation the whole file is built around.
    ///
    /// `originatorPort` is the phone-side ephemeral port the accepted
    /// connection came from; it travels in the channel-open message as
    /// provenance and is not used for routing.
    func openForward(
        toRemotePort remotePort: Int,
        originatorPort: Int,
        initialize: @escaping @Sendable (Channel) -> EventLoopFuture<Void>
    ) async throws -> Channel {
        guard let client else { throw SSHConnectionError.notConnected }
        let settings = SSHChannelType.DirectTCPIP(
            targetHost: "127.0.0.1",
            targetPort: remotePort,
            originatorAddress: try SocketAddress(ipAddress: "127.0.0.1", port: originatorPort)
        )
        return try await client.createDirectTCPIPChannel(using: settings, initialize: initialize)
    }

    /// Uploads `data` to the per-user inbox under `filename` over SFTP — a
    /// separate channel on the same authenticated session, so it overlaps the
    /// PTY without disturbing it. Returns the absolute remote path (agents read
    /// the literal string and won't expand `~`). The inbox is private (0700)
    /// and files are owner-only (0600). Filenames are generated collision-free
    /// and space-free upstream, so the returned path needs no quoting.
    func uploadToInbox(_ data: Data, filename: String) async throws -> String {
        guard let client else { throw SSHConnectionError.notConnected }
        let sftp = try await client.openSFTP()
        do {
            let dir = ".aplusterminal-inbox"
            var dirAttrs = SFTPFileAttributes()
            dirAttrs.permissions = 0o700
            // Best-effort: already-exists is fine; a real failure surfaces on open.
            try? await sftp.createDirectory(atPath: dir, attributes: dirAttrs)

            let path = "\(dir)/\(filename)"
            var fileAttrs = SFTPFileAttributes()
            fileAttrs.permissions = 0o600
            let file = try await sftp.openFile(
                filePath: path,
                flags: [.create, .write, .truncate],
                attributes: fileAttrs
            )
            do {
                try await file.write(ByteBuffer(bytes: data))
                try await file.close()
            } catch {
                try? await file.close()
                throw error
            }
            let resolved = (try? await sftp.getRealPath(atPath: path)) ?? path
            // Close the channel here (awaited) rather than in a detached defer
            // Task whose error is swallowed and which could outlive disconnect().
            try? await sftp.close()
            return resolved
        } catch {
            try? await sftp.close()
            throw error
        }
    }

    func resize(cols: Int, rows: Int) async throws {
        guard let writer else { throw SSHConnectionError.notConnected }
        try await writer.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
    }

    func disconnect() async {
        ptyTask?.cancel()
        ptyTask = nil
        writer = nil
        await closeClient()
        if case .disconnected = state {} else {
            state = .disconnected(nil)
        }
        outputContinuation.finish()
    }

    private static func mismatch(in validator: TOFUHostKeyValidator, pinned: String?) -> SSHConnectionError? {
        guard let pinned, let presented = validator.presentedKey,
              let pinnedKey = try? NIOSSHPublicKey(openSSHPublicKey: pinned),
              let presentedKey = try? NIOSSHPublicKey(openSSHPublicKey: presented),
              pinnedKey != presentedKey else {
            return nil
        }
        return .hostKeyMismatch(
            expectedFingerprint: HostKeyFingerprint.fingerprint(ofOpenSSHKey: pinned),
            presentedFingerprint: HostKeyFingerprint.fingerprint(ofOpenSSHKey: presented),
            presentedKey: presented
        )
    }

    private func openPTY(_ config: Configuration) async throws {
        guard let client else { throw SSHConnectionError.notConnected }

        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            let readyOnce = OnceFlag()
            ptyTask = Task { [outputContinuation] in
                do {
                    try await client.withPTY(SSHChannelRequestEvent.PseudoTerminalRequest(
                        wantReply: true,
                        term: config.terminal,
                        terminalCharacterWidth: config.cols,
                        terminalRowHeight: config.rows,
                        terminalPixelWidth: 0,
                        terminalPixelHeight: 0,
                        terminalModes: .init([:])
                    )) { inbound, outbound in
                        await self.adopt(writer: outbound)
                        if readyOnce.trySet() { ready.resume() }
                        for try await chunk in inbound {
                            switch chunk {
                            case .stdout(let buffer), .stderr(let buffer):
                                outputContinuation.yield(Data(buffer.readableBytesView))
                            }
                        }
                    }
                    await self.channelEnded(nil)
                } catch {
                    if readyOnce.trySet() {
                        ready.resume(throwing: error)
                    } else {
                        await self.channelEnded(Self.normalizeChannelEnd(error))
                    }
                }
            }
        }
    }

    /// `withPTY` closes the channel after the shell ends; when the remote
    /// already closed it (the user typed `exit`), that close throws
    /// `alreadyClosed` — a clean end, not a transport failure.
    private static func normalizeChannelEnd(_ error: Error) -> Error? {
        if let channelError = error as? ChannelError, channelError == .alreadyClosed {
            return nil
        }
        return error
    }

    private func adopt(writer: TTYStdinWriter) {
        self.writer = writer
    }

    private func channelEnded(_ error: Error?) async {
        writer = nil
        state = .disconnected(error)
        await closeClient()
        outputContinuation.finish()
    }

    private func closeClient() async {
        guard let client else { return }
        self.client = nil
        try? await client.close()
    }
}

/// Set-once flag, safe across concurrent contexts.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    /// Returns true exactly once.
    func trySet() -> Bool {
        lock.withLock {
            if isSet { return false }
            isSet = true
            return true
        }
    }
}
