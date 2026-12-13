import Foundation
import RemoteCore

/// The header of one rectangle of a FramebufferUpdate (docs/protocol/rfb.md,
/// section 6.1).
///
/// The four numbers are 16 bits on the wire and are kept that way, because
/// headers wait in a queue by the thousand. They are read as `Int`, so that
/// no sum or product of them can overflow.
struct RectHeader: Sendable, Equatable {
    private let wireX: UInt16
    private let wireY: UInt16
    private let wireWidth: UInt16
    private let wireHeight: UInt16
    let encoding: Int32

    var x: Int { Int(wireX) }
    var y: Int { Int(wireY) }
    var width: Int { Int(wireWidth) }
    var height: Int { Int(wireHeight) }

    /// A number outside what 16 bits can say counts as the nearest bound:
    /// no header off the wire holds one.
    init(x: Int, y: Int, width: Int, height: Int, encoding: Int32) {
        wireX = UInt16(clamping: x)
        wireY = UInt16(clamping: y)
        wireWidth = UInt16(clamping: width)
        wireHeight = UInt16(clamping: height)
        self.encoding = encoding
    }

    var rect: PixelRect { PixelRect(x: x, y: y, width: width, height: height) }
}

/// What the framer worked out about a rectangle's data, so that no decoder
/// has to read a count or a length again.
enum RectPlan: Sendable, Equatable {
    /// Raw (rfb.md 7.2): this many bytes of pixels follow.
    case raw(bytes: Int)
    /// CopyRect (rfb.md 7.3). Both rectangles lie inside the framebuffer. No
    /// data follows.
    case copy(sourceX: Int, sourceY: Int)
    /// Hextile (rfb.md 7.4): its length is known only tile by tile. The
    /// tiles follow, masks and counts included.
    case hextile
    /// ZRLE (rfb.md 7.7): this many bytes of the connection's one zlib
    /// stream follow. The 4 bytes of the length itself do not.
    case zrle(compressed: Int)
}

/// Why the framebuffer has a new size.
enum ResizeCause: Sendable, Equatable {
    /// ServerInit.
    case initial
    /// A DesktopSize rectangle (rfb.md 8.2): everything is asked for again.
    case desktopSize
    /// An ExtendedDesktopSize rectangle (rfb.md 11.1): never answered with
    /// a full request.
    case extended
}

/// What the framer hands on, in the order of the wire. No case carries bare
/// bytes: bytes travel as slices of the chunks they arrived in, so whoever
/// holds an item keeps its chunk counted (`ChunkLedger`).
///
/// The order within one FramebufferUpdate message:
///
///     updateBegin
///       rectBegin, payload ..., rectEnd        a pixel rectangle
///       cursor, payload ..., rectEnd           a pointer shape
///       resize                                 a DesktopSize that changed the size
///     updateEnd
///
/// A rectangle's bytes arrive as one `payload` for each run of them within
/// one received chunk, however many rows or tiles the run holds. A CopyRect
/// and a shape of no size have no payload.
enum FramedItem: Sendable {
    /// The header of an update has arrived. This is the moment the next
    /// request is due (rfb.md 13.3).
    case updateBegin
    /// A pixel rectangle begins. Its place has been checked against the
    /// framebuffer as it is at this point of the stream.
    case rectBegin(RectHeader, RectPlan)
    /// The next bytes of the rectangle or shape that is open.
    case payload(ChunkSlice)
    /// The rectangle or shape that is open is complete.
    case rectEnd
    /// The framebuffer has this size from here on.
    case resize(RemotePixelSize, ResizeCause)
    /// A pointer shape (rfb.md 8.1): its pixels and then its mask follow as
    /// payload, `width * height * bytesPerPixel + ((width + 7) / 8) *
    /// height` bytes, or nothing when either side is zero, which is the
    /// empty shape.
    case cursor(hotspotX: Int, hotspotY: Int, width: Int, height: Int)
    /// The update is complete. `byteCount`: the bytes of the whole message,
    /// its type byte included.
    case updateEnd(byteCount: Int)
    /// A ServerCutText (rfb.md 6.4): the part of the text that is kept, in
    /// one piece. `truncated`: the host sent more than the client keeps.
    case cutText(ChunkSlice, truncated: Bool)
    /// Nothing follows: the stage that takes items lets go of what it holds.
    /// The framer never makes this one; the link does, when it stops.
    case shutdown
}

