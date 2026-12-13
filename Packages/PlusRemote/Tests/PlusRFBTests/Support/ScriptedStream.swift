import Foundation
import Synchronization
@testable import PlusRFB

/// How a test cuts bytes into the pieces a stream delivers. A parser must
/// give the same result whichever is used: TCP may split any field at any
/// byte (docs/protocol/rfb.md, section 2.4).
enum StreamChunking: Sendable {
    /// As much as each `receive` allows, across message boundaries.
    case whole
    /// One byte for each `receive`.
    case byteByByte
    /// Pieces of sizes drawn from a seeded generator: mostly a few bytes,
    /// now and then a few thousand.
    case seeded(UInt64)
    /// Pieces of these sizes, in order, such as the ones a capture recorded;
    /// once the list is used up, the rest in one piece.
    case pieces([Int])

    /// The sizes of the pieces for `count` bytes. They are positive and add
    /// up to `count`.
    func sizes(for count: Int) -> [Int] {
        guard count > 0 else { return [] }
        var sizes: [Int] = []
        var left = count
        func take(_ wanted: Int) {
            let size = max(1, min(wanted, left))
            sizes.append(size)
            left -= size
        }
        switch self {
        case .whole:
            take(left)
        case .byteByByte:
            while left > 0 { take(1) }
        case .seeded(let seed):
            var generator = SplitMix64(seed: seed)
            while left > 0 {
                let large = generator.below(8) == 0
                take(1 + generator.below(large ? 4_096 : 16))
            }
        case .pieces(let list):
            for size in list where left > 0 { take(size) }
            if left > 0 { take(left) }
        }
        return sizes
    }

    /// `bytes` cut into its pieces.
    func split(_ bytes: [UInt8]) -> [[UInt8]] {
        var pieces: [[UInt8]] = []
        var start = 0
        for size in sizes(for: bytes.count) {
            pieces.append(Array(bytes[start..<start + size]))
            start += size
        }
        return pieces
    }
}

/// A `RemoteByteStream` that plays a server from a script, with no socket.
///
/// The script is a list of steps. The stream delivers bytes only in answer
/// to `receive`, one piece for each call, so a test can see backpressure: no
/// call, no bytes. It records everything the client wrote. Every event is
/// delivered on the queue given to `start`, in order.
final class ScriptedStream: RemoteByteStream {
    enum Step: Sendable {
        /// The server sends these bytes.
        case send([UInt8])
        /// The server sends the same bytes so many times, each time as one
        /// piece in memory of its own, whatever the chunking: a long stream
        /// that never lies in memory whole. No `receive` may ask for less
        /// than one of them.
        case sendRepeated([UInt8], times: Int)
        /// The server goes on only when the client has written exactly these
        /// bytes, after everything earlier steps expected. Other bytes end
        /// the stream as failed, and `mismatch` says what was written.
        case expect([UInt8])
        /// The server ends the stream. Delivered in answer to a `receive`,
        /// as a real connection reports a close.
        case end(RemoteByteStreamEnd)
        /// The server says nothing more and does not close: a `receive` is
        /// never answered.
        case quiet
    }

    private struct State {
        var steps: [Step]
        var chunking: StreamChunking
        var opening: RemoteByteStreamEvent
        var acknowledgesSends: Bool
        var queue: DispatchSerialQueue?
        var handler: (@Sendable (RemoteByteStreamEvent) -> Void)?
        var started = false
        var ended = false
        /// The piece sizes still to use for the `.send` step at the head.
        var sizes: [Int] = []
        var sizesAreFor = -1
        var stepIndex = 0
        /// How much of the head `.send` step has been delivered, or how
        /// many times a `.sendRepeated` step has been.
        var delivered = 0
        /// The `maximumLength` of the `receive` that waits for an answer.
        var demand: Int?
        var written: [UInt8] = []
        /// The size of each write, in order.
        var writeSizes: [Int] = []
        /// Bytes written and not yet reported as sent.
        var unacknowledged = 0
        /// How much of `written` earlier `.expect` steps accounted for.
        var matched = 0
        var receiveCalls = 0
        var cancelCalls = 0
        var piecesDelivered = 0
        var mismatch: String?
    }

    private let state: Mutex<State>

    /// - Parameters:
    ///   - steps: the script. Neighbouring `.send` steps are joined, so that
    ///     `.whole` really delivers across message boundaries.
    ///   - chunking: how the bytes of each run of sends are cut.
    ///   - opening: the first event: `.ready`, or `.ended` for a server that
    ///     cannot be reached.
    ///   - acknowledgesSends: false plays a host that never takes what the
    ///     client writes: no `.sent` is ever reported.
    init(_ steps: [Step], chunking: StreamChunking = .whole,
         opening: RemoteByteStreamEvent = .ready, acknowledgesSends: Bool = true) {
        var joined: [Step] = []
        for step in steps {
            if case .send(let more) = step, case .send(let bytes)? = joined.last {
                joined[joined.count - 1] = .send(bytes + more)
            } else {
                joined.append(step)
            }
        }
        state = Mutex(State(steps: joined, chunking: chunking, opening: opening,
                            acknowledgesSends: acknowledgesSends))
    }

    // MARK: What a test reads

