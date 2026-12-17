import RemoteCore

/// Everything that can end a PlusRFB connection other than the owner asking
/// for it, or the host closing between two messages. A closed list: each
/// case becomes one `RemoteBackendError`, with one category and one sentence
/// a person can read.
///
/// No case carries bytes of the stream or any part of a credential. A
/// `detail` names what failed and where, in numbers the client parsed. A
/// string that came from the host (a reason) is cut to its limit and cleaned
/// by whoever decoded it, before it is put in a case (rfb.md 2.2, 19 row 1).
enum RFBFailure: Error, Sendable, Equatable {
    /// Why the transport gave no connection, or lost it.
    enum Transport: Sendable, Equatable {
        /// Nothing is listening at the address.
        case refused
        /// No route to the host, or the attempt timed out. The text is the
        /// system's own reason, or empty.
        case unreachable(String)
        /// Any other failure of the transport, with the system's reason.
        case failed(String)
    }

    /// Where in the handshake the host went quiet or closed. Coarse on
    /// purpose: it is what a person is told.
    enum Step: Sendable, Equatable {
        /// The version messages (rfb.md 3.2).
        case version
        /// The security types and the choice among them (rfb.md 3.4, 3.5).
        case security
        /// The chosen type's own exchange, up to its result (rfb.md 3.7,
        /// 3.8, 15.2).
        case credential
        /// ClientInit and ServerInit (rfb.md 3.9, 3.10).
        case serverInit
    }

    case transport(Transport)
    /// The configuration's port is outside 1 to 65,535.
    case badPort(Int)
    /// The first 12 bytes are not a version message (rfb.md 3.3).
    case notRFB
    /// A version below 3.3 (rfb.md 3.3).
    case unsupportedVersion(major: Int, minor: Int)
    /// The host refused before a security type was agreed, with or without
    /// a reason (rfb.md 3.4, 3.5).
    case refused(reason: String?)
    /// Nothing the host offers is a type this build takes. Holds the numbers
    /// offered (rfb.md 3.4, 15.3 row 1).
    case noUsableSecurity(offered: [UInt8])
    /// The host wants a credential of this form and the owner supplied
    /// none.
    case credentialMissing(RemoteCredentialRequest.Form)
    /// The host wants a name and a password, and only a password came.
    case credentialWrongKind
    /// A name or a password that type 30 cannot carry (rfb.md 15.3 row 8).
    case credentialUnusable
    /// The host said no after a credential was sent (rfb.md 3.8).
    case loginRejected(reason: String?, tooMany: Bool)
    /// The host said no and no credential had been sent (rfb.md 3.8).
    case securityFailed(reason: String?)
    /// Type 30 values this client refuses (rfb.md 15.3 rows 2 to 5).
    case loginParameters(keySize: Int)
    case closedDuringHandshake(Step)
    case handshakeTimeout(Step)
    /// A framebuffer size outside the limits (rfb.md 19 row 5).
    case framebufferSize(width: Int, height: Int)
    /// The system gave no surface for a size inside the limits.
    case outOfMemory(width: Int, height: Int)
    /// The stream broke a rule. The text says which, with numbers only.
    case protocolError(String)
    /// The connection ended inside a message.
    case closedMidMessage
    /// The host stopped taking what the client sends (rfb.md 19 row 29).
    case notReading
    /// Two parts of the client disagreed. Never the host's fault, and a bug
    /// if it is ever seen.
    case internalError

    /// The one distinction an owner acts on. A failure is an authentication
    /// failure only when the name or the password is what is wrong: an owner
    /// puts "check the username and password" in front of those.
    var category: RemoteBackendError.Category {
        switch self {
        case .credentialMissing, .credentialWrongKind, .credentialUnusable, .loginRejected:
            return .authentication
        case .transport, .badPort, .notRFB, .unsupportedVersion, .refused, .noUsableSecurity,
             .securityFailed, .loginParameters, .closedDuringHandshake, .handshakeTimeout,
             .framebufferSize, .outOfMemory, .protocolError, .closedMidMessage, .notReading,
             .internalError:
            return .connection
        }
    }

