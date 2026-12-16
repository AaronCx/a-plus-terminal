import CoreGraphics

/// The Monitor's laptop pose as geometry: the remote screen above the fold
/// (`screen`), nothing on the band, and below it the drawn keyboard and the
/// trackpad (`deck`). From the terminal's own split, setting and fold reading
/// (`DuoFold.laptopSplit`), and the window's safe-area insets.
///
/// It exists only where the whole of it fits: a band across the window with
/// the setting on, room for the remote screen above it, and room for the
/// keyboard and the trackpad below it. Anything else is the Standard layout,
/// which has the system keyboard. So there is no pose without a keyboard.
struct VNCLaptopPose: Equatable {
    let split: DuoLaptopSplit
    /// The keyboard and the trackpad, in the coordinates of the pane below
    /// the fold (`split.input`'s origin is their origin).
    let deck: RemoteDeckLayout

    /// Shorter than this above the fold, the remote screen is not worth
    /// showing there.
    static let minimumScreenHeight: CGFloat = 120

    /// nil: the Standard layout. Also while `insets` is nil, which is before
    /// the window's safe area has been read once: a pane that turns out too
    /// small must not show the keyboard for a moment.
    init?(fold: DuoFold, enabled: Bool, insets: RemoteDeckInsets?) {
        guard let insets, let split = fold.laptopSplit(enabled: enabled),
              split.content.height >= Self.minimumScreenHeight,
              let deck = RemoteDeckLayout(pane: split.input.size, insets: insets) else { return nil }
        self.split = split
        self.deck = deck
    }

    /// Where the remote screen is drawn, aspect-fit and zoomable.
    var screen: CGRect { split.content }

    /// The Monitor's bottom inset: the band and the pane below it, from the
    /// band's top edge to the bottom of the window.
    var lowerHeight: CGFloat { split.band.height + split.input.height }

    /// A rectangle of the deck in the window's coordinates.
    func inWindow(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: split.input.minX, dy: split.input.minY)
    }
}
