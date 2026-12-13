import Foundation
import RemoteCore
import Synchronization

/// The bytes of a password or of an account name, in a buffer whose holder
/// can wipe it.
///
/// The owner's answer to a credential request holds Swift strings, which
/// PlusRFB cannot wipe and the owner holds as well. PlusRFB copies each
/// string's UTF-8 bytes into one of these, once, and from there on handles
/// nothing else: whoever needs the bytes reads them in place through
/// `withBytes` and keeps no copy. `wipe()` overwrites them where they are,
/// and letting go of the buffer does the same.
///
/// So the claim is that PlusRFB keeps no copy of a credential after it has
/// used it. It is not that no copy exists in the process.
///
/// It never shows what it holds: not as a description, not to reflection.
final class SecretBytes: Sendable {
    private let storage: Mutex<[UInt8]>

    init(_ bytes: consuming [UInt8]) {
        storage = Mutex(bytes)
    }

    /// The UTF-8 bytes of `text` (rfb.md 3.7, "Characters outside ASCII").
    convenience init(utf8 text: String) {
        self.init(Array(text.utf8))
    }

    var count: Int { storage.withLock { $0.count } }

    /// Calls `body` with the bytes where they lie. After `wipe()` they are
    /// all zero.
    func withBytes<R: Sendable>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try storage.withLock { try $0.withUnsafeBytes(body) }
    }

    /// Overwrites the bytes in place. `memset_s` is used because the
    /// compiler may not remove it as a store nobody reads.
    func wipe() {
        storage.withLock { bytes in
            bytes.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress, raw.count > 0 {
                    _ = memset_s(base, raw.count, 0, raw.count)
                }
            }
        }
    }

    deinit {
        wipe()
    }
}

extension SecretBytes: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "SecretBytes(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .class) }
}

/// The owner's answer to a credential request, as buffers PlusRFB can wipe.
enum CredentialBytes: Sendable {
    case password(SecretBytes)
    case namePassword(name: SecretBytes, password: SecretBytes)

    /// Copies the answer's strings into buffers. The strings themselves stay
    /// the owner's.
    init(_ credential: RemoteCredential) {
        switch credential {
        case .password(let password):
            self = .password(SecretBytes(utf8: password))
        case .usernamePassword(let username, let password):
            self = .namePassword(name: SecretBytes(utf8: username), password: SecretBytes(utf8: password))
        }
    }

    /// The password, whichever form the answer had.
    var password: SecretBytes {
        switch self {
        case .password(let password): return password
        case .namePassword(_, let password): return password
        }
    }

    /// Wipes every buffer of the answer.
    func wipe() {
        switch self {
        case .password(let password):
            password.wipe()
        case .namePassword(let name, let password):
            name.wipe()
            password.wipe()
        }
    }
}

extension CredentialBytes: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        switch self {
        case .password: return "password(<redacted>)"
        case .namePassword: return "namePassword(<redacted>)"
        }
    }

    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .enum) }
}
