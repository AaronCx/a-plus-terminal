import Foundation
import Synchronization

/// Counts the bytes received from the transport for as long as anything
/// refers to them (docs/protocol/rfb.md, section 19, row 24).
///
/// Why whole pieces are counted and not the bytes that are kept: a slice of
/// a received piece keeps the whole piece in memory. A server, or anyone on
/// the path of this unencrypted protocol, can send a one-pixel update
/// followed by a quarter megabyte of colour-map entries, which are read and
/// dropped, again and again. Each piece is then pinned by a slice of a few
/// bytes, and a count of those bytes would see nothing while hundreds of
/// megabytes were held.
///
/// The link reads `retained` after every piece and stops asking for more at
/// the high mark. `Sendable`: its state is two atomic counters, because the
/// last reference to a piece is let go on whichever thread held it.
///
/// A test can have a second one count the memory the client asks for itself
/// (`RFBLimits.memory`).
final class ChunkLedger: Sendable, Equatable {
    private let held = Atomic<Int>(0)
    private let highest = Atomic<Int>(0)

    init() {}

    /// Bytes alive now.
    var retained: Int { held.load(ordering: .relaxed) }

    /// The most there ever was. Tests and the fuzzer read it.
    var peak: Int { highest.load(ordering: .relaxed) }

    /// A ledger is equal to itself only.
    static func == (one: ChunkLedger, other: ChunkLedger) -> Bool { one === other }

    fileprivate func add(_ count: Int) {
        let now = held.add(count, ordering: .relaxed).newValue
        var seen = highest.load(ordering: .relaxed)
        while now > seen {
            let (done, current) = highest.compareExchange(expected: seen, desired: now, ordering: .relaxed)
            if done { break }
            seen = current
        }
    }

    fileprivate func remove(_ count: Int) {
        held.subtract(count, ordering: .relaxed)
    }
}

/// One piece of received bytes, or one unit the framer put together. It is
/// on the ledger at its whole size from the moment it is made until its last
/// reference is gone: there is no call to release it that could be
/// forgotten.
final class Chunk: Sendable {
    let data: Data
    private let ledger: ChunkLedger

    init(_ data: Data, ledger: ChunkLedger) {
        self.data = data
        self.ledger = ledger
        ledger.add(data.count)
    }

    deinit {
        ledger.remove(data.count)
    }

    var count: Int { data.count }

    /// Every byte of it.
    var whole: ChunkSlice { ChunkSlice(chunk: self, range: 0..<data.count) }
}

/// Memory the client asked the system for, on a ledger for as long as
/// whoever owns the memory holds this. Made by `RFBLimits.counted`, and only
/// in a test: without a ledger there is none, and nothing is counted.
final class CountedMemory: Sendable {
    let count: Int
    private let ledger: ChunkLedger

    init(_ count: Int, ledger: ChunkLedger) {
        self.count = count
        self.ledger = ledger
        ledger.add(count)
    }

    deinit {
        ledger.remove(count)
    }
}

/// Some of a chunk's bytes, with the chunk itself. This is the only form in
/// which received bytes travel between the stages of the client, so
/// whatever holds a slice keeps its chunk on the ledger.
///
/// `range` counts from the chunk's first byte, whatever indices the chunk's
/// own data has. A range that reaches outside the chunk is cut to it when
/// the slice is made, so reading a slice cannot trap.
struct ChunkSlice: Sendable {
    let chunk: Chunk
    let range: Range<Int>

    init(chunk: Chunk, range: Range<Int>) {
        self.chunk = chunk
        let lower = min(max(0, range.lowerBound), chunk.count)
        let upper = min(max(lower, range.upperBound), chunk.count)
        self.range = lower..<upper
    }

    var count: Int { range.count }
    var isEmpty: Bool { range.isEmpty }

    /// A part of this slice. `part` counts from this slice's first byte and
    /// is cut to the slice.
    func sub(_ part: Range<Int>) -> ChunkSlice {
        let lower = min(max(0, part.lowerBound), count)
        let upper = min(max(lower, part.upperBound), count)
        return ChunkSlice(chunk: chunk, range: (range.lowerBound + lower)..<(range.lowerBound + upper))
    }

    /// The bytes, for reading in place and never for keeping: a `Data` that
    /// outlived the slice would hold the chunk's memory off the ledger.
    var bytes: Data {
        let start = chunk.data.startIndex
        return chunk.data[(start + range.lowerBound)..<(start + range.upperBound)]
    }

    /// Calls `body` with the bytes where they lie.
    func withBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try chunk.data.withUnsafeBytes { raw in
            try body(UnsafeRawBufferPointer(rebasing: raw[range]))
        }
    }
}
