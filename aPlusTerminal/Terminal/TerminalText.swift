import Foundation

/// Which text a touch on a terminal means: the word, the sentence, the
/// paragraph or the line around a place, and what of it is copied.
///
/// A terminal holds rows of cells and no text. A program such as Claude Code
/// draws paragraphs with line ends of its own, indentation, bullets and frames,
/// and tmux puts panes side by side, so all of that is read from the picture.
/// This type gets rows of cells and gives back places; it knows nothing of
/// SwiftTerm or UIKit.
struct TerminalText {
    struct Cell: Equatable {
        /// NUL for a cell that nothing was written to.
        let character: Character
        /// The second cell of a wide character, which stands in the first.
        let isRightHalf: Bool
        /// Asked for so often that it is worked out once.
        fileprivate let isBlank: Bool

        init(character: Character, isRightHalf: Bool = false) {
            self.character = character
            self.isRightHalf = isRightHalf
            isBlank = !isRightHalf && (character == " " || character == "\0" || character == "\u{A0}")
        }
    }

    struct Row: Equatable {
        var cells: [Cell]
        /// The terminal wrapped the row above into this one: no line end.
        var continuesTheRowAbove = false
    }

    struct Place: Comparable, Hashable {
        var row: Int
        var col: Int

        static func < (one: Place, other: Place) -> Bool {
            (one.row, one.col) < (other.row, other.col)
        }
    }

    /// A pane, a box or the whole terminal: text never runs out of it.
    struct Area: Hashable {
        var rows: Range<Int>
        var columns: Range<Int>

        func nearest(to place: Place) -> Place {
            Place(row: min(max(place.row, rows.lowerBound), rows.upperBound - 1),
                  col: min(max(place.col, columns.lowerBound), columns.upperBound))
        }
    }

    /// The text from `start` up to `end`, with whole rows of the area between.
    struct Stretch: Equatable {
        var start: Place
        var end: Place
        var area: Area

        func joined(with other: Stretch) -> Stretch {
            Stretch(start: min(start, other.start), end: max(end, other.end), area: area)
        }
    }

    /// What a stretch has in one row, and what follows it in the copied text.
    struct Piece: Equatable {
        enum Ending: String { case nothing = "", blank = " ", lineEnd = "\n" }

        var row: Int
        var columns: Range<Int>
        var ending: Ending
    }

    private let rowCount: Int
    private let columnCount: Int
    /// The rows the program draws on. Those above are the scrollback, which has
    /// no panes.
    private let screen: Range<Int>
    private let load: (Int) -> Row
    private let seen = Seen()

    /// Rows are asked for when they are needed, once each.
    private final class Seen {
        var rows: [Row?] = []
        var texts: [Area: [Int: RowText?]] = [:]
        var paragraphs: [Area: [Int: Paragraph]] = [:]
    }

    init(rowCount: Int, columnCount: Int, screen: Range<Int>, row: @escaping (Int) -> Row) {
        self.rowCount = rowCount
        self.columnCount = columnCount
        self.screen = screen
        load = row
        seen.rows = Array(repeating: nil, count: rowCount)
    }

    private func row(_ number: Int) -> Row {
        guard seen.rows.indices.contains(number) else { return Row(cells: []) }
        if let row = seen.rows[number] { return row }
        let row = load(number)
        seen.rows[number] = row
        return row
    }

    private static let unwritten = Cell(character: "\0")

    private func cell(_ row: Int, _ col: Int) -> Cell {
        let cells = self.row(row).cells
        return cells.indices.contains(col) ? cells[col] : Self.unwritten
    }

    private func character(_ row: Int, _ col: Int) -> Character { cell(row, col).character }

    // MARK: - Frames

    private static let verticals = Set("│┃║┆┇┊┋╎╏▏▎▍▌▐▕")
    private static let horizontals = Set("─━═┄┅┈┉╌╍")
    private static let topLeft = Set("┌┍┎┏╒╓╔╭"), topRight = Set("┐┑┒┓╕╖╗╮")
    private static let bottomLeft = Set("└┕┖┗╘╙╚╰"), bottomRight = Set("┘┙┚┛╛╜╝╯")
    private static let corners = topLeft.union(topRight).union(bottomLeft).union(bottomRight)

    private static func isFrame(_ character: Character) -> Bool {
        if verticals.contains(character) { return true }
        let scalars = character.unicodeScalars
        return scalars.count == 1 && (0x2500...0x257F).contains(scalars.first!.value)
    }

