import XCTest
@testable import PlusRFB

/// When the client asks for more (docs/protocol/rfb.md, sections 12.4 and
/// 13.3; section 19, rows 26 and 32), with a clock the test moves.
final class FlowControllerTests: XCTestCase {
    private typealias Action = FlowController.Action
    private let millisecond: UInt64 = 1_000_000
    /// 120 requests a second: 8,333,333 nanoseconds between two.
    private let interval: UInt64 = 8_333_333

    private func limits(_ change: (inout RFBLimits) -> Void) -> RFBLimits {
        var limits = RFBLimits.standard
        change(&limits)
        return limits
    }

    // MARK: Requests

    func testTwoOutstandingAtTheStart() {
        var flow = FlowController()
        XCTAssertEqual(flow.mode, .requests)
        XCTAssertEqual(flow.outstanding, 0)
        // Everything, and one request more (rfb.md 3.11).
        XCTAssertEqual(flow.started(now: 0), [.request(incremental: false), .request(incremental: true)])
        XCTAssertEqual(flow.outstanding, 2)
        XCTAssertEqual(flow.inPipeline, 0)
        XCTAssertFalse(flow.owed)
        // The interval is the one of row 32.
        XCTAssertEqual(flow.minInterval, interval)
        XCTAssertEqual(1_000_000_000 / flow.minInterval, 120)
    }

    func testOneRequestForEveryHeader() {
        var flow = FlowController()
        _ = flow.started(now: 0)
        var now: UInt64 = 0
        // A phone that keeps up: each update is shown before the next
        // header arrives, 20 ms apart. Every header sends one request, at
        // once, and never more than two are outstanding.
        for _ in 0..<50 {
            now += 20 * millisecond
            XCTAssertEqual(flow.updateHeaderArrived(now: now), [.request(incremental: true)])
            XCTAssertEqual(flow.outstanding, 2)
            XCTAssertEqual(flow.inPipeline, 1)
            now += 5 * millisecond
            XCTAssertEqual(flow.updateFinished(now: now), [])
            XCTAssertEqual(flow.inPipeline, 0)
        }
        // Nothing is ever asked for without a header.
        XCTAssertEqual(flow.timerFired(now: now + 100 * millisecond), [])
        XCTAssertEqual(flow.updateFinished(now: now + 100 * millisecond), [])
    }

