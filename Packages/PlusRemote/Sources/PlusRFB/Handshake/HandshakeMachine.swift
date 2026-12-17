import Foundation
import RemoteCore

/// What the handshake ends with: the server's ServerInit and the versions
/// the two sides named (docs/protocol/rfb.md, sections 3.3 and 3.10).
struct ServerInit: Sendable, Equatable {
    /// The framebuffer's size in pixels, already inside the limits.
    var width: Int
    var height: Int
    /// The server's own pixel format. Kept for diagnostics and never decoded
    /// with: the client sets its own format before its first request.
    var pixelFormat: RFBPixelFormat
    /// The desktop's name, cut to its limit and cleaned (`HostText`).
    var name: String
    /// The version the server announced, as its greeting gave it.
    var announcedMajor: Int
    var announcedMinor: Int
    /// The minor version the session uses: 3, 7 or 8.
    var agreedMinor: Int

    /// Whether the greeting was the one a Mac's Screen Sharing sends,
    /// `RFB 003.889` (rfb.md 3.3, 15.1).
    var isAppleHost: Bool {
        announcedMajor == RFBNumbers.Version.major && announcedMinor == RFBNumbers.Version.appleMinor
    }
}

/// A string that came from the host, made fit to show a person (rfb.md 2.2).
enum HostText {
    /// What is put after a string that was not valid UTF-8 and was read as
    /// Latin-1 instead, so that the alteration is visible.
    static let fallbackMark = " (not UTF-8)"

    /// Decodes `bytes` as UTF-8, or as Latin-1 when they are not valid
    /// UTF-8, in which case the mark is added. It cannot fail. Control
    /// characters and line breaks become spaces: the text is shown in one
    /// line of a sentence. So do format characters (the bidirectional
    /// overrides and isolates, zero-width spaces and joiners, the byte-order
    /// mark): they are invisible, and could make the sentence show other
    /// words, or in another order, than the host sent (rfb.md 2.2).
    ///
    /// `cut` says the bytes are only the beginning of what the host meant
    /// to send (its length was above the limit, or the connection ended
    /// first). The cut may have fallen inside a character, so an unfinished
    /// character at the end is left out before the bytes are judged.
    static func decode(_ bytes: [UInt8], cut: Bool) -> String {
        var bytes = bytes[...]
        if cut { bytes = bytes.dropLast(unfinishedTail(of: bytes)) }
        let text: String
        if let valid = String(validating: bytes, as: UTF8.self) {
            text = valid
        } else {
            // Latin-1: every byte is the code point of the same number.
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: bytes.map { Unicode.Scalar($0) })
            text = String(scalars) + fallbackMark
        }
        var cleaned = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: cleaned.append(" ")
            default: cleaned.append(scalar)
            }
        }
        return String(cleaned)
    }

    /// How many bytes at the end belong to a UTF-8 character whose last
    /// bytes are missing: 0 to 3.
    private static func unfinishedTail(of bytes: ArraySlice<UInt8>) -> Int {
        var back = 0
        // At most three continuation bytes can stand before the end.
        while back < 4, back < bytes.count {
            let byte = bytes[bytes.endIndex - 1 - back]
            if byte & 0xc0 == 0x80 {
                back += 1
                continue
            }
            let length: Int
            if byte & 0x80 == 0 { length = 1 }
            else if byte & 0xe0 == 0xc0 { length = 2 }
            else if byte & 0xf0 == 0xe0 { length = 3 }
            else if byte & 0xf8 == 0xf0 { length = 4 }
            else { return 0 }
            // `back + 1` bytes of the character are here.
            return back + 1 < length ? back + 1 : 0
        }
        return 0
    }
}

