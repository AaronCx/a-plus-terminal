import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The framer and the decoders on the calling thread, with no actor and no
/// queue between them, over a `GuardedCanvas`: the server's bytes in, pixels
/// out. What the unit tests and the notes' vectors are run through.
///
/// It does with the framer's items what the connection's decoding stage
/// does with them, in the same order: a rectangle's beginning opens a
/// decoder on a canvas of the framebuffer, its bytes are fed, its end
/// closes it; a resize makes a new framebuffer that keeps the shared
/// top-left part; an update's end stops the writing.
final class DecodeHarness {
    /// What the tests list in SetEncodings unless they say otherwise:
    /// everything a decoder exists for.
    static let listed: [Int32] = [
        RFBNumbers.Encoding.copyRect, RFBNumbers.Encoding.hextile, RFBNumbers.Encoding.zrle,
        RFBNumbers.PseudoEncoding.cursor, RFBNumbers.PseudoEncoding.desktopSize, RFBNumbers.PseudoEncoding.lastRect,
    ]

    let format: RFBPixelFormat
    /// The framebuffer as it is now. A resize replaces it.
    private(set) var canvas: GuardedCanvas
    /// The framebuffers before each resize, oldest first.
    private(set) var earlier: [GuardedCanvas] = []
    private var framer: ServerMessageFramer
    private var decoder: RectangleDecoder
    private let ledger = ChunkLedger()
    private let atStart: Bool

    /// The first failure, of the framer or of a decoder. Nothing is fed
    /// after it.
    private(set) var failure: RFBFailure?
    /// Updates whose end was reached.
    private(set) var updatesEnded = 0
    /// Every pixel rectangle that began since the last resize, which is
    /// every one the framer accepted, and those of them that were
    /// completed.
    private(set) var begun: [PixelRect] = []
    private(set) var completed: [PixelRect] = []
    /// Every pointer shape that was completed; nil is the empty shape.
    private(set) var cursors: [CursorPixels?] = []
    private(set) var resizes: [RemotePixelSize] = []
    private(set) var cutTexts: [[UInt8]] = []

    // What the client did to get there, and what it held.
    /// Pieces handed to the framer.
    private(set) var pieces = 0
    /// Items the framer made.
    private(set) var items = 0
    /// The most by which twice a piece's items exceeded its bytes: 6 at
    /// most (docs/protocol/rfb.md, section 19, row 25).
    private(set) var mostItemsAheadOfBytes = 0
    /// The most bytes the framer held of a unit it was putting together.
    private(set) var mostAssembling = 0
    private(set) var largestPiece = 0
    /// The largest framebuffer there was, by its pixels.
    private(set) var largestSize: RemotePixelSize
    /// The rectangles that began on each of `earlier`.
    private(set) var begunEarlier: [[PixelRect]] = []
    private let limits: RFBLimits
    /// The framebuffer in use, on the ledger of the client's own memory, as
    /// `RFBFramebuffer.make` puts one there.
    private var canvasMemory: CountedMemory?

    /// - Parameter scratch: the decoders' memory, for a caller that makes
    ///   thousands of harnesses and will not build a colour table for each.
    init?(width: Int, height: Int, format: RFBPixelFormat, listed: [Int32] = DecodeHarness.listed,
          limits: RFBLimits = .standard, atStart: Bool = false, patterned: Bool = true, scratch: DecodeScratch? = nil) {
        guard let canvas = GuardedCanvas(width: width, height: height, atStart: atStart, patterned: patterned) else { return nil }
        if let scratch {
            decoder = RectangleDecoder(scratch: scratch, limits: limits)
        } else {
            guard let made = try? RectangleDecoder(format: format, limits: limits) else { return nil }
            decoder = made
        }
        self.format = format
        self.canvas = canvas
        self.atStart = atStart
        self.limits = limits
        largestSize = RemotePixelSize(width: width, height: height)
        canvasMemory = limits.counted(4 * width * height)
        framer = ServerMessageFramer(format: format, size: RemotePixelSize(width: width, height: height),
                                     listed: ListedExtensions(encodings: listed), limits: limits, ledger: ledger)
    }