    func testNoRequestWhileTwoUpdatesAreInThePipeline() {
        var flow = FlowController()
        _ = flow.started(now: 0)
        // The decoder is behind: a second header arrives before the first
        // update has been shown.
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(flow.updateHeaderArrived(now: 40 * millisecond), [])
        XCTAssertEqual(flow.inPipeline, 2)
        XCTAssertEqual(flow.outstanding, 1)
        XCTAssertTrue(flow.owed)
        // No timer was asked for: the end of the earlier update is what
        // sends the owed request.
        XCTAssertEqual(flow.timerFired(now: 45 * millisecond), [])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.updateFinished(now: 50 * millisecond), [.request(incremental: true)])
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.outstanding, 2)
        XCTAssertEqual(flow.inPipeline, 1)
        // The later update's end owes nothing.
        XCTAssertEqual(flow.updateFinished(now: 60 * millisecond), [])
        XCTAssertEqual(flow.inPipeline, 0)
    }

    func testAtMostTwoOutstandingByOurCount() {
        var flow = FlowController()
        _ = flow.started(now: 0)
        // A header answers at least one request, so after it at most one is
        // outstanding and the header's own request always fits.
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(flow.outstanding, 2)
        _ = flow.updateFinished(now: 25 * millisecond)
        // A resize adds no request beyond the limit: the full request waits
        // for the next header (rfb.md 8.2, step 5; 19, row 32).
        XCTAssertEqual(flow.resized(extended: false, now: 30 * millisecond), [])
        XCTAssertEqual(flow.outstanding, 2)
        XCTAssertTrue(flow.fullRequestOwed)
        // More headers than requests (one update may answer several): the
        // count never goes below zero.
        for step in 1...5 {
            _ = flow.updateHeaderArrived(now: (40 + UInt64(step) * 20) * millisecond)
            _ = flow.updateFinished(now: (45 + UInt64(step) * 20) * millisecond)
            XCTAssertGreaterThanOrEqual(flow.outstanding, 0)
            XCTAssertLessThanOrEqual(flow.outstanding, 2)
        }
    }

    func testAtMost120RequestsASecond() {
        var flow = FlowController()
        _ = flow.started(now: 0)
        // A server that answers every request at once: the header is here
        // 1 ms after the request that it answers.
        XCTAssertEqual(flow.updateHeaderArrived(now: 1 * millisecond), [.wake(afterNanoseconds: interval - 1 * millisecond)])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.outstanding, 1)
        _ = flow.updateFinished(now: 2 * millisecond)
        // A timer that fires early is told how long is left.
        XCTAssertEqual(flow.timerFired(now: 5 * millisecond), [.wake(afterNanoseconds: interval - 5 * millisecond)])
        // One nanosecond before the interval is over, and then at it.
        XCTAssertEqual(flow.timerFired(now: interval - 1), [.wake(afterNanoseconds: 1)])
        XCTAssertEqual(flow.timerFired(now: interval), [.request(incremental: true)])
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.outstanding, 2)
        // A second firing sends nothing.
        XCTAssertEqual(flow.timerFired(now: interval + 1), [])

        // Over one second of such a server no more than 120 requests go
        // out, start included.
        var spin = FlowController()
        var sent = spin.started(now: 0).count
        var now: UInt64 = 0
        var wake: UInt64?
        while now < 1_000_000_000 {
            now += 100_000
            var actions: [Action] = []
            if let due = wake, now >= due {
                wake = nil
                actions += spin.timerFired(now: now)
            }
            if spin.outstanding > 0 {
                // Answered at once, and shown at once.
                actions += spin.updateHeaderArrived(now: now)
                actions += spin.updateFinished(now: now)
            }
            for action in actions {
                switch action {
                case .request: sent += 1
                case .wake(let after): wake = now + after
                case .enableContinuous, .disableContinuous: XCTFail("\(action)")
                }
            }
        }
        XCTAssertLessThanOrEqual(sent, 122)
        XCTAssertGreaterThan(sent, 100)
    }

    func testAFullRequestAfterDesktopSizeAndNoneAfterExtendedDesktopSize() {
        var flow = FlowController()
        _ = flow.started(now: 0)
        _ = flow.updateHeaderArrived(now: 20 * millisecond)
        XCTAssertEqual(flow.outstanding, 2)
        // A plain DesktopSize changed the size: the next request asks for
        // everything again (rfb.md 8.2). Two are outstanding, so it is the
        // next header's.
        XCTAssertEqual(flow.resized(extended: false, now: 21 * millisecond), [])
        XCTAssertTrue(flow.fullRequestOwed)
        _ = flow.updateFinished(now: 25 * millisecond)
        XCTAssertEqual(flow.updateHeaderArrived(now: 40 * millisecond), [.request(incremental: false)])
        XCTAssertFalse(flow.fullRequestOwed)
        _ = flow.updateFinished(now: 45 * millisecond)
        XCTAssertEqual(flow.updateHeaderArrived(now: 60 * millisecond), [.request(incremental: true)])
        // Held back by the other two limits, it is the one that is owed.
        _ = flow.updateHeaderArrived(now: 61 * millisecond)
        XCTAssertEqual(flow.resized(extended: false, now: 62 * millisecond), [])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.updateFinished(now: 63 * millisecond), [.wake(afterNanoseconds: interval - 3 * millisecond)])
        XCTAssertEqual(flow.timerFired(now: 60 * millisecond + interval), [.request(incremental: false)])
        // With room under the count it leaves at once.
        var spare = FlowController(limits: limits { $0.requestsOutstanding = 3 })
        _ = spare.started(now: 0)
        XCTAssertEqual(spare.updateHeaderArrived(now: 20 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(spare.resized(extended: false, now: 30 * millisecond), [.request(incremental: false)])
        XCTAssertFalse(spare.fullRequestOwed)
        // An ExtendedDesktopSize is never answered with a full request: that
        // would loop (rfb.md 13.2, item 4).
        XCTAssertEqual(flow.resized(extended: true, now: 140 * millisecond), [])
        XCTAssertFalse(flow.fullRequestOwed)
        XCTAssertEqual(flow.mode, .requests)
    }

    func testAThousandChangesOfSizeAskOnceAndUnderTheLimits() {
        // A host that changes the size again and again, inside one update
        // or one in each: one request for everything for each request the
        // limits allow, never one for each change (rfb.md 8.2; 19, row 32).
        var flow = FlowController()
        var sent = flow.started(now: 0).count
        var full = 1
        var now: UInt64 = 0
        now += 20 * millisecond
        for action in flow.updateHeaderArrived(now: now) {
            if case .request = action { sent += 1 }
        }
        for _ in 0..<1_000 {
            now += 1_000
            XCTAssertEqual(flow.resized(extended: false, now: now), [])
        }
        XCTAssertEqual(sent, 3)
        // Then one change in each of many updates that the host sends as
        // fast as it likes, each shown at once.
        var wake: UInt64?
        let start = now
        while now < start + 1_000_000_000 {
            now += 50_000
            var actions: [Action] = []
            if let due = wake, now >= due {
                wake = nil
                actions += flow.timerFired(now: now)
            }
            actions += flow.updateHeaderArrived(now: now)
            actions += flow.resized(extended: false, now: now)
            actions += flow.resized(extended: false, now: now)
            actions += flow.updateFinished(now: now)
            for action in actions {
                switch action {
                case .request(let incremental):
                    sent += 1
                    if !incremental { full += 1 }
                case .wake(let after): wake = now + after
                case .enableContinuous, .disableContinuous: XCTFail("\(action)")
                }
            }
            XCTAssertLessThanOrEqual(flow.outstanding, 2)
        }
        // At most 120 a second, and every one of them asked for everything.
        XCTAssertLessThanOrEqual(sent - 3, 121)
        XCTAssertEqual(full - 1, sent - 3)
    }

    func testTheLimitsComeFromTheTable() {
        // One outstanding: the start sends the full request alone, and the
        // header's request follows it.
        var one = FlowController(limits: limits { $0.requestsOutstanding = 1 })
        XCTAssertEqual(one.started(now: 0), [.request(incremental: false)])
        XCTAssertEqual(one.outstanding, 1)
        XCTAssertEqual(one.updateHeaderArrived(now: 20 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(one.outstanding, 1)

        // Three updates in the pipeline before a request is held back.
        var deep = FlowController(limits: limits { $0.updatesInPipeline = 3 })
        _ = deep.started(now: 0)
        XCTAssertEqual(deep.updateHeaderArrived(now: 20 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(deep.updateHeaderArrived(now: 40 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(deep.updateHeaderArrived(now: 60 * millisecond), [])
        XCTAssertTrue(deep.owed)

        // Another ceiling, and none.
        XCTAssertEqual(FlowController(limits: limits { $0.requestsPerSecond = 60 }).minInterval, 16_666_666)
        var free = FlowController(limits: limits { $0.requestsPerSecond = 0 })
        XCTAssertEqual(free.minInterval, 0)
        _ = free.started(now: 0)
        XCTAssertEqual(free.updateHeaderArrived(now: 0), [.request(incremental: true)])
        // Numbers that make no sense count as the least that does.
        var odd = FlowController(limits: limits { $0.requestsOutstanding = 0; $0.updatesInPipeline = -4 })
        XCTAssertEqual(odd.started(now: 0), [.request(incremental: false)])
        XCTAssertEqual(odd.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertTrue(odd.owed)
        XCTAssertEqual(odd.updateFinished(now: 30 * millisecond), [.request(incremental: true)])
    }

    // MARK: Request mode never stalls

    func testEitherARequestIsOutstandingOrOneIsOwedWithARetryOnItsWay() {
        // After any sequence of events one of three things holds: the
        // server holds a request it has not answered; or a timer is armed
        // that will ask; or an update is still to finish, whose end asks.
        // The server here merges requests (one update answers all it
        // holds), which is what the one observed does (rfb.md 13.3).
        var steps = 0
        for seed in UInt64(1)...200 {
            var generator = SplitMix64(seed: seed)
            var flow = FlowController()
            var now: UInt64 = 0
            var timerArmed = false
            var serverHolds = flow.started(now: now).count
            for _ in 0..<2_000 {
                now += generator.next() % 12_000_000
                var actions: [Action] = []
                switch generator.below(5) {
                case 0 where serverHolds > 0:
                    serverHolds = 0
                    actions = flow.updateHeaderArrived(now: now)
                case 1 where flow.inPipeline > 0:
                    actions = flow.updateFinished(now: now)
                case 2 where timerArmed:
                    timerArmed = false
                    actions = flow.timerFired(now: now)
                case 3 where flow.inPipeline > 0:
                    // A change of size inside an update.
                    actions = flow.resized(extended: false, now: now)
                default:
                    continue
                }
                steps += 1
                for action in actions {
                    switch action {
                    case .request: serverHolds += 1
                    case .wake(let after):
                        timerArmed = true
                        XCTAssertGreaterThan(after, 0)
                        XCTAssertLessThanOrEqual(after, interval)
                    case .enableContinuous, .disableContinuous:
                        XCTFail("seed \(seed): \(action) in request mode")
                    }
                }
                let alive = serverHolds > 0 || timerArmed || flow.inPipeline > 0
                XCTAssertTrue(alive, "seed \(seed): nothing outstanding, nothing owed, nothing to finish")
                // Owed means held back, and held back for one of the two
                // reasons that end by themselves.
                if flow.owed { XCTAssertTrue(timerArmed || flow.inPipeline >= 2, "seed \(seed)") }
                // A request for everything that is owed leaves with the
                // next request: one is held back, or the count is full and
                // the next header sends it.
                if flow.fullRequestOwed { XCTAssertTrue(flow.owed || flow.outstanding == 2, "seed \(seed)") }
                XCTAssertLessThanOrEqual(flow.outstanding, 2, "seed \(seed)")
                XCTAssertLessThanOrEqual(serverHolds, 2, "seed \(seed)")
                XCTAssertEqual(flow.mode, .requests)
                if !alive { return }
            }
        }
        XCTAssertGreaterThan(steps, 50_000)
    }

    // MARK: Continuous updates

    private func continuous() -> FlowController {
        var flow = FlowController()
        _ = flow.started(now: 0)
        _ = flow.serverFenceSeen()
        _ = flow.endOfContinuousUpdates(now: 0)
        XCTAssertEqual(flow.mode, .continuous)
        return flow
    }

    func testTheSwitchNeedsBothAFenceAndTheAnnouncement() {
        // A fence alone.
        var flow = FlowController()
        _ = flow.started(now: 0)
        XCTAssertEqual(flow.serverFenceSeen(), [])
        XCTAssertEqual(flow.serverFenceSeen(), [])
        XCTAssertEqual(flow.mode, .requests)
        // Then the announcement: now, and once.
        XCTAssertEqual(flow.endOfContinuousUpdates(now: 0), [.enableContinuous])
        XCTAssertEqual(flow.mode, .continuous)
        XCTAssertEqual(flow.serverFenceSeen(), [])

        // The announcement alone, and then a fence.
        var other = FlowController()
        _ = other.started(now: 0)
        XCTAssertEqual(other.endOfContinuousUpdates(now: 0), [])
        XCTAssertEqual(other.mode, .requests)
        XCTAssertEqual(other.serverFenceSeen(), [.enableContinuous])
        XCTAssertEqual(other.mode, .continuous)

        // Without either, a connection never leaves request mode: nothing
        // else leads there.
        var plain = FlowController()
        _ = plain.started(now: 0)
        _ = plain.updateHeaderArrived(now: 20 * millisecond)
        _ = plain.readerPaused(now: 21 * millisecond)
        _ = plain.resized(extended: true, now: 22 * millisecond)
        _ = plain.updateFinished(now: 23 * millisecond)
        XCTAssertEqual(plain.mode, .requests)
    }

    func testNoRequestsWhileContinuousUpdatesAreOn() {
        var flow = continuous()
        var now: UInt64 = 0
        for _ in 0..<10 {
            now += 20 * millisecond
            XCTAssertEqual(flow.updateHeaderArrived(now: now), [])
            XCTAssertEqual(flow.updateFinished(now: now + millisecond), [])
        }
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.timerFired(now: now), [])
        // After a change of size the area is sent again, and a plain
        // DesktopSize still asks for everything.
        XCTAssertEqual(flow.resized(extended: true, now: now), [.enableContinuous])
        XCTAssertEqual(flow.resized(extended: false, now: now), [.enableContinuous, .request(incremental: false)])
        XCTAssertEqual(flow.mode, .continuous)
    }

    func testTheReturnToRequestsOnALaterMessage150() {
        var flow = continuous()
        _ = flow.updateHeaderArrived(now: 20 * millisecond)
        _ = flow.updateFinished(now: 25 * millisecond)
        // The server has stopped: ask at once, or the picture stops.
        XCTAssertEqual(flow.endOfContinuousUpdates(now: 30 * millisecond), [.request(incremental: true)])
        XCTAssertEqual(flow.mode, .requests)
        XCTAssertEqual(flow.outstanding, 1)
        // From here on it is the request rule again.
        XCTAssertEqual(flow.updateHeaderArrived(now: 50 * millisecond), [.request(incremental: true)])
        // One more message 150 in request mode changes nothing.
        XCTAssertEqual(flow.endOfContinuousUpdates(now: 60 * millisecond), [])
        XCTAssertEqual(flow.mode, .requests)
    }

    func testSixteenUpdatesNotYetShownTurnThemOff() {
        // rfb.md 19, row 26: the server runs ahead of the screen.
        var flow = continuous()
        var now: UInt64 = 0
        for _ in 1...15 {
            now += millisecond
            XCTAssertEqual(flow.updateHeaderArrived(now: now), [])
        }
        XCTAssertEqual(flow.mode, .continuous)
        now += millisecond
        // The sixteenth: off, and no request yet, because two and more
        // updates are in the pipeline.
        XCTAssertEqual(flow.updateHeaderArrived(now: now), [.disableContinuous])
        XCTAssertEqual(flow.mode, .requests)
        XCTAssertEqual(flow.inPipeline, 16)
        XCTAssertTrue(flow.owed)

        // The one request follows when the pipeline is below two.
        var asked = 0
        for _ in 0..<16 {
            now += 20 * millisecond
            let actions = flow.updateFinished(now: now)
            asked += actions.filter { $0 == .request(incremental: true) }.count
            if flow.inPipeline >= 2 { XCTAssertEqual(actions, []) }
        }
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(flow.outstanding, 1)

        // For the rest of the connection it stays on requests: the server's
        // own message 150, a later fence and a later resize change nothing.
        XCTAssertEqual(flow.endOfContinuousUpdates(now: now), [])
        XCTAssertEqual(flow.serverFenceSeen(), [])
        XCTAssertEqual(flow.resized(extended: true, now: now), [])
        XCTAssertEqual(flow.mode, .requests)
    }

    func testAPausedReaderTurnsThemOffWithEightWaitingAndNotWithSeven() {
        for (count, off) in [(7, false), (8, true), (9, true)] {
            var flow = continuous()
            var now: UInt64 = 0
            for _ in 0..<count {
                now += millisecond
                XCTAssertEqual(flow.updateHeaderArrived(now: now), [])
            }
            let actions = flow.readerPaused(now: now)
            XCTAssertEqual(actions, off ? [.disableContinuous] : [], "\(count) waiting")
            XCTAssertEqual(flow.mode, off ? .requests : .continuous, "\(count) waiting")
        }
        // A pause in request mode is ordinary backpressure: nothing is sent.
        var plain = FlowController()
        _ = plain.started(now: 0)
        for step in 1...3 { _ = plain.updateHeaderArrived(now: UInt64(step) * 20 * millisecond) }
        XCTAssertEqual(plain.readerPaused(now: 100 * millisecond), [])
        // One large update pauses the reader and proves nothing.
        var large = continuous()
        _ = large.updateHeaderArrived(now: millisecond)
        XCTAssertEqual(large.readerPaused(now: 2 * millisecond), [])
        XCTAssertEqual(large.mode, .continuous)
    }

    func testTheBrakesFiguresComeFromTheTable() {
        var flow = FlowController(limits: limits { $0.continuousUpdatesAhead = 3; $0.continuousUpdatesAheadWhenPaused = 2 })
        _ = flow.started(now: 0)
        _ = flow.serverFenceSeen()
        _ = flow.endOfContinuousUpdates(now: 0)
        XCTAssertEqual(flow.updateHeaderArrived(now: 1), [])
        XCTAssertEqual(flow.readerPaused(now: 1), [])
        XCTAssertEqual(flow.updateHeaderArrived(now: 2), [])
        XCTAssertEqual(flow.updateHeaderArrived(now: 3), [.disableContinuous])

        var paused = FlowController(limits: limits { $0.continuousUpdatesAhead = 3; $0.continuousUpdatesAheadWhenPaused = 2 })
        _ = paused.started(now: 0)
        _ = paused.serverFenceSeen()
        _ = paused.endOfContinuousUpdates(now: 0)
        _ = paused.updateHeaderArrived(now: 1)
        _ = paused.updateHeaderArrived(now: 2)
        XCTAssertEqual(paused.readerPaused(now: 2), [.disableContinuous])
    }

    func testLeavingContinuousUpdatesCannotStallEither() {
        // Whenever continuous updates end, by the server's word or by the
        // client's brake, the same rule holds from that moment: a request
        // is outstanding, or one is owed with an update still to finish.
        for seed in UInt64(1)...100 {
            var generator = SplitMix64(seed: seed &+ 5_000)
            var flow = continuous()
            var now: UInt64 = 0
            var serverHolds = 0
            var timerArmed = false
            func note(_ actions: [Action]) {
                for action in actions {
                    switch action {
                    case .request: serverHolds += 1
                    case .wake: timerArmed = true
                    case .disableContinuous: serverHolds = 0
                    case .enableContinuous: break
                    }
                }
            }
            for _ in 0..<400 {
                now += generator.next() % 6_000_000
                switch generator.below(6) {
                case 0, 1:
                    // The server sends when it likes while they are on, and
                    // answers a request when they are off.
                    if flow.mode == .continuous || serverHolds > 0 {
                        if flow.mode == .requests { serverHolds = 0 }
                        note(flow.updateHeaderArrived(now: now))
                    }
                case 2, 3:
                    if flow.inPipeline > 0 { note(flow.updateFinished(now: now)) }
                case 4:
                    if timerArmed {
                        timerArmed = false
                        note(flow.timerFired(now: now))
                    } else if generator.below(20) == 0 {
                        note(flow.readerPaused(now: now))
                    }
                default:
                    if generator.below(40) == 0 { note(flow.endOfContinuousUpdates(now: now)) }
                }
                if flow.mode == .requests {
                    XCTAssertTrue(serverHolds > 0 || timerArmed || flow.inPipeline > 0, "seed \(seed)")
                }
            }
        }
    }
}
