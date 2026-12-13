import zlib

/// One zlib stream of a connection, decompressed with the system's zlib
/// (docs/protocol/rfb.md, sections 7.7 and 9.10).
///
/// ZRLE has one stream for the whole connection and Tight has four: every
/// rectangle's bytes are the next piece of a stream that began when the
/// connection did, so the decompressor's state has to live as long. zlib
/// keeps a pointer to that state inside it, which is why the state is
/// allocated once, here, and never moves or is copied.
///
/// The room it writes into is the caller's and never more than the caller
/// offers, which is the one guard against data built to expand without end:
/// the bytes produced, and the time spent, are bounded by the room and not
/// by what the data claims.
///
/// Created, used and released by whoever decodes, on one thread. Not
/// `Sendable`.
final class Inflater {
    /// What one call did.
    struct Step: Equatable {
        /// Bytes of the input that were used.
        var consumed: Int
        /// Bytes that were written into the room.
        var written: Int
        /// zlib reported the end of the stream in this call. What that
        /// means is the caller's to say: for ZRLE it is always an error.
        var ended: Bool
    }

    private let stream: UnsafeMutablePointer<z_stream>
    private let name: String
    /// zlib reported the end of this stream, and it was not reset since.
    private(set) var finished = false
    /// What zlib found wrong with this stream. It is thrown by every call
    /// from then on: nothing is asked of a stream after its first error.
    private var failure: RFBFailure?

    /// - Parameter name: the encoding, for the detail of a failure.
    /// Nil when zlib cannot start a stream.
    init?(named name: String) {
        self.name = name
        stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        stream.initialize(to: z_stream())
        // `inflateInit` is a macro of C. This is the function behind it.
        guard inflateInit_(stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            stream.deinitialize(count: 1)
            stream.deallocate()
            return nil
        }
    }

    deinit {
        inflateEnd(stream)
        stream.deinitialize(count: 1)
        stream.deallocate()
    }

    /// Starts the stream again from nothing: a Tight reset bit (rfb.md
    /// 9.4). ZRLE never does this. zlib refuses only when the stream's own
    /// state is not what it left there, which no host can bring about.
    func reset() throws(RFBFailure) {
        guard inflateReset(stream) == Z_OK else { throw .internalError }
        finished = false
        failure = nil
    }

    /// Gives zlib `input` and `room` and reports what it did with them. It
    /// uses as much of the input and writes as much as the room allows,
    /// and never a byte more.
    ///
    /// A stream that ends is reported, not thrown. Thrown: damaged data, a
    /// request for a dictionary, a memory error, and any call for a stream
    /// that has ended and was not reset. But a call that wrote something
    /// before zlib met the damage returns what it wrote: the damage is
    /// thrown by the next call, when the caller has had every byte that
    /// came before it. What a caller sees then depends on the stream alone
    /// and not on how its bytes were cut into pieces (rfb.md 7.7).
    func inflate(_ input: UnsafeRawBufferPointer, into room: UnsafeMutableRawBufferPointer) throws(RFBFailure) -> Step {
        if let failure { throw failure }
        guard !finished else { throw .protocolError("\(name): data after the end of its zlib stream") }
        // zlib's header counts a call whose input or output address is
        // null as an inconsistent stream. So room is never none: the
        // decoders always offer at least a byte.
        guard let out = room.baseAddress, !room.isEmpty else { throw .internalError }
        // The counts are zlib's 32-bit ones. A piece is 256 KiB at most
        // and the room a few kilobytes, so nothing is cut here in
        // practice; if it ever were, the caller would simply call again.
        let offered = min(input.count, Int(Int32.max))
        let space = min(room.count, Int(Int32.max))
        // zlib declares its input as bytes it may change, and does not
        // change them. When there is no input, the address given is the
        // room's, of which zlib is told that no byte may be read.
        let target = out.assumingMemoryBound(to: UInt8.self)
        if let bytes = input.baseAddress, offered > 0 {
            stream.pointee.next_in = UnsafeMutablePointer(mutating: bytes.assumingMemoryBound(to: UInt8.self))
        } else {
            stream.pointee.next_in = target
        }
        stream.pointee.avail_in = UInt32(offered)
        stream.pointee.next_out = target
        stream.pointee.avail_out = UInt32(space)
        // Z_SYNC_FLUSH: put out as much as the room allows (rfb.md 7.7).
        let result = zlib.inflate(stream, Z_SYNC_FLUSH)
        let step = Step(consumed: offered - Int(stream.pointee.avail_in), written: space - Int(stream.pointee.avail_out),
                        ended: result == Z_STREAM_END)
        stream.pointee.next_in = nil
        stream.pointee.avail_in = 0
        stream.pointee.next_out = nil
        stream.pointee.avail_out = 0
        switch result {
        case Z_OK, Z_BUF_ERROR:
            // Z_BUF_ERROR: no progress was possible for lack of input or of
            // room. Not an error: the caller gives more.
            return step
        case Z_STREAM_END:
            finished = true
            return step
        default:
            let found: RFBFailure
            switch result {
            case Z_DATA_ERROR: found = .protocolError("\(name): damaged zlib data")
            case Z_NEED_DICT: found = .protocolError("\(name): the zlib stream asks for a dictionary")
            case Z_MEM_ERROR: found = .protocolError("\(name): no memory to decompress")
            // Anything else says the stream's own state is not what zlib
            // left it as: the client's fault, not the host's.
            default: found = .internalError
            }
            // The stream is over either way, and the next call says so.
            // What this call wrote lies before the damage and is handed
            // over first.
            failure = found
            if step.written > 0 { return step }
            throw found
        }
    }
}

