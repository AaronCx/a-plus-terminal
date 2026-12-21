import CoreGraphics
import Foundation

extension PlusRFBBackend {
    /// One invitation authorizes one view-only attempt. No input, clipboard,
    /// password, retry or transport selection exists on this interface.
    @MainActor
    public final class InvitedViewer {
        /// These are local categories. No underlying error or host text leaves
        /// the client. A close while waiting does not imply a specific reason.
        public enum Failure: Error, Sendable, Equatable {
            case wrongCertificate, timedOut, unavailable, incompatible
        }

        /// Ordered on the main actor. Every frame is a complete immutable
        /// picture. An explicit cancel suppresses all further events.
        public enum Event: Sendable {
            case waitingForApproval
            case receiving
            case frame(CGImage)
            case ended(Failure)
        }

        private let task: Task<Void, Never>

        /// Starts immediately. Consumes the single line even on rejection.
        /// A malformed invitation returns nil and opens no connection.
        /// Only local test builds accept the synthetic loopback endpoint.
        public convenience init?(
            consuming line: inout [UInt8], reducedColour: Bool = false,
            receive: @escaping @MainActor @Sendable (Event) -> Void
        ) {
            #if DEBUG && (os(macOS) || targetEnvironment(simulator))
            let allowLoopback = true
            #else
            let allowLoopback = false
            #endif
            guard let invite = PCInvitation(consuming: &line, allowLoopback: allowLoopback),
                  let channel = PCTLSChannel(invite) else { return nil }
            self.init(invite: invite, channel: channel, reducedColour: reducedColour, receive: receive)
        }

        init(invite: PCInvitation, channel: any PCChannel, reducedColour: Bool = false,
             limits: PCSession.Deadlines = .init(),
             receive: @escaping @MainActor @Sendable (Event) -> Void) {
            let session = PCSession(invite: invite, channel: channel, reducedColour: reducedColour,
                                    limits: limits, receive: receive)
            task = Task { await session.run() }
        }

        /// Ends the connection, including during setup or while awaiting approval.
        public func cancel() { task.cancel() }

        deinit { task.cancel() }
    }
}