/// Which of the numbers the client listed in SetEncodings the framer may be
/// sent (rfb.md 2.4, 5.2). A server uses only what the client listed, and
/// Raw, which is allowed whether listed or not. Anything else cannot be
/// stepped over, because its size is unknown, and ends the connection.
struct ListedExtensions: Sendable, Equatable {
    private let numbers: Set<Int32>

    /// The numbers of a SetEncodings message.
    init(encodings: [Int32]) {
        numbers = Set(encodings)
    }

    func lists(_ number: Int32) -> Bool {
        number == RFBNumbers.Encoding.raw || numbers.contains(number)
    }
}

/// Finds where each message of the server ends (rfb.md 2.4).
///
/// RFB has no length prefix, so finding the end of a rectangle is parsing
/// it. This does exactly that much: it reads type bytes, headers, counts and
/// lengths, checks each against its limit, and passes the bytes between
/// them on as slices of the chunks the stream delivered. It never looks at a
/// pixel.
///
/// The rules that make it safe:
///
/// 1. It is the only reader of lengths. A decoder gets a plan and exact
///    bytes, and never parses a count again: two parsers that could disagree
///    about where a rectangle ends are how a stream is lost.
/// 2. Hextile is the exception, and is pinned: its length is in its tiles,
///    so the framer walks masks and counts with the functions of
///    `HextileTile`, and the decoder walks them again with the same ones.
/// 3. A rectangle's place is checked before any of its bytes is passed on,
///    against the framebuffer's size as it stands at that point of the
///    stream. The framer tracks that size itself, so it has one author.
/// 4. A message type or an encoding it was not built for, or that the
///    client did not list, is fatal and named.
/// 5. Every value from the wire is compared with the limit that bounds it
///    (`RFBLimits`, the rows of rfb.md 19) before it is used as a count, and
///    all arithmetic on such values is on numbers whose bounds are known.
/// 6. Progress is structural: every call uses all the bytes it was given or
///    throws, and every state needs a positive, bounded number of bytes.
///
/// A failure is final: the same one is thrown by every later call.
struct ServerMessageFramer {
    /// What part of a Hextile tile the framer is in.
    private enum HextilePhase: Equatable {
        /// 1 byte: the next tile's mask.
        case mask
        /// The fixed part before its last byte, when that byte is the count
        /// of subrectangles; else all of the fixed part.
        case fixed(left: Int, mask: UInt8)
        /// 1 byte: how many subrectangles follow.
        case count(mask: UInt8)
        case subrects(left: Int)
    }

    private enum State: Equatable {
        /// 1 byte: which message.
        case messageType
        /// 3 bytes: padding and the number of rectangles (rfb.md 6.1).
        case updateHeader
        /// 12 bytes (rfb.md 6.1).
        case rectHeader
        /// 4 bytes: where a CopyRect copies from (rfb.md 7.3).
        case copySource(RectHeader)
        /// 4 bytes: how long a ZRLE rectangle's data is (rfb.md 7.7).
        case zrleLength(RectHeader)
        /// Bytes of the open rectangle or shape that are passed on as they
        /// come.
        case rectBytes(left: Int)
        case hextile(HextilePhase)
        /// 5 bytes: padding, the first colour, the number of colours (rfb.md
        /// 6.2).
        case colourMapHeader
        /// 7 bytes: padding and the text's length (rfb.md 6.4).
        case cutTextHeader
        /// The part of a cut text that is kept, then `dropped` more bytes.
        case cutTextKept(left: Int, dropped: Int)
        /// Bytes that are read and not kept; then the next message.
        case dropping(left: Int)
    }

    private let format: RFBPixelFormat
    private let bytesPerPixel: Int
    private let listed: ListedExtensions
    private let limits: RFBLimits
    private let ledger: ChunkLedger

    /// The framebuffer's size as it stands at this point of the stream.
    private(set) var size: RemotePixelSize
    /// Bells heard (rfb.md 6.3). The interface has no event for one, so it
    /// is counted and nothing else.
    private(set) var bells = 0

    private var state = State.messageType
    /// A header field that a chunk boundary split: at most 12 bytes.
    private var partial: [UInt8] = []
    /// Rectangles the open update's header announced and that have not
    /// begun.
    private var rectsLeft = 0
    private var inUpdate = false
    /// Bytes of the open update so far, its type byte included.
    private var updateBytes = 0
    private var walk = HextileTile.Walk(width: 0, height: 0)
    /// The kept part of a cut text that a chunk boundary cut, while it is
    /// put together.
    private var assembly = Data()
    private var failure: RFBFailure?