    /// ├ ┬ ┼ and the like: a line that goes on in at least three directions.
    private static func isJoint(_ character: Character) -> Bool {
        isFrame(character) && !verticals.contains(character) && !horizontals.contains(character)
            && !corners.contains(character)
    }

    private func isSide(_ row: Int, _ col: Int) -> Bool {
        let character = character(row, col)
        return Self.verticals.contains(character) || Self.isJoint(character)
    }

    /// How far the upright line at a place goes, its corners left out.
    private func side(_ row: Int, _ col: Int) -> ClosedRange<Int>? {
        guard isSide(row, col) else { return nil }
        var top = row, bottom = row
        while top > screen.lowerBound, isSide(top - 1, col) { top -= 1 }
        while bottom + 1 < screen.upperBound, isSide(bottom + 1, col) { bottom += 1 }
        return top...bottom
    }

    /// The innermost box around a place, else the pane between tmux's lines,
    /// else the whole terminal. The lines between the columns of a table are
    /// neither, and a table is one area.
    func area(at place: Place) -> Area {
        var area = Area(rows: 0..<rowCount, columns: 0..<columnCount)
        guard screen.contains(place.row) else { return area }
        for col in (0..<max(place.col, 0)).reversed() {
            guard let box = box(leftSide: col, at: place.row), box.columns.contains(place.col) else { continue }
            area = box
            break
        }
        for col in (area.columns.lowerBound..<max(place.col, area.columns.lowerBound)).reversed() {
            guard let rows = paneLine(col, at: place.row, paneIsAt: 1) else { continue }
            area = Area(rows: area.rows.clamped(to: rows), columns: col + 1..<area.columns.upperBound)
            break
        }
        for col in min(place.col + 1, area.columns.upperBound)..<area.columns.upperBound {
            guard let rows = paneLine(col, at: place.row, paneIsAt: -1) else { continue }
            area = Area(rows: area.rows.clamped(to: rows), columns: area.columns.lowerBound..<col)
            break
        }
        return area
    }

    /// One pair of corners is enough: the other one may have scrolled off, or
    /// something may be written over it.
    private func box(leftSide col: Int, at row: Int) -> Area? {
        guard let side = side(row, col) else { return nil }
        let top = side.lowerBound - 1, bottom = side.upperBound + 1
        var right: Int?
        if screen.contains(top), Self.topLeft.contains(character(top, col)) {
            right = (col + 1..<columnCount).first { Self.topRight.contains(character(top, $0)) }
        }
        if right == nil, screen.contains(bottom), Self.bottomLeft.contains(character(bottom, col)) {
            right = (col + 1..<columnCount).first { Self.bottomRight.contains(character(bottom, $0)) }
        }
        guard let right, right > col + 1, isSide(row, right) else { return nil }
        return Area(rows: side.lowerBound..<side.upperBound + 1, columns: col + 1..<right)
    }

    /// The rows of the pane beside a line that tmux draws between panes. Such a
    /// line ends at the edge of the screen, or up to two rows from it where the
    /// status line is, or in a line across; the lines of a table and the bar
    /// beside a quote end in the middle of the text, and those of a box in a
    /// corner.
    private func paneLine(_ col: Int, at row: Int, paneIsAt inside: Int) -> Range<Int>? {
        guard let side = side(row, col), side.count > 2 else { return nil }
        let (top, bottom) = (side.lowerBound, side.upperBound)
        func ends(at end: Int, next: Int, distance: Int, in lines: Set<Character>) -> Bool {
            if Self.isJoint(character(end, col)) { return lines.contains(character(end, col)) && isPaneLineAcross(end, col) }
            return distance <= 2 && !(screen.contains(next) && Self.corners.contains(character(next, col)))
        }
        guard ends(at: top, next: top - 1, distance: top - screen.lowerBound, in: Self.fromAbove),
              ends(at: bottom, next: bottom + 1, distance: screen.upperBound - 1 - bottom, in: Self.fromBelow) else { return nil }
        func isAcross(_ row: Int) -> Bool {
            Self.isJoint(character(row, col)) && Self.horizontals.contains(character(row, col + inside))
        }
        var rows = row..<row + 1
        while rows.lowerBound > top, !isAcross(rows.lowerBound - 1) { rows = rows.lowerBound - 1..<rows.upperBound }
        while rows.upperBound <= bottom, !isAcross(rows.upperBound) { rows = rows.lowerBound..<rows.upperBound + 1 }
        return rows
    }

