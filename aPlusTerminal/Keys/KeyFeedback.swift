import UIKit

/// What a key of a key bar feels and sounds like. One light and one rigid
/// impact generator, attached to the view the keys are in.
@MainActor
final class KeyFeedback {
    private var light: UIImpactFeedbackGenerator?
    private var rigid: UIImpactFeedbackGenerator?

    func attach(to view: UIView) {
        light = UIImpactFeedbackGenerator(style: .light, view: view)
        rigid = UIImpactFeedbackGenerator(style: .rigid, view: view)
    }

    /// The keys are about to be used.
    func prepare() {
        light?.prepare()
        rigid?.prepare()
    }

    /// A key acted. `click` also plays the keyboard's own click, which the
    /// system plays only from an input or accessory view that asks for it,
    /// and only when the user has key clicks on.
    func keyActed(click: Bool = true) {
        light?.impactOccurred()
        light?.prepare()
        if click { UIDevice.current.playInputClick() }
    }

    /// A modifier went from armed to locked.
    func modifierLocked(click: Bool = true) {
        rigid?.impactOccurred()
        rigid?.prepare()
        if click { UIDevice.current.playInputClick() }
    }
}