    /// - Parameters:
    ///   - format: the pixel format the client set, which every size of
    ///     pixel data follows from.
    ///   - size: the framebuffer's size from ServerInit.
    ///   - listed: what the client listed in SetEncodings.
    ///   - ledger: counts a unit the framer has to put together whole.
    init(format: RFBPixelFormat, size: RemotePixelSize, listed: ListedExtensions,
         limits: RFBLimits = .standard, ledger: ChunkLedger) {
        self.format = format
        self.bytesPerPixel = format.bytesPerPixel
        self.size = size
        self.listed = listed
        self.limits = limits
        self.ledger = ledger
        partial.reserveCapacity(RFBNumbers.MessageLength.rectangleHeader)
    }

    /// Whether the stream stands between two messages: an end of the stream
    /// here is the host closing the connection, anywhere else it is a
    /// connection that broke in the middle of a message.
    var isBetweenMessages: Bool { state == .messageType }

    /// The bytes of the one unit that is being put together whole, if any.
    /// They are not on the ledger until the unit is complete: a reader that
    /// was stopped for them would wait for bytes it had itself stopped
    /// asking for. The unit's own limit bounds them (rfb.md 19, row 27).
    var assemblingBytes: Int { assembly.count }

    // MARK: Bytes in

    /// Takes all of `bytes`: a whole received chunk, or the rest of the one
    /// ServerInit ended in. Throws before any byte of an invalid field has
    /// been passed on. `emit` is called in the order of the wire.
    mutating func consume(_ bytes: ChunkSlice,
                          emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        if let failure { throw failure }
        // A format whose pixel has no size the protocol knows cannot be
        // framed: the client never sets one.
        guard bytesPerPixel > 0 else {
            failure = .internalError
            throw .internalError
        }
        do {
            try run(bytes, emit)
        } catch {
            // `run` throws `RFBFailure` and nothing else.
            failure = error
            throw error
        }
    }

