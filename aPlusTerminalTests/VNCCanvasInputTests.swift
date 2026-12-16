import CoreGraphics
import RemoteCore
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import aPlusTerminal

/// The canvas's pointer input: whose a touch is in view-only, Touch and
/// Trackpad mode, Touch mode's two-finger tap and scroll, the one decision
/// between a scroll for the host and a zoom of the canvas, which recognizers
/// may run together, when the canvas moves its content to show the pointer,
/// and what it shows again when it changes shape while zoomed. On the real
/// canvas view, as `VNCCanvasGeometryTests` builds one,
/// and on the pure rules of `VNCCanvasInput.swift`.
///
/// What no unit test can make is a touch: the handlers are called with
/// recognizers whose state and location the test scripts, and the trackpad
/// surface is given finger positions through the call its touch handlers end
/// in. That real fingers produce those calls is for the UI tests and a device.
@MainActor
final class VNCCanvasInputTests: XCTestCase {
    private let content = CGSize(width: 1920, height: 1080)

    private var sent: [Sent] = []
    private var taps: [CGPoint] = []

    private struct Sent: Equatable {
        var action: VNCPointerAction
        var point: CGPoint
    }

    override func setUp() {
        super.setUp()
        sent = []
        taps = []
    }

    /// A canvas of an iPhone's portrait size showing a 1920 by 1080 screen:
    /// the picture is 400 by 225 points, from y 337.5, with a black margin
    /// above and below.
    private func makeCanvas(control: Bool, mode: VNCPointerMode, cursor: CGPoint? = nil) -> VNCCanvasScrollView {
        let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 900))
        canvas.layoutIfNeeded()
        canvas.onPointer = { [unowned self] action, point in
            self.sent.append(Sent(action: action, point: point))
        }
        canvas.onTap = { [unowned self] point in
            self.taps.append(point)
        }
        canvas.input = VNCCanvasScrollView.InputState(pointerMode: mode, keyboardUp: false)
        show(cursor, on: canvas, control: control)
        return canvas
    }

    private func show(_ cursor: CGPoint?, on canvas: VNCCanvasScrollView, control: Bool) {
        canvas.display(size: content, cursor: .init(shape: nil, hotspot: .zero, position: cursor),
                       controlEnabled: control)
    }

    /// The picture's pixel under a point of `imageView`.
    private func pixel(at point: CGPoint, in canvas: VNCCanvasScrollView) -> CGPoint? {
        VNCPointMapping.framebufferPoint(from: point, content: content, container: canvas.imageView.bounds.size)
    }

    /// The remote pixel that is shown at `point` of the canvas's content
    /// (the scroll view's own coordinates, zoom applied).
    private func pixel(atContent point: CGPoint, in canvas: VNCCanvasScrollView) throws -> CGPoint {
        try XCTUnwrap(pixel(at: canvas.convert(point, to: canvas.imageView), in: canvas))
    }

    /// Where the canvas shows a remote pixel, in its content's coordinates.
    private func contentPoint(of pixel: CGPoint, in canvas: VNCCanvasScrollView) -> CGPoint {
        let inImage = VNCPointMapping.viewPoint(from: pixel, content: content,
                                                container: canvas.imageView.bounds.size)
        return canvas.imageView.convert(inImage, to: canvas)
    }

    private var touchRecognizers: (VNCCanvasScrollView) -> [UIGestureRecognizer] {
        { [$0.tapRecognizer, $0.longPressRecognizer, $0.dragRecognizer,
           $0.twoFingerTapRecognizer, $0.twoFingerScrollRecognizer] }
    }

    // MARK: - A14. Whose a touch is

    /// The most fingers UIKit gives the pan of a scroll view that zooms,
    /// which is what the canvas has in view-only (two on iOS 26.5; a scroll
    /// view that does not zoom has no limit).
    private var zoomablePanTouches: Int {
        let scroll = UIScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        return scroll.panGestureRecognizer.maximumNumberOfTouches
    }

    func testViewOnlyLeavesEveryTouchToTheCanvasItself() {
        let untouched = zoomablePanTouches
        XCTAssertGreaterThanOrEqual(untouched, 1)
        for mode in VNCPointerMode.allCases {
            let canvas = makeCanvas(control: false, mode: mode)
            XCTAssertEqual(canvas.panGestureRecognizer.minimumNumberOfTouches, 1, "one finger pans: \(mode)")
            XCTAssertEqual(canvas.panGestureRecognizer.maximumNumberOfTouches, untouched, "as UIKit set it: \(mode)")
            XCTAssertEqual(touchRecognizers(canvas).map(\.isEnabled), [false, false, false, false, false], "\(mode)")
            XCTAssertFalse(canvas.trackpadSurface.isUserInteractionEnabled, "\(mode)")
            XCTAssertFalse(canvas.trackpadSurface.isAccessibilityElement, "\(mode)")
            XCTAssertTrue(canvas.delaysContentTouches, "\(mode)")
            XCTAssertEqual(canvas.accessibilityValue, "View only", "\(mode)")
        }
    }

    func testTouchModeGivesOneAndTwoFingersToItsRecognizers() {
        let canvas = makeCanvas(control: true, mode: .touch)
        XCTAssertEqual(canvas.panGestureRecognizer.minimumNumberOfTouches, 3, "three fingers pan the canvas")
        XCTAssertEqual(canvas.panGestureRecognizer.maximumNumberOfTouches, 3)
        XCTAssertEqual(touchRecognizers(canvas).map(\.isEnabled), [true, true, true, true, true])
        XCTAssertFalse(canvas.trackpadSurface.isUserInteractionEnabled)
        XCTAssertFalse(canvas.trackpadSurface.isAccessibilityElement)
        XCTAssertTrue(canvas.delaysContentTouches)
        XCTAssertEqual(canvas.accessibilityValue, "Touch")
        XCTAssertEqual(canvas.twoFingerTapRecognizer.numberOfTouchesRequired, 2)
        XCTAssertEqual(canvas.twoFingerScrollRecognizer.minimumNumberOfTouches, 2)
        XCTAssertEqual(canvas.twoFingerScrollRecognizer.maximumNumberOfTouches, 2)
        XCTAssertEqual(canvas.dragRecognizer.maximumNumberOfTouches, 1)
    }

    func testTrackpadModeGivesEveryTouchToTheSurface() {
        let canvas = makeCanvas(control: true, mode: .trackpad)
        XCTAssertEqual(canvas.panGestureRecognizer.minimumNumberOfTouches, 3)
        XCTAssertEqual(canvas.panGestureRecognizer.maximumNumberOfTouches, 3)
        XCTAssertEqual(touchRecognizers(canvas).map(\.isEnabled), [false, false, false, false, false])
        XCTAssertTrue(canvas.trackpadSurface.isUserInteractionEnabled)
        XCTAssertTrue(canvas.trackpadSurface.isAccessibilityElement)
        XCTAssertFalse(canvas.delaysContentTouches, "a touch reaches the trackpad at once")
        XCTAssertEqual(canvas.accessibilityValue, "Trackpad")
        XCTAssertEqual(canvas.trackpadSurface.accessibilityIdentifier, "monitor.canvas.trackpad")
        XCTAssertTrue(canvas.trackpadSurface.accessibilityTraits.contains(.allowsDirectInteraction))
    }

    func testTheTableFollowsEveryChangeOfControlAndOfTheMode() {
        let untouched = zoomablePanTouches
        let canvas = makeCanvas(control: true, mode: .trackpad)
        canvas.input.pointerMode = .touch
        XCTAssertEqual(touchRecognizers(canvas).map(\.isEnabled), [true, true, true, true, true])
        XCTAssertFalse(canvas.trackpadSurface.isUserInteractionEnabled)
        XCTAssertTrue(canvas.delaysContentTouches)

        canvas.input.pointerMode = .trackpad
        XCTAssertEqual(touchRecognizers(canvas).map(\.isEnabled), [false, false, false, false, false])
        XCTAssertTrue(canvas.trackpadSurface.isUserInteractionEnabled)
        XCTAssertFalse(canvas.delaysContentTouches)

        show(nil, on: canvas, control: false)
        XCTAssertEqual(canvas.panGestureRecognizer.minimumNumberOfTouches, 1)
        XCTAssertEqual(canvas.panGestureRecognizer.maximumNumberOfTouches, untouched, "put back as it was")
        XCTAssertFalse(canvas.trackpadSurface.isUserInteractionEnabled)
        XCTAssertTrue(canvas.delaysContentTouches)
        XCTAssertEqual(canvas.accessibilityValue, "View only")

        // The keyboard coming up changes none of it.
        show(nil, on: canvas, control: true)
        canvas.input.keyboardUp = true
        XCTAssertTrue(canvas.trackpadSurface.isUserInteractionEnabled)
        XCTAssertEqual(canvas.panGestureRecognizer.minimumNumberOfTouches, 3)
    }

    /// The trackpad is the whole canvas, the black margin included, and only
    /// in Trackpad mode: in the other two a touch reaches the picture's view.
    func testTheSurfaceIsHitOnlyInTrackpadModeAndCoversTheMarginToo() {
        let inMargin = CGPoint(x: 200, y: 60)
        let onPicture = CGPoint(x: 200, y: 450)

        let trackpad = makeCanvas(control: true, mode: .trackpad)
        XCTAssertEqual(trackpad.trackpadSurface.frame, trackpad.imageView.bounds)
        XCTAssertTrue(trackpad.hitTest(inMargin, with: nil) === trackpad.trackpadSurface)
        XCTAssertTrue(trackpad.hitTest(onPicture, with: nil) === trackpad.trackpadSurface)

        let touch = makeCanvas(control: true, mode: .touch)
        XCTAssertTrue(touch.hitTest(onPicture, with: nil) === touch.imageView)
        XCTAssertTrue(touch.hitTest(inMargin, with: nil) === touch.imageView)

        let viewOnly = makeCanvas(control: false, mode: .trackpad)
        XCTAssertTrue(viewOnly.hitTest(onPicture, with: nil) === viewOnly.imageView)

        // Zoomed, the surface is still all of the zooming view.
        trackpad.setZoomScale(3, animated: false)
        trackpad.layoutIfNeeded()
        XCTAssertEqual(trackpad.trackpadSurface.frame, trackpad.imageView.bounds)
        XCTAssertEqual(trackpad.imageView.bounds.size, CGSize(width: 400, height: 900))
    }

    /// A tap on the trackpad clicks where the pointer is, not where the
    /// finger is.
    func testATapInTrackpadModeClicksWhereThePointerIs() {
        let pointer = CGPoint(x: 100, y: 200)
        let canvas = makeCanvas(control: true, mode: .trackpad, cursor: pointer)
        canvas.trackpadSurface.touchesChanged(to: [1: CGPoint(x: 350, y: 800)], at: 10)
        canvas.trackpadSurface.touchesChanged(to: [:], at: 10.1)
        XCTAssertEqual(sent, [Sent(action: .leftDown, point: pointer), Sent(action: .leftUp, point: pointer)])
        XCTAssertEqual(taps, [], "no direct tap in Trackpad mode")

        // And from where the session says the pointer is, when it says so.
        sent = []
        canvas.hostCursor = { CGPoint(x: 640, y: 400) }
        canvas.trackpadSurface.touchesChanged(to: [1: CGPoint(x: 20, y: 20)], at: 20)
        canvas.trackpadSurface.touchesChanged(to: [:], at: 20.1)
        XCTAssertEqual(sent.map(\.point), [CGPoint(x: 640, y: 400), CGPoint(x: 640, y: 400)])
    }

    /// Touch mode, a drag in progress, and the mode changes under the
    /// finger: the button comes up once, and the drag's own end sends nothing.
    func testAModeSwitchDuringATouchDragReleasesTheButtonOnce() throws {
        let canvas = makeCanvas(control: true, mode: .touch)
        let drag = ScriptedPan()
        let start = CGPoint(x: 100, y: 400)
        let startPixel = try XCTUnwrap(pixel(at: start, in: canvas))
        drag.scriptedLocation = start
        drag.scriptedState = .began
        canvas.handleDrag(drag)
        XCTAssertEqual(sent, [Sent(action: .move, point: startPixel), Sent(action: .leftDown, point: startPixel)])
        // The session's cursor follows the drag; the canvas is shown it.
        show(startPixel, on: canvas, control: true)

        sent = []
        canvas.input.pointerMode = .trackpad
        XCTAssertEqual(sent, [Sent(action: .leftUp, point: startPixel)], "the switch releases the button")

        sent = []
        drag.scriptedState = .cancelled
        canvas.handleDrag(drag)
        drag.scriptedState = .ended
        canvas.handleDrag(drag)
        XCTAssertEqual(sent, [], "and the drag's own end does not release it again")
    }

    func testControlGoingOffOrAFoldDuringATouchDragReleasesTheButtonOnce() throws {
        for way in ["view only", "fold"] {
            sent = []
            let canvas = makeCanvas(control: true, mode: .touch)
            let drag = ScriptedPan()
            drag.scriptedLocation = CGPoint(x: 100, y: 400)
            drag.scriptedState = .began
            canvas.handleDrag(drag)
            XCTAssertEqual(sent.map(\.action), [.move, .leftDown], way)
            sent = []
            if way == "fold" {
                canvas.laptopLayout = true
            } else {
                show(nil, on: canvas, control: false)
            }
            XCTAssertEqual(sent.map(\.action), [.leftUp], way)
            sent = []
            drag.scriptedState = .ended
            canvas.handleDrag(drag)
            XCTAssertEqual(sent, [], way)
        }
    }

    /// Trackpad mode, a tap-and-drag holding the button, and the mode
    /// changes: the model lets go, as when the system takes its touches.
    func testAModeSwitchDuringATrackpadDragReleasesTheButtonOnce() {
        let pointer = CGPoint(x: 500, y: 500)
        let canvas = makeCanvas(control: true, mode: .trackpad, cursor: pointer)
        let surface = canvas.trackpadSurface
        // A tap, then a touch inside the drag window that travels.
        surface.touchesChanged(to: [1: CGPoint(x: 100, y: 100)], at: 1)
        surface.touchesChanged(to: [:], at: 1.05)
        surface.touchesChanged(to: [2: CGPoint(x: 100, y: 100)], at: 1.15)
        surface.touchesChanged(to: [2: CGPoint(x: 130, y: 100)], at: 1.2)
        XCTAssertEqual(sent.map(\.action), [.leftDown, .leftUp, .leftDown, .move], "a click, then the drag's button")

        sent = []
        canvas.input.pointerMode = .touch
        XCTAssertEqual(sent.map(\.action), [.leftUp])
        // The finger is still down. It moves on and lifts soon after, which
        // would be a tap of its own: nothing more is sent.
        sent = []
        surface.touchesChanged(to: [2: CGPoint(x: 133, y: 100)], at: 1.25)
        surface.touchesChanged(to: [:], at: 1.3)
        XCTAssertEqual(sent, [])
        canvas.input.pointerMode = .trackpad
        XCTAssertEqual(sent, [], "nothing is held any more")
    }

    /// The screen folds under a finger that is still: whatever that finger
    /// does until it has lifted is nothing, a finger that lands beside it is
    /// a gesture of its own, and the next touch is a trackpad's again.
    func testAFoldUnderAFingerOnTheTrackpadIsNoTap() {
        let pointer = CGPoint(x: 500, y: 500)
        let canvas = makeCanvas(control: true, mode: .trackpad, cursor: pointer)
        let surface = canvas.trackpadSurface
        surface.touchesChanged(to: [1: CGPoint(x: 100, y: 100)], at: 1)
        canvas.laptopLayout = true
        surface.touchesChanged(to: [1: CGPoint(x: 103, y: 100)], at: 1.05)
        surface.touchesChanged(to: [:], at: 1.1)
        XCTAssertEqual(sent, [], "a click for a finger that was only resting")

        // The next touch, with the same identity (UIKit may use a touch
        // object again): a tap.
        surface.touchesChanged(to: [1: CGPoint(x: 100, y: 100)], at: 2)
        surface.touchesChanged(to: [:], at: 2.1)
        XCTAssertEqual(sent.map(\.action), [.leftDown, .leftUp])

        // A second finger beside one that is spent.
        sent = []
        surface.touchesChanged(to: [1: CGPoint(x: 100, y: 100)], at: 3)
        canvas.laptopLayout = false
        surface.touchesChanged(to: [1: CGPoint(x: 100, y: 100), 2: CGPoint(x: 200, y: 100)], at: 3.5)
        surface.touchesChanged(to: [1: CGPoint(x: 100, y: 100)], at: 3.6)
        XCTAssertEqual(sent.map(\.action), [.leftDown, .leftUp], "one finger's tap, not two fingers' right click")
        surface.touchesChanged(to: [:], at: 3.7)
        XCTAssertEqual(sent.count, 2)
    }

    /// The whole chain with a session: the session lets go first (buttons,
    /// then keys), and what the canvas sends after it changes nothing on the
    /// host.
    func testASessionThatChangesModeDuringADragLeavesNoButtonDown() throws {
        let factory = RecordingBackendFactory()
        let server = Server(name: "studio", host: "example.invalid", port: 5900, username: "u",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none)
        XCTAssertEqual(server.effectiveVNCPointerMode, .touch)
        let session = VNCMonitorSession(server: server, passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: factory.make)
        session.connect()
        factory.latest.comeUp(size: content)
        session.setControlEnabled(true)

        let canvas = makeCanvas(control: true, mode: .touch)
        canvas.onPointer = { [weak session] action, point in session?.sendPointer(action, at: point) }
        canvas.hostCursor = { [weak session] in session?.cursorPosition }
        let drag = ScriptedPan()
        drag.scriptedLocation = CGPoint(x: 100, y: 400)
        drag.scriptedState = .began
        canvas.handleDrag(drag)
        XCTAssertEqual(factory.latest.take(), "P[]@480,300 P[L]@480,300")

        var saved = server
        saved.vncPointerMode = .trackpad
        session.adoptInputSettings(from: saved)
        XCTAssertEqual(factory.latest.take(), "P[]@480,300", "the session releases the button")
        // SwiftUI then shows the canvas the session's new mode.
        canvas.input.pointerMode = session.server.effectiveVNCPointerMode
        show(session.cursorPosition, on: canvas, control: true)
        drag.scriptedState = .ended
        canvas.handleDrag(drag)
        let after = factory.latest.events
        XCTAssertLessThanOrEqual(after.count, 1, "at most the canvas's own release: \(factory.latest.text)")
        for event in after {
            XCTAssertEqual(event, .pointer(x: 480, y: 300, buttons: []), "nothing goes down again")
        }
    }

    // MARK: - A15. Touch mode's two-finger tap and scroll

    func testATwoFingerTapIsOneRightClickUnderTheMiddleOfTheFingers() throws {
        let canvas = makeCanvas(control: true, mode: .touch)
        let tap = ScriptedTap()
        // The recognizer's location is the middle of its two fingers.
        tap.scriptedLocation = CGPoint(x: 100, y: 400)
        canvas.handleTwoFingerTap(tap)
        let expected = try XCTUnwrap(pixel(at: tap.scriptedLocation, in: canvas))
        XCTAssertEqual(expected, CGPoint(x: 480, y: 300))
        XCTAssertEqual(sent, [Sent(action: .rightClick, point: expected)])
        XCTAssertEqual(taps, [], "a right click comes with no left click")
    }

    func testATwoFingerTapInTheMarginSendsNothing() {
        let canvas = makeCanvas(control: true, mode: .touch)
        let tap = ScriptedTap()
        tap.scriptedLocation = CGPoint(x: 200, y: 100)
        XCTAssertNil(pixel(at: tap.scriptedLocation, in: canvas), "above the picture")
        canvas.handleTwoFingerTap(tap)
        XCTAssertEqual(sent, [])
    }

    /// Forty points up are two wheel steps and eight points kept: seven more
    /// are still no step, and the eighth is.
    func testTwoFingersMovingUpFortyPointsAreTwoWheelStepsAndEightPointsAreKept() throws {
        XCTAssertEqual(VNCTrackpadModel.pointsPerScrollStep, 16)
        let canvas = makeCanvas(control: true, mode: .touch)
        let scroll = ScriptedPan()
        scroll.scriptedLocation = CGPoint(x: 200, y: 450)
        let under = try XCTUnwrap(pixel(at: scroll.scriptedLocation, in: canvas))
        scroll.scriptedState = .began
        canvas.handleTwoFingerScroll(scroll)
        XCTAssertEqual(sent, [], "nothing before the fingers travel")

        scroll.scriptedState = .changed
        scroll.scriptedTranslation = CGPoint(x: 0, y: -40)
        canvas.handleTwoFingerScroll(scroll)
        // Fingers moving up show what is below: the wheel turns down.
        XCTAssertEqual(sent, [Sent(action: .scroll(.down), point: under), Sent(action: .scroll(.down), point: under)])
        XCTAssertEqual(scroll.scriptedTranslation, .zero, "the travel is taken, so the next callback brings only what is new")

        sent = []
        scroll.scriptedTranslation = CGPoint(x: 0, y: -7)
        canvas.handleTwoFingerScroll(scroll)
        XCTAssertEqual(sent, [], "8 + 7 points: no step yet")
        scroll.scriptedTranslation = CGPoint(x: 0, y: -1)
        canvas.handleTwoFingerScroll(scroll)
        XCTAssertEqual(sent, [Sent(action: .scroll(.down), point: under)], "the kept 8 points count")

        // A new gesture starts from nothing.
        sent = []
        scroll.scriptedState = .ended
        canvas.handleTwoFingerScroll(scroll)
        scroll.scriptedState = .began
        scroll.scriptedTranslation = CGPoint(x: 0, y: -15)
        canvas.handleTwoFingerScroll(scroll)
        XCTAssertEqual(sent, [])
    }

    /// The four directions are the trackpad model's: the same finger travel
    /// through the model gives the same wheel steps.
    func testTheTwoFingerScrollTurnsTheWheelTheWayTheTrackpadModelDoes() {
        let travels: [(CGPoint, VNCScrollDirection)] = [
            (CGPoint(x: 0, y: -16), .down), (CGPoint(x: 0, y: 16), .up),
            (CGPoint(x: -16, y: 0), .right), (CGPoint(x: 16, y: 0), .left),
        ]
        for (travel, direction) in travels {
            sent = []
            let canvas = makeCanvas(control: true, mode: .touch)
            let scroll = ScriptedPan()
            scroll.scriptedLocation = CGPoint(x: 200, y: 450)
            scroll.scriptedState = .began
            canvas.handleTwoFingerScroll(scroll)
            scroll.scriptedState = .changed
            scroll.scriptedTranslation = travel
            canvas.handleTwoFingerScroll(scroll)
            XCTAssertEqual(sent.map(\.action), [.scroll(direction)], "\(travel)")

            var model = VNCTrackpadModel(framebufferSize: content)
            _ = model.update(touches: [1: CGPoint(x: 100, y: 100), 2: CGPoint(x: 140, y: 100)], at: 0, cursor: nil)
            let events = model.update(touches: [1: CGPoint(x: 100 + travel.x, y: 100 + travel.y),
                                                2: CGPoint(x: 140 + travel.x, y: 100 + travel.y)],
                                      at: 0.05, cursor: nil)
            XCTAssertEqual(events.map(\.action), sent.map(\.action), "the model, for \(travel)")
        }
    }

    func testATwoFingerScrollInTheMarginSendsNothing() {
        let canvas = makeCanvas(control: true, mode: .touch)
        let scroll = ScriptedPan()
        scroll.scriptedLocation = CGPoint(x: 200, y: 100)
        scroll.scriptedState = .began
        canvas.handleTwoFingerScroll(scroll)
        scroll.scriptedState = .changed
        scroll.scriptedTranslation = CGPoint(x: 0, y: -64)
        canvas.handleTwoFingerScroll(scroll)
        XCTAssertEqual(sent, [])
    }

    // MARK: - A16. Two fingers: a scroll for the host or a zoom of the canvas

    func testASpreadPrefersThePinchAndTravelTogetherDoesNot() {
        var spread = VNCTwoFingerIntent()
        spread.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        XCTAssertEqual(spread.spreadChange, 0)
        XCTAssertEqual(spread.travel, 0)
        spread.update(touches: [CGPoint(x: 80, y: 300), CGPoint(x: 220, y: 300)])
        XCTAssertEqual(spread.spreadChange, 40, accuracy: 1e-9)
        XCTAssertEqual(spread.travel, 0, accuracy: 1e-9)
        XCTAssertTrue(spread.prefersPinch(hostScrolled: false))
        XCTAssertFalse(spread.prefersPinch(hostScrolled: true), "never after the host scrolled")

        var together = VNCTwoFingerIntent()
        together.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        together.update(touches: [CGPoint(x: 100, y: 270), CGPoint(x: 200, y: 270)])
        XCTAssertEqual(together.spreadChange, 0, accuracy: 1e-9)
        XCTAssertEqual(together.travel, 30, accuracy: 1e-9)
        XCTAssertFalse(together.prefersPinch(hostScrolled: false))

        // Fingers closing in are a pinch too.
        var closing = VNCTwoFingerIntent()
        closing.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        closing.update(touches: [CGPoint(x: 120, y: 300), CGPoint(x: 180, y: 300)])
        XCTAssertTrue(closing.prefersPinch(hostScrolled: false))

        // A little of both goes to whichever the fingers did more of.
        var mixed = VNCTwoFingerIntent()
        mixed.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        mixed.update(touches: [CGPoint(x: 95, y: 280), CGPoint(x: 205, y: 280)])
        XCTAssertEqual(mixed.spreadChange, 10, accuracy: 1e-9)
        XCTAssertEqual(mixed.travel, 20, accuracy: 1e-9)
        XCTAssertFalse(mixed.prefersPinch(hostScrolled: false))
    }

    func testOneOrThreeFingersStartTheTwoFingerQuestionOver() {
        var intent = VNCTwoFingerIntent()
        intent.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        intent.update(touches: [CGPoint(x: 100, y: 200), CGPoint(x: 200, y: 200)])
        XCTAssertEqual(intent.travel, 100, accuracy: 1e-9)
        intent.update(touches: [CGPoint(x: 100, y: 200)])
        XCTAssertEqual(intent, VNCTwoFingerIntent(), "one finger")
        intent.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        intent.update(touches: [CGPoint(x: 100, y: 250), CGPoint(x: 200, y: 250)])
        XCTAssertEqual(intent.travel, 50, accuracy: 1e-9, "measured from where the two landed again")
        intent.update(touches: [CGPoint(x: 100, y: 250), CGPoint(x: 200, y: 250), CGPoint(x: 300, y: 250)])
        XCTAssertEqual(intent, VNCTwoFingerIntent(), "three fingers")
        intent.update(touches: [])
        XCTAssertEqual(intent, VNCTwoFingerIntent())
    }

    func testTheModelSaysItIsScrollingOnlyOnceAWheelStepWentOut() {
        var model = VNCTrackpadModel(framebufferSize: content)
        XCTAssertFalse(model.isScrolling)
        _ = model.update(touches: [1: CGPoint(x: 100, y: 100), 2: CGPoint(x: 140, y: 100)], at: 0, cursor: nil)
        XCTAssertFalse(model.isScrolling)
        var events = model.update(touches: [1: CGPoint(x: 100, y: 90), 2: CGPoint(x: 140, y: 90)], at: 0.02, cursor: nil)
        XCTAssertEqual(events, [])
        XCTAssertFalse(model.isScrolling, "ten points: no step yet")
        events = model.update(touches: [1: CGPoint(x: 100, y: 80), 2: CGPoint(x: 140, y: 80)], at: 0.04, cursor: nil)
        XCTAssertEqual(events.map(\.action), [.scroll(.down)])
        XCTAssertTrue(model.isScrolling)
        // The next gesture starts as no scroll.
        _ = model.update(touches: [:], at: 0.1, cursor: nil)
        _ = model.update(touches: [3: CGPoint(x: 100, y: 100), 4: CGPoint(x: 140, y: 100)], at: 1, cursor: nil)
        XCTAssertFalse(model.isScrolling)
    }

    func testThePinchIsAlwaysAllowedInViewOnly() throws {
        let canvas = makeCanvas(control: false, mode: .trackpad)
        let pinch = try XCTUnwrap(canvas.pinchGestureRecognizer)
        // Even with fingers the trackpad rule would call a scroll.
        canvas.trackpadSurface.touchesChanged(to: [1: CGPoint(x: 100, y: 300), 2: CGPoint(x: 200, y: 300)], at: 0)
        canvas.trackpadSurface.touchesChanged(to: [1: CGPoint(x: 100, y: 200), 2: CGPoint(x: 200, y: 200)], at: 0.1)
        XCTAssertTrue(canvas.pinchMayBegin())
        XCTAssertTrue(canvas.gestureRecognizerShouldBegin(pinch))
    }

    func testInTrackpadModeThePinchFollowsTheFingersAndNeverAScrollThatReachedTheHost() throws {
        let canvas = makeCanvas(control: true, mode: .trackpad, cursor: CGPoint(x: 960, y: 540))
        let pinch = try XCTUnwrap(canvas.pinchGestureRecognizer)
        let surface = canvas.trackpadSurface

        // Two fingers moving apart: a pinch, and the surface says the same
        // when UIKit asks it as the view the touches hit.
        surface.touchesChanged(to: [1: CGPoint(x: 150, y: 400), 2: CGPoint(x: 250, y: 400)], at: 0)
        surface.touchesChanged(to: [1: CGPoint(x: 140, y: 400), 2: CGPoint(x: 260, y: 400)], at: 0.02)
        XCTAssertTrue(canvas.gestureRecognizerShouldBegin(pinch))
        XCTAssertTrue(surface.gestureRecognizerShouldBegin(pinch), "one answer, whichever view UIKit asks")
        // The pinch begins, and UIKit takes the surface's touches away:
        // those two fingers are no right click.
        surface.touchesCancelled([], with: nil)
        XCTAssertEqual(sent, [])

        // Two fingers travelling together, not far enough for a wheel step.
        surface.touchesChanged(to: [1: CGPoint(x: 150, y: 400), 2: CGPoint(x: 250, y: 400)], at: 1)
        surface.touchesChanged(to: [1: CGPoint(x: 150, y: 390), 2: CGPoint(x: 250, y: 390)], at: 1.02)
        XCTAssertFalse(surface.isScrolling)
        XCTAssertFalse(canvas.gestureRecognizerShouldBegin(pinch), "more travel than spread")
        XCTAssertFalse(surface.gestureRecognizerShouldBegin(pinch))
        // A wheel step has gone out; from now on not even a wide spread zooms.
        surface.touchesChanged(to: [1: CGPoint(x: 150, y: 380), 2: CGPoint(x: 250, y: 380)], at: 1.04)
        XCTAssertTrue(surface.isScrolling)
        XCTAssertEqual(sent.map(\.action), [.scroll(.down)])
        surface.touchesChanged(to: [1: CGPoint(x: 50, y: 380), 2: CGPoint(x: 350, y: 380)], at: 1.06)
        XCTAssertGreaterThan(surface.intent.spreadChange, surface.intent.travel)
        XCTAssertFalse(canvas.gestureRecognizerShouldBegin(pinch), "the host was scrolled: this gesture stays a scroll")
        XCTAssertFalse(surface.gestureRecognizerShouldBegin(pinch))

        // What the surface is asked about any other recognizer is UIKit's
        // own answer.
        XCTAssertTrue(surface.gestureRecognizerShouldBegin(UITapGestureRecognizer()))
    }

    /// A unit test can put no recognizer into a state and start no zoom (a
    /// state set by hand does not stick, and `isZooming` stays false through
    /// a zoom made in code), so the two answers that depend on those are
    /// asked of the rule the canvas applies, and the canvas itself only
    /// where nothing has begun.
    func testInTouchModeThePinchMayBeginUnlessTheScrollHasBegun() throws {
        let canvas = makeCanvas(control: true, mode: .touch)
        let pinch = try XCTUnwrap(canvas.pinchGestureRecognizer)
        XCTAssertEqual(canvas.twoFingerScrollRecognizer.state, .possible)
        XCTAssertTrue(canvas.gestureRecognizerShouldBegin(pinch), "first to begin wins: nothing has begun")
        XCTAssertTrue(canvas.pinchMayBegin())

        var moment = VNCCanvasGesture.Moment(controlEnabled: true, pointerMode: .touch, hostScrolled: false,
                                             fingerCount: 2, fingers: VNCTwoFingerIntent(), canvasZooming: false,
                                             zoomedIn: false)
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true)
        moment.hostScrolled = true
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), false, "the scroll began first")
        // In Touch mode the fingers on the trackpad surface are not asked.
        var apart = VNCTwoFingerIntent()
        apart.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        apart.update(touches: [CGPoint(x: 100, y: 200), CGPoint(x: 200, y: 200)])
        XCTAssertFalse(apart.prefersPinch(hostScrolled: false))
        moment.hostScrolled = false
        moment.fingers = apart
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true)
        // View-only: always, whatever else is so.
        moment.controlEnabled = false
        moment.hostScrolled = true
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true)
        moment.pointerMode = .trackpad
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true)
    }

    func testInTrackpadModeTheRuleAsksTheFingersAndTheHostsScroll() {
        var apart = VNCTwoFingerIntent()
        apart.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        apart.update(touches: [CGPoint(x: 60, y: 300), CGPoint(x: 240, y: 300)])
        var together = VNCTwoFingerIntent()
        together.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        together.update(touches: [CGPoint(x: 100, y: 200), CGPoint(x: 200, y: 200)])
        var moment = VNCCanvasGesture.Moment(controlEnabled: true, pointerMode: .trackpad, hostScrolled: false,
                                             fingerCount: 2, fingers: apart, canvasZooming: false, zoomedIn: false)
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true)
        moment.hostScrolled = true
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), false)
        moment.hostScrolled = false
        moment.fingers = together
        XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), false)
    }

    /// Three fingers pan the canvas in Control mode. Fingers that land one
    /// after the other look like a pinch on the way, so a pinch may not
    /// begin once there are three, in either mode and whatever two of them
    /// have done; one or two may. In view-only nothing is refused.
    func testAPinchMayNotBeginWithThreeFingersDownInControlMode() {
        var apart = VNCTwoFingerIntent()
        apart.update(touches: [CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 300)])
        apart.update(touches: [CGPoint(x: 60, y: 300), CGPoint(x: 240, y: 300)])
        for mode in VNCPointerMode.allCases {
            for fingers in [VNCTwoFingerIntent(), apart] {
                var moment = VNCCanvasGesture.Moment(controlEnabled: true, pointerMode: mode, hostScrolled: false,
                                                     fingerCount: 2, fingers: fingers, canvasZooming: false,
                                                     zoomedIn: true)
                XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true, "\(mode)")
                moment.fingerCount = 3
                XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), false, "\(mode)")
                XCTAssertEqual(VNCCanvasGesture.canvasPan.mayBegin(at: moment), true, "the pan is theirs: \(mode)")
                moment.controlEnabled = false
                XCTAssertEqual(VNCCanvasGesture.canvasPinch.mayBegin(at: moment), true, "view-only: \(mode)")
            }
        }
    }

    /// The same on the canvas, in Trackpad mode, where the surface counts:
    /// two fingers land and move apart, then a third lands beside them.
    func testTheTrackpadSurfaceCountsTheFingersForThePinch() throws {
        let canvas = makeCanvas(control: true, mode: .trackpad, cursor: CGPoint(x: 960, y: 540))
        let pinch = try XCTUnwrap(canvas.pinchGestureRecognizer)
        let surface = canvas.trackpadSurface
        XCTAssertEqual(surface.fingerCount, 0)
        surface.touchesChanged(to: [1: CGPoint(x: 150, y: 400), 2: CGPoint(x: 250, y: 400)], at: 0)
        surface.touchesChanged(to: [1: CGPoint(x: 140, y: 400), 2: CGPoint(x: 260, y: 400)], at: 0.02)
        XCTAssertEqual(surface.fingerCount, 2)
        XCTAssertTrue(canvas.gestureRecognizerShouldBegin(pinch))
        let three = [1: CGPoint(x: 140, y: 400), 2: CGPoint(x: 260, y: 400), 3: CGPoint(x: 330, y: 400)]
        surface.touchesChanged(to: three, at: 0.1)
        XCTAssertEqual(surface.fingerCount, 3)
        XCTAssertFalse(canvas.gestureRecognizerShouldBegin(pinch))
        XCTAssertFalse(surface.gestureRecognizerShouldBegin(pinch), "one answer, whichever view UIKit asks")
        // A finger that was down when the mode changed does nothing more,
        // and is still a finger on the canvas.
        surface.cancel()
        XCTAssertEqual(surface.fingerCount, 3)
        surface.touchesCancelled([], with: nil)
        XCTAssertEqual(surface.fingerCount, 0)
    }

    func testTheScrollIsRefusedWhileTheCanvasZoomsAndThePanAtMinimumZoom() {
        for mode in VNCPointerMode.allCases {
            for control in [true, false] {
                var moment = VNCCanvasGesture.Moment(controlEnabled: control, pointerMode: mode, hostScrolled: false,
                                                     fingerCount: 2, fingers: VNCTwoFingerIntent(), canvasZooming: false,
                                                     zoomedIn: false)
                XCTAssertEqual(VNCCanvasGesture.twoFingerScroll.mayBegin(at: moment), true)
                // Three fingers in Control mode; in view-only the pan is
                // UIKit's own business.
                XCTAssertEqual(VNCCanvasGesture.canvasPan.mayBegin(at: moment), control ? false : nil)
                moment.canvasZooming = true
                XCTAssertEqual(VNCCanvasGesture.twoFingerScroll.mayBegin(at: moment), false,
                               "a zoom is not turned into a scroll")
                moment.zoomedIn = true
                XCTAssertEqual(VNCCanvasGesture.canvasPan.mayBegin(at: moment), control ? true : nil)
                // The others are never the canvas's to refuse.
                for gesture in [VNCCanvasGesture.tap, .longPress, .drag, .twoFingerTap, .other] {
                    XCTAssertNil(gesture.mayBegin(at: moment), "\(gesture)")
                }
            }
        }
    }

    func testTheThreeFingerPanBeginsOnlyWhenTheCanvasIsZoomedIn() {
        for mode in VNCPointerMode.allCases {
            let canvas = makeCanvas(control: true, mode: mode)
            XCTAssertFalse(canvas.gestureRecognizerShouldBegin(canvas.panGestureRecognizer),
                           "nothing to pan to at minimum zoom: \(mode)")
            canvas.setZoomScale(2, animated: false)
            XCTAssertTrue(canvas.gestureRecognizerShouldBegin(canvas.panGestureRecognizer), "\(mode)")
        }
    }

    func testTheTwoFingerScrollMayBeginWhileTheCanvasIsNotZooming() {
        let canvas = makeCanvas(control: true, mode: .touch)
        XCTAssertFalse(canvas.isZooming)
        XCTAssertTrue(canvas.gestureRecognizerShouldBegin(canvas.twoFingerScrollRecognizer))
    }

    /// The pairs of the design's table, written out here and not read from
    /// the code, and three more that the simulator asked for. A pinch on the
    /// zooming view is a two-finger tap to a recognizer on that view. A press
    /// held for about a second is a long press, and a tap too when it lifts:
    /// one finger, one click. And a pinch whose first finger moved before the
    /// second landed is a drag that has begun.
    private static let neverTogether: [(VNCCanvasGesture, VNCCanvasGesture)] = [
        (.tap, .longPress),
        (.drag, .canvasPinch),
        (.drag, .canvasPan),
        (.twoFingerScroll, .drag),
        (.twoFingerScroll, .canvasPinch),
        (.twoFingerScroll, .canvasPan),
        (.twoFingerScroll, .longPress),
        (.twoFingerScroll, .twoFingerTap),
        (.twoFingerTap, .drag),
        (.twoFingerTap, .tap),
        (.twoFingerTap, .longPress),
        (.twoFingerTap, .canvasPinch),
    ]

    private func isNeverTogether(_ first: VNCCanvasGesture, _ second: VNCCanvasGesture) -> Bool {
        Self.neverTogether.contains { ($0.0 == first && $0.1 == second) || ($0.0 == second && $0.1 == first) }
    }

    func testWhichGesturesMayRunTogetherDoesNotDependOnTheOrderAndIsExactlyTheTable() {
        XCTAssertEqual(VNCCanvasGesture.allCases.count, 8)
        var refused = 0
        for first in VNCCanvasGesture.allCases {
            for second in VNCCanvasGesture.allCases {
                let answer = VNCCanvasGesture.mayRunTogether(first, second)
                XCTAssertEqual(answer, VNCCanvasGesture.mayRunTogether(second, first), "\(first), \(second)")
                XCTAssertEqual(answer, !isNeverTogether(first, second), "\(first), \(second)")
                if !answer { refused += 1 }
            }
        }
        XCTAssertEqual(refused, 24, "twelve pairs, each in both orders")
        XCTAssertFalse(VNCCanvasGesture.mayRunTogether(.tap, .longPress), "a held press is one right click")
        XCTAssertTrue(VNCCanvasGesture.mayRunTogether(.longPress, .drag), "the long press ends the drag itself")
        XCTAssertTrue(VNCCanvasGesture.mayRunTogether(.canvasPan, .canvasPinch))
        for gesture in VNCCanvasGesture.allCases {
            XCTAssertTrue(VNCCanvasGesture.mayRunTogether(gesture, .other), "\(gesture)")
            XCTAssertTrue(VNCCanvasGesture.mayRunTogether(.other, gesture), "\(gesture)")
        }
    }

    func testTheCanvasAnswersForItsOwnRecognizersAndTheScrollViewsInBothOrders() throws {
        let canvas = makeCanvas(control: true, mode: .touch)
        let pinch = try XCTUnwrap(canvas.pinchGestureRecognizer)
        let stranger = UISwipeGestureRecognizer()
        let recognizers: [(UIGestureRecognizer, VNCCanvasGesture)] = [
            (canvas.tapRecognizer, .tap), (canvas.longPressRecognizer, .longPress), (canvas.dragRecognizer, .drag),
            (canvas.twoFingerTapRecognizer, .twoFingerTap), (canvas.twoFingerScrollRecognizer, .twoFingerScroll),
            (canvas.panGestureRecognizer, .canvasPan), (pinch, .canvasPinch), (stranger, .other),
        ]
        for (recognizer, gesture) in recognizers {
            XCTAssertEqual(canvas.kind(of: recognizer), gesture)
        }
        // The canvas is who UIKit asks: it is the delegate of its own five,
        // and of the scroll view's two.
        for (recognizer, gesture) in recognizers.dropLast() {
            XCTAssertTrue(recognizer.delegate === canvas, "\(gesture)")
        }
        for (first, firstGesture) in recognizers {
            for (second, secondGesture) in recognizers where first !== second {
                let answer = canvas.gestureRecognizer(first, shouldRecognizeSimultaneouslyWith: second)
                XCTAssertEqual(answer, !isNeverTogether(firstGesture, secondGesture),
                               "\(firstGesture), \(secondGesture)")
                XCTAssertEqual(answer, canvas.gestureRecognizer(second, shouldRecognizeSimultaneouslyWith: first),
                               "\(firstGesture), \(secondGesture)")
            }
        }
        // The pairs the review found open: neither order lets both run.
        XCTAssertFalse(canvas.gestureRecognizer(canvas.twoFingerScrollRecognizer,
                                                shouldRecognizeSimultaneouslyWith: pinch))
        XCTAssertFalse(canvas.gestureRecognizer(pinch,
                                                shouldRecognizeSimultaneouslyWith: canvas.twoFingerScrollRecognizer))
        XCTAssertFalse(canvas.gestureRecognizer(canvas.panGestureRecognizer,
                                                shouldRecognizeSimultaneouslyWith: canvas.dragRecognizer))
        // And the one the simulator found: a pinch must not end in a right click.
        XCTAssertFalse(canvas.gestureRecognizer(pinch,
                                                shouldRecognizeSimultaneouslyWith: canvas.twoFingerTapRecognizer))
        XCTAssertFalse(canvas.gestureRecognizer(canvas.twoFingerTapRecognizer,
                                                shouldRecognizeSimultaneouslyWith: pinch))
    }

    // MARK: - A17. Following the pointer

    private let viewport = CGSize(width: 400, height: 500)
    private let zoomedContent = CGSize(width: 1200, height: 2700)

    func testNothingMovesWhileThePointerIsInsideTheMargin() {
        let offset = CGPoint(x: 400, y: 900)
        for point in [CGPoint(x: 600, y: 1150), CGPoint(x: 448, y: 948), CGPoint(x: 752, y: 1352)] {
            XCTAssertNil(VNCPointerFollow.offset(toShow: point, from: offset, viewport: viewport,
                                                 content: zoomedContent), "\(point)")
        }
    }

    func testBeyondAnEdgeTheOffsetMovesByExactlyTheOvershoot() {
        let offset = CGPoint(x: 400, y: 900)
        // Ten points short of the margin on each side in turn.
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 438, y: 1150), from: offset, viewport: viewport,
                                               content: zoomedContent), CGPoint(x: 390, y: 900))
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 762, y: 1150), from: offset, viewport: viewport,
                                               content: zoomedContent), CGPoint(x: 410, y: 900))
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 600, y: 938), from: offset, viewport: viewport,
                                               content: zoomedContent), CGPoint(x: 400, y: 890))
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 600, y: 1362), from: offset, viewport: viewport,
                                               content: zoomedContent), CGPoint(x: 400, y: 910))
        // Far outside: just far enough to bring it 48 points in.
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 100, y: 2000), from: offset, viewport: viewport,
                                               content: zoomedContent), CGPoint(x: 52, y: 1548))
        // A margin of the caller's own.
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 405, y: 1150), from: offset, viewport: viewport,
                                               content: zoomedContent, margin: 10), CGPoint(x: 395, y: 900))
    }

    func testNearACornerOfTheContentTheOffsetIsClamped() {
        let offset = CGPoint(x: 400, y: 900)
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 5, y: 5), from: offset, viewport: viewport,
                                               content: zoomedContent), .zero)
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 1195, y: 2695), from: offset, viewport: viewport,
                                               content: zoomedContent), CGPoint(x: 800, y: 2200))
        // Already at the content's end with the pointer in its last corner:
        // nothing left to move.
        XCTAssertNil(VNCPointerFollow.offset(toShow: CGPoint(x: 1195, y: 2695), from: CGPoint(x: 800, y: 2200),
                                             viewport: viewport, content: zoomedContent))
        // Content smaller than the visible part never scrolls.
        XCTAssertNil(VNCPointerFollow.offset(toShow: CGPoint(x: 10, y: 10), from: .zero, viewport: viewport,
                                             content: CGSize(width: 300, height: 200)))
        // A small visible part keeps a margin of a quarter of it.
        XCTAssertEqual(VNCPointerFollow.offset(toShow: CGPoint(x: 500, y: 1000), from: offset,
                                               viewport: CGSize(width: 400, height: 100), content: zoomedContent),
                       CGPoint(x: 400, y: 925))
    }

    /// C1: one loop more, for a pointer the trackpad below the fold moved.
    func testWhenTheCanvasFollowsOverEveryCombination() {
        for trigger in VNCPointerFollow.Trigger.allCases {
            for zoomed in [false, true] {
                for control in [false, true] {
                    for touchMode in [false, true] {
                        for keyboardUp in [false, true] {
                            for moving in [false, true] {
                                for byTrackpad in [false, true] {
                                    let follows = VNCPointerFollow.follows(trigger, zoomed: zoomed,
                                                                           controlEnabled: control,
                                                                           touchMode: touchMode, keyboardUp: keyboardUp,
                                                                           userMovingCanvas: moving,
                                                                           movedByTrackpad: byTrackpad)
                                    let expected: Bool
                                    if !zoomed || !control || moving {
                                        // Never at minimum zoom, view-only, or
                                        // under the user's own pan or pinch.
                                        expected = false
                                    } else if !touchMode {
                                        // Trackpad mode: the pointer is not
                                        // under the finger.
                                        expected = true
                                    } else if trigger == .pointerMoved {
                                        // Touch mode: a pointer that a finger on
                                        // the canvas moved is under that finger;
                                        // one the trackpad below the fold moved
                                        // is under no finger on the canvas.
                                        expected = byTrackpad
                                    } else {
                                        // Touch mode: a changed visible part
                                        // with the keyboard up.
                                        expected = keyboardUp
                                    }
                                    XCTAssertEqual(follows, expected,
                                                   "\(trigger) zoomed \(zoomed) control \(control) touch \(touchMode) "
                                                       + "keyboard \(keyboardUp) moving \(moving) trackpad \(byTrackpad)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// A zoomed canvas with the pointer in the middle of what is visible.
    private func makeZoomedCanvas(mode: VNCPointerMode, keyboardUp: Bool) throws -> VNCCanvasScrollView {
        let canvas = makeCanvas(control: true, mode: mode)
        canvas.setZoomScale(3, animated: false)
        canvas.layoutIfNeeded()
        // The middle of the picture, whatever the zoom left visible.
        canvas.contentOffset = CGPoint(x: 400, y: 900)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.contentSize, zoomedContent)
        XCTAssertEqual(canvas.contentOffset, CGPoint(x: 400, y: 900))
        canvas.input.keyboardUp = keyboardUp
        show(CGPoint(x: 960, y: 540), on: canvas, control: true)
        XCTAssertEqual(contentPoint(of: CGPoint(x: 960, y: 540), in: canvas), CGPoint(x: 600, y: 1350))
        XCTAssertEqual(canvas.contentOffset, CGPoint(x: 400, y: 900), "the pointer is in view: nothing moves")
        return canvas
    }

    /// The runaway the review found: in Touch mode every position is under a
    /// finger, so a position near an edge must not move the picture.
    func testInTouchModeAPointerNearAnEdgeLeavesThePictureWhereItIs() throws {
        for keyboardUp in [true, false] {
            let canvas = try makeZoomedCanvas(mode: .touch, keyboardUp: keyboardUp)
            // Ten points inside the visible part's left edge, then its right
            // one, then beyond it.
            for x in [410.0, 790.0, 900.0] as [CGFloat] {
                let near = try pixel(atContent: CGPoint(x: x, y: 1350), in: canvas)
                show(near, on: canvas, control: true)
                XCTAssertEqual(canvas.contentOffset, CGPoint(x: 400, y: 900), "keyboard \(keyboardUp), x \(x)")
            }
        }
    }

    /// C1, on the canvas. In the laptop pose, Touch mode, zoomed: the
    /// trackpad below the fold pushes the pointer past the visible part's
    /// edge, and the picture follows it. Then a tap on the canvas near an
    /// edge moves the pointer under that finger, and the picture stays
    /// where it is, so a second tap lands on the same place.
    func testInTouchModeThePictureFollowsAPointerTheTrackpadMovedAndNotATapAfterIt() throws {
        let canvas = try makeZoomedCanvas(mode: .touch, keyboardUp: true)
        func move(to pixel: CGPoint, byTrackpad: Bool) {
            canvas.display(size: content,
                           cursor: .init(shape: nil, hotspot: .zero, position: pixel, movedByTrackpad: byTrackpad),
                           controlEnabled: true)
        }
        // Ten points beyond the right edge of what is visible.
        let beyond = try pixel(atContent: CGPoint(x: 810, y: 1350), in: canvas)
        move(to: beyond, byTrackpad: true)
        XCTAssertEqual(canvas.contentOffset.x, 810 - 400 + 48, accuracy: 0.01, "the picture follows the trackpad")
        XCTAssertEqual(canvas.contentOffset.y, 900, accuracy: 0.01)
        XCTAssertEqual(contentPoint(of: beyond, in: canvas).x - canvas.contentOffset.x, 400 - 48, accuracy: 0.01,
                       "48 points inside the edge")

        // A tap ten points inside the left edge: under the finger, so the
        // picture stays, before the tap and after it.
        let offset = canvas.contentOffset
        let near = try pixel(atContent: CGPoint(x: offset.x + 10, y: 1350), in: canvas)
        move(to: near, byTrackpad: false)
        XCTAssertEqual(canvas.contentOffset, offset, "a tap on the canvas near an edge does not move the picture")
        move(to: near, byTrackpad: false)
        XCTAssertEqual(canvas.contentOffset, offset, "nor does the second tap of a double tap")
    }

    func testInTrackpadModeThePictureFollowsAPointerThatLeavesTheVisiblePart() throws {
        for keyboardUp in [false, true] {
            let canvas = try makeZoomedCanvas(mode: .trackpad, keyboardUp: keyboardUp)
            // Ten points inside the left edge: 38 short of the margin.
            let left = try pixel(atContent: CGPoint(x: 410, y: 1350), in: canvas)
            show(left, on: canvas, control: true)
            XCTAssertEqual(canvas.contentOffset.x, 362, accuracy: 0.01, "keyboard \(keyboardUp)")
            XCTAssertEqual(canvas.contentOffset.y, 900, accuracy: 0.01)
            XCTAssertEqual(contentPoint(of: left, in: canvas).x - canvas.contentOffset.x, 48, accuracy: 0.01,
                           "the pointer is 48 points inside the edge again")

            // Inside the visible part: it stays.
            let inside = try pixel(atContent: CGPoint(x: 562, y: 1350), in: canvas)
            show(inside, on: canvas, control: true)
            XCTAssertEqual(canvas.contentOffset.x, 362, accuracy: 0.01, "an edge push, not a recentre")

            // Beyond the picture's right end of what is visible.
            let right = try pixel(atContent: CGPoint(x: 1000, y: 1350), in: canvas)
            show(right, on: canvas, control: true)
            XCTAssertEqual(canvas.contentOffset.x, 1000 - 400 + 48, accuracy: 0.01)
        }
    }

    func testAtMinimumZoomAndInViewOnlyNothingFollows() throws {
        let fitted = makeCanvas(control: true, mode: .trackpad)
        show(CGPoint(x: 5, y: 5), on: fitted, control: true)
        XCTAssertEqual(fitted.contentOffset, .zero)

        let canvas = try makeZoomedCanvas(mode: .trackpad, keyboardUp: true)
        show(CGPoint(x: 960, y: 540), on: canvas, control: false)
        let near = try pixel(atContent: CGPoint(x: 410, y: 1350), in: canvas)
        show(near, on: canvas, control: false)
        XCTAssertEqual(canvas.contentOffset, CGPoint(x: 400, y: 900), "view-only: one finger pans, nothing follows")
    }

    /// Zoomed in, the canvas changes size (the keyboard came up, the phone
    /// turned), and the picture is then pinched back to the whole screen: it
    /// is fitted to the canvas, where the canvas is, and not as far off as
    /// the visible part was when it was fitted (seen in the simulator: up to
    /// the whole picture out of sight).
    func testPinchedBackAfterTheCanvasChangedSizeThePictureFillsTheCanvas() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        for (animated, size) in [(false, CGSize(width: 400, height: 500)), (true, CGSize(width: 400, height: 500)),
                                 (false, CGSize(width: 900, height: 400)), (true, CGSize(width: 900, height: 400))] {
            let canvas = makeCanvas(control: true, mode: .trackpad)
            window.addSubview(canvas)
            window.isHidden = false
            canvas.setZoomScale(2.5, animated: false)
            canvas.layoutIfNeeded()
            canvas.contentOffset = CGPoint(x: 300, y: 1000)
            canvas.layoutIfNeeded()
            canvas.frame = CGRect(origin: .zero, size: size)
            canvas.layoutIfNeeded()
            XCTAssertEqual(canvas.zoomScale, 2.5, accuracy: 1e-6, "a new size alone keeps the zoom")

            canvas.setZoomScale(1, animated: animated)
            RunLoop.main.run(until: Date().addingTimeInterval(animated ? 0.8 : 0.1))
            let shown = canvas.imageView.convert(canvas.imageView.bounds, to: window)
            XCTAssertEqual(shown.minX, 0, accuracy: 0.01, "\(size), animated \(animated): \(shown)")
            XCTAssertEqual(shown.minY, 0, accuracy: 0.01, "\(size), animated \(animated): \(shown)")
            XCTAssertEqual(shown.width, size.width, accuracy: 0.01, "\(size), animated \(animated)")
            XCTAssertEqual(shown.height, size.height, accuracy: 0.01, "\(size), animated \(animated)")
            canvas.removeFromSuperview()
        }
    }

    /// Zoomed in, the phone turns: the picture is laid out for the new width
    /// at the same zoom, around what was in the middle, and the trackpad is
    /// the whole canvas again. Laid out for the old width, the surface would
    /// end at 1000 of these 874 points at 2.5 times, and at 603 at 1.5.
    func testARotationWhileZoomedFitsThePictureAndTheTrackpadToTheNewWidth() throws {
        for mode in VNCPointerMode.allCases {
            for zoom in [1.5, 2.5] as [CGFloat] {
                let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
                canvas.layoutIfNeeded()
                canvas.input = VNCCanvasScrollView.InputState(pointerMode: mode, keyboardUp: false)
                show(nil, on: canvas, control: true)
                canvas.setZoomScale(zoom, animated: false)
                canvas.layoutIfNeeded()
                // The middle of the screen is put in the middle of the canvas.
                let middlePixel = CGPoint(x: 960, y: 540)
                let middle = contentPoint(of: middlePixel, in: canvas)
                canvas.contentOffset = CGPoint(x: middle.x - 201, y: middle.y - 437)
                canvas.layoutIfNeeded()

                for size in [CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)] {
                    canvas.frame = CGRect(origin: .zero, size: size)
                    canvas.layoutIfNeeded()
                    let label = "\(mode), zoom \(zoom), \(size)"
                    XCTAssertEqual(canvas.zoomScale, zoom, accuracy: 1e-6, "the zoom stays: \(label)")
                    XCTAssertEqual(canvas.imageView.bounds.size, size, label)
                    XCTAssertEqual(canvas.contentSize.width, size.width * zoom, accuracy: 0.01, label)
                    XCTAssertEqual(canvas.contentSize.height, size.height * zoom, accuracy: 0.01, label)
                    XCTAssertEqual(canvas.metalView.frame, VNCPointMapping.fittedRect(content: canvas.presentedContentSize, in: size))
                    let shown = contentPoint(of: middlePixel, in: canvas)
                    XCTAssertEqual(shown.x - canvas.contentOffset.x, size.width / 2, accuracy: 0.5, "still in the middle: \(label)")
                    XCTAssertEqual(shown.y - canvas.contentOffset.y, size.height / 2, accuracy: 0.5, "still in the middle: \(label)")
                    // Every corner of what is visible is a trackpad, in
                    // Trackpad mode.
                    for corner in [CGPoint(x: 2, y: 2), CGPoint(x: size.width - 2, y: 2),
                                   CGPoint(x: 2, y: size.height - 2), CGPoint(x: size.width - 2, y: size.height - 2)] {
                        let point = CGPoint(x: canvas.contentOffset.x + corner.x, y: canvas.contentOffset.y + corner.y)
                        let hit = canvas.hitTest(point, with: nil)
                        XCTAssertTrue(hit === (mode == .trackpad ? canvas.trackpadSurface : canvas.imageView),
                                      "\(corner) of \(label): \(String(describing: hit))")
                    }
                }
            }
        }
    }

    /// Zoomed in with the keyboard up, the keyboard goes away: the canvas
    /// grows taller than the picture laid out for what was left above the
    /// keyboard. The picture is laid out again, so nothing of the canvas is
    /// black or dead as a trackpad. A canvas that grows and is still covered
    /// keeps its layout, and so does one that gets shorter.
    func testHidingTheKeyboardWhileZoomedFillsTheTallerCanvas() {
        for (short, tall) in [(CGSize(width: 402, height: 472), CGSize(width: 402, height: 874)),
                              (CGSize(width: 874, height: 190), CGSize(width: 874, height: 402))] {
            let canvas = VNCCanvasScrollView(frame: CGRect(origin: .zero, size: short))
            canvas.layoutIfNeeded()
            canvas.input = VNCCanvasScrollView.InputState(pointerMode: .trackpad, keyboardUp: true)
            show(nil, on: canvas, control: true)
            canvas.setZoomScale(1.5, animated: false)
            canvas.layoutIfNeeded()

            canvas.frame = CGRect(origin: .zero, size: tall)
            canvas.layoutIfNeeded()
            XCTAssertEqual(canvas.zoomScale, 1.5, accuracy: 1e-6, "the zoom stays: \(tall)")
            XCTAssertEqual(canvas.imageView.bounds.size, tall)
            XCTAssertEqual(canvas.contentSize.height, tall.height * 1.5, accuracy: 0.01)
            let bottom = CGPoint(x: canvas.contentOffset.x + 2, y: canvas.contentOffset.y + tall.height - 2)
            XCTAssertTrue(canvas.hitTest(bottom, with: nil) === canvas.trackpadSurface, "\(tall): the lowest row")

            // 2.5 times the shorter height covers the taller canvas.
            canvas.setZoomScale(1, animated: false)
            canvas.frame = CGRect(origin: .zero, size: short)
            canvas.layoutIfNeeded()
            canvas.setZoomScale(2.5, animated: false)
            canvas.layoutIfNeeded()
            canvas.frame = CGRect(origin: .zero, size: tall)
            canvas.layoutIfNeeded()
            XCTAssertEqual(canvas.imageView.bounds.size, short, "still covered: the layout stays")
        }
    }

    /// What was in the middle near an edge of the remote screen, or in the
    /// margin beside it: the nearest place that can be in view.
    func testARotationWhileZoomedNearACornerStaysInsideThePicture() {
        let canvas = VNCCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        canvas.layoutIfNeeded()
        show(nil, on: canvas, control: true)
        canvas.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        // The top left of the canvas: black margin above the picture.
        canvas.contentOffset = .zero
        canvas.layoutIfNeeded()
        canvas.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.zoomScale, 2, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(canvas.contentOffset.x, 0)
        XCTAssertGreaterThanOrEqual(canvas.contentOffset.y, 0)
        XCTAssertLessThanOrEqual(canvas.contentOffset.x, 874 + 0.01)
        XCTAssertLessThanOrEqual(canvas.contentOffset.y, 402 + 0.01)
        // The picture's top edge is in view, and it fills the height.
        let top = contentPoint(of: .zero, in: canvas)
        XCTAssertLessThanOrEqual(top.y - canvas.contentOffset.y, 1)
    }

    /// The keyboard comes up over the place that was touched last: the
    /// canvas gets shorter, and in Touch mode that (and only that) brings the
    /// pointer back into view.
    func testInTouchModeAShorterCanvasBringsThePointerIntoViewWhileTheKeyboardIsUp() throws {
        let canvas = try makeZoomedCanvas(mode: .touch, keyboardUp: false)
        // Low on the visible part: 675 of its 900 points down.
        let low = try pixel(atContent: CGPoint(x: 600, y: 1575), in: canvas)
        show(low, on: canvas, control: true)
        XCTAssertEqual(canvas.contentOffset, CGPoint(x: 400, y: 900))

        // The keyboard: the screen says so, then the canvas ends above it.
        canvas.input.keyboardUp = true
        XCTAssertEqual(canvas.contentOffset, CGPoint(x: 400, y: 900), "still in view at the full height")
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.zoomScale, 3, accuracy: 1e-6, "the zoom stays")
        XCTAssertEqual(canvas.contentOffset.x, 400, accuracy: 0.01)
        XCTAssertEqual(canvas.contentOffset.y, 1575 - 500 + 48, accuracy: 0.01)
        let shown = contentPoint(of: low, in: canvas)
        XCTAssertEqual(shown.y - canvas.contentOffset.y, 500 - 48, accuracy: 0.01,
                       "48 points above the new bottom edge")

        // The same without a keyboard (a rotation): Touch mode leaves it.
        let other = try makeZoomedCanvas(mode: .touch, keyboardUp: false)
        show(low, on: other, control: true)
        other.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        other.layoutIfNeeded()
        XCTAssertEqual(other.contentOffset, CGPoint(x: 400, y: 900))

        // Trackpad mode follows a changed visible part either way.
        let trackpad = try makeZoomedCanvas(mode: .trackpad, keyboardUp: false)
        show(low, on: trackpad, control: true)
        trackpad.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        trackpad.layoutIfNeeded()
        XCTAssertEqual(trackpad.contentOffset.y, 1575 - 500 + 48, accuracy: 0.01)
    }

    // MARK: - Z. What a canvas that changes shape while zoomed shows again (design 6.6)

    /// The iPhone Duo flat, and above the fold in the laptop pose.
    private let duoFlat = CGSize(width: 669, height: 951)
    private let duoTop = CGSize(width: 669, height: 455.5)
    private let zoomLimits: ClosedRange<CGFloat> = 1...4

    /// A fold or an unfold of a canvas that was laid out for the size it had.
    private func refold(_ view: VNCCanvasRefit.View, _ screen: CGSize, from: CGSize,
                        to: CGSize) -> VNCCanvasRefit.View {
        VNCCanvasRefit.keeping(view, scale: .onTheGlass, viewport: from, laidOutFor: from, to: to,
                               content: screen, limits: zoomLimits)
    }

    /// The remote pixel in the middle of a canvas of `size`, laid out for
    /// `laidOutFor`, that shows `view`. Not clamped to the picture.
    private func middle(of view: VNCCanvasRefit.View, _ screen: CGSize, in size: CGSize,
                        laidOutFor: CGSize? = nil) -> CGPoint {
        let fitted = VNCPointMapping.fittedRect(content: screen, in: laidOutFor ?? size)
        let x = (view.offset.x + size.width / 2) / view.zoom
        let y = (view.offset.y + size.height / 2) / view.zoom
        return CGPoint(x: (x - fitted.minX) / fitted.width * screen.width,
                       y: (y - fitted.minY) / fitted.height * screen.height)
    }

    /// A view of `size` at `zoom`, with the middle of the content in the middle.
    private func centred(_ size: CGSize, zoom: CGFloat) -> VNCCanvasRefit.View {
        VNCCanvasRefit.View(zoom: zoom, offset: CGPoint(x: size.width * (zoom - 1) / 2,
                                                        y: size.height * (zoom - 1) / 2))
    }

    /// Z3. Three remote screens at three zooms, folded and unfolded: one
    /// remote pixel as large on the glass and the same pixel in the middle,
    /// as far as the limit of 4 allows (design 6.6's table).
    func testAFoldKeepsThePixelsSizeOnTheGlassAndThePixelInTheMiddleThereAndBack() {
        // The screen, the zoom, the zoom in the pose, the zoom unfolded again.
        let table: [(screen: CGSize, zoom: CGFloat, posed: CGFloat, back: CGFloat)] = [
            (CGSize(width: 2560, height: 1600), 1.5, 1.5, 1.5),
            (CGSize(width: 2560, height: 1600), 2.5, 2.5, 2.5),
            (CGSize(width: 2560, height: 1600), 4, 4, 4),
            (CGSize(width: 3456, height: 2234), 1.5, 1.5, 1.5),
            (CGSize(width: 3456, height: 2234), 2.5, 2.5, 2.5),
            (CGSize(width: 3456, height: 2234), 4, 4, 4),
            // Upright: the pose's height decides, and a pixel needs 3.13
            // times; past the limit it is a little smaller, and the unfold
            // keeps that size.
            (CGSize(width: 1080, height: 1920), 1.5, 3.13, 1.5),
            (CGSize(width: 1080, height: 1920), 2.5, 4, 1.92),
            (CGSize(width: 1080, height: 1920), 4, 4, 1.92),
        ]
        for row in table {
            let label = "\(row.screen) at \(row.zoom)"
            let start = centred(duoFlat, zoom: row.zoom)
            let posed = refold(start, row.screen, from: duoFlat, to: duoTop)
            let back = refold(posed, row.screen, from: duoTop, to: duoFlat)
            XCTAssertEqual(posed.zoom, row.posed, accuracy: 0.005, label)
            XCTAssertEqual(back.zoom, row.back, accuracy: 0.005, label)
            let a = middle(of: start, row.screen, in: duoFlat)
            let b = middle(of: posed, row.screen, in: duoTop)
            let c = middle(of: back, row.screen, in: duoFlat)
            XCTAssertEqual(b.x, a.x, accuracy: 1, "the same pixel in the middle in the pose: \(label)")
            XCTAssertEqual(b.y, a.y, accuracy: 1, "the same pixel in the middle in the pose: \(label)")
            XCTAssertEqual(c.x, a.x, accuracy: 1, "and unfolded: \(label)")
            XCTAssertEqual(c.y, a.y, accuracy: 1, "and unfolded: \(label)")
            if posed.zoom < zoomLimits.upperBound {
                let glass = row.zoom * VNCPointMapping.fitScale(content: row.screen, in: duoFlat)
                XCTAssertEqual(posed.zoom * VNCPointMapping.fitScale(content: row.screen, in: duoTop), glass,
                               accuracy: 1e-6, "the same size on the glass: \(label)")
            }
        }
    }

    /// Z4. The limits and the edges: an unzoomed canvas keeps nothing, a zoom
    /// below the minimum after the unfold is the whole picture, and what was
    /// in the middle near a corner, or in the margin beside the picture, is
    /// shown as near as the content allows, never beyond it.
    func testTheRefitStaysInsideTheZoomLimitsAndTheContent() {
        let screen = CGSize(width: 2560, height: 1600)
        let whole = VNCCanvasRefit.View(zoom: 1, offset: .zero)
        XCTAssertEqual(refold(whole, screen, from: duoFlat, to: duoTop), whole, "the whole picture stays whole")
        XCTAssertEqual(VNCCanvasRefit.keeping(whole, scale: .zoom, viewport: duoFlat, laidOutFor: duoFlat,
                                              to: CGSize(width: 951, height: 669), content: screen, limits: zoomLimits),
                       whole, "unzoomed, a rotation has nothing to keep")

        // Upright, 1.2 in the pose is less than the whole picture flat.
        let upright = CGSize(width: 1080, height: 1920)
        XCTAssertEqual(refold(centred(duoTop, zoom: 1.2), upright, from: duoTop, to: duoFlat), whole)

        // A rotation keeps the zoom itself, where a fold would change it.
        let turned = VNCCanvasRefit.keeping(centred(duoFlat, zoom: 3), scale: .zoom, viewport: duoFlat,
                                            laidOutFor: duoFlat, to: CGSize(width: 951, height: 669),
                                            content: upright, limits: zoomLimits)
        XCTAssertEqual(turned.zoom, 3, accuracy: 1e-9)

        // Each corner of the content at zoom 3, in turn, folded and unfolded.
        for zoom in [CGFloat(1.5), 3, 4] {
            for (u, v) in [(CGFloat(0), CGFloat(0)), (1, 0), (0, 1), (1, 1)] {
                let start = VNCCanvasRefit.View(zoom: zoom, offset: CGPoint(x: duoFlat.width * (zoom - 1) * u,
                                                                            y: duoFlat.height * (zoom - 1) * v))
                for (from, to) in [(duoFlat, duoTop), (duoTop, duoFlat)] {
                    let view = refold(start, screen, from: from, to: to)
                    let label = "zoom \(zoom), corner \(u), \(v), \(from) to \(to)"
                    XCTAssertGreaterThanOrEqual(view.offset.x, 0, label)
                    XCTAssertGreaterThanOrEqual(view.offset.y, 0, label)
                    XCTAssertLessThanOrEqual(view.offset.x, to.width * (view.zoom - 1) + 1e-9, label)
                    XCTAssertLessThanOrEqual(view.offset.y, to.height * (view.zoom - 1) + 1e-9, label)
                }
            }
        }

        // Flat at zoom 3 from the top left, the middle of what is visible is
        // in the black margin above the picture. In the pose the picture's
        // top edge is what comes nearest: it is in view.
        let corner = refold(VNCCanvasRefit.View(zoom: 3, offset: .zero), screen, from: duoFlat, to: duoTop)
        XCTAssertEqual(corner.zoom, 3, accuracy: 1e-9)
        XCTAssertEqual(corner.offset, .zero)
        let pictureTop = VNCPointMapping.fittedRect(content: screen, in: duoTop).minY * corner.zoom
        XCTAssertTrue((0...duoTop.height).contains(pictureTop - corner.offset.y), "the picture's top edge is in view")

        // The same corner at zoom 4, and a canvas whose new picture has a
        // margin above it of 70.9 points: the place nearest to the margin
        // that was in the middle is the picture's top edge, and that is what
        // comes to the middle, 3.75 points down the content.
        let shorter = CGSize(width: 669, height: 560)
        let edge = VNCCanvasRefit.keeping(VNCCanvasRefit.View(zoom: 4, offset: .zero), scale: .zoom,
                                          viewport: duoFlat, laidOutFor: duoFlat, to: shorter,
                                          content: screen, limits: zoomLimits)
        XCTAssertEqual(edge.zoom, 4, accuracy: 1e-9)
        XCTAssertEqual(edge.offset.x, 0, accuracy: 1e-9)
        XCTAssertEqual(edge.offset.y, 3.75, accuracy: 1e-9)
        XCTAssertEqual(middle(of: edge, screen, in: shorter).y, 0, accuracy: 1e-9, "the picture's top edge in the middle")
    }

    /// Z5. A canvas the keyboard had shortened while it was zoomed keeps the
    /// layout it had: the refit reads what was visible from the shorter
    /// viewport and the place from the taller layout. With no remote screen
    /// yet there is no pixel to keep: a fold shows the whole content, and a
    /// rotation its middle at the same zoom.
    func testTheRefitReadsAShortenedCanvasAndKnowsWhenThereIsNoPictureYet() {
        let screen = CGSize(width: 2560, height: 1600)
        let shortened = CGSize(width: 669, height: 560)
        let start = VNCCanvasRefit.View(zoom: 2, offset: CGPoint(x: 300, y: 700))
        let before = middle(of: start, screen, in: shortened, laidOutFor: duoFlat)
        let posed = VNCCanvasRefit.keeping(start, scale: .onTheGlass, viewport: shortened, laidOutFor: duoFlat,
                                           to: duoTop, content: screen, limits: zoomLimits)
        let after = middle(of: posed, screen, in: duoTop)
        XCTAssertEqual(after.x, before.x, accuracy: 1, "a canvas the keyboard had shortened")
        XCTAssertEqual(after.y, before.y, accuracy: 1, "a canvas the keyboard had shortened")
        let turned = CGSize(width: 951, height: 669)
        let rotated = VNCCanvasRefit.keeping(start, scale: .zoom, viewport: shortened, laidOutFor: duoFlat,
                                             to: turned, content: screen, limits: zoomLimits)
        XCTAssertEqual(rotated.zoom, 2, accuracy: 1e-9)
        let middleTurned = middle(of: rotated, screen, in: turned)
        XCTAssertEqual(middleTurned.x, before.x, accuracy: 1, "and turned")
        XCTAssertEqual(middleTurned.y, before.y, accuracy: 1, "and turned")

        let nothing = CGSize.zero
        XCTAssertEqual(VNCCanvasRefit.keeping(VNCCanvasRefit.View(zoom: 2, offset: CGPoint(x: 5, y: 5)),
                                              scale: .onTheGlass, viewport: duoFlat, laidOutFor: duoFlat, to: duoTop,
                                              content: nothing, limits: zoomLimits),
                       VNCCanvasRefit.View(zoom: 1, offset: .zero), "no remote screen yet: no pixel to keep")
        XCTAssertEqual(VNCCanvasRefit.keeping(VNCCanvasRefit.View(zoom: 2, offset: CGPoint(x: 5, y: 5)),
                                              scale: .zoom, viewport: duoFlat, laidOutFor: duoFlat, to: turned,
                                              content: nothing, limits: zoomLimits),
                       VNCCanvasRefit.View(zoom: 2, offset: CGPoint(x: 475.5, y: 334.5)),
                       "no remote screen yet: the same zoom, the middle of the content")
    }
}

/// A pan recognizer that reports what the test tells it to.
private final class ScriptedPan: UIPanGestureRecognizer {
    var scriptedState = UIGestureRecognizer.State.possible
    var scriptedLocation = CGPoint.zero
    var scriptedTranslation = CGPoint.zero

    override var state: UIGestureRecognizer.State {
        get { scriptedState }
        set { scriptedState = newValue }
    }

    override func location(in view: UIView?) -> CGPoint { scriptedLocation }
    override func translation(in view: UIView?) -> CGPoint { scriptedTranslation }
    override func setTranslation(_ translation: CGPoint, in view: UIView?) { scriptedTranslation = translation }
}

/// A tap recognizer that has just recognized at a place the test names.
private final class ScriptedTap: UITapGestureRecognizer {
    var scriptedLocation = CGPoint.zero

    override var state: UIGestureRecognizer.State {
        get { .ended }
        set {}
    }

    override func location(in view: UIView?) -> CGPoint { scriptedLocation }
}
