import SwiftTerm
import UIKit

/// Selecting and copying text in a session's terminal with a finger, as in
/// other apps: a long press marks a word, both ends have a handle, and a menu
/// makes a sentence or a paragraph of it. The same with and without a program
/// that takes the mouse, on both screens. `TerminalText` has the rules for the
/// text; `ScrollBridge` has everything that scrolls.
///
/// The app has a marking of its own for this, because it goes by words,
/// paragraphs and panes, and shows exactly the cells that are copied.
@MainActor
final class TerminalSelection: NSObject, UIGestureRecognizerDelegate, @preconcurrency UIEditMenuInteractionDelegate {
    private struct Marked {
        var stretch: TerminalText.Stretch
        var pieces: [TerminalText.Piece]
        /// The text of each piece, the line it is in, and where that is drawn if
        /// not as it is stored.
        var texts: [String]
        var lines: [Line]
        var orders: [TerminalRowOrder?]

        /// What is copied. The marking shows exactly this.
        var text: String {
            zip(texts, pieces).map { $0 + $1.ending.rawValue }.joined()
        }
    }

    /// A line of the terminal as it was last seen. SwiftTerm moves it as a whole
    /// when it scrolls, and counts what is written to it.
    private struct Line: Equatable {
        let line: BufferLine
        let generation: UInt64

        init?(_ terminal: Terminal, row: Int) {
            guard let line = terminal.bufferLine(atRow: row) else { return nil }
            self.line = line
            generation = line.generation
        }

        static func == (one: Line, other: Line) -> Bool {
            one.line === other.line && one.generation == other.generation
        }
    }

    /// What a finger on the glass moves.
    private enum Held {
        /// The word it came down on stays marked, whichever way it goes.
        case word(TerminalText.Stretch)
        /// One end, while the other one stays. The finger is `distance` away
        /// from the end it took.
        case end(other: TerminalText.Place, distance: CGVector)
    }

    private unowned let view: TerminalEmulatorView
    private let marking = SelectionMarking()
    private var marked: Marked? {
        didSet { clearingTap.isEnabled = marked != nil }
    }
    private var held: Held? {
        didSet { heldPlace = nil }
    }
    /// Where the finger was last. It says more often where it is than it is
    /// somewhere else.
    private var heldPlace: TerminalText.Place?

    private let clearingTap = UITapGestureRecognizer()
    private let cursorTap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let tripleTap = UITapGestureRecognizer()
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    /// Where the menu was asked for: what Select takes the word from.
    private var menuPlace: TerminalText.Place?
    /// Shows the menu at a point of the view. A test takes its place: a menu
    /// needs a window.
    lazy var presentMenu: (CGPoint) -> Void = { [weak self] point in
        // The tab may have been left since the finger lifted.
        guard let self, view.window != nil else { return }
        menu.presentEditMenu(with: menuConfiguration(at: point))
    }