    /// The joints at which an upright line begins and ends.
    private static let fromAbove = Set("┬┭┮┯┰┱┲┳╤╥╦"), fromBelow = Set("┴┵┶┷┸┹┺┻╧╨╩")

    /// The line across between two panes, which can have a title in it, goes to
    /// the edge of the screen or to another line between panes, and that of a
    /// table to a corner.
    private func isPaneLineAcross(_ row: Int, _ col: Int) -> Bool {
        [-1, 1].allSatisfy { step in
            var at = col + step
            while (0..<columnCount).contains(at) {
                let character = character(row, at)
                if Self.corners.contains(character) { return false }
                if Self.isJoint(character), !Self.fromAbove.contains(character), !Self.fromBelow.contains(character) { return true }
                at += step
            }
            return true
        }
    }

    /// The upright line between two of tmux's panes, at a place or right beside
    /// it: a finger is thicker than a line. The lines that a program draws in
    /// its text are none, unless they are as long as one.
    ///
    /// Nothing is said of a line across. Claude Code draws them over the whole
    /// width, over and under what one types, and they look the same as tmux's.
    func border(near place: Place) -> Place? {
        guard screen.contains(place.row) else { return nil }
        return [place.col, place.col - 1, place.col + 1].first { isBorder($0, at: place.row) }.map { Place(row: place.row, col: $0) }
    }

    private func isBorder(_ col: Int, at row: Int) -> Bool {
        // Not the thinner and the thicker bars beside a quote: tmux has none.
        if Self.uprights.contains(character(row, col)) || Self.isJoint(character(row, col)), paneLine(col, at: row, paneIsAt: 1) != nil { return true }
        // With `pane-border-lines simple`: from the top to the bottom, up to the
        // status line. A shorter one is more likely part of a table.
        let rows = screen.dropFirst(2).dropLast(2)
        return "|+".contains(character(row, col)) && rows.count > 2 && rows.allSatisfy { "|+".contains(character($0, col)) }
    }

    /// What tmux draws between panes that stand beside one another.
    private static let uprights = Set("│┃║")

    // MARK: - Rows

    /// The text of a row, without blanks and frame at the sides.
    private struct RowText {
        var columns: Range<Int>
        /// Where the text begins after a bullet, a number or a prompt.
        var textStart: Int
        /// A line across, not text.
        var isRule: Bool
        /// Its mark is one of a list, whose items some programs go on with
        /// under the mark.
        var isListItem: Bool

        var hasMark: Bool { textStart > columns.lowerBound }
    }

    private func text(_ row: Int, _ area: Area) -> RowText? {
        if let known = seen.texts[area]?[row] { return known }
        let text = readText(row, area)
        seen.texts[area, default: [:]][row] = .some(text)
        return text
    }

    private func readText(_ row: Int, _ area: Area) -> RowText? {
        func firstText(from col: Int, to end: Int) -> Int? { (col..<max(col, end)).first { !cell(row, $0).isBlank } }
        func endOfText(from start: Int, to end: Int) -> Int {
            ((start..<max(start, end)).last { !cell(row, $0).isBlank }).map { $0 + 1 } ?? start
        }
        guard var start = firstText(from: area.columns.lowerBound, to: area.columns.upperBound) else { return nil }
        var end = endOfText(from: start, to: area.columns.upperBound)

        if isRule(row, start..<end) {
            if !Self.horizontals.contains(character(row, start)), Self.isFrame(character(row, start)) { start += 1 }
            if end > start, !Self.horizontals.contains(character(row, end - 1)), Self.isFrame(character(row, end - 1)) { end -= 1 }
            return start < end ? RowText(columns: start..<end, textStart: start, isRule: true, isListItem: false) : nil
        }
        // The side of a box, or the bar beside a quote. The lines that `tree`
        // draws are followed by more of them, and stay.
        while Self.verticals.contains(character(row, start)) {
            guard let next = firstText(from: start + 1, to: end) else { return nil }
            let hasBothSides = Self.verticals.contains(character(row, end - 1))
            guard hasBothSides || !Self.isFrame(character(row, next)) else { break }
            start = next
            if hasBothSides { end = endOfText(from: start, to: end - 1) }
            guard start < end else { return nil }
        }
        let last = end - 1
        if Self.verticals.contains(character(row, last)),
           [row - 1, row + 1].contains(where: { screen.contains($0) && Self.isFrame(character($0, last)) }) {
            end = endOfText(from: start, to: last)
            guard start < end else { return nil }
        }

        let (textStart, isListItem) = textAfterTheMark(row, start..<end)
        return RowText(columns: start..<end, textStart: textStart, isRule: false, isListItem: isListItem)
    }

