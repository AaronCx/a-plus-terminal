import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// What the statistics of one update are made of, with a clock the test
/// moves by hand.
final class UpdateMeterTests: XCTestCase {
    private final class HandClock: Sendable {
        private let time = Atomic<UInt64>(1_000)
        private let reads = Atomic<Int>(0)
        var now: UInt64 {
            reads.add(1, ordering: .relaxed)
            return time.load(ordering: .relaxed)
        }
        var readCount: Int { reads.load(ordering: .relaxed) }
        func pass(milliseconds: UInt64) { time.add(milliseconds * 1_000_000, ordering: .relaxed) }
    }

    private func make() -> (HandClock, UpdateMeter) {
        let clock = HandClock()
        return (clock, UpdateMeter(clock: { clock.now }))
    }

    private func assertSeconds(_ got: Double, _ expected: Double, _ message: String, file: StaticString = #filePath,
                               line: UInt = #line) {
        XCTAssertEqual(got, expected, accuracy: 1e-9, message, file: file, line: line)
    }

    func testTheThreePartsOfAnUpdateAndTheirSum() throws {
        var (clock, meter) = make()
        meter.begin()
        clock.pass(milliseconds: 3)
        meter.rectangle(encoding: 16)
        meter.callback { clock.pass(milliseconds: 5) }
        clock.pass(milliseconds: 2)
        // The rest of the update has not arrived.
        meter.ranDry()
        clock.pass(milliseconds: 40)
        meter.goesOn()
        clock.pass(milliseconds: 7)
        meter.rectangle(encoding: 5)
        let stats = try XCTUnwrap(meter.finish(byteCount: 1_234, framebufferSize: RemotePixelSize(width: 80, height: 60)))
        assertSeconds(stats.readWait, 0.040, "starving for bytes")
        assertSeconds(stats.callbackTime, 0.005, "inside the owner's sink")
        assertSeconds(stats.duration, 0.057, "the three parts together")
        assertSeconds(stats.duration - stats.readWait - stats.callbackTime, 0.012, "what is left is the decoding")
        XCTAssertEqual(stats.rectangleEncodings, [16, 5])
        XCTAssertEqual(stats.byteCount, 1_234)
        XCTAssertEqual(stats.framebufferSize, RemotePixelSize(width: 80, height: 60))
    }

    func testNothingIsCountedBetweenTwoUpdates() throws {
        var (clock, meter) = make()
        meter.begin()
        clock.pass(milliseconds: 1)
        XCTAssertNotNil(meter.finish(byteCount: 4, framebufferSize: nil))
        // The decoder waits for the next update, and calls the sink about a
        // new framebuffer: neither belongs to an update.
        meter.ranDry()
        clock.pass(milliseconds: 100)
        meter.goesOn()
        var called = false
        meter.callback {
            called = true
            clock.pass(milliseconds: 100)
        }
        XCTAssertTrue(called)
        XCTAssertNil(meter.finish(byteCount: 4, framebufferSize: nil), "no update is open")
        meter.begin()
        clock.pass(milliseconds: 2)
        let second = try XCTUnwrap(meter.finish(byteCount: 8, framebufferSize: nil))
        assertSeconds(second.duration, 0.002, "the second update alone")
        assertSeconds(second.readWait, 0, "nothing carried over")
        assertSeconds(second.callbackTime, 0, "nothing carried over")
        XCTAssertEqual(second.rectangleEncodings, [])
        XCTAssertEqual(second.byteCount, 8)
        XCTAssertNil(second.framebufferSize)
    }

    func testOutOfTurnCallsReadNoClockAndChangeNothing() {
        var (clock, meter) = make()
        meter.ranDry()
        meter.goesOn()
        meter.callback {}
        XCTAssertNil(meter.finish(byteCount: 0, framebufferSize: nil))
        XCTAssertEqual(clock.readCount, 0)
    }

    func testAClockThatGoesBackwardsCountsAsStandingStill() throws {
        let times = Mutex<[UInt64]>([500, 400, 450, UInt64.max, 0])
        var meter = UpdateMeter(clock: { times.withLock { $0.isEmpty ? 0 : $0.removeFirst() } })
        meter.begin()
        meter.ranDry()
        meter.goesOn()
        let stats = try XCTUnwrap(meter.finish(byteCount: 0, framebufferSize: nil))
        XCTAssertGreaterThanOrEqual(stats.duration, 0)
        assertSeconds(stats.readWait, 50e-9, "400 to 450")
    }
}
