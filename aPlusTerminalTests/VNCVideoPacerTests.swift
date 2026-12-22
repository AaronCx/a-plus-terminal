#if MESHYY
import XCTest
@testable import aPlusTerminal

private extension VNCVideoPacer {
    /// One whole refresh, in which nothing keeps the drawing waiting.
    mutating func choose(at now: TimeInterval, refresh: TimeInterval = 1.0 / 60) -> Choice {
        refreshBegins()
        return take(at: now, refresh: refresh)
    }
}

/// Which picture goes out at which refresh, with both clocks made here: the
/// host's 60 pictures a second against the phone's 60 refreshes.
final class VNCVideoPacerTests: XCTestCase {
    private static let refresh = 1.0 / 60

    /// The same numbers in every run.
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    private struct Run {
        var shown: [Int] = []
        var dropped = 0
        var doubled = 0
        /// How long each shown picture had waited.
        var waits: [TimeInterval] = []
        /// What showing the newest at every refresh would have dropped and
        /// doubled.
        var newestDropped = 0
        var newestDoubled = 0
    }

    /// Pictures at `rate` a second, up to `jitter` late each, never out of
    /// order, from `phase` of a refresh on.
    private func arrivals(rate: Double, seconds: Double, phase: Double, jitter: TimeInterval,
                          seed: UInt64) -> [TimeInterval] {
        var random = Random(state: seed)
        var last = 0.0
        return (0..<Int(rate * seconds)).map { index in
            last = max(last, (Double(index) + phase) / rate + Double.random(in: 0...max(jitter, .ulpOfOne), using: &random))
            return last
        }
    }

    /// `link`: how many refreshes a second there are.
    private func run(_ arrivals: [TimeInterval], seconds: Double, link: Double = 60) -> Run {
        var pacer = VNCVideoPacer<Int>()
        var result = Run()
        var next = 0
        for tick in 0..<Int(seconds * link) {
            let now = Double(tick) / link
            var came = 0
            while next < arrivals.count, arrivals[next] <= now {
                result.dropped += pacer.add(next, at: arrivals[next])
                next += 1
                came += 1
            }
            if next > 0 {
                result.newestDropped += max(0, came - 1)
                result.newestDoubled += came == 0 ? 1 : 0
            }
            let choice = pacer.choose(at: now, refresh: 1 / link)
            result.dropped += choice.dropped
            result.doubled += choice.doubled
            if let picture = choice.next {
                result.shown.append(picture.picture)
                result.waits.append(now - picture.arrivedAt)
            }
        }
        return result
    }

    /// Two clocks at the same speed: whatever the phase between them, every
    /// picture is shown once, in the critical phase too, where a picture
    /// comes now just before a refresh and now just after it.
    func testEqualClocksShowEveryPictureOnceAtEveryPhase() {
        var worst = 0
        for step in 0..<16 {
            let made = arrivals(rate: 60, seconds: 60, phase: Double(step) / 16, jitter: 0.003, seed: UInt64(step))
            let result = run(made, seconds: 60)
            XCTAssertLessThanOrEqual(result.dropped, 1, "phase \(step)")
            XCTAssertLessThanOrEqual(result.doubled, 1, "phase \(step)")
            XCTAssertEqual(result.shown, result.shown.sorted(), "never backwards")
            worst = max(worst, result.newestDoubled)
        }
        XCTAssertGreaterThan(worst, 300, "the control: these arrivals make the newest-picture rule stutter")
    }

    /// The clocks drift past each other: one picture for each whole refresh
    /// they have moved apart, and no more. A picture too many each time for
    /// a fast host, one too few for a slow one.
    func testDriftOverAMinuteCostsOnePictureForEachRefreshOfIt() {
        for rate in [59.94, 59.99, 60.01, 60.06] {
            let refreshes = abs(rate - 60) * 60
            var stutters = 0
            for seed in 0..<6 as Range<UInt64> {
                let made = arrivals(rate: rate, seconds: 60, phase: Double(seed) / 6, jitter: 0.004, seed: seed)
                let result = run(made, seconds: 60)
                let label = "\(rate) a second, seed \(seed): \(result.dropped) dropped, \(result.doubled) doubled"
                XCTAssertLessThanOrEqual(Double(result.dropped + result.doubled), refreshes.rounded(.up) + 1, label)
                XCTAssertEqual(result.shown, result.shown.sorted(), label)
                stutters += result.newestDropped + result.newestDoubled
            }
            XCTAssertGreaterThan(stutters, 300, "the control, \(rate) a second: the newest-picture rule stutters")
        }
    }