    private func isRule(_ row: Int, _ columns: Range<Int>) -> Bool {
        let characters = columns.map { character(row, $0) }
        let first = characters[0], last = characters[characters.count - 1]
        if Self.isFrame(first), !Self.verticals.contains(first) {
            let across = characters.count { Self.horizontals.contains($0) }
            return across >= 10 || (across >= 2 && Self.isFrame(last) && !Self.verticals.contains(last))
        }
        guard characters.count >= 3 else { return false }
        if "-=_*~".contains(first), characters.allSatisfy({ $0 == first }) { return true }
        return "+|".contains(first) && characters.contains("-") && characters.allSatisfy { "+-=|:".contains($0) }
    }

    private static let bullets = Set("•◦‣▪▫▸▹►●○◯·*-+☐☑☒✔✓✗✘✅❌")
    /// What Claude Code puts before a message or a result, and shells before a
    /// command.
    private static let marks = Set("⏺⎿✻✽✶✳✢❯➜>»$%#λ")

    private func textAfterTheMark(_ row: Int, _ columns: Range<Int>) -> (start: Int, isListItem: Bool) {
        func after(_ col: Int) -> Int? {
            guard col >= columns.upperBound || cell(row, col).isBlank else { return nil }
            return (col..<max(col, columns.upperBound)).first { !cell(row, $0).isBlank } ?? columns.upperBound
        }
        let first = columns.lowerBound, mark = character(row, first)
        var next = first + 1
        while next < columns.upperBound, cell(row, next).isRightHalf { next += 1 }
        if Self.bullets.contains(mark) || Self.marks.contains(mark), let start = after(next) {
            return (start, Self.bullets.contains(mark))
        }
        // 1. or 12) or (3)
        var digits = mark == "(" ? next : first
        let firstDigit = digits
        while digits < columns.upperBound, character(row, digits).isASCII, character(row, digits).isNumber { digits += 1 }
        if (1...3).contains(digits - firstDigit), digits < columns.upperBound,
           mark == "(" ? character(row, digits) == ")" : ".)".contains(character(row, digits)),
           let start = after(digits + 1) {
            return (start, true)
        }
        // me@host src % and ~/src $ and [me@host src]#
        var words = [""]
        for col in columns.prefix(60) {
            let character = character(row, col)
            if "$%#❯➜".contains(character), let start = after(col + 1), let name = words.first, !name.isEmpty,
               "[(".contains(name.first!) || name.contains(where: { "@:/~".contains($0) }),
               !(words.last { !$0.isEmpty }!.allSatisfy(\.isNumber)) {
                return (start, false)
            }
            if cell(row, col).isBlank { words.append("") } else { words[words.count - 1].append(character) }
            if words.count > 4 { break }
        }
        return (first, false)
    }

    /// The cells of all the rows that the terminal made of the line a row is in.
    func line(at row: Int) -> (rows: ClosedRange<Int>, cells: [[Cell]]) {
        let rows = line(row, Area(rows: 0..<rowCount, columns: 0..<columnCount))
        return (rows, rows.map { self.row($0).cells })
    }

    /// The rows of one line, where the terminal wrapped it.
    private func line(_ row: Int, _ area: Area) -> ClosedRange<Int> {
        var rows = row...row
        while rows.lowerBound > area.rows.lowerBound, isWrappedInto(rows.lowerBound, area) {
            rows = rows.lowerBound - 1...rows.upperBound
        }
        while rows.upperBound + 1 < area.rows.upperBound, isWrappedInto(rows.upperBound + 1, area) {
            rows = rows.lowerBound...rows.upperBound + 1
        }
        return rows
    }

    private func isWrappedInto(_ row: Int, _ area: Area) -> Bool {
        area.columns == 0..<columnCount && self.row(row).continuesTheRowAbove
    }

    // MARK: - Paragraphs

    private struct Paragraph {
        var rows: ClosedRange<Int>
        /// After its bullet or prompt.
        var start: Place
        var end: Place
        /// Words that a program broke into rows to fit a width, and no code,
        /// list or table.
        var isRunningText: Bool
        /// The column its rows are broken at.
        var width: Int
    }