    private mutating func run(_ bytes: ChunkSlice,
                              _ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        let total = bytes.count
        var at = 0
        /// Where, in this chunk, the bytes of the open rectangle that have
        /// not been passed on begin.
        var runStart: Int?

        while at < total {
            switch state {
            case .messageType:
                let type = try byte(bytes, &at)
                switch type {
                case RFBNumbers.ServerMessageType.framebufferUpdate:
                    inUpdate = true
                    updateBytes = 1
                    state = .updateHeader
                case RFBNumbers.ServerMessageType.setColourMapEntries:
                    state = .colourMapHeader
                case RFBNumbers.ServerMessageType.bell:
                    bells &+= 1
                case RFBNumbers.ServerMessageType.serverCutText:
                    state = .cutTextHeader
                default:
                    // rfb.md 6.5: any other type belongs to an extension the
                    // client did not announce, and its size is unknown.
                    throw .protocolError("unknown message type \(type)")
                }

            case .updateHeader:
                guard var cursor = field(3, bytes, &at) else { break }
                try cursor.skip(1)
                // rfb.md 19, row 6: the number of rectangles is bounded by
                // its own 16 bits, and is a count of headers to read, never
                // of anything to allocate.
                rectsLeft = Int(try cursor.u16())
                try emit(.updateBegin)
                if rectsLeft == 0 {
                    try endUpdate(emit)
                } else {
                    state = .rectHeader
                }

            case .rectHeader:
                guard var cursor = field(RFBNumbers.MessageLength.rectangleHeader, bytes, &at) else { break }
                let header = RectHeader(x: Int(try cursor.u16()), y: Int(try cursor.u16()),
                                        width: Int(try cursor.u16()), height: Int(try cursor.u16()),
                                        encoding: try cursor.s32())
                rectsLeft -= 1
                try beginRect(header, emit)

            case .copySource(let header):
                guard var cursor = field(RFBNumbers.MessageLength.copyRectSource, bytes, &at) else { break }
                let sourceX = Int(try cursor.u16())
                let sourceY = Int(try cursor.u16())
                // rfb.md 19, row 8: the source lies inside the framebuffer
                // too.
                let source = PixelRect(x: sourceX, y: sourceY, width: header.width, height: header.height)
                guard source.isInside(width: size.width, height: size.height) else {
                    throw .protocolError("CopyRect, \(Self.place(header)): source \(sourceX),\(sourceY) outside the \(size.width)x\(size.height) framebuffer")
                }
                try emit(.rectBegin(header, .copy(sourceX: sourceX, sourceY: sourceY)))
                try endRect(emit)

            case .zrleLength(let header):
                guard var cursor = field(RFBNumbers.MessageLength.zrleLength, bytes, &at) else { break }
                let length = Int(try cursor.u32())
                // rfb.md 19, row 11: checked before any byte is passed on.
                // The bound is never below what the rectangle's tiles can
                // need.
                let most = limits.zrleLengthMaximum(width: header.width, height: header.height,
                                                    cpixelBytes: format.cpixelBytes)
                guard length <= most else {
                    throw .protocolError("ZRLE, \(Self.place(header)): length \(length) above \(most)")
                }
                try emit(.rectBegin(header, .zrle(compressed: length)))
                try open(length, emit)

            case .rectBytes(let left):
                let taken = min(left, total - at)
                if runStart == nil { runStart = at }
                advance(&at, by: taken)
                if taken == left {
                    try pass(bytes, &runStart, upTo: at, emit)
                    try endRect(emit)
                } else {
                    state = .rectBytes(left: left - taken)
                }

            case .hextile(let phase):
                if runStart == nil { runStart = at }
                switch phase {
                case .mask:
                    let mask = try byte(bytes, &at)
                    // rfb.md 19, row 9.
                    guard HextileTile.isReadable(mask: mask) else {
                        // What came before the mask was valid and is passed
                        // on first, so that the cut of the chunks cannot
                        // change what is handed on before a failure.
                        try pass(bytes, &runStart, upTo: at - 1, emit)
                        throw .protocolError("Hextile: tile mask \(mask) at \(walk.x),\(walk.y) of its rectangle")
                    }
                    // At most 1,024 bytes: a raw tile of 16 by 16 pixels of
                    // 4 bytes.
                    let fixed = HextileTile.fixedLength(mask: mask, tileWidth: walk.tileWidth,
                                                        tileHeight: walk.tileHeight, format: format)
                    if HextileTile.hasSubrectCount(mask: mask) {
                        state = fixed > 1 ? .hextile(.fixed(left: fixed - 1, mask: mask)) : .hextile(.count(mask: mask))
                    } else if fixed > 0 {
                        state = .hextile(.fixed(left: fixed, mask: mask))
                    } else {
                        try nextTile(bytes, &runStart, at, emit)
                    }
                case .fixed(let left, let mask):
                    let taken = min(left, total - at)
                    advance(&at, by: taken)
                    if taken < left {
                        state = .hextile(.fixed(left: left - taken, mask: mask))
                    } else if HextileTile.hasSubrectCount(mask: mask) {
                        state = .hextile(.count(mask: mask))
                    } else {
                        try nextTile(bytes, &runStart, at, emit)
                    }
                case .count(let mask):
                    // The count is one byte: at most 255 subrectangles, of
                    // at most 6 bytes each.
                    let count = Int(try byte(bytes, &at))
                    let length = HextileTile.subrectLength(count: count, mask: mask, format: format)
                    if length > 0 {
                        state = .hextile(.subrects(left: length))
                    } else {
                        try nextTile(bytes, &runStart, at, emit)
                    }
                case .subrects(let left):
                    let taken = min(left, total - at)
                    advance(&at, by: taken)
                    if taken < left {
                        state = .hextile(.subrects(left: left - taken))
                    } else {
                        try nextTile(bytes, &runStart, at, emit)
                    }
                }

            case .colourMapHeader:
                guard var cursor = field(RFBNumbers.MessageLength.setColourMapEntriesHeader - 1, bytes, &at) else { break }
                try cursor.skip(3)
                // rfb.md 19, row 23: bounded by its own 16 bits, at most
                // 393,210 bytes, which are read and never stored.
                let colours = Int(try cursor.u16())
                drop(colours * RFBNumbers.MessageLength.colourMapEntry)

            case .cutTextHeader:
                guard var cursor = field(RFBNumbers.MessageLength.cutTextHeader - 1, bytes, &at) else { break }
                try cursor.skip(3)
                let length = try cursor.u32()
                // rfb.md 19, row 21: a length with its top bit set is far
                // over any cap, and a protocol error.
                guard length & 0x8000_0000 == 0 else {
                    throw .protocolError("cut text length \(length)")
                }
                // The same row: this much is kept, the rest read and
                // dropped, so the stream stays in step whatever the length
                // says.
                let kept = min(Int(length), max(0, limits.cutTextKeptBytes))
                let dropped = Int(length) - kept
                if kept == 0 {
                    try emit(.cutText(bytes.sub(at..<at), truncated: dropped > 0))
                    drop(dropped)
                } else {
                    state = .cutTextKept(left: kept, dropped: dropped)
                }

            case .cutTextKept(let left, let dropped):
                let available = total - at
                if assembly.isEmpty, available >= left {
                    // All of it lies in this chunk: passed on as a slice.
                    try emit(.cutText(bytes.sub(at..<at + left), truncated: dropped > 0))
                    at += left
                    drop(dropped)
                } else {
                    // A chunk boundary cuts it: it is put together in a
                    // chunk of its own, which grows as the bytes arrive and
                    // never past `kept`.
                    let taken = min(left, available)
                    assembly.append(bytes.sub(at..<at + taken).bytes)
                    at += taken
                    if taken == left {
                        let whole = Chunk(assembly, ledger: ledger)
                        assembly = Data()
                        try emit(.cutText(whole.whole, truncated: dropped > 0))
                        drop(dropped)
                    } else {
                        state = .cutTextKept(left: left - taken, dropped: dropped)
                    }
                }

            case .dropping(let left):
                let taken = min(left, total - at)
                at += taken
                drop(left - taken)
            }
        }
        // The chunk ends inside a rectangle: what it held of it is passed
        // on now.
        try pass(bytes, &runStart, upTo: at, emit)
    }

