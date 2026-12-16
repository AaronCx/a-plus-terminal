/// Decides when the client asks the server for more: events in, actions out,
/// with no clock and no socket of its own (docs/protocol/rfb.md, sections
/// 12.4 and 13.3).
///
/// The rule the client was asked to have: the next incremental request as
/// soon as an update's header arrives, before any rectangle is read, and one
/// request more at the start, so that by our own count never more than two
/// are outstanding. A server sends an update only in answer to a request,
/// and this way it always holds one that was made after its latest update
/// began: the link is never idle.
///
/// Two brakes are added (rfb.md 13.3; 19, row 32). A request is held back
/// while two updates are received and not yet on screen, and goes out when
/// the earlier one has been shown: asking for more while the decoder is
/// behind only fills memory. And requests go out at most 120 times a second,
/// which matters only for a server that answers every request at once.
///
/// It cannot stall. In request mode every update header leads to a request,
/// at once or owed. An owed request means either that two updates are in the
/// pipeline, and then the earlier one's `updateFinished` asks again, or that
/// a wake-up was asked for, and then `timerFired` does.
///
/// A change of size makes the next request one for everything (rfb.md 8.2).
/// That request goes out under the same three limits as every other: a host
/// that changes the size a thousand times gets one request for everything,
/// not a thousand.
///
/// The second half is continuous updates (rfb.md 12.4): once a server has
/// shown both a fence and its announcement, the client turns them on and
/// stops asking; it turns them off again, for good, when the server is seen
/// to run ahead of the screen (row 26). That half is reached only through
/// `serverFenceSeen` and `endOfContinuousUpdates`, and nothing calls those
/// until the client lists Fence and ContinuousUpdates and reads their two
/// messages. Until then a connection never leaves request mode.
///
/// Every number comes from `RFBLimits` (rows 26 and 32), so a test can lower
/// one.
struct FlowController {
    enum Mode: Sendable, Equatable {
        case requests
        case continuous
    }

    enum Action: Sendable, Equatable {
        /// A FramebufferUpdateRequest for the whole framebuffer as it is
        /// now.
        case request(incremental: Bool)
        /// EnableContinuousUpdates with flag 1, for the whole framebuffer.
        case enableContinuous
        /// EnableContinuousUpdates with flag 0.
        case disableContinuous
        /// Call `timerFired` after this long.
        case wake(afterNanoseconds: UInt64)
    }

    private(set) var mode = Mode.requests
    /// Requests sent and not yet matched by an update header. Our count, an
    /// upper estimate: one update may answer several requests (rfb.md 13.2).
    private(set) var outstanding = 0
    /// Updates whose header has arrived and whose end call has not
    /// returned.
    private(set) var inPipeline = 0
    /// A request is wanted and was held back.
    private(set) var owed = false
    /// The size changed since the last request was sent: the next one asks
    /// for everything (rfb.md 8.2, step 5).
    private(set) var fullRequestOwed = false

    private var lastRequestAt: UInt64 = 0
    private var fenceSeen = false
    private var continuousAnnounced = false
    /// The server ran ahead once: requests for the rest of the connection.
    private var continuousAbandoned = false

    private let maxOutstanding: Int
    private let maxInPipeline: Int
    private let maxInPipelineContinuous: Int
    private let maxInPipelineWhenPaused: Int
    /// The least time between two requests, in nanoseconds.
    let minInterval: UInt64

    init(limits: RFBLimits = .standard) {
        maxOutstanding = max(1, limits.requestsOutstanding)
        maxInPipeline = max(1, limits.updatesInPipeline)
        maxInPipelineContinuous = max(1, limits.continuousUpdatesAhead)
        maxInPipelineWhenPaused = max(1, limits.continuousUpdatesAheadWhenPaused)
        // 120 a second is 8,333,333 nanoseconds apart. No ceiling when the
        // limit is not a positive number.
        minInterval = limits.requestsPerSecond > 0 ? 1_000_000_000 / UInt64(limits.requestsPerSecond) : 0
    }

    // MARK: Requests

    /// After SetEncodings: everything, and one request more, so that a
    /// server which answers the first without pixels has one left to answer
    /// (rfb.md 3.11).
    mutating func started(now: UInt64) -> [Action] {
        lastRequestAt = now
        outstanding = 1
        var actions: [Action] = [.request(incremental: false)]
        if maxOutstanding >= 2 {
            outstanding = 2
            actions.append(.request(incremental: true))
        }
        return actions
    }

