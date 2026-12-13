import Foundation

/// One reliable, ordered byte stream to a host: a TCP connection, a tunnel's
/// channel, or a test's script (docs/protocol/rfb.md, section 2.1).
///
/// This is the seam between the client and whatever carries its bytes. The
/// client never learns which it is. An implementation is `Sendable`: its
/// methods are called from the queue it was started on, and `cancel()` from
/// any thread.
package protocol RemoteByteStream: AnyObject, Sendable {
    /// Begins connecting. Every event arrives on `queue`, in order. `.ready`
    /// comes at most once; `.ended` comes exactly once and is the last event,
    /// also after `cancel()`. A second call does nothing.
    func start(queue: DispatchSerialQueue, handler: @escaping @Sendable (RemoteByteStreamEvent) -> Void)

    /// Asks for the next piece, 1 to `maximumLength` bytes. One call is
    /// answered by one `.bytes`, or by `.ended`. At most one call is
    /// outstanding. No call, no bytes: this is the backpressure that holds a
    /// host back when the client is behind.
    func receive(maximumLength: Int)

    /// Queues bytes after everything sent before. Progress is reported as
    /// `.sent`.
    func send(_ bytes: Data)

    /// Stops. Safe to call twice and from any thread.
    func cancel()
}

/// What a `RemoteByteStream` reports, in order, on the queue it was started
/// with.
package enum RemoteByteStreamEvent: Sendable, Equatable {
    /// The stream is open: bytes can be sent and asked for.
    case ready
    /// The answer to one `receive`. Never empty.
    case bytes(Data)
    /// This many more bytes have left the process.
    case sent(Int)
    /// The stream is over. Nothing follows.
    case ended(RemoteByteStreamEnd)
}

/// Why a `RemoteByteStream` ended.
package enum RemoteByteStreamEnd: Sendable, Equatable {
    /// The other side closed, and everything it sent has been delivered.
    case closedByPeer
    /// `cancel()` was called. Whatever the system reported after that, this
    /// is the end the stream reports.
    case cancelled
    /// Nothing is listening at the address. The text is the system's own.
    case refused(String)
    /// The host could not be reached, or did not answer in time. The text is
    /// the system's own.
    case unreachable(String)
    /// The stream broke once it was open. The text is the system's own.
    case failed(String)
}