/// The handshake, from the server's version message to the end of
/// ServerInit, as a state machine with no socket and no clock: bytes in,
/// actions out (rfb.md, section 3).
///
/// Every state waits for an exact number of bytes or for the owner's answer.
/// A count taken from the wire is compared with its limit before the state
/// that would keep that many bytes is entered, and nothing here can trap on
/// any bytes a server sends.
///
/// How the link uses it:
///
/// - `consume` takes the next piece of what the server sent. It uses all of
///   the piece, unless its last action is `.askCredential` or `.finished`:
///   each of those says how many bytes were used, and the rest of the piece
///   is not looked at.
/// - After `.askCredential` the machine waits. The rest of the piece, and
///   whatever arrives meanwhile, stays with the caller, which gives it to
///   `consume` again once the machine waits no more. `consume` must not be
///   called while the machine waits.
/// - `credentialArrived` takes the owner's answer. For the account login
///   (type 30) it answers with `.computeLogin`: the caller computes the
///   login, which wipes the answer's buffers, and hands the result to
///   `loginComputed`. Until then the machine still waits.
/// - After `.finished` the machine is done, and the rest of the piece
///   belongs to whoever reads the messages that follow.
/// - A failure is thrown as an `RFBFailure`, and the same one is thrown by
///   every later call. Actions gathered by a call that throws are dropped:
///   the connection ends, so nothing more needs to be sent.
struct HandshakeMachine {
    enum Action: Equatable {
        /// Write these bytes, after everything written before.
        case send([UInt8])
        /// Ask the owner for a credential of this form. `used` bytes of the
        /// piece were taken.
        case askCredential(RemoteCredentialRequest.Form, used: Int)
        /// Compute the account login from this job, with `AppleDHLogin.reply`,
        /// and give the result to `loginComputed`.
        case computeLogin(AppleDHLogin.Job)
        /// The handshake is over. `used` bytes of the piece were taken.
        case finished(ServerInit, used: Int)
    }

    /// The security types this build has code for. A type is chosen only if
    /// it is here and in the options' order (rfb.md 3.4).
    static let builtSecurityTypes: [UInt8] = [
        RFBNumbers.SecurityType.none,
        RFBNumbers.SecurityType.diffieHellman,
        RFBNumbers.SecurityType.vncAuthentication,
    ]

    /// Why the server is sending a reason string.
    private enum Refusal: Equatable {
        /// Before a security type was agreed (rfb.md 3.4, 3.5).
        case connection
        /// A SecurityResult other than 0 (rfb.md 3.8).
        case result(status: UInt32)
    }

    private enum State: Equatable {
        /// 12 bytes (rfb.md 3.2).
        case serverVersion
        /// 4 bytes: version 3.3, where the server decides (rfb.md 3.5).
        case securityWord
        /// 1 byte: how many types follow (rfb.md 3.4).
        case securityCount
        /// That many bytes.
        case securityTypes
        /// 4 bytes: the length of a reason (rfb.md 3.8).
        case reasonLength(Refusal)
        /// The part of the reason that is kept. `cut`: the host meant to
        /// send more.
        case reason(Refusal, cut: Bool)
        /// 16 bytes (rfb.md 3.7).
        case vncChallenge
        /// The owner's answer, for this challenge.
        case awaitPassword(challenge: [UInt8])
        /// 4 bytes: the generator and the key size of type 30 (rfb.md 15.2).
        case loginHeader
        /// Twice the key size: the prime and the host's public value.
        case loginBody(generator: [UInt8], keySize: Int)
        /// The owner's name and password, for these values.
        case awaitAccount(AppleDHLogin.Parameters)
        /// The login is being computed from a job of this key size.
        case computing(keySize: Int)
        /// 4 bytes (rfb.md 3.8).
        case securityResult
        /// 24 bytes: sizes, the pixel format, the name's length (rfb.md
        /// 3.10).
        case serverInitFixed
        /// The part of the name that is kept, then `dropped` more bytes.
        case serverName(dropped: Int)
        /// The rest of a name, read and not kept.
        case nameTail
        case finished
        case failed(RFBFailure)
    }

    private let securityOrder: [UInt8]
    private let highestVersion: Int
    private let limits: RFBLimits

    private var state = State.serverVersion
    /// How many bytes the state in hand waits for.
    private var need = RFBNumbers.Version.messageLength
    /// The bytes of that field that have arrived: never more than `need`,
    /// and `need` is never above a limit.
    private var field: [UInt8] = []
    private var fieldMemory: CountedMemory?
    /// Bytes still to read and drop (the rest of a long name).
    private var dropping = 0

    private var announcedMajor = 0
    private var announcedMinor = 0
    private var credentialSent = false
    private var partial: ServerInit?

    /// The minor version agreed, once the server's greeting has been
    /// answered: 3, 7 or 8.
    private(set) var agreedMinor = 0

