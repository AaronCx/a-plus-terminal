import SwiftUI
import UIKit

/// The Monitor's trackpad surface (iPhone Duo laptop mode, Control on). On
/// every touch event it hands `VNCTrackpadModel` the fingers that are down on
/// it and where they are; the session gets whatever the model decides. Raw
/// touches rather than gesture recognizers: tap, two-finger tap, scroll and
/// tap-and-drag are all decided in one place, the model.
final class VNCTrackpadView: UIView {
    /// Pointer actions, in framebuffer pixels, for the session.
    var onPointer: ((VNCPointerAction, CGPoint) -> Void)?
    /// The session's cursor position now; each gesture starts from it.
    var cursor: () -> CGPoint? = { nil }

    var framebufferSize: CGSize {
        get { model.framebufferSize }
        set { model.framebufferSize = newValue }
    }

    private var model = VNCTrackpadModel(framebufferSize: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "monitorTrackpad"
        accessibilityLabel = "Trackpad"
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
        forward(model.cancel())
    }

    /// The fingers still down on this view (a lifting one is already
    /// `.ended` here), each by its touch object, which UIKit keeps for as
    /// long as the finger is down.
    private func feed(_ event: UIEvent?) {
        guard let event else { return }
        var down: [Int: CGPoint] = [:]
        for touch in event.allTouches ?? []
        where touch.view === self && touch.phase != .ended && touch.phase != .cancelled {
            down[ObjectIdentifier(touch).hashValue] = touch.location(in: self)
        }
        forward(model.update(touches: down, at: event.timestamp, cursor: cursor()))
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
