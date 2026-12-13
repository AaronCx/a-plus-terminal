import XCTest
@testable import PlusRFB

/// The accounting of received bytes (docs/protocol/rfb.md, section 19, row
/// 24): every received piece counts at its whole size for as long as
/// anything refers to any part of it.
final class ChunkTests: XCTestCase {
    func testAChunkIsCountedFromItsCreationToItsLastReference() {
        let ledger = ChunkLedger()
        XCTAssertEqual(ledger.retained, 0)
        XCTAssertEqual(ledger.peak, 0)

        var first: Chunk? = Chunk(Data(count: 1_000), ledger: ledger)
        XCTAssertEqual(first?.count, 1_000)
        XCTAssertEqual(ledger.retained, 1_000)
        var second: Chunk? = Chunk(Data(count: 300), ledger: ledger)
        XCTAssertEqual(ledger.retained, 1_300)
        XCTAssertEqual(ledger.peak, 1_300)

        first = nil
        XCTAssertEqual(ledger.retained, 300)
        second = nil
        XCTAssertEqual(ledger.retained, 0)
        // The most there ever was stays known.
        XCTAssertEqual(ledger.peak, 1_300)
        XCTAssertNil(first)
        XCTAssertNil(second)

        // A chunk of no bytes counts for nothing and is harmless.
        let empty = Chunk(Data(), ledger: ledger)
        XCTAssertEqual(empty.whole.count, 0)
        XCTAssertTrue(empty.whole.isEmpty)
        XCTAssertEqual(empty.whole.withBytes { $0.count }, 0)
        XCTAssertEqual(ledger.retained, 0)
    }

    func testOneKeptByteKeepsTheWholeChunkCounted() {
        // A slice of one byte holds the whole piece in memory, so the whole
        // piece is what the ledger shows.
        let ledger = ChunkLedger()
        var kept: [ChunkSlice] = []
        for index in 0..<10 {
            let chunk = Chunk(Data(repeating: UInt8(index), count: 4_096), ledger: ledger)
            kept.append(chunk.whole.sub(100..<101))
        }
        XCTAssertEqual(kept.map(\.count).reduce(0, +), 10)
        XCTAssertEqual(ledger.retained, 10 * 4_096)
        XCTAssertEqual(kept[7].withBytes { Array($0) }, [7])
        kept.removeFirst(4)
        XCTAssertEqual(ledger.retained, 6 * 4_096)
        kept.removeAll()
        XCTAssertEqual(ledger.retained, 0)
        XCTAssertEqual(ledger.peak, 10 * 4_096)
    }

    func testAReaderThatStopsAtTheMarkBoundsWhatIsHeld() {
        // The pattern that counting kept bytes cannot bound: one byte kept
        // of every piece, 2,000 pieces. With whole pieces on the ledger, a
        // reader that stops at the high mark and goes on below the low one
        // never holds more than the mark and one piece. Scaled down a
        // thousand times from rfb.md 19, row 24: pieces of 256 bytes, marks
        // of 8,192 and 2,048.
        let piece = 256, high = 8_192, low = 2_048
        let ledger = ChunkLedger()
        var waiting: [ChunkSlice] = []
        var pauses = 0
        for index in 0..<2_000 {
            let chunk = Chunk(Data(repeating: UInt8(truncatingIfNeeded: index), count: piece), ledger: ledger)
            waiting.append(chunk.whole.sub(10..<11))
            if ledger.retained >= high {
                // The reader stops asking; the decoder takes what waits.
                pauses += 1
                while ledger.retained >= low { waiting.removeFirst() }
            }
        }
        XCTAssertGreaterThan(pauses, 50)
        XCTAssertLessThanOrEqual(ledger.peak, high + piece)
        XCTAssertGreaterThanOrEqual(ledger.peak, high)
        waiting.removeAll()
        XCTAssertEqual(ledger.retained, 0)
    }

    func testASliceCountsFromItsChunksFirstByteWhateverTheDataIndices() {
        let ledger = ChunkLedger()
        // The data is itself a slice of a larger buffer: its first index is
        // not zero.
        let buffer = Data((0..<100).map { UInt8($0) })
        let chunk = Chunk(buffer[40..<60], ledger: ledger)
        XCTAssertEqual(chunk.count, 20)
        XCTAssertEqual(ledger.retained, 20)
        XCTAssertEqual(chunk.whole.range, 0..<20)
        XCTAssertEqual(chunk.whole.withBytes { Array($0) }, Array(40..<60))
        XCTAssertEqual(Array(chunk.whole.bytes), Array(40..<60))

        let middle = chunk.whole.sub(5..<8)
        XCTAssertEqual(middle.range, 5..<8)
        XCTAssertEqual(middle.withBytes { Array($0) }, [45, 46, 47])
        XCTAssertEqual(Array(middle.bytes), [45, 46, 47])
        XCTAssertTrue(middle.chunk === chunk)
        // A part of a part counts from the part's first byte.
        let inner = middle.sub(1..<3)
        XCTAssertEqual(inner.range, 6..<8)
        XCTAssertEqual(inner.withBytes { Array($0) }, [46, 47])
        // An empty part, anywhere.
        XCTAssertEqual(middle.sub(3..<3).range, 8..<8)
        XCTAssertEqual(middle.sub(3..<3).withBytes { $0.count }, 0)
    }

    func testARangeOutsideIsCutAndNeverTraps() {
        let ledger = ChunkLedger()
        let chunk = Chunk(Data([1, 2, 3, 4]), ledger: ledger)
        XCTAssertEqual(ChunkSlice(chunk: chunk, range: 2..<99).range, 2..<4)
        XCTAssertEqual(ChunkSlice(chunk: chunk, range: -5..<2).range, 0..<2)
        XCTAssertEqual(ChunkSlice(chunk: chunk, range: 50..<99).range, 4..<4)
        XCTAssertEqual(ChunkSlice(chunk: chunk, range: -9..<(-3)).range, 0..<0)
        XCTAssertEqual(ChunkSlice(chunk: chunk, range: 2..<99).withBytes { Array($0) }, [3, 4])

        let part = chunk.whole.sub(1..<3)
        XCTAssertEqual(part.sub(1..<99).range, 2..<3)
        XCTAssertEqual(part.sub(-4..<1).range, 1..<2)
        XCTAssertEqual(part.sub(7..<9).range, 3..<3)
        XCTAssertEqual(part.sub(7..<9).withBytes { $0.count }, 0)
        XCTAssertEqual(Array(part.sub(0..<Int.max).bytes), [2, 3])
    }

    func testTheLedgerIsRightWhenChunksAreLetGoOnManyThreads() {
        // The last reference to a chunk is dropped on whichever thread held
        // it: the link, the decoder, a worker.
        let ledger = ChunkLedger()
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            var held: [Chunk] = []
            for index in 0..<2_000 {
                held.append(Chunk(Data(count: 1 + (index + worker) % 64), ledger: ledger))
                if held.count > 20 { held.removeFirst(7) }
            }
        }
        XCTAssertEqual(ledger.retained, 0)
        XCTAssertGreaterThan(ledger.peak, 0)
        // Never more than every worker holding its most at once.
        XCTAssertLessThanOrEqual(ledger.peak, 8 * 21 * 64)
    }
}