    init(options: RFBOptions = .standard) {
        securityOrder = options.securityOrder
        highestVersion = options.highestVersion
        limits = options.limits
        field.reserveCapacity(RFBNumbers.Init.serverInitFixedLength)
    }

    /// Whether the machine waits for `credentialArrived`.
    var isWaitingForCredential: Bool { requestedForm != nil }

    /// Whether the machine waits for `loginComputed`.
    var isComputingLogin: Bool {
        if case .computing = state { return true }
        return false
    }

    /// The form of credential the machine waits for, if it waits for one.
    private var requestedForm: RemoteCredentialRequest.Form? {
        switch state {
        case .awaitPassword: return .password
        case .awaitAccount: return .usernameAndPassword
        default: return nil
        }
    }

    var isFinished: Bool { state == .finished }

    /// Where the handshake is, in the words a person is told when the host
    /// goes quiet or closes there.
    var awaiting: RFBFailure.Step {
        switch state {
        case .serverVersion:
            return .version
        case .securityWord, .securityCount, .securityTypes:
            return .security
        case .reasonLength(.connection), .reason(.connection, _):
            return .security
        case .reasonLength(.result), .reason(.result, _), .securityResult:
            // With no credential in play the sign-in is still being agreed.
            return credentialSent ? .credential : .security
        case .vncChallenge, .awaitPassword, .loginHeader, .loginBody, .awaitAccount, .computing:
            return .credential
        case .serverInitFixed, .serverName, .nameTail, .finished, .failed:
            return .serverInit
        }
    }

    // MARK: Bytes in

    /// Takes the next piece of what the server sent.
    mutating func consume(_ chunk: Data) throws(RFBFailure) -> [Action] {
        if case .failed(let failure) = state { throw failure }
        guard !isFinished, !isWaitingForCredential, !isComputingLogin else { throw fail(.internalError) }
        var actions: [Action] = []
        var index = chunk.startIndex
        do {
            while index < chunk.endIndex {
                let available = chunk.endIndex - index
                if state == .nameTail {
                    let taken = min(dropping, available)
                    index += taken
                    dropping -= taken
                    if dropping == 0 { finish() }
                } else {
                    let taken = min(need - field.count, available)
                    field.append(contentsOf: chunk[index..<index + taken])
                    index += taken
                    if field.count == need { try fieldArrived(&actions) }
                }
                let used = index - chunk.startIndex
                if let form = requestedForm {
                    actions.append(.askCredential(form, used: used))
                    return actions
                }
                if state == .finished, let done = partial {
                    actions.append(.finished(done, used: used))
                    return actions
                }
            }
        } catch {
            throw fail(error)
        }
        return actions
    }

    /// The owner's answer to `.askCredential`, or nil when there is none.
    /// The buffers of the answer are wiped before this returns, on every
    /// path but one: when it hands them on in `.computeLogin`, whose job
    /// wipes them.
    mutating func credentialArrived(_ credential: CredentialBytes?) throws(RFBFailure) -> [Action] {
        var handedOn = false
        defer { if !handedOn { credential?.wipe() } }
        if case .failed(let failure) = state { throw failure }
        switch state {
        case .awaitPassword(let challenge):
            guard let credential else { throw fail(.credentialMissing(.password)) }
            // A name that came with the password is not used: type 2 has
            // none.
            guard let response = VNCPasswordResponse.make(password: credential.password, challenge: challenge) else {
                throw fail(.internalError)
            }
            credentialSent = true
            wait(for: .securityResult, bytes: 4)
            return [.send(response)]
        case .awaitAccount(let parameters):
            // Checked before anything is sent: no answer, a password with
            // no name, or a name or a password the block cannot carry
            // (rfb.md 15.3, row 8).
            guard let credential else { throw fail(.credentialMissing(.usernameAndPassword)) }
            guard case .namePassword(let name, let password) = credential else { throw fail(.credentialWrongKind) }
            do {
                try AppleDHLogin.checkCredential(name: name, password: password, limit: limits.loginCredentialBytes)
            } catch {
                throw fail(error)
            }
            handedOn = true
            wait(for: .computing(keySize: parameters.keySize), bytes: 0)
            return [.computeLogin(AppleDHLogin.Job(parameters: parameters, name: name, password: password))]
        default:
            throw fail(.internalError)
        }
    }