    init(view: TerminalEmulatorView) {
        self.view = view
        super.init()
        view.addSubview(marking)
        view.addInteraction(menu)

        // SwiftTerm's long press, with this in place of its menu. ScrollBridge
        // sets how long it takes, and lets go of the pan while a finger rests.
        // UIKit's own for the presses of a pointer is a subclass of it.
        for case let press as UILongPressGestureRecognizer in view.gestureRecognizers ?? []
        where type(of: press) == UILongPressGestureRecognizer.self {
            press.removeTarget(nil, action: nil)
            press.addTarget(self, action: #selector(pressed))
        }
        // From the first touch on: a handle comes before scrolling and before
        // the mouse.
        let handlePress = UILongPressGestureRecognizer(target: self, action: #selector(handleHeld))
        handlePress.minimumPressDuration = 0
        marking.addGestureRecognizer(handlePress)

        doubleTap.numberOfTapsRequired = 2
        tripleTap.numberOfTapsRequired = 3
        cursorTap.require(toFail: doubleTap)
        doubleTap.require(toFail: tripleTap)
        clearingTap.isEnabled = false
        for (tap, action) in [(clearingTap, #selector(tapped)), (cursorTap, #selector(tappedAtTheCursor)),
                              (doubleTap, #selector(doubleTapped)), (tripleTap, #selector(tripleTapped))] {
            tap.addTarget(self, action: action)
            tap.delegate = self
            view.addGestureRecognizer(tap)
        }
    }

    /// What is marked, as it is copied.
    var text: String? { marked?.text }

    // MARK: - Fingers

    @objc func pressed(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: view), state = press.state
        // For Command-C. Without such a keyboard this would bring the one on the
        // screen up.
        if state == .began, HardwareKeyboardMonitor.shared.isConnected, !view.isFirstResponder { _ = view.becomeFirstResponder() }
        whenDrawn { $0.press(state, at: point) }
    }

    private func press(_ state: UIGestureRecognizer.State, at point: CGPoint) {
        switch state {
        case .began:
            clear()
            let text = readText(), place = place(at: point, in: text)
            menuPlace = place
            guard let word = text.word(at: place), mark(word, in: text) else { return }
            held = .word(word)
            UIImpactFeedbackGenerator(style: .light, view: view).impactOccurred()
        case .changed:
            follow(point)
        case .ended:
            letGo()
            presentMenu(point)
        default:
            letGo()
        }
    }

    @objc func handleHeld(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: view), state = press.state
        let handle = marking.handle(at: press.location(in: marking))
        whenDrawn { $0.hold(handle, state, at: point) }
    }

    private func hold(_ handle: SelectionMarking.Handle?, _ state: UIGestureRecognizer.State, at point: CGPoint) {
        switch state {
        case .began:
            check()
            guard let marked, let handle else { return }
            menu.dismissMenu()
            let (end, other) = handle == .start
                ? (marked.stretch.start, marked.stretch.end) : (marked.stretch.end, marked.stretch.start)
            let cell = cellSize, col = handle == .start ? Self.start(of: marked) : Self.end(of: marked)
            held = .end(other: other, distance: CGVector(
                dx: CGFloat(col) * cell.width - point.x, dy: (CGFloat(end.row) + 0.5) * cell.height - point.y
            ))
        case .changed:
            follow(point)
        case .ended:
            letGo()
            if marked != nil { presentMenu(point) }
        default:
            letGo()
        }
    }

    /// A tap on the marked text brings its menu back, any other one takes the
    /// marking away. The program gets neither.
    @objc func tapped(_ tap: UITapGestureRecognizer) {
        check()
        let point = tap.location(in: view)
        if isMarked(place(at: point, in: readText())) { presentMenu(point) } else { clear() }
    }

    private func isMarked(_ place: TerminalText.Place) -> Bool {
        marked?.pieces.contains { $0.row == place.row && $0.columns.contains(place.col) } ?? false
    }

    @objc func doubleTapped(_ tap: UITapGestureRecognizer) {
        markAndShowMenu(at: tap.location(in: view)) { text, word in word }
    }

    @objc func tripleTapped(_ tap: UITapGestureRecognizer) {
        markAndShowMenu(at: tap.location(in: view)) { text, word in text.line(around: word) }
    }

    private func markAndShowMenu(at point: CGPoint, _ unit: (TerminalText, TerminalText.Stretch) -> TerminalText.Stretch) {
        let text = readText()
        guard let word = text.word(at: place(at: point, in: text)), mark(unit(text, word), in: text) else { return }
        presentMenu(point)
    }

    /// A tap beside the cursor of a shell, which is where one pastes.
    @objc func tappedAtTheCursor(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: view)
        menuPlace = place(at: point, in: readText())
        presentMenu(point)
    }

    // MARK: - While a program draws

    /// Between the start and the end of synchronized output (mode 2026) the
    /// terminal holds a half drawn screen, and the person sees the one before.
    private var isHalfDrawn: Bool { view.getTerminal().synchronizedOutputActive }

    /// What a finger did meanwhile. SwiftTerm waits for the end a second at most.
    private var postponed: [(TerminalSelection) -> Void] = []

    private func whenDrawn(_ action: @escaping (TerminalSelection) -> Void) {
        postponed.append(action)
        doWhatWasPostponed()
    }

    private func doWhatWasPostponed() {
        guard !isHalfDrawn else { return }
        let actions = postponed
        postponed = []
        for action in actions { action(self) }
    }

    /// SwiftTerm draws output, or scrolled.
    func screenChanged() {
        check()
        doWhatWasPostponed()
    }

    // MARK: - Drags over a program that takes the mouse

    // SwiftTerm reports a drag as the mouse. One with a pointer is that. One with
    // a finger is not: tmux answers it with copying whole rows, and their text
    // replaces what is on the clipboard. The recognizer begins all the same, and
    // nothing comes of it: a touch it refused would go on to other gestures, among
    // them the swipe that leaves the session.
    //
    // The border between two panes beside one another can still be taken with a
    // finger. The program has to hear of a press on the border itself, but by the
    // time UIKit takes a touch for a drag the finger is a cell or two further. So
    // this reports it.

    /// Where the touch came down, and whether it is a pointer's.
    private var dragStart = CGPoint.zero
    private var isPointer = false
    /// The border that the finger took, until it lifts.
    private var border: TerminalText.Place?

    /// SwiftTerm's recognizer, which it adds when a program takes the mouse.
    func watch(_ drag: UIPanGestureRecognizer) {
        drag.delegate = self
        drag.addTarget(self, action: #selector(dragged))
    }

    /// The view itself hears of a quick touch only after it became a drag.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gesture is UIPanGestureRecognizer, gesture.numberOfTouches == 0 {
            dragStart = touch.location(in: view)
            isPointer = touch.type == .indirectPointer
        }
        return true
    }

