import SwiftUI
import UIKit

/// The Monitor's trackpad surface: below the fold in iPhone Duo laptop mode,
/// and over the whole canvas in Trackpad mode (Control on). On every touch
/// event it hands `VNCTrackpadModel` the fingers that are down on it and
/// where they are; the session gets whatever the model decides. Raw touches
/// rather than gesture recognizers: tap, two-finger tap, scroll and
/// tap-and-drag are all decided in one place, the model.
final class VNCTrackpadView: UIView {
    /// Pointer actions, in framebuffer pixels, for the session.
    var onPointer: ((VNCPointerAction, CGPoint) -> Void)?
    /// The session's cursor position now; each gesture starts from it.
    var cursor: () -> CGPoint? = { nil }
    /// On the canvas: whether a pinch recognizer may begin and take these
    /// touches away (the canvas's one decision between a scroll for the host
    /// and a zoom). UIKit asks the view a touch hit-tested to, which is this
    /// one. Nil, as on the deck: UIKit's own answer.
    var pinchMayBegin: (() -> Bool)?

    var framebufferSize: CGSize {
        get { model.framebufferSize }
        set { model.framebufferSize = newValue }
    }

    private var model = VNCTrackpadModel(framebufferSize: .zero)

    /// Whether the two fingers that are down have moved apart or together
    /// more than they have travelled together: what `pinchMayBegin` asks.
    private(set) var intent = VNCTwoFingerIntent()

    /// The fingers that were down at the last event.
    private var fingers: Set<Int> = []
    /// Of those, the ones that were down when `cancel()` ended their
    /// gesture. What they go on to do until they lift is no gesture at all:
    /// without this, one that lifted soon after would be a tap, and click.
    private var spent: Set<Int> = []

    /// How many fingers are down on this view.
    var fingerCount: Int { fingers.count }

    /// The two fingers that are down have already sent the host a wheel step.
    var isScrolling: Bool { model.isScrolling }

    /// `identifier` and `label` are what accessibility and the UI tests call
    /// this surface: the deck's trackpad keeps the defaults.
    init(frame: CGRect = .zero, identifier: String = "monitorTrackpad", label: String = "Trackpad") {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = identifier
        accessibilityLabel = label
        accessibilityHint = "Drag to move the pointer. Tap to click, tap with two fingers to right-click, "
            + "drag two fingers to scroll, tap then drag to drag."
        // VoiceOver passes touches straight through, as a trackpad needs.
        accessibilityTraits = .allowsDirectInteraction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        feed(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        feed(event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        feed(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancel()
        // UIKit says nothing more about these fingers, and the next ones may
        // have the same identities.
        fingers = []
        spent = []
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIPinchGestureRecognizer, let pinchMayBegin {
            return pinchMayBegin()
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// What happens when the system takes the touches: nothing that is in
    /// flight is a tap any more, and a held button is released. The canvas
    /// also calls it when the pointer mode changes or the screen folds under
    /// a finger, which then does nothing until it has lifted.
    func cancel() {
        spent = fingers
        intent = VNCTwoFingerIntent()
        forward(model.cancel())
    }

    /// The fingers still down on this view (a lifting one is already
    /// `.ended` here), each by its touch object, which UIKit keeps for as
    /// long as the finger is down.
    ///
    /// Where they are is taken in the window's coordinates, not this view's:
    /// on the canvas this view moves and scales under a still finger when the
    /// picture follows the pointer or zooms, and the model would read that as
    /// finger travel. On the deck nothing moves or scales, so the distances
    /// are the same numbers either way.
    private func feed(_ event: UIEvent?) {
        guard let event else { return }
        var down: [Int: CGPoint] = [:]
        for touch in event.allTouches ?? []
        where touch.view === self && touch.phase != .ended && touch.phase != .cancelled {
            down[ObjectIdentifier(touch).hashValue] = touch.location(in: nil)
        }
        touchesChanged(to: down, at: event.timestamp)
    }

    /// The fingers that are down now, by identity, in the window's points.
    /// Empty when the last one lifted. (`feed` calls it; so do tests, which
    /// cannot make touches.)
    func touchesChanged(to down: [Int: CGPoint], at time: TimeInterval) {
        fingers = Set(down.keys)
        spent.formIntersection(fingers)
        let acting = down.filter { !spent.contains($0.key) }
        intent.update(touches: Array(acting.values))
        forward(model.update(touches: acting, at: time, cursor: cursor()))
    }

    private func forward(_ events: [VNCTrackpadModel.PointerEvent]) {
        for event in events {
            onPointer?(event.action, event.point)
        }
    }
}

/// `VNCTrackpadView` wired to a session: its pointer actions go through the
/// session's Control-mode gate like the canvas's own, and move the cursor
/// overlay the same way.
struct VNCTrackpadSurface: UIViewRepresentable {
    let session: VNCMonitorSession

    func makeUIView(context: Context) -> VNCTrackpadView {
        let view = VNCTrackpadView()
        view.onPointer = { [weak session] action, point in
            session?.sendPointer(action, at: point)
        }
        view.cursor = { [weak session] in
            session?.cursorPosition
        }
        return view
    }

    func updateUIView(_ view: VNCTrackpadView, context: Context) {
        view.framebufferSize = session.framebufferSize
    }
}
