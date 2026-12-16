import CoreGraphics
import Foundation
import RemoteCore

/// Our own RFB (VNC) client. One object is one connection: connect once,
/// then discard.
///
/// The contract is `RemoteDesktopBackend`'s. What is this client's own:
///
/// - Every event is delivered on the main actor in the order it happened,
///   never inside the call that caused it, and nothing is delivered after
///   `.disconnected`. A size, a pointer shape and a clipboard text that come
///   faster than the main actor runs are told as the newest of each.
/// - After `disconnect()` only the states that close the connection still
///   arrive, also when `connect()` was called in the same turn. The frame
///   sink is detached before that call returns; a frame call that was
///   already under way on the decoding thread may reach it afterwards, with
///   a source it no longer knows.
/// - When the host ends the connection, the whole updates that had arrived
///   before the end are still drawn, and they can reach the frame sink after
///   the owner has heard `.disconnected` (rule 5 of `RemoteFrameSink`
///   allows it). Nothing else reaches it, and `disconnect()` stops them.
/// - A credential is asked for when the host wants one. The answer's bytes
///   are copied into a buffer of the client's own, used once and wiped. The
///   strings of the answer stay the owner's.
@MainActor
public final class PlusRFBBackend: RemoteDesktopBackend {
    private enum Stage {
        /// `connect()` has not been called.
        case new
        case open
        /// `disconnect()` was called.
        case closing
        /// The final state was delivered.
        case over
    }

    public weak var delegate: (any RemoteDesktopBackendDelegate)?

    /// `.updateStatistics` from the start (silent without a `statsSink`);
    /// `.clipboardSend` and `.clipboardReceive` as well while the connection
    /// is up.
    public private(set) var capabilities: RemoteBackendCapabilities = .updateStatistics

    public var frameSink: (any RemoteFrameSink)?
    public var statsSink: (any RemoteStatsSink)?

    private let configuration: PlusRFBConfiguration
    private let options: RFBOptions
    private let makeStream: RFBLink.StreamFactory

    private var stage = Stage.new
    /// What the connection was begun with. Nil before `connect()`.
    private var delivery: Delivery?
    /// Nil before `connect()` and once the connection is over.
    private(set) var link: RFBLink?
    /// The sink of `delivery` still has this connection as its source.
    private var isAttached = false
    private var input: InputEncoder

    public convenience init(configuration: PlusRFBConfiguration) {
        let options = RFBOptions.standard
        self.init(configuration: configuration, options: options) { () throws(RFBFailure) in
            guard let stream = NetworkByteStream(host: configuration.host, port: configuration.port,
                                                 limits: options.limits) else {
                throw .badPort(configuration.port)
            }
            return stream
        }
    }

    init(configuration: PlusRFBConfiguration, options: RFBOptions, factory: @escaping RFBLink.StreamFactory) {
        self.configuration = configuration
        self.options = options
        makeStream = factory
        input = InputEncoder(limits: options.limits)
    }

    deinit {
        // Let go without a `disconnect()`: the two lanes must not live on.
        delivery?.stop.set()
        link?.post { $0.stop() }
    }

    // MARK: The connection

    public func connect() {
        guard stage == .new else { return }
        stage = .open
        let delivery = makeDelivery()
        if let sink = delivery.frameSink {
            sink.attach(source: delivery.source)
            isAttached = true
        }
        delivery.post(.state(.connecting))
        let link = RFBLink(configuration: configuration, options: options, delivery: delivery, makeStream: makeStream)
        self.link = link
        link.post { $0.start() }
    }

    public func disconnect() {
        switch stage {
        case .new:
            // Nothing to close. The final state is reported all the same,
            // and this object connects no more.
            stage = .closing
            makeDelivery().post(.state(.disconnected(nil)))
        case .open:
            stage = .closing
            // The flag first: from here the decoding thread starts no call,
            // so at most the one under way can still reach the sink.
            delivery?.stop.set()
            detach()
            delivery?.post(.state(.disconnecting))
            link?.post { $0.stop() }
        case .closing:
            break
        case .over:
            // It ended by itself, and the sink was not told. The decoding
            // thread may still be at work on what had arrived.
            delivery?.stop.set()
            detach()
        }
    }

