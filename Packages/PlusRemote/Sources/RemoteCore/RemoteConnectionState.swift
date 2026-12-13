import Foundation

/// Where a backend's connection is. Reported through
/// `RemoteDesktopBackendDelegate.backend(_:didChangeState:)`.
public enum RemoteConnectionState: Sendable, Equatable {
    /// The transport is being opened, or the handshake is under way.
    case connecting
    /// The handshake is done: frames will arrive and input is accepted.
    case connected
    /// A close was started and has not finished.
    case disconnecting
    /// Closed. Nil is a close with no error: the owner asked for it, or the
    /// host ended the session.
    case disconnected(RemoteBackendError?)
}

/// Why a connection failed or ended, in terms every backend shares.
public struct RemoteBackendError: Error, Sendable, Equatable {
    /// The one distinction an owner acts on: whether trying again as it is
    /// can work.
    public enum Category: Sendable, Equatable {
        /// The host refused the credential, or none was supplied. The same
        /// attempt will fail the same way.
        case authentication
        /// Anything else that stopped the connection: the network, the
        /// host closing it, a protocol error.
        case connection
    }

    public var category: Category

    /// A sentence a person can read, in the backend's own words. Owners may
    /// show it as it is.
    public var message: String

    public init(_ category: Category, message: String) {
        self.category = category
        self.message = message
    }
}

extension RemoteBackendError: LocalizedError {
    public var errorDescription: String? { message }
}