    /// The account login as computed for `.computeLogin`: the 128 encrypted
    /// bytes and the client's public value, sent as one write (rfb.md 15.2,
    /// row 7).
    mutating func loginComputed(_ reply: AppleDHLogin.Reply) throws(RFBFailure) -> [Action] {
        if case .failed(let failure) = state { throw failure }
        guard case .computing(let keySize) = state, reply.encrypted.count == RFBNumbers.AppleLogin.blockLength,
              reply.clientPublic.count == keySize else { throw fail(.internalError) }
        credentialSent = true
        wait(for: .securityResult, bytes: 4)
        return [.send(reply.encrypted + reply.clientPublic)]
    }

    /// What the stream ending means in the state the machine is in. The
    /// machine has failed with it from then on.
    mutating func streamEnded() -> RFBFailure {
        let failure: RFBFailure
        switch state {
        case .failed(let earlier):
            return earlier
        case .finished:
            // The handshake is over: its end is not the machine's to judge.
            failure = .internalError
        case .reasonLength(let refusal):
            failure = Self.failure(for: refusal, reason: nil, credentialSent: credentialSent)
        case .reason(let refusal, _):
            // Not an error here: the part of the reason that arrived is used.
            let reason = field.isEmpty ? nil : HostText.decode(field, cut: true)
            failure = Self.failure(for: refusal, reason: reason, credentialSent: credentialSent)
        case .securityResult where credentialSent:
            // In 3.3 and 3.7 a server may close in place of a result, and
            // the likeliest cause is the password.
            failure = .loginRejected(reason: nil, tooMany: false)
        default:
            failure = .closedDuringHandshake(awaiting)
        }
        return fail(failure)
    }

    // MARK: One field

