import CoreGraphics

// Where the laptop pose's keyboard and trackpad go in the pane below the
// fold. Pure geometry from the pane's size and the window's safe-area insets
// there: no device model, no fold API, no view. Tests inject the numbers.

/// How far the window's safe area stands in from the lower pane's edges. The
/// pane's top edge is the fold band's bottom edge and has no inset.
struct RemoteDeckInsets: Equatable, Sendable {
    var bottom: CGFloat = 0
    var left: CGFloat = 0
    var right: CGFloat = 0
}

struct RemoteDeckLayout: Equatable, Sendable {
    enum Arrangement: Equatable, Sendable {
        /// The trackpad under the keys, as wide as they are.
        case trackpadUnder
        /// The pane is too short for that: the trackpad beside the keys, on
        /// the right.
        case trackpadBeside
    }

    /// A key's place.
    struct Place: Equatable {
        /// What takes the key's touches. The cells tile the block of keys,
        /// so a finger between two caps still hits a key.
        var cell: CGRect
        /// What is drawn.
        var cap: CGRect
    }

    // MARK: The numbers

    /// The six rows at full size. A letter row is 44 points, the pitch the
    /// key bar and the pill use. The top row gives four, and the bottom row
    /// is taller: the Up and Down arrows share its height, and the thumbs
    /// land on it.
    static let naturalRowHeights: [CGFloat] = [40, 44, 44, 44, 44, 56]
    static let naturalKeysHeight: CGFloat = 272
    /// In a shorter pane the rows shrink together, down to this (36 points
    /// for a letter row), before the trackpad moves beside the keys.
    static let minimumKeysHeight: CGFloat = 224
    /// A key unit narrower than this is not a key: no drawn keyboard, and so
    /// no laptop pose.
    static let minimumUnit: CGFloat = 26
    /// The trackpad under the keys is at least this tall: seven wheel steps
    /// for two fingers that travel its height.
    static let minimumTrackpadHeight: CGFloat = 120
    /// The trackpad beside the keys is this wide.
    static let besideTrackpadWidth: CGFloat = 140
    /// Between the pane's sides and the keys, where the safe area leaves
    /// less.
    static let sideMargin: CGFloat = 6
    /// Between the pane's bottom edge and the trackpad, where the safe area
    /// leaves less.
    static let bottomMargin: CGFloat = 8
    /// Between the fold's band and the top row.
    static let topClearance: CGFloat = 8
    /// Between the keys and the trackpad.
    static let gap: CGFloat = 8
    /// A cap is its cell less this much on every side, as on the key bar.
    static let capInset: CGFloat = 3

    /// THE THRESHOLD. "Trackpad under the keys if the lower half is tall
    /// enough": from this pane height on. Below it the trackpad goes beside
    /// them.
    static func minimumPaneHeightForTrackpadUnder(bottomInset: CGFloat) -> CGFloat {
        topClearance + minimumKeysHeight + gap + minimumTrackpadHeight + max(bottomMargin, bottomInset)
    }

    // MARK: The result, in the pane's own coordinates

    let arrangement: Arrangement
    /// The block the six rows fill.
    let keys: CGRect
    let trackpad: CGRect
    /// The width of one key unit.
    let unit: CGFloat
    /// Top row first.
    let rowHeights: [CGFloat]
    private let paneWidth: CGFloat

