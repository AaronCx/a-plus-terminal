#if MESHYY
import CoreGraphics
import Foundation
import Observation

/// The cover owns a single attempt. Unlike a saved Monitor, a new attempt
/// always requires a new line from the person at the phone.
@MainActor
protocol PCViewing: AnyObject {
    func cancel()
}

extension PCInvitationViewer: PCViewing {}

@MainActor
@Observable
final class PCViewerModel: CustomReflectable {
    enum Phase: Equatable {
        case entry, invalid, connecting, approval, receiving, viewing
        case wrongCertificate, timedOut, unavailable, incompatible, interrupted
    }

    typealias Receive = @MainActor @Sendable (PCInvitationViewer.Event) -> Void
    typealias Connect = @MainActor (inout [UInt8], Bool, @escaping Receive) -> (any PCViewing)?

    private let connect: Connect
    @ObservationIgnored private var client: (any PCViewing)?
    @ObservationIgnored private var bytes: [UInt8] = []
    private(set) var count = 0
    private(set) var phase = Phase.entry
    private(set) var image: CGImage?
    var reducedColour = false

    nonisolated var customMirror: Mirror { Mirror(self, children: [:]) }

    init(connect: @escaping Connect = { line, reduced, receive in
        PCInvitationViewer(consuming: &line, reducedColour: reduced, receive: receive)
    }) {
        self.connect = connect
        bytes.reserveCapacity(124)
    }

    var editing: Bool { phase == .entry || phase == .invalid }

    /// No binding to a String. Only a count changes in the view hierarchy.
    /// Reject the entire edit on malformed or oversized input so the user
    /// can never unknowingly submit a truncated line.
    func insert(_ text: String) {
        guard editing, !text.isEmpty else { return }
        let ascii = text.utf8.prefix(125)
        guard ascii.count <= 124 - count, ascii.allSatisfy({ (32...126).contains($0) }) else {
            clear()
            phase = .invalid
            return
        }
        phase = .entry
        bytes.append(contentsOf: ascii)
        count = bytes.count
    }

    func backspace() {
        guard editing, !bytes.isEmpty else { return }
        bytes[bytes.count - 1] = 0
        bytes.removeLast()
        count = bytes.count
    }

    func clear() {
        Self.wipe(&bytes)
        count = 0
    }

    func requestAccess() {
        guard editing, !bytes.isEmpty else { return }
        phase = .connecting
        defer { clear() }
        client = connect(&bytes, reducedColour) { [weak self] event in
            self?.receive(event)
        }
        if client == nil { phase = .invalid }
    }

    private func receive(_ event: PCInvitationViewer.Event) {
        guard client != nil else { return }
        switch event {
        case .waitingForApproval:
            phase = .approval
        case .receiving:
            phase = .receiving
        case .frame(let frame):
            image = frame
            phase = .viewing
        case .ended(let reason):
            stop()
            switch reason {
            case .wrongCertificate: phase = .wrongCertificate
            case .timedOut: phase = .timedOut
            case .unavailable: phase = .unavailable
            case .incompatible: phase = .incompatible
            }
        }
    }

    /// Dismissal, scene interruption and capture all close the same gate.
    /// Invalidate callbacks first, including ones queued by a prior frame.
    func stop() {
        let active = client
        client = nil
        clear()
        image = nil
        phase = .interrupted
        active?.cancel()
    }

    nonisolated private static func wipe(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { buffer in
            if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
        }
        bytes.removeAll()
    }

    deinit { Self.wipe(&bytes) }
}
#endif
