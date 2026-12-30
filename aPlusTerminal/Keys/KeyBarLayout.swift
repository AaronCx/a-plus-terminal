import CoreGraphics

/// A key bar on the system keyboard's ten-column grid: ten keys that are
/// always there, and a strip that pages sideways through the others. Two rows
/// while one row cannot hold the ten fixed keys and at least four more, one
/// row otherwise. From the bar's own width and nothing else.
///
/// The Monitor's bar and the terminal's bar are both this one.
struct KeyBarLayout: Equatable {
    static let fixedKeys = 10
    /// One key and its gap, when the row is not limited by the width.
    static let minimumPitch: CGFloat = 44
    static let oneRowHeight: CGFloat = 52
    static let twoRowHeight: CGFloat = 94
    static let rowHeight: CGFloat = 38
    static let dotsHeight: CGFloat = 7
    /// Two rows: how far the ten columns stand in from the bar's sides, so
    /// that a key sits over the keyboard's key in its column. The keyboard's
    /// own top row starts 6⅔ points in (measured on iOS 26.5 and 27.2 at 402
    /// points wide), and a key is its cell less 3 points.
    static let gridInset: CGFloat = 11.0 / 3

    /// 1 or 2.
    var rows: Int
    /// Keys on one page of the paged strip.
    var pageColumns: Int
    var height: CGFloat

    /// `hasStrip`: there are keys for the paged strip. Without any, the fixed
    /// keys are one row at every width.
    init(width: CGFloat, hasStrip: Bool = true) {
        let oneRowFits = width >= CGFloat(Self.fixedKeys + 4) * Self.minimumPitch   // 616 points
        rows = oneRowFits || !hasStrip ? 1 : 2
        pageColumns = oneRowFits
            ? max(4, Int((width - CGFloat(Self.fixedKeys) * Self.minimumPitch) / Self.minimumPitch))
            : Self.fixedKeys
        height = rows == 1 ? Self.oneRowHeight : Self.twoRowHeight
    }

    /// Each group's keys cut into pages; every group starts a new page.
    func pages<Key>(of groups: [[Key]]) -> [[Key]] {
        groups.flatMap { group in
            stride(from: 0, to: group.count, by: pageColumns).map { Array(group[$0..<min($0 + pageColumns, group.count)]) }
        }
    }

    /// The page of this layout that holds the first key of page `page` of
    /// `old`: where the strip goes when the bar changes its width, so that
    /// the keys the user was looking at are still in view.
    func page<Key>(showing page: Int, of old: KeyBarLayout, in groups: [[Key]]) -> Int {
        let before = old.pages(of: groups).prefix(max(0, page)).reduce(0) { $0 + $1.count }
        var counted = 0
        for (index, keys) in pages(of: groups).enumerated() {
            counted += keys.count
            if before < counted { return index }
        }
        return 0
    }
}
