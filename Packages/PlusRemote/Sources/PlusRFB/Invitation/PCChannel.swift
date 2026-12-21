import CryptoKit
import Foundation
import Network
import Security
import Synchronization

/// One ordered, authenticated stream. No unprotected stream builder is
/// available to a caller of the viewer. The tests supply an in-memory peer.
protocol PCChannel: Sendable {
    func open() async throws
    func write(_ bytes: Data) async throws
    func read(upTo maximum: Int) async throws -> Data
    func cancel()
}

/// TLS readiness by itself never authorizes a write. A framework that
/// skipped the verify block would leave this gate shut (rfb.md 21.1).
final class PCServerPin: Sendable {
    private enum Verdict { case pending, matched, refused }
    private let verdict = Mutex(Verdict.pending)
    private let expected: [UInt8]

    init(_ digest: [UInt8]) {
        expected = digest
    }

    var matched: Bool { verdict.withLock { $0 == .matched } }
    var refused: Bool { verdict.withLock { $0 == .refused } }

    @discardableResult
    func verify(leafDER: Data?) -> Bool {
        let matches = if let leafDER, !leafDER.isEmpty {
            SHA256.hash(data: leafDER).elementsEqual(expected)
        } else {
            false
        }
        return verdict.withLock { state in
            guard matches, state != .refused else {
                state = .refused
                return false
            }
            state = .matched
            return true
        }
    }
}

/// A separate TLS connection, with the invitation as the sole trust
/// anchor. Neither the general RFB stream nor a login delegate is involved.
final class PCTLSChannel: PCChannel {
    private typealias Failure = PlusRFBBackend.InvitedViewer.Failure
    private let connection: NWConnection
    private let verification: PCServerPin
    private let opened = AsyncStream<Result<Void, Failure>>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private let queue = DispatchQueue(label: "PlusRFB.invitation")

    init?(_ invite: PCInvitation) {
        guard let address = IPv4Address(Data(invite.address)),
              let port = NWEndpoint.Port(rawValue: invite.port) else { return nil }
        let pin = PCServerPin(invite.pin)
        verification = pin
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_set_tls_false_start_enabled(options, false)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_challenge_block(options, { _, complete in
            // Even an optional request for a client identity is outside v1.
            pin.verify(leafDER: nil)
            complete(nil)
        }, queue)
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let peer = sec_trust_copy_ref(trust).takeRetainedValue()
            guard SecTrustSetNetworkFetchAllowed(peer, false) == errSecSuccess,
                  let chain = SecTrustCopyCertificateChain(peer) as? [SecCertificate],
                  let leaf = chain.first else {
                complete(pin.verify(leafDER: nil))
                return
            }
            complete(pin.verify(leafDER: SecCertificateCopyData(leaf) as Data))
        }, queue)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.preferNoProxies = true
        connection = NWConnection(host: .ipv4(address), port: port, using: parameters)
    }

    func open() async throws {
        try Task.checkCancellation()
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .setup, .preparing:
                return
            case .ready where verification.matched:
                opened.continuation.yield(.success(()))
                opened.continuation.finish()
            default:
                // Including .waiting. This invitation never reconnects.
                opened.continuation.yield(.failure(verification.refused ? .wrongCertificate : .unavailable))
                cancel()
            }
        }
        connection.start(queue: queue)
        var events = opened.stream.makeAsyncIterator()
        guard let result = await events.next() else { throw Failure.unavailable }
        try result.get()
    }

    func write(_ bytes: Data) async throws {
        try Task.checkCancellation()
        guard verification.matched else { throw Failure.wrongCertificate }
        try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if error == nil { resume.resume() }
                else { resume.resume(throwing: Failure.unavailable) }
            })
        }
    }

    func read(upTo maximum: Int) async throws -> Data {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { resume in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maximum) { data, context, complete, error in
                let final = complete && context?.isFinal == true
                resume.resume(with: Result { try Self.content(data, final: final, error: error) })
            }
        }
    }

    /// A final context may carry bytes. Never answer or display them after
    /// the host has closed its side of this one-use stream.
    static func content(_ data: Data?, final: Bool, error: NWError?) throws -> Data {
        guard !final, error == nil, let data, !data.isEmpty else { throw Failure.unavailable }
        return data
    }

    func cancel() {
        opened.continuation.finish()
        connection.cancel()
    }

    deinit { cancel() }
}
