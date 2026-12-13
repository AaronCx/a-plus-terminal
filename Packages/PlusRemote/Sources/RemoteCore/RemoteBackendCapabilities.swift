/// The optional things a backend can do. The required members of
/// `RemoteDesktopBackend` (connect, keys, pointer, scroll, frames) are not
/// listed: every backend has them.
///
/// An owner reads this to decide what to offer, so a control for something
/// the backend cannot do is hidden or explained rather than shown and dead.
public struct RemoteBackendCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// `sendClipboard(_:)` reaches the host.
    public static let clipboardSend = RemoteBackendCapabilities(rawValue: 1 << 0)
    /// The host's clipboard arrives as `backend(_:didReceiveClipboard:)`.
    public static let clipboardReceive = RemoteBackendCapabilities(rawValue: 1 << 1)
    /// `requestDisplay(size:)` reaches the host.
    public static let displaySizeRequest = RemoteBackendCapabilities(rawValue: 1 << 2)
    /// The backend measures each update and reports it to `statsSink`.
    public static let updateStatistics = RemoteBackendCapabilities(rawValue: 1 << 3)
}
