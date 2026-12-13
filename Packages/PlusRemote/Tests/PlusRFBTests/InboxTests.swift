import Foundation
import Synchronization
import XCTest
@testable import PlusRFB

/// The queue between reading and decoding, and the slot in which the newest
/// shape or text waits for the main actor.
final class InboxTests: XCTestCase {
    /// An item that can be told from every other.
    private func item(_ number: Int) -> FramedItem { .updateEnd(byteCount: number) }

    private func number(_ item: FramedItem?) -> Int? {
        guard case .updateEnd(let number) = item else { return nil }
        return number
    }

    // MARK: Order and drains

    func testItemsComeOutInTheOrderTheyWentIn() {
        let inbox = Inbox()
        // Pushed and popped in uneven bursts, so that the ring wraps at
        // every place it can, and grows while it is wrapped.
        var generator = SplitMix64(seed: 8_001)
        var pushed = 0
        var popped = 0
        for _ in 0..<2_000 {
            for _ in 0..<generator.below(40) {
                _ = inbox.push(item(pushed))
                pushed += 1
            }
            for _ in 0..<generator.below(39) where popped < pushed {
                XCTAssertEqual(number(inbox.pop()), popped)
                popped += 1
            }
            XCTAssertEqual(inbox.count, pushed - popped)
        }
        while popped < pushed {
            XCTAssertEqual(number(inbox.pop()), popped)
            popped += 1
        }
        XCTAssertNil(inbox.pop())
        XCTAssertGreaterThan(pushed, 30_000)
        XCTAssertGreaterThan(inbox.peak, 1_024, "the ring never had to grow")
    }

    func testADrainIsAskedForOnlyWhenNoneIsUnderWay() {
        let inbox = Inbox()
        XCTAssertTrue(inbox.push(item(0)), "the first item wakes the decoder")
        XCTAssertFalse(inbox.push(item(1)), "a drain is scheduled already")
        XCTAssertNotNil(inbox.pop())
        XCTAssertFalse(inbox.push(item(2)), "the drain is running")
        XCTAssertNotNil(inbox.pop())
        XCTAssertNotNil(inbox.pop())
        XCTAssertFalse(inbox.push(item(3)), "it has not ended: nothing has been found missing yet")
        XCTAssertNotNil(inbox.pop())
        XCTAssertNil(inbox.pop(), "this ends the drain")
        XCTAssertTrue(inbox.push(item(4)), "and the next item needs a new one")
    }

    func testNoItemIsLeftBehindBetweenTwoThreads() {
        // One thread pushes, a serial queue drains as the decoder does.
        // Every item arrives, once, in order, however the two interleave.
        let inbox = Inbox()
        let queue = DispatchQueue(label: "plusrfb.test.drain")
        let seen = Mutex<[Int]>([])
        let total = 50_000
        for number in 0..<total where inbox.push(item(number)) {
            queue.async {
                while let item = inbox.pop() {
                    if case .updateEnd(let number) = item { seen.withLock { $0.append(number) } }
                }
            }
        }
        queue.sync {}
        XCTAssertEqual(seen.withLock { $0 }, Array(0..<total))
        XCTAssertEqual(inbox.count, 0)
    }

    // MARK: What an item holds

    func testAnItemThatWasTakenHoldsItsBytesNoLonger() {
        let ledger = ChunkLedger()
        let inbox = Inbox()
        for _ in 0..<10 { _ = inbox.push(.payload(Chunk(Data(count: 100), ledger: ledger).whole)) }
        XCTAssertEqual(ledger.retained, 1_000)
        for left in (0..<10).reversed() {
            _ = inbox.pop()
            XCTAssertEqual(ledger.retained, left * 100, "the ring kept an item that was taken")
        }
    }

    func testAClosedInboxLetsGoOfEverythingAndTakesNothing() {
        let ledger = ChunkLedger()
        let inbox = Inbox()
        for _ in 0..<5 { _ = inbox.push(.payload(Chunk(Data(count: 100), ledger: ledger).whole)) }
        inbox.close()
        XCTAssertEqual(ledger.retained, 0)
        XCTAssertEqual(inbox.count, 0)
        XCTAssertFalse(inbox.push(.payload(Chunk(Data(count: 100), ledger: ledger).whole)))
        XCTAssertEqual(ledger.retained, 0)
        XCTAssertNil(inbox.pop())
        XCTAssertFalse(inbox.push(item(1)), "not even after the drain has ended")
    }

    // MARK: A reader that stopped

    func testAReaderThatStoppedIsToldOnce() {
        let inbox = Inbox()
        for number in 0..<10 { _ = inbox.push(item(number)) }
        XCTAssertFalse(inbox.readerCanGoOn(below: 100), "no reader has stopped")
        inbox.readerStopped()
        XCTAssertFalse(inbox.readerCanGoOn(below: 10), "ten items are not fewer than ten")
        _ = inbox.pop()
        XCTAssertTrue(inbox.readerCanGoOn(below: 10))
        XCTAssertFalse(inbox.readerCanGoOn(below: 10), "it was told")
        inbox.readerStopped()
        XCTAssertTrue(inbox.readerCanGoOn(below: 10), "each time it stops is a new one")
    }

    // MARK: The slot

    func testTheNewestValueWins() {
        let slot = LatestSlot<String>()
        XCTAssertNil(slot.take())
        XCTAssertTrue(slot.put("one"), "nothing was waiting: the event has to be sent")
        XCTAssertFalse(slot.put("two"), "its event is on the way")
        XCTAssertFalse(slot.put("three"))
        XCTAssertEqual(slot.take(), "three")
        XCTAssertNil(slot.take())
        XCTAssertTrue(slot.put("four"))
        XCTAssertEqual(slot.take(), "four")
    }

    func testASlotKeepsOneValueAndNoMore() {
        final class Counted: Sendable {
            let alive: Atomic<Int>
            init() { alive = Atomic(0) }
        }
        final class Value: Sendable {
            private let counted: Counted
            init(_ counted: Counted) {
                self.counted = counted
                counted.alive.add(1, ordering: .relaxed)
            }
            deinit { counted.alive.subtract(1, ordering: .relaxed) }
        }
        let counted = Counted()
        let slot = LatestSlot<Value>()
        for _ in 0..<1_000 { _ = slot.put(Value(counted)) }
        XCTAssertEqual(counted.alive.load(ordering: .relaxed), 1)
        _ = slot.take()
        XCTAssertEqual(counted.alive.load(ordering: .relaxed), 0)
    }
}