    /// Smoothness costs delay, and no more of it than needed: the mean wait
    /// stays near one refresh, and a picture never waits for three.
    func testWaitingStaysShort() {
        for rate in [59.94, 60, 60.06] {
            for step in 0..<4 {
                let result = run(arrivals(rate: rate, seconds: 60, phase: Double(step) / 4, jitter: 0.004, seed: 7),
                                 seconds: 60)
                let mean = result.waits.reduce(0, +) / Double(result.waits.count)
                XCTAssertLessThan(mean, 0.020, "\(rate) a second, phase \(step)")
                XCTAssertLessThan(result.waits.max() ?? 1, 3 * Self.refresh, "\(rate) a second, phase \(step)")
            }
        }
    }

    /// Half the rate: every picture is shown, for two refreshes each.
    func testThirtyASecondIsShownEvenly() {
        let result = run(arrivals(rate: 30, seconds: 10, phase: 0.5, jitter: 0.002, seed: 3), seconds: 10)
        XCTAssertEqual(result.dropped, 0)
        XCTAssertEqual(result.shown.count, 300, accuracy: 1)
        XCTAssertEqual(result.doubled, 299, accuracy: 2, "the second refresh of each")
    }

    /// Low Power Mode holds the link at 30 while pictures come at 60: every
    /// second one is shown, whatever the phase and the jitter, and never the
    /// third and then the very next.
    func testALinkHeldAtThirtyMovesByTwoPicturesEachTime() {
        for rate in [59.94, 60, 60.06] {
            for step in 0..<16 {
                let made = arrivals(rate: rate, seconds: 60, phase: Double(step) / 16, jitter: 0.004, seed: UInt64(step))
                let result = run(made, seconds: 60, link: 30)
                let steps = zip(result.shown.dropFirst(), result.shown).map { $0 - $1 }
                let label = "\(rate) a second, phase \(step)"
                let hops = zip(steps, steps.dropFirst()).filter { $0 == 3 && $1 == 1 }.count
                XCTAssertEqual(hops, 0, "\(label): by three and then by one")
                XCTAssertLessThanOrEqual(steps.filter { $0 != 2 }.count, 4, label)
                XCTAssertLessThanOrEqual(result.doubled, 3, label)
                XCTAssertLessThan(result.waits.max() ?? 1, 3.0 / 30, label)
                XCTAssertGreaterThanOrEqual(result.shown.last ?? 0, made.count - 6, "\(label): it keeps up")
            }
        }
    }

    /// The mode goes on and off while video runs, and the picture that comes
    /// last, before the host has nothing more to send, is shown.
    func testTheLinkMayChangeItsSpeedAndTheLastPictureIsShown() {
        for last in 200...203 {
            let made = Array(arrivals(rate: 60, seconds: 10, phase: 0.4, jitter: 0.003, seed: 5).prefix(last))
            var pacer = VNCVideoPacer<Int>()
            var shown: [Int] = [], next = 0, now = 0.0, link = 60.0
            while now < 6 {
                if now >= 1, now < 2.5 { link = 30 } else { link = 60 }
                now += 1 / link
                while next < made.count, made[next] <= now {
                    _ = pacer.add(next, at: made[next])
                    next += 1
                }
                if let picture = pacer.choose(at: now, refresh: 1 / link).next { shown.append(picture.picture) }
            }
            XCTAssertEqual(shown.last, last - 1, "the last one")
            XCTAssertTrue(pacer.waiting.isEmpty)
            let steps = zip(shown.dropFirst(), shown).map { $0 - $1 }
            XCTAssertEqual(steps.filter { $0 > 2 }.count, 0, "\(steps)")
            XCTAssertLessThanOrEqual(zip(steps, steps.dropFirst()).filter { $0 != $1 }.count, 6, "\(steps)")
        }
    }

    /// At 30 a slower stream is not thinned out: each of its pictures is
    /// shown.
    func testALinkHeldAtThirtyShowsEveryPictureOfASlowStream() {
        for rate in [15.0, 24, 30] {
            let made = arrivals(rate: rate, seconds: 20, phase: 0.5, jitter: 0.004, seed: 2)
            let result = run(made, seconds: 20, link: 30)
            XCTAssertLessThanOrEqual(result.dropped, 1, "\(rate) a second")
            XCTAssertEqual(result.shown.count, made.count, accuracy: 3, "\(rate) a second")
        }
    }

