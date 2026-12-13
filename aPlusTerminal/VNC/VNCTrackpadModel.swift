import CoreGraphics
import Foundation

/// The Monitor's trackpad (iPhone Duo laptop mode, Control on): touches in,
/// pointer actions out. Pure, so every decision is unit-tested; the UIKit
/// view (`VNCTrackpadView`) only hands over the fingers that are down and
/// where they are, and forwards what this returns to the session. Movement
/// is the fingers' centroid moving while the same fingers stay down.
///
/// Gestures, each from all fingers up to all fingers up:
/// - one finger moving: the pointer moves relatively, with acceleration
///   (`gain(forSpeed:)`), in framebuffer pixels, clamped to the framebuffer;
/// - one finger, short and still: a tap, a left click at the pointer;
/// - two fingers, short and still: a right click at the pointer;
/// - two fingers moving: scroll, one wheel step per `pointsPerScrollStep`
///   of travel on each axis, in the natural direction (the content follows
///   the fingers, as everywhere on iOS);
/// - a tap, then one finger down again within `tapDragWindow`: once that
///   finger has travelled `tapSlop`, the left button goes down where it
///   landed and is held until it lifts, so moving drags. Lifting before it
///   travels that far is a second click, so a second quick tap is a double
///   click. The tap itself has already clicked (no click waits to see
///   whether a drag follows), so the host sees a click, then down, moves
///   and up. Nothing goes out before the finger travels or lifts, because a
///   second finger landing first (real fingers rarely land in the same
///   event) makes it a two-finger tap or scroll as usual, with no left
///   button.
/// Three or more fingers do nothing, and nor do the two left after one of
/// them lifts. After two fingers, a single remaining finger does nothing.
/// Either way, the next gesture starts once all fingers are up.
struct VNCTrackpadModel {
    struct PointerEvent: Equatable {
        var action: VNCPointerAction
        /// Framebuffer pixels.
        var point: CGPoint
    }

    // MARK: Tuning

    /// Finger travel (points) a tap may make and still be a tap.
    static let tapSlop: CGFloat = 10
    /// Longest gesture (first finger down to last finger up) that can be a tap.
    static let tapMaxDuration: TimeInterval = 0.3
    /// After a tap, a touch landing within this many seconds drags.
    static let tapDragWindow: TimeInterval = 0.35
    /// Two-finger travel (points) per wheel step.
    static let pointsPerScrollStep: CGFloat = 16
    /// Acceleration: at and below `slowSpeed` (finger points per second) the
    /// gain is `minimumGain`, at and above `fastSpeed` it is `maximumGain`,
    /// eased in between.
    static let slowSpeed: CGFloat = 60
    static let fastSpeed: CGFloat = 1200
    static let minimumGain: CGFloat = 0.5
    static let maximumGain: CGFloat = 4
    /// The framebuffer's long side at which gain 1 is one pixel per point.
    /// A larger framebuffer moves proportionally more pixels per point, so
    /// a fast swipe across the trackpad covers any remote screen.
    static let referenceLongSide: CGFloat = 1280

    /// The acceleration curve: never decreasing in `speed`, and always
    /// within `minimumGain...maximumGain`.
    static func gain(forSpeed speed: CGFloat) -> CGFloat {
        guard !speed.isNaN else { return minimumGain }
        let t = min(max((speed - slowSpeed) / (fastSpeed - slowSpeed), 0), 1)
        let eased = t * t * (3 - 2 * t)
        return minimumGain + (maximumGain - minimumGain) * eased
    }

    /// Framebuffer pixels per point of finger travel at gain 1.
    static func pixelsPerPoint(framebuffer: CGSize) -> CGFloat {
        max(1, max(framebuffer.width, framebuffer.height) / referenceLongSide)
    }

    /// Whole wheel steps in `remainder` points of travel; what is left stays
    /// in `remainder` for the next movement. Truncates toward zero, so the
    /// remainder keeps the travel's sign and a reversal cancels it first.
    static func takeSteps(from remainder: inout CGFloat) -> Int {
        let steps = Int(remainder / pointsPerScrollStep)
        remainder -= CGFloat(steps) * pointsPerScrollStep
        return steps
    }

