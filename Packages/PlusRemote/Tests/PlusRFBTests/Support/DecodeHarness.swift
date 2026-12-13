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

    init?(width: Int, height: Int, format: RFBPixelFormat, listed: [Int32] = DecodeHarness.listed,
          limits: RFBLimits = .standard, atStart: Bool = false, patterned: Bool = true) {
        guard let canvas = GuardedCanvas(width: width, height: height, atStart: atStart, patterned: patterned),
              let decoder = try? RectangleDecoder(format: format, limits: limits) else { return nil }
        self.format = format
        self.canvas = canvas
        self.decoder = decoder
        self.atStart = atStart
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
            do {
                try framer.consume(chunk.whole) { (item: FramedItem) throws(RFBFailure) in
                    try self.handle(item)
                }
            } catch {
                failure = error
            }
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
            try next.framebuffer.copySharedTopLeft(from: canvas.framebuffer)
            next.rebase()
            earlier.append(canvas)
            canvas = next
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