    /// Sixty refreshes a second never leave one out because pictures came in
    /// a bunch.
    func testABunchOfPicturesDoesNotHalveTheRate() {
        var made = arrivals(rate: 60, seconds: 10, phase: 0.5, jitter: 0.003, seed: 4)
        for index in 300..<308 { made[index] = made[308] }
        let result = run(made, seconds: 10)
        XCTAssertLessThanOrEqual(result.dropped, 8)
        XCTAssertGreaterThanOrEqual(result.shown.count, made.count - 9)
    }

    /// Everything that was held up comes at once: the two newest are shown,
    /// the older first, and the others are counted.
    func testABurstLeavesTheTwoNewest() {
        var pacer = VNCVideoPacer<Int>()
        let dropped = (0..<5).map { pacer.add($0, at: 1) }
        XCTAssertEqual(dropped, [0, 0, 1, 1, 1])
        XCTAssertEqual(pacer.waiting.map(\.picture), [3, 4])
        XCTAssertEqual(pacer.choose(at: 1.001).next?.picture, 3)
        XCTAssertEqual(pacer.choose(at: 1.018).next?.picture, 4)
        XCTAssertNil(pacer.choose(at: 1.035).next)
    }

    /// Late pictures double the one before them. A host that had nothing to
    /// send for a while stuttered nowhere.
    func testAShortGapIsAStutterAndALongOneIsAPause() {
        var pacer = VNCVideoPacer<Int>()
        XCTAssertNil(pacer.choose(at: 0).next)
        XCTAssertEqual(pacer.add(0, at: 0.001), 0)
        XCTAssertEqual(pacer.choose(at: 0.017).doubled, 0, "nothing was on the screen before the first")
        for tick in 2...4 { XCTAssertNil(pacer.choose(at: Double(tick) * Self.refresh).next) }
        _ = pacer.add(1, at: 0.07)
        let late = pacer.choose(at: 5 * Self.refresh)
        XCTAssertEqual(late.next?.picture, 1)
        XCTAssertEqual(late.doubled, 3)
        for tick in 6...20 { XCTAssertNil(pacer.choose(at: Double(tick) * Self.refresh).next) }
        _ = pacer.add(2, at: 0.345)
        let resumed = pacer.choose(at: 21 * Self.refresh)
        XCTAssertEqual(resumed.next?.picture, 2)
        XCTAssertEqual(resumed.doubled, 0)
    }

    /// One long hold-up leaves a spare picture and with it a refresh of
    /// delay. After a second in which it was never needed it goes.
    func testASpareNobodyNeedsIsLetGoAfterASecond() {
        var pacer = VNCVideoPacer<Int>()
        var dropped = 0
        var waits: [TimeInterval] = []
        _ = pacer.add(0, at: 0)
        for tick in 1...90 {
            let now = Double(tick) * Self.refresh
            // Every picture is there half a refresh early.
            dropped += pacer.add(tick, at: now - Self.refresh / 2)
            let choice = pacer.choose(at: now)
            dropped += choice.dropped
            waits.append(now - (choice.next?.arrivedAt ?? 0))
        }
        XCTAssertEqual(dropped, 1)
        XCTAssertGreaterThan(waits[30], Self.refresh, "with the spare one")
        XCTAssertLessThan(waits[80], Self.refresh, "without it")
    }

    /// No drawable was free: the picture is not lost, and goes out at the
    /// next refresh, before the one that came after it.
    func testAPictureThatCouldNotBeDrawnWaits() throws {
        var pacer = VNCVideoPacer<Int>()
        _ = pacer.add(0, at: 0)
        let first = try XCTUnwrap(pacer.choose(at: 0.01).next)
        XCTAssertEqual(pacer.putBack(first), 0)
        _ = pacer.add(1, at: 0.02)
        let again = pacer.choose(at: 0.027)
        XCTAssertEqual(again.next?.picture, 0)
        XCTAssertEqual(again.next?.arrivedAt, 0, "it waited since it came")
        XCTAssertEqual(again.doubled, 1, "the refresh without it showed the one before")
        // Two newer ones came meanwhile: then it is too old.
        _ = pacer.add(2, at: 0.03)
        XCTAssertEqual(pacer.putBack(try XCTUnwrap(again.next)), 1)
        XCTAssertEqual(pacer.waiting.map(\.picture), [1, 2])
    }
}

private func XCTAssertEqual(_ value: Int, _ wanted: Int, accuracy: Int, _ message: String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThanOrEqual(abs(value - wanted), accuracy, "\(value), not \(wanted). \(message)", file: file, line: line)
}
#endif
