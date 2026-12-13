import RemoteCore

/// PlusARD will be our own Apple Screen Sharing client: a
/// `RemoteDesktopBackend` written from the protocol notes in
/// docs/protocol/ard.md.
///
/// Nothing is implemented yet, and work on it has not started: it waits for
/// a decision about which sources may be read (see CLAUDE.md). The target
/// exists so that the package has its final shape from the first commit.
/// It has no public API until the client exists.
enum PlusARDStatus {
    /// False until the client exists. An app must not offer this backend
    /// while it is false.
    static let isImplemented = false
}