    /// The rows around one that have text at the same left edge, or under the
    /// text of a list item. A blank row, a line across, another bullet, a prompt
    /// and another indentation end it.
    private func paragraph(_ row: Int, _ area: Area) -> Paragraph? {
        if let known = seen.paragraphs[area]?[row] { return known }
        guard let text = text(row, area), !text.isRule else { return nil }
        var rows = row...row
        while rows.lowerBound > area.rows.lowerBound, goesOn(from: rows.lowerBound - 1, area) {
            rows = rows.lowerBound - 1...rows.upperBound
        }
        while rows.upperBound + 1 < area.rows.upperBound, goesOn(from: rows.upperBound, area) {
            rows = rows.lowerBound...rows.upperBound + 1
        }
        let first = self.text(rows.lowerBound, area)!, last = self.text(rows.upperBound, area)!
        let (isRunningText, width) = readWidth(rows, area)
        let paragraph = Paragraph(
            rows: rows, start: Place(row: rows.lowerBound, col: first.textStart),
            end: Place(row: rows.upperBound, col: last.columns.upperBound),
            isRunningText: isRunningText, width: width
        )
        for row in rows { seen.paragraphs[area, default: [:]][row] = paragraph }
        return paragraph
    }

    /// Whether the row below belongs to the same paragraph.
    private func goesOn(from row: Int, _ area: Area) -> Bool {
        guard let above = text(row, area), !above.isRule, let below = text(row + 1, area), !below.isRule else { return false }
        if isWrappedInto(row + 1, area) { return true }
        guard !below.hasMark else { return false }
        let head = text(line(row, area).lowerBound, area) ?? above
        if below.columns.lowerBound == head.textStart { return true }
        return head.isListItem && below.columns.lowerBound == head.columns.lowerBound
            && !hadRoom(row, area, width: area.columns.upperBound - Self.margin)
    }

    /// Programs leave up to so many columns free at the right (Claude Code
    /// does): a row that ends there is full.
    private static let margin = 6

    /// Whether the first word of the next row would have fitted into this one.
    private func hadRoom(_ row: Int, _ area: Area, width: Int) -> Bool {
        guard let above = text(row, area), let below = text(row + 1, area) else { return true }
        let word = below.columns.prefix { !cell(row + 1, $0).isBlank }.count
        return above.columns.upperBound + 1 + word <= width
    }

    /// What follows a row in the copied text.
    ///
    /// The terminal wrapped it: nothing. A program wrapped it: a blank, but only
    /// between two rows of one paragraph of running text, when the first word of
    /// the next row would not have fitted into this one, and this one is not
    /// short. In every other case, and in doubt, the line end stays: code, lists,
    /// tables and commands are worth nothing without theirs.
    private func ending(_ row: Int, _ area: Area) -> Piece.Ending {
        guard row + 1 < area.rows.upperBound else { return .lineEnd }
        if isWrappedInto(row + 1, area) { return .nothing }
        guard let paragraph = paragraph(row, area), paragraph.isRunningText, paragraph.rows.contains(row + 1),
              !hadRoom(row, area, width: paragraph.width),
              let above = text(row, area), let below = text(row + 1, area),
              above.columns.count * 2 >= paragraph.width - above.columns.lowerBound else { return .lineEnd }
        // Lines of a log or a list, all made alike.
        let (one, other) = (words(row, above.columns)[0], words(row + 1, below.columns)[0])
        if one.first!.isNumber && other.first!.isNumber { return .lineEnd }
        if one == other, !one.first!.isLowercase { return .lineEnd }
        return .blank
    }

    private func words(_ row: Int, _ columns: Range<Int>) -> [String] {
        columns.split { cell(row, $0).isBlank }.map { word in
            String(word.filter { !cell(row, $0).isRightHalf }.map { character(row, $0) })
        }
    }

    private static let signsOfCode: Set<String> = [
        "=", "==", "===", "!=", "+=", "-=", ":=", "=>", "->", "<-", "&&", "||", "|", ">>", "<<", "{", "}", "//", "/*", "*/", "\\",
    ]

