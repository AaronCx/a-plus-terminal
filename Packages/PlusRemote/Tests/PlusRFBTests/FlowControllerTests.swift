import XCTest
@testable import PlusRFB

/// When the client asks for more (docs/protocol/rfb.md, sections 12.4 and
/// 13.3; section 19, rows 26 and 32), with a clock the test moves.
final class FlowControllerTests: XCTestCase {
    private typealias Action = FlowController.Action
    private typealias Picture = FlowController.Picture
    private let millisecond: UInt64 = 1_000_000
    /// 120 requests a second: 8,333,333 nanoseconds between two.
    private let interval: UInt64 = 8_333_333
    /// The pixels the requests of these tests ask for.
    private let area = 100
    private let full = Action.request(incremental: false)
    private let changes = Action.request(incremental: true)

    private func limits(_ change: (inout RFBLimits) -> Void) -> RFBLimits {
        var limits = RFBLimits.standard
        change(&limits)
        return limits
    }

    /// A controller whose first picture came in its first update, 10 ms
    /// after the start, and has been shown: from here on it runs as it
    /// always did. One request is outstanding, sent at 10 ms.
    private func running(_ limits: RFBLimits = .standard) -> FlowController {
        var flow = FlowController(limits: limits)
        XCTAssertEqual(flow.started(area: area, now: 0), [full])
        XCTAssertEqual(flow.updateHeaderArrived(now: 10 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: area, now: 10 * millisecond), [changes])
        XCTAssertEqual(flow.updateEnded(now: 11 * millisecond), [])
        XCTAssertEqual(flow.updateFinished(now: 12 * millisecond), [])
        XCTAssertNil(flow.picture)
        return flow
    }

    // MARK: Requests

