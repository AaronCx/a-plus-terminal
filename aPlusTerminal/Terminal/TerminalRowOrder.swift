import CoreText
import SwiftTerm
import UIKit

/// Where the cells of a row with Hebrew or Arabic in it are drawn. They are
/// stored in the order they are read in. On the screen they run from the right,
/// and numbers and other words among them from the left: the rules are Unicode's
/// (UAX #9), and Core Text has them.
///
/// SwiftTerm draws such rows by the same rules, but the order it finds is not
/// public. A test compares the two.
struct TerminalRowOrder: Equatable {
    private struct Cell: Equatable {
        /// Where it is stored.
        let column: Int
        /// Where it is drawn; a wide character takes two columns.
        let shown: Range<Int>
        let isFromTheRight: Bool
    }

    /// The cell in each column of the screen.
    private var screen: [Cell] = []

    /// The order of every row that the terminal made of one line, whose first
    /// letter decides about them all. nil if they are drawn as they are stored,
    /// which is nearly always so. In `state` is what a program can change: the
    /// direction, or that its cells are in their order already.
    static func ofLine(_ rows: [[TerminalText.Cell]], columnCount: Int, state: BidiPresentationState) -> [TerminalRowOrder]? {
        guard state.fallbackDirection == .rightToLeft || rows.joined().contains(where: { isFromTheRight($0.character) }) else { return nil }
        let isOrdered = state.supportMode == .explicit
        if isOrdered, state.fallbackDirection == .leftToRight { return nil }
        let ofItsLetters = isOrdered || !state.autodetectDirection
            ? nil : rows.joined().lazy.compactMap { direction($0.character) }.first
        let isFromRightToLeft = (ofItsLetters ?? state.fallbackDirection) == .rightToLeft

        // A line has blanks after its last character, or before it.
        let ends = rows.map { cells in (cells.lastIndex { $0.character != "\0" || $0.isRightHalf }).map { $0 + 1 } ?? 0 }
        let columns = zip(rows, ends).map { cells, end in (0..<end).filter { !cells[$0].isRightHalf } }
        // One UTF-16 unit for each character, so that a place in the text is one
        // in `columns`.
        let units = zip(rows, columns).flatMap { cells, columns in columns.map { unit(cells[$0].character) } }
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = isFromRightToLeft ? .rightToLeft : .leftToRight
        let typesetter = CTTypesetterCreateWithAttributedString(
            NSAttributedString(string: String(decoding: units, as: UTF16.self), attributes: [.paragraphStyle: style])
        )

        var first = 0, orders: [TerminalRowOrder] = []
        for (columns, end) in zip(columns, ends) {
            let width = max(end, columnCount)
            var order = TerminalRowOrder()
            if isFromRightToLeft { for column in (end..<width).reversed() { order.add(column, width: 1, isFromTheRight: true) } }
            func add(_ index: Int, isFromTheRight: Bool) {
                let next = index + 1 < columns.count ? columns[index + 1] : end
                order.add(columns[index], width: next - columns[index], isFromTheRight: isFromTheRight)
            }
            if isOrdered {
                for index in columns.indices.reversed() { add(index, isFromTheRight: true) }
            } else if !columns.isEmpty {
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: first, length: columns.count))
                // From the left of the screen to its right.
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let range = CTRunGetStringRange(run), isFromTheRight = CTRunGetStatus(run).contains(.rightToLeft)
                    let indices = range.location - first..<range.location - first + range.length
                    if isFromTheRight {
                        for index in indices.reversed() { add(index, isFromTheRight: true) }
                    } else {
                        for index in indices { add(index, isFromTheRight: false) }
                    }
                }
            }
            if !isFromRightToLeft { for column in end..<width { order.add(column, width: 1, isFromTheRight: false) } }
            // Whatever a program prints: every cell has its place, or none.
            guard order.screen.count == width else { return nil }
            orders.append(order)
            first += columns.count
        }
        return orders
    }

    private mutating func add(_ column: Int, width: Int, isFromTheRight: Bool) {
        let cell = Cell(column: column, shown: screen.count..<screen.count + width, isFromTheRight: isFromTheRight)
        screen += Array(repeating: cell, count: width)
    }

    /// The letters that run from the right, and the signs that make others do so.
    private static func isFromTheRight(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF,
             0x200F, 0x202B, 0x202E, 0x2067: true
        default: false
        }
    }

    private static func isFromTheRight(_ character: Character) -> Bool {
        character.unicodeScalars.contains(where: isFromTheRight)
    }

    private static func direction(_ character: Character) -> BidiDirection? {
        for scalar in character.unicodeScalars {
            if scalar.value == 0x200F { return .rightToLeft }
            if scalar.value == 0x200E { return .leftToRight }
            if scalar.properties.isAlphabetic { return isFromTheRight(scalar) ? .rightToLeft : .leftToRight }
        }
        return nil
    }

    /// The first part of a character, or a sign that runs the same way in place
    /// of one that takes two units.
    private static func unit(_ character: Character) -> UInt16 {
        let scalar = character.unicodeScalars.first!
        if scalar == "\0" { return 0x20 }
        return UInt16(exactly: scalar.value) ?? (isFromTheRight(scalar) ? 0x200F : 0xB7)
    }

    // MARK: - From the screen to the cells

    func column(at shown: Int) -> Int { screen[shown].column }

    /// The place between two cells that is nearest to one on the screen, in
    /// columns from the left.
    func edge(at x: CGFloat) -> Int {
        let cell = screen[min(max(Int(x), 0), screen.count - 1)]
        let isInItsRightHalf = x >= CGFloat(cell.shown.lowerBound + cell.shown.upperBound) / 2
        return isInItsRightHalf == cell.isFromTheRight ? cell.column : cell.column + cell.shown.count
    }

    // MARK: - From the cells to the screen

    private func cell(_ column: Int) -> Cell {
        screen.first { ($0.column..<$0.column + $0.shown.count).contains(column) }!
    }

    /// Where a text that begins with a cell begins.
    func start(_ column: Int) -> Int {
        let cell = cell(column)
        return cell.isFromTheRight ? cell.shown.upperBound : cell.shown.lowerBound
    }

    /// Where a text that ends with a cell ends.
    func end(_ column: Int) -> Int {
        let cell = cell(column)
        return cell.isFromTheRight ? cell.shown.lowerBound : cell.shown.upperBound
    }

    /// Cells that follow one another can be drawn in several places.
    func shown(_ columns: Range<Int>) -> [Range<Int>] {
        var shown: [Range<Int>] = []
        for (at, cell) in screen.enumerated() where columns.contains(cell.column) {
            if let last = shown.last, last.upperBound == at {
                shown[shown.count - 1] = last.lowerBound..<at + 1
            } else {
                shown.append(at..<at + 1)
            }
        }
        return shown
    }
}
