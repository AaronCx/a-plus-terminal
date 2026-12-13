import Synchronization

/// Where reading and decoding meet: the framed items that wait for the
/// decoder, in the order of the wire.
///
/// The link puts items in and never waits. The decoder takes them out one at
/// a time on its own queue. Each side holds the lock for a few instructions.
///
/// What bounds it. The link stops asking the transport for more when the
/// items that wait, or the received bytes they hold, reach their marks
/// (docs/protocol/rfb.md, section 19, rows 24 and 25). A full inbox is
/// ordinary backpressure and never an error, so nothing here refuses an
/// item.
///
/// One drain at a time. `push` says when the decoder has to be woken: only
/// when no drain is scheduled or running. The drain ends when `pop` finds
/// nothing, and the same lock makes the next `push` ask for a new one, so no
/// item can be left behind between the two.
final class Inbox: Sendable {
    private struct State {
        /// A ring: `count` items from `head` on, wrapping at the end. A
        /// place that is taken is emptied at once, so that the bytes an
        /// item held are let go with it.
        var ring: [FramedItem?] = []
        var head = 0
        var count = 0
        var highest = 0
        var isDraining = false
        var readerWaits = false
        var isClosed = false
    }

    /// The smallest ring, and the one kept when the inbox is empty: a burst
    /// must not hold its memory for the rest of the connection.
    private static let ordinaryCapacity = 1_024

    private let state = Mutex(State())

    init() {}

    /// Items waiting now.
    var count: Int { state.withLock { $0.count } }
    /// The most that ever waited. Tests read it.
    var peak: Int { state.withLock { $0.highest } }

    /// Adds an item after everything that waits. True when the caller has
    /// to schedule a drain. An item for a closed inbox is dropped.
    func push(_ item: FramedItem) -> Bool {
        state.withLock { state in
            guard !state.isClosed else { return false }
            if state.count == state.ring.count { Self.grow(&state) }
            var place = state.head + state.count
            if place >= state.ring.count { place -= state.ring.count }
            state.ring[place] = item
            state.count += 1
            state.highest = max(state.highest, state.count)
            if state.isDraining { return false }
            state.isDraining = true
            return true
        }
    }

    /// The oldest item, or nil when nothing waits, which ends the drain.
    func pop() -> FramedItem? {
        state.withLock { state in
            guard state.count > 0 else {
                state.isDraining = false
                if state.ring.count > Self.ordinaryCapacity { state.ring = [] }
                state.head = 0
                return nil
            }
            let item = state.ring[state.head]
            state.ring[state.head] = nil
            state.head += 1
            if state.head == state.ring.count { state.head = 0 }
            state.count -= 1
            return item
        }
    }

    /// Nothing will be decoded any more: what waits is let go, and so is
    /// everything that is still pushed.
    func close() {
        let dropped = state.withLock { state -> [FramedItem?] in
            let ring = state.ring
            state.ring = []
            state.head = 0
            state.count = 0
            state.isClosed = true
            return ring
        }
        // Let go outside the lock: it can be thousands of items.
        _ = dropped
    }

    // MARK: A reader that stopped

    /// The link has stopped reading until less waits.
    func readerStopped() {
        state.withLock { $0.readerWaits = true }
    }

    /// Whether a reader that stopped can go on because fewer than `mark`
    /// items wait. It says so once for each time the reader stopped.
    func readerCanGoOn(below mark: Int) -> Bool {
        state.withLock { state in
            guard state.readerWaits, state.count < mark else { return false }
            state.readerWaits = false
            return true
        }
    }

    /// Twice the room, with the items at its beginning.
    private static func grow(_ state: inout State) {
        var larger: [FramedItem?] = []
        larger.reserveCapacity(max(ordinaryCapacity, state.ring.count * 2))
        for offset in 0..<state.count {
            var place = state.head + offset
            if place >= state.ring.count { place -= state.ring.count }
            larger.append(state.ring[place])
        }
        while larger.count < max(ordinaryCapacity, state.ring.count * 2) { larger.append(nil) }
        state.ring = larger
        state.head = 0
    }
}
