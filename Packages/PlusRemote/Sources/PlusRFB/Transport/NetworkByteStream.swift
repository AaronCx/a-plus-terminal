import Foundation
import Network
import Synchronization

/// A `RemoteByteStream` over one TCP connection of the system's own network
/// stack. The only file of this module that imports Network, and so the only
/// place where the client opens a socket: one connection, to the host and
/// port its owner named.
///
/// What it has to get right about the system's connection, each observed on
/// loopback before this was written:
///
/// - A refused connection is reported as "waiting", not as "failed": the
///   system would keep it to try again when the network changes. Here a
///   connection that has to wait has ended, as refused or as unreachable.
/// - A host that closes gives a last piece, or none, marked complete, with no
///   error. What arrived is delivered, and then the end.
/// - After a cancel the outstanding receive completes either with "nothing,
///   complete, no error" or with an error. Both are the one `.cancelled`.
/// - The system reads no further than it is asked to. With no receive
///   outstanding the host is held back by TCP, which is the client's
///   backpressure.
///
/// `Sendable` with nothing unchecked: the system's connection is `Sendable`,
/// and the little state kept beside it sits in a mutex.
final class NetworkByteStream: RemoteByteStream {
    private struct State {
        var handler: (@Sendable (RemoteByteStreamEvent) -> Void)?
        var started = false
        var ready = false
        var ended = false
        var cancelled = false
    }

    private let connection: NWConnection
    private let state = Mutex(State())

    /// Nil when `port` is not a port number (1 to 65,535). Nothing is opened
    /// until `start`.
    init?(host: String, port: Int, limits: RFBLimits = .standard) {
        guard (1...65_535).contains(port),
              let number = UInt16(exactly: port),
              let endpointPort = NWEndpoint.Port(rawValue: number) else { return nil }
        let parameters = NWParameters(tls: nil, tcp: Self.tcpOptions(limits: limits))
        // Screen pixels and input are interactive traffic: the system may
        // prefer them to bulk transfers.
        parameters.serviceClass = .interactiveVideo
        connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
    }

    /// The TCP settings of every connection (rfb.md 19, rows 33 and 35).
    static func tcpOptions(limits: RFBLimits) -> NWProtocolTCP.Options {
        let tcp = NWProtocolTCP.Options()
        // An input event is a few bytes and must leave at once, not wait to
        // be joined with the next.
        tcp.noDelay = true
        // Row 33: seconds to connect.
        tcp.connectionTimeout = limits.connectSeconds
        // Row 35. All three figures are set: with the idle time alone, the
        // system's own interval and count would leave a dead path unnoticed
        // for about ten minutes.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = limits.keepAliveIdleSeconds
        tcp.keepaliveInterval = limits.keepAliveIntervalSeconds
        tcp.keepaliveCount = limits.keepAliveProbes
        return tcp
    }

    deinit {
        // A stream that is let go without a cancel must not leave a socket
        // open behind it.
        connection.cancel()
    }

    func start(queue: DispatchSerialQueue, handler: @escaping @Sendable (RemoteByteStreamEvent) -> Void) {
        enum Begin { case nothing, connect, reportCancelled }
        let begin: Begin = state.withLock { state in
            guard !state.started else { return .nothing }
            state.started = true
            if state.cancelled {
                state.ended = true
                return .reportCancelled
            }
            state.handler = handler
            return .connect
        }
        switch begin {
        case .nothing:
            return
        case .reportCancelled:
            // Cancelled before it was started: the end is still reported,
            // once, on the queue.
            queue.async { handler(.ended(.cancelled)) }
        case .connect:
            connection.stateUpdateHandler = { [weak self] newState in
                self?.connectionChanged(to: newState)
            }
            connection.start(queue: queue)
        }
    }

    func receive(maximumLength: Int) {
        let maximum = max(1, maximumLength)
        connection.receive(minimumIncompleteLength: 1, maximumLength: maximum) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.deliver(.bytes(data))
            }
            if let error {
                self.finish(Self.end(for: error, whileConnecting: false))
            } else if isComplete {
                self.finish(.closedByPeer)
            } else if data?.isEmpty ?? true {
                // Neither bytes nor an end: the call is not answered yet.
                self.receive(maximumLength: maximum)
            }
        }
    }

    func send(_ bytes: Data) {
        let count = bytes.count
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if let error {
                self.finish(Self.end(for: error, whileConnecting: false))
            } else {
                self.deliver(.sent(count))
            }
        })
    }

    func cancel() {
        let started = state.withLock { state -> Bool in
            state.cancelled = true
            return state.started
        }
        // Before `start` there is no connection to stop; `start` reports the
        // end.
        if started { connection.cancel() }
    }

    private func connectionChanged(to newState: NWConnection.State) {
        switch newState {
        case .ready:
            let first = state.withLock { state -> Bool in
                let first = !state.ready
                state.ready = true
                return first
            }
            if first { deliver(.ready) }
        case .waiting(let error):
            // The system would wait for the network to change and try again.
            // For this client the attempt is over.
            finish(Self.end(for: error, whileConnecting: true))
            connection.cancel()
        case .failed(let error):
            let wasReady = state.withLock { $0.ready }
            finish(Self.end(for: error, whileConnecting: !wasReady))
            connection.cancel()
        case .cancelled:
            finish(.cancelled)
        default:
            break
        }
    }

    private func deliver(_ event: RemoteByteStreamEvent) {
        let handler = state.withLock { $0.ended ? nil : $0.handler }
        handler?(event)
    }

    /// `.ended` exactly once, and `.cancelled` whatever the system said once
    /// `cancel()` was called.
    private func finish(_ end: RemoteByteStreamEnd) {
        let report: (handler: (@Sendable (RemoteByteStreamEvent) -> Void)?, end: RemoteByteStreamEnd) = state.withLock { state in
            guard !state.ended else { return (nil, end) }
            state.ended = true
            let handler = state.handler
            // The handler holds whoever reads the stream: let go of it.
            state.handler = nil
            return (handler, state.cancelled ? .cancelled : end)
        }
        report.handler?(.ended(report.end))
    }

    /// What a failure of the system's connection means. Before the stream
    /// was ready, a refusal is "nothing is listening" and anything else is
    /// "could not be reached"; once it was ready, the stream broke.
    private static func end(for error: NWError, whileConnecting: Bool) -> RemoteByteStreamEnd {
        let reason = text(for: error)
        guard whileConnecting else { return .failed(reason) }
        if case .posix(let code) = error, code == .ECONNREFUSED { return .refused(reason) }
        return .unreachable(reason)
    }

    /// The system's own words for the failure: for a POSIX error its short
    /// text ("Connection refused"), for anything else the error's own
    /// description.
    private static func text(for error: NWError) -> String {
        guard case .posix(let code) = error else { return error.localizedDescription }
        return withUnsafeTemporaryAllocation(of: CChar.self, capacity: 256) { buffer -> String in
            guard let base = buffer.baseAddress, strerror_r(code.rawValue, base, buffer.count) == 0 else {
                return error.localizedDescription
            }
            return String(cString: base)
        }
    }
}