/// The accounting for one rectangle's compressed bytes when the number of
/// bytes they must decompress to is known beforehand (rfb.md 19, row 13):
/// exactly that many come out. Never more is accepted, less is an error,
/// and so is input that is left over.
///
/// Tight's rectangles are of this kind (rfb.md 9.10). ZRLE's are not: how
/// much a ZRLE rectangle decompresses to is known only tile by tile, and
/// its decoder bounds the output in its own way.
struct InflateBlock {
    /// The bytes this block must produce.
    let expected: Int
    /// Whether the stream may end with this block. Tight: a server may end
    /// a stream exactly at a rectangle's end and reset it before it uses it
    /// again (rfb.md 9.10). ZRLE: never.
    let streamMayEnd: Bool
    private let room: UnsafeMutableRawBufferPointer
    /// Bytes produced so far.
    private(set) var produced = 0
    private var ended = false
    private let name: String

    /// - Parameter room: where output is put before it is handed on, a
    ///   piece at a time. At least one byte.
    init(expected: Int, streamMayEnd: Bool, room: UnsafeMutableRawBufferPointer, named name: String) {
        self.expected = max(0, expected)
        self.streamMayEnd = streamMayEnd
        self.room = room
        self.name = name
    }

    /// Feeds one piece of the block's compressed bytes. What comes out
    /// goes to `sink` in pieces. Once `expected` bytes are out, the only
    /// room offered is one spill byte, and a byte that arrives there is
    /// the error "more than expected": so at most `expected` bytes are
    /// ever produced, whatever the data was built to expand to.
    mutating func feed(_ chunk: UnsafeRawBufferPointer, using inflater: Inflater,
                       sink: (UnsafeRawBufferPointer) throws(RFBFailure) -> Void) throws(RFBFailure) {
        guard room.count >= 1 else { throw .internalError }
        var input = chunk
        if ended {
            // The stream ended inside this block, and more of the block
            // arrives.
            guard input.isEmpty else { throw .protocolError("\(name): data after the end of its zlib stream") }
            return
        }
        while true {
            let wanted = expected - produced
            let offered = UnsafeMutableRawBufferPointer(rebasing: room[..<(wanted > 0 ? min(wanted, room.count) : 1)])
            let step = try inflater.inflate(input, into: offered)
            input = UnsafeRawBufferPointer(rebasing: input[step.consumed...])
            if step.written > 0 {
                guard wanted > 0 else {
                    throw .protocolError("\(name): its data decompresses to more than the \(expected) bytes it must")
                }
                produced += step.written
                try sink(UnsafeRawBufferPointer(rebasing: offered[..<step.written]))
            }
            if step.ended {
                // rfb.md 7.7, 9.10: the end of a stream is an error unless
                // this kind of block allows it, and then only when all of
                // the block's bytes are out. What follows it is data for a
                // stream that has ended, here as in a later call.
                guard streamMayEnd, produced == expected else {
                    throw .protocolError("\(name): the zlib stream ended")
                }
                ended = true
                guard input.isEmpty else { throw .protocolError("\(name): data after the end of its zlib stream") }
                return
            }
            // Nothing used and nothing written: zlib waits for input. With
            // input in hand that cannot be, and it must not become a loop.
            if step.consumed == 0, step.written == 0 {
                guard input.isEmpty else { throw .protocolError("\(name): the zlib stream does not go on") }
                return
            }
        }
    }

    /// After the block's last input byte: fails unless exactly `expected`
    /// bytes came out. Nothing more can be waiting to: `feed` goes on until
    /// zlib has nothing left to give, with the spill byte as the only room
    /// once the expected bytes are out.
    func finish() throws(RFBFailure) {
        guard produced == expected else {
            throw .protocolError("\(name): its data decompresses to \(produced) bytes where \(expected) are due")
        }
    }
}