    private func dragBegins(_ drag: UIGestureRecognizer) {
        border = nil
        guard !isPointer else { return }
        if marked == nil, programTakes(drag) {
            let text = readText()
            border = text.border(near: place(at: dragStart, in: text))
        }
        view.allowMouseReporting = false
        reportTheMouseLater()
    }

    @objc func dragged(_ drag: UIPanGestureRecognizer) {
        // A program that hears only of presses moves no border.
        guard [.buttonEventTracking, .anyEvent].contains(view.getTerminal().mouseMode) else { return border = nil }
        guard let border else { return }
        // To the left and the right only: at another row tmux takes a line across
        // along that it finds there.
        var finger = place(at: drag.location(in: view), in: readText())
        finger.row = border.row
        switch drag.state {
        case .began:
            report(at: border)
            report(at: finger, isMotion: true)
        case .changed:
            report(at: finger, isMotion: true)
        case .ended, .cancelled:
            report(at: finger, isRelease: true)
            self.border = nil
        default: break
        }
    }

    private func report(at place: TerminalText.Place, isMotion: Bool = false, isRelease: Bool = false) {
        let terminal = view.getTerminal(), cell = cellSize
        let row = min(max(place.row - terminal.getTopVisibleRow(), 0), terminal.rows - 1)
        let button = terminal.encodeButton(button: 0, release: isRelease, shift: false, meta: false, control: false)
        // For a program that asked for points, the middle of the cell.
        let x = Int((CGFloat(place.col) + 0.5) * cell.width), y = Int((CGFloat(row) + 0.5) * cell.height)
        if isMotion {
            terminal.sendMotion(buttonFlags: button, x: place.col, y: row, pixelX: x, pixelY: y)
        } else {
            terminal.sendEvent(buttonFlags: button, x: place.col, y: row, pixelX: x, pixelY: y)
        }
    }

    // MARK: - Which gesture wins

    /// A program that takes the mouse gets the taps, as it always did. One with
    /// Shift held on a hardware keyboard is for the terminal, if the program
    /// leaves it that.
    private func programTakes(_ tap: UIGestureRecognizer) -> Bool {
        let terminal = view.getTerminal()
        guard [.vt200, .buttonEventTracking, .anyEvent].contains(terminal.mouseMode) else { return false }
        return !tap.modifierFlags.contains(.shift) || terminal.mouseShiftCapture
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if gesture is UIPanGestureRecognizer { dragBegins(gesture) }
        return switch gesture {
        case doubleTap, tripleTap: !programTakes(gesture)
        case cursorTap: marked == nil && view.isFirstResponder && !programTakes(gesture) && isBesideTheCursor(gesture)
        default: true
        }
    }

