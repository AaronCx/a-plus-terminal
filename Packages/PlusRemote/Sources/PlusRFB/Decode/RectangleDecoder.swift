/// The decoders of one connection behind one door: it takes the items the
/// framer makes for a rectangle (its beginning with a plan, its bytes, its
/// end) and stores the pixels they describe.
///
/// One rectangle or pointer shape is open at a time, and they are decoded
/// in the order of the wire, which is what makes overlapping rectangles and
/// CopyRect right without any analysis (docs/protocol/rfb.md, sections 6.1
/// and 7.3). It parses no length: the framer did, and the plan says what it
/// found. Each decoder counts what it consumed, and a count that differs
/// from the framer's is a fault of the client, reported and never a crash.
///
/// It knows no thread and no queue. Whoever decodes owns one, with the
/// connection's scratch memory inside it.
struct RectangleDecoder {
    /// What a rectangle's end completed.
    enum Completed: Equatable {
        /// This rectangle of the framebuffer changed.
        case pixels(PixelRect)
        /// A pointer shape arrived; nil is the empty shape.
        case cursor(CursorPixels?)
    }

    private enum Open {
        case nothing
        case raw(RawDecoder, PixelCanvas, PixelRect)
        /// A CopyRect is done when it begins: it has no bytes.
        case copied(PixelRect)
        case hextile(HextileDecoder, PixelCanvas, PixelRect)
        case zrle(ZRLEDecoder, PixelCanvas, PixelRect)
        case cursor(CursorShapeDecoder)
    }

    /// The colour table and the buffers of this connection's decoders.
    let scratch: DecodeScratch
    private let limits: RFBLimits
    private var current = Open.nothing
    /// ZRLE's one zlib stream for the whole connection, made when the
    /// first ZRLE rectangle arrives and never reset (rfb.md 7.7).
    private var zrleStream: Inflater?
    /// Fills that Hextile left out so far because a server gave no colour
    /// for them (rfb.md 7.4). Zero for a server that follows the rules.
    private(set) var hextileViolations = 0

    /// For the pixel format the client set. A format the client cannot
    /// decode is a fault of the client: it never sets one.
    init(format: RFBPixelFormat, limits: RFBLimits = .standard) throws(RFBFailure) {
        guard let scratch = DecodeScratch(format: format, limits: limits) else { throw .internalError }
        self.init(scratch: scratch, limits: limits)
    }

    /// The same in memory that exists already, whose format is the one that
    /// counts. Whatever it holds from before is never read.
    init(scratch: DecodeScratch, limits: RFBLimits = .standard) {
        self.scratch = scratch
        self.limits = limits
    }

    /// Whether a rectangle or a shape is open.
    var isOpen: Bool {
        if case .nothing = current { return false }
        return true
    }

    /// A pixel rectangle begins. The framer checked its place against the
    /// framebuffer as it is at this point of the stream.
    mutating func begin(_ header: RectHeader, _ plan: RectPlan, on framebuffer: RFBFramebuffer) throws(RFBFailure) {
        guard !isOpen else { throw .internalError }
        let rect = header.rect
        let canvas = try framebuffer.canvas(for: rect)
        switch plan {
        case .raw:
            current = .raw(RawDecoder(width: rect.width, height: rect.height, scratch: scratch), canvas, rect)
        case .copy(let sourceX, let sourceY):
            try CopyRect.apply(to: canvas, sourceX: sourceX, sourceY: sourceY)
            current = .copied(rect)
        case .hextile:
            current = .hextile(HextileDecoder(width: rect.width, height: rect.height, scratch: scratch), canvas, rect)
        case .zrle(let compressed):
            if zrleStream == nil {
                guard let stream = Inflater(named: "ZRLE") else {
                    throw .outOfMemory(width: framebuffer.pixelWidth, height: framebuffer.pixelHeight)
                }
                zrleStream = stream
            }
            current = .zrle(ZRLEDecoder(width: rect.width, height: rect.height, compressed: compressed), canvas, rect)
        }
    }

    /// A pointer shape begins (rfb.md 8.1).
    mutating func beginCursor(hotspotX: Int, hotspotY: Int, width: Int, height: Int) throws(RFBFailure) {
        guard !isOpen else { throw .internalError }
        current = .cursor(try CursorShapeDecoder(hotspotX: hotspotX, hotspotY: hotspotY, width: width, height: height,
                                              limits: limits, scratch: scratch))
    }

    /// The next bytes of what is open.
    mutating func feed(_ bytes: UnsafeRawBufferPointer) throws(RFBFailure) {
        switch current {
        case .raw(var decoder, let canvas, let rect):
            try decoder.feed(bytes, into: canvas, using: scratch)
            current = .raw(decoder, canvas, rect)
        case .hextile(var decoder, let canvas, let rect):
            try decoder.feed(bytes, into: canvas, using: scratch)
            current = .hextile(decoder, canvas, rect)
        case .zrle(var decoder, let canvas, let rect):
            guard let zrleStream else { throw .internalError }
            try decoder.feed(bytes, into: canvas, using: scratch, stream: zrleStream)
            current = .zrle(decoder, canvas, rect)
        case .cursor(var decoder):
            try decoder.feed(bytes, using: scratch)
            current = .cursor(decoder)
        case .nothing, .copied:
            // Bytes for something that has none.
            throw .internalError
        }
    }

    /// The same, for bytes as they travel between the stages: the slice is
    /// read where it lies and let go when this returns.
    mutating func feed(_ slice: ChunkSlice) throws(RFBFailure) {
        var failure: RFBFailure?
        slice.withBytes { bytes in
            do throws(RFBFailure) {
                try feed(bytes)
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
    }

    /// What is open has ended. Fails unless its decoder is exactly done.
    mutating func finish() throws(RFBFailure) -> Completed {
        let ended = current
        current = .nothing
        switch ended {
        case .raw(let decoder, _, let rect):
            try decoder.finish()
            return .pixels(rect)
        case .copied(let rect):
            return .pixels(rect)
        case .hextile(let decoder, _, let rect):
            try decoder.finish()
            hextileViolations += decoder.violations
            return .pixels(rect)
        case .zrle(let decoder, _, let rect):
            try decoder.finish()
            return .pixels(rect)
        case .cursor(let decoder):
            return .cursor(try decoder.finish())
        case .nothing:
            throw .internalError
        }
    }
}
