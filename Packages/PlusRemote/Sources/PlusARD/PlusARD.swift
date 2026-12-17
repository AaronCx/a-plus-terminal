import RemoteCore

/// PlusARD will be our own Apple Screen Sharing client: a
/// `RemoteDesktopBackend` written from the protocol notes in
/// docs/protocol/ard.md.
///
/// Nothing is implemented yet: those notes are written, and the client's
/// code has not been started. The target exists so that the package has its
/// final shape from the first commit.
/// It has no public API until the client exists.
enum PlusARDStatus {
    /// False until the client exists. An app must not offer this backend
    /// while it is false.
    static let isImplemented = false
}
