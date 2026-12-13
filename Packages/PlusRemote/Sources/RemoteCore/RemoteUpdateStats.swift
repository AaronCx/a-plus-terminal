import Foundation

/// What a backend measured for one update it received and decoded. An owner
/// adds these up however it likes; RemoteCore keeps no totals and sends
/// nothing anywhere.
public struct RemoteUpdateStats: Sendable, Equatable {
    /// How each rectangle of the update was encoded, one entry per
    /// rectangle, in the numbering of the backend's protocol (an RFB backend
    /// passes RFB encoding numbers). Empty when the protocol has no such
    /// notion.
    public var rectangleEncodings: [Int32]

    /// Seconds from the update's first byte to its last decoded pixel.
    public var duration: TimeInterval

    /// The part of `duration` spent waiting for bytes from the host.
    public var readWait: TimeInterval

    /// The part of `duration` spent inside the owner's own callbacks (the
    /// frame sink's and the delegate's), which is not decoding.
    public var callbackTime: TimeInterval

    /// Bytes the update took on the wire.
    public var byteCount: Int

    /// The framebuffer's size when the update ended, when the backend knows
    /// it.
    public var framebufferSize: RemotePixelSize?

    public init(
        rectangleEncodings: [Int32],
        duration: TimeInterval,
        readWait: TimeInterval,
        callbackTime: TimeInterval,
        byteCount: Int,
        framebufferSize: RemotePixelSize?
    ) {
        self.rectangleEncodings = rectangleEncodings
        self.duration = duration
        self.readWait = readWait
        self.callbackTime = callbackTime
        self.byteCount = byteCount
        self.framebufferSize = framebufferSize
    }
}

/// Receives a backend's figures, one call per update.
public protocol RemoteStatsSink: AnyObject, Sendable {
    /// One update was received and decoded. Called on the backend's decoding
    /// thread, before the frame sink is told the same update has ended, so
    /// the sink's own copy is not counted in `duration`.
    func backendDidFinishUpdate(_ stats: RemoteUpdateStats)
}
