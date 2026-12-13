/// What a host wants before it lets a connection in.
///
/// A value with one field today: what to answer with. Anything more a
/// backend can say about a login (which one the host chose, for instance)
/// becomes a further field when an owner needs to read it, and a further
/// field breaks no owner that reads `form`.
public struct RemoteCredentialRequest: Sendable, Equatable {
    /// What the owner has to supply.
    public enum Form: Sendable, Equatable {
        /// A password and nothing else.
        case password
        /// An account name and its password.
        case usernameAndPassword
    }

    /// What to answer with.
    public var form: Form

    public init(form: Form) {
        self.form = form
    }
}

/// The owner's answer to a `RemoteCredentialRequest`.
public enum RemoteCredential: Sendable, Equatable {
    case password(String)
    case usernamePassword(username: String, password: String)
}

// A credential never prints what it holds: a failed assertion or a log line
// must not put a password or an account name in a transcript.
extension RemoteCredential: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        switch self {
        case .password:
            return "password(<redacted>)"
        case .usernamePassword:
            return "usernamePassword(<redacted>)"
        }
    }

    public var debugDescription: String { description }
}

// Nor does it show it to reflection. `dump` takes a value's own line from
// `debugDescription` and then lists the value's parts, which `Mirror`
// supplies: without this the associated values would be listed under that
// line, for a credential and for any value that holds one.
extension RemoteCredential: CustomReflectable {
    public var customMirror: Mirror {
        Mirror(self, children: [], displayStyle: .enum)
    }
}