    /// `point` inside the framebuffer, the same bounds the session clamps to.
    static func clamp(_ point: CGPoint, to framebuffer: CGSize) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), max(framebuffer.width - 1, 0)),
                y: min(max(point.y, 0), max(framebuffer.height - 1, 0)))
    }

    // MARK: State

    /// The remote screen's size, in pixels.
    var framebufferSize: CGSize
    /// Where this trackpad last put the pointer (framebuffer pixels,
    /// fractional); nil before the first gesture.
    private(set) var pointer: CGPoint?

    /// The fingers down at the last update, by identity.
    private var fingers: Set<Int> = []
    private var gestureStart: TimeInterval = 0
    private var maxTouchCount = 0
    /// Centroid travel in this gesture, re-anchored whenever a finger lands
    /// or lifts (the centroid jumps then, the fingers do not move).
    private var travel: CGFloat = 0
    private var lastCentroid = CGPoint.zero
    private var lastTime: TimeInterval = 0
    /// Finger speed, points per second, smoothed over the last moves.
    private var speed: CGFloat = 0
    private var scrollRemainder = CGVector.zero
    private var scrolled = false
    /// This gesture's two fingers have sent the host a wheel step: from then
    /// on they are a scroll, and never a zoom of the canvas.
    var isScrolling: Bool { scrolled }
    private var buttonHeld = false
    /// When the last tap lifted, while a touch may still start a drag.
    private var lastTapEnd: TimeInterval?
    /// A touch that landed within `tapDragWindow` of a tap: where the left
    /// button goes down once the finger travels, or the second click if it
    /// lifts first. nil once the button is down, or when a second finger
    /// lands first.
    private var dragPress: CGPoint?
    /// The pixel of the last move sent: sub-pixel moves send nothing.
    private var lastSentPixel: CGPoint?

    init(framebufferSize: CGSize) {
        self.framebufferSize = framebufferSize
    }

    /// The fingers on the trackpad now.
    /// - Parameters:
    ///   - touches: each finger that is down, by an identity that stays the
    ///     same while it is down, at its location in the trackpad's points.
    ///     Empty when the last one lifted.
    ///   - time: the event's timestamp, in seconds.
    ///   - cursor: the session's cursor position now; a gesture starts from
    ///     it, or from the framebuffer's centre when there is none.
    mutating func update(touches: [Int: CGPoint], at time: TimeInterval, cursor: CGPoint?) -> [PointerEvent] {
        let count = touches.count
        var centroid = CGPoint.zero
        for location in touches.values {
            centroid.x += location.x / CGFloat(count)
            centroid.y += location.y / CGFloat(count)
        }
        let now = Set(touches.keys)
        defer { fingers = now }
        if fingers.isEmpty {
            guard count > 0 else { return [] }
            return begin(count: count, centroid: centroid, at: time, cursor: cursor)
        }
        if count == 0 {
            return end(at: time)
        }
        if now != fingers {
            // A finger landed or lifted, or one lifted as another landed:
            // the centroid jumps, the fingers did not move. Measure from here.
            maxTouchCount = max(maxTouchCount, count)
            if maxTouchCount > 1, let press = dragPress {
                // A second finger before the drag's button went down: a
                // two-finger tap or scroll, at the pointer the host has (the
                // first finger's moves were held back).
                pointer = press
                dragPress = nil
            }
            lastCentroid = centroid
            lastTime = time
            speed = 0
            return []
        }
        let delta = CGVector(dx: centroid.x - lastCentroid.x, dy: centroid.y - lastCentroid.y)
        let elapsed = time - lastTime
        lastCentroid = centroid
        lastTime = time
        let distance = hypot(delta.dx, delta.dy)
        travel += distance
        if maxTouchCount == 1 {
            let moves = move(by: delta, distance: distance, elapsed: elapsed)
            guard let press = dragPress else { return moves }
            // Armed for a drag: until the finger travels, a second finger may
            // still land, so nothing goes out. Then the button goes down where
            // the touch landed and the pointer catches up with the finger.
            guard travel >= Self.tapSlop, let pointer else { return [] }
            dragPress = nil
            buttonHeld = true
            return [PointerEvent(action: .leftDown, point: press), PointerEvent(action: .move, point: pointer)]
        }
        if count == 2 && maxTouchCount == 2 {
            return scroll(by: delta)
        }
        return []
    }

    /// The system took the touches (a sheet, a system gesture): nothing is a
    /// tap, and a held button is released.
    mutating func cancel() -> [PointerEvent] {
        fingers = []
        lastTapEnd = nil
        guard buttonHeld, let pointer else { return [] }
        buttonHeld = false
        return [PointerEvent(action: .leftUp, point: pointer)]
    }

    // MARK: Gesture phases

    private mutating func begin(count: Int, centroid: CGPoint, at time: TimeInterval,
                                cursor: CGPoint?) -> [PointerEvent] {
        maxTouchCount = count
        gestureStart = time
        travel = 0
        lastCentroid = centroid
        lastTime = time
        speed = 0
        scrollRemainder = .zero
        scrolled = false
        lastSentPixel = nil
        let centre = CGPoint(x: framebufferSize.width / 2, y: framebufferSize.height / 2)
        let start = Self.clamp(cursor ?? centre, to: framebufferSize)
        pointer = start
        let armed = count == 1 && lastTapEnd.map { time - $0 <= Self.tapDragWindow } == true
        dragPress = armed ? start : nil
        lastTapEnd = nil
        return []
    }

    private mutating func end(at time: TimeInterval) -> [PointerEvent] {
        guard let pointer else { return [] }
        let isQuickAndStill = time - gestureStart <= Self.tapMaxDuration && travel < Self.tapSlop
        if buttonHeld {
            buttonHeld = false
            return [PointerEvent(action: .leftUp, point: pointer)]
        }
        if let press = dragPress {
            // Armed for a drag but lifted before travelling: a second click,
            // where the first one was. A quick one was a double click; a
            // third can still drag.
            dragPress = nil
            self.pointer = press
            if isQuickAndStill { lastTapEnd = time }
            return [PointerEvent(action: .leftDown, point: press), PointerEvent(action: .leftUp, point: press)]
        }
        if maxTouchCount == 1 && isQuickAndStill {
            lastTapEnd = time
            return [PointerEvent(action: .leftDown, point: pointer), PointerEvent(action: .leftUp, point: pointer)]
        }
        if maxTouchCount == 2 && isQuickAndStill && !scrolled {
            return [PointerEvent(action: .rightClick, point: pointer)]
        }
        return []
    }

    private mutating func move(by delta: CGVector, distance: CGFloat, elapsed: TimeInterval) -> [PointerEvent] {
        guard let pointer, distance > 0 else { return [] }
        // A coalesced burst can arrive with no time between events.
        let instant = distance / CGFloat(max(elapsed, 1.0 / 240))
        speed = speed == 0 ? instant : (speed + instant) / 2
        let scale = Self.pixelsPerPoint(framebuffer: framebufferSize) * Self.gain(forSpeed: speed)
        let next = Self.clamp(CGPoint(x: pointer.x + delta.dx * scale, y: pointer.y + delta.dy * scale),
                              to: framebufferSize)
        self.pointer = next
        let pixel = CGPoint(x: next.x.rounded(.down), y: next.y.rounded(.down))
        guard pixel != lastSentPixel else { return [] }
        lastSentPixel = pixel
        return [PointerEvent(action: .move, point: next)]
    }

    private mutating func scroll(by delta: CGVector) -> [PointerEvent] {
        guard let pointer else { return [] }
        scrollRemainder.dx += delta.dx
        scrollRemainder.dy += delta.dy
        let vertical = Self.takeSteps(from: &scrollRemainder.dy)
        let horizontal = Self.takeSteps(from: &scrollRemainder.dx)
        guard vertical != 0 || horizontal != 0 else { return [] }
        scrolled = true
        // Natural: fingers moving up (negative y) bring up what is below, so
        // the wheel turns down; fingers moving left bring in what is to the
        // right.
        let verticalStep = PointerEvent(action: .scroll(vertical < 0 ? .down : .up), point: pointer)
        let horizontalStep = PointerEvent(action: .scroll(horizontal < 0 ? .right : .left), point: pointer)
        return Array(repeating: verticalStep, count: abs(vertical))
            + Array(repeating: horizontalStep, count: abs(horizontal))
    }
}