    private func readWidth(_ rows: ClosedRange<Int>, _ area: Area) -> (isRunningText: Bool, width: Int) {
        var plain = 0, all = 0, widest = 0, isText = true
        for row in rows {
            let columns = text(row, area)!.columns
            let words = words(row, columns)
            widest = max(widest, columns.upperBound)
            all += words.count
            plain += words.count(where: Self.isPlain)
            // Columns that stand under one another, but not the two blanks that
            // some put after a sentence.
            let start = text(row, area)!.textStart
            let hasColumns = (start..<max(start, columns.upperBound - 1)).contains {
                cell(row, $0).isBlank && cell(row, $0 + 1).isBlank && !($0 > start && ".!?:".contains(character(row, $0 - 1)))
                    && !($0 > start && cell(row, $0 - 1).isBlank)
            }
            let isTable = columns.contains { Self.isFrame(character(row, $0)) }
            let last = words.last ?? ""
            let endsAsCode = "{}\\([=".contains(last.last ?? " ") || (last.hasSuffix(";") && !Self.isPlain(last))
            if hasColumns || isTable || endsAsCode || !Self.signsOfCode.isDisjoint(with: words) { isText = false }
        }
        let isRunningText = isText && plain * 10 >= all * 6

        // The width of the text itself, for text that was wrapped at a width of
        // its own: three rows or more that all end where the next word would
        // not have fitted, and one that goes on in the middle of a sentence.
        let ends = rows.dropLast()
        let isWrappedAtItsOwnWidth = ends.count >= 3 && widest - text(rows.lowerBound, area)!.columns.lowerBound >= 40
            && ends.allSatisfy { !hadRoom($0, area, width: widest) }
            && rows.dropFirst().contains { character($0, text($0, area)!.columns.lowerBound).isLowercase }
        return (isRunningText, isWrappedAtItsOwnWidth ? widest : max(widest, area.columns.upperBound - Self.margin))
    }

    /// A word of a language and no name of a thing: letters, with the
    /// punctuation and quotes around them.
    private static func isPlain(_ word: String) -> Bool {
        let letters = word.drop { "([{\"'“‘„«*_`".contains($0) }.reversed().drop { ")]}\"'”’“»*_`.,:;!?…".contains($0) }
        return !letters.isEmpty && letters.allSatisfy { $0.isLetter || "-'’".contains($0) } && letters.contains(where: \.isLetter)
    }

    // MARK: - What a touch means

    /// The word at a place. On a blank, a bullet, a frame or punctuation the
    /// nearest word of the row; nil in a row without words.
    func word(at place: Place) -> Stretch? {
        guard let word = word(at: place, in: area(at: place)) else { return nil }
        // A touch on the line between two panes chose one of them only now.
        return Stretch(start: word.start, end: word.end, area: area(at: word.start))
    }

    func word(at place: Place, in area: Area) -> Stretch? {
        guard let text = text(place.row, area), !text.isRule else { return nil }
        var cells: [Place] = []
        for row in line(place.row, area) {
            guard let columns = self.text(row, area)?.columns else { continue }
            // Where the terminal wrapped, a word goes on in the next row. The
            // blanks at the end of a full row are in between then.
            let end = row < area.rows.upperBound - 1 && isWrappedInto(row + 1, area) ? area.columns.upperBound : columns.upperBound
            let start = isWrappedInto(row, area) ? area.columns.lowerBound : columns.lowerBound
            cells += (start..<end).filter { !cell(row, $0).isRightHalf }.map { Place(row: row, col: $0) }
        }
        let touched = cells.lastIndex { $0 <= place } ?? 0
        let isOnText = place.col < text.columns.upperBound && place.col >= text.textStart
        if isOnText, let word = word(touched, cells) { return stretch(cells, word, area) }

        func isWord(_ index: Int) -> Range<Int>? {
            guard cells[index].row != place.row || cells[index].col >= text.textStart else { return nil }
            return word(index, cells).flatMap { word in
                word.contains { isLetterOrDigit(cells[$0]) } ? word : nil
            }
        }
        for distance in 0..<max(cells.count, 1) {
            for index in [touched + distance, touched - distance] where cells.indices.contains(index) {
                if let word = isWord(index) { return stretch(cells, word, area) }
            }
        }
        return nil
    }

    private func stretch(_ cells: [Place], _ range: Range<Int>, _ area: Area) -> Stretch {
        let last = cells[range.upperBound - 1]
        return Stretch(start: cells[range.lowerBound], end: Place(row: last.row, col: after(last)), area: area)
    }

    /// The column after a character, which can be two cells wide.
    private func after(_ place: Place) -> Int {
        var col = place.col + 1
        while cell(place.row, col).isRightHalf { col += 1 }
        return col
    }

    private func isLetterOrDigit(_ place: Place) -> Bool {
        let character = character(place.row, place.col)
        return character.isLetter || character.isNumber
    }

    /// What paths, addresses, options and names in code are made of.
    private static let partsOfAWord = Set("._-/~:@%+=#?&$*\\^")