    // MARK: Rectangles

    private mutating func beginRect(_ header: RectHeader,
                                    _ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        // rfb.md 2.4: a server may use only what the client listed, and
        // Raw.
        guard listed.lists(header.encoding) else {
            throw .protocolError("unknown encoding \(header.encoding), \(Self.place(header))")
        }
        switch header.encoding {
        case RFBNumbers.Encoding.raw:
            try checkInside(header, "Raw")
            // Inside the framebuffer, so at most its pixels, each of at
            // most 4 bytes: no product here can overflow.
            let length = header.width * header.height * bytesPerPixel
            try emit(.rectBegin(header, .raw(bytes: length)))
            try open(length, emit)

        case RFBNumbers.Encoding.copyRect:
            try checkInside(header, "CopyRect")
            state = .copySource(header)

        case RFBNumbers.Encoding.hextile:
            try checkInside(header, "Hextile")
            try emit(.rectBegin(header, .hextile))
            walk = HextileTile.Walk(width: header.width, height: header.height)
            if walk.isDone {
                try endRect(emit)
            } else {
                state = .hextile(.mask)
            }

        case RFBNumbers.Encoding.zrle:
            try checkInside(header, "ZRLE")
            state = .zrleLength(header)

        case RFBNumbers.PseudoEncoding.cursor:
            // rfb.md 19, row 19: before any byte of it is read. The header
            // alone could otherwise ask for gigabytes. The four numbers are
            // not a place on the screen, so rule 1 of 7.1 does not apply.
            guard header.width <= limits.cursorSide, header.height <= limits.cursorSide else {
                throw .protocolError("Cursor \(header.width)x\(header.height): larger than \(limits.cursorSide)x\(limits.cursorSide)")
            }
            try emit(.cursor(hotspotX: header.x, hotspotY: header.y, width: header.width, height: header.height))
            // Each side has passed its bound and is at most 65,535 by its
            // field: the sums stay far inside an Int.
            let length = header.width == 0 || header.height == 0 ? 0
                : header.width * header.height * bytesPerPixel + ((header.width + 7) / 8) * header.height
            try open(length, emit)

        case RFBNumbers.PseudoEncoding.desktopSize:
            // rfb.md 8.2. The same size as now is nothing at all: a server
            // that repeats it cannot make the client loop. The x and y of
            // the header are ignored.
            if header.width != size.width || header.height != size.height {
                // Row 5: before a surface is allocated for it.
                try limits.checkFramebuffer(width: header.width, height: header.height)
                size = RemotePixelSize(width: header.width, height: header.height)
                try emit(.resize(size, .desktopSize))
            }
            try afterRect(emit)

        case RFBNumbers.PseudoEncoding.lastRect:
            // rfb.md 8.3: the update ends here, whatever its header
            // announced. The four numbers mean nothing.
            try endUpdate(emit)

        default:
            // Listed, and this build has no reader for it.
            throw .protocolError("unknown encoding \(header.encoding), \(Self.place(header))")
        }
    }

