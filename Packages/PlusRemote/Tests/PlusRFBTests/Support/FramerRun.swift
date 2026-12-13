import Foundation
import RemoteCore
@testable import PlusRFB

/// A framed item as a test compares it: with the bytes themselves in place
/// of the slices that carried them.
enum Seen: Equatable {
    case updateBegin
    case rectBegin(RectHeader, RectPlan)
    case payload([UInt8])
    case rectEnd
    case resize(width: Int, height: Int, ResizeCause)
    case cursor(hotspotX: Int, hotspotY: Int, width: Int, height: Int)
    case updateEnd(byteCount: Int)
    case cutText([UInt8], truncated: Bool)
    case shutdown

    init(_ item: FramedItem) {
        switch item {
        case .updateBegin: self = .updateBegin
        case .rectBegin(let header, let plan): self = .rectBegin(header, plan)
        case .payload(let slice): self = .payload(slice.withBytes { Array($0) })
        case .rectEnd: self = .rectEnd
        case .resize(let size, let cause): self = .resize(width: size.width, height: size.height, cause)
        case .cursor(let x, let y, let width, let height):
            self = .cursor(hotspotX: x, hotspotY: y, width: width, height: height)
        case .updateEnd(let count): self = .updateEnd(byteCount: count)
        case .cutText(let slice, let truncated): self = .cutText(slice.withBytes { Array($0) }, truncated: truncated)
        case .shutdown: self = .shutdown
        }
    }
}

/// One stream of the server's bytes put through a `ServerMessageFramer`,
/// cut into pieces, each piece a chunk of its own as the link will make
/// them.
struct FramerRun {
    /// The items, with the payload of one rectangle joined: how a
    /// rectangle's bytes are cut into items follows the chunks, and what
    /// they say must not.
    var items: [Seen] = []
    var failure: RFBFailure?
    /// The most items one chunk produced.
    var mostItemsFromOneChunk = 0
    /// The most by which twice a chunk's items exceeded its bytes: 6 at
    /// most, whatever the stream (docs/protocol/rfb.md, section 19, row 25).
    var mostItemsAheadOfBytes = 0
    /// How many `payload` items there were before they were joined.
    var payloadItems = 0
    /// The most bytes the framer held of a unit it was putting together.
    var mostAssembling = 0
    var isBetweenMessages = false
    var size = RemotePixelSize(width: 0, height: 0)
    var bells = 0
    /// The ledger's peak, and what it still counted once every item had
    /// been let go.
    var ledgerPeak = 0
    var retainedAfterwards = 0
    /// How many of the stream's bytes had been handed over.
    var offered = 0
    var largestPiece = 0

    static func play(_ stream: [UInt8], chunking: StreamChunking = .whole,
                     format: RFBPixelFormat = .bits32,
                     size: RemotePixelSize = RemotePixelSize(width: 800, height: 600),
                     listed: [Int32] = [1, 5, 16, -239, -223, -224],
                     limits: RFBLimits = .standard) -> FramerRun {
        let ledger = ChunkLedger()
        var framer = ServerMessageFramer(format: format, size: size, listed: ListedExtensions(encodings: listed),
                                         limits: limits, ledger: ledger)
        var run = FramerRun()
        run.feed(stream, to: &framer, chunking: chunking, ledger: ledger)
        run.ledgerPeak = ledger.peak
        run.retainedAfterwards = ledger.retained
        return run
    }

    /// Feeds more bytes to a framer that a test keeps.
    mutating func feed(_ stream: [UInt8], to framer: inout ServerMessageFramer, chunking: StreamChunking = .whole,
                       ledger: ChunkLedger) {
        for piece in chunking.split(stream) where failure == nil {
            // The bytes sit in a slice that does not start at index zero,
            // as a slice of a larger buffer does not.
            let padded = Data([0xa5, 0x5a, 0xa5] + piece)
            let chunk = Chunk(padded[3...], ledger: ledger)
            offered += piece.count
            largestPiece = max(largestPiece, piece.count)
            var fromThisChunk = 0
            do {
                try framer.consume(chunk.whole) { item in
                    fromThisChunk += 1
                    self.append(Seen(item))
                }
            } catch {
                failure = error
            }
            mostItemsFromOneChunk = max(mostItemsFromOneChunk, fromThisChunk)
            mostItemsAheadOfBytes = max(mostItemsAheadOfBytes, 2 * fromThisChunk - piece.count)
            mostAssembling = max(mostAssembling, framer.assemblingBytes)
        }
        isBetweenMessages = framer.isBetweenMessages
        size = framer.size
        bells = framer.bells
    }

    private mutating func append(_ seen: Seen) {
        if case .payload(let more) = seen {
            payloadItems += 1
            if case .payload(let bytes)? = items.last {
                items[items.count - 1] = .payload(bytes + more)
                return
            }
        }
        items.append(seen)
    }
}

// MARK: Bytes of the server's messages, for tests to put streams together

/// U16, most significant byte first.
func u16(_ value: Int) -> [UInt8] {
    [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
}

/// U32, most significant byte first.
func u32(_ value: UInt32) -> [UInt8] {
    [UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
     UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
}

/// The 4 bytes that open a FramebufferUpdate (rfb.md 6.1).
func updateHeader(rectangles: Int) -> [UInt8] {
    [0, 0] + u16(rectangles)
}

/// The 12 bytes that open a rectangle (rfb.md 6.1).
func rectHeader(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ encoding: Int32) -> [UInt8] {
    u16(x) + u16(y) + u16(width) + u16(height) + u32(UInt32(bitPattern: encoding))
}

/// One update that holds these rectangles, each a header and its data.
func update(_ rectangles: [[UInt8]]) -> [UInt8] {
    updateHeader(rectangles: rectangles.count) + rectangles.flatMap { $0 }
}
