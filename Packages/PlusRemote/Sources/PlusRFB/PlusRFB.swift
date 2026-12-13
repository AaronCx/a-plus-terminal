import RemoteCore

/// PlusRFB will be our own RFB (VNC) client: a `RemoteDesktopBackend` written
/// from the protocol notes in docs/protocol/rfb.md.
///
/// Nothing is implemented yet. The target exists so that the package has its
/// final shape from the first commit, and so that this module builds, links
/// against RemoteCore and runs its tests on every toolchain from now on.
/// It has no public API until the client exists.
enum PlusRFBStatus {
    /// False until the client exists. An app must not offer this backend
    /// while it is false.
    static let isImplemented = false
}
