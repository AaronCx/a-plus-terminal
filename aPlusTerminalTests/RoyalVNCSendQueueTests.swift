import XCTest
// @testable RoyalVNCKit: the SDK's internal send queue and the key messages
// in it.
@testable import RoyalVNCKit
@testable import aPlusTerminal

/// RoyalVNC's send queue, used the way live input uses it: the app adds key
/// and pointer events on the main thread while the SDK's send task removes
/// them, and the SDK's handshake empties the queue once from a task of its
/// own. Upstream's queue was a struct around an array with no lock. The
/// vendored copy gives it one (the patch record is the header of the vendored
/// manifest), and these tests pin that patch: run under the thread sanitizer
/// they report a race without it. They go when RoyalVNC goes.
@MainActor
final class RoyalVNCSendQueueTests: XCTestCase {
    /// How many key events each test adds.
    private static let total = 50_000
    /// How far the adding side may run ahead of the other one. Removing from
    /// the SDK's queue moves everything behind the removed element, so a
    /// queue that is allowed to grow makes the test slow without making it
    /// stricter; paced input keeps the real queue short too.
    private static let lead = 256

    /// The adapter as in the app, never connected: nothing but the test
    /// touches its queue.
    private func makeAdapter() -> RoyalVNCConnectionAdapter {
        RoyalVNCConnectionAdapter(server: Server(name: "studio", host: "example.invalid", username: "",
                                                 kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none))
    }

    /// A value two threads read and write. The lock here is the test's own
    /// book-keeping: the queue under test is never touched while it is held.
    private final class Shared<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value

        init(_ value: Value) {
            self.value = value
        }

        func get() -> Value {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set(_ new: Value) {
            lock.lock()
            defer { lock.unlock() }
            value = new
        }
    }

    /// The first position at which `keys` is not `first`, `first + 1`, ...
    private func firstBreak(in keys: [UInt32], from first: Int) -> Int? {
        keys.indices.first { keys[$0] != UInt32(first + $0) }
    }

    /// One task removes, as the SDK's send task does, while the main thread
    /// adds 50,000 key events, as the app does: every one arrives, in order.
    func testEveryEventAddedWhileATaskRemovesArrivesInOrder() async {
        let adapter = makeAdapter()
        let connection = adapter.connection
        let total = Self.total
        let finished = Shared(false)
        let removed = Shared(0)
        let remover = Task.detached(priority: .high) { () -> [UInt32] in
            var keys: [UInt32] = []
            keys.reserveCapacity(total)
            while true {
                // Read before the queue is: if the adding was over by then,
                // an empty queue now is the end.
                let wasFinished = finished.get()
                if let message = connection.clientToServerMessageQueue.dequeue() {
                    if let event = message as? VNCProtocol.KeyEvent {
                        keys.append(event.key)
                    }
                    removed.set(keys.count)
                } else if wasFinished {
                    return keys
                } else {
                    await Task.yield()
                }
            }
        }
        for index in 0..<total {
            // The key's number is its place in the order.
            connection.keyDown(VNCKeyCode(UInt32(index)))
            while index - removed.get() > Self.lead {
                await Task.yield()
            }
        }
        finished.set(true)
        let received = await remover.value
        XCTAssertEqual(received.count, total, "an event was lost or came twice")
        XCTAssertNil(firstBreak(in: received, from: 0), "the events left in another order than they were added")
    }

    /// One task empties the queue again and again, as the SDK's handshake
    /// does once, while the main thread adds: nothing crashes, and what is
    /// left at the end is what was added after the last emptying, whole and
    /// in order (or nothing).
    func testEmptyingWhileAnotherThreadAddsLeavesOnlyLaterEvents() async {
        let adapter = makeAdapter()
        let connection = adapter.connection
        let total = Self.total
        let finished = Shared(false)
        let clears = Shared(0)
        let clearer = Task.detached(priority: .high) {
            var count = 0
            while !finished.get() {
                connection.clientToServerMessageQueue.clear()
                count += 1
                clears.set(count)
                await Task.yield()
            }
        }
        var seen = 0
        for index in 0..<total {
            connection.keyDown(VNCKeyCode(UInt32(index)))
            if index % Self.lead == Self.lead - 1 {
                // Let the other side empty the queue at least once more.
                while clears.get() == seen {
                    await Task.yield()
                }
                seen = clears.get()
            }
        }
        finished.set(true)
        await clearer.value
        XCTAssertGreaterThanOrEqual(clears.get(), total / Self.lead, "the queue was emptied while it was being added to")

        var left: [UInt32] = []
        while let message = connection.clientToServerMessageQueue.dequeue() {
            if let event = message as? VNCProtocol.KeyEvent {
                left.append(event.key)
            }
        }
        XCTAssertTrue(connection.clientToServerMessageQueue.isEmpty)
        XCTAssertLessThanOrEqual(left.count, total)
        XCTAssertNil(firstBreak(in: left, from: total - left.count),
                     "what is left is not the newest events in order: \(left.prefix(8))...")
    }
}