    private func makeDelivery() -> Delivery {
        let delivery = Delivery(frameSink: frameSink, statsSink: statsSink) { [weak self] event in
            // The main queue keeps the order of each lane's events.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.receive(event) }
            }
        }
        self.delivery = delivery
        return delivery
    }

    private func detach() {
        guard isAttached, let delivery else { return }
        isAttached = false
        delivery.frameSink?.detach(source: delivery.source)
    }

    // MARK: Input

    public func key(_ keysym: RemoteKeysym, down: Bool) {
        send(input.key(keysym, down: down))
    }

    public func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {
        send(input.pointer(x: x, y: y, buttons: buttons))
    }

    public func scroll(x: Int, y: Int, dx: Int, dy: Int) {
        send(input.scroll(x: x, y: y, dx: dx, dy: dy))
    }

    /// False as well for a text of more than 1 MiB in the protocol's
    /// Latin-1. A character Latin-1 does not have arrives as a question
    /// mark.
    @discardableResult
    public func sendClipboard(_ text: String) -> Bool {
        guard stage == .open, capabilities.contains(.clipboardSend),
              let bytes = CutText.latin1(text, limit: options.limits.clientCutTextBytes),
              let message = ClientMessage.clientCutText(latin1: bytes) else { return false }
        send(message)
        return true
    }

    /// Always false: this client does not ask a host for a size yet, and
    /// never lists `.displaySizeRequest`.
    @discardableResult
    public func requestDisplay(size: RemotePixelSize) -> Bool { false }

    /// Dropped by the link unless the session is up.
    private func send(_ messages: [UInt8]) {
        guard stage == .open, !messages.isEmpty else { return }
        link?.post { $0.send(messages) }
    }

    // MARK: Events

    private func receive(_ event: BackendEvent) {
        // The two lanes post on their own, and the decoding lane can still
        // be at work when the link has ended. The final state is the last
        // event of a connection, so nothing passes after it.
        guard stage != .over else { return }
        if case .state(let state) = event { return move(to: state) }
        // The owner has closed the connection: what it was about to say no
        // longer matters.
        guard stage == .open else { return }
        switch event {
        case .state:
            break
        case .credentialNeeded(let request, let ticket):
            ask(request, ticket: ticket)
        case .framebufferSize(let size):
            resized(to: size)
        case .sizeWaiting:
            // The handshake's size was posted before anything that could
            // put a newer one here, so this one is newer.
            guard let size = delivery?.size.take() else { return }
            resized(to: size)
        case .established(let granted, let isAppleHost):
            input.isAppleHost = isAppleHost
            capabilities = granted
        case .cursorWaiting:
            switch delivery?.cursor.take() {
            case .empty:
                delegate?.backend(self, didUpdateCursorShape: nil, hotspot: .zero)
            case .pixels(let shape):
                // A shape the system makes no image of is left out: nil
                // would say that the host shows no pointer.
                guard let image = shape.makeImage() else { return }
                delegate?.backend(self, didUpdateCursorShape: image,
                                  hotspot: CGPoint(x: shape.hotspotX, y: shape.hotspotY))
            case nil:
                break
            }
        case .clipboardWaiting:
            guard let text = delivery?.clipboard.take() else { return }
            delegate?.backend(self, didReceiveClipboard: text)
        }
    }

    private func resized(to size: RemotePixelSize) {
        input.framebufferSize = size
        delegate?.backend(self, didChangeFramebufferSize: CGSize(width: size.width, height: size.height))
    }

    private func move(to state: RemoteConnectionState) {
        switch state {
        case .connecting where stage == .closing, .connected where stage == .closing:
            // Posted before `disconnect()`, or it came up as it was being
            // closed: after `disconnect()` only the closing states arrive.
            return
        case .disconnected:
            stage = .over
            link = nil
            capabilities = .updateStatistics
        case .connecting, .connected, .disconnecting:
            break
        }
        delegate?.backend(self, didChangeState: state)
    }

    /// Asks the owner, and passes the answer to the link as buffers that can
    /// be wiped. Only the first answer counts: the link has closed the ticket
    /// when a second one arrives, and wipes it. With nobody to ask there is
    /// no answer.
    private func ask(_ request: RemoteCredentialRequest, ticket: Int) {
        guard let delegate else {
            link?.post { $0.credentialArrived(nil, ticket: ticket) }
            return
        }
        delegate.backend(self, didRequest: request) { [weak link] credential in
            // The connection may be over by now; the owner can keep this
            // closure for as long as it likes.
            guard let link else { return }
            let bytes = credential.map { CredentialBytes($0) }
            link.post { $0.credentialArrived(bytes, ticket: ticket) }
        }
    }
}

extension PlusRFBBackend {
    /// For tests, and later for a tunnel: any byte stream in place of the
    /// socket. The configuration's host and port are then only what messages
    /// name.
    package convenience init(configuration: PlusRFBConfiguration, options: RFBOptions,
                             makeStream: @escaping @Sendable () -> any RemoteByteStream) {
        self.init(configuration: configuration, options: options) { () throws(RFBFailure) in makeStream() }
    }
}