    private func isBesideTheCursor(_ tap: UIGestureRecognizer) -> Bool {
        let terminal = view.getTerminal(), place = place(at: tap.location(in: view), in: readText())
        let cursorRow = rowCount - terminal.rows + terminal.buffer.y
        guard abs(place.col - terminal.buffer.x) < 4, abs(place.row - cursorRow) < 2 else { return false }
        // The click of a pointer on a link opens it.
        let position = Position(col: place.col, row: place.row)
        return tap.buttonMask.isEmpty || terminal.link(at: .buffer(position), mode: .explicitAndImplicit) == nil
    }

    /// SwiftTerm's own taps come after these.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture is UITapGestureRecognizer && other is UITapGestureRecognizer && other.delegate !== self
    }

    /// Where a double tap means something here, the first of its taps waits.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        gesture === clearingTap && other === doubleTap && !programTakes(gesture)
    }

    // MARK: - Marking

    func readText() -> TerminalText {
        let terminal = view.getTerminal(), rowCount = rowCount
        return TerminalText(rowCount: rowCount, columnCount: terminal.cols,
                            screen: max(0, rowCount - terminal.rows)..<rowCount) { number in
            guard let line = terminal.bufferLine(atRow: number) else { return .init(cells: []) }
            var isAfterWide = false
            let cells = (0..<line.count).map { col in
                let data = line[col], character = terminal.getCharacter(for: data)
                defer { isAfterWide = data.width == 2 }
                return TerminalText.Cell(character: character, isRightHalf: isAfterWide && character == "\0")
            }
            return .init(cells: cells, continuesTheRowAbove: line.isWrapped)
        }
    }

    /// `false`, and nothing changes, if there is no text in the stretch.
    @discardableResult
    private func mark(_ stretch: TerminalText.Stretch, in text: TerminalText) -> Bool {
        let pieces = text.pieces(of: stretch)
        guard let first = pieces.first, let last = pieces.last else { return false }
        guard pieces != marked?.pieces else { return true }
        // From here on it begins and ends where its text does.
        let start = TerminalText.Place(row: first.row, col: first.columns.lowerBound)
        let end = TerminalText.Place(row: last.row, col: last.columns.upperBound)
        let terminal = view.getTerminal()
        marked = Marked(
            stretch: .init(start: start, end: end, area: stretch.area), pieces: pieces,
            texts: pieces.map(text.characters), lines: pieces.compactMap { Line(terminal, row: $0.row) },
            orders: orders(of: first.row...last.row, in: text)
        )
        // Also keeps a drag beside the marking from the program.
        view.allowMouseReporting = false
        park(at: start)
        layOut()
        return true
    }

    /// SwiftTerm's own selection stands at the start of ours, with no text in
    /// it, for as long as there is one. So Command-C is offered, and SwiftTerm
    /// says whether the line can have scrolled off, see `row(of:near:)`.
    private func park(at place: TerminalText.Place) {
        let position = Position(col: place.col, row: place.row)
        view.setSelectionRange(start: position, end: position)
    }

    func clear() {
        guard marked != nil else { return }
        menu.dismissMenu()
        takeTheMarkingAway()
    }

    private func takeTheMarkingAway() {
        marked = nil
        held = nil
        stopScrolling()
        layOut()
        view.clearSelection()
        reportTheMouseAgain()
    }

    /// Not while a finger drags: the program did not get the start of that, and
    /// tmux would take the rest for a drag from where the mouse was last, and
    /// copy all that is between. UIKit does not tell of its end, so this looks.
    private func reportTheMouseAgain() {
        guard marked == nil else { return }
        let isDragging = (view.gestureRecognizers ?? []).contains {
            $0 is UIPanGestureRecognizer && [.began, .changed].contains($0.state)
        }
        if isDragging { reportTheMouseLater() } else { view.allowMouseReporting = true }
    }

    private func reportTheMouseLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.reportTheMouseAgain() }
    }

    /// The marking goes with its lines, and it goes away once they show something
    /// else.
    private func check() {
        guard !isHalfDrawn, var marked else { return }
        let rowBefore = marked.stretch.start.row
        guard let row = row(of: marked.lines[0], near: rowBefore) else { return clear() }
        let moved = row - rowBefore
        if moved != 0 {
            marked.stretch.move(by: moved)
            for index in marked.pieces.indices { marked.pieces[index].row += moved }
            switch held {
            case .word(var word):
                word.move(by: moved)
                held = .word(word)
            case .end(var other, let distance):
                other.row += moved
                held = .end(other: other, distance: distance)
            case nil: break
            }
        }
        var isDrawnElsewhere = moved != 0
        lazy var text = readText()
        for (index, piece) in marked.pieces.enumerated() {
            guard let line = Line(view.getTerminal(), row: piece.row) else { return clear() }
            // Unchanged since the last look: most rows, most of the time.
            if line == marked.lines[index] { continue }
            guard text.characters(of: piece) == marked.texts[index] else { return clear() }
            marked.lines[index] = line
            // Other text in the row can turn it round.
            let order = orders(of: piece.row...piece.row, in: text)[0]
            if order != marked.orders[index] { isDrawnElsewhere = true }
            marked.orders[index] = order
        }
        self.marked = marked
        if !view.hasActiveSelection || view.selection.start.row != row { park(at: marked.stretch.start) }
        if isDrawnElsewhere { layOut() }
    }

    /// The row a line is in now, nil if it is gone. When SwiftTerm scrolls the
    /// whole screen it takes the line that goes out at the top for the new one at
    /// the bottom. It then dropped its own selection, which stood in that line,
    /// and wrote to the line; it can also drop it when another pane scrolls.
    private func row(of line: Line, near row: Int) -> Int? {
        guard view.hasActiveSelection || line.generation == line.line.generation else { return nil }
        let terminal = view.getTerminal()
        return (0..<max(row + 1, rowCount - row)).lazy.flatMap { [row - $0, row + $0] }
            .first { terminal.bufferLine(atRow: $0) === line.line }
    }

    /// The marking follows the finger that holds it.
    private func follow(_ point: CGPoint) {
        check()
        guard held != nil else { return }
        finger = point
        markUpToTheFinger()
        scrollWhileTheFingerIsOutside()
    }

    private func markUpToTheFinger() {
        guard let held, let marked else { return }
        let text = readText(), area = text.renewed(marked.stretch).area
        // Outside the view it holds the row at the edge, which can be seen.
        func inView(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x, y: min(max(point.y, view.bounds.minY), view.bounds.maxY - 1))
        }
        switch held {
        case .word(var word):
            word.area = area
            let place = area.nearest(to: place(at: inView(finger), in: text))
            guard place != heldPlace else { return }
            heldPlace = place
            let under = text.word(at: place, in: area) ?? .init(start: place, end: place, area: area)
            mark(word.joined(with: under), in: text)
        case .end(let other, let distance):
            let end = area.nearest(to: edge(at: inView(CGPoint(x: finger.x + distance.dx, y: finger.y + distance.dy)), in: text))
            guard end != other, end != heldPlace else { return }
            heldPlace = end
            mark(.init(start: min(end, other), end: max(end, other), area: area), in: text)
        }
    }

    private func letGo() {
        held = nil
        stopScrolling()
    }

    // MARK: - Scrolling under a finger that holds the marking

    private var finger = CGPoint.zero
    private var scrolling: Task<Void, Never>?

    /// Above or below the view the scrollback comes by, a row at a time, for as
    /// long as the finger stays there. The other screen has none.
    private func scrollWhileTheFingerIsOutside() {
        guard scrolling == nil else { return }
        scrolling = Task { [weak self] in
            while self?.scrollOneRow() == true {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            self?.scrolling = nil
        }
    }

    private func scrollOneRow() -> Bool {
        let rows = finger.y < view.bounds.minY ? -1 : finger.y > view.bounds.maxY ? 1 : 0
        guard rows != 0, view.canScroll else { return false }
        if isHalfDrawn { return true }
        let moved = view.scrollUnderAFinger(rows: rows)
        finger.y += moved
        markUpToTheFinger()
        return moved != 0
    }

    private func stopScrolling() {
        scrolling?.cancel()
        scrolling = nil
    }

    // MARK: - Places

    private var cellSize: CGSize {
        let grid = view.getOptimalFrameSize(), terminal = view.getTerminal()
        return CGSize(width: grid.width / CGFloat(max(terminal.cols, 1)), height: grid.height / CGFloat(max(terminal.rows, 1)))
    }

    private var rowCount: Int {
        let terminal = view.getTerminal()
        var rows = terminal.getTopVisibleRow() + terminal.rows
        while terminal.bufferLine(atRow: rows) != nil { rows += 1 }
        while rows > 1, terminal.bufferLine(atRow: rows - 1) == nil { rows -= 1 }
        return rows
    }

    private func row(at point: CGPoint) -> Int {
        min(max(Int(point.y / cellSize.height), 0), rowCount - 1)
    }

    /// The cell that is drawn at a point of the view, whose coordinates count
    /// from the oldest line.
    func place(at point: CGPoint, in text: TerminalText) -> TerminalText.Place {
        let row = row(at: point), col = min(max(Int(point.x / cellSize.width), 0), view.getTerminal().cols - 1)
        return .init(row: row, col: orders(of: row...row, in: text)[0]?.column(at: col) ?? col)
    }

    /// The nearest place between two cells.
    private func edge(at point: CGPoint, in text: TerminalText) -> TerminalText.Place {
        let row = row(at: point), x = point.x / cellSize.width
        return .init(row: row, col: orders(of: row...row, in: text)[0]?.edge(at: x)
            ?? min(max(Int(x.rounded()), 0), view.getTerminal().cols))
    }

    /// The order of each row, nil for one that is drawn as it is stored.
    private func orders(of rows: ClosedRange<Int>, in text: TerminalText) -> [TerminalRowOrder?] {
        let terminal = view.getTerminal()
        var orders: [TerminalRowOrder?] = [], next = rows.lowerBound
        while next <= rows.upperBound {
            let line = text.line(at: next)
            // SwiftTerm does not turn longer ones.
            let isShort = line.cells.count <= terminal.options.maximumBidiParagraphRows
            let state = isShort ? terminal.bufferLine(atRow: line.rows.lowerBound)?.bidiState : nil
            let ofLine = state.flatMap { TerminalRowOrder.ofLine(line.cells, columnCount: terminal.cols, state: $0) }
            for row in next...line.rows.upperBound { orders.append(ofLine?[row - line.rows.lowerBound]) }
            next = line.rows.upperBound + 1
        }
        return Array(orders.prefix(rows.count))
    }

    /// Where the marking begins and ends on the screen, in columns from the left.
    private static func start(of marked: Marked) -> Int {
        let col = marked.stretch.start.col
        return marked.orders[0]?.start(col) ?? col
    }

    private static func end(of marked: Marked) -> Int {
        let col = marked.stretch.end.col
        return marked.orders[marked.orders.count - 1]?.end(col - 1) ?? col
    }

    /// The view scrolled, or got another size.
    func layOut() {
        marking.frame = view.bounds
        guard let marked else { return marking.show([]) }
        let cell = cellSize, visible = view.bounds.insetBy(dx: 0, dy: -cell.height)
        func rect(_ row: Int, _ columns: Range<Int>) -> CGRect {
            CGRect(x: CGFloat(columns.lowerBound) * cell.width, y: CGFloat(row) * cell.height - view.bounds.minY,
                   width: CGFloat(columns.count) * cell.width, height: cell.height)
        }
        let rects = zip(marked.pieces, marked.orders).flatMap { piece, order in
            (order?.shown(piece.columns) ?? [piece.columns]).map { rect(piece.row, $0) }
        }
        let start = Self.start(of: marked), end = Self.end(of: marked)
        marking.show(rects.filter { $0.maxY > -cell.height && $0.minY < visible.height },
                     startsHere: rect(marked.stretch.start.row, start..<start), endsHere: rect(marked.stretch.end.row, end..<end))
    }

    // MARK: - The menu

    enum Item: String {
        case copy = "Copy", select = "Select", sentence = "Sentence", paragraph = "Paragraph", line = "Line"
        case selectAll = "Select All", paste = "Paste"
    }

    /// What can be done now, the likeliest first. Of the wider ones only those
    /// that would add something, and of two that would mark the same the wider.
    var items: [Item] {
        check()
        let text = readText()
        guard let marked else {
            let word = menuPlace.flatMap(text.word)
            return (word == nil ? [.paste] : [.paste, .select]) + [.selectAll]
        }
        let stretch = text.renewed(marked.stretch)
        var wider: [(item: Item, pieces: [TerminalText.Piece])] = []
        for item in [Item.sentence, .paragraph, .line, .selectAll] {
            guard let pieces = self.wider(item, text, stretch).map(text.pieces), pieces != marked.pieces else { continue }
            wider.removeAll { $0.pieces == pieces }
            wider.append((item, pieces))
        }
        return [.copy] + wider.map(\.item) + [.paste]
    }

    private func wider(_ item: Item, _ text: TerminalText, _ stretch: TerminalText.Stretch) -> TerminalText.Stretch? {
        switch item {
        case .sentence: text.sentence(around: stretch)
        case .paragraph: text.paragraph(around: stretch)
        case .line: text.line(around: stretch)
        case .selectAll: text.everything(in: stretch.area)
        case .copy, .select, .paste: nil
        }
    }

    func perform(_ item: Item) {
        // What was marked when the menu came up is copied, whatever came since.
        if item != .copy { check() }
        switch item {
        case .copy:
            copyText()
        case .paste:
            view.paste(nil)
        case .selectAll:
            selectAll(at: menuPlace)
            showMenuAgain()
        case .select, .sentence, .paragraph, .line:
            let text = readText()
            let stretch = marked.map { wider(item, text, text.renewed($0.stretch)) } ?? menuPlace.flatMap(text.word)
            guard let stretch, mark(stretch, in: text) else { return }
            showMenuAgain()
        }
    }

    func copyText() {
        guard let marked else { return }
        UIPasteboard.general.string = marked.text
        clear()
    }

    /// All of the pane or the box that something is marked in, or else that has
    /// the place in it. Without either all of the terminal, with its scrollback.
    func selectAll(at place: TerminalText.Place? = nil) {
        let text = readText()
        let area = marked.map { text.renewed($0.stretch).area } ?? place.map(text.area)
            ?? .init(rows: 0..<rowCount, columns: 0..<view.getTerminal().cols)
        mark(text.everything(in: area), in: text)
    }

    /// The menu whose item was just chosen has to go first.
    private func showMenuAgain() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let rect = markedRect else { return }
            presentMenu(CGPoint(x: rect.midX, y: rect.midY))
        }
    }

    /// The part of the marking that is in view.
    private var markedRect: CGRect? {
        guard marked != nil, let rect = marking.rect else { return nil }
        return rect.offsetBy(dx: view.bounds.minX, dy: view.bounds.minY)
    }

    private static let ownMenu = "marked"

    func menuConfiguration(at point: CGPoint) -> UIEditMenuConfiguration {
        UIEditMenuConfiguration(identifier: Self.ownMenu, sourcePoint: point)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        // The system asks for one itself, at the right click of a pointer.
        if configuration.identifier as? String != Self.ownMenu {
            check()
            let place = place(at: configuration.sourcePoint, in: readText())
            menuPlace = place
            if marked != nil, !isMarked(place) { takeTheMarkingAway() }
        }
        return UIMenu(children: items.map { item in
            // iOS lets its own Paste read the clipboard without asking.
            if item == .paste, let paste = Self.paste(in: suggestedActions) { return paste }
            return UIAction(title: item.rawValue) { [weak self] _ in self?.perform(item) }
        })
    }

    private static func paste(in elements: [UIMenuElement]) -> UIMenuElement? {
        for element in elements {
            if let command = element as? UICommand, command.action == #selector(UIResponderStandardEditActions.paste) { return command }
            if let menu = element as? UIMenu, let paste = paste(in: menu.children) { return paste }
        }
        return nil
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        markedRect ?? .null
    }

    /// The menu's items for VoiceOver, for as long as something is marked: a
    /// menu that was dismissed cannot be found again there.
    var accessibilityActions: [UIAccessibilityCustomAction]? {
        guard marked != nil else { return nil }
        return items.map { item in
            UIAccessibilityCustomAction(name: item.rawValue) { [weak self] _ in
                self?.perform(item)
                return true
            }
        }
    }
}