    func testTheRequestForEverythingGoesOutAloneAtTheStart() {
        var flow = FlowController()
        XCTAssertEqual(flow.mode, .requests)
        XCTAssertEqual(flow.outstanding, 0)
        // Everything, and nothing behind it (rfb.md 3.11): a host that keeps
        // only the latest request would answer a second one in its place.
        XCTAssertEqual(flow.started(area: area, now: 0), [full])
        XCTAssertEqual(flow.outstanding, 1)
        XCTAssertEqual(flow.inPipeline, 0)
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.picture, Picture(area: area))
        // The interval is the one of row 32.
        XCTAssertEqual(flow.minInterval, interval)
        XCTAssertEqual(1_000_000_000 / flow.minInterval, 120)
        // A request for no pixels has no picture to wait for.
        var empty = FlowController()
        XCTAssertEqual(empty.started(area: 0, now: 0), [full])
        XCTAssertNil(empty.picture)
        XCTAssertEqual(empty.updateHeaderArrived(now: 10 * millisecond), [changes])
    }

    func testOneRequestForEveryHeader() {
        var flow = running()
        var now = 20 * millisecond
        // A phone that keeps up: each update is shown before the next
        // header arrives, 20 ms apart. Every header sends one request, at
        // once, and one is outstanding by our count; the start no longer
        // sends one more. The rectangles and the end of an update ask for
        // nothing.
        for _ in 0..<50 {
            now += 20 * millisecond
            XCTAssertEqual(flow.updateHeaderArrived(now: now), [changes])
            XCTAssertEqual(flow.outstanding, 1)
            XCTAssertEqual(flow.inPipeline, 1)
            XCTAssertEqual(flow.rectangleArrived(area: area, now: now + millisecond), [])
            XCTAssertEqual(flow.updateEnded(now: now + 2 * millisecond), [])
            now += 5 * millisecond
            XCTAssertEqual(flow.updateFinished(now: now), [])
            XCTAssertEqual(flow.inPipeline, 0)
        }
        // Nothing is ever asked for without a header.
        XCTAssertEqual(flow.timerFired(now: now + 100 * millisecond), [])
        XCTAssertEqual(flow.updateFinished(now: now + 100 * millisecond), [])
    }

    func testNoRequestWhileTwoUpdatesAreInThePipeline() {
        var flow = running()
        // The decoder is behind: a second header arrives before the first
        // update has been shown.
        XCTAssertEqual(flow.updateHeaderArrived(now: 30 * millisecond), [changes])
        XCTAssertEqual(flow.updateEnded(now: 31 * millisecond), [])
        XCTAssertEqual(flow.updateHeaderArrived(now: 40 * millisecond), [])
        XCTAssertEqual(flow.inPipeline, 2)
        XCTAssertEqual(flow.outstanding, 0)
        XCTAssertTrue(flow.owed)
        // No timer was asked for: the end of the earlier update is what
        // sends the owed request.
        XCTAssertEqual(flow.timerFired(now: 45 * millisecond), [])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.updateFinished(now: 50 * millisecond), [changes])
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.outstanding, 1)
        XCTAssertEqual(flow.inPipeline, 1)
        // The later update's end owes nothing.
        XCTAssertEqual(flow.updateEnded(now: 55 * millisecond), [])
        XCTAssertEqual(flow.updateFinished(now: 60 * millisecond), [])
        XCTAssertEqual(flow.inPipeline, 0)
    }

    func testAtMostTwoOutstandingByOurCount() {
        var flow = running()
        XCTAssertEqual(flow.updateHeaderArrived(now: 30 * millisecond), [changes])
        XCTAssertEqual(flow.outstanding, 1)
        // A change of size asks for everything when its update ends, and
        // fits under the count.
        XCTAssertEqual(flow.resized(extended: false, area: 120, now: 31 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 40 * millisecond), [full])
        XCTAssertEqual(flow.outstanding, 2)
        _ = flow.updateFinished(now: 41 * millisecond)
        // Its answer: the header waits for the picture, the picture sends
        // the request it held back, and a change in the same update finds
        // two outstanding. Its request is the next header's (rfb.md 8.2;
        // 19, row 32).
        XCTAssertEqual(flow.updateHeaderArrived(now: 60 * millisecond), [])
        XCTAssertEqual(flow.outstanding, 1)
        XCTAssertEqual(flow.rectangleArrived(area: 120, now: 61 * millisecond), [changes])
        XCTAssertEqual(flow.outstanding, 2)
        XCTAssertEqual(flow.resized(extended: false, area: 90, now: 62 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 63 * millisecond), [])
        XCTAssertEqual(flow.outstanding, 2)
        XCTAssertTrue(flow.fullRequestOwed)
        XCTAssertFalse(flow.owed)
        _ = flow.updateFinished(now: 64 * millisecond)
        XCTAssertEqual(flow.updateHeaderArrived(now: 80 * millisecond), [full])
        XCTAssertEqual(flow.outstanding, 2)
        // More headers than requests (one update may answer several): the
        // count never goes below zero.
        for step in 1...5 {
            _ = flow.updateHeaderArrived(now: (100 + UInt64(step) * 20) * millisecond)
            _ = flow.updateEnded(now: (102 + UInt64(step) * 20) * millisecond)
            _ = flow.updateFinished(now: (105 + UInt64(step) * 20) * millisecond)
            XCTAssertGreaterThanOrEqual(flow.outstanding, 0)
            XCTAssertLessThanOrEqual(flow.outstanding, 2)
        }
    }

    func testAtMost120RequestsASecond() {
        var flow = running()
        let base = 10 * millisecond
        // A server that answers every request at once: the header is here
        // 1 ms after the request that it answers.
        XCTAssertEqual(flow.updateHeaderArrived(now: base + millisecond), [.wake(afterNanoseconds: interval - millisecond)])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.outstanding, 0)
        _ = flow.updateEnded(now: base + millisecond)
        _ = flow.updateFinished(now: base + 2 * millisecond)
        // A timer that fires early is told how long is left.
        XCTAssertEqual(flow.timerFired(now: base + 5 * millisecond), [.wake(afterNanoseconds: interval - 5 * millisecond)])
        // One nanosecond before the interval is over, and then at it.
        XCTAssertEqual(flow.timerFired(now: base + interval - 1), [.wake(afterNanoseconds: 1)])
        XCTAssertEqual(flow.timerFired(now: base + interval), [changes])
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.outstanding, 1)
        // A second firing sends nothing.
        XCTAssertEqual(flow.timerFired(now: base + interval + 1), [])

        // Over one second of such a server no more than 120 requests go
        // out, start included.
        var spin = FlowController()
        var sent = spin.started(area: area, now: 0).count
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
                // Answered at once with everything, and shown at once.
                actions += spin.updateHeaderArrived(now: now)
                actions += spin.rectangleArrived(area: area, now: now)
                actions += spin.updateEnded(now: now)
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
        var flow = running()
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [changes])
        // A plain DesktopSize changed the size: the next request asks for
        // everything again (rfb.md 8.2), when the update that holds the
        // change ends, and the picture of the new size is counted.
        XCTAssertEqual(flow.resized(extended: false, area: 120, now: 21 * millisecond), [])
        XCTAssertTrue(flow.fullRequestOwed)
        XCTAssertEqual(flow.picture, Picture(area: 120))
        XCTAssertEqual(flow.updateEnded(now: 30 * millisecond), [full])
        XCTAssertFalse(flow.fullRequestOwed)
        _ = flow.updateFinished(now: 31 * millisecond)
        XCTAssertEqual(flow.updateHeaderArrived(now: 50 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 120, now: 51 * millisecond), [changes])
        // Held back by the other two limits, it is the one that is owed.
        XCTAssertEqual(flow.updateHeaderArrived(now: 52 * millisecond), [])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.resized(extended: false, area: 130, now: 53 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 54 * millisecond), [])
        XCTAssertTrue(flow.owed)
        XCTAssertEqual(flow.updateFinished(now: 55 * millisecond),
                       [.wake(afterNanoseconds: 51 * millisecond + interval - 55 * millisecond)])
        XCTAssertEqual(flow.timerFired(now: 51 * millisecond + interval), [full])
        // With room under the count it leaves at the end of its update all
        // the same: a run of changes asks once, for the last size.
        var spare = running(limits { $0.requestsOutstanding = 3 })
        XCTAssertEqual(spare.updateHeaderArrived(now: 20 * millisecond), [changes])
        XCTAssertEqual(spare.resized(extended: false, area: 120, now: 30 * millisecond), [])
        XCTAssertEqual(spare.resized(extended: false, area: 130, now: 31 * millisecond), [])
        XCTAssertEqual(spare.updateEnded(now: 32 * millisecond), [full])
        XCTAssertEqual(spare.picture, Picture(area: 130))
        // An ExtendedDesktopSize is never answered with a full request: that
        // would loop (rfb.md 13.2, item 4).
        XCTAssertEqual(flow.resized(extended: true, area: 140, now: 140 * millisecond), [])
        XCTAssertFalse(flow.fullRequestOwed)
        XCTAssertEqual(flow.mode, .requests)
    }

    func testAThousandChangesOfSizeAskOnceAndUnderTheLimits() {
        // A host that changes the size again and again, inside one update
        // or one in each: one request for everything for each request the
        // limits allow, never one for each change (rfb.md 8.2; 19, row 32).
        var flow = FlowController()
        var sent = flow.started(area: area, now: 0).count
        var full = 1
        var now: UInt64 = 20 * millisecond
        XCTAssertEqual(flow.updateHeaderArrived(now: now), [])
        for step in 0..<1_000 {
            now += 1_000
            XCTAssertEqual(flow.resized(extended: false, area: area + step % 2, now: now), [])
        }
        // One request, for the last size, when the update ends.
        XCTAssertEqual(flow.updateEnded(now: now), [self.full])
        XCTAssertEqual(flow.picture, Picture(area: area + 1))
        sent += 1
        full += 1
        _ = flow.updateFinished(now: now)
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
            actions += flow.resized(extended: false, area: area, now: now)
            actions += flow.resized(extended: false, area: area + 1, now: now)
            actions += flow.updateEnded(now: now)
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
        XCTAssertLessThanOrEqual(sent - 2, 121)
        XCTAssertGreaterThan(sent - 2, 100)
        XCTAssertEqual(full, sent)
    }

    func testTheLimitsComeFromTheTable() {
        // One outstanding: the start sends the request for everything alone,
        // and the rectangle that completes its picture sends the next.
        var one = FlowController(limits: limits { $0.requestsOutstanding = 1 })
        XCTAssertEqual(one.started(area: area, now: 0), [full])
        XCTAssertEqual(one.outstanding, 1)
        XCTAssertEqual(one.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertEqual(one.rectangleArrived(area: area, now: 20 * millisecond), [changes])
        XCTAssertEqual(one.outstanding, 1)
        _ = one.updateEnded(now: 21 * millisecond)
        _ = one.updateFinished(now: 22 * millisecond)
        XCTAssertEqual(one.updateHeaderArrived(now: 40 * millisecond), [changes])
        XCTAssertEqual(one.outstanding, 1)

        // Three updates in the pipeline before a request is held back.
        var deep = running(limits { $0.updatesInPipeline = 3 })
        XCTAssertEqual(deep.updateHeaderArrived(now: 20 * millisecond), [changes])
        _ = deep.updateEnded(now: 21 * millisecond)
        XCTAssertEqual(deep.updateHeaderArrived(now: 40 * millisecond), [changes])
        _ = deep.updateEnded(now: 41 * millisecond)
        XCTAssertEqual(deep.updateHeaderArrived(now: 60 * millisecond), [])
        XCTAssertTrue(deep.owed)

        // Another ceiling, and none.
        XCTAssertEqual(FlowController(limits: limits { $0.requestsPerSecond = 60 }).minInterval, 16_666_666)
        var free = FlowController(limits: limits { $0.requestsPerSecond = 0 })
        XCTAssertEqual(free.minInterval, 0)
        _ = free.started(area: area, now: 0)
        XCTAssertEqual(free.updateHeaderArrived(now: 0), [])
        XCTAssertEqual(free.rectangleArrived(area: area, now: 0), [changes])
        // No repeat: an update that ends without the picture is followed by
        // incremental requests at once.
        var never = FlowController(limits: limits { $0.fullRequestRepeats = 0 })
        _ = never.started(area: area, now: 0)
        XCTAssertEqual(never.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertEqual(never.updateEnded(now: 21 * millisecond), [changes])
        XCTAssertNil(never.picture)
        // Numbers that make no sense count as the least that does.
        var odd = FlowController(limits: limits {
            $0.requestsOutstanding = 0
            $0.updatesInPipeline = -4
            $0.fullRequestRepeats = -2
        })
        XCTAssertEqual(odd.started(area: area, now: 0), [full])
        XCTAssertEqual(odd.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertEqual(odd.updateEnded(now: 21 * millisecond), [])
        XCTAssertTrue(odd.owed)
        XCTAssertNil(odd.picture)
        XCTAssertEqual(odd.updateFinished(now: 30 * millisecond), [changes])
    }

    // MARK: The whole picture first

    func testNothingButTheRequestForEverythingUntilItsPictureIsThere() {
        var flow = FlowController()
        _ = flow.started(area: area, now: 0)
        // The first update's header asks for nothing: a host that keeps
        // only the latest request would answer an incremental one in place
        // of the request for everything (rfb.md 13.3).
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertTrue(flow.heldForPicture)
        XCTAssertFalse(flow.owed)
        XCTAssertEqual(flow.outstanding, 0)
        // Rectangles that do not reach the area ask for nothing either, and
        // one of no area adds nothing.
        XCTAssertEqual(flow.rectangleArrived(area: 30, now: 21 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 0, now: 22 * millisecond), [])
        XCTAssertEqual(flow.picture?.counted, 30)
        XCTAssertEqual(flow.rectangleArrived(area: 69, now: 23 * millisecond), [])
        // The rectangle that completes the sum sends the request that was
        // held back, at once, before its pixels are read.
        XCTAssertEqual(flow.rectangleArrived(area: 1, now: 24 * millisecond), [changes])
        XCTAssertNil(flow.picture)
        XCTAssertFalse(flow.heldForPicture)
        XCTAssertEqual(flow.outstanding, 1)
        // The rest of that update and its end ask for nothing more; then it
        // runs as it always did.
        XCTAssertEqual(flow.rectangleArrived(area: 50, now: 25 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 26 * millisecond), [])
        XCTAssertEqual(flow.updateFinished(now: 27 * millisecond), [])
        XCTAssertEqual(flow.updateHeaderArrived(now: 40 * millisecond), [changes])

        // One rectangle larger than the area completes it too, and the
        // count never passes the area.
        var over = FlowController()
        _ = over.started(area: area, now: 0)
        _ = over.updateHeaderArrived(now: 20 * millisecond)
        XCTAssertEqual(over.rectangleArrived(area: 60, now: 21 * millisecond), [])
        XCTAssertEqual(over.rectangleArrived(area: 4_000_000, now: 22 * millisecond), [changes])
        XCTAssertNil(over.picture)
    }

    func testTheRequestThePictureReleasesObeysTheLimits() {
        // The ceiling of row 32: the picture came 1 ms after the request
        // for everything.
        var quick = FlowController()
        _ = quick.started(area: area, now: 0)
        XCTAssertEqual(quick.updateHeaderArrived(now: 0), [])
        XCTAssertEqual(quick.rectangleArrived(area: area, now: millisecond), [.wake(afterNanoseconds: interval - millisecond)])
        XCTAssertTrue(quick.owed)
        XCTAssertNil(quick.picture)
        XCTAssertEqual(quick.updateEnded(now: 2 * millisecond), [])
        XCTAssertEqual(quick.timerFired(now: interval), [changes])

        // Two updates not yet on screen: the end call of the earlier one
        // sends it.
        var behind = running()
        XCTAssertEqual(behind.updateHeaderArrived(now: 20 * millisecond), [changes])
        _ = behind.resized(extended: false, area: area, now: 21 * millisecond)
        XCTAssertEqual(behind.updateEnded(now: 30 * millisecond), [full])
        XCTAssertEqual(behind.updateHeaderArrived(now: 40 * millisecond), [])
        XCTAssertEqual(behind.inPipeline, 2)
        XCTAssertEqual(behind.rectangleArrived(area: area, now: 41 * millisecond), [])
        XCTAssertTrue(behind.owed)
        XCTAssertEqual(behind.updateFinished(now: 45 * millisecond), [changes])
    }

    func testAnUpdateWithoutThePictureAsksForEverythingAgain() {
        var flow = FlowController()
        _ = flow.started(area: area, now: 0)
        // The pointer alone (rfb.md 5.3): the update ends with nothing
        // counted, and the request for everything goes out again.
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 21 * millisecond), [full])
        XCTAssertEqual(flow.picture, Picture(area: area, counted: 0, repeats: 1, answerBegan: false))
        _ = flow.updateFinished(now: 22 * millisecond)
        // A part: asked again, and the 40 pixels stay counted.
        XCTAssertEqual(flow.updateHeaderArrived(now: 40 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 40, now: 41 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 50 * millisecond), [full])
        XCTAssertEqual(flow.picture, Picture(area: area, counted: 40, repeats: 2, answerBegan: false))
        _ = flow.updateFinished(now: 51 * millisecond)
        // The rest completes it: 60 more pixels, not a hundred.
        XCTAssertEqual(flow.updateHeaderArrived(now: 70 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 60, now: 71 * millisecond), [changes])
        XCTAssertNil(flow.picture)
        XCTAssertEqual(flow.updateEnded(now: 72 * millisecond), [])
    }

    func testAtMostThreeRepeatsForOnePictureAndThenIncrementalRequests() {
        // A host that never covers the area: three more requests for
        // everything, then an incremental request at once and one at every
        // header, as before. It is neither stalled nor asked for everything
        // without end (rfb.md 19, row 32).
        XCTAssertEqual(RFBLimits.standard.fullRequestRepeats, 3)
        var flow = FlowController()
        var incremental = flow.started(area: area, now: 0).map { $0 == changes }
        var now: UInt64 = 0
        for _ in 1...8 {
            now += 20 * millisecond
            incremental += flow.updateHeaderArrived(now: now).map { $0 == changes }
            XCTAssertEqual(flow.rectangleArrived(area: 10, now: now), [])
            incremental += flow.updateEnded(now: now + millisecond).map { $0 == changes }
            _ = flow.updateFinished(now: now + 2 * millisecond)
        }
        XCTAssertEqual(incremental, [false, false, false, false, true, true, true, true, true])
        XCTAssertNil(flow.picture)
    }

    func testOnlyAnUpdateThatBeganAfterTheRequestCanBeItsAnswer() {
        var flow = running()
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [changes])
        _ = flow.resized(extended: false, area: 120, now: 21 * millisecond)
        // The request for everything leaves at the end of the update that
        // was on its way: that update was no answer to it.
        XCTAssertEqual(flow.updateEnded(now: 30 * millisecond), [full])
        XCTAssertEqual(flow.picture?.answerBegan, false)
        _ = flow.updateFinished(now: 31 * millisecond)
        // The next one began after it, and ends without the picture.
        XCTAssertEqual(flow.updateHeaderArrived(now: 40 * millisecond), [])
        XCTAssertEqual(flow.picture?.answerBegan, true)
        XCTAssertEqual(flow.updateEnded(now: 50 * millisecond), [full])
        _ = flow.updateFinished(now: 51 * millisecond)
        // A request for everything that a brake holds back when an update
        // begins, and that leaves while the update is still being read:
        // that update is no answer to it either, and its end asks for
        // nothing more. The server holds the request.
        XCTAssertEqual(flow.updateHeaderArrived(now: 52 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 53 * millisecond),
                       [.wake(afterNanoseconds: 50 * millisecond + interval - 53 * millisecond)])
        _ = flow.updateFinished(now: 54 * millisecond)
        XCTAssertEqual(flow.updateHeaderArrived(now: 55 * millisecond),
                       [.wake(afterNanoseconds: 50 * millisecond + interval - 55 * millisecond)])
        XCTAssertEqual(flow.picture?.answerBegan, false)
        XCTAssertEqual(flow.timerFired(now: 50 * millisecond + interval), [full])
        XCTAssertEqual(flow.updateEnded(now: 60 * millisecond), [])
        XCTAssertEqual(flow.picture?.repeats, 2)
        XCTAssertFalse(flow.fullRequestOwed)
        XCTAssertFalse(flow.owed)
    }

    func testAChangeOfSizeStartsTheCountAgain() {
        // An older picture on its way: 90 of its 100 pixels have come when
        // the size changes. The count starts again for the new size; the
        // 90 do not count, and the pixels after the change do.
        var flow = FlowController()
        _ = flow.started(area: area, now: 0)
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 90, now: 21 * millisecond), [])
        XCTAssertEqual(flow.resized(extended: false, area: 50, now: 22 * millisecond), [])
        XCTAssertEqual(flow.picture, Picture(area: 50))
        XCTAssertEqual(flow.rectangleArrived(area: 20, now: 23 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 30 * millisecond), [full])
        _ = flow.updateFinished(now: 31 * millisecond)
        XCTAssertEqual(flow.updateHeaderArrived(now: 50 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 29, now: 51 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 1, now: 52 * millisecond), [changes])

        // Repeats are counted for one picture: a change of size starts them
        // again.
        var again = FlowController()
        _ = again.started(area: area, now: 0)
        _ = again.updateHeaderArrived(now: 20 * millisecond)
        XCTAssertEqual(again.updateEnded(now: 21 * millisecond), [full])
        _ = again.updateFinished(now: 22 * millisecond)
        _ = again.updateHeaderArrived(now: 40 * millisecond)
        XCTAssertEqual(again.updateEnded(now: 41 * millisecond), [full])
        XCTAssertEqual(again.picture?.repeats, 2)
        _ = again.updateFinished(now: 42 * millisecond)
        _ = again.updateHeaderArrived(now: 60 * millisecond)
        _ = again.resized(extended: false, area: 80, now: 61 * millisecond)
        XCTAssertEqual(again.picture, Picture(area: 80))
        XCTAssertEqual(again.updateEnded(now: 62 * millisecond), [full])
    }

    func testTheRequestOfAChangeOfSizeLeavesOnlyWhenItsUpdateEnds() {
        // The new picture comes in the update that changed the size, and the
        // size changes once more: the rectangle that completes the picture
        // sends nothing, and the update's end sends one request for
        // everything, for the last size (rfb.md 8.2).
        var flow = running()
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [changes])
        XCTAssertEqual(flow.resized(extended: false, area: 120, now: 21 * millisecond), [])
        XCTAssertEqual(flow.rectangleArrived(area: 120, now: 30 * millisecond), [])
        XCTAssertNil(flow.picture)
        XCTAssertEqual(flow.resized(extended: false, area: 90, now: 31 * millisecond), [])
        XCTAssertEqual(flow.updateEnded(now: 40 * millisecond), [full])
        XCTAssertEqual(flow.picture, Picture(area: 90))
        XCTAssertFalse(flow.sizeChangedInUpdate)

        // A brake held a request when the size changed: the end call of the
        // update before, inside the one that changed the size, sends
        // nothing; that update's end sends one request, for the last size.
        var held = running()
        XCTAssertEqual(held.updateHeaderArrived(now: 20 * millisecond), [changes])
        _ = held.updateEnded(now: 21 * millisecond)
        XCTAssertEqual(held.updateHeaderArrived(now: 22 * millisecond), [])
        XCTAssertTrue(held.owed)
        XCTAssertEqual(held.resized(extended: false, area: 120, now: 23 * millisecond), [])
        XCTAssertEqual(held.updateFinished(now: 40 * millisecond), [])
        XCTAssertEqual(held.resized(extended: false, area: 130, now: 41 * millisecond), [])
        XCTAssertEqual(held.updateEnded(now: 42 * millisecond), [full])
        XCTAssertEqual(held.picture, Picture(area: 130))
        // And a wake-up that comes inside it sends nothing either.
        var woken = running()
        XCTAssertEqual(woken.updateHeaderArrived(now: 11 * millisecond), [.wake(afterNanoseconds: interval - millisecond)])
        XCTAssertEqual(woken.resized(extended: false, area: 120, now: 12 * millisecond), [])
        XCTAssertEqual(woken.timerFired(now: 10 * millisecond + interval), [])
        XCTAssertFalse(woken.owed)
        XCTAssertEqual(woken.updateEnded(now: 30 * millisecond), [full])
    }

    func testExtendedDesktopSizeAndContinuousUpdatesLeaveThePictureAlone() {
        // rfb.md 13.2, item 4: an ExtendedDesktopSize starts no request for
        // everything and no picture,
        var flow = running()
        XCTAssertEqual(flow.updateHeaderArrived(now: 20 * millisecond), [changes])
        XCTAssertEqual(flow.resized(extended: true, area: 999, now: 21 * millisecond), [])
        XCTAssertNil(flow.picture)
        XCTAssertFalse(flow.fullRequestOwed)
        XCTAssertEqual(flow.updateEnded(now: 22 * millisecond), [])
        // and the count of a picture that is awaited goes on when the size
        // is the one it was. What another size does is for the change that
        // lists ExtendedDesktopSize (rfb.md 13.3).
        var waiting = FlowController()
        _ = waiting.started(area: area, now: 0)
        _ = waiting.updateHeaderArrived(now: 20 * millisecond)
        _ = waiting.rectangleArrived(area: 40, now: 21 * millisecond)
        XCTAssertEqual(waiting.resized(extended: true, area: area, now: 22 * millisecond), [])
        XCTAssertEqual(waiting.picture, Picture(area: area, counted: 40, repeats: 0, answerBegan: true))
        // With continuous updates on (rfb.md 12.4) no picture is awaited,
        // and rectangles and the ends of updates ask for nothing.
        var on = continuous()
        XCTAssertNil(on.picture)
        XCTAssertEqual(on.updateHeaderArrived(now: 20 * millisecond), [])
        XCTAssertEqual(on.rectangleArrived(area: area, now: 21 * millisecond), [])
        XCTAssertEqual(on.updateEnded(now: 22 * millisecond), [])
        XCTAssertEqual(on.resized(extended: false, area: area, now: 23 * millisecond),
                       [.enableContinuous, .request(incremental: false)])
        XCTAssertEqual(on.updateEnded(now: 24 * millisecond), [])
        XCTAssertNil(on.picture)
    }

    // MARK: Request mode never stalls

    /// The host of the walk: one that merges the requests it holds, as the
    /// test container does, or one that keeps only the latest, as a Mac was
    /// seen to do (rfb.md 13.3).
    private enum Host: CaseIterable {
        case merges
        case keepsTheLatest
    }

    func testEitherARequestIsOutstandingOrOneIsOwedWithARetryOnItsWay() {
        // After any sequence of events one of three things holds: the
        // server holds a request it has not answered, made after its latest
        // update began; or a timer is armed that will ask; or an update is
        // still to end, whose end asks. The host begins an update when it
        // holds a request, also while the one before is still on its way.
        // An update holds no pixel (the pointer alone), a part of the
        // picture, or, in answer to a request for everything, all of it;
        // sizes change inside updates.
        for host in Host.allCases {
            XCTAssertGreaterThan(walk(host), 50_000, "\(host)")
        }
    }

    /// Plays 200 seeded runs against a host of this kind and returns the
    /// number of events played.
    private func walk(_ host: Host) -> Int {
        let repeats = RFBLimits.standard.fullRequestRepeats
        var steps = 0
        for seed in UInt64(1)...200 {
            var generator = SplitMix64(seed: host == .merges ? seed : seed &+ 9_000)
            var flow = FlowController()
            var now: UInt64 = 0
            var timerArmed = false
            var area = 64 + generator.below(4_000)
            /// The requests the host received since its latest update
            /// began: whether each asked for everything.
            var holds: [Bool] = []
            /// The pixels of each update the host began and the client has
            /// not yet seen.
            var onTheWay: [Int] = []
            /// An update's header has arrived and its end has not.
            var open = false
            /// Updates read to their end whose end call has not returned.
            var ended = 0
            /// Pixels the open update still brings.
            var pixelsLeft = 0
            /// The open update brings the whole picture of the size it
            /// began at, and that size has not changed.
            var bringsEverything = false
            /// Requests for everything since the start or the latest change
            /// of size, and the pixels that arrived since: the host's own
            /// count of the picture.
            var fullForPicture = 0
            var counted = 0
            /// The size changed in the open update.
            var sizeChanged = false
            let note = "\(host), seed \(seed)"
            func take(_ actions: [Action]) {
                for action in actions {
                    switch action {
                    case .request(let incremental):
                        // A request that follows one for everything before an
                        // update has begun takes its place on a host that
                        // keeps only the latest. Only once the picture has
                        // come, or the client has asked for it as often as
                        // it may, can that cost nothing.
                        if host == .keepsTheLatest, incremental, holds.last == true,
                           counted < area, fullForPicture <= repeats {
                            XCTFail("\(note): a request for everything was lost behind an incremental one")
                        }
                        holds.append(!incremental)
                        if !incremental {
                            // After a change of size, not before its update
                            // has ended (rfb.md 8.2).
                            if open, sizeChanged { XCTFail("\(note): a request for everything inside the update that changed the size") }
                            fullForPicture += 1
                            XCTAssertLessThanOrEqual(fullForPicture, 1 + repeats, "\(note): asked for everything too often")
                        }
                    case .wake(let after):
                        timerArmed = true
                        XCTAssertGreaterThan(after, 0, note)
                        XCTAssertLessThanOrEqual(after, interval, note)
                    case .enableContinuous, .disableContinuous:
                        XCTFail("\(note): \(action) in request mode")
                    }
                }
            }
            take(flow.started(area: area, now: now))
            for _ in 0..<2_000 {
                now += generator.next() % 12_000_000
                switch generator.below(8) {
                case 0 where !holds.isEmpty:
                    // The host begins an update with what it holds.
                    let everything = host == .merges ? holds.contains(true) : holds.last == true
                    holds = []
                    switch generator.below(everything ? 3 : 2) {
                    case 0: onTheWay.append(0)
                    case 1: onTheWay.append(1 + generator.below(area - 1))
                    default: onTheWay.append(area)
                    }
                    continue
                case 1 where !open && !onTheWay.isEmpty:
                    pixelsLeft = onTheWay.removeFirst()
                    bringsEverything = pixelsLeft >= area
                    open = true
                    take(flow.updateHeaderArrived(now: now))
                case 2 where open && pixelsLeft > 0:
                    let rectangle = 1 + generator.below(pixelsLeft)
                    pixelsLeft -= rectangle
                    counted += rectangle
                    take(flow.rectangleArrived(area: rectangle, now: now))
                case 3 where open && pixelsLeft == 0:
                    open = false
                    sizeChanged = false
                    ended += 1
                    take(flow.updateEnded(now: now))
                    // The client counts what the host sent.
                    if bringsEverything { XCTAssertNil(flow.picture, "\(note): the picture came and is still awaited") }
                case 4 where ended > 0:
                    ended -= 1
                    take(flow.updateFinished(now: now))
                case 5 where timerArmed:
                    timerArmed = false
                    take(flow.timerFired(now: now))
                case 6 where open && generator.below(4) == 0:
                    // A change of size inside an update. What the update
                    // still brings is nothing, a part of the new picture, or
                    // all of it.
                    area = 64 + generator.below(4_000)
                    switch generator.below(3) {
                    case 0: pixelsLeft = 0
                    case 1: pixelsLeft = 1 + generator.below(area - 1)
                    default: pixelsLeft = area
                    }
                    bringsEverything = pixelsLeft == area
                    fullForPicture = 0
                    counted = 0
                    sizeChanged = true
                    take(flow.resized(extended: false, area: area, now: now))
                default:
                    continue
                }
                steps += 1
                let toEnd = flow.inPipeline > 0 || !onTheWay.isEmpty
                let alive = !holds.isEmpty || timerArmed || toEnd
                XCTAssertTrue(alive, "\(note): nothing outstanding, nothing owed, nothing to end")
                // Between updates the host holds a request, or one is owed
                // for a reason that ends by itself.
                if !open, onTheWay.isEmpty {
                    XCTAssertTrue(!holds.isEmpty || timerArmed || (flow.owed && ended > 0), note)
                }
                // Owed means held back, and held back for one of the two
                // reasons that end by themselves.
                if flow.owed { XCTAssertTrue(timerArmed || flow.inPipeline >= 2, note) }
                // While a picture is awaited only a request for everything can
                // be owed.
                if flow.picture != nil, flow.owed { XCTAssertTrue(flow.fullRequestOwed, note) }
                // A request for everything that is owed leaves when the open
                // update ends, with the next request, or at the next header
                // when the count is full.
                if flow.fullRequestOwed { XCTAssertTrue(open || flow.owed || flow.outstanding == 2, note) }
                XCTAssertLessThanOrEqual(flow.outstanding, 2, note)
                XCTAssertEqual(flow.mode, .requests)
                if !alive { return steps }
            }
        }
        return steps
    }

    // MARK: Continuous updates

    private func continuous() -> FlowController {
        var flow = FlowController()
        _ = flow.started(area: area, now: 0)
        _ = flow.serverFenceSeen()
        _ = flow.endOfContinuousUpdates(now: 0)
        XCTAssertEqual(flow.mode, .continuous)
        return flow
    }

    func testTheSwitchNeedsBothAFenceAndTheAnnouncement() {
        // A fence alone.
        var flow = FlowController()
        _ = flow.started(area: area, now: 0)
        XCTAssertEqual(flow.serverFenceSeen(), [])
        XCTAssertEqual(flow.serverFenceSeen(), [])
        XCTAssertEqual(flow.mode, .requests)
        // Then the announcement: now, and once.
        XCTAssertEqual(flow.endOfContinuousUpdates(now: 0), [.enableContinuous])
        XCTAssertEqual(flow.mode, .continuous)
        XCTAssertEqual(flow.serverFenceSeen(), [])

        // The announcement alone, and then a fence.
        var other = FlowController()
        _ = other.started(area: area, now: 0)
        XCTAssertEqual(other.endOfContinuousUpdates(now: 0), [])
        XCTAssertEqual(other.mode, .requests)
        XCTAssertEqual(other.serverFenceSeen(), [.enableContinuous])
        XCTAssertEqual(other.mode, .continuous)

        // Without either, a connection never leaves request mode: nothing
        // else leads there.
        var plain = FlowController()
        _ = plain.started(area: area, now: 0)
        _ = plain.updateHeaderArrived(now: 20 * millisecond)
        _ = plain.readerPaused(now: 21 * millisecond)
        _ = plain.resized(extended: true, area: area, now: 22 * millisecond)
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
        XCTAssertEqual(flow.resized(extended: true, area: area, now: now), [.enableContinuous])
        XCTAssertEqual(flow.resized(extended: false, area: area, now: now), [.enableContinuous, .request(incremental: false)])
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
        XCTAssertEqual(flow.resized(extended: true, area: area, now: now), [])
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
        _ = plain.started(area: area, now: 0)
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
        _ = flow.started(area: area, now: 0)
        _ = flow.serverFenceSeen()
        _ = flow.endOfContinuousUpdates(now: 0)
        XCTAssertEqual(flow.updateHeaderArrived(now: 1), [])
        XCTAssertEqual(flow.readerPaused(now: 1), [])
        XCTAssertEqual(flow.updateHeaderArrived(now: 2), [])
        XCTAssertEqual(flow.updateHeaderArrived(now: 3), [.disableContinuous])

        var paused = FlowController(limits: limits { $0.continuousUpdatesAhead = 3; $0.continuousUpdatesAheadWhenPaused = 2 })
        _ = paused.started(area: area, now: 0)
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