    var hextileViolations: Int { decoder.hextileViolations }
    /// How many times the decoders' scratch memory asked the system for
    /// memory.
    var scratchAllocations: Int { decoder.scratch.allocations }
    /// Whether the stream stands between two messages.
    var isBetweenMessages: Bool { framer.isBetweenMessages }
    /// Received bytes that something still refers to.
    var retainedBytes: Int { ledger.retained }
    /// The most received bytes that were held at any moment.
    var mostRetainedBytes: Int { ledger.peak }

    /// Feeds `stream`, cut into pieces as `chunking` says, each piece a
    /// chunk of its own. Returns the failure, if this or an earlier call
    /// ended in one.
    @discardableResult
    func play(_ stream: [UInt8], chunking: StreamChunking = .whole) -> RFBFailure? {
        for piece in chunking.split(stream) where failure == nil {
            // In a slice that does not start at index zero, as a slice of a
            // larger buffer does not.
            let padded = Data([0x5a, 0xa5, 0x5a] + piece)
            let chunk = Chunk(padded[3...], ledger: ledger)
            let before = items
            do {
                try framer.consume(chunk.whole) { (item: FramedItem) throws(RFBFailure) in
                    self.items += 1
                    try self.handle(item)
                }
            } catch {
                failure = error
            }
            pieces += 1
            largestPiece = max(largestPiece, piece.count)
            mostItemsAheadOfBytes = max(mostItemsAheadOfBytes, 2 * (items - before) - piece.count)
            mostAssembling = max(mostAssembling, framer.assemblingBytes)
        }
        return failure
    }

    private func handle(_ item: FramedItem) throws(RFBFailure) {
        switch item {
        case .updateBegin, .shutdown:
            break
        case .rectBegin(let header, let plan):
            begun.append(header.rect)
            try decoder.begin(header, plan, on: canvas.framebuffer)
        case .cursor(let hotspotX, let hotspotY, let width, let height):
            try decoder.beginCursor(hotspotX: hotspotX, hotspotY: hotspotY, width: width, height: height)
        case .payload(let slice):
            try decoder.feed(slice)
        case .rectEnd:
            switch try decoder.finish() {
            case .pixels(let rect): completed.append(rect)
            case .cursor(let shape): cursors.append(shape)
            }
        case .resize(let size, _):
            // docs/protocol/rfb.md, section 8.2: a new surface, the shared
            // top-left part copied, the rest black.
            canvas.framebuffer.endWriting()
            guard let next = GuardedCanvas(width: size.width, height: size.height, atStart: atStart, patterned: false) else {
                throw .outOfMemory(width: size.width, height: size.height)
            }
            let nextMemory = limits.counted(4 * size.width * size.height)
            try next.framebuffer.copySharedTopLeft(from: canvas.framebuffer)
            next.rebase()
            earlier.append(canvas)
            begunEarlier.append(begun)
            canvas = next
            canvasMemory = nextMemory
            if size.width * size.height > largestSize.width * largestSize.height { largestSize = size }
            begun = []
            completed = []
            resizes.append(size)
        case .updateEnd:
            canvas.framebuffer.endWriting()
            updatesEnded += 1
        case .cutText(let slice, _):
            cutTexts.append(slice.withBytes { Array($0) })
        }
    }

    /// Whether nothing changed outside the rectangles the framer accepted,
    /// in every framebuffer there was.
    var isContained: Bool {
        for (one, rectangles) in zip(earlier, begunEarlier) where !one.isUnchanged(outside: rectangles) { return false }
        return canvas.isUnchanged(outside: begun)
    }

    // MARK: The checks every decoder test ends with

    /// Every pixel that was stored has 255 in its fourth byte, in every
    /// framebuffer there was, and nothing changed outside the rectangles
    /// the framer accepted. Nothing received is still held.
    func assertSound(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        for one in earlier + [canvas] {
            one.assertStoredPixelsAreOpaque(message, file: file, line: line)
        }
        canvas.assertUnchanged(outside: begun, message, file: file, line: line)
        XCTAssertEqual(ledger.retained, 0, "received bytes are still held \(message)", file: file, line: line)
    }
}
