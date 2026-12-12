import CoreGraphics
import XCTest
@testable import aPlusTerminal

/// The Monitor's laptop-mode trackpad, decided without UIKit: touches in
/// (finger count, centroid, timestamp), pointer actions out.
final class VNCTrackpadModelTests: XCTestCase {
    private typealias Model = VNCTrackpadModel
    private let hd = CGSize(width: 1920, height: 1080)

    /// Drives a model like the view does, on a clock the test sets.
    private struct Driver {
        var model: VNCTrackpadModel
        var cursor: CGPoint?
        var events: [VNCTrackpadModel.PointerEvent] = []

        init(framebuffer: CGSize, cursor: CGPoint? = nil) {
            model = VNCTrackpadModel(framebufferSize: framebuffer)
            self.cursor = cursor
        }

        /// `count` fingers (identities 0, 1, …) whose centroid is `point`.
        mutating func touch(_ count: Int, at point: CGPoint, time: TimeInterval) {
            fingers(Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, point) }), time: time)
        }

        mutating func fingers(_ touches: [Int: CGPoint], time: TimeInterval) {
            let out = model.update(touches: touches, at: time, cursor: cursor)
            events += out
            // The session puts the cursor where the last action went.
            if let last = out.last { cursor = last.point }
        }

        mutating func lift(time: TimeInterval) {
            touch(0, at: .zero, time: time)
        }

        /// One finger (or `fingers`) from `from` to `to` in `steps` even moves over `duration`.
        mutating func drag(fingers: Int = 1, from: CGPoint, to: CGPoint, start: TimeInterval,
                           duration: TimeInterval, steps: Int = 20, lift: Bool = true) {
            touch(fingers, at: from, time: start)
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps)
                touch(fingers, at: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t),
                      time: start + duration * Double(t))
            }
            if lift { self.lift(time: start + duration + 0.01) }
        }

        var actions: [VNCPointerAction] { events.map(\.action) }
        mutating func take() -> [VNCTrackpadModel.PointerEvent] {
            defer { events = [] }
            return events
        }
    }

    // MARK: Acceleration

    func testGainNeverDecreasesWithSpeedAndStaysInItsBounds() {
        var previous = Model.gain(forSpeed: 0)
        XCTAssertEqual(previous, Model.minimumGain, "still or slow: the most precise")
        for speed in stride(from: CGFloat(0), through: 5000, by: 5) {
            let gain = Model.gain(forSpeed: speed)
            XCTAssertGreaterThanOrEqual(gain, previous, "speed \(speed)")
            XCTAssertGreaterThanOrEqual(gain, Model.minimumGain)
            XCTAssertLessThanOrEqual(gain, Model.maximumGain)
            previous = gain
        }
        XCTAssertEqual(Model.gain(forSpeed: Model.slowSpeed), Model.minimumGain)
        XCTAssertEqual(Model.gain(forSpeed: Model.fastSpeed), Model.maximumGain)
        XCTAssertEqual(Model.gain(forSpeed: .infinity), Model.maximumGain)
        XCTAssertEqual(Model.gain(forSpeed: -10), Model.minimumGain)
        XCTAssertEqual(Model.gain(forSpeed: .nan), Model.minimumGain)
        XCTAssertGreaterThan(Model.gain(forSpeed: 600), Model.minimumGain, "accelerates in between")
        XCTAssertLessThan(Model.gain(forSpeed: 600), Model.maximumGain)
    }

    func testPixelsPerPointFollowTheRemoteScreen() {
        XCTAssertEqual(Model.pixelsPerPoint(framebuffer: CGSize(width: 1280, height: 800)), 1)
        XCTAssertEqual(Model.pixelsPerPoint(framebuffer: hd), 1.5)
        XCTAssertEqual(Model.pixelsPerPoint(framebuffer: CGSize(width: 5120, height: 2880)), 4)
        XCTAssertEqual(Model.pixelsPerPoint(framebuffer: CGSize(width: 1080, height: 1920)), 1.5, "the long side, either way up")
        XCTAssertEqual(Model.pixelsPerPoint(framebuffer: CGSize(width: 640, height: 480)), 1, "never below one")
        XCTAssertEqual(Model.pixelsPerPoint(framebuffer: .zero), 1)
    }

    func testSlowMovesArePreciseAndFastMovesCoverTheScreen() throws {
        // 100 pt at 50 pt/s: under a pixel per point.
        var slow = Driver(framebuffer: hd, cursor: CGPoint(x: 500, y: 500))
        slow.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100), start: 0, duration: 2)
        let slowEnd = try XCTUnwrap(slow.events.last { $0.action == .move }).point
        XCTAssertEqual(slowEnd.x - 500, 100 * 1.5 * Model.minimumGain, accuracy: 0.5)
        XCTAssertEqual(slowEnd.y, 500, "no drift across")

        // The same 100 pt in a tenth of a second goes much further.
        var fast = Driver(framebuffer: hd, cursor: CGPoint(x: 500, y: 500))
        fast.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100), start: 0, duration: 0.1)
        let fastEnd = try XCTUnwrap(fast.events.last { $0.action == .move }).point
        XCTAssertGreaterThan(fastEnd.x - 500, 4 * (slowEnd.x - 500))

        // A quick 320 pt flick (two thirds of the Duo's trackpad) crosses a
        // whole 1920-pixel screen.
        var flick = Driver(framebuffer: hd, cursor: CGPoint(x: 0, y: 540))
        flick.drag(from: CGPoint(x: 10, y: 100), to: CGPoint(x: 330, y: 100), start: 0, duration: 0.12)
        XCTAssertEqual(try XCTUnwrap(flick.events.last).point.x, 1919, "reaches the far edge")
    }

    func testAGestureStartsAtTheCursorOrTheCentreAndStaysOnTheScreen() throws {
        var centred = Driver(framebuffer: hd)
        centred.drag(from: .zero, to: CGPoint(x: 1, y: 0), start: 0, duration: 1, steps: 1)
        XCTAssertEqual(try XCTUnwrap(centred.events.first).point.y, 540, "from the centre")
        XCTAssertEqual(try XCTUnwrap(centred.events.first).point.x, 960.75, accuracy: 0.01)

        var fromCursor = Driver(framebuffer: hd, cursor: CGPoint(x: 100, y: 900))
        fromCursor.drag(from: .zero, to: CGPoint(x: 0, y: 2), start: 0, duration: 1, steps: 1)
        XCTAssertEqual(try XCTUnwrap(fromCursor.events.first).point, CGPoint(x: 100, y: 901.5))

        // Far past every edge: clamped to the framebuffer's last pixel.
        var clamped = Driver(framebuffer: hd, cursor: CGPoint(x: 1900, y: 20))
        clamped.drag(from: CGPoint(x: 0, y: 400), to: CGPoint(x: 600, y: 0), start: 0, duration: 0.1)
        XCTAssertEqual(try XCTUnwrap(clamped.events.last).point, CGPoint(x: 1919, y: 0))
        clamped.drag(from: CGPoint(x: 600, y: 0), to: CGPoint(x: 0, y: 600), start: 1, duration: 0.1)
        XCTAssertEqual(try XCTUnwrap(clamped.events.last).point, CGPoint(x: 0, y: 1079))
        // A cursor outside the screen (stale, from before a resize) is clamped too.
        var stale = Driver(framebuffer: hd, cursor: CGPoint(x: 4000, y: -5))
        stale.touch(1, at: .zero, time: 0)
        stale.lift(time: 0.05)
        XCTAssertEqual(stale.events.map(\.point), [CGPoint(x: 1919, y: 0), CGPoint(x: 1919, y: 0)])
    }

    func testSubPixelMovesSendNothingUntilThePixelChanges() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 100, y: 100))
        driver.touch(1, at: CGPoint(x: 50, y: 50), time: 0)
        // 0.2 pt at 0.5 gain and 1.5 px/pt is 0.15 px a move.
        for step in 1...4 {
            driver.touch(1, at: CGPoint(x: 50 + 0.2 * CGFloat(step), y: 50), time: Double(step))
        }
        // The gesture's first move always goes, so the host's pointer is
        // where this one starts; the next three stay inside pixel 100.
        XCTAssertEqual(driver.actions, [.move])
        XCTAssertEqual(driver.take()[0].point.x, 100.15, accuracy: 0.001)
        for step in 5...8 {
            driver.touch(1, at: CGPoint(x: 50 + 0.2 * CGFloat(step), y: 50), time: Double(step))
        }
        XCTAssertEqual(driver.actions, [.move], "one move, once it crosses into pixel 101")
        XCTAssertEqual(driver.events[0].point.x, 101.05, accuracy: 0.001)
    }

    // MARK: Taps

    func testATapClicksWhereThePointerIs() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 300, y: 200))
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 10)
        driver.touch(1, at: CGPoint(x: 101, y: 101), time: 10.04)
        driver.lift(time: 10.08)
        let clicks = driver.events.filter { $0.action != .move }
        XCTAssertEqual(clicks.map(\.action), [.leftDown, .leftUp])
        XCTAssertEqual(clicks[0].point.x, 300, accuracy: 2, "at the pointer, not at the finger")
        XCTAssertEqual(clicks[0].point, clicks[1].point)
    }

    func testATouchThatTravelsOrLingersIsNotATap() {
        var travelled = Driver(framebuffer: hd)
        travelled.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 100 + Model.tapSlop, y: 100),
                       start: 0, duration: 0.1, steps: 2)
        XCTAssertFalse(travelled.actions.contains(.leftDown), "moved the slop: a move, not a click")

        var lingered = Driver(framebuffer: hd)
        lingered.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        lingered.lift(time: Model.tapMaxDuration + 0.05)
        XCTAssertTrue(lingered.events.isEmpty, "held too long to be a tap")
    }

    func testATwoFingerTapRightClicks() {
        // The second finger lands a moment after the first and they lift
        // one after the other, as real fingers do: the centroid jumps each
        // time, which is not travel.
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 700, y: 300))
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.touch(2, at: CGPoint(x: 140, y: 100), time: 0.02)
        driver.touch(2, at: CGPoint(x: 141, y: 101), time: 0.06)
        driver.touch(1, at: CGPoint(x: 180, y: 100), time: 0.1)
        driver.lift(time: 0.12)
        XCTAssertEqual(driver.actions, [.rightClick])
        XCTAssertEqual(driver.events[0].point, CGPoint(x: 700, y: 300))

        // Landing in the same event works too.
        var together = Driver(framebuffer: hd)
        together.touch(2, at: CGPoint(x: 100, y: 100), time: 0)
        together.lift(time: 0.08)
        XCTAssertEqual(together.actions, [.rightClick])
        XCTAssertEqual(together.events[0].point, CGPoint(x: 960, y: 540))

        var slow = Driver(framebuffer: hd)
        slow.touch(2, at: CGPoint(x: 100, y: 100), time: 0)
        slow.lift(time: Model.tapMaxDuration + 0.05)
        XCTAssertTrue(slow.events.isEmpty, "a two-finger hold is not a right click")
    }

    /// One finger lifting as another lands in the same event leaves the count
    /// at one, but the centroid jumps to the new finger: that is not travel,
    /// so the pointer does not fling across the screen, and a two-finger tap
    /// whose touches arrive that way (the simulator's synthesized ones did)
    /// still right-clicks.
    func testAFingerSwapIsNotMovement() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 500, y: 500))
        driver.fingers([1: CGPoint(x: 100, y: 100)], time: 0)
        driver.fingers([1: CGPoint(x: 101, y: 100)], time: 0.1)
        let before = driver.take()
        driver.fingers([2: CGPoint(x: 400, y: 300)], time: 0.101)
        XCTAssertTrue(driver.events.isEmpty, "a 300 pt jump in 1 ms would have been a fling")
        driver.fingers([2: CGPoint(x: 402, y: 300)], time: 0.2)
        XCTAssertEqual(driver.events.last?.point.x ?? 0, (before.last?.point.x ?? 0) + 1.5, accuracy: 0.01,
                       "moves on from where it was, by the new finger's own travel")

        var tap = Driver(framebuffer: hd)
        tap.fingers([1: CGPoint(x: 290, y: 210)], time: 0)
        tap.fingers([1: CGPoint(x: 290, y: 210), 2: CGPoint(x: 354, y: 210)], time: 0.001)
        tap.fingers([1: CGPoint(x: 290, y: 210)], time: 0.002)
        tap.fingers([1: CGPoint(x: 290, y: 210), 3: CGPoint(x: 354, y: 210)], time: 0.003)
        tap.fingers([1: CGPoint(x: 290, y: 210)], time: 0.08)
        tap.fingers([3: CGPoint(x: 354, y: 210)], time: 0.081)
        tap.fingers([:], time: 0.082)
        XCTAssertEqual(tap.actions, [.rightClick])
    }

    func testThreeFingersDoNothing() {
        var driver = Driver(framebuffer: hd)
        driver.touch(3, at: CGPoint(x: 100, y: 100), time: 0)
        driver.touch(3, at: CGPoint(x: 100, y: 200), time: 0.05)
        driver.lift(time: 0.1)
        XCTAssertTrue(driver.events.isEmpty)
    }

    /// Quick and still, so only the finger count keeps these from clicking.
    func testAThreeFingerTapDoesNothing() {
        var together = Driver(framebuffer: hd)
        together.touch(3, at: CGPoint(x: 100, y: 100), time: 0)
        together.lift(time: 0.08)
        XCTAssertTrue(together.events.isEmpty, "not a right click")

        var staggered = Driver(framebuffer: hd)
        staggered.fingers([0: CGPoint(x: 100, y: 100)], time: 0)
        staggered.fingers([0: CGPoint(x: 100, y: 100), 1: CGPoint(x: 140, y: 100)], time: 0.02)
        staggered.fingers([0: CGPoint(x: 100, y: 100), 1: CGPoint(x: 140, y: 100), 2: CGPoint(x: 180, y: 100)],
                          time: 0.04)
        staggered.lift(time: 0.1)
        XCTAssertTrue(staggered.events.isEmpty, "not a right click when they land one by one either")
    }

    /// Three fingers, then one lifts and the other two move: still a
    /// three-finger gesture, so no scroll.
    func testTwoFingersLeftAfterThreeDoNotScroll() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 500, y: 500))
        driver.fingers([0: CGPoint(x: 100, y: 300), 1: CGPoint(x: 140, y: 300), 2: CGPoint(x: 180, y: 300)], time: 0)
        driver.fingers([0: CGPoint(x: 100, y: 300), 1: CGPoint(x: 140, y: 300)], time: 0.05)
        for step in 1...10 {
            let y = 300 - 10 * CGFloat(step)
            driver.fingers([0: CGPoint(x: 100, y: y), 1: CGPoint(x: 140, y: y)], time: 0.05 + 0.03 * Double(step))
        }
        driver.lift(time: 0.4)
        XCTAssertTrue(driver.events.isEmpty, "no scroll and no click")

        // All up: a fresh two-finger drag scrolls again.
        driver.drag(fingers: 2, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 200, y: 160),
                    start: 1, duration: 0.1, steps: 4)
        XCTAssertEqual(driver.actions, [.scroll(.down), .scroll(.down)])
    }

    /// Two fingers down, one lifts and the other moves on: that finger is
    /// the end of a two-finger gesture, not a pointer move.
    func testTheFingerLeftAfterTwoDoesNothingUntilAllLift() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 500, y: 500))
        driver.fingers([0: CGPoint(x: 100, y: 100), 1: CGPoint(x: 140, y: 100)], time: 0)
        driver.fingers([0: CGPoint(x: 100, y: 100)], time: 0.05)
        for step in 1...10 {
            driver.fingers([0: CGPoint(x: 100 + 10 * CGFloat(step), y: 100)], time: 0.05 + 0.03 * Double(step))
        }
        driver.lift(time: 0.4)
        XCTAssertTrue(driver.events.isEmpty, "no move and no click from the finger left over")

        // All up: the next one finger moves the pointer again.
        driver.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100), start: 1, duration: 0.3)
        XCTAssertFalse(driver.events.isEmpty)
        XCTAssertTrue(driver.actions.allSatisfy { $0 == .move })
    }

    // MARK: Scroll

    func testTwoFingerDragScrollsAndIsNotARightClick() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 800, y: 400))
        // Up 40 pt, quickly: two steps (32 pt), 8 pt left over.
        driver.drag(fingers: 2, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 200, y: 160),
                    start: 0, duration: 0.1, steps: 4)
        XCTAssertEqual(driver.actions, [.scroll(.down), .scroll(.down)], "no right click after it")
        XCTAssertTrue(driver.events.allSatisfy { $0.point == CGPoint(x: 800, y: 400) }, "at the pointer, which stays put")
    }

    func testScrollFollowsTheFingersLikeEveryOtherIOSScrollView() {
        func steps(_ dx: CGFloat, _ dy: CGFloat) -> [VNCPointerAction] {
            var driver = Driver(framebuffer: hd)
            driver.drag(fingers: 2, from: CGPoint(x: 300, y: 300), to: CGPoint(x: 300 + dx, y: 300 + dy),
                        start: 0, duration: 0.5, steps: 1)
            return driver.actions
        }
        XCTAssertEqual(steps(0, -16), [.scroll(.down)], "fingers up: what is below comes up")
        XCTAssertEqual(steps(0, 16), [.scroll(.up)], "fingers down: what is above comes down")
        XCTAssertEqual(steps(-16, 0), [.scroll(.right)], "fingers left: what is to the right comes in")
        XCTAssertEqual(steps(16, 0), [.scroll(.left)], "fingers right: what is to the left comes in")
        XCTAssertEqual(steps(-33, 50), [.scroll(.up), .scroll(.up), .scroll(.up), .scroll(.right), .scroll(.right)],
                       "both axes, each in whole steps")
    }

    func testScrollStepsAccumulateAndKeepTheirRemainders() {
        var remainder: CGFloat = 10
        XCTAssertEqual(Model.takeSteps(from: &remainder), 0)
        XCTAssertEqual(remainder, 10)
        remainder += 10
        XCTAssertEqual(Model.takeSteps(from: &remainder), 1)
        XCTAssertEqual(remainder, 4)
        remainder = -40
        XCTAssertEqual(Model.takeSteps(from: &remainder), -2)
        XCTAssertEqual(remainder, -8)
        remainder += 12 // a reversal cancels what was left first
        XCTAssertEqual(Model.takeSteps(from: &remainder), 0)
        XCTAssertEqual(remainder, 4)

        // Through the model: 10 pt moves step on the 2nd and 4th (20, 14+16).
        var driver = Driver(framebuffer: hd)
        driver.touch(2, at: CGPoint(x: 100, y: 100), time: 0)
        var perMove: [Int] = []
        for move in 1...4 {
            driver.touch(2, at: CGPoint(x: 100, y: 100 - 10 * CGFloat(move)), time: 0.05 * Double(move))
            perMove.append(driver.take().count)
        }
        XCTAssertEqual(perMove, [0, 1, 0, 1])
    }

    func testAScrollStartsAfreshEachGesture() {
        var driver = Driver(framebuffer: hd)
        driver.drag(fingers: 2, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 100, y: 88),
                    start: 0, duration: 0.2, steps: 2)
        driver.drag(fingers: 2, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 100, y: 88),
                    start: 1, duration: 0.2, steps: 2)
        XCTAssertTrue(driver.events.isEmpty, "12 + 12 pt in two gestures is no step: no remainder carries over")
    }

    // MARK: Tap and drag

    func testTapThenDragHoldsTheButtonUntilTheTouchLifts() throws {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 400, y: 400))
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.lift(time: 0.06)
        XCTAssertEqual(driver.take().map(\.action), [.leftDown, .leftUp], "the tap clicks at once")

        driver.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 150),
                    start: 0.06 + Model.tapDragWindow - 0.05, duration: 0.4, steps: 10)
        let drag = driver.take()
        XCTAssertEqual(drag.first?.action, .leftDown, "pressed where the touch landed")
        XCTAssertEqual(drag.first?.point, CGPoint(x: 400, y: 400))
        XCTAssertEqual(drag.last?.action, .leftUp, "released when it lifts")
        let moves = drag.dropFirst().dropLast()
        XCTAssertFalse(moves.isEmpty)
        XCTAssertTrue(moves.allSatisfy { $0.action == .move }, "moves in between, with the button held")
        XCTAssertEqual(drag.last?.point, moves.last?.point, "released at the end of the drag")
        XCTAssertGreaterThan(try XCTUnwrap(drag.last).point.x, 400)
    }

    func testATouchAfterTheWindowOnlyMovesThePointer() {
        var driver = Driver(framebuffer: hd)
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.lift(time: 0.06)
        _ = driver.take()
        driver.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100),
                    start: 0.06 + Model.tapDragWindow + 0.05, duration: 0.3)
        XCTAssertTrue(driver.actions.allSatisfy { $0 == .move })
        XCTAssertFalse(driver.actions.isEmpty)
    }

    func testTwoQuickTapsAreADoubleClick() {
        var driver = Driver(framebuffer: hd)
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.lift(time: 0.05)
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0.2)
        driver.touch(1, at: CGPoint(x: 103, y: 101), time: 0.22)
        driver.lift(time: 0.25)
        XCTAssertEqual(driver.actions, [.leftDown, .leftUp, .leftDown, .leftUp])
        XCTAssertEqual(Set(driver.events.map(\.point)).count, 1, "both at the same point, a wobble or not")

        // A third touch straight after can still drag.
        driver.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 150, y: 100), start: 0.4, duration: 0.2)
        XCTAssertEqual(driver.actions.suffix(from: 4).first, .leftDown)
        XCTAssertEqual(driver.actions.last, .leftUp)
    }

    /// The second touch of a tap-and-drag sends nothing until it travels:
    /// real fingers land in separate touch events, so a second finger may
    /// still be coming.
    func testTheDragPressesOnlyOnceTheFingerTravels() throws {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 400, y: 400))
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.lift(time: 0.05)
        _ = driver.take()
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0.2)
        driver.touch(1, at: CGPoint(x: 103, y: 102), time: 0.22)
        XCTAssertTrue(driver.events.isEmpty, "landed and wobbled: nothing yet")
        driver.touch(1, at: CGPoint(x: 100 + Model.tapSlop, y: 102), time: 0.26)
        XCTAssertEqual(driver.actions, [.leftDown, .move])
        XCTAssertEqual(driver.events[0].point, CGPoint(x: 400, y: 400), "pressed where the pointer was")
        XCTAssertGreaterThan(driver.events[1].point.x, 400, "then the pointer catches up with the finger")
    }

    /// A tap, then two fingers landing a moment apart (as real fingers do)
    /// within `tapDragWindow`: a two-finger tap still, so a right click.
    func testATapThenAStaggeredTwoFingerTapRightClicks() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 600, y: 300))
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.lift(time: 0.06)
        driver.fingers([5: CGPoint(x: 100, y: 100)], time: 0.25)
        driver.fingers([5: CGPoint(x: 101, y: 100)], time: 0.26)
        driver.fingers([5: CGPoint(x: 101, y: 100), 6: CGPoint(x: 141, y: 100)], time: 0.27)
        driver.fingers([6: CGPoint(x: 141, y: 100)], time: 0.31)
        driver.fingers([:], time: 0.32)
        XCTAssertEqual(driver.actions, [.leftDown, .leftUp, .rightClick])
        XCTAssertEqual(driver.events[2].point, CGPoint(x: 600, y: 300))
    }

    /// The same for a two-finger scroll: wheel steps, no left button.
    func testATapThenAStaggeredTwoFingerScrollOnlyScrolls() {
        var driver = Driver(framebuffer: hd, cursor: CGPoint(x: 600, y: 300))
        driver.touch(1, at: CGPoint(x: 100, y: 100), time: 0)
        driver.lift(time: 0.06)
        _ = driver.take()
        driver.fingers([5: CGPoint(x: 200, y: 200)], time: 0.25)
        driver.fingers([5: CGPoint(x: 200, y: 200), 6: CGPoint(x: 240, y: 200)], time: 0.27)
        for step in 1...4 {
            let y = 200 - 10 * CGFloat(step)
            driver.fingers([5: CGPoint(x: 200, y: y), 6: CGPoint(x: 240, y: y)], time: 0.27 + 0.03 * Double(step))
        }
        driver.lift(time: 0.45)
        XCTAssertEqual(driver.actions, [.scroll(.down), .scroll(.down)], "no left button down, held or released")
    }

    func testAMoveOrATwoFingerTapDoesNotArmADrag() {
        // Only a tap arms tap-and-drag: a quick touch after a move just moves.
        var afterMove = Driver(framebuffer: hd)
        afterMove.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 150, y: 100), start: 0, duration: 0.1)
        _ = afterMove.take()
        afterMove.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 150, y: 100), start: 0.15, duration: 0.1)
        XCTAssertFalse(afterMove.actions.contains(.leftDown))

        var afterRightClick = Driver(framebuffer: hd)
        afterRightClick.touch(2, at: CGPoint(x: 100, y: 100), time: 0)
        afterRightClick.lift(time: 0.05)
        _ = afterRightClick.take()
        afterRightClick.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 150, y: 100), start: 0.1, duration: 0.1)
        XCTAssertFalse(afterRightClick.actions.contains(.leftDown))
    }

    func testCancellingReleasesAHeldButtonAndNeverClicks() {
        let point = CGPoint(x: 100, y: 100)
        // A tap-and-drag under way: its button is down.
        var driver = Driver(framebuffer: hd)
        driver.touch(1, at: point, time: 0)
        driver.lift(time: 0.05)
        driver.touch(1, at: point, time: 0.2)
        driver.touch(1, at: CGPoint(x: 130, y: 100), time: 0.3)
        XCTAssertEqual(driver.take().map(\.action), [.leftDown, .leftUp, .leftDown, .move])
        XCTAssertEqual(driver.model.cancel().map(\.action), [.leftUp], "the drag's button is released")
        XCTAssertTrue(driver.model.cancel().isEmpty, "once")

        // Armed for a drag, nothing pressed yet: nothing to release, and the
        // next touch (the same identity again) is a gesture of its own.
        var armed = Driver(framebuffer: hd)
        armed.touch(1, at: point, time: 0)
        armed.lift(time: 0.05)
        armed.touch(1, at: point, time: 0.2)
        _ = armed.take()
        XCTAssertTrue(armed.model.cancel().isEmpty, "nothing went down")
        armed.drag(from: point, to: CGPoint(x: 150, y: 100), start: 0.3, duration: 0.1)
        XCTAssertFalse(armed.events.isEmpty)
        XCTAssertTrue(armed.actions.allSatisfy { $0 == .move }, "a move, not the cancelled drag")

        // A cancelled tap is over: a late lift ends nothing.
        var lifted = Driver(framebuffer: hd)
        lifted.touch(1, at: point, time: 0)
        XCTAssertTrue(lifted.model.cancel().isEmpty, "no click from a cancelled tap")
        lifted.lift(time: 0.05)
        XCTAssertTrue(lifted.events.isEmpty, "nor from an update after it")

        // The next finger starts a new gesture, timed from its own touch-down.
        var next = Driver(framebuffer: hd)
        next.touch(1, at: point, time: 0)
        _ = next.model.cancel()
        next.fingers([7: point], time: 1)
        next.fingers([:], time: 1.05)
        XCTAssertEqual(next.actions, [.leftDown, .leftUp], "a tap clicks")
    }
}