    /// A run of such characters without the punctuation that ends a sentence, or
    /// one symbol, such as an emoji. nil on blanks, frames, brackets, quotes and
    /// other punctuation.
    private func word(_ index: Int, _ cells: [Place]) -> Range<Int>? {
        func character(_ index: Int) -> Character { self.character(cells[index].row, cells[index].col) }
        func isPart(_ index: Int) -> Bool {
            guard cells.indices.contains(index) else { return false }
            if isLetterOrDigit(cells[index]) || Self.partsOfAWord.contains(character(index)) { return true }
            // don't
            return "'’".contains(character(index)) && index > 0 && index + 1 < cells.count
                && character(index - 1).isLetter && character(index + 1).isLetter
        }
        guard isPart(index) else {
            let symbol = character(index)
            let isSymbol = !cell(cells[index].row, cells[index].col).isBlank && !Self.isFrame(symbol)
                && !symbol.isPunctuation && !"<>|`".contains(symbol)
            return isSymbol ? index..<index + 1 : nil
        }
        var word = index..<index + 1
        while isPart(word.lowerBound - 1) { word = word.lowerBound - 1..<word.upperBound }
        while isPart(word.upperBound) { word = word.lowerBound..<word.upperBound + 1 }
        guard word.contains(where: { isLetterOrDigit(cells[$0]) }) else { return word }
        while ".:?".contains(character(word.upperBound - 1)) { word = word.lowerBound..<word.upperBound - 1 }
        return word
    }

    func sentence(around stretch: Stretch) -> Stretch { grown(stretch, by: sentence) }

    func paragraph(around stretch: Stretch) -> Stretch {
        grown(stretch) { place, area in paragraph(place.row, area).map { ($0.start, $0.end) } }
    }

    /// The whole rows, their bullets and prompts included.
    func line(around stretch: Stretch) -> Stretch {
        grown(stretch) { place, area in
            let rows = line(place.row, area)
            guard let first = text(rows.lowerBound, area), let last = text(rows.upperBound, area) else { return nil }
            return (Place(row: rows.lowerBound, col: first.columns.lowerBound),
                    Place(row: rows.upperBound, col: last.columns.upperBound))
        }
    }

    func everything(in area: Area) -> Stretch {
        Stretch(start: Place(row: area.rows.lowerBound, col: area.columns.lowerBound),
                end: Place(row: area.rows.upperBound - 1, col: area.columns.upperBound), area: area)
    }

    /// The stretch with its pane or box as that is now. Output moves the text and
    /// brings more of it, while a pane stays where it is.
    func renewed(_ stretch: Stretch) -> Stretch {
        var stretch = stretch
        // From its left edge, so that a box inside it is not taken for it.
        stretch.area = area(at: Place(row: stretch.start.row, col: stretch.area.columns.lowerBound))
        return stretch
    }

    private func grown(_ stretch: Stretch, by unit: (Place, Area) -> (Place, Place)?) -> Stretch {
        var grown = stretch
        if let (start, _) = unit(stretch.start, stretch.area) { grown.start = min(start, grown.start) }
        let last = Place(row: stretch.end.row, col: max(stretch.end.col - 1, stretch.area.columns.lowerBound))
        if let (_, end) = unit(last, stretch.area) { grown.end = max(end, grown.end) }
        return grown
    }

    // MARK: - Sentences

    private static let abbreviations: Set<String> = ["e.g", "i.e", "z.b", "d.h", "vs", "cf", "dr", "mr", "mrs", "prof", "approx", "ca"]
    private static let beforeASmallLetter: Set<String> = ["etc", "usw", "bzw", "a.m", "p.m"]
    private static let beforeANumber: Set<String> = ["no", "nr", "fig"]

    /// A sentence ends at . ! ? or … before a blank or the end of its paragraph,
    /// and where a line ends that had room for more: that end was meant.
    private func sentence(_ place: Place, _ area: Area) -> (Place, Place)? {
        guard let paragraph = paragraph(place.row, area) else { return nil }
        var flow: [(place: Place, character: Character)] = []
        for row in paragraph.rows {
            let columns = text(row, area)!.columns
            let start = row == paragraph.rows.lowerBound ? paragraph.start.col : columns.lowerBound
            for col in start..<max(start, columns.upperBound) where !cell(row, col).isRightHalf {
                flow.append((Place(row: row, col: col), cell(row, col).isBlank ? " " : character(row, col)))
            }
            if row < paragraph.rows.upperBound, !isWrappedInto(row + 1, area) {
                let end = Place(row: row, col: columns.upperBound)
                flow.append((end, hadRoom(row, area, width: paragraph.width) ? "\n" : " "))
            }
        }
        var start = 0
        while let first = flow[start...].firstIndex(where: { $0.character != " " && $0.character != "\n" }) {
            let end = endOfSentence(from: first, flow.map(\.character))
            let last = flow[end - 1].place
            let after = Place(row: last.row, col: after(last))
            if place < after { return (flow[first].place, after) }
            start = end
        }
        return nil
    }

