#if MESHYY
import RemoteCore
import XCTest
@testable import aPlusTerminal

private extension VNCVideoPacer {
    /// One whole refresh, in which nothing keeps the drawing waiting.
    mutating func choose(at now: TimeInterval, refresh: TimeInterval = 1.0 / 60) -> Choice {
        refreshBegins()
        return take(at: now, refresh: refresh)
    }

    /// A picture of 1920 by 1080 that the host took at `host`. Nil: it does
    /// not say.
    mutating func add(_ picture: Picture, host: TimeInterval?, stream: Int = 1, byteCount: Int = 1920 * 1080 * 3,
                      at now: TimeInterval) -> Int {
        add(picture, hostTime: host.map { .init(stream: stream, seconds: $0) }, byteCount: byteCount, at: now)
    }
}

/// Which picture goes out at which refresh, with both clocks and the network
/// between them made here: the host's 60 pictures a second against the phone's
/// 60 refreshes.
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
        /// Both, in the first second.
        var atTheStart = 0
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

    /// `rate`: how many pictures a second the host takes, evenly. Nil: it does
    /// not say when. `link`: how many refreshes a second there are.
    private func run(_ arrivals: [TimeInterval], rate: Double?, seconds: Double, link: Double = 60) -> Run {
        var pacer = VNCVideoPacer<Int>()
        var result = Run()
        var next = 0
        for tick in 0..<Int(seconds * link) {
            let now = Double(tick) / link
            var came = 0
            while next < arrivals.count, arrivals[next] <= now {
                result.dropped += pacer.add(next, host: rate.map { Double(next) / $0 }, at: arrivals[next])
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
            if now < 1 { result.atTheStart = result.dropped + result.doubled }
            if let picture = choice.next {
                result.shown.append(picture.picture)
                result.waits.append(now - picture.arrivedAt)
            }
        }
        return result
    }

    /// Two clocks at the same speed: whatever the phase between them, every
    /// picture is shown once, in the critical phase too, where a picture
    /// comes now just before a refresh and now just after it. Also when the
    /// host does not say when it took them.
    func testEqualClocksShowEveryPictureOnceAtEveryPhase() {
        var worst = 0
        for rate in [60, nil] as [Double?] {
            for step in 0..<16 {
                let made = arrivals(rate: 60, seconds: 60, phase: Double(step) / 16, jitter: 0.003, seed: UInt64(step))
                let result = run(made, rate: rate, seconds: 60)
                XCTAssertLessThanOrEqual(result.dropped, 1, "phase \(step)")
                XCTAssertLessThanOrEqual(result.doubled, 1, "phase \(step)")
                XCTAssertEqual(result.shown, result.shown.sorted(), "never backwards")
                worst = max(worst, result.newestDoubled)
            }
        }
        XCTAssertGreaterThan(worst, 300, "the control: these arrivals make the newest-picture rule stutter")
    }

    /// The clocks drift past each other: one picture for each whole refresh
    /// they have moved apart, and no more. A picture too many each time for
    /// a fast host, one too few for a slow one. In the first second the pacer
    /// does not know yet how late the pictures come, and may be wrong once.
    func testDriftOverAMinuteCostsOnePictureForEachRefreshOfIt() {
        for rate in [59.94, 59.99, 60.01, 60.06] {
            let refreshes = abs(rate - 60) * 60
            var stutters = 0
            for seed in 0..<6 as Range<UInt64> {
                let made = arrivals(rate: rate, seconds: 60, phase: Double(seed) / 6, jitter: 0.004, seed: seed)
                let result = run(made, rate: rate, seconds: 60)
                let label = "\(rate) a second, seed \(seed): \(result.dropped) dropped, \(result.doubled) doubled"
                let later = result.dropped + result.doubled - result.atTheStart
                XCTAssertLessThanOrEqual(Double(later), refreshes.rounded(.up), label)
                XCTAssertLessThanOrEqual(result.atTheStart, 3, label)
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
                                 rate: rate, seconds: 60)
                let mean = result.waits.reduce(0, +) / Double(result.waits.count)
                XCTAssertLessThan(mean, 0.020, "\(rate) a second, phase \(step)")
                XCTAssertLessThan(result.waits.max() ?? 1, 3 * Self.refresh, "\(rate) a second, phase \(step)")
            }
        }
    }

    /// Half the rate: every picture is shown, for two refreshes each.
    func testThirtyASecondIsShownEvenly() {
        let result = run(arrivals(rate: 30, seconds: 10, phase: 0.5, jitter: 0.002, seed: 3), rate: 30, seconds: 10)
        XCTAssertEqual(result.dropped, 0)
        XCTAssertEqual(result.shown.count, 300, accuracy: 1)
        XCTAssertEqual(result.doubled, 299, accuracy: 2, "the second refresh of each")
    }

    /// Low Power Mode holds the link at 30 while pictures come at 60: every
    /// second one is shown, whatever the phase and the jitter, and never the
    /// third and then the very next. A host whose clock runs apart costs one
    /// step of three, or of one, for each picture it is ahead or behind. (Up to
    /// build 83 it was one of four for every two of them.)
    func testALinkHeldAtThirtyMovesByTwoPicturesEachTime() {
        for rate in [59.94, 60, 60.06] {
            for step in 0..<16 {
                let made = arrivals(rate: rate, seconds: 60, phase: Double(step) / 16, jitter: 0.004, seed: UInt64(step))
                let result = run(made, rate: rate, seconds: 60, link: 30)
                let steps = zip(result.shown.dropFirst(), result.shown).map { $0 - $1 }
                let label = "\(rate) a second, phase \(step)"
                let hops = zip(steps, steps.dropFirst()).filter { $0 == 3 && $1 == 1 }.count
                XCTAssertEqual(hops, 0, "\(label): by three and then by one")
                XCTAssertLessThanOrEqual(steps.filter { $0 != 2 }.count, 1 + Int((abs(rate - 60) * 60).rounded(.up)), label)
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
                    _ = pacer.add(next, host: Double(next) / 60, at: made[next])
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
            let result = run(made, rate: rate, seconds: 20, link: 30)
            XCTAssertLessThanOrEqual(result.dropped, 1, "\(rate) a second")
            XCTAssertEqual(result.shown.count, made.count, accuracy: 3, "\(rate) a second")
        }
    }

    /// Sixty refreshes a second never leave one out because pictures came in
    /// a bunch.
    func testABunchOfPicturesDoesNotHalveTheRate() {
        var made = arrivals(rate: 60, seconds: 10, phase: 0.5, jitter: 0.003, seed: 4)
        for index in 300..<308 { made[index] = made[308] }
        let result = run(made, rate: 60, seconds: 10)
        XCTAssertLessThanOrEqual(result.dropped, 8)
        XCTAssertGreaterThanOrEqual(result.shown.count, made.count - 9)
    }

    /// Everything that was held up comes at once, again and again: once that is
    /// known, each picture is shown in its turn. Up to build 83 the two newest
    /// were, and the rest was lost.
    func testABurstIsShownPictureByPicture() {
        var pacer = VNCVideoPacer<Int>()
        var shown: [Int] = [], dropped = 0
        for tick in 0..<120 {
            let now = Double(tick) * Self.refresh
            // Five come with every fifth.
            for index in tick - 4...tick where tick % 5 == 4 {
                dropped += pacer.add(index, host: Double(index) / 60, at: now)
            }
            let choice = pacer.choose(at: now)
            dropped += choice.dropped
            if let next = choice.next { shown.append(next.picture) }
        }
        XCTAssertLessThanOrEqual(dropped, 4, "the first time it is not known")
        let steps = zip(shown.dropFirst(), shown).map { $0 - $1 }
        XCTAssertEqual(steps.suffix(99), ArraySlice(repeating: 1, count: 99), "one after the other")
    }

    /// Late pictures double the one before them. A host that had nothing to
    /// send for a while stuttered nowhere.
    func testAShortGapIsAStutterAndALongOneIsAPause() {
        var pacer = VNCVideoPacer<Int>()
        XCTAssertNil(pacer.choose(at: 0).next)
        XCTAssertEqual(pacer.add(0, host: 0, at: 0.001), 0)
        XCTAssertEqual(pacer.choose(at: 0.017).doubled, 0, "nothing was on the screen before the first")
        for tick in 2...4 { XCTAssertNil(pacer.choose(at: Double(tick) * Self.refresh).next) }
        _ = pacer.add(1, host: 0.066, at: 0.07)
        let late = pacer.choose(at: 5 * Self.refresh)
        XCTAssertEqual(late.next?.picture, 1)
        XCTAssertEqual(late.doubled, 3)
        for tick in 6...20 { XCTAssertNil(pacer.choose(at: Double(tick) * Self.refresh).next) }
        _ = pacer.add(2, host: 0.34, at: 0.345)
        let resumed = pacer.choose(at: 21 * Self.refresh)
        XCTAssertEqual(resumed.next?.picture, 2)
        XCTAssertEqual(resumed.doubled, 0)
        // The host went on, and the network did not: that is no pause.
        for tick in 22...33 { XCTAssertNil(pacer.choose(at: Double(tick) * Self.refresh).next) }
        _ = pacer.add(3, host: 0.36, at: 0.56)
        let held = pacer.choose(at: 34 * Self.refresh)
        XCTAssertEqual(held.next?.picture, 3)
        XCTAssertEqual(held.doubled, 12)
    }

    /// No drawable was free: the picture is not lost, and goes out at the
    /// next refresh, unless a newer one is due by then. Up to build 83 the
    /// newer one waited behind it, and every one after that was a refresh
    /// later.
    func testAPictureThatCouldNotBeDrawnWaits() throws {
        var pacer = VNCVideoPacer<Int>()
        _ = pacer.add(0, host: 0, at: 0)
        let first = try XCTUnwrap(pacer.choose(at: 0.01).next)
        XCTAssertEqual(pacer.putBack(first), 0)
        XCTAssertEqual(pacer.waiting.map(\.picture), [0])
        // The host took the next one two refreshes later.
        _ = pacer.add(1, host: 2 * Self.refresh, at: 2 * Self.refresh)
        let again = pacer.choose(at: 0.01 + Self.refresh)
        XCTAssertEqual(again.next?.picture, 0)
        XCTAssertEqual(again.next?.arrivedAt, 0, "it waited since it came")
        XCTAssertEqual(again.doubled, 0, "nothing was on the screen before it")
        let second = pacer.choose(at: 0.01 + 2 * Self.refresh)
        XCTAssertEqual(second.next?.picture, 1)
        XCTAssertEqual(pacer.putBack(try XCTUnwrap(second.next)), 0)
        _ = pacer.add(2, host: 3 * Self.refresh, at: 3 * Self.refresh)
        let third = pacer.choose(at: 0.01 + 3 * Self.refresh)
        XCTAssertEqual(third.next?.picture, 2, "it is due now")
        XCTAssertEqual(third.dropped, 1, "and the one before it is late")
        XCTAssertEqual(third.doubled, 1, "the refresh without a drawing showed the first once more")
        XCTAssertTrue(pacer.waiting.isEmpty)
    }

    // MARK: The network

    /// Pictures the host took, and when each of them came.
    private struct Scene {
        var name: String
        var pictures: [(host: TimeInterval, at: TimeInterval)] = []
        var byteCount = 1920 * 1080 * 3
    }

    /// What a person saw of one.
    private struct Seen {
        var shown: [(host: TimeInterval, arrived: TimeInterval, at: TimeInterval)] = []
        var dropped = 0
        var share = 0.0
        /// The steps on the glass against the host's: the root of the mean
        /// square of the difference, in seconds.
        var uneven = 0.0
        /// How often the glass stood for more than 50 ms though the host had
        /// something, in a minute.
        var stands = 0.0
        /// From its arrival to its refresh, at the median.
        var wait = 0.0
        /// How far the glass was behind the quickest way, at the most.
        var mostBehind = 0.0
        var mostWaiting = 0
        var mostBytes = 0
    }

    /// The host's refreshes at which it takes a picture: after `step` of them
    /// the next.
    private func host(_ seconds: Double, step: () -> Int = { 1 }) -> [TimeInterval] {
        var refresh = 0
        var times: [TimeInterval] = []
        while refresh < Int(seconds * 60) {
            times.append(Double(refresh) / 60)
            refresh += step()
        }
        return times
    }

    /// Every picture is `late` by so much, and none overtakes another.
    private func scene(_ name: String, _ hosts: [TimeInterval], drift: Double = 0,
                       late: (TimeInterval) -> TimeInterval) -> Scene {
        var last = 0.0
        return Scene(name: name, pictures: hosts.map { host in
            last = max(last + 0.0004, 1 + host * (1 + drift) + late(host))
            return (host, last)
        })
    }

    /// The jitter of a good network.
    private func jitter(_ width: TimeInterval, _ random: inout Random) -> TimeInterval {
        // Half a bell curve.
        let one = Double.random(in: .ulpOfOne...1, using: &random), other = Double.random(in: 0...1, using: &random)
        return abs((-2 * log(one)).squareRoot() * cos(2 * .pi * other)) * width
    }

    private func tail(_ mean: TimeInterval, _ random: inout Random) -> TimeInterval {
        -mean * log(Double.random(in: .ulpOfOne...1, using: &random))
    }

    /// A network that lets nothing through for about `length`, again and again
    /// after `every`, and then everything at once.
    private func pauses(_ seconds: Double, length: TimeInterval = 0.09, every: [TimeInterval] = [0.11, 0.21],
                        _ random: inout Random) -> (TimeInterval) -> TimeInterval {
        var all: [ClosedRange<TimeInterval>] = []
        var time = Double.random(in: 0...0.2, using: &random)
        while time < seconds {
            let end = time + length * Double.random(in: 0.75...1.25, using: &random)
            all.append(time...end)
            time = end + every.randomElement(using: &random)!
        }
        return { host in all.first { $0.contains(host) }.map { $0.upperBound - host } ?? 0 }
    }

    /// `misses`: whether the main thread is too busy for this refresh.
    /// `restart`: from here on the host's pictures are a new stream, which
    /// counts from 0.
    private func play(_ scene: Scene, link: Double = 60, phase: Double = 0.3, restart: TimeInterval = .infinity,
                      misses: (Int) -> Bool = { _ in false }) -> Seen {
        var pacer = VNCVideoPacer<Int>()
        var seen = Seen()
        var next = 0
        let first = scene.pictures[0].at, last = scene.pictures[scene.pictures.count - 1].at
        for tick in 0..<Int((last - first + 0.5) * link) {
            let now = first + (Double(tick) + phase) / link
            if misses(tick) { continue }
            while next < scene.pictures.count, scene.pictures[next].at <= now {
                let (host, at) = scene.pictures[next], isNew = host >= restart
                seen.dropped += pacer.add(next, host: isNew ? host - restart : host, stream: isNew ? 2 : 1,
                                          byteCount: scene.byteCount, at: at)
                next += 1
                seen.mostWaiting = max(seen.mostWaiting, pacer.waiting.count)
                seen.mostBytes = max(seen.mostBytes, pacer.waiting.reduce(0) { $0 + $1.byteCount })
            }
            let choice = pacer.choose(at: now, refresh: 1 / link)
            seen.dropped += choice.dropped
            if let next = choice.next { seen.shown.append((scene.pictures[next.picture].host, next.arrivedAt, now)) }
        }
        let steps = zip(seen.shown.dropFirst(), seen.shown).map { ($0.at - $1.at, $0.host - $1.host) }
        let moving = steps.filter { abs($0.1) < 0.15 }
        seen.share = Double(seen.shown.count) / Double(scene.pictures.count)
        seen.uneven = (moving.reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } / Double(max(1, moving.count))).squareRoot()
        seen.stands = Double(steps.filter { $0.0 > 0.055 && abs($0.1) < 0.05 }.count) * 60 / (last - first)
        seen.wait = seen.shown.map { $0.at - $0.arrived }.sorted()[seen.shown.count / 2]
        let quickest = scene.pictures.map { $0.at - $0.host }.min() ?? 0
        seen.mostBehind = seen.shown.map { $0.at - $0.host }.max()! - quickest
        return seen
    }

    /// The ways a home network was seen to be uneven in, and a busy Mac. The
    /// rule of build 83 showed 73 to 95 of 100 pictures of them, and was off by
    /// 8 to 12 ms from one to the next.
    private func unevenScenes(seed: UInt64, seconds: Double = 40) -> [Scene] {
        var random = Random(state: seed)
        let held = pauses(seconds, &random)
        let short = pauses(seconds, length: 0.07, every: [0.2], &random)
        let desktop = host(seconds) { Bool.random(using: &random) ? 1 : 2 }
        let some = host(seconds).filter { ($0 * 0.7).truncatingRemainder(dividingBy: 1) >= 0.12 }
        return [
            scene("pauses of 90 ms", host(seconds)) { held($0) + jitter(0.004, &random) },
            scene("uneven by 15 ms", host(seconds)) { _ in tail(0.015, &random) },
            scene("a desktop at 40 a second", desktop) { _ in tail(0.012, &random) },
            scene("a desktop at 40 a second, pauses of 90 ms", desktop) { held($0) + jitter(0.004, &random) },
            scene("170 ms lost every 1.4 s, pauses of 70 ms", some) { short($0) + jitter(0.004, &random) },
        ]
    }

    /// On an uneven way nearly every picture is shown, and with the host's own
    /// steps.
    func testAnUnevenNetworkIsEvenOnTheGlass() {
        for seed in 1...3 as ClosedRange<UInt64> {
            for scene in unevenScenes(seed: seed) {
                for phase in [0.05, 0.3, 0.55, 0.8] {
                    let seen = play(scene, phase: phase)
                    let label = "\(scene.name), seed \(seed), phase \(phase): \(seen.share), \(seen.uneven), \(seen.stands)"
                    XCTAssertGreaterThan(seen.share, 0.985, label)
                    XCTAssertLessThan(seen.uneven, 0.003, label)
                    XCTAssertLessThan(seen.stands, 4, label)
                    XCTAssertEqual(seen.shown.map(\.host), seen.shown.map(\.host).sorted(), "\(label): never backwards")
                    XCTAssertEqual(seen.shown.count + seen.dropped, scene.pictures.count, "\(label): each is counted once")
                }
            }
        }
    }

    /// Whoever controls a Mac feels the delay. On a quiet way there is no more
    /// of it than the refreshes themselves cost.
    func testAQuietNetworkCostsNoDelay() {
        for link in [60.0, 120] {
            var waits: [TimeInterval] = []
            for step in 0..<16 {
                var random = Random(state: UInt64(step))
                let quiet = scene("quiet", host(20)) { _ in jitter(0.003, &random) }
                let seen = play(quiet, link: link, phase: Double(step) / 16)
                XCTAssertGreaterThan(seen.share, 0.997, "\(link), phase \(step)")
                XCTAssertLessThan(seen.uneven, 0.001, "\(link), phase \(step)")
                XCTAssertLessThan(seen.wait, 0.025, "\(link), phase \(step)")
                waits.append(seen.wait)
            }
            // The rule of build 83: 16 ms at 60.
            XCTAssertLessThan(waits.reduce(0, +) / 16, 0.018, "\(link)")
        }
    }

    /// How far the glass is behind the quickest way, in each half second.
    private func behind(_ seen: Seen, _ scene: Scene) -> [TimeInterval] {
        let quickest = scene.pictures.map { $0.at - $0.host }.min() ?? 0
        var sums: [Int: (TimeInterval, Double)] = [:]
        for one in seen.shown {
            let sum = sums[Int(one.host * 2)] ?? (0, 0)
            sums[Int(one.host * 2)] = (sum.0 + one.at - one.host - quickest, sum.1 + 1)
        }
        return (0..<(sums.keys.max() ?? 0)).map { sums[$0].map { $0.0 / $0.1 } ?? 0 }
    }

    /// The network is bad from 10 to 20 s. The delay is there two seconds
    /// later, holds, and is gone nine seconds after the last pause, by one
    /// refresh at a time and never two of them within half a second.
    func testTheDelayFollowsTheNetwork() {
        for seed in 1...4 as ClosedRange<UInt64> {
            var random = Random(state: seed)
            let held = pauses(40, &random)
            let turning = scene("bad for a while", host(40)) { (10..<20 ~= $0 ? held($0) : 0) + jitter(0.003, &random) }
            let seen = play(turning, phase: Double(seed) / 5)
            let behind = behind(seen, turning)
            XCTAssertLessThan(behind[2..<20].max() ?? 1, 0.032, "quiet: \(behind)")
            XCTAssertGreaterThan(behind[24..<40].min() ?? 0, 0.075, "bad: \(behind)")
            XCTAssertLessThan(behind[58..<78].max() ?? 1, 0.036, "quiet again: \(behind)")
            // On the way back.
            let back = seen.shown.drop { $0.host < 20.2 }
            let skips = zip(back.dropFirst(), back).filter { $0.at - $1.at < ($0.host - $1.host) - 0.008 }
            XCTAssertTrue(skips.allSatisfy { $0.host - $1.host < 2.5 / 60 }, "one refresh at a time")
            XCTAssertTrue(zip(skips.dropFirst(), skips).allSatisfy { $0.0.at - $1.0.at > 0.45 }, "and one now and then")
            XCTAssertGreaterThanOrEqual(skips.count, 4)
        }
    }

    /// The network gets good after ten bad seconds, and from then on hardly
    /// anything moves. The delay is gone within ten seconds all the same: what
    /// is known of the network goes by the clock, and not by how many pictures
    /// came since.
    func testTheDelayGoesBackWhenLittleMoves() {
        let little: [(name: String, moves: (_ refresh: Int) -> Bool)] = [
            ("six letters a second", { $0 % 10 == 0 }),
            ("four letters a second", { $0 % 15 == 0 }),
            ("three letters a second, two pictures each", { [0, 2].contains($0 % 20) }),
            ("a click a second, two pictures each", { [0, 2].contains($0 % 60) }),
            ("a click every two seconds that opens a menu", { $0 % 120 < 5 }),
            ("a drag of 0.3 s every two seconds", { $0 % 120 < 18 }),
        ]
        for (name, moves) in little {
            for seed in 1...4 as ClosedRange<UInt64> {
                var random = Random(state: seed)
                let held = pauses(10, &random)
                let work = scene(name, host(30).filter { $0 < 10 || moves(Int(($0 * 60).rounded())) }) {
                    ($0 < 10 ? held($0) : 0) + jitter(0.003, &random)
                }
                let quickest = work.pictures.map { $0.at - $0.host }.min() ?? 0
                let behind = play(work, phase: Double(seed) / 5).shown.map { ($0.host, $0.at - $0.host - quickest) }
                // A single picture does not wait for all of it.
                XCTAssertGreaterThan(behind.filter { 10..<12 ~= $0.0 }.map(\.1).max() ?? 0, 0.045, "\(name): it was there")
                XCTAssertLessThan(behind.filter { $0.0 >= 20 }.map(\.1).max() ?? 1, 0.036, "\(name), seed \(seed)")
            }
        }
    }

    /// Connected, and at first only a caret blinks, or something else that
    /// brings a picture now and then. After the first second a late one is
    /// chance then too, though only a few came.
    func testOneLatePictureOfACaretBuysNoDelay() {
        for (every, bad, drag) in [(0.5, 1.5, 2.0), (0.5, 2.5, 3), (0.5, 4, 6), (2, 4, 4.5)] {
            for late in [0.06, 0.1, 0.3] {
                var random = Random(state: 19)
                let start = scene("a caret, then a drag", host(12).filter {
                    $0 >= drag || Int(($0 * 60).rounded()) % Int(every * 60) == 0
                }) { ($0 == bad ? late : 0) + jitter(0.003, &random) }
                let seen = play(start), label = "every \(every) s, \(late) s late at \(bad) s"
                let behind = behind(seen, start)
                XCTAssertLessThan(behind[Int(drag * 2)...].max() ?? 1, 0.036, "\(label): \(behind)")
                XCTAssertLessThanOrEqual(seen.dropped, 1, label)
            }
        }
    }

    /// One picture, and the next one seconds later: the delay is a size from
    /// the first on, though there are no three moments yet to choose from.
    func testTheDelayIsASizeWhenHardlyAPictureCame() throws {
        for gap in [0.3, 0.7, 1.1, 2.5, 9, 11, 70] {
            for late in [0, 0.06, 0.25] {
                var pacer = VNCVideoPacer<Int>()
                for index in 0..<5 {
                    let host = Double(index) * gap, at = 1 + host + 0.005 + (index == 0 ? late : 0)
                    XCTAssertEqual(pacer.add(index, host: host, at: at), 0)
                    // It is on its own, so 50 ms later it is out in any case.
                    let shown = (1...5).compactMap { pacer.choose(at: at + Double($0) * Self.refresh).next?.picture }
                    XCTAssertEqual(shown, [index], "gap \(gap), late \(late)")
                    let pace = try XCTUnwrap(pacer.pace), label = "gap \(gap), late \(late), picture \(index): \(pace)"
                    XCTAssertTrue(0...0.13 ~= pace.delay, label)
                    XCTAssertTrue(0...pace.latest ~= pace.lateness, label)
                    XCTAssertLessThan(pace.latest, 0.26, label)
                }
            }
        }
    }

    /// One pause in five seconds is chance. It is seen, and no delay is bought
    /// for it, though it was 300 ms long.
    func testARarePauseBuysNoDelay() {
        var random = Random(state: 6)
        let rare = scene("a pause of 300 ms every 5 s", host(40)) {
            max(0, 0.3 - ($0 + 2).truncatingRemainder(dividingBy: 5)) + jitter(0.003, &random)
        }
        let seen = play(rare)
        XCTAssertLessThan(seen.wait, 0.025)
        XCTAssertGreaterThan(seen.share, 0.93)
        // In the seconds without one.
        for (index, behind) in behind(seen, rare).enumerated() where index % 10 < 5 && index > 2 {
            XCTAssertLessThan(behind, 0.04, "half second \(index)")
        }
    }

    /// Mostly the first picture of a stream is a large one, and late. That says
    /// nothing about the network.
    func testALateFirstPictureBuysNoDelay() {
        for late in [0.05, 0.1, 0.3] {
            var random = Random(state: 8)
            let start = scene("late", host(6)) { max(0, late - $0) + jitter(0.003, &random) }
            let behind = behind(play(start), start)
            XCTAssertLessThan(behind[2...].max() ?? 1, 0.045, "\(late) s late: \(behind)")
            XCTAssertLessThan(behind[6...].max() ?? 1, 0.036, "\(late) s late: \(behind)")
        }
    }

    /// The same when a later stream begins, because another display is chosen
    /// or the connection is a new one, however long nothing came before it.
    func testALateFirstPictureOfALaterStreamBuysNoDelay() {
        for gap in [0.3, 2, 30] {
            for late in [0.05, 0.1, 0.3] {
                var random = Random(state: 20)
                let begin = 10 + gap
                let two = scene("two streams", host(begin + 8).filter { $0 < 10 || $0 >= begin }) {
                    ($0 >= begin ? max(0, begin + late - $0) : 0) + jitter(0.003, &random)
                }
                let label = "\(late) s late after \(gap) s"
                let seen = play(two, restart: begin)
                let behind = Array(behind(seen, two)[Int(begin * 2)...])
                XCTAssertGreaterThan(behind.count, 10, label)
                XCTAssertLessThan(behind[2...].max() ?? 1, 0.045, "\(label): \(behind)")
                XCTAssertLessThan(behind[6...].max() ?? 1, 0.036, "\(label): \(behind)")
            }
        }
    }

    /// The price of that: on a bad network the delay has to be found again. It
    /// is there within a second, and costs a few pictures.
    func testALaterStreamFindsItsDelayAgain() {
        for seed in 1...4 as ClosedRange<UInt64> {
            var random = Random(state: seed)
            let held = pauses(21, &random)
            let two = scene("two streams", host(20.3).filter { $0 < 10 || $0 >= 10.3 }) { held($0) + jitter(0.003, &random) }
            let seen = play(two, phase: Double(seed) / 5, restart: 10.3)
            let behind = behind(seen, two)
            XCTAssertGreaterThan(behind[23..<40].min() ?? 0, 0.075, "\(behind)")
            let came = two.pictures.filter { $0.host > 10 }.count, shown = seen.shown.filter { $0.host > 10 }.count
            XCTAssertLessThan(came - shown, 15, "of \(came)")
        }
    }

    /// The host may begin to count anew in the middle of work. While pictures of
    /// the old stream wait, the network is still the same one: nothing is
    /// forgotten, and it costs about one picture.
    func testANewStreamInTheMiddleOfWorkCostsAPicture() {
        var lost = 0, count = 0
        for seed in 1...4 as ClosedRange<UInt64> {
            var random = Random(state: seed)
            let held = pauses(30, &random)
            let work = scene("work", host(30)) { held($0) + jitter(0.003, &random) }
            let usual = play(work).shown.count
            for restart in stride(from: 5, to: 25, by: 0.5) {
                let less = usual - play(work, restart: restart).shown.count
                XCTAssertLessThan(less, 10, "seed \(seed), at \(restart) s")
                lost += less
                count += 1
            }
        }
        XCTAssertLessThan(Double(lost) / Double(count), 1.5)
    }

    /// A picture is taken, a new stream begins, and only then it turns out that
    /// the picture cannot be drawn. It waits in front of the new ones, wherever
    /// the two streams count, and none of those is lost for it.
    func testAPictureThatIsPutBackBeforeANewStream() throws {
        for (old, new) in [(0.0, 0.0), (5_000, 0), (0, 7_000)] {
            var pacer = VNCVideoPacer<Int>()
            var shown: [Int] = []
            for index in 0..<120 {
                let tick = Double(index) * Self.refresh
                let host = index < 60 ? old + tick : new + tick - 1
                // The first of the new stream came early, see below.
                if index != 60 { XCTAssertEqual(pacer.add(index, host: host, stream: index < 60 ? 1 : 2, at: tick + 0.005), 0) }
                let choice = pacer.choose(at: tick + 0.01)
                if index == 59 {
                    XCTAssertEqual(pacer.add(60, host: new, stream: 2, at: tick + 0.011), 0)
                    XCTAssertEqual(pacer.putBack(try XCTUnwrap(choice.next)), 0)
                } else if let next = choice.next {
                    shown.append(next.picture)
                }
            }
            XCTAssertEqual(shown, shown.sorted(), "from \(old) to \(new)")
            XCTAssertGreaterThanOrEqual(shown.count, 119, "from \(old) to \(new)")
            XCTAssertEqual(shown.suffix(60), ArraySlice(60..<120), "from \(old) to \(new)")
        }
    }

    /// Whatever the network does, the glass is no more than 120 ms and a
    /// refresh behind the quickest way, and no more than 100 MB wait. At 3840
    /// by 2160 that is four pictures: the delay is shorter for it, and what
    /// the network holds up for longer than that is lost, no more.
    func testTheDelayAndTheMemoryHaveABound() {
        var random = Random(state: 11)
        let held = pauses(30, length: 0.16, &random)
        for (width, height, share) in [(1920, 1080, 0.83), (2560, 1440, 0.83), (3840, 2160, 0.55), (5120, 2880, 0.4)] {
            var long = scene("pauses of 160 ms", host(30)) { held($0) + jitter(0.004, &random) }
            long.byteCount = width * height * 3
            let seen = play(long)
            XCTAssertLessThanOrEqual(seen.mostBytes, 100_000_000, "\(width) by \(height)")
            XCTAssertLessThanOrEqual(seen.mostWaiting, 9, "\(width) by \(height)")
            XCTAssertGreaterThan(seen.share, share, "\(width) by \(height): \(seen.share)")
            // What a picture waits for: not the network's own delay.
            let waits = seen.shown.map { $0.at - $0.arrived }
            XCTAssertLessThan(waits.max() ?? 1, VNCVideoPacer<Int>.longestDelay + 0.026, "\(width) by \(height)")
        }
        let quiet = scene("quiet", host(20)) { _ in jitter(0.003, &random) }
        var large = quiet
        large.byteCount = 5120 * 2880 * 3
        XCTAssertGreaterThan(play(large).share, 0.997, "a large picture alone costs nothing")

        // The size changes while large ones wait.
        var pacer = VNCVideoPacer<Int>()
        for index in 0..<60 {
            let large = index / 5 % 2 == 0
            _ = pacer.add(index, host: Double(index) / 60, byteCount: (large ? 3840 * 2160 : 1920 * 1080) * 3, at: 1)
            XCTAssertLessThanOrEqual(pacer.waiting.reduce(0) { $0 + $1.byteCount }, 100_000_000, "\(index)")
        }
    }

    /// A picture that comes when a newer one is on the glass is let go, one
    /// that is merely late is shown at once, and two that change places on the
    /// way are shown in the host's order.
    func testNoOlderPictureAfterANewerOne() {
        var pacer = VNCVideoPacer<Int>()
        var shown: [Int?] = []
        for index in 0..<30 {
            let now = Double(index) / 60
            XCTAssertEqual(pacer.add(index, host: now, at: now + 0.001), 0)
            shown.append(pacer.choose(at: now + 0.008).next?.picture)
        }
        XCTAssertEqual(shown, (0..<30).map { $0 })
        XCTAssertEqual(pacer.add(30, host: 28.5 / 60, at: 0.5), 1, "older than what is on the glass")
        XCTAssertTrue(pacer.waiting.isEmpty)
        XCTAssertNil(pacer.choose(at: 0.508).next)
        XCTAssertEqual(pacer.add(31, host: 30.0 / 60, at: 0.52), 0)
        XCTAssertEqual(pacer.choose(at: 0.525).next?.picture, 31, "late, and shown at once")
        XCTAssertEqual(pacer.add(33, host: 33.0 / 60, at: 0.5262), 0)
        XCTAssertEqual(pacer.add(32, host: 32.0 / 60, at: 0.5264), 0)
        XCTAssertEqual(pacer.waiting.map(\.picture), [32, 33])
    }

    /// The host had nothing to send, or the network was gone. The first picture
    /// afterwards waits no longer than the others do, and a single one, such as
    /// a letter that was typed, much less than that.
    func testAfterASilenceNothingIsHeldBackLonger() {
        var random = Random(state: 12)
        let held = pauses(60, &random)
        let work = scene("work and silence", host(60).filter { $0.truncatingRemainder(dividingBy: 3) < 1.5 }) {
            held($0) + jitter(0.003, &random)
        }
        let seen = play(work)
        XCTAssertGreaterThan(seen.share, 0.985)
        XCTAssertLessThan(seen.shown.map { $0.at - $0.arrived }.max() ?? 1, VNCVideoPacer<Int>.longestDelay + 0.026)

        let typing = scene("then letters", host(60).filter { $0 < 10 || Int(($0 * 60).rounded()) % 23 == 0 }) {
            ($0 < 10 ? held($0) : 0) + jitter(0.003, &random)
        }
        let letters = play(typing).shown.filter { $0.host > 11 }
        XCTAssertGreaterThan(letters.count, 120)
        XCTAssertLessThan(letters.map { $0.at - $0.arrived }.max() ?? 1, 0.05 + 2 * Self.refresh,
                          "the delay is 90 ms and more")
    }

    /// Between two pieces of work a few letters are typed, for seven seconds.
    /// What was known of the network then still holds: hardly a picture is lost
    /// when the work goes on.
    func testLettersDoNotPushOutWhatIsKnown() {
        var random = Random(state: 21)
        let held = pauses(160, &random)
        let work = scene("work and letters", host(160).filter {
            $0.truncatingRemainder(dividingBy: 8) < 1 || Int(($0 * 60).rounded()) % 15 == 0
        }) { held($0) + jitter(0.003, &random) }
        let seen = play(work)
        XCTAssertLessThan(seen.dropped, 12, "\(seen.share)")
    }

    /// Between two pieces of work only a caret blinks, for 18 seconds. It is the
    /// time that pushes out what was known, and the delay has to be found again.
    /// That costs two pictures of each piece or a few more: 19 of 1,560 here,
    /// 19 to 52 with 40 other seeds. With a memory of a minute it was 1 here
    /// and 9 at most. But then the delay stayed for up to 36 seconds after the
    /// network got good (testTheDelayGoesBackWhenLittleMoves), and that is worse
    /// for whoever controls a Mac than the last two hundredths of the pictures.
    func testABlinkingCaretDoesNotPushOutWhatIsKnown() {
        var random = Random(state: 18)
        let held = pauses(200, &random)
        let work = scene("work and a caret", host(200).filter {
            let second = $0.truncatingRemainder(dividingBy: 20)
            return second < 2 || Int((second * 60).rounded()) % 30 == 0
        }) { held($0) + jitter(0.003, &random) }
        let seen = play(work)
        XCTAssertLessThan(seen.dropped, 25, "\(seen.share)")
    }

    /// The host's time jumps, and a new stream begins to count anywhere: no
    /// picture is lost for it, and the glass does not stop. A jump of less than
    /// 100 ms cannot be told from the network's doing: it costs some pictures,
    /// until the quickest way of two seconds is a new one.
    func testAJumpOfTheHostsTimeIsNotSeen() {
        for bad in [false, true] {
            for (by, stream) in [(-25_000, 1), (25_000, 1), (-5, 1), (5, 1), (-0.5, 1), (0.5, 1), (-0.12, 1), (0.12, 1),
                                 (-10, 2), (0.08, 2), (-0.08, 2), (0.08, 1), (-0.08, 1)] {
                var random = Random(state: 13)
                let held = pauses(20, &random)
                let steady = scene("a jump", host(20)) { (bad ? held($0) : 0) + jitter(0.003, &random) }
                var pacer = VNCVideoPacer<Int>()
                var shown: [(Int, TimeInterval)] = [], next = 0, dropped = 0
                for tick in 0..<1250 {
                    let now = 1 + (Double(tick) + 0.4) / 60
                    while next < steady.pictures.count, steady.pictures[next].at <= now {
                        let picture = steady.pictures[next], jumped = picture.host >= 10
                        let lost = pacer.add(next, host: picture.host + (jumped ? by : 0), stream: jumped ? stream : 1,
                                             at: picture.at)
                        if picture.host > 5 { dropped += lost }
                        next += 1
                    }
                    let choice = pacer.choose(at: now)
                    if now > 6 { dropped += choice.dropped }
                    if let picture = choice.next { shown.append((picture.picture, now)) }
                }
                let label = "by \(by), stream \(stream), \(bad ? "bad" : "quiet")"
                let near = shown.filter { 10.5...12 ~= $0.1 }
                let longest = zip(near.dropFirst(), near).map { $0.1 - $1.1 }.max() ?? 1
                let isSmall = abs(by) < 0.1 && stream == 1
                XCTAssertLessThan(longest, isSmall ? 0.12 : bad ? 0.06 : 0.02, label)
                XCTAssertLessThanOrEqual(dropped, isSmall ? 40 : bad ? 6 : 1, label)
                if !isSmall { XCTAssertEqual(shown.map(\.0), shown.map(\.0).sorted(), label) }
                XCTAssertEqual(shown.last?.0, steady.pictures.count - 1, label)
            }
        }
    }

    /// The two clocks run 200 millionths apart for 20 minutes, four refreshes
    /// in each: the delay is at the end what it was, and each of them costs one
    /// picture or shows one twice.
    func testClocksThatRunApartDoNotMoveTheDelay() {
        for drift in [2e-4, -2e-4] {
            var random = Random(state: 14)
            let long = scene("drift", host(1200), drift: drift) { _ in jitter(0.003, &random) }
            let seen = play(long)
            func wait(_ minutes: Range<Double>) -> TimeInterval {
                let waits = seen.shown.filter { minutes ~= $0.host / 60 }.map { $0.at - $0.arrived }
                return waits.reduce(0, +) / Double(waits.count)
            }
            XCTAssertEqual(wait(1..<6), wait(15..<20), accuracy: 0.003, "\(drift)")
            XCTAssertLessThan(wait(15..<20), 0.022, "\(drift)")
            XCTAssertLessThan(seen.dropped, 45, "\(drift)")
        }
    }

    /// Low Power Mode's 30 refreshes on an uneven way: half the pictures, and
    /// always every second one. 120 refreshes show them all.
    func testOtherRefreshRatesAreEvenToo() {
        for scene in unevenScenes(seed: 5).prefix(2) {
            let slow = play(scene, link: 30)
            XCTAssertEqual(slow.share, 0.5, accuracy: 0.01, scene.name)
            XCTAssertLessThan(slow.uneven, 0.004, scene.name)
            let fast = play(scene, link: 120)
            XCTAssertGreaterThan(fast.share, 0.985, scene.name)
            XCTAssertLessThan(fast.uneven, 0.003, scene.name)
        }
    }

    /// The main thread is too busy for some refreshes. Each costs one picture,
    /// the steps stay the host's, and the delay does not grow for it: that is
    /// not the network's doing.
    func testAMissedRefreshCostsOnePictureAndNoDelay() {
        var random = Random(state: 15)
        let quiet = scene("quiet", host(30)) { _ in jitter(0.003, &random) }
        let whole = play(quiet)
        var missed = 0
        let seen = play(quiet, misses: { tick in
            guard tick % 40 == 39 else { return false }
            missed += 1
            return true
        })
        XCTAssertLessThanOrEqual(quiet.pictures.count - seen.shown.count, missed + 1)
        XCTAssertLessThan(seen.uneven, 0.001)
        XCTAssertEqual(seen.wait, whole.wait, accuracy: 0.002)
    }

    /// The drawing of a refresh may have to be tried twice, and pictures come
    /// in between. For one refresh the answer is the same, and it says no when
    /// all that waits is for a later one.
    func testAskedTwiceForOneRefreshItSaysTheSame() {
        var random = Random(state: 16)
        let held = pauses(20, &random)
        let desktop = host(20) { Bool.random(using: &random) ? 1 : 2 }
        let bad = scene("bad", desktop) { held($0) + jitter(0.003, &random) }
        var once = VNCVideoPacer<Int>(), twice = VNCVideoPacer<Int>()
        var next = 0, waitedForLater = 0
        // Now and then larger ones, for which the delay is too long.
        let sizes = [1920 * 1080 * 3, 5120 * 2880 * 3]
        for tick in 0..<1200 {
            let now = 1 + (Double(tick) + 0.4) / 60
            while next < bad.pictures.count, bad.pictures[next].at <= now {
                let picture = bad.pictures[next], size = sizes[Int(picture.host / 4) % 2]
                _ = once.add(next, host: picture.host, byteCount: size, at: picture.at)
                _ = twice.add(next, host: picture.host, byteCount: size, at: picture.at)
                next += 1
            }
            let isDue = twice.isDue(at: now, refresh: Self.refresh)
            XCTAssertEqual(twice.isDue(at: now, refresh: Self.refresh), isDue)
            if !isDue, !twice.waiting.isEmpty { waitedForLater += 1 }
            let choice = twice.choose(at: now)
            XCTAssertEqual(choice.next != nil, isDue)
            XCTAssertEqual(once.choose(at: now).next?.picture, choice.next?.picture, "tick \(tick)")
        }
        XCTAssertGreaterThan(waitedForLater, 0)
        XCTAssertEqual(once.pace, twice.pace)
    }

    /// What the telemetry gets: the delay in force covers what it says about
    /// the network, or as much as its bound lets it.
    func testThePaceSaysWhatHoldsVideoBack() throws {
        for (length, covered) in [(0.09, true), (0.25, false)] {
            var random = Random(state: 17)
            let held = pauses(20, length: length, &random)
            let bad = scene("bad", host(20)) { held($0) + jitter(0.003, &random) }
            var pacer = VNCVideoPacer<Int>()
            XCTAssertNil(pacer.pace, "nothing was shown yet")
            for tick in 0..<1200 where tick < bad.pictures.count {
                _ = pacer.add(tick, host: bad.pictures[tick].host, at: bad.pictures[tick].at)
                _ = pacer.choose(at: max(bad.pictures[tick].at, 1 + Double(tick) / 60))
            }
            let pace = try XCTUnwrap(pacer.pace)
            XCTAssertEqual(pace.lateness, length, accuracy: length * 0.3)
            XCTAssertGreaterThanOrEqual(pace.latest, pace.lateness)
            if covered {
                XCTAssertGreaterThan(pace.delay, pace.lateness - 0.017)
            } else {
                XCTAssertLessThan(pace.delay, 0.15)
                XCTAssertGreaterThan(pace.lateness, pace.delay, "this is what costs pictures")
            }
        }
    }
}

private func XCTAssertEqual(_ value: Int, _ wanted: Int, accuracy: Int, _ message: String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThanOrEqual(abs(value - wanted), accuracy, "\(value), not \(wanted). \(message)", file: file, line: line)
}
#endif