    private mutating func fieldArrived(_ actions: inout [Action]) throws(RFBFailure) {
        var cursor = ByteCursor(Data(field))
        switch state {
        case .serverVersion:
            try versionArrived(&actions)

        case .securityWord:
            // Version 3.3: the choice is the server's (rfb.md 3.5).
            let word = try cursor.u32()
            switch word {
            case 0:
                wait(for: .reasonLength(.connection), bytes: 4)
            case UInt32(RFBNumbers.SecurityType.none):
                guard takes(RFBNumbers.SecurityType.none) else {
                    throw .noUsableSecurity(offered: [RFBNumbers.SecurityType.none])
                }
                // No SecurityResult after None in 3.3 (rfb.md 3.8).
                sendClientInit(&actions)
            case UInt32(RFBNumbers.SecurityType.vncAuthentication):
                guard takes(RFBNumbers.SecurityType.vncAuthentication) else {
                    throw .noUsableSecurity(offered: [RFBNumbers.SecurityType.vncAuthentication])
                }
                wait(for: .vncChallenge, bytes: RFBNumbers.VNCAuthentication.challengeLength)
            default:
                throw .protocolError("security word \(word)")
            }

        case .securityCount:
            // The count is one byte: at most 255 types, the field's own
            // range.
            let count = Int(try cursor.u8())
            if count == 0 {
                wait(for: .reasonLength(.connection), bytes: 4)
            } else {
                wait(for: .securityTypes, bytes: count)
            }

        case .securityTypes:
            try typesArrived(field, &actions)

        case .reasonLength(let refusal):
            let length = Int(try cursor.u32())
            // rfb.md 19, row 1: a length above the maximum is not read at
            // all, and the refusal is reported without a reason.
            guard length > 0, length <= limits.reasonLengthMaximum else {
                throw Self.failure(for: refusal, reason: nil, credentialSent: credentialSent)
            }
            let kept = min(length, max(0, limits.reasonKeptBytes))
            guard kept > 0 else {
                throw Self.failure(for: refusal, reason: nil, credentialSent: credentialSent)
            }
            wait(for: .reason(refusal, cut: kept < length), bytes: kept)

        case .reason(let refusal, let cut):
            throw Self.failure(for: refusal, reason: HostText.decode(field, cut: cut), credentialSent: credentialSent)

        case .vncChallenge:
            // Asked only now, with the challenge already here, so that the
            // time a person takes cannot run into the server's patience for
            // more than the typing itself (rfb.md 3.12).
            wait(for: .awaitPassword(challenge: field), bytes: 0)

        case .loginHeader:
            // The key size is checked before the state that keeps twice as
            // many bytes is entered (rfb.md 15.3, row 2).
            let header = try AppleDHLogin.Parameters.header(field, limits: limits)
            wait(for: .loginBody(generator: header.generator, keySize: header.keySize), bytes: 2 * header.keySize)

        case .loginBody(let generator, let keySize):
            // As for the challenge, the owner is asked only once the host's
            // values are here and have passed their checks (rfb.md 15.3,
            // rows 3 to 5; 15.5, row 3).
            let parameters = try AppleDHLogin.Parameters(generator: generator, keySize: keySize, body: field)
            wait(for: .awaitAccount(parameters), bytes: 0)

        case .securityResult:
            let status = try cursor.u32()
            if status == RFBNumbers.SecurityResult.accepted {
                sendClientInit(&actions)
            } else if agreedMinor == RFBNumbers.Version.minor8 {
                // Only 3.8 sends a reason after a refusal (rfb.md 3.8).
                wait(for: .reasonLength(.result(status: status)), bytes: 4)
            } else {
                throw Self.failure(for: .result(status: status), reason: nil, credentialSent: credentialSent)
            }

        case .serverInitFixed:
            let width = Int(try cursor.u16())
            let height = Int(try cursor.u16())
            let format = try RFBPixelFormat(reading: &cursor)
            let nameLength = Int(try cursor.u32())
            // rfb.md 19, row 5: before anything is allocated for it.
            try limits.checkFramebuffer(width: width, height: height)
            // Row 2: a name above the maximum is a protocol error.
            guard nameLength <= limits.nameLengthMaximum else {
                throw .protocolError("name length \(nameLength)")
            }
            partial = ServerInit(width: width, height: height, pixelFormat: format, name: "",
                                 announcedMajor: announcedMajor, announcedMinor: announcedMinor,
                                 agreedMinor: agreedMinor)
            let kept = min(nameLength, max(0, limits.nameKeptBytes))
            if kept > 0 {
                wait(for: .serverName(dropped: nameLength - kept), bytes: kept)
            } else {
                dropTail(nameLength)
            }

        case .serverName(let dropped):
            partial?.name = HostText.decode(field, cut: dropped > 0)
            dropTail(dropped)

        case .awaitPassword, .awaitAccount, .computing, .nameTail, .finished, .failed:
            throw .internalError
        }
    }

    private mutating func versionArrived(_ actions: inout [Action]) throws(RFBFailure) {
        guard let (major, minor) = Self.parseVersion(field) else { throw .notRFB }
        announcedMajor = major
        announcedMinor = minor
        // The table of rfb.md 3.3.
        let known = RFBNumbers.Version.self
        let chosen: Int
        if major < known.major || (major == known.major && minor < known.minor3) {
            throw .unsupportedVersion(major: major, minor: minor)
        } else if major == known.major && minor < known.minor7 {
            chosen = known.minor3
        } else if major == known.major && minor == known.minor7 {
            chosen = known.minor7
        } else {
            // 3.8, a 3.x above 8 (a Mac's 3.889) and any later major.
            chosen = known.minor8
        }
        // A test may hold the answer down to an older handshake.
        let ceiling = highestVersion >= known.minor8 ? known.minor8
            : (highestVersion >= known.minor7 ? known.minor7 : known.minor3)
        agreedMinor = min(chosen, ceiling)
        actions.append(.send(Self.versionMessage(minor: agreedMinor)))
        if agreedMinor == known.minor3 {
            wait(for: .securityWord, bytes: 4)
        } else {
            wait(for: .securityCount, bytes: 1)
        }
    }

