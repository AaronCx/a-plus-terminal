import CoreGraphics

// The pure rules the Monitor's canvas applies to touches: whether two fingers
// scroll the host or zoom the canvas, which of its gesture recognizers may
// run together, when the canvas moves its content to show the pointer, and
// what it shows again when it changes shape while zoomed. No UIKit here, so
// every rule is tested without a view.

/// Two fingers on the canvas are either a scroll for the host or a pinch for
/// the canvas. The answer is asked once per gesture, at the moment UIKit's
/// pinch wants to begin: allowing it cancels the touches the pointer model
/// has, refusing it fails the pinch until every finger is up.
struct VNCTwoFingerIntent: Equatable {
    private var startSpread: CGFloat?
    private var startMiddle = CGPoint.zero
    private(set) var spreadChange: CGFloat = 0
    private(set) var travel: CGFloat = 0

    /// The fingers that are down, in points that do not move with the
    /// canvas (window coordinates). Any number but two starts over.
    mutating func update(touches: [CGPoint]) {
        guard touches.count == 2 else {
            self = VNCTwoFingerIntent()
            return
        }
        let spread = hypot(touches[0].x - touches[1].x, touches[0].y - touches[1].y)
        let middle = CGPoint(x: (touches[0].x + touches[1].x) / 2, y: (touches[0].y + touches[1].y) / 2)
        guard let startSpread else {
            self.startSpread = spread
            startMiddle = middle
            return
        }
        spreadChange = abs(spread - startSpread)
        travel = hypot(middle.x - startMiddle.x, middle.y - startMiddle.y)
    }

    /// True: the fingers have moved apart or together at least as far as they
    /// have travelled together, and the host has not been scrolled yet.
    func prefersPinch(hostScrolled: Bool) -> Bool {
        !hostScrolled && spreadChange >= travel
    }
}

/// Which two of the canvas's gesture recognizers may run at the same time.
/// UIKit asks the delegate of each recognizer of a pair, and one "yes" lets
/// both run (UIGestureRecognizer.h: "returning YES is guaranteed to allow
/// simultaneous recognition. returning NO is not guaranteed to prevent"), so
/// the answer must not depend on the order of the two. Pure.
enum VNCCanvasGesture: Hashable, Sendable, CaseIterable {
    /// Touch mode's recognizers, which act on the host.
    case tap, longPress, drag, twoFingerTap, twoFingerScroll
    /// The scroll view's own, which move and zoom the canvas.
    case canvasPan, canvasPinch
    /// Anything else (a recognizer UIKit or SwiftUI added).
    case other

    /// The pairs that never run together. Every other pair may, as before.
    private static let exclusive: [Set<VNCCanvasGesture>] = [
        // A press held for half a second is a right click. A tap may take
        // over a second, so without this pair the same press was a left
        // click too when it lifted, on whatever the right click had opened
        // (seen in the simulator). A quick tap ends before a long press
        // begins, so it is not affected.
        [.tap, .longPress],
        [.drag, .canvasPan],                // the old rule, now in both orders
        // Whichever begins first: a pinch whose first finger has already
        // moved must not hold the host's button down while it zooms.
        [.drag, .canvasPinch],
        [.drag, .twoFingerScroll],          // a scroll must not also drag
        [.drag, .twoFingerTap],
        [.twoFingerScroll, .canvasPinch],   // scroll or zoom, never both
        [.twoFingerScroll, .canvasPan],
        [.twoFingerScroll, .longPress],
        [.twoFingerScroll, .twoFingerTap],
        [.twoFingerTap, .tap],
        [.twoFingerTap, .longPress],
        // The tap recognizer sits on the view the pinch zooms, where two
        // pinching fingers hardly move: without this pair every pinch ended
        // in a right click on the host (seen in the simulator).
        [.twoFingerTap, .canvasPinch],
    ]

    static func mayRunTogether(_ first: VNCCanvasGesture, _ second: VNCCanvasGesture) -> Bool {
        !exclusive.contains([first, second])
    }