    /// rfb.md 7.1, rule 1, and 19, row 7: the rectangle lies inside the
    /// framebuffer as it is now, checked in arithmetic that cannot
    /// overflow, before any of its data is read.
    private func checkInside(_ header: RectHeader, _ name: String) throws(RFBFailure) {
        guard header.rect.isInside(width: size.width, height: size.height) else {
            throw .protocolError("\(name), \(Self.place(header)): outside the \(size.width)x\(size.height) framebuffer")
        }
    }

    /// The open rectangle or shape has `length` more bytes, all of them
    /// passed on.
    private mutating func open(_ length: Int,
                               _ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        if length > 0 {
            state = .rectBytes(left: length)
        } else {
            try endRect(emit)
        }
    }

    /// A Hextile tile is complete.
    private mutating func nextTile(_ bytes: ChunkSlice, _ runStart: inout Int?, _ at: Int,
                                   _ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        walk.advance()
        if walk.isDone {
            try pass(bytes, &runStart, upTo: at, emit)
            try endRect(emit)
        } else {
            state = .hextile(.mask)
        }
    }

    /// Passes on the bytes of the open rectangle that lie in this chunk
    /// before `end` and have not been passed on yet, as one item.
    private func pass(_ bytes: ChunkSlice, _ runStart: inout Int?, upTo end: Int,
                      _ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        guard let start = runStart else { return }
        runStart = nil
        if start < end { try emit(.payload(bytes.sub(start..<end))) }
    }

    private mutating func endRect(_ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        try emit(.rectEnd)
        try afterRect(emit)
    }

    /// rfb.md 8.3: an update ends when the announced number of rectangles
    /// has been read, or at a LastRect, whichever comes first.
    private mutating func afterRect(_ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        if rectsLeft > 0 {
            state = .rectHeader
        } else {
            try endUpdate(emit)
        }
    }

    private mutating func endUpdate(_ emit: (FramedItem) throws(RFBFailure) -> Void) throws(RFBFailure) {
        let count = updateBytes
        inUpdate = false
        updateBytes = 0
        rectsLeft = 0
        state = .messageType
        try emit(.updateEnd(byteCount: count))
    }

    // MARK: Reading

    /// One byte, which is always there: the loop runs only while bytes are
    /// left.
    private mutating func byte(_ bytes: ChunkSlice, _ at: inout Int) throws(RFBFailure) -> UInt8 {
        guard let value = bytes.sub(at..<at + 1).bytes.first else { throw .internalError }
        advance(&at, by: 1)
        return value
    }

    /// The next `count` bytes as a field to read, or nil when they have not
    /// all arrived: what is here is kept, and the call is made again with
    /// the next chunk. `count` is a constant of the protocol, 12 at most.
    private mutating func field(_ count: Int, _ bytes: ChunkSlice, _ at: inout Int) -> ByteCursor? {
        let available = bytes.count - at
        if partial.isEmpty, available >= count {
            let cursor = ByteCursor(bytes.sub(at..<at + count).bytes)
            advance(&at, by: count)
            return cursor
        }
        let taken = min(count - partial.count, available)
        partial.append(contentsOf: bytes.sub(at..<at + taken).bytes)
        advance(&at, by: taken)
        guard partial.count == count else { return nil }
        let cursor = ByteCursor(Data(partial))
        partial.removeAll(keepingCapacity: true)
        return cursor
    }

    /// Moves on in the chunk, and counts the bytes for the open update.
    private mutating func advance(_ at: inout Int, by count: Int) {
        at += count
        if inUpdate { updateBytes &+= count }
    }

    /// `count` bytes follow that are read and not kept; then the next
    /// message.
    private mutating func drop(_ count: Int) {
        state = count > 0 ? .dropping(left: count) : .messageType
    }

    /// A rectangle as a failure names it: numbers the client parsed, never
    /// bytes of the stream.
    private static func place(_ header: RectHeader) -> String {
        "rectangle \(header.x),\(header.y) \(header.width)x\(header.height)"
    }
}
