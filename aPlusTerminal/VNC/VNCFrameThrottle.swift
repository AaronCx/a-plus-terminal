import CoreGraphics
import Foundation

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