    /// What the canvas knows at the moment one of its recognizers asks to
    /// begin.
    struct Moment: Equatable {
        var controlEnabled: Bool
        var pointerMode: VNCPointerMode
        /// A two-finger scroll of this touch sequence has already reached
        /// the host.
        var hostScrolled: Bool
        /// How many fingers are down on the canvas.
        var fingerCount: Int
        /// Trackpad mode: what the two fingers on the surface have done.
        var fingers: VNCTwoFingerIntent
        /// The canvas's own pinch is zooming it.
        var canvasZooming: Bool
        /// There is somewhere to pan to.
        var zoomedIn: Bool
    }

    /// Whether this recognizer may begin. A refusal fails it for the rest
    /// of the touch sequence. Nil: not the canvas's to decide.
    ///
    /// - The canvas's pinch: always in view-only. In Control mode only with
    ///   two fingers: a third makes it the canvas's pan, and fingers that
    ///   land one after the other were a pinch before they were three. In
    ///   Trackpad mode the fingers then decide, once (more spread than
    ///   travel is a pinch, unless the host was scrolled already). In Touch
    ///   mode whichever of the scroll and the pinch began first wins.
    /// - The two-finger scroll: not while the canvas zooms, so a zoom is not
    ///   turned into a scroll half way.
    /// - The canvas's pan, which takes three fingers in Control mode: only
    ///   when the canvas is zoomed in.
    func mayBegin(at moment: Moment) -> Bool? {
        switch self {
        case .canvasPinch:
            guard moment.controlEnabled else { return true }
            guard moment.fingerCount <= 2 else { return false }
            switch moment.pointerMode {
            case .trackpad: return moment.fingers.prefersPinch(hostScrolled: moment.hostScrolled)
            case .touch: return !moment.hostScrolled
            }
        case .twoFingerScroll:
            return !moment.canvasZooming
        case .canvasPan:
            return moment.controlEnabled ? moment.zoomedIn : nil
        case .tap, .longPress, .drag, .twoFingerTap, .other:
            return nil
        }
    }
}

/// "While the keyboard is up, the view follows the remote pointer." The
/// laptop pose always has a keyboard up: the drawn one below the fold.
enum VNCPointerFollow {
    /// Why the canvas asks.
    enum Trigger: Sendable, CaseIterable {
        /// The cursor's position changed.
        case pointerMoved
        /// The keyboard came up, or the canvas changed size.
        case viewportChanged
    }

    /// Whether the canvas moves its content to show the pointer.
    ///
    /// In Touch mode a change of the cursor's position is never followed:
    /// every position the app sends is under a finger, so following it would
    /// move the content under that finger, which moves the pointer again,
    /// and a tap near an edge would shift the picture under the second tap
    /// of a double click. There the view follows only when the visible part
    /// changes while the keyboard is up.
    ///
    /// `movedByTrackpad`: the pointer was last moved from the trackpad below
    /// the fold. Then no finger on the canvas is over it, whatever the mode,
    /// and it is followed.
    static func follows(_ trigger: Trigger, zoomed: Bool, controlEnabled: Bool, touchMode: Bool,
                        keyboardUp: Bool, userMovingCanvas: Bool, movedByTrackpad: Bool = false) -> Bool {
        guard zoomed, controlEnabled, !userMovingCanvas else { return false }
        switch trigger {
        case .pointerMoved: return !touchMode || movedByTrackpad
        case .viewportChanged: return keyboardUp || !touchMode
        }
    }

    /// The content offset that brings `point` (in the scroll view's content
    /// coordinates, zoom applied) at least `margin` inside the visible part,
    /// moving no further than needed and never beyond the content. Nil when
    /// it already is inside.
    static func offset(toShow point: CGPoint, from offset: CGPoint, viewport: CGSize, content: CGSize,
                       margin: CGFloat = 48) -> CGPoint? {
        let inset = min(margin, viewport.width / 4, viewport.height / 4)
        var next = offset
        if point.x < offset.x + inset { next.x = point.x - inset }
        if point.x > offset.x + viewport.width - inset { next.x = point.x - viewport.width + inset }
        if point.y < offset.y + inset { next.y = point.y - inset }
        if point.y > offset.y + viewport.height - inset { next.y = point.y - viewport.height + inset }
        next.x = min(max(next.x, 0), max(0, content.width - viewport.width))
        next.y = min(max(next.y, 0), max(0, content.height - viewport.height))
        return next == offset ? nil : next
    }
}