    /// Nil: the pane holds neither arrangement, so the Monitor keeps its
    /// Standard layout there.
    init?(pane: CGSize, insets: RemoteDeckInsets) {
        let left = max(Self.sideMargin, insets.left), right = max(Self.sideMargin, insets.right)
        let room = CGRect(x: left, y: Self.topClearance, width: max(0, pane.width - left - right),
                          height: max(0, pane.height - Self.topClearance - max(Self.bottomMargin, insets.bottom)))
        let columns = RemoteDeckKeys.columns

        // Under: the keys across the whole width, the trackpad below them.
        // The rows give way first, down to their smallest.
        let wideUnit = room.width / columns
        let underHeight = min(Self.naturalKeysHeight, room.height - Self.gap - Self.minimumTrackpadHeight)
        if wideUnit >= Self.minimumUnit, underHeight >= Self.minimumKeysHeight {
            arrangement = .trackpadUnder
            unit = wideUnit
            keys = CGRect(x: room.minX, y: room.minY, width: room.width, height: underHeight)
            trackpad = CGRect(x: room.minX, y: keys.maxY + Self.gap, width: room.width,
                              height: room.maxY - keys.maxY - Self.gap)
        } else {
            // Beside: the trackpad takes a strip on the right, the keys the
            // rest. Right, whatever the language: a keyboard is not mirrored.
            let narrowUnit = (room.width - Self.gap - Self.besideTrackpadWidth) / columns
            let besideHeight = min(Self.naturalKeysHeight, room.height)
            guard narrowUnit >= Self.minimumUnit, besideHeight >= Self.minimumKeysHeight else { return nil }
            arrangement = .trackpadBeside
            unit = narrowUnit
            keys = CGRect(x: room.minX, y: room.minY, width: narrowUnit * columns, height: besideHeight)
            trackpad = CGRect(x: room.maxX - Self.besideTrackpadWidth, y: room.minY,
                              width: Self.besideTrackpadWidth, height: room.height)
        }
        let scale = keys.height / Self.naturalKeysHeight
        rowHeights = Self.naturalRowHeights.map { $0 * scale }
        paneWidth = pane.width
    }

    // MARK: Keys

    /// A place for every key of `rows`, row by row, in the same order as
    /// `rows` flattened. A row is laid out from the left. An upper half key
    /// takes the top half of its column and does not move on, so the lower
    /// half key that follows sits under it.
    func places(for rows: [[RemoteDeckKey]]) -> [Place] {
        var places: [Place] = []
        var y = keys.minY
        for (row, rowKeys) in rows.enumerated() {
            let height = rowHeights[row]
            var x = keys.minX
            for key in rowKeys {
                let column = CGRect(x: x, y: y, width: key.width * unit, height: height)
                let halves = column.divided(atDistance: height / 2, from: .minYEdge)
                let cell: CGRect, drawn: CGRect
                switch key.slot {
                case .full: (cell, drawn) = (column, column)
                case .upperHalf: (cell, drawn) = (halves.slice, halves.slice)
                case .lowerHalf: (cell, drawn) = (halves.remainder, halves.remainder)
                case .lowCap: (cell, drawn) = (column, halves.remainder)
                }
                // Where Up and Down meet the inset is half as deep, so that
                // the arrows keep their height.
                let top = key.slot == .lowerHalf || key.slot == .lowCap ? Self.capInset / 2 : Self.capInset
                let bottom = key.slot == .upperHalf ? Self.capInset / 2 : Self.capInset
                places.append(Place(cell: cell, cap: CGRect(
                    x: drawn.minX + Self.capInset, y: drawn.minY + top,
                    width: drawn.width - 2 * Self.capInset, height: drawn.height - top - bottom)))
                if key.slot != .upperHalf { x += column.width }
            }
            y += height
        }
        return places
    }

    /// Where a touch means a key: the block of keys, the margins between it
    /// and the band and the pane's sides, and the near half of the gap to
    /// the trackpad. The far half is nobody's, so that a finger that misses
    /// the trackpad's edge does not type a space. It ends at the pane's own
    /// top edge: nothing here is ever on the band.
    var touchArea: CGRect {
        switch arrangement {
        case .trackpadUnder:
            return CGRect(x: 0, y: 0, width: paneWidth, height: keys.maxY + Self.gap / 2)
        case .trackpadBeside:
            return CGRect(x: 0, y: 0, width: keys.maxX + Self.gap / 2, height: keys.maxY + Self.gap / 2)
        }
    }

    /// The key a touch at `point` lands on, as an index into `places`: the
    /// one whose cell holds it or, in the margins, the nearest one. Nil
    /// outside `touchArea`.
    func key(at point: CGPoint, in places: [Place]) -> Int? {
        guard touchArea.contains(point) else { return nil }
        // Pulled just inside the block. A CGRect does not contain its own far
        // edges, so a point on a shared edge is in exactly one cell.
        let inside = CGPoint(x: min(max(point.x, keys.minX), keys.maxX - 0.01),
                             y: min(max(point.y, keys.minY), keys.maxY - 0.01))
        return places.firstIndex { $0.cell.contains(inside) }
    }
}