    private func endOfSentence(from start: Int, _ text: [Character]) -> Int {
        for index in start..<text.count {
            let character = text[index]
            if character == "\n" { return index }
            if "。！？".contains(character) { return index + 1 }
            guard ".!?…".contains(character) else { continue }
            var end = index + 1
            while end < text.count, ".!?…)]}\"'”’»*_`".contains(text[end]) { end += 1 }
            guard end == text.count || " \n".contains(text[end]) else { continue }
            if character == ".", end < text.count, text[end] == " " {
                let word = String(text[start..<index].reversed().prefix { $0 != " " }.reversed().drop { "([\"'“‘*_`".contains($0) }).lowercased()
                let next = text[end...].first { $0 != " " } ?? " "
                if Self.abbreviations.contains(word) || (Self.beforeASmallLetter.contains(word) && next.isLowercase)
                    || (Self.beforeANumber.contains(word) && next.isNumber) { continue }
            }
            return end
        }
        return text.count
    }

    // MARK: - What is copied

    /// What a stretch marks on the screen, which is exactly what is copied of
    /// it: no blanks at the ends of rows, no indentation that all its rows have,
    /// no frame at the sides, no blank rows and lines across at its ends. Empty
    /// for a stretch without text.
    func pieces(of stretch: Stretch) -> [Piece] {
        let area = stretch.area
        var found: [(row: Int, text: RowText?)] = (stretch.start.row...stretch.end.row).map { ($0, text($0, area)) }
        func hasText(_ row: (row: Int, text: RowText?)) -> Bool {
            guard let text = row.text, !text.isRule else { return false }
            return !(row.row == stretch.start.row && stretch.start.col >= text.columns.upperBound)
                && !(row.row == stretch.end.row && stretch.end.col <= text.columns.lowerBound)
        }
        guard let first = found.firstIndex(where: hasText), let last = found.lastIndex(where: hasText) else { return [] }
        found = Array(found[first...last])

        func isInside(_ row: Int, _ text: RowText) -> Bool { row == stretch.start.row && stretch.start.col > text.columns.lowerBound }
        var indentation = Int.max
        var begins = true
        for (index, (row, text)) in found.enumerated() {
            // After the mark of a list item the text under it is the edge. A line
            // across begins at the frame, a column before the text.
            if begins, let text, !text.isRule {
                indentation = min(indentation, isInside(row, text) && stretch.start.col >= text.textStart
                    ? text.textStart : text.columns.lowerBound)
            }
            begins = index + 1 < found.count && ending(row, area) == .lineEnd
        }

        var pieces: [Piece] = []
        for (index, (row, text)) in found.enumerated() {
            let ending = index == found.count - 1 ? .nothing : ending(row, area)
            guard let text else {
                pieces.append(Piece(row: row, columns: area.columns.lowerBound..<area.columns.lowerBound, ending: ending))
                continue
            }
            var start = switch pieces.last?.ending {
            case .nothing: area.columns.lowerBound
            case .blank: text.columns.lowerBound
            // The side of a box that only some of the rows are in.
            case .lineEnd, nil:
                (indentation..<max(indentation, text.columns.lowerBound)).last { Self.isFrame(character(row, $0)) }
                    .map { $0 + 1 } ?? indentation
            }
            // The blanks at the end of a row that the terminal wrapped belong
            // to the line.
            var end = ending == .nothing && index < found.count - 1
                ? (area.columns.last { cell(row, $0).character != "\0" || cell(row, $0).isRightHalf }).map { $0 + 1 } ?? text.columns.upperBound
                : text.columns.upperBound
            if isInside(row, text) { start = stretch.start.col }
            if row == stretch.end.row { end = min(end, stretch.end.col) }
            if cell(row, start).isRightHalf { start -= 1 }
            while cell(row, end).isRightHalf { end += 1 }
            pieces.append(Piece(row: row, columns: start..<max(start, end), ending: ending))
        }
        return pieces
    }

    func characters(of piece: Piece) -> String {
        String(piece.columns.filter { !cell(piece.row, $0).isRightHalf }.map { col in
            character(piece.row, col) == "\0" ? " " : character(piece.row, col)
        })
    }
}