/// The sole reader and writer. The initial claim, the approval greeting and
/// every subsequent byte use the same pinned channel (rfb.md 21).
actor PCSession {
    typealias Event = PlusRFBBackend.InvitedViewer.Event
    typealias Failure = PlusRFBBackend.InvitedViewer.Failure

    struct Deadlines: Sendable {
        var connect: Duration = .seconds(15)
        var approval: Duration = .seconds(120)
        var response: Duration = .seconds(30)
    }

    private var invitation: PCInvitation?
    private let channel: any PCChannel
    private let format: RFBPixelFormat
    private let limits: Deadlines
    private let receive: @MainActor @Sendable (Event) -> Void
    private var picture: PCPicture?

    init(invite: PCInvitation, channel: any PCChannel, reducedColour: Bool, limits: Deadlines,
         receive: @escaping @MainActor @Sendable (Event) -> Void) {
        invitation = invite
        self.channel = channel
        format = reducedColour ? .bits16 : .bits32
        self.limits = limits
        self.receive = receive
    }

    func run() async {
        await withTaskCancellationHandler {
            do {
                try await bounded(limits.connect) { try await self.claim() }
                try await bounded(limits.approval) {
                    await self.emit(.waitingForApproval)
                    try await self.greeting()
                }
                await emit(.receiving)
                let first = try await bounded(limits.response) { try await self.firstPicture() }
                await emit(.frame(first))

                while true {
                    // One outstanding request. Bound even an instant heartbeat
                    // or an unchanging stream of very small updates.
                    try await Task.sleep(for: .milliseconds(100))
                    let frame = try await bounded(limits.response) { try await self.update(incremental: true) }
                    if let frame { await emit(.frame(frame)) }
                }
            } catch {
                invitation?.discard()
                invitation = nil
                picture = nil
                channel.cancel()
                await emit(.ended(error as? Failure ?? .incompatible))
            }
        } onCancel: {
            self.channel.cancel()
        }
    }

    private func emit(_ event: Event) async {
        await MainActor.run {
            if !Task.isCancelled { receive(event) }
        }
    }

    /// A single deadline covers the entire operation, including fragmented
    /// reads. Closing the channel releases an outstanding framework read.
    private func bounded<T: Sendable>(
        _ duration: Duration, _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await Task.sleep(for: duration)
                throw Failure.timedOut
            }
            defer { group.cancelAll() }
            do {
                guard let value = try await group.next() else { throw Failure.unavailable }
                return value
            } catch {
                channel.cancel()
                throw error
            }
        }
    }

    private func claim() async throws {
        try await channel.open()
        try Task.checkCancellation()
        guard var message = invitation?.takeClaim() else { throw Failure.unavailable }
        invitation = nil
        defer { message.resetBytes(in: 0..<message.count) }
        try await channel.write(message)
    }

    private static let banner = Data("RFB 003.008\n".utf8)

    private func greeting() async throws {
        guard try await read(Self.banner.count) == Self.banner else { throw Failure.incompatible }
    }

    private func firstPicture() async throws -> CGImage {
        // Sections 3.2, 3.4, 3.6 and 3.8–3.10. No other offers are accepted.
        try await channel.write(Self.banner)
        let only = RFBNumbers.SecurityType.none
        guard try await read(2) == Data([1, only]) else { throw Failure.incompatible }
        try await channel.write(Data([only]))
        var status = ByteCursor(try await read(4))
        guard try status.u32() == RFBNumbers.SecurityResult.accepted else { throw Failure.incompatible }
        try await channel.write(Data([RFBNumbers.Init.sharedFlag]))

        var header = ByteCursor(try await read(RFBNumbers.Init.serverInitFixedLength))
        let width = try header.u16()
        let height = try header.u16()
        let initial = try RFBPixelFormat(reading: &header)
        let nameLength = Int(try header.u32())
        guard initial == .bits32, nameLength <= 4096,
              let raw = ClientMessage.setEncodings([RFBNumbers.Encoding.raw]) else {
            throw Failure.incompatible
        }
        _ = try await read(nameLength)
        picture = try PCPicture(width: width, height: height, format: format)
        try await channel.write(Data(ClientMessage.setPixelFormat(format) + raw))
        while true {
            if let complete = try await update(incremental: false) { return complete }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func update(incremental: Bool) async throws -> CGImage? {
        guard let picture else { throw Failure.incompatible }
        try await channel.write(picture.request(incremental: incremental))
        var header = ByteCursor(try await read(RFBNumbers.MessageLength.framebufferUpdateHeader))
        guard try header.u8() == RFBNumbers.ServerMessageType.framebufferUpdate else {
            throw Failure.incompatible
        }
        try header.skip(1)
        switch try header.u16() {
        case 0: return nil
        case 1: break
        default: throw Failure.incompatible
        }

        let rect = try picture.rectangle(try await read(12), requireFull: !incremental)
        var decoder = RawDecoder(width: rect.width, height: rect.height, scratch: picture.scratch)
        var remaining = rect.width * rect.height * format.bytesPerPixel
        while remaining > 0 {
            let part = try await chunk(upTo: min(remaining, RFBLimits.standard.receiveChunk))
            try picture.store(part, in: rect, using: &decoder)
            remaining -= part.count
        }
        try decoder.finish()
        try Task.checkCancellation()
        return try picture.image()
    }

    private func chunk(upTo maximum: Int) async throws -> Data {
        try Task.checkCancellation()
        let bytes = try await channel.read(upTo: maximum)
        guard !bytes.isEmpty, bytes.count <= maximum else { throw Failure.unavailable }
        return bytes
    }

    /// Only small, bounded fields. Pixel bodies go to RawDecoder in slices.
    private func read(_ count: Int) async throws -> Data {
        var value = Data()
        while value.count < count {
            value.append(try await chunk(upTo: count - value.count))
        }
        return value
    }
}
