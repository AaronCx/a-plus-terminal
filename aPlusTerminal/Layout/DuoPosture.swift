import CoreGraphics

/// How an iPhone Duo is folded, read from the window's division (fold)
/// region. There is no posture API: iOS 27.1 reports the fold only as a
/// reserved region of kind `.division`, active while the device is partly
/// folded. Apple's sample takes the first active division (the Duo has one
/// fold) and compares its sides: a band wider than tall runs across the
/// screen, so the device stands like a laptop with content above the fold and
/// controls below it; taller than wide is a book. No active division is flat
/// (or closed, on the outer panel).
///
/// Pure CoreGraphics and ungated, so it is unit-tested on every simulator,
/// iOS 26 included. Reading the regions is `DuoFoldObserver`'s job, behind
/// `#if DUO_SDK`.
enum DuoPosture: String, Equatable, Sendable {
    case flat, book, laptop

    /// - Parameters:
    ///   - regions: the ACTIVE division frames, in the coordinates of the
    ///     view that asked (only the first is used).
    ///   - bounds: that view's own bounds, in the same coordinates.
    static func classify(regions: [CGRect], in bounds: CGRect) -> DuoPosture {
        guard let first = regions.first, bounds.width > 0, bounds.height > 0 else { return .flat }
        // A frame can start at negative coordinates or run past the view
        // (Apple: regions overlapping the view are returned whole), so only
        // the part over this view counts.
        let band = first.intersection(bounds)
        guard !band.isNull else { return .flat }
        if band.width > band.height { return .laptop }
        if band.height > band.width { return .book }
        return .flat
    }
}

/// One reading of the fold, in global (window) coordinates.
struct DuoFold: Equatable, Sendable {
    var posture: DuoPosture
    /// The first active division; nil when flat.
    var band: CGRect?
    /// The whole window the fold was read in.
    var window: CGRect
    /// The top of the reading screen's content area: the window's top
    /// safe-area edge there (below the status and navigation bars).
    var contentTop: CGFloat

    static let flat = DuoFold(posture: .flat, band: nil, window: .zero, contentTop: 0)

    /// - Parameters:
    ///   - regions: active division frames in the probe's own coordinates.
    ///   - localOrigin: where that coordinate space's origin is, globally.
    ///   - window: the window, globally.
    ///   - contentTop: the screen's top safe-area edge, globally.
    static func reading(regions: [CGRect], localOrigin: CGPoint, window: CGRect, contentTop: CGFloat) -> DuoFold {
        let global = regions.map { $0.offsetBy(dx: localOrigin.x, dy: localOrigin.y) }
        let posture = DuoPosture.classify(regions: global, in: window)
        return DuoFold(posture: posture, band: posture == .flat ? nil : global.first,
                       window: window, contentTop: contentTop)
    }

    /// What a laptop split divides: from below the top bars to the bottom
    /// of the window. In laptop mode the screen runs to the window's bottom
    /// edge (over the home indicator, where only the empty lower deck is),
    /// so the split needs nothing but this reading.
    var splitArea: CGRect {
        CGRect(x: window.minX, y: contentTop, width: window.width, height: max(0, window.maxY - contentTop))
    }

    /// A screen's laptop split: the laptop pose, the setting ("Laptop layout
    /// when half-folded") on, and room above and below the fold. nil means
    /// the normal layout, which every other pose gets too. The terminal and
    /// the Monitor both lay out from this.
    func laptopSplit(enabled: Bool) -> DuoLaptopSplit? {
        guard enabled, posture == .laptop, let band else { return nil }
        return DuoLaptopSplit.split(band: band, in: splitArea)
    }
}

/// The laptop-pose layout of one screen: content above the fold band, the
/// band itself kept empty, input below it. Nothing ever overlaps the band.
struct DuoLaptopSplit: Equatable, Sendable {
    /// From the top of `bounds` to the band's top edge.
    let content: CGRect
    /// The band, clipped to `bounds` and widened to its full width: nothing
    /// to read or touch sits beside the fold either.
    let band: CGRect
    /// From the band's bottom edge to the bottom of `bounds`.
    let input: CGRect

    /// The height of the terminal's key bar across this screen (it does not
    /// grow with Dynamic Type): one row on the Duo's inner display. A bar
    /// without a strip can be lower, and then fits wherever this does.
    var keyBarHeight: CGFloat { KeyBarLayout(width: input.width).height }

    /// - Parameters:
    ///   - band: the division, in the same coordinates as `bounds`.
    ///   - bounds: the area to split (a screen's safe area).
    /// - Returns: nil unless the band runs across `bounds` (wider than tall)
    ///   with room on both sides of it.
    static func split(band: CGRect, in bounds: CGRect) -> DuoLaptopSplit? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let clipped = band.intersection(bounds)
        guard !clipped.isNull, clipped.width > clipped.height else { return nil }
        let content = CGRect(x: bounds.minX, y: bounds.minY,
                             width: bounds.width, height: clipped.minY - bounds.minY)
        let input = CGRect(x: bounds.minX, y: clipped.maxY,
                           width: bounds.width, height: bounds.maxY - clipped.maxY)
        guard content.height > 0, input.height > 0 else { return nil }
        return DuoLaptopSplit(
            content: content,
            band: CGRect(x: bounds.minX, y: clipped.minY, width: bounds.width, height: clipped.height),
            input: input
        )
    }

    /// Whether the input side holds the key bar, and still does with the
    /// software keyboard up: its top (global, nil when hidden) must leave the
    /// bar uncovered. The Duo's own keyboard in the laptop pose starts at the
    /// band's top edge, so it never fits.
    func fitsInput(keyboardTop: CGFloat?) -> Bool {
        guard input.height >= keyBarHeight else { return false }
        guard let keyboardTop else { return true }
        return keyboardTop >= input.minY + keyBarHeight
    }

    /// Where the key bar docks in the laptop pose. Both docks keep the bar
    /// and the content off the band, and the bar out from under the keyboard.
    enum Dock: Equatable, Sendable {
        /// At the top of `input`, right under the band. The rest of `input`
        /// is the lower deck: room for a software keyboard that starts below
        /// the bar, or the hardware-keyboard palette.
        case belowBand
        /// Ending at the band's top edge, with the band and everything below
        /// it left to the keyboard: it is up and starts on the band or under
        /// it, but covers the bar's place below the band (the Duo's own
        /// keyboard in this pose starts at the band's top edge), or there is
        /// no such place.
        case aboveBand
    }

    /// The dock for a software keyboard whose top edge is `keyboardTop`
    /// (global, nil when hidden). nil when the keyboard reaches above the
    /// band: the screen then keeps its normal layout, where the bar rides on
    /// the keyboard and so sits above the band too. Its geometry comes from
    /// the system's keyboard safe area, not from `keyboardTop`, so a stray
    /// keyboard frame (UIKit sends scaled ones mid-rotation) costs nothing.
    func dock(keyboardTop: CGFloat?) -> Dock? {
        if fitsInput(keyboardTop: keyboardTop) { return .belowBand }
        if let keyboardTop, keyboardTop < band.minY { return nil }
        return .aboveBand
    }
}
