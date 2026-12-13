import Synchronization

/// One value on its way to the main actor; the newest wins.
///
/// A pointer shape can be 4 MiB of pixels and a clipboard text 1 MiB. If
/// each travelled inside an event of its own, a host that sends them faster
/// than the main actor runs could pile them up without bound. So the value
/// waits here, the event says only that one is waiting, and a newer value
/// takes the place of one nobody has seen: that is what a person wants of a
/// pointer shape and of a clipboard, and at most one of each is ever kept.
final class LatestSlot<Value: Sendable>: Sendable {
    private enum State {
        case empty
        case holds(Value)
    }

    private let state = Mutex(State.empty)

    init() {}

    /// Stores `value` in place of whatever waits. True when nothing was
    /// waiting: then the caller sends the event that has it fetched. When
    /// something was, its event is still on the way and will find this
    /// value.
    func put(_ value: Value) -> Bool {
        state.withLock { state in
            defer { state = .holds(value) }
            if case .empty = state { return true }
            return false
        }
    }

    /// Takes the value that waits, if any.
    func take() -> Value? {
        state.withLock { state in
            guard case .holds(let value) = state else { return nil }
            state = .empty
            return value
        }
    }
}