/// The canvas changes shape while it is zoomed, and its content is laid out
/// again for the new shape; this says which zoom and which offset then show
/// the same place of the remote screen. "Folding keeps zoom": a fold keeps
/// one remote pixel as large on the glass. A rotation, or a keyboard that
/// went away, keeps the zoom itself. Pure.
enum VNCCanvasRefit {
    struct View: Equatable {
        /// The scroll view's zoom scale: 1 is the whole picture, fitted.
        var zoom: CGFloat
        /// Its content offset.
        var offset: CGPoint
    }

    /// What stays the same.
    enum Scale: Equatable {
        /// One remote pixel is as large on the glass as before: a fold, where
        /// the canvas changes its height and the fitted picture its size.
        case onTheGlass
        /// The zoom scale: the phone turned, or the canvas grew taller than
        /// its zoomed layout because the keyboard went away.
        case zoom
    }

    /// - Parameters:
    ///   - view: what the canvas showed before its size changed.
    ///   - scale: what stays the same.
    ///   - viewport: how much of the content was visible then: the canvas's
    ///     size before the change.
    ///   - container: the size the content was laid out for. Not always the
    ///     viewport: a canvas that was zoomed when the keyboard changed its
    ///     size keeps the layout it had.
    ///   - next: the canvas's size now, which the content is about to be laid
    ///     out for.
    ///   - content: the remote screen's size in pixels (zero: not known yet).
    ///   - limits: the scroll view's minimum and maximum zoom.
    /// - Returns: the zoom and the offset to set once the content has been
    ///   laid out for `next`. The zoom is as `scale` says, as far as the
    ///   limits allow, and the place that was in the middle is in the middle
    ///   again, as far as the picture's edges allow.
    static func keeping(_ view: View, scale: Scale, viewport: CGSize, laidOutFor container: CGSize,
                        to next: CGSize, content: CGSize, limits: ClosedRange<CGFloat>) -> View {
        let old = VNCPointMapping.fittedRect(content: content, in: container)
        let new = VNCPointMapping.fittedRect(content: content, in: next)
        let known = old.width > 0 && new.width > 0
        guard view.zoom > limits.lowerBound else { return View(zoom: limits.lowerBound, offset: .zero) }
        let wanted: CGFloat
        switch scale {
        case .onTheGlass:
            // Without a picture there is no pixel to keep the size of.
            guard known else { return View(zoom: limits.lowerBound, offset: .zero) }
            wanted = view.zoom * old.width / new.width
        case .zoom:
            wanted = view.zoom
        }
        let zoom = min(max(wanted, limits.lowerBound), limits.upperBound)
        // The middle of what was visible, as a fraction of the picture; on
        // its edge when the middle was in the margin beside it. With no
        // picture yet, the middle of the content.
        var middle = CGPoint(x: next.width * zoom / 2, y: next.height * zoom / 2)
        if known {
            let x = (view.offset.x + viewport.width / 2) / view.zoom
            let y = (view.offset.y + viewport.height / 2) / view.zoom
            let u = min(max((x - old.minX) / old.width, 0), 1)
            let v = min(max((y - old.minY) / old.height, 0), 1)
            middle = CGPoint(x: (new.minX + u * new.width) * zoom, y: (new.minY + v * new.height) * zoom)
        }
        let largestX = next.width * (zoom - 1)
        let largestY = next.height * (zoom - 1)
        return View(zoom: zoom, offset: CGPoint(x: min(max(middle.x - next.width / 2, 0), largestX),
                                                y: min(max(middle.y - next.height / 2, 0), largestY)))
    }
}