    /// Everything the client wrote, in order.
    var written: [UInt8] { state.withLock { $0.written } }
    /// The same, write by write.
    var writes: [[UInt8]] {
        state.withLock { state in
            var start = 0
            return state.writeSizes.map { size in
                defer { start += size }
                return Array(state.written[start..<start + size])
            }
        }
    }
    /// How many times the client asked for bytes.
    var receiveCalls: Int { state.withLock { $0.receiveCalls } }
    /// How many times the client told the stream to stop.
    var cancelCalls: Int { state.withLock { $0.cancelCalls } }
    /// How many pieces were delivered.
    var piecesDelivered: Int { state.withLock { $0.piecesDelivered } }
    /// Whether a `receive` waits for an answer.
    var hasOutstandingReceive: Bool { state.withLock { $0.demand != nil } }
    /// Whether every step of the script has been played.
    var isPlayedOut: Bool { state.withLock { $0.stepIndex >= $0.steps.count } }
    /// What the client wrote where an `.expect` step wanted something else.
    var mismatch: String? { state.withLock { $0.mismatch } }

    // MARK: RemoteByteStream

    func start(queue: DispatchSerialQueue, handler: @escaping @Sendable (RemoteByteStreamEvent) -> Void) {
        let first: RemoteByteStreamEvent? = state.withLock { state in
            guard !state.started else { return nil }
            state.started = true
            state.queue = queue
            if state.ended { return .ended(.cancelled) }
            state.handler = handler
            if case .ended = state.opening {
                state.ended = true
                state.handler = nil
            }
            return state.opening
        }
        if let first { queue.async { handler(first) } }
    }

    func receive(maximumLength: Int) {
        pump { state in
            state.receiveCalls += 1
            state.demand = max(1, maximumLength)
            return []
        }
    }

    func send(_ bytes: Data) {
        let count = bytes.count
        pump { state in
            guard !state.ended else { return [] }
            state.written.append(contentsOf: bytes)
            state.writeSizes.append(count)
            if state.acknowledgesSends { return [.sent(count)] }
            state.unacknowledged += count
            return []
        }
    }

    /// A host that took nothing so far takes everything, and goes on doing
    /// so.
    func takeWrites() {
        pump { state in
            guard !state.ended, !state.acknowledgesSends else { return [] }
            state.acknowledgesSends = true
            let count = state.unacknowledged
            state.unacknowledged = 0
            return count > 0 ? [.sent(count)] : []
        }
    }

    func cancel() {
        pump { state in
            state.cancelCalls += 1
            guard !state.ended else { return [] }
            state.ended = true
            // Before `start` there is nobody to tell yet; `start` reports it.
            return state.started ? [.ended(.cancelled)] : []
        }
    }

    // MARK: The script

    /// Applies a change, plays as much of the script as the change allows,
    /// and delivers the events on the stream's queue, in order.
    private func pump(_ change: (inout State) -> [RemoteByteStreamEvent]) {
        let (queue, handler, events): (DispatchSerialQueue?, (@Sendable (RemoteByteStreamEvent) -> Void)?, [RemoteByteStreamEvent]) = state.withLock { state in
            let handler = state.handler
            var events = change(&state)
            events.append(contentsOf: Self.play(&state))
            if state.ended { state.handler = nil }
            return (state.queue, handler, events)
        }
        guard let queue, let handler, !events.isEmpty else { return }
        queue.async {
            for event in events { handler(event) }
        }
    }

    private static func play(_ state: inout State) -> [RemoteByteStreamEvent] {
        var events: [RemoteByteStreamEvent] = []
        while !state.ended, state.started, state.stepIndex < state.steps.count {
            switch state.steps[state.stepIndex] {
            case .send(let bytes):
                guard state.delivered < bytes.count else {
                    advance(&state)
                    continue
                }
                guard let demand = state.demand else { return events }
                if state.sizesAreFor != state.stepIndex {
                    state.sizes = state.chunking.sizes(for: bytes.count)
                    state.sizesAreFor = state.stepIndex
                }
                let left = bytes.count - state.delivered
                var size = min(state.sizes.first ?? left, left, demand)
                if size < 1 { size = 1 }
                if let planned = state.sizes.first {
                    if planned > size { state.sizes[0] = planned - size } else { state.sizes.removeFirst() }
                }
                events.append(.bytes(Data(bytes[state.delivered..<state.delivered + size])))
                state.delivered += size
                state.demand = nil
                state.piecesDelivered += 1
            case .sendRepeated(let bytes, let times):
                guard state.delivered < times else {
                    advance(&state)
                    continue
                }
                guard let demand = state.demand else { return events }
                guard !bytes.isEmpty, bytes.count <= demand else {
                    state.mismatch = "a piece of \(bytes.count) bytes for a receive of at most \(demand)"
                    state.ended = true
                    events.append(.ended(.failed("the script's piece does not fit")))
                    return events
                }
                events.append(.bytes(Data(bytes)))
                state.delivered += 1
                state.demand = nil
                state.piecesDelivered += 1
            case .expect(let bytes):
                let unmatched = Array(state.written[state.matched...])
                if unmatched.count >= bytes.count, Array(unmatched[..<bytes.count]) == bytes {
                    state.matched += bytes.count
                    advance(&state)
                } else if bytes.starts(with: unmatched) {
                    // Right so far: the client has not written all of it.
                    return events
                } else {
                    state.mismatch = "expected \(hexString(bytes)), the client wrote \(hexString(unmatched))"
                    state.ended = true
                    events.append(.ended(.failed("the script expected other bytes")))
                }
            case .end(let end):
                guard state.demand != nil else { return events }
                state.demand = nil
                state.ended = true
                state.stepIndex += 1
                events.append(.ended(end))
            case .quiet:
                return events
            }
        }
        return events
    }

    private static func advance(_ state: inout State) {
        state.stepIndex += 1
        state.delivered = 0
    }
}
