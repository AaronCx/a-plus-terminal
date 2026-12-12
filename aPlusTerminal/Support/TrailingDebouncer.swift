import Foundation

/// Trailing-edge coalescing: a value is delivered once `delay` has passed
/// with no newer submission, and only the newest value is ever delivered.
///
/// The wait goes through `schedule`, the main queue in the app; tests swap
/// in a manual scheduler and fire it themselves, so none of them sleeps.
/// Every submission gets a generation number and a scheduled fire delivers
/// only if it is still the newest, so a superseded fire is a no-op even if
/// the scheduler runs it after a cancel.
@MainActor
final class TrailingDebouncer<Value> {
    /// Runs `fire` once after `delay` seconds; the returned closure cancels
    /// it (best effort: the generation check is what guarantees it).
    typealias Schedule = @MainActor (_ delay: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> () -> Void

    nonisolated static var mainQueue: Schedule {
        { delay, fire in
            let item = DispatchWorkItem { MainActor.assumeIsolated { fire() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return { item.cancel() }
        }
    }

    let delay: TimeInterval
    var schedule: Schedule
    private let deliver: @MainActor (Value) -> Void
    /// The value waiting to be delivered, nil when none is.
    private(set) var pending: Value?
    private var generation = 0
    private var cancelScheduled: (() -> Void)?

    init(delay: TimeInterval, schedule: @escaping Schedule = TrailingDebouncer.mainQueue,
         deliver: @escaping @MainActor (Value) -> Void) {
        self.delay = delay
        self.schedule = schedule
        self.deliver = deliver
    }

    func submit(_ value: Value) {
        pending = value
        generation &+= 1
        let submitted = generation
        cancelScheduled?()
        cancelScheduled = schedule(delay) { [weak self] in
            self?.fire(generation: submitted)
        }
    }

    /// Drops the pending value without delivering it.
    func cancel() {
        generation &+= 1
        pending = nil
        cancelScheduled?()
        cancelScheduled = nil
    }

    private func fire(generation submitted: Int) {
        guard submitted == generation, let value = pending else { return }
        pending = nil
        cancelScheduled = nil
        deliver(value)
    }
}