private extension TerminalText.Stretch {
    /// Its pane stays, see `renewed`.
    mutating func move(by rows: Int) {
        start.row += rows
        end.row += rows
    }
}

/// The marking over the terminal's text, and the handles at its ends. As large
/// as what is in view of the terminal, but it takes only touches on a handle.
final class SelectionMarking: UIView {
    enum Handle { case start, end }

    private let ground = CAShapeLayer()
    private let handles = CAShapeLayer()
    private var ends: [(handle: Handle, rect: CGRect)] = []
    /// What is marked and in view, and what is around all of it.
    private(set) var rows: [CGRect] = []
    private(set) var rect: CGRect?

    init() {
        super.init(frame: .zero)
        isOpaque = false
        isAccessibilityElement = false
        layer.addSublayer(ground)
        layer.addSublayer(handles)
        // Over the cursor, which SwiftTerm adds and removes as it comes and goes.
        layer.zPosition = 1
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// A rectangle for each row, in this view's coordinates, and the first and
    /// the last one of the whole marking, in view or not.
    func show(_ rows: [CGRect], startsHere first: CGRect = .null, endsHere last: CGRect = .null) {
        isHidden = rows.isEmpty
        self.rows = rows
        rect = rows.isEmpty ? nil : rows.reduce(CGRect.null) { $1.isEmpty ? $0 : $0.union($1) }.intersection(bounds)
        ends = [(.start, first), (.end, last)].filter { !$0.1.isNull && $0.1.midY > 0 && $0.1.midY < bounds.height }

        let area = CGMutablePath()
        for row in rows where !row.isEmpty { area.addRect(row) }
        let bars = CGMutablePath()
        for (handle, row) in ends {
            let x = handle == .start ? row.minX : row.maxX, radius = Self.knob / 2
            bars.addRect(CGRect(x: x - 1, y: row.minY, width: 2, height: row.height))
            // Inside the view also at the first and the last row.
            let y = handle == .start ? max(row.minY - radius, radius) : min(row.maxY + radius, bounds.height - radius)
            bars.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: Self.knob, height: Self.knob))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ground.contentsScale = traitCollection.displayScale
        handles.contentsScale = traitCollection.displayScale
        ground.path = area
        handles.path = bars
        ground.fillColor = tintColor.withAlphaComponent(0.4).cgColor
        handles.fillColor = tintColor.cgColor
        CATransaction.commit()
    }

    private static let knob: CGFloat = 11

    /// What a finger has to hit to take a handle, its knob in the middle. It
    /// stays inside the view, where touches arrive.
    private func target(_ handle: Handle, _ row: CGRect) -> CGRect {
        let side: CGFloat = 48
        let center = handle == .start ? CGPoint(x: row.minX, y: row.minY) : CGPoint(x: row.maxX, y: row.maxY)
        return CGRect(x: min(max(center.x - side / 2, 0), bounds.width - side),
                      y: min(max(center.y - side / 2, 0), bounds.height - side), width: side, height: side)
    }

    /// The handle for a touch; of two that are close together the nearer one.
    func handle(at point: CGPoint) -> Handle? {
        ends.filter { target($0.handle, $0.rect).contains(point) }.min { one, other in
            distance(point, one.handle, one.rect) < distance(point, other.handle, other.rect)
        }?.handle
    }

    private func distance(_ point: CGPoint, _ handle: Handle, _ row: CGRect) -> CGFloat {
        let knob = handle == .start ? CGPoint(x: row.minX, y: row.minY) : CGPoint(x: row.maxX, y: row.maxY)
        return hypot(point.x - knob.x, point.y - knob.y)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        handle(at: point) != nil
    }
}