    private mutating func typesArrived(_ offered: [UInt8], _ actions: inout [Action]) throws(RFBFailure) {
        // Ours to prefer, in our order; the server's order means nothing
        // (rfb.md 3.4). Zero is never a choice.
        let order = securityOrder.filter { $0 != RFBNumbers.SecurityType.invalid && Self.builtSecurityTypes.contains($0) }
        // Type 2 is never a way round type 30: from a list that offers the
        // login by account, a client that does not take it takes nothing.
        // Otherwise an account's password could be sent as the response of
        // type 2, whose key can be searched for offline (rfb.md 15.3, row 1).
        let account = RFBNumbers.SecurityType.diffieHellman
        if offered.contains(account), !order.contains(account) {
            throw .noUsableSecurity(offered: offered)
        }
        guard let choice = order.first(where: { offered.contains($0) }) else {
            throw .noUsableSecurity(offered: offered)
        }
        actions.append(.send([choice]))
        if choice == RFBNumbers.SecurityType.vncAuthentication {
            wait(for: .vncChallenge, bytes: RFBNumbers.VNCAuthentication.challengeLength)
        } else if choice == RFBNumbers.SecurityType.diffieHellman {
            wait(for: .loginHeader, bytes: RFBNumbers.AppleLogin.headerLength)
        } else if agreedMinor == RFBNumbers.Version.minor8 {
            // After None only 3.8 sends a SecurityResult (rfb.md 3.6).
            wait(for: .securityResult, bytes: 4)
        } else {
            sendClientInit(&actions)
        }
    }

    /// ClientInit: one byte, shared, always (rfb.md 3.9).
    private mutating func sendClientInit(_ actions: inout [Action]) {
        actions.append(.send([RFBNumbers.Init.sharedFlag]))
        wait(for: .serverInitFixed, bytes: RFBNumbers.Init.serverInitFixedLength)
    }

    private mutating func dropTail(_ count: Int) {
        if count > 0 {
            dropping = count
            wait(for: .nameTail, bytes: 0)
        } else {
            finish()
        }
    }

    private mutating func finish() {
        wait(for: .finished, bytes: 0)
    }

    private mutating func wait(for next: State, bytes: Int) {
        state = next
        need = bytes
        field.removeAll(keepingCapacity: true)
        // Let go first: there is one field at a time.
        fieldMemory = nil
        fieldMemory = limits.counted(bytes)
    }

    /// Records the first failure: every later call throws it again.
    private mutating func fail(_ failure: RFBFailure) -> RFBFailure {
        if case .failed(let earlier) = state { return earlier }
        state = .failed(failure)
        field.removeAll()
        return failure
    }

    private func takes(_ type: UInt8) -> Bool {
        securityOrder.contains(type) && Self.builtSecurityTypes.contains(type)
    }

    // MARK: Pieces without state

    /// The refusal a person is told about (rfb.md 3.8): an authentication
    /// failure when a credential was sent, a connection failure otherwise.
    private static func failure(for refusal: Refusal, reason: String?, credentialSent: Bool) -> RFBFailure {
        switch refusal {
        case .connection:
            return .refused(reason: reason)
        case .result(let status):
            guard credentialSent else { return .securityFailed(reason: reason) }
            return .loginRejected(reason: reason, tooMany: status == RFBNumbers.SecurityResult.tooManyAttempts)
        }
    }

    /// The two numbers of a version message, or nil for 12 bytes that do not
    /// have its shape: `RFB `, three digits, a full stop, three digits, a
    /// line feed (rfb.md 3.2).
    static func parseVersion(_ bytes: [UInt8]) -> (major: Int, minor: Int)? {
        guard bytes.count == RFBNumbers.Version.messageLength,
              bytes[0] == 0x52, bytes[1] == 0x46, bytes[2] == 0x42, bytes[3] == 0x20,
              bytes[7] == 0x2e, bytes[11] == 0x0a else { return nil }
        func number(_ digits: ArraySlice<UInt8>) -> Int? {
            var value = 0
            for digit in digits {
                guard (0x30...0x39).contains(digit) else { return nil }
                value = value * 10 + Int(digit - 0x30)
            }
            return value
        }
        guard let major = number(bytes[4..<7]), let minor = number(bytes[8..<11]) else { return nil }
        return (major, minor)
    }

    /// The 12 bytes the client answers with: `RFB 003.00` and the minor
    /// version's one digit, then a line feed.
    static func versionMessage(minor: Int) -> [UInt8] {
        let digit = UInt8(truncatingIfNeeded: 0x30 + max(0, min(9, minor)))
        return [0x52, 0x46, 0x42, 0x20, 0x30, 0x30, 0x33, 0x2e, 0x30, 0x30, digit, 0x0a]
    }
}
