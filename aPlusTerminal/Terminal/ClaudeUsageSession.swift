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

    /// A current connection's snapshot replaces all previous usage, even when it is empty.
    @discardableResult
    func receive(_ data: Data, connectionID: UUID, at now: Date = .now) -> Bool {
        guard self.connectionID == connectionID else { return false }
        replaceSample(ClaudeUsageNormalizer.sample(from: data, observedAt: now), at: now)
        return true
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
