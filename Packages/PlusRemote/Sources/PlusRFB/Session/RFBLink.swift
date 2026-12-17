import Foundation
import RemoteCore

/// The link of one connection: an actor on a serial queue of its own, which
/// is also the queue the byte stream reports on.
///
/// It owns the stream. It reads, runs the handshake, finds the messages in
/// what the host sends, decides when to ask for more, and writes every byte
/// the client sends. It never decodes a pixel and never waits for the code
/// that does: between the two lies the `Inbox`, and when decoding falls
/// behind, the link stops asking the stream for bytes and TCP holds the host
/// back (docs/protocol/rfb.md, section 19, rows 24 and 25).
///
/// Work reaches it through `post`, which keeps the order in which it was
/// handed over, and never through a task: the order in which tasks start is
/// not promised.
///
/// It ends once. Whatever ends it, the first reason counts, and the final
/// state is reported when the stream has said that it is over.
actor RFBLink {
    /// Opens the stream, or says why there can be none.
    typealias StreamFactory = @Sendable () throws(RFBFailure) -> any RemoteByteStream

    private enum Phase {
        /// Not started.
        case idle
        /// The stream is being opened.
        case connecting
        case handshake
        /// ServerInit has arrived: updates come, input goes.
        case running
        /// The stream was told to stop and has not said that it has.
        case closing
        case closed
    }

    private enum Outcome {
        /// Without an error: the owner closed the connection, or the host
        /// did, between two messages.
        case ended
        case failed(RFBFailure)
    }

    nonisolated let queue = DispatchSerialQueue(label: "plusrfb.link", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let configuration: PlusRFBConfiguration
    private let options: RFBOptions
    private let limits: RFBLimits
    private let makeStream: StreamFactory
    private let delivery: Delivery
    private let inbox = Inbox()
    private let ledger = ChunkLedger()

    private var phase = Phase.idle
    private var outcome: Outcome?
    private var stream: (any RemoteByteStream)?

    // Reading.
    /// The stream has been asked for a piece and has not answered.
    private var isAwaitingBytes = false
    /// Reading stopped because too much waits for the decoder.
    private var isReadingStopped = false

    // The handshake.
    private var machine: HandshakeMachine
    /// The request for a credential that is open.
    private var openTicket: Int?
    private var lastTicket = 0
    /// What arrived while the owner is asked for a credential, or while the
    /// account login made from the answer is computed: the rest of the
    /// piece the challenge came in, and what came after it. The handshake
    /// reads it once the answer, or the login, is sent. A host has nothing
    /// to send then, so this is empty unless the host does not wait.
    private var unread: [ChunkSlice] = []
    /// What is left of the handshake's time, in nanoseconds, and since when
    /// it runs.
    private var handshakeTimeLeft: UInt64
    private var handshakeRunsSince: UInt64 = 0
    /// Names the timer that is armed. One that was called off finds another
    /// number here when it fires.
    private var handshakeTimer = 0

    // The session.
    private var framer: ServerMessageFramer?
    private var flow: FlowController
    private(set) var decoder: RFBDecoder?
    /// The framebuffer's size as requests name it.
    private var size = RemotePixelSize(width: 0, height: 0)
    private var isWakeUpPending = false

    // Writing.
    /// Whole messages that wait for the send in flight to be taken.
    private var waiting = Data()
    /// Bytes given to the stream and not yet reported as sent.
    private var inFlight = 0
    /// Where in `waiting` its last message begins, when that message only
    /// moves the pointer: the next move takes its place.
    private var lastMove: Int?
    /// The buttons of the last PointerEvent that was written.
    private var lastMask: UInt8 = 0

    init(configuration: PlusRFBConfiguration, options: RFBOptions, delivery: Delivery,
         makeStream: @escaping StreamFactory) {
        self.configuration = configuration
        self.options = options
        self.delivery = delivery
        self.makeStream = makeStream
        limits = options.limits
        machine = HandshakeMachine(options: options)
        flow = FlowController(limits: options.limits)
        handshakeTimeLeft = UInt64(max(0, options.limits.handshakeSeconds)) * 1_000_000_000
    }

    /// Hands work to the link from any thread, after all work handed over
    /// before. The link lives at least until the work is done.
    nonisolated func post(_ work: @escaping @Sendable (isolated RFBLink) -> Void) {
        queue.async { self.assumeIsolated { work($0) } }
    }

    // MARK: Beginning and ending

    func start() {
        guard phase == .idle else { return }
        do {
            let stream = try makeStream()
            self.stream = stream
            phase = .connecting
            stream.start(queue: queue) { [weak self] event in
                // Already on this actor's queue.
                self?.assumeIsolated { $0.streamReported(event) }
            }
        } catch {
            outcome = .failed(error)
            finish()
        }
    }

    /// The owner closes the connection. Nothing here waits: the final state
    /// follows when the stream has ended.
    func stop() {
        if outcome == nil { outcome = .ended }
        close()
    }

    /// Something broke. Only the first failure counts, and one that is found
    /// after the connection was over changes nothing.
    func fail(_ failure: RFBFailure) {
        if outcome == nil { outcome = .failed(failure) }
        close()
    }

    private func close() {
        switch phase {
        case .closing, .closed: return
        case .idle, .connecting, .handshake, .running: break
        }
        phase = .closing
        handshakeTimer += 1
        openTicket = nil
        unread = []
        waiting = Data()
        lastMove = nil
        // Behind everything that was framed: updates that are whole are
        // still shown, unless the owner has closed the connection, and then
        // the decoder lets go of everything it owns.
        push(.shutdown)
        stream?.cancel()
        if stream == nil { finish() }
    }

    /// The stream is over, or there never was one: the last event of the
    /// connection.
    private func finish() {
        guard phase != .closed else { return }
        phase = .closed
        stream = nil
        framer = nil
        switch outcome {
        case .failed(let failure):
            delivery.post(.state(.disconnected(failure.backendError(host: configuration.host, port: configuration.port))))
        case .ended, nil:
            delivery.post(.state(.disconnected(nil)))
        }
    }

    // MARK: The stream

    private func streamReported(_ event: RemoteByteStreamEvent) {
        switch event {
        case .ready:
            guard phase == .connecting else { return }
            phase = .handshake
            startHandshakeTimer()
            readOn()
        case .bytes(let data):
            isAwaitingBytes = false
            received(data)
            // What has just been read is held only by what still needs it,
            // so the marks are compared with that.
            readOn()
        case .sent(let count):
            inFlight = max(0, inFlight - count)
            write()
        case .ended(let end):
            if outcome == nil { outcome = meaning(of: end) }
            close()
            finish()
        }
    }

    /// What it says about the connection that the stream ended by itself.
    private func meaning(of end: RemoteByteStreamEnd) -> Outcome {
        switch (end, phase) {
        case (.cancelled, _):
            return .ended
        case (.refused, _):
            return .failed(.transport(.refused))
        case (.unreachable(let reason), _):
            return .failed(.transport(.unreachable(reason)))
        case (.failed(let reason), .handshake):
            // A refusal that was already on its way is the better answer.
            let found = machine.streamEnded()
            if case .closedDuringHandshake = found { return .failed(.transport(.failed(reason))) }
            return .failed(found)
        case (.failed(let reason), _):
            return .failed(.transport(.failed(reason)))
        case (.closedByPeer, .handshake):
            return .failed(machine.streamEnded())
        case (.closedByPeer, .running):
            return framer?.isBetweenMessages == true ? .ended : .failed(.closedMidMessage)
        case (.closedByPeer, _):
            // Closed before the stream was ever ready.
            return .failed(.closedDuringHandshake(.version))
        }
    }

    // MARK: Reading

    private func received(_ data: Data) {
        let chunk = Chunk(data, ledger: ledger)
        do {
            try take(chunk.whole)
        } catch {
            return fail(error)
        }
        write()
    }

    /// Gives bytes to whatever reads them in the phase the connection is
    /// in.
    private func take(_ bytes: ChunkSlice) throws(RFBFailure) {
        switch phase {
        case .handshake:
            if openTicket != nil || machine.isComputingLogin {
                // The answer to the host's question is not in yet, or the
                // login made from it has not been sent, and the handshake
                // reads nothing before it is.
                if !bytes.isEmpty { unread.append(bytes) }
            } else {
                try continueHandshake(bytes)
            }
        case .running:
            try frame(bytes)
        case .idle, .connecting, .closing, .closed:
            return
        }
    }

    /// Asks for the next piece, unless one is due already or too much waits
    /// for the decoder. This is the only place that asks.
    private func readOn() {
        guard !isAwaitingBytes else { return }
        var room = max(1, limits.receiveChunk)
        switch phase {
        case .handshake:
            // While the owner is asked more is always asked for, so that a
            // host that closes meanwhile is noticed and ends the wait
            // (rfb.md 3.12). A host that does not wait can have a piece's
            // worth kept unread and no more: all of it is framed at once
            // when the answer is in, and the bound of rfb.md 19, row 25,
            // counts on one piece at a time.
            room -= unread.reduce(0) { $0 + $1.count }
            guard room > 0 else { return }
        case .running:
            guard !isReadingStopped else { return }
            if ledger.retained >= limits.inboxHighWater || inbox.count >= limits.inboxItemHighWater {
                // What waits is with the decoder, or on its way to it: the
                // report it makes when it has taken everything comes after
                // this, and `bytesWereReleased` then goes on.
                isReadingStopped = true
                inbox.readerStopped()
                perform(flow.readerPaused(now: options.clock()))
                return write()
            }
        case .idle, .connecting, .closing, .closed:
            return
        }
        isAwaitingBytes = true
        stream?.receive(maximumLength: room)
    }

    /// The decoder has taken items, and bytes may have been let go.
    func bytesWereReleased() {
        guard phase == .running, isReadingStopped, ledger.retained < max(1, limits.inboxLowWater),
              inbox.count < max(1, limits.inboxItemLowWater) else { return }
        isReadingStopped = false
        readOn()
    }

    // MARK: The handshake

    private func continueHandshake(_ bytes: ChunkSlice) throws(RFBFailure) {
        for action in try machine.consume(bytes.bytes) {
            switch action {
            case .send(let message):
                append(message)
            case .askCredential(let form, let used):
                // The time a person takes is not the host's.
                stopHandshakeTimer()
                let rest = bytes.sub(used..<bytes.count)
                unread = rest.isEmpty ? [] : [rest]
                lastTicket += 1
                openTicket = lastTicket
                delivery.post(.credentialNeeded(RemoteCredentialRequest(form: form), ticket: lastTicket))
            case .finished(let serverInit, let used):
                try begin(serverInit, rest: bytes.sub(used..<bytes.count))
            case .computeLogin(let job):
                // Follows only an answer of the owner's.
                job.wipe()
                throw .internalError
            }
        }
    }

    /// The owner's answer, or nil when there is none. The buffers are wiped
    /// whether or not the answer was still wanted.
    func credentialArrived(_ credential: CredentialBytes?, ticket: Int) {
        guard phase == .handshake, openTicket == ticket else {
            credential?.wipe()
            return
        }
        openTicket = nil
        do throws(RFBFailure) {
            for action in try machine.credentialArrived(credential) {
                switch action {
                case .send(let message):
                    append(message)
                case .computeLogin(let job):
                    guard let reply = try computeLogin(job) else {
                        // The owner closed the connection meanwhile; its
                        // stop is on its way, and this one is the same.
                        return stop()
                    }
                    // Sent in a turn of its own, behind whatever the stream
                    // reported while the login was computed: a host that
                    // closed meanwhile never saw the login and has not
                    // refused it (rfb.md 3.12).
                    post { $0.loginComputed(reply) }
                    return
                case .askCredential, .finished:
                    throw .internalError
                }
            }
            try resumeHandshake()
        } catch {
            return fail(error)
        }
        write()
        readOn()
    }

    /// The account login, computed here on the link's queue. Whatever the
    /// stream reports meanwhile waits on the queue, and the owner's stop
    /// flag, read once for every 4 bits of each power, ends it within
    /// milliseconds. Nil when the owner closed the connection.
    private func computeLogin(_ job: AppleDHLogin.Job) throws(RFBFailure) -> AppleDHLogin.Reply? {
        let stop = delivery.stop
        return try AppleDHLogin.reply(job, random: options.random, shouldStop: { stop.isSet })
    }

    /// The computed login, sent unless the connection ended while it was
    /// computed. It holds nothing secret: the cipher text and our public
    /// value.
    private func loginComputed(_ reply: AppleDHLogin.Reply) {
        guard phase == .handshake, machine.isComputingLogin else { return }
        do throws(RFBFailure) {
            for action in try machine.loginComputed(reply) {
                guard case .send(let message) = action else { throw .internalError }
                append(message)
            }
            try resumeHandshake()
        } catch {
            return fail(error)
        }
        write()
        readOn()
    }

    /// The handshake goes on after the owner's answer, and after the login
    /// computed from it.
    private func resumeHandshake() throws(RFBFailure) {
        // Neither the time the owner took nor the time of the arithmetic is
        // the host's (rfb.md 19, row 34).
        startHandshakeTimer()
        // What arrived meanwhile, in order: the handshake may end inside it,
        // and then the rest belongs to the session.
        let kept = unread
        unread = []
        for bytes in kept { try take(bytes) }
    }

    private func startHandshakeTimer() {
        handshakeTimer += 1
        handshakeRunsSince = options.clock()
        let timer = handshakeTimer
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(clamping: handshakeTimeLeft))) { [weak self] in
            self?.assumeIsolated { $0.handshakeTimeIsUp(timer) }
        }
    }

    private func stopHandshakeTimer() {
        handshakeTimer += 1
        let now = options.clock()
        let ran = now > handshakeRunsSince ? now - handshakeRunsSince : 0
        handshakeTimeLeft = handshakeTimeLeft > ran ? handshakeTimeLeft - ran : 0
    }

    private func handshakeTimeIsUp(_ timer: Int) {
        guard timer == handshakeTimer, phase == .handshake else { return }
        fail(.handshakeTimeout(machine.awaiting))
    }

    /// ServerInit has arrived (rfb.md 3.11). `rest` is what came behind it
    /// in the same piece.
    private func begin(_ serverInit: ServerInit, rest: ChunkSlice) throws(RFBFailure) {
        stopHandshakeTimer()
        let preset = configuration.quality.preset
        let format = RFBPixelFormat(options.pixelFormat ?? preset.pixelFormat)
        let encodings = options.encodings ?? preset.encodings
        guard let encodingList = ClientMessage.setEncodings(encodings) else { throw .internalError }
        size = RemotePixelSize(width: serverInit.width, height: serverInit.height)
        framer = ServerMessageFramer(format: format, size: size, listed: ListedExtensions(encodings: encodings),
                                     limits: limits, ledger: ledger)
        decoder = RFBDecoder(format: format, limits: limits, clock: options.clock, inbox: inbox, ledger: ledger,
                             delivery: delivery, link: self)
        phase = .running

        // One write with nothing between: the format is set before the first
        // request, so no update ever comes in the host's own.
        append(ClientMessage.setPixelFormat(format))
        append(encodingList)
        perform(flow.started(area: requestedArea, now: options.clock()))
        // The decoder makes the first surface and tells the frame sink; the
        // owner hears of the size here, and can accept input from the moment
        // it hears that the connection is up.
        push(.resize(size, .initial))
        delivery.post(.framebufferSize(size))
        delivery.post(.established([.clipboardSend, .clipboardReceive, .updateStatistics],
                                   isAppleHost: serverInit.isAppleHost))
        delivery.post(.state(.connected))
        try frame(rest)
    }

    // MARK: The host's messages

    private func frame(_ bytes: ChunkSlice) throws(RFBFailure) {
        // The framer is taken out of its property while it works. `route`
        // runs meanwhile, and code it can reach sets that property. Swift
        // ends the process when a property is set while a call is changing
        // it, and an optimised build was seen to claim the property for such
        // code although the code never ran.
        guard var working = framer else { return }
        framer = nil
        defer { framer = working }
        try working.consume(bytes) { (item: FramedItem) throws(RFBFailure) in route(item) }
    }

    /// Hands an item to the decoder and asks for what the moment asks for.
    /// Called while the framer works, when `framer` is nil.
    private func route(_ item: FramedItem) {
        push(item)
        switch item {
        case .updateBegin:
            // The next request goes out at the header, before a rectangle
            // has been read (rfb.md 13.3).
            perform(flow.updateHeaderArrived(now: options.clock()))
        case .rectBegin(let header, _):
            // While the picture a request for everything asked for has not
            // come, every pixel rectangle counts towards it (rfb.md 13.3).
            perform(flow.rectangleArrived(area: header.width * header.height, now: options.clock()))
        case .updateEnd:
            perform(flow.updateEnded(now: options.clock()))
        case .resize(let new, .desktopSize):
            size = new
            perform(flow.resized(extended: false, area: requestedArea, now: options.clock()))
        default:
            break
        }
    }

    /// The pixels a request names: the framebuffer as it is now, or the part
    /// of it a test asks for.
    private var requestedArea: Int {
        guard let region = options.requestRegion else { return size.width * size.height }
        let width = min(region.x + region.width, size.width) - max(region.x, 0)
        let height = min(region.y + region.height, size.height) - max(region.y, 0)
        return max(0, width) * max(0, height)
    }

    private func push(_ item: FramedItem) {
        guard let decoder else { return }
        if inbox.push(item) { decoder.scheduleDrain() }
    }

    /// The frame sink's end call for one update has returned.
    func updateWasShown() {
        guard phase == .running else { return }
        perform(flow.updateFinished(now: options.clock()))
        write()
    }

    private func perform(_ actions: [FlowController.Action]) {
        for action in actions {
            switch action {
            case .request(let incremental):
                // Exactly the framebuffer as it is now, or the area a test
                // asks for.
                let area = options.requestRegion ?? PixelRect(x: 0, y: 0, width: size.width, height: size.height)
                append(ClientMessage.framebufferUpdateRequest(
                    incremental: incremental, x: UInt16(clamping: area.x), y: UInt16(clamping: area.y),
                    width: UInt16(clamping: area.width), height: UInt16(clamping: area.height)))
            case .wake(let nanoseconds):
                wake(after: nanoseconds)
            case .enableContinuous, .disableContinuous:
                // Only a fence and the announcement lead here, and the
                // framer lets neither through: the client does not list
                // them.
                fail(.internalError)
            }
        }
    }

    /// One wake-up at a time: the flow controller asks again if it finds
    /// that it was woken too early.
    private func wake(after nanoseconds: UInt64) {
        guard !isWakeUpPending else { return }
        isWakeUpPending = true
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(clamping: nanoseconds))) { [weak self] in
            self?.assumeIsolated { $0.wokeUp() }
        }
    }

    private func wokeUp() {
        isWakeUpPending = false
        guard phase == .running else { return }
        perform(flow.timerFired(now: options.clock()))
        write()
    }

    // MARK: Writing

    /// The owner's input or clipboard text, as whole messages. Dropped
    /// unless the session is up.
    ///
    /// On a link that cannot keep up, positions nobody will see any more are
    /// not worth sending: while a move still waits here as the last message,
    /// the next move takes its place (rfb.md 5.7). A move is a PointerEvent
    /// with the buttons of the one before it. A press, a release, a wheel
    /// step and a key always go out, each in its place.
    func send(_ messages: [UInt8]) {
        guard phase == .running, !messages.isEmpty else { return }
        if messages.count == RFBNumbers.MessageLength.pointerEvent,
           messages[0] == RFBNumbers.ClientMessageType.pointerEvent {
            let isMove = messages[1] == lastMask
            lastMask = messages[1]
            if isMove, let start = lastMove {
                waiting.replaceSubrange(start..<start + messages.count, with: messages)
            } else {
                let start = waiting.count
                append(messages)
                lastMove = isMove ? start : nil
            }
        } else {
            // The wheel's events leave the buttons as they were.
            append(messages)
        }
        write()
    }

    /// Adds whole messages behind everything that waits. They leave with
    /// the next `write`.
    private func append(_ messages: [UInt8]) {
        waiting.append(contentsOf: messages)
        lastMove = nil
    }

    /// Gives the stream everything that waits, in one piece, unless an
    /// earlier piece is still on its way: so a burst becomes one write, and
    /// a message is never cut by another.
    private func write() {
        switch phase {
        case .handshake, .running: break
        case .idle, .connecting, .closing, .closed: return
        }
        // rfb.md 19, row 29: a host that never reads must not make this
        // grow without end.
        guard inFlight + waiting.count <= limits.outputPendingBytes else { return fail(.notReading) }
        guard inFlight == 0, !waiting.isEmpty else { return }
        let bytes = waiting
        waiting = Data()
        lastMove = nil
        inFlight = bytes.count
        stream?.send(bytes)
    }
}

// MARK: What a test reads

extension RFBLink {
    /// Received bytes that something still refers to: now, and the most
    /// there ever were.
    nonisolated var bytesHeld: (now: Int, most: Int) { (ledger.retained, ledger.peak) }
    /// The most items that ever waited for the decoder.
    nonisolated var mostItemsWaiting: Int { inbox.peak }
    /// The one unit the framer puts together, if any: counted beside the
    /// bytes above.
    var bytesAssembling: Int { framer?.assemblingBytes ?? 0 }
    var hasStoppedReading: Bool { isReadingStopped }
    /// Bytes that wait for the stream to take the ones before them.
    var bytesWaitingToLeave: Int { waiting.count }
}