    /// The four bytes of an update's header have arrived.
    mutating func updateHeaderArrived(now: UInt64) -> [Action] {
        // An update answers at least one request.
        outstanding = max(0, outstanding - 1)
        inPipeline += 1
        if mode == .continuous, inPipeline >= maxInPipelineContinuous { return abandonContinuous(now) }
        return want(now)
    }

    /// The decoder's end call for one update has returned.
    mutating func updateFinished(now: UInt64) -> [Action] {
        inPipeline = max(0, inPipeline - 1)
        return owed ? want(now) : []
    }

    /// The wake-up that `.wake` asked for.
    mutating func timerFired(now: UInt64) -> [Action] {
        owed ? want(now) : []
    }

    private mutating func want(_ now: UInt64) -> [Action] {
        guard mode == .requests, outstanding < maxOutstanding else {
            owed = false
            return []
        }
        if inPipeline >= maxInPipeline {
            // `updateFinished` asks again.
            owed = true
            return []
        }
        let earliest = lastRequestAt &+ minInterval
        if now < earliest {
            owed = true
            return [.wake(afterNanoseconds: earliest - now)]
        }
        owed = false
        outstanding += 1
        lastRequestAt = now
        let incremental = !fullRequestOwed
        fullRequestOwed = false
        return [.request(incremental: incremental)]
    }

    /// The framebuffer changed size. `extended`: learned from an
    /// ExtendedDesktopSize, which must never be answered with a full
    /// request (rfb.md 13.2, item 4). After a plain DesktopSize everything
    /// is asked for again (rfb.md 8.2): the next request is not
    /// incremental, and it leaves when the limits of row 32 let it, at once
    /// or owed like any other. Until it has left, a further change asks for
    /// nothing more. When two requests are outstanding by our count it
    /// waits for the next header: the host that changed the size holds a
    /// request already, and both specifications have it send everything in
    /// answer to whatever request comes next.
    mutating func resized(extended: Bool, now: UInt64) -> [Action] {
        switch mode {
        case .continuous:
            // The area of continuous updates is the new size. Unreachable
            // until the client lists ContinuousUpdates (see above); the
            // pull request that lists it puts this under a limit too.
            return extended ? [.enableContinuous] : [.enableContinuous, .request(incremental: false)]
        case .requests:
            guard !extended else { return [] }
            fullRequestOwed = true
            return want(now)
        }
    }

    // MARK: Continuous updates

    /// A ServerFence arrived: the server understands fences (rfb.md 12.3).
    mutating func serverFenceSeen() -> [Action] {
        fenceSeen = true
        return enableIfConfirmed()
    }

    /// Message 150. The first one of a connection is the announcement that
    /// the server supports continuous updates; a later one means they have
    /// stopped.
    mutating func endOfContinuousUpdates(now: UInt64) -> [Action] {
        if !continuousAnnounced {
            continuousAnnounced = true
            return enableIfConfirmed()
        }
        guard mode == .continuous else { return [] }
        // The server has stopped: ask at once or the picture stops.
        mode = .requests
        outstanding = 0
        return want(now)
    }

    /// The link stopped reading: what waits has reached its mark (rfb.md
    /// 19, rows 24 and 25). By itself that is ordinary backpressure, and one
    /// large update can cause it.
    mutating func readerPaused(now: UInt64) -> [Action] {
        mode == .continuous && inPipeline >= maxInPipelineWhenPaused ? abandonContinuous(now) : []
    }

    private mutating func enableIfConfirmed() -> [Action] {
        guard mode == .requests, fenceSeen, continuousAnnounced, !continuousAbandoned else { return [] }
        mode = .continuous
        owed = false
        return [.enableContinuous]
    }

    /// The server is running ahead of the screen. Turn continuous updates
    /// off and go on by requests at once: the requests travel behind the
    /// message that turns them off, so the server reads them in request
    /// mode. Nothing here waits for the server's EndOfContinuousUpdates.
    private mutating func abandonContinuous(_ now: UInt64) -> [Action] {
        continuousAbandoned = true
        mode = .requests
        outstanding = 0
        // Owed while two updates are in the pipeline.
        return [.disableContinuous] + want(now)
    }
}
