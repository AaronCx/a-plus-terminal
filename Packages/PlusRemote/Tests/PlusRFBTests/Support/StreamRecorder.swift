import Foundation
import Synchronization
@testable import PlusRFB

/// Stands where the link will stand: owns the serial queue a stream is
/// started on, records every event the stream reports with whether it came
/// on that queue, and lets a test wait for the end.
final class StreamRecorder: Sendable {
    private struct State {
        var events: [RemoteByteStreamEvent] = []
        var offQueue = 0
    }

    let queue = DispatchSerialQueue(label: "plusrfb.test.link")
    private let key = DispatchSpecificKey<Bool>()
    private let state = Mutex(State())
    private let endSignal = DispatchSemaphore(value: 0)
    private let eventSignal = DispatchSemaphore(value: 0)

    init() {
        queue.setSpecific(key: key, value: true)
    }

    /// Starts `stream` on the recorder's queue. `react` runs on that queue
    /// after each event has been recorded: it is where a test asks for the
    /// next piece or writes an answer.
    func start(_ stream: any RemoteByteStream, react: @escaping @Sendable (RemoteByteStreamEvent) -> Void = { _ in }) {
        stream.start(queue: queue) { [self] event in
            let onQueue = DispatchQueue.getSpecific(key: key) == true
            state.withLock { state in
                state.events.append(event)
                if !onQueue { state.offQueue += 1 }
            }
            react(event)
            eventSignal.signal()
            if case .ended = event { endSignal.signal() }
        }
    }

    /// Waits until the stream has reported an end. False when it did not in
    /// time.
    func waitForEnd(seconds: Double = 20) -> Bool {
        endSignal.wait(timeout: .now() + seconds) == .success
    }

    /// Waits until `condition` holds, looking again after every event. False
    /// when it did not hold in time.
    func waitUntil(seconds: Double = 20, _ condition: (StreamRecorder) -> Bool) -> Bool {
        let deadline = DispatchTime.now() + seconds
        while !condition(self) {
            if eventSignal.wait(timeout: deadline) == .timedOut { return condition(self) }
        }
        return true
    }

    /// Returns when everything already handed to the queue has run.
    func settle() {
        queue.sync {}
    }

    var events: [RemoteByteStreamEvent] { state.withLock { $0.events } }
    /// How many events did not arrive on the queue. Always zero for a
    /// stream that keeps its contract.
    var eventsOffQueue: Int { state.withLock { $0.offQueue } }

    /// The bytes of every `.bytes` event, joined.
    var bytes: [UInt8] {
        events.flatMap { event -> [UInt8] in
            if case .bytes(let data) = event { return Array(data) }
            return []
        }
    }

    /// The size of each piece, in order.
    var pieces: [Int] {
        events.compactMap { event -> Int? in
            if case .bytes(let data) = event { return data.count }
            return nil
        }
    }

    /// The total the stream reported as sent.
    var sent: Int {
        events.reduce(0) { total, event in
            if case .sent(let count) = event { return total + count }
            return total
        }
    }

    /// Every end the stream reported. A stream that keeps its contract
    /// reports one.
    var ends: [RemoteByteStreamEnd] {
        events.compactMap { event -> RemoteByteStreamEnd? in
            if case .ended(let end) = event { return end }
            return nil
        }
    }
}
