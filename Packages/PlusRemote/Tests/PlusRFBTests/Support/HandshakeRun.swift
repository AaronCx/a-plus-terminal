import Foundation
import RemoteCore
@testable import PlusRFB

/// One handshake played into a `HandshakeMachine`: the server's bytes in,
/// cut into pieces, and everything the machine did with them. It plays the
/// part the link will play, by the contract the machine's own comment gives:
/// a piece is used whole unless an action says how much of it was used, and
/// what is left of a piece when the machine asks for a credential is given
/// again once the answer is in.
struct HandshakeRun: Equatable {
    /// Each write of the client, in order.
    var sends: [[UInt8]] = []
    /// Each credential request.
    var asked: [RemoteCredentialRequest.Form] = []
    /// How many bytes of the piece in hand were used at each request.
    var usedAtRequest: [Int] = []
    /// The account logins computed, as they were sent.
    var logins: [AppleDHLogin.Reply] = []
    /// The result, when the handshake finished.
    var serverInit: ServerInit?
    /// The server's bytes after the end of ServerInit.
    var leftover: [UInt8] = []
    /// The failure, when it failed.
    var failure: RFBFailure?
    /// How many of the server's bytes had been handed over when it failed.
    var offered = 0

    /// Everything the client wrote, joined.
    var sent: [UInt8] { sends.flatMap { $0 } }

    /// Plays `server` into a new machine.
    /// - Parameters:
    ///   - credential: the owner's answer to a request; nil is "none saved".
    ///   - thenEnds: the stream ends after the last byte, and the machine is
    ///     asked what that means.
    ///   - random: where an account login's random bytes come from; a new
    ///     seeded source for each run unless a test gives one.
    static func play(_ server: [UInt8], chunking: StreamChunking = .whole, options: RFBOptions = .standard,
                     credential: RemoteCredential? = .password("plusrfb"), thenEnds: Bool = false,
                     random: TestRandom = TestRandom()) -> HandshakeRun {
        var machine = HandshakeMachine(options: options)
        return play(server, into: &machine, chunking: chunking, credential: credential, thenEnds: thenEnds,
                    random: random)
    }

    static func play(_ server: [UInt8], into machine: inout HandshakeMachine, chunking: StreamChunking = .whole,
                     credential: RemoteCredential? = .password("plusrfb"), thenEnds: Bool = false,
                     random: TestRandom = TestRandom()) -> HandshakeRun {
        var run = HandshakeRun()
        var pieces = chunking.split(server)[...]
        do {
            while let piece = pieces.first, run.serverInit == nil {
                pieces = pieces.dropFirst()
                run.offered += piece.count
                var rest = piece[...]
                while !rest.isEmpty, run.serverInit == nil {
                    // A slice that does not start at index zero, as a slice
                    // of a received chunk does not.
                    let padded = Data([0xa5, 0x5a, 0xa5] + rest)
                    let actions = try machine.consume(padded[3...])
                    var used = rest.count
                    for action in actions {
                        switch action {
                        case .send(let bytes):
                            run.sends.append(bytes)
                        case .askCredential(let form, let count):
                            run.asked.append(form)
                            run.usedAtRequest.append(count)
                            used = count
                            let answer = credential.map { CredentialBytes($0) }
                            for later in try machine.credentialArrived(answer) {
                                switch later {
                                case .send(let bytes):
                                    run.sends.append(bytes)
                                case .computeLogin(let job):
                                    // As the link does it, never stopped.
                                    guard let reply = try AppleDHLogin.reply(job, random: random.source,
                                                                             shouldStop: { false }) else {
                                        run.failure = .internalError
                                        return run
                                    }
                                    run.logins.append(reply)
                                    for sent in try machine.loginComputed(reply) {
                                        guard case .send(let bytes) = sent else {
                                            run.failure = .internalError
                                            return run
                                        }
                                        run.sends.append(bytes)
                                    }
                                case .askCredential, .finished:
                                    run.failure = .internalError
                                    return run
                                }
                            }
                        case .finished(let serverInit, let count):
                            run.serverInit = serverInit
                            used = count
                        case .computeLogin(let job):
                            // Only an answer of the owner's leads there.
                            job.wipe()
                            run.failure = .internalError
                            return run
                        }
                    }
                    rest = rest.dropFirst(used)
                }
                if run.serverInit != nil {
                    run.leftover = Array(rest) + pieces.flatMap { $0 }
                }
            }
            if thenEnds, run.serverInit == nil {
                run.failure = machine.streamEnded()
            }
        } catch {
            // Every call in the block throws `RFBFailure` and nothing else.
            run.failure = error
        }
        return run
    }
}
