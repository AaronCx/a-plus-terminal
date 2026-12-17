import RemoteCore

/// Every bound the client sets on what a server may send, and on what the
/// client itself sends and holds.
///
/// Neither specification gives a size limit or a time limit for anything.
/// Each number here is ours, and each is a row of the table in
/// docs/protocol/rfb.md, section 19: change the table first. The comment
/// beside a member names its row.
///
/// The rule the bounds serve: nothing is allocated, and no loop bound is
/// taken, from a value off the wire that has not passed its row.
///
/// One value travels with a connection (`RFBOptions.limits`), so that a test
/// can lower a bound and reach it with a small input.
///
/// The type is `package` only because `RFBOptions`, which carries it, is.
/// Its members are internal: nothing outside this module sets a limit.
package struct RFBLimits: Sendable, Equatable {
    // MARK: The handshake

    /// Row 1: this many bytes of a reason string are read and kept.
    var reasonKeptBytes = 4_096
    /// Row 1: a reason whose length field is above this is not read at all.
    var reasonLengthMaximum = 65_536
    /// Row 2: this many bytes of the desktop's name are kept; the rest is
    /// read and dropped.
    var nameKeptBytes = 1_024
    /// Row 2: a name whose length field is above this is a protocol error.
    var nameLengthMaximum = 65_536
    /// Row 3: the key sizes of security type 30 that are accepted, in bytes.
    var loginKeyBytes: ClosedRange<Int> = 16...512
    /// Row 4: the most UTF-8 bytes of a name or of a password under type 30.
    var loginCredentialBytes = 63

    // MARK: The framebuffer and its rectangles

    /// Row 5: the largest width and the largest height, in pixels. Each is
    /// at least 1.
    var framebufferSide = 16_384
    /// Row 5: the most pixels in all.
    var framebufferPixels = 40_000_000
    // Rows 6 to 10 (the number of rectangles, a rectangle inside the
    // framebuffer, a CopyRect source, Hextile's mask and subrectangles) have
    // no number of ours: the field's own range and the framebuffer's size
    // bound them. `PixelRect.isInside(width:height:)` is the check of rows 7
    // and 8.

    /// Row 11: what is added to twice the bytes a ZRLE rectangle's tiles can
    /// need (`zrleLengthMaximum`).
    var zrleLengthSlack = 1_024
    // Rows 12 to 16 (ZRLE tiles, the output of a zlib block, Tight's control
    // and filter bytes, its compact length and palette indices) are bounded
    // by the format itself: `RFBNumbers` has those numbers.

    /// Row 17: a Tight JPEG is at least this long.
    var jpegLengthMinimum = 2
    /// Row 17: a Tight JPEG may always be this long, however small its
    /// rectangle is.
    var jpegLengthFloor = 65_536
    /// Row 17: beyond that floor, this many bytes for each pixel of the
    /// rectangle.
    var jpegBytesPerPixel = 8
    // Row 18 (what a JPEG must be) has no number.

    /// Row 19: the largest width and the largest height of a cursor.
    var cursorSide = 1_024
    /// Row 20: this many screens of an ExtendedDesktopSize are kept; the
    /// rest are read and dropped.
    var screensKept = 16
    /// Row 21: this many bytes of a ServerCutText are kept; the rest is read
    /// and dropped. A length with its top bit set is a protocol error.
    var cutTextKeptBytes = 1 << 20
    /// Row 22: the largest fence payload.
    var fencePayloadBytes = 64
    // Row 23 (SetColourMapEntries): the field's own range; never stored.

    // MARK: Between the reader and the decoder

    /// Row 24: the most bytes asked of the transport in one piece.
    var receiveChunk = 256 << 10
    /// Row 24: reading stops when this many received bytes are still held.
    var inboxHighWater = 8 << 20
    /// Row 24: and resumes below this many.
    var inboxLowWater = 2 << 20
    /// Row 25: reading stops when this many framed items wait.
    var inboxItemHighWater = 32_768
    /// Row 25: and resumes below this many.
    var inboxItemLowWater = 8_192
    /// Row 26: with continuous updates on, this many updates received and
    /// not yet shown turn them off.
    var continuousUpdatesAhead = 16
    /// Row 26: the same, at a moment when row 24 or 25 stops the reading.
    var continuousUpdatesAheadWhenPaused = 8
    // Row 27 (a unit the reader holds whole) is bounded by the unit's own
    // row: 15 to 17, 21 or 22.

    /// Row 28: decoded JPEG pixels not yet in the framebuffer may always
    /// take this many bytes (`jpegDecodedBudget`).
    var jpegDecodedFloorBytes = 32 << 20
    /// Row 29: the most bytes the client wants to send that the transport
    /// has not taken. Above it the host is "not reading".
    var outputPendingBytes = 4 << 20

    // MARK: What the client itself never exceeds

    /// Row 30: the longest ClientCutText, after conversion. A longer text is
    /// refused and nothing is sent.
    var clientCutTextBytes = 1 << 20
    /// Row 31: the most wheel steps on each axis for one call of `scroll`.
    var wheelStepsPerCall = 64
    /// Row 32: update requests outstanding, by our own count.
    var requestsOutstanding = 2
    /// Row 32: no request goes out while this many updates are received and
    /// not yet on screen.
    var updatesInPipeline = 2
    /// Row 32: the most requests in a second.
    var requestsPerSecond = 120
    /// Row 32: a request for everything is sent again at most this many
    /// times for one picture, when an update that could answer it ends
    /// without it (rfb.md 13.3).
    var fullRequestRepeats = 3
    /// Row 33: seconds to connect.
    var connectSeconds = 15
    /// Row 34: seconds from the transport being ready to ServerInit. The
    /// time the owner takes to supply a credential and the login's
    /// arithmetic do not count.
    var handshakeSeconds = 20
    /// Row 35: TCP keep-alive. The first probe after this many seconds
    /// without traffic,
    var keepAliveIdleSeconds = 30
    /// then one every this many seconds,
    var keepAliveIntervalSeconds = 5
    /// and the connection fails after this many unanswered probes.
    var keepAliveProbes = 3

    // MARK: What a test reads

    /// Counts the memory the client asks for while it reads a host, for the
    /// tests that hold it against `worstCase(for:)`. Nil outside a test, and
    /// then nothing is counted.
    ///
    /// On it is every buffer whose size follows from something a host sent
    /// (a field of the handshake, the framebuffer, a pointer shape) and the
    /// decoders' own, whose size is fixed. Not on it: received bytes, which
    /// `ChunkLedger` counts always, with the unit the framer puts together
    /// beside them; the state the system's zlib keeps for the connection's
    /// one stream, whose size no host can change; and the working memory of
    /// the account login's arithmetic, which lives only while the login is
    /// computed and which row 3's key size bounds at about 20 KiB.
    var memory: ChunkLedger?

    /// The table of rfb.md 19 as it stands.
    static let standard = RFBLimits()

    init() {}

    /// Puts an allocation of `bytes` on the ledger, for as long as its owner
    /// keeps what this returns. Nil when nobody counts.
    func counted(_ bytes: Int) -> CountedMemory? {
        memory.map { CountedMemory(bytes, ledger: $0) }
    }

    /// The most memory of the kind `memory` counts that a connection can
    /// hold at any one moment, when the largest framebuffer it ever had is
    /// of this size: two framebuffers while one replaces the other, the
    /// decoders' buffers, one pointer shape with the copy that is handed
    /// on, and one field of the handshake. Nothing else a host sends adds
    /// to it.
    func worstCase(for size: RemotePixelSize) -> Int {
        let framebuffer = 4 * size.width * size.height
        let shape = 2 * 4 * cursorSide * cursorSide
        let field = max(reasonKeptBytes, nameKeptBytes, 255, 2 * loginKeyBytes.upperBound)
        return 2 * framebuffer + DecodeScratch.largestByteCount + shape + field
    }

    // MARK: The checks that need more than one number

    /// Row 5. Called for ServerInit and for every resize, before any surface
    /// is allocated.
    func checkFramebuffer(width: Int, height: Int) throws(RFBFailure) {
        guard width >= 1, height >= 1, width <= framebufferSide, height <= framebufferSide else {
            throw .framebufferSize(width: width, height: height)
        }
        // Both factors have passed their bound. A test may still have set a
        // bound so high that the product does not fit.
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= framebufferPixels else {
            throw .framebufferSize(width: width, height: height)
        }
    }

    /// Row 11: the largest length field a ZRLE rectangle of this size may
    /// carry: `2 * (tiles + width * height * (bytes per CPIXEL + 1))` plus
    /// the slack. `width` and `height` are the rectangle's, as its header
    /// gave them. Zero, which no length passes, for arguments no header and
    /// no format can give.
    func zrleLengthMaximum(width: Int, height: Int, cpixelBytes: Int) -> Int {
        guard (0...65_535).contains(width), (0...65_535).contains(height), (1...4).contains(cpixelBytes) else {
            return 0
        }
        // At most 65,535 by 65,535 pixels of 5 bytes, doubled: under 2^36.
        let side = RFBNumbers.ZRLE.tileSide
        let tiles = ((width + side - 1) / side) * ((height + side - 1) / side)
        let (sum, overflow) = (2 * (tiles + width * height * (cpixelBytes + 1))).addingReportingOverflow(zrleLengthSlack)
        return overflow ? Int.max : sum
    }

    /// Row 17: the largest length a Tight JPEG for a rectangle of this size
    /// may have: the larger of the floor and so many bytes per pixel, and
    /// never more than a compact length can say. Zero for a size no header
    /// can give.
    func jpegLengthMaximum(width: Int, height: Int) -> Int {
        guard (0...65_535).contains(width), (0...65_535).contains(height) else { return 0 }
        let (perPixel, overflow) = (width * height).multipliedReportingOverflow(by: jpegBytesPerPixel)
        let bound = overflow ? Int.max : max(jpegLengthFloor, perPixel)
        return min(bound, RFBNumbers.Tight.compactLengthMaximum)
    }

    /// Row 28: the bytes that decoded JPEG pixels waiting for the
    /// framebuffer may take: the larger of the floor and the framebuffer's
    /// own size, at 4 bytes a pixel. The size is one that passed
    /// `checkFramebuffer`.
    func jpegDecodedBudget(width: Int, height: Int) -> Int {
        guard width >= 0, height >= 0 else { return jpegDecodedFloorBytes }
        let (pixels, overflowA) = width.multipliedReportingOverflow(by: height)
        let (bytes, overflowB) = pixels.multipliedReportingOverflow(by: 4)
        if overflowA || overflowB { return Int.max }
        return max(jpegDecodedFloorBytes, bytes)
    }
}
