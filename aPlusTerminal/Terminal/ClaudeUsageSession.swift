import Foundation
import Observation

@MainActor
@Observable
final class ClaudeUsageSession {
    private(set) var sample: ClaudeUsageSample?
    private(set) var connectionID: UUID?
    /// This connection has shown a reading, so the strip keeps its place.
    private(set) var hadReading = false
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    deinit {
        refreshTask?.cancel()
    }

    func setConnected(_ connected: Bool) {
        guard connected != (connectionID != nil) else { return }
        connectionID = connected ? UUID() : nil
        if !connected {
            hadReading = false
            replaceSample(nil, at: .now)
        }
    }

    /// What a current connection brings replaces all of the previous reading,
    /// even when it is nothing. A late answer from an old connection does not
    /// count.
    @discardableResult
    func receive(_ newSample: ClaudeUsageSample?, connectionID: UUID, at now: Date = .now) -> Bool {
        guard self.connectionID == connectionID else { return false }
        replaceSample(newSample?.presentation(at: now) == nil ? nil : newSample, at: now)
        return true
    }

    /// Switched off for this server: the strip goes too.
    func clear() {
        hadReading = false
        replaceSample(nil, at: .now)
    }

    /// Before the first look. A connection attaches to its tmux session in this
    /// time, and an agent name that comes and goes does not start a look each.
    static let settling: Duration = .seconds(2)
    static let pauseAfterReading: Duration = .seconds(30)
    static let pauseAfterNothing: Duration = .seconds(120)

    /// Looks at the host again and again. The terminal's screen owns the task,
    /// so it is cancelled as soon as the terminal is out of sight or the app
    /// is not active, and starts afresh after a reconnect.
    ///
    /// `isOn` is the person's consent for this server, asked before every look.
    /// `look` returns nil when it failed. One failure keeps the reading, which
    /// expires by itself. Two in a row end it.
    func follow(
        isOn: () -> Bool,
        look: () async -> String?,
        claudeNamed: () -> Bool,
        pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        guard let connectionID else { return }
        var failures = 0
        var wait = Self.settling
        while (try? await pause(wait)) != nil {
            guard isOn() else { return }
            let answer = await look()
            guard !Task.isCancelled else { return }
            if let answer {
                failures = 0
                let found = ClaudeUsageHost.sample(from: answer, claudeNamed: claudeNamed(), now: .now)
                guard receive(found, connectionID: connectionID) else { return }
            } else {
                failures += 1
                if failures == 2 { return }
            }
            wait = sample == nil ? Self.pauseAfterNothing : Self.pauseAfterReading
        }
    }

    func expire(at now: Date = .now) {
        guard let sample else { return }
        let remaining = sample.droppingExpiredLimits(at: now)
        if remaining == sample {
            // Foreground or an early wake after a wall-clock adjustment.
            scheduleRefresh(after: now)
        } else {
            replaceSample(remaining, at: now)
        }
    }

    private func replaceSample(_ newSample: ClaudeUsageSample?, at now: Date) {
        guard sample != newSample else { return }
        sample = newSample
        if newSample != nil { hadReading = true }
        scheduleRefresh(after: now)
        onChange?()
    }

    private func scheduleRefresh(after now: Date) {
        refreshTask?.cancel()
        refreshTask = nil
        guard let nextRefreshAt = sample?.refreshDates.first(where: { $0 > now }) else { return }

        let delay = nextRefreshAt.timeIntervalSince(now)
        refreshTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }
}