    /// The sentence a person reads. `host` and `port` are the
    /// configuration's.
    func message(host: String, port: Int) -> String {
        switch self {
        case .transport(.refused):
            return "Nothing is listening at \(host), port \(port)."
        case .transport(.unreachable(let reason)), .transport(.failed(let reason)):
            guard let reason = Self.usable(reason) else { return "Could not reach \(host)." }
            return "Could not reach \(host): \(Self.sentence(reason))"
        case .badPort(let port):
            return "\(port) is not a port number."
        case .notRFB:
            return "\(host) did not answer like a VNC server."
        case .unsupportedVersion(let major, let minor):
            return "The host speaks RFB \(major).\(minor), which this app does not support."
        case .refused(let reason):
            guard let reason = Self.usable(reason) else { return "The host refused the connection." }
            return "The host refused the connection: \(Self.sentence(reason))"
        case .noUsableSecurity(let offered):
            let numbers = offered.map { String($0) }.joined(separator: ", ")
            return "The host offers only sign-in methods this app does not support (numbers \(numbers))."
        case .credentialMissing(.password):
            return "No password is saved for this host."
        case .credentialMissing(.usernameAndPassword):
            // An owner may hold a password and no name: the sentence must
            // be true then too.
            return "This host asks for an account name and a password, and they are not both saved for it."
        case .credentialWrongKind:
            return "This host asks for an account name as well as a password."
        case .credentialUnusable:
            return "The account name or the password cannot be used with this sign-in: each may be at most 63 bytes."
        case .loginRejected(let reason, let tooMany):
            // Status 2 is worded as what it is, whatever the host adds
            // (rfb.md 3.8).
            if tooMany { return "Too many failed attempts; the host asks you to wait." }
            guard let reason = Self.usable(reason) else { return "The host rejected the password." }
            return Self.sentence(reason)
        case .securityFailed(let reason):
            guard let reason = Self.usable(reason) else { return "The host ended the sign-in." }
            return "The host ended the sign-in: \(Self.sentence(reason))"
        case .loginParameters(let keySize):
            return "The host sent sign-in values this app refuses (key size \(keySize) bytes)."
        case .closedDuringHandshake(let step):
            return "The host closed the connection \(Self.phrase(step))."
        case .handshakeTimeout(let step):
            return "The host stopped answering \(Self.phrase(step))."
        case .framebufferSize(let width, let height):
            return "The host's screen is \(width) by \(height) pixels, which this app cannot show."
        case .outOfMemory(let width, let height):
            return "There is not enough memory for a \(width) by \(height) screen."
        case .protocolError(let detail):
            return "The host sent data this app could not read (\(detail))."
        case .closedMidMessage:
            return "The connection ended in the middle of an update."
        case .notReading:
            return "The host stopped accepting input."
        case .internalError:
            return "This app hit an internal error while reading from the host."
        }
    }

    /// What the owner is handed: the category and the sentence.
    func backendError(host: String, port: Int) -> RemoteBackendError {
        RemoteBackendError(category, message: message(host: host, port: port))
    }

    private static func phrase(_ step: Step) -> String {
        switch step {
        case .version: return "while agreeing a version"
        case .security: return "while choosing a sign-in method"
        case .credential: return "while waiting for the password"
        case .serverInit: return "before sending its screen"
        }
    }

    /// A reason with something in it, without the white space around it.
    private static func usable(_ reason: String?) -> String? {
        guard let reason else { return nil }
        let trimmed = reason.trimmingWhitespace()
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The text as a sentence: it ends with a full stop unless it already
    /// ends a sentence.
    private static func sentence(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".!?".contains(last) ? text : text + "."
    }
}

private extension String {
    /// Without leading and trailing white space and line breaks.
    func trimmingWhitespace() -> String {
        var scalars = Substring(self)
        while let first = scalars.first, first.isWhitespace { scalars.removeFirst() }
        while let last = scalars.last, last.isWhitespace { scalars.removeLast() }
        return String(scalars)
    }
}
