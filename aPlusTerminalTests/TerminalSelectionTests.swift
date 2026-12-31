import GameController
import SwiftTerm
import UIKit
import XCTest
@testable import aPlusTerminal

/// Selecting text with a finger: the gestures' own handlers, called with
/// scripted recognizers, on a real terminal view with a real ScrollBridge. What
/// is a word or a paragraph is in `TerminalTextTests`. All text is invented.
@MainActor
final class TerminalSelectionTests: XCTestCase {
    private final class Press: UILongPressGestureRecognizer {
        var at = CGPoint.zero, now = State.began
        override var state: State { get { now } set {} }
        override func location(in view: UIView?) -> CGPoint {
            // The marking is a view over what is in view of the terminal.
            guard let view, !(view is UIScrollView), let terminal = view.superview else { return at }
            return CGPoint(x: at.x - terminal.bounds.minX, y: at.y - terminal.bounds.minY)
        }
    }

    private final class Tap: UITapGestureRecognizer {
        var at = CGPoint.zero
        override func location(in view: UIView?) -> CGPoint { at }
    }

    private final class Pan: UIPanGestureRecognizer {
        override func velocity(in view: UIView?) -> CGPoint { CGPoint(x: 5, y: 300) }
    }

    private final class Touch: UITouch {
        let at: CGPoint, kind: TouchType
        init(_ at: CGPoint, _ kind: TouchType) { (self.at, self.kind) = (at, kind) }
        override var type: TouchType { kind }
        override func location(in view: UIView?) -> CGPoint { at }
    }

    /// Something that goes sideways, which SwiftTerm reports as the mouse.
    private final class Drag: UIPanGestureRecognizer {
        var at = CGPoint.zero, now = State.possible
        override var state: State { get { now } set {} }
        override func location(in view: UIView?) -> CGPoint { at }
    }

    @MainActor
    private final class Rig: NSObject, TerminalViewDelegate {
        let view = TerminalEmulatorView(frame: .zero)
        let bridge: ScrollBridge
        let selection: TerminalSelection
        /// What went to the program, the scroll bytes apart.
        var written: [String] = [], scrolled: [String] = []
        var menus = 0
        private let press = Press()
        let cell: CGSize

        init(columns: Int = 80, rows: Int = 24) {
            var scroll: (Data) -> Void = { _ in }
            bridge = ScrollBridge(sendData: { scroll($0) }, wheelBridgeEnabled: { true })
            selection = view.textSelection!
            let grid = view.getOptimalFrameSize(), terminal = view.getTerminal()
            cell = CGSize(width: grid.width / CGFloat(terminal.cols), height: grid.height / CGFloat(terminal.rows))
            super.init()
            scroll = { [unowned self] in scrolled.append(String(decoding: $0, as: UTF8.self)) }
            view.terminalDelegate = self
            view.frame = CGRect(x: 0, y: 0, width: cell.width * CGFloat(columns) + 1, height: cell.height * CGFloat(rows) + 1)
            view.layoutIfNeeded()
            bridge.attach(to: view)
            selection.presentMenu = { [weak self] _ in self?.menus += 1 }
            XCTAssertEqual([terminal.cols, terminal.rows], [columns, rows])
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) { written.append(String(decoding: data, as: UTF8.self)) }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

        /// The middle of a cell; rows count from the oldest line.
        func at(_ col: Int, _ row: Int) -> CGPoint {
            CGPoint(x: (CGFloat(col) + 0.5) * cell.width, y: (CGFloat(row) + 0.5) * cell.height)
        }

        /// Where some text stands.
        func find(_ words: String, _ offset: Int = 0) -> CGPoint {
            let terminal = view.getTerminal()
            var row = 0
            while let line = terminal.bufferLine(atRow: row) {
                let text = line.translateToString(characterProvider: { terminal.getCharacter(for: $0) })
                if let range = text.range(of: words) {
                    return at(text.distance(from: text.startIndex, to: range.lowerBound) + offset, row)
                }
                row += 1
            }
            XCTFail("\(words) is not in the terminal")
            return .zero
        }

        /// A finger that rests, moves over some places, and lifts.
        func press(_ points: CGPoint..., lift: Bool = true) {
            (press.at, press.now) = (points[0], .began)
            selection.pressed(press)
            move(points.dropFirst(), lift: lift, selection.pressed)
        }

        func lift() { move([], lift: true, selection.pressed) }

        func move(to point: CGPoint) { move([point], lift: true, selection.pressed) }

        /// Moves and stays down.
        func move(_ points: [CGPoint]) { move(points[...], lift: false, selection.pressed) }

        private func move(_ points: ArraySlice<CGPoint>, lift: Bool, _ handler: (Press) -> Void) {
            for point in points {
                (press.at, press.now) = (point, .changed)
                handler(press)
            }
            guard lift else { return }
            press.now = .ended
            handler(press)
        }

        /// Takes the handle that is under the first point.
        func drag(_ points: CGPoint...) {
            (press.at, press.now) = (points[0], .began)
            selection.handleHeld(press)
            move(points.dropFirst(), lift: true, selection.handleHeld)
        }

        func tap(_ point: CGPoint) {
            let tap = Tap()
            tap.at = point
            selection.tapped(tap)
        }

        /// Stands in for the recognizer that SwiftTerm adds.
        private lazy var drag: Drag = {
            let drag = Drag()
            view.addGestureRecognizer(drag)
            selection.watch(drag)
            return drag
        }()

        /// What UIKit does with a touch before it is a drag.
        func touch(_ point: CGPoint, _ kind: UITouch.TouchType) {
            XCTAssertTrue(selection.gestureRecognizer(drag, shouldReceive: Touch(point, kind)))
        }

        /// The handlers of a drag, SwiftTerm's own, which tells the program, and
        /// ours after it.
        func dragTheMouse(_ state: UIGestureRecognizer.State, _ point: CGPoint, _ kind: UITouch.TouchType = .indirectPointer) {
            if state == .began {
                touch(point, kind)
                XCTAssertTrue(selection.gestureRecognizerShouldBegin(drag), "the touch would go on to another gesture")
            }
            (drag.at, drag.now) = (point, state)
            view.perform(NSSelectorFromString("panMouseHandler:"), with: drag)
            selection.dragged(drag)
            if state == .ended { drag.now = .possible }
        }

        /// A finger that goes over some places and lifts at the last. UIKit takes
        /// it for a drag only some points after the first.
        func swipe(_ points: CGPoint...) {
            let first = points[0], next = points[1]
            let way = CGVector(dx: next.x - first.x, dy: next.y - first.y), length = hypot(way.dx, way.dy)
            touch(first, .direct)
            XCTAssertTrue(selection.gestureRecognizerShouldBegin(drag), "the touch would go on to another gesture")
            let begun = CGPoint(x: first.x + way.dx * 13 / length, y: first.y + way.dy * 13 / length)
            for (state, point) in [(.began, begun)] + points.dropFirst().map({ (.changed, $0) }) + [(.ended, points.last!)] as [(UIGestureRecognizer.State, CGPoint)] {
                (drag.at, drag.now) = (point, state)
                view.perform(NSSelectorFromString("panMouseHandler:"), with: drag)
                selection.dragged(drag)
            }
            drag.now = .possible
        }

        func waitForTheMouse() {
            let end = Date(timeIntervalSinceNow: 10)
            while !view.allowMouseReporting, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            XCTAssertTrue(view.allowMouseReporting)
        }

        /// Output, up to when it is drawn.
        func output(_ text: String) {
            view.feed(text: text)
            view.setNeedsDisplay(view.bounds)
            view.layoutIfNeeded()
        }

        var marking: SelectionMarking { view.subviews.compactMap { $0 as? SelectionMarking }[0] }
        /// Whether UIKit gives a touch at a point of the view to a handle.
        func isOnAHandle(_ point: CGPoint) -> Bool { view.hitTest(point, with: nil) === marking }
    }

    /// Lines that end where they do on the screen of a full-screen program.
    private static func screen(_ text: String) -> String {
        "\u{1B}[2J\u{1B}[H" + text.replacingOccurrences(of: "\n", with: "\r\n")
    }

    private static let mouse = "\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h", other = "\u{1B}[?1049h"

    private static let harbor = """
    ⏺ The list flickers because every lamp asks for its own picture (the loader
      has no shared queue, so forty requests start at once and the oldest one
      wins. The fix is small: keep one queue in LampLoader.swift.

      Rows that leave the screen give their place back.

    ❯
      ? for shortcuts
    """
    private static let paragraph = "The list flickers because every lamp asks for its own picture (the loader has no shared queue, "
        + "so forty requests start at once and the oldest one wins. The fix is small: keep one queue in LampLoader.swift."

    /// tmux with the mouse on, a program without the mouse on the other screen,
    /// and a shell.
    private func everywhere(_ body: (Rig, String) -> Void) {
        for (modes, name) in [(Self.other + Self.mouse, "tmux"), (Self.other, "other screen"), ("", "shell")] {
            let rig = Rig()
            rig.output(modes + Self.screen(Self.harbor))
            rig.written = []
            body(rig, name)
        }
    }

    // MARK: - A long press

    func testALongPressMarksTheWordUnderTheFinger() {
        everywhere { rig, name in
            rig.press(rig.find("queue, so", 2), lift: false)
            XCTAssertEqual(rig.selection.text, "queue", name)
            XCTAssertEqual(rig.menus, 0, "\(name): the menu waits for the finger")
            rig.lift()
            XCTAssertEqual(rig.selection.text, "queue", name)
            XCTAssertEqual(rig.menus, 1, name)
            rig.press(rig.find("(the loader"))
            XCTAssertEqual(rig.selection.text, "the", "\(name): a bracket is no word, and not the page behind it")
            XCTAssertEqual(rig.written + rig.scrolled, [], name)
        }
    }

    /// SwiftTerm's recognizer, which ScrollBridge already knows, now ends here.
    func testTheLongPressOfTheViewIsThisOne() throws {
        let rig = Rig()
        let presses = (rig.view.gestureRecognizers ?? []).compactMap { $0 as? UILongPressGestureRecognizer }
            // The clicks of a pointer are UIKit's own.
            .filter { type(of: $0) == UILongPressGestureRecognizer.self }
        XCTAssertEqual(presses.map(\.minimumPressDuration), [0.4, 0.3], "ours, and the one that holds the scroll pan back")
        XCTAssertTrue(presses[0].description.contains("pressed"), "it does not come here")
        for case let other as UILongPressGestureRecognizer in rig.view.gestureRecognizers ?? [] where !presses.contains(other) {
            XCTAssertFalse(other.description.contains("pressed"), "a click would mark a word")
        }
    }

    /// The terminal of a session that ended goes, with all this.
    func testTheViewIsNotKept() {
        weak var view: TerminalEmulatorView?
        weak var selection: TerminalSelection?
        autoreleasepool {
            let rig = Rig()
            rig.output("make lamps\r\n")
            rig.press(rig.find("lamps"))
            rig.view.updateUiClosed()
            (view, selection) = (rig.view, rig.selection)
        }
        // SwiftTerm holds it until what it has to draw is drawn.
        let end = Date(timeIntervalSinceNow: 10)
        while view != nil, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(view)
        XCTAssertNil(selection)
    }

    func testAnEmptyRowHasOnlyTheMenu() {
        everywhere { rig, name in
            rig.press(rig.at(20, 3))
            XCTAssertNil(rig.selection.text, name)
            XCTAssertEqual(rig.menus, 1, name)
            XCTAssertEqual(rig.selection.items, [.paste, .selectAll], name)
        }
    }

    func testTheFingerThatStaysDownGoesOnByWordsBothWays() {
        everywhere { rig, name in
            let start = rig.find("queue, so", 2)
            rig.press(start, rig.find("forty", 1), lift: false)
            XCTAssertEqual(rig.selection.text, "queue, so forty", name)
            rig.press(start, rig.find("forty"), rig.find("shared", 5), lift: false)
            XCTAssertEqual(rig.selection.text, "shared queue", "\(name): the first word stays")
            rig.press(start, rig.find("oldest"), rig.find("small", 1), lift: false)
            XCTAssertEqual(rig.selection.text, "queue, so forty requests start at once and the oldest one wins. The fix is small", name)
            rig.press(start, rig.find("asks", 2), lift: false)
            XCTAssertEqual(rig.selection.text, "asks for its own picture (the loader has no shared queue", name)
            // Over an empty row, up to the end of the text before it.
            rig.press(rig.find("LampLoader"), rig.at(60, 3))
            XCTAssertEqual(rig.selection.text, "LampLoader.swift.", name)
            XCTAssertEqual(rig.written + rig.scrolled, [], name)
        }
    }

    // MARK: - Handles

    func testAnEndGoesWhereItsHandleIsDragged() {
        everywhere { rig, name in
            rig.press(rig.find("forty", 1))
            let start = rig.find("forty"), end = rig.find("forty", 5)
            // The knobs: over the start and under the end.
            let first = CGPoint(x: start.x - rig.cell.width / 2, y: start.y - rig.cell.height / 2)
            let last = CGPoint(x: end.x - rig.cell.width / 2, y: end.y + rig.cell.height / 2)
            rig.drag(last, CGPoint(x: last.x + 3 * rig.cell.width, y: last.y))
            XCTAssertEqual(rig.selection.text, "forty re", name)
            rig.drag(first, CGPoint(x: first.x - 3 * rig.cell.width, y: first.y))
            XCTAssertEqual(rig.selection.text, "so forty re", name)
            // Straight down and up, which used to scroll tmux.
            rig.drag(CGPoint(x: last.x + 3 * rig.cell.width, y: last.y), CGPoint(x: last.x, y: last.y + rig.cell.height))
            XCTAssertEqual(rig.selection.text, "so forty requests start at once and the oldest one wins. The fix is small: keep ", name)
            rig.press(rig.find("forty", 1))
            rig.drag(last, CGPoint(x: first.x - 3 * rig.cell.width, y: last.y))
            XCTAssertEqual(rig.selection.text, "so ", "\(name): past the other end")
            XCTAssertEqual(rig.written + rig.scrolled, [], name)
        }
    }

    /// A finger covers 44 points and hits a handle also beside its knob; it
    /// hits nothing else of the marking.
    func testAHandleIsLargeEnoughForAFinger() {
        everywhere { rig, name in
            XCTAssertFalse(rig.isOnAHandle(rig.find("forty")), name)
            rig.press(rig.find("The fix"), rig.find("LampLoader"))
            let corner = rig.find("LampLoader.swift")
            let end = CGPoint(x: corner.x + 15.5 * rig.cell.width, y: corner.y + rig.cell.height / 2)
            for (dx, dy) in [(0, 0), (21, 0), (-21, 0), (0, 21), (0, -21)] as [(CGFloat, CGFloat)] {
                XCTAssertTrue(rig.isOnAHandle(CGPoint(x: end.x + dx, y: end.y + dy)), "\(name) \(dx) \(dy)")
            }
            XCTAssertFalse(rig.isOnAHandle(rig.find("keep")), "\(name): the marked text itself")
            XCTAssertFalse(rig.isOnAHandle(rig.find("Rows", 20)), name)
            rig.selection.clear()
            XCTAssertFalse(rig.isOnAHandle(end), name)
        }
    }

    /// In the corner of the screen half of the 44 points would be outside.
    func testAHandleInACornerIsAsLarge() {
        let rig = Rig()
        rig.output(Self.screen("lamps"))
        rig.press(rig.at(1, 0))
        XCTAssertTrue(rig.isOnAHandle(CGPoint(x: 1, y: 1)))
        XCTAssertTrue(rig.isOnAHandle(CGPoint(x: 1, y: 43)))
        // Of two that are close together the nearer one.
        rig.drag(CGPoint(x: 5 * rig.cell.width, y: rig.cell.height), CGPoint(x: 4 * rig.cell.width, y: rig.cell.height))
        XCTAssertEqual(rig.selection.text, "lamp")
        rig.drag(CGPoint(x: 0, y: 0), CGPoint(x: rig.cell.width, y: 0))
        XCTAssertEqual(rig.selection.text, "amp")
    }

    /// The gesture of the handles begins with the touch, so it comes before the
    /// scroll pan and SwiftTerm's mouse, and ScrollBridge is asked for nothing.
    func testAHandleTakesTheTouchAtOnce() throws {
        let rig = Rig()
        let press = try XCTUnwrap(rig.marking.gestureRecognizers?.first as? UILongPressGestureRecognizer)
        XCTAssertEqual(press.minimumPressDuration, 0)
        XCTAssertTrue(press.cancelsTouchesInView)
        XCTAssertFalse(rig.bridge.gestureRecognizer(Pan(), shouldRecognizeSimultaneouslyWith: press))
    }

    // MARK: - Everything that is not a handle

    func testASwipeScrollsWithAndWithoutAMarking() {
        let rig = Rig()
        rig.output(Self.other + Self.mouse + Self.screen(Self.harbor))
        func swipe() -> [String] {
            rig.scrolled = []
            XCTAssertTrue(rig.bridge.gestureRecognizerShouldBegin(Pan()))
            rig.bridge.beginSwipe()
            rig.bridge.injectSwipe(ticks: 3, up: true, at: rig.at(10, 5))
            return rig.scrolled
        }
        let before = swipe()
        XCTAssertEqual(before, [String(repeating: "\u{1B}[<64;11;6M", count: 3)])
        rig.press(rig.find("forty"))
        XCTAssertEqual(swipe(), before)
        XCTAssertEqual(rig.selection.text, "forty")
        // The program answers with other rows.
        rig.output(Self.screen("older rows\n" + Self.harbor))
        XCTAssertNil(rig.selection.text)
    }

    func testATapElsewhereTakesTheMarkingAwayAndGoesNowhere() {
        everywhere { rig, name in
            rig.press(rig.find("forty"))
            rig.tap(rig.find("forty", 2))
            XCTAssertEqual(rig.selection.text, "forty", "\(name): a tap on it brings the menu")
            XCTAssertEqual(rig.menus, 2, name)
            rig.tap(rig.find("shortcuts"))
            XCTAssertNil(rig.selection.text, name)
            XCTAssertFalse(rig.view.hasActiveSelection, name)
            XCTAssertEqual(rig.menus, 2, name)
            XCTAssertEqual(rig.written + rig.scrolled, [], name)
        }
    }

    /// SwiftTerm sends a tap or a drag to a program that takes the mouse. Not
    /// while something is marked, and again afterwards.
    func testTheProgramGetsTheMouseAgainAfterwards() {
        let rig = Rig()
        rig.output(Self.other + Self.mouse + Self.screen(Self.harbor))
        XCTAssertTrue(rig.view.allowMouseReporting)
        rig.press(rig.find("forty"))
        XCTAssertFalse(rig.view.allowMouseReporting)
        // Nor may SwiftTerm's own drag of a selection come to life, which would
        // move the place that is kept there.
        rig.selection.perform(.selectAll)
        XCTAssertFalse((rig.view.gestureRecognizers ?? []).contains { $0.description.contains("panSelection") })
        rig.selection.clear()
        XCTAssertTrue(rig.view.allowMouseReporting)
        rig.press(rig.find("forty"))
        rig.output("\u{1B}[2J")
        XCTAssertNil(rig.selection.text)
        XCTAssertTrue(rig.view.allowMouseReporting)
    }

    // MARK: - Taps where no program takes the mouse

    func testDoubleAndTripleTapAreWordAndLine() {
        let rig = Rig()
        rig.output("make lamps (all of them\r\nmake ropes)\r\n")
        let tap = Tap()
        tap.at = rig.find("(all")
        rig.selection.doubleTapped(tap)
        XCTAssertEqual(rig.selection.text, "all")
        rig.selection.tripleTapped(tap)
        XCTAssertEqual(rig.selection.text, "make lamps (all of them")
        XCTAssertEqual(rig.menus, 2)
    }

    /// The taps this object put on the view, the one that clears first.
    private func taps(_ rig: Rig) -> [UITapGestureRecognizer] {
        (rig.view.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }.filter { $0.delegate === rig.selection }
    }

    func testAProgramThatTakesTheMouseGetsItsTaps() {
        for (modes, isOurs) in [("", true), (Self.mouse, false), ("\u{1B}[?1000h", false), ("\u{1B}[?1003h", false)] {
            let rig = Rig()
            rig.output(modes + "make lamps")
            let taps = taps(rig)
            XCTAssertEqual(taps.map(\.numberOfTapsRequired), [1, 1, 2, 3])
            XCTAssertEqual(rig.selection.gestureRecognizerShouldBegin(taps[2]), isOurs, modes.debugDescription)
            XCTAssertEqual(rig.selection.gestureRecognizerShouldBegin(taps[3]), isOurs, modes.debugDescription)
            XCTAssertFalse(rig.selection.gestureRecognizerShouldBegin(taps[1]), "the terminal has no focus")
            // The one that clears is there only while something is marked.
            XCTAssertFalse(taps[0].isEnabled)
            rig.press(rig.find("lamps"))
            XCTAssertTrue(taps[0].isEnabled)
            rig.selection.clear()
            XCTAssertFalse(taps[0].isEnabled)
        }
    }

    func testTheTapsOfSwiftTermWaitForThese() throws {
        let rig = Rig()
        let ours = taps(rig)
        let theirs = (rig.view.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }.filter { $0.delegate == nil }
        XCTAssertEqual(theirs.map(\.numberOfTapsRequired).sorted(), [1, 2, 3])
        for tap in ours {
            for other in theirs { XCTAssertTrue(rig.selection.gestureRecognizer(tap, shouldBeRequiredToFailBy: other)) }
            for other in ours { XCTAssertFalse(rig.selection.gestureRecognizer(tap, shouldBeRequiredToFailBy: other)) }
        }
        XCTAssertTrue(rig.selection.gestureRecognizer(ours[0], shouldRequireFailureOf: ours[2]))
        rig.output(Self.mouse)
        XCTAssertFalse(rig.selection.gestureRecognizer(ours[0], shouldRequireFailureOf: ours[2]))
    }

    // MARK: - The menu

    func testTheMenuMakesMoreOfAWord() {
        everywhere { rig, name in
            rig.press(rig.find("forty"))
            XCTAssertEqual(rig.selection.items, [.copy, .sentence, .paragraph, .line, .selectAll, .paste], name)
            rig.selection.perform(.sentence)
            XCTAssertEqual(rig.selection.text, String(Self.paragraph.prefix { $0 != "." }) + ".", name)
            XCTAssertEqual(rig.selection.items, [.copy, .paragraph, .line, .selectAll, .paste], name)
            rig.selection.perform(.paragraph)
            XCTAssertEqual(rig.selection.text, Self.paragraph, name)
            rig.press(rig.find("shared"))
            rig.selection.perform(.line)
            XCTAssertEqual(rig.selection.text, "has no shared queue, so forty requests start at once and the oldest one", name)
            rig.selection.perform(.selectAll)
            XCTAssertEqual(rig.selection.text, """
            ⏺ \(Self.paragraph)

              Rows that leave the screen give their place back.

            ❯
              ? for shortcuts
            """, name)
            XCTAssertEqual(rig.selection.items, [.copy, .paste], name)

            let shown = expectation(description: "the menu comes back")
            DispatchQueue.main.async { shown.fulfill() }
            wait(for: [shown], timeout: 5)
            XCTAssertEqual(rig.menus, 2 + 4, "\(name): two presses and four choices")
        }
    }

    func testTheMenuOfTheSystemHasTheSameItems() throws {
        let rig = Rig()
        rig.output("make lamps\r\ndone\r\n")
        rig.press(rig.find("lamps"))
        let interaction = try XCTUnwrap(rig.view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: rig.find("lamps", 2))
        let paste = UICommand(title: "System paste", action: #selector(UIResponderStandardEditActions.paste))
        let menu = try XCTUnwrap(rig.selection.editMenuInteraction(
            interaction, menuFor: configuration, suggestedActions: [UIMenu(children: [paste])]
        ))
        XCTAssertEqual(menu.children.map(\.title), ["Copy", "Line", "Select All", "System paste"])
        let without = try XCTUnwrap(rig.selection.editMenuInteraction(interaction, menuFor: configuration, suggestedActions: []))
        XCTAssertEqual(without.children.map(\.title), ["Copy", "Line", "Select All", "Paste"])
        let target = rig.selection.editMenuInteraction(interaction, targetRectFor: configuration)
        XCTAssertEqual(target.minX, 5 * rig.cell.width, accuracy: 0.5)
        XCTAssertEqual(target.width, 5 * rig.cell.width, accuracy: 0.5)
    }

    /// The right click of a pointer. The menu is about the text under it, not
    /// about a place where a menu was before.
    func testTheMenuOfTheSystemIsAboutItsOwnPlace() throws {
        let rig = Rig()
        rig.output("make lamps and towers\r\n\r\ndone\r\n")
        let interaction = try XCTUnwrap(rig.view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        func click(_ point: CGPoint) -> [String]? {
            let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: point)
            return rig.selection.editMenuInteraction(interaction, menuFor: configuration, suggestedActions: [])?.children.map(\.title)
        }
        // Rested on an empty row before.
        rig.press(rig.at(20, 1))
        XCTAssertEqual(click(rig.find("towers", 2)), ["Paste", "Select", "Select All"])
        rig.selection.perform(.select)
        XCTAssertEqual(rig.selection.text, "towers")
        XCTAssertEqual(click(rig.find("towers", 1)), ["Copy", "Line", "Select All", "Paste"], "on the marked text")
        XCTAssertEqual(rig.selection.text, "towers")
        XCTAssertEqual(click(rig.find("lamps", 1)), ["Paste", "Select", "Select All"], "beside it")
        XCTAssertNil(rig.selection.text)
        rig.selection.perform(.select)
        XCTAssertEqual(rig.selection.text, "lamps")
        XCTAssertEqual(click(rig.at(20, 1)), ["Paste", "Select All"])
    }

    /// The menu that comes when a finger lifts beside the text it marked.
    func testTheMenuOfALongPressIsAboutTheMarking() throws {
        let rig = Rig()
        rig.output("make lamps\r\ndone\r\n")
        rig.press(rig.at(40, 0))
        XCTAssertEqual(rig.selection.text, "lamps")
        let interaction = try XCTUnwrap(rig.view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        let menu = rig.selection.editMenuInteraction(interaction, menuFor: rig.selection.menuConfiguration(at: rig.at(40, 0)), suggestedActions: [])
        XCTAssertEqual(menu?.children.map(\.title), ["Copy", "Line", "Select All", "Paste"])
        XCTAssertEqual(rig.selection.text, "lamps")
    }

    /// VoiceOver finds the items as actions of the terminal.
    func testVoiceOverReachesTheItems() {
        let rig = Rig()
        rig.output("make lamps\r\ndone\r\n")
        XCTAssertNil(rig.view.accessibilityCustomActions)
        rig.press(rig.find("lamps"))
        XCTAssertEqual(rig.view.accessibilityCustomActions?.map(\.name), ["Copy", "Line", "Select All", "Paste"])
        XCTAssertEqual(rig.view.accessibilityCustomActions?[1].actionHandler?(UIAccessibilityCustomAction(name: "") { _ in true }), true)
        XCTAssertEqual(rig.selection.text, "make lamps")
    }

    func testPasteFromTheMenuPastes() {
        let rig = Rig()
        var pasted: [String] = []
        rig.view.pasteText = { pasted.append($0) }
        UIPasteboard.general.string = "rope"
        rig.output("make lamps\r\n")
        rig.press(rig.find("lamps"))
        rig.selection.perform(.paste)
        XCTAssertEqual(pasted, ["rope"])
        XCTAssertNil(rig.selection.text)
    }

    // MARK: - Copying

    /// Command-C goes to the view, which UIKit asks first.
    func testCommandCCopiesWhatIsMarkedAndTakesTheMarkingAway() {
        everywhere { rig, name in
            UIPasteboard.general.string = "before"
            XCTAssertFalse(rig.view.canPerformAction(#selector(UIResponderStandardEditActions.copy), withSender: nil), name)
            rig.press(rig.find("forty"))
            rig.selection.perform(.paragraph)
            XCTAssertTrue(rig.view.canPerformAction(#selector(UIResponderStandardEditActions.copy), withSender: nil), name)
            rig.view.copy(nil)
            XCTAssertEqual(UIPasteboard.general.string, Self.paragraph, name)
            XCTAssertNil(rig.selection.text, name)
            rig.view.copy(nil)
            XCTAssertEqual(UIPasteboard.general.string, Self.paragraph, "\(name): nothing marked, nothing copied")
            rig.view.selectAll(nil)
            XCTAssertTrue(rig.selection.text?.hasSuffix("? for shortcuts") ?? false, name)
        }
    }

    /// Command-C needs the keyboard's focus. With a keyboard attached the long
    /// press gives it to the terminal; without one that would bring the one on
    /// the screen up.
    func testALongPressTakesTheFocusOnlyForAHardwareKeyboard() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), keyWindowBefore = scene.keyWindow
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        let wasConnected = HardwareKeyboardMonitor.shared.isConnected
        func keyboard(_ isConnected: Bool) {
            NotificationCenter.default.post(name: isConnected ? .GCKeyboardDidConnect : .GCKeyboardDidDisconnect, object: nil)
            XCTAssertEqual(HardwareKeyboardMonitor.shared.isConnected, isConnected)
        }
        defer {
            keyboard(wasConnected)
            window.isHidden = true
            keyWindowBefore?.makeKey()
        }
        let rig = Rig()
        window.rootViewController?.view.addSubview(rig.view)
        rig.output("\u{1B}[?1004hmake lamps\r\n")
        rig.written = []
        keyboard(false)
        rig.press(rig.find("lamps"))
        XCTAssertFalse(rig.view.isFirstResponder)
        keyboard(true)
        rig.press(rig.find("lamps"))
        XCTAssertTrue(rig.view.isFirstResponder)
        rig.press(rig.find("make"))
        XCTAssertEqual(rig.written, ["\u{1B}[I"], "the program hears of it once")
        UIPasteboard.general.string = "before"
        XCTAssertTrue(UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.copy), to: nil, from: nil, for: nil))
        XCTAssertEqual(UIPasteboard.general.string, "make")
        _ = rig.view.resignFirstResponder()
        rig.view.removeFromSuperview()
    }

    /// The rows as SwiftTerm has them: one line over two rows, and characters
    /// that are two cells wide.
    func testWrappedLinesAndWideCharactersComeOutWhole() {
        let rig = Rig(columns: 40)
        rig.output("see https://example.com/lamps/of/the/harbor/wall?all=1 today\r\nthe 日本 lamp 👩‍🚀 is lit\r\n")
        rig.press(rig.at(3, 1))
        XCTAssertEqual(rig.selection.text, "https://example.com/lamps/of/the/harbor/wall?all=1")
        rig.selection.perform(.line)
        XCTAssertEqual(rig.selection.text, "see https://example.com/lamps/of/the/harbor/wall?all=1 today")
        // On either half of a wide one.
        for col in 4...7 {
            rig.press(rig.at(col, 2))
            XCTAssertEqual(rig.selection.text, "日本", "\(col)")
        }
        XCTAssertEqual(rig.marking.rect?.width ?? 0, 4 * rig.cell.width, accuracy: 0.5)
        rig.press(rig.at(15, 2))
        XCTAssertEqual(rig.selection.text, "👩‍🚀")
        rig.selection.perform(.line)
        XCTAssertEqual(rig.selection.text, "the 日本 lamp 👩‍🚀 is lit")
    }

    /// A tap beside the cursor of a shell.
    func testTheMenuBesideTheCursor() {
        let rig = Rig()
        rig.output("done\r\nmake lamps")
        let tap = Tap()
        tap.at = rig.find("lamps", 3)
        rig.selection.tappedAtTheCursor(tap)
        XCTAssertEqual(rig.menus, 1)
        XCTAssertEqual(rig.selection.items, [.paste, .select, .selectAll])
        rig.selection.perform(.select)
        XCTAssertEqual(rig.selection.text, "lamps")
        rig.selection.clear()
        rig.selection.perform(.selectAll)
        XCTAssertEqual(rig.selection.text, "done\nmake lamps")
    }

    // MARK: - Output while something is marked

    /// Claude Code draws its status line again all the time.
    func testOutputElsewhereLeavesTheMarkingAlone() {
        everywhere { rig, name in
            rig.press(rig.find("forty"))
            rig.output("\u{1B}[8;1H\u{1B}[2K  12 seconds\u{1B}[12;1Hmore\r\n")
            XCTAssertEqual(rig.selection.text, "forty", name)
            XCTAssertTrue(rig.view.canPerformAction(#selector(UIResponderStandardEditActions.copy), withSender: nil), name)
            // The same text again, in another colour, as tmux does it.
            rig.output("\u{1B}[H\u{1B}[31m" + Self.harbor.replacingOccurrences(of: "\n", with: "\u{1B}[K\r\n"))
            XCTAssertEqual(rig.selection.text, "forty", name)
        }
    }

    func testTheMarkingGoesWhenItsCellsChange() {
        everywhere { rig, name in
            rig.press(rig.find("forty"))
            rig.output("\u{1B}[2;1H\u{1B}[2K  has no shared queue, so fifty requests")
            XCTAssertNil(rig.selection.text, name)
            XCTAssertTrue(rig.marking.isHidden, name)
            // One that a finger still holds, too; the finger then does nothing.
            rig.press(rig.find("fifty"), lift: false)
            rig.output("\u{1B}[2J")
            rig.press(rig.at(20, 1), rig.at(30, 1))
            XCTAssertNil(rig.selection.text, name)
        }
    }

    /// tmux scrolls a pane by a region of the screen, a shell into the
    /// scrollback.
    func testTheMarkingGoesAlongWithItsLines() {
        let tmux = Rig()
        tmux.output(Self.other + Self.mouse + Self.screen("\n\n" + Self.harbor) + "\u{1B}[1;23r")
        tmux.press(tmux.find("forty"))
        func top() -> CGFloat { tmux.marking.rect?.minY ?? -1 }
        for row in [2, 1] {
            tmux.output("\u{1B}[23;1H\n")
            XCTAssertEqual(tmux.selection.text, "forty")
            // The view is a point higher than its rows.
            XCTAssertEqual(top(), CGFloat(row) * tmux.cell.height, accuracy: 1.5)
        }
        tmux.selection.perform(.line)
        XCTAssertEqual(tmux.selection.text, "has no shared queue, so forty requests start at once and the oldest one")
        XCTAssertEqual(top(), tmux.cell.height, accuracy: 1.5)
        // The first of these only takes it out of view.
        tmux.output("\u{1B}[23;1H\n\n\n")
        XCTAssertNil(tmux.selection.text, "it scrolled off")

        let shell = Rig()
        shell.output((1...30).map { "lamp \($0)\r\n" }.joined())
        shell.press(shell.find("lamp 20"))
        shell.output((31...50).map { "lamp \($0)\r\n" }.joined())
        XCTAssertEqual(shell.selection.text, "lamp")
        shell.selection.perform(.line)
        XCTAssertEqual(shell.selection.text, "lamp 20")
        // As long as the scrollback has them.
        shell.output((51...2000).map { "lamp \($0)\r\n" }.joined())
        XCTAssertNil(shell.selection.text)
    }

    /// A shell, tmux with one pane, and with two side by side, each with so many
    /// rows of a log, and what brings one more of them.
    private func logs(_ body: (_ rig: Rig, _ log: (ClosedRange<Int>) -> Void, _ name: String) -> Void) {
        for (name, beside) in [("one pane", ""), ("two panes", "│ x")] {
            let rig = Rig()
            func row(_ number: Int) -> String {
                beside.isEmpty ? "  row \(number) of it" : "  row \(number) of it".padding(toLength: 60, withPad: " ", startingAt: 0) + beside
            }
            rig.output(Self.other + Self.mouse + Self.screen((1...23).map(row).joined(separator: "\n") + "\n[0] 0:claude*"))
            body(rig, { numbers in
                rig.output(numbers.map { "\u{1B}[1;23r\u{1B}[23;1H\n" + row($0) + "\u{1B}[1;24r" }.joined())
            }, name)
        }
        let rig = Rig()
        rig.output((1...23).map { "  row \($0) of it\r\n" }.joined())
        body(rig, { numbers in rig.output(numbers.map { "  row \($0) of it\r\n" }.joined()) }, "shell")
    }

    /// The pane stays where it is while its text goes up, and a scrollback gets
    /// longer: what came since belongs to it too.
    func testTheMenuTakesInWhatCameSince() {
        logs { rig, log, name in
            for item in [TerminalSelection.Item.paragraph, .selectAll] {
                rig.press(rig.find("row 20"))
                log(item == .paragraph ? 24...29 : 30...35)
                XCTAssertEqual(rig.selection.text, "row", name)
                rig.selection.perform(item)
                let text = rig.selection.text
                XCTAssertEqual(text?.contains(item == .paragraph ? "row 29 of it" : "row 35 of it"), true,
                               "\(name) \(item) \(text?.suffix(20) ?? "")")
                rig.press(rig.find("row 20"))
                rig.selection.perform(item)
                XCTAssertEqual(text, rig.selection.text, "\(name): the same as marked anew")
            }
            guard name == "shell" else { return }
            rig.output("the last")
            rig.selection.perform(.selectAll)
            XCTAssertEqual(rig.selection.items, [.copy, .paste])
            rig.output("\r\n\r\nand one more")
            XCTAssertEqual(rig.selection.items, [.copy, .selectAll, .paste])
        }
    }

    func testAFingerReachesWhatCameSince() {
        logs { rig, log, name in
            rig.press(rig.find("row 20"))
            log(24...29)
            // The knob of the end, and as far below the last row.
            func under(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - rig.cell.width / 2, y: point.y + rig.cell.height / 2) }
            rig.drag(under(rig.find("row 20", 3)), under(rig.find("row 29", 6)))
            XCTAssertEqual(rig.selection.text?.hasSuffix("row 28 of it\nrow 29"), true, "\(name) \(rig.selection.text ?? "")")
            rig.press(rig.find("row 22"), lift: false)
            log(30...35)
            rig.move(to: rig.find("row 35"))
            XCTAssertEqual(rig.selection.text?.hasSuffix("row 34 of it\nrow"), true, "\(name) \(rig.selection.text ?? "")")
        }
    }

    /// The same word is in the same place in every row of a log.
    func testTheMarkingKeepsToItsLineInALog() {
        logs { rig, log, name in
            rig.press(rig.find("row 5"))
            log(24...26)
            rig.selection.perform(.line)
            XCTAssertEqual(rig.selection.text, "row 5 of it", name)
            guard name != "shell" else { return }
            rig.press(rig.find("row 5"))
            log(27...27)
            XCTAssertEqual(rig.selection.text, "row", name)
            // The first of these can only take it out of view.
            log(28...29)
            XCTAssertNil(rig.selection.text, "\(name): it scrolled off")
        }
        // The whole screen, where SwiftTerm uses a line again that went out at
        // the top.
        for count in [6, 20, 24, 25, 26, 40] {
            let rig = Rig()
            rig.output(Self.other + (1...24).map { "\r\nrow \($0) of it" }.joined())
            rig.press(rig.find("row 5"))
            rig.output((25..<25 + count).map { "\r\nrow \($0) of it" }.joined())
            XCTAssertNil(rig.selection.text, "\(count)")
        }
    }

    /// tmux scrolls the upper one of two panes, a few rows or more than there
    /// are above the marking.
    func testAnotherPaneThatScrollsLeavesTheMarkingAlone() {
        let upper = (1...11).map { "log \($0)" }, lower = ["the lantern on the wall", "is lit by hand"]
        let picture = (upper + [String(repeating: "─", count: 80)] + lower).joined(separator: "\n")
        for (modes, name) in [(Self.other + Self.mouse, "tmux"), ("", "normal screen"), ("before\r\n", "with a scrollback")] {
            let rig = Rig()
            rig.output(modes == "before\r\n" ? (1...40).map { "earlier \($0)\r\n" }.joined() : modes)
            rig.output("\u{1B}[H" + picture.split(separator: "\n").map { "\u{1B}[2K\($0)" }.joined(separator: "\r\n") + "\u{1B}[J")
            rig.press(rig.find("lantern"))
            // The view is a point higher than its rows, and can move by that.
            let place = rig.marking.rect
            XCTAssertNotNil(place, name)
            for rows in [1, 1, 30] {
                rig.output("\u{1B}[1;11r\u{1B}[11;1H" + String(repeating: "\nlog", count: rows) + "\u{1B}[1;24r")
                XCTAssertEqual(rig.selection.text, "lantern", "\(name) \(rows)")
                XCTAssertEqual(rig.marking.rect?.minY ?? -1, place!.minY, accuracy: 1.5, "\(name) \(rows)")
                XCTAssertTrue(rig.view.canPerformAction(#selector(UIResponderStandardEditActions.copy), withSender: nil), "\(name) \(rows)")
            }
            // One row after the other, while the lower pane draws its own again.
            for _ in 1...15 {
                rig.output("\u{1B}[1;11r\u{1B}[11;1H\nlog\u{1B}[1;24r\u{1B}[13;1H\u{1B}[32m\(lower[0])\u{1B}[m")
                XCTAssertEqual(rig.selection.text, "lantern", name)
            }
            rig.selection.perform(.paragraph)
            XCTAssertEqual(rig.selection.text, lower.joined(separator: "\n"), name)
        }
    }

    /// The start of a drag beside the marking is not sent. Its rest alone would
    /// make tmux copy everything from where the mouse was last.
    func testADragWhoseMarkingGoesIsNotSentInPart() {
        let rig = Rig()
        rig.output(Self.other + Self.mouse + Self.screen(Self.harbor))
        rig.press(rig.find("forty"))
        rig.dragTheMouse(.began, rig.at(5, 10))
        rig.dragTheMouse(.changed, rig.at(8, 10))
        rig.output("\u{1B}[2;1H\u{1B}[2Kother")
        XCTAssertNil(rig.selection.text)
        rig.dragTheMouse(.changed, rig.at(12, 10))
        let later = expectation(description: "the finger stays down")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { later.fulfill() }
        wait(for: [later], timeout: 10)
        rig.dragTheMouse(.changed, rig.at(14, 10))
        rig.dragTheMouse(.ended, rig.at(14, 10))
        XCTAssertEqual(rig.written, [])
        // The next one is the program's again, but not while something is marked.
        rig.waitForTheMouse()
        rig.press(rig.find("small"))
        rig.dragTheMouse(.began, rig.at(5, 10))
        rig.selection.clear()
        rig.press(rig.find("small"))
        rig.dragTheMouse(.ended, rig.at(5, 10))
        let lifted = expectation(description: "the finger lifted")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { lifted.fulfill() }
        wait(for: [lifted], timeout: 10)
        XCTAssertFalse(rig.view.allowMouseReporting)
        rig.selection.clear()
        XCTAssertEqual(rig.written, [])
        rig.dragTheMouse(.began, rig.at(5, 10))
        rig.dragTheMouse(.changed, rig.at(8, 10))
        rig.dragTheMouse(.ended, rig.at(8, 10))
        XCTAssertEqual(rig.written, ["\u{1B}[<0;6;11M", "\u{1B}[<32;9;11M", "\u{1B}[<0;9;11m"])
    }

    // MARK: - Drags over a program that takes the mouse

    /// tmux answers a drag with copying whole rows. The finger's gesture begins
    /// all the same: it would go on to the swipe that leaves the session.
    func testAFingerThatGoesSidewaysIsNotTheMouse() {
        for modes in ["\u{1B}[?1002h", "\u{1B}[?1000h", "\u{1B}[?1003h"] {
            let rig = Rig()
            rig.output(Self.other + modes + "\u{1B}[?1006h" + Self.screen(Self.harbor))
            rig.swipe(rig.find("queue"), rig.find("forty"), rig.find("oldest"))
            rig.swipe(rig.find("forty"), rig.find("queue"))
            // Sideways first, then down.
            rig.swipe(rig.find("small"), rig.find("queue"), rig.find("queue", 80 * 4))
            XCTAssertEqual(rig.written + rig.scrolled, [], modes.debugDescription)
            XCTAssertNil(rig.selection.text)
            XCTAssertEqual(rig.menus, 0)
            // The program has the mouse again for what comes next.
            rig.waitForTheMouse()
            rig.dragTheMouse(.began, rig.at(5, 10))
            rig.dragTheMouse(.ended, rig.at(8, 10))
            XCTAssertEqual(rig.written, ["\u{1B}[<0;6;11M", "\u{1B}[<0;9;11m"], modes.debugDescription)
        }
    }

    /// As with a mouse at a desk, also over text.
    func testADragWithAPointerIsTheMouse() {
        let rig = Rig()
        rig.output(Self.other + Self.mouse + Self.screen(Self.harbor))
        rig.dragTheMouse(.began, rig.at(5, 1))
        rig.dragTheMouse(.changed, rig.at(8, 1))
        rig.dragTheMouse(.ended, rig.at(9, 1))
        XCTAssertEqual(rig.written, ["\u{1B}[<0;6;2M", "\u{1B}[<32;9;2M", "\u{1B}[<0;10;2m"])
    }

    /// The recognizer that SwiftTerm adds when a program takes the mouse, each
    /// time anew.
    func testTheDragOfSwiftTermIsWatched() throws {
        let rig = Rig()
        for _ in 1...2 {
            rig.output("\u{1B}[?1002h")
            let drags = (rig.view.gestureRecognizers ?? []).filter { type(of: $0) == UIPanGestureRecognizer.self && $0 !== rig.view.priorityPan }
            XCTAssertEqual(drags.count, 1)
            XCTAssertTrue(drags[0].delegate === rig.selection)
            XCTAssertTrue(drags[0].description.contains("dragged"))
            rig.output("\u{1B}[?1002l")
        }
        XCTAssertFalse(rig.view.priorityPan?.delegate === rig.selection)
        XCTAssertTrue(rig.view.panGestureRecognizer.delegate === rig.view, "UIKit insists on this")
        // Asked about the taps too, a delegate must not make them wait for it.
        let tap = try XCTUnwrap((rig.view.gestureRecognizers ?? []).first { $0 is UITapGestureRecognizer && $0.delegate == nil })
        XCTAssertFalse(rig.selection.gestureRecognizer(Drag(), shouldBeRequiredToFailBy: tap))
    }

    /// Two panes beside one another, the right one with another below it.
    private static let borders = (1...23).map { row in
        let left = "row \(row) of a pane".padding(toLength: 40, withPad: " ", startingAt: 0)
        return left + (row == 12 ? "├" + String(repeating: "─", count: 39) : "│ row \(row) of another")
    }.joined(separator: "\n") + "\n[0] 0:claude*"

    /// tmux resizes the panes when it gets the press on the border itself. By
    /// the time UIKit reports the drag the finger is a cell or two further.
    func testAFingerMovesTheBorderBetweenTwoPanes() {
        // tmux draws the border with line drawing characters where the host has
        // no UTF-8.
        let lineDrawing = Self.borders.replacingOccurrences(of: "│", with: "\u{1B}(0x\u{1B}(B")
            .replacingOccurrences(of: "├", with: "\u{1B}(0t\u{1B}(B").replacingOccurrences(of: "─", with: "\u{1B}(0q\u{1B}(B")
        for (modes, borders) in [(Self.mouse, Self.borders), ("\u{1B}[?1003h\u{1B}[?1006h", Self.borders), (Self.mouse, lineDrawing)] {
            let rig = Rig()
            rig.output(Self.other + modes + Self.screen(borders))
            for start in 39...41 {
                rig.written = []
                // In a bow, over the height of the line across. tmux would take
                // that one along if it heard of another row.
                rig.swipe(rig.at(start, 4), rig.at(30, 11), rig.at(20, 14))
                XCTAssertEqual(rig.written.first, "\u{1B}[<0;41;5M", "\(start)")
                XCTAssertEqual(Array(rig.written.suffix(3)), ["\u{1B}[<32;31;5M", "\u{1B}[<32;21;5M", "\u{1B}[<0;21;5m"], "\(start)")
                XCTAssertFalse(rig.written.dropFirst().dropLast().contains { !$0.hasPrefix("\u{1B}[<32;") })
                rig.waitForTheMouse()
            }
            rig.written = []
            for start in [38, 42] { rig.swipe(rig.at(start, 4), rig.at(20, 4)) }
            XCTAssertEqual(rig.written, [], "too far from it")
            // Out of the view it stays at the edge.
            rig.swipe(rig.at(40, 4), CGPoint(x: -20, y: -30))
            XCTAssertEqual(rig.written.last, "\u{1B}[<0;1;5m")
            rig.swipe(rig.at(40, 4), CGPoint(x: 5000, y: 5000))
            XCTAssertEqual(rig.written.last, "\u{1B}[<0;80;5m")
            XCTAssertEqual(rig.scrolled, [])
        }
    }

    /// Claude Code draws lines over the whole width, over and under what one
    /// types, and a thumb that scrolls there goes in a bow.
    func testABowOverALineAcrossIsNotTheMouse() {
        let line = String(repeating: "─", count: 80)
        let prompt = (1...18).map { "row \($0) of an answer" }.joined(separator: "\n") + "\n\n\(line)\n❯ \n\(line)\n  ? for shortcuts"
        for (screen, rows) in [(prompt, 18...23), (Self.borders, 10...12)] {
            let rig = Rig()
            rig.output(Self.other + Self.mouse + Self.screen(screen))
            for row in rows {
                rig.swipe(rig.at(60, row), rig.at(64, row), rig.at(66, row - 6), rig.at(67, row - 9))
                rig.swipe(rig.at(60, row), rig.at(56, row), rig.at(54, row - 6))
                rig.swipe(rig.at(60, row), rig.at(75, row))
                XCTAssertEqual(rig.written, [], "\(row)")
            }
            XCTAssertNil(rig.selection.text)
        }
    }

    /// Nor is a border when something is marked, when the program does not
    /// follow the mouse, or when it stopped to.
    func testABorderStaysWhereNoProgramMovesIt() {
        let rig = Rig()
        rig.output(Self.other + Self.mouse + Self.screen(Self.borders))
        rig.press(rig.find("another"))
        rig.swipe(rig.at(40, 6), rig.at(20, 6))
        XCTAssertEqual(rig.written, [])
        XCTAssertNotNil(rig.selection.text)
        rig.selection.clear()
        rig.output("\u{1B}[?1002l\u{1B}[?1000h")
        rig.swipe(rig.at(40, 6), rig.at(20, 6))
        XCTAssertEqual(rig.written, [])
        rig.output("\u{1B}[?1002h")
        rig.dragTheMouse(.began, rig.at(40, 6), .direct)
        XCTAssertEqual(rig.written.count, 2)
        rig.output("\u{1B}[?1002l\u{1B}[?1000l")
        rig.dragTheMouse(.changed, rig.at(30, 6))
        rig.dragTheMouse(.ended, rig.at(30, 6))
        XCTAssertEqual(rig.written.count, 2)
        // A finger that came down before the program took the mouse has no drag.
        XCTAssertFalse((rig.view.gestureRecognizers ?? []).contains { type(of: $0) == UIPanGestureRecognizer.self && $0.delegate === rig.selection })
    }

    /// Half drawn, a screen is not what the person sees.
    func testAFrameThatIsBeingDrawnIsNotLookedAt() {
        let (open, close) = ("\u{1B}[?2026h", "\u{1B}[?2026l")
        everywhere { rig, name in
            // A finger that moves on while the row of its word is empty.
            rig.press(rig.find("queue, so", 2), lift: false)
            let forty = rig.find("forty", 1)
            rig.output(open + "\u{1B}[2;1H\u{1B}[2K")
            rig.move([forty])
            XCTAssertEqual(rig.selection.text, "queue", "\(name): as it is on the screen")
            rig.output("  has no shared queue, so forty requests start at once and the oldest one" + close)
            XCTAssertEqual(rig.selection.text, "queue, so forty", "\(name): the finger is there still")
            // It lifts within one.
            rig.output(open + "\u{1B}[2;1H\u{1B}[2K")
            rig.move([rig.at(35, 1)])
            rig.lift()
            XCTAssertEqual(rig.menus, 0, name)
            rig.output("  has no shared queue, so forty requests start at once and the oldest one" + close)
            XCTAssertEqual(rig.selection.text, "queue, so forty requests", name)
            XCTAssertEqual(rig.menus, 1, name)
            // The text is another one when the frame is complete.
            rig.output(open + "\u{1B}[2;1H\u{1B}[2K  no queue at all")
            XCTAssertEqual(rig.selection.text, "queue, so forty requests", name)
            rig.output(close)
            XCTAssertNil(rig.selection.text, name)
            // A long press and a handle within one.
            rig.output(open + "\u{1B}[1;1H\u{1B}[2K")
            rig.press(rig.at(6, 0))
            XCTAssertNil(rig.selection.text, name)
            rig.output("⏺ The list flickers" + close)
            XCTAssertEqual(rig.selection.text, "list", name)
            let end = rig.find("list", 4)
            rig.output(open + "\u{1B}[1;1H\u{1B}[2K")
            rig.drag(CGPoint(x: end.x - rig.cell.width / 2, y: end.y + rig.cell.height / 2), rig.at(13, 0))
            XCTAssertEqual(rig.selection.text, "list", name)
            rig.output("⏺ The list flickers" + close)
            XCTAssertEqual(rig.selection.text, "list fli", name)
            XCTAssertEqual(rig.written + rig.scrolled, [], name)
        }
    }

    /// SwiftTerm ends a frame that nobody ends after a second.
    func testAFrameThatIsNeverCompleteIsLookedAtInTheEnd() {
        let rig = Rig()
        rig.output(Self.screen(Self.harbor))
        rig.press(rig.find("queue, so", 2), lift: false)
        let forty = rig.find("forty", 1)
        rig.output("\u{1B}[?2026h\u{1B}[8;1Hlater")
        rig.move([forty])
        XCTAssertEqual(rig.selection.text, "queue")
        let end = Date(timeIntervalSinceNow: 10)
        while rig.selection.text == "queue", Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertEqual(rig.selection.text, "queue, so forty")
        rig.output("\u{1B}[?2026h\u{1B}[2;1H\u{1B}[2Kother")
        while rig.selection.text != nil, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(rig.selection.text)
    }

    func testAnotherSizeOrFontTakesTheMarkingAway() {
        let rig = Rig()
        rig.output(Self.harbor)
        rig.press(rig.find("list"))
        rig.view.setFontSize(20)
        XCTAssertNil(rig.selection.text)
        rig.press(rig.at(5, 0))
        rig.view.frame.size.height -= 100
        rig.view.layoutIfNeeded()
        XCTAssertNil(rig.selection.text)
        XCTAssertTrue(rig.view.allowMouseReporting)
    }

    // MARK: - Hebrew and Arabic

    /// Three words: a lantern, the harbor, now.
    private static let hebrew = ["\u{05E4}\u{05E0}\u{05E1}", "\u{05D4}\u{05E0}\u{05DE}\u{05DC}", "\u{05E2}\u{05DB}\u{05E9}\u{05D9}\u{05D5}"]
    private static let arabic = "\u{0645}\u{0635}\u{0628}\u{0627}\u{062D}"

    /// SwiftTerm tells a program which cell is drawn under the mouse. It has to
    /// be the one a finger marks.
    func testEveryCellIsFoundWhereItIsDrawn() throws {
        let (one, two, three) = (Self.hebrew[0], Self.hebrew[1], Self.hebrew[2])
        let lines = [
            "\(one) \(two) \(three)", "the \(one) is lit", "\(one) lit 12 \(two)", "  \(one) 1,234.5 \(two) (\(three)), 7%.",
            "\(Self.arabic) 123 \(Self.arabic) harbor 45", "\(one)   lamps.swift:12 \(two)", "a \(one) b \(two) 5 c", "日本 \(one) 日本 🏮 \(two)",
            "\(one) \u{202B}x\u{202C} \(two)", "│ \(one) │ lamp \(two) 9 │", "fi ffi \(one) fi", "- \(two) e\u{301}t\u{E9} \(one)!", "lamps", "12 34",
            "\u{1E900}\u{1E923}\u{1E924} lamp \u{1E922}\u{1E925} 12 𝐚𝐛",
            String(repeating: "\(one) lamp 12, ", count: 12), "the " + String(repeating: "\(two) \(three) 3.5 ", count: 9),
        ]
        let states = ["", "\u{1B}[8l", "\u{1B}[8h", "\u{1B}[8l\u{1B}[2 k", "\u{1B}[?2501h\u{1B}[8h\u{1B}[2 k", "\u{1B}[?2501l\u{1B}[8h\u{1B}[2 k"]
        var turned = 0
        for state in states {
            let rig = Rig()
            rig.output(state + "\u{1B}[?1000h\u{1B}[?1006h" + lines.joined(separator: "\r\n"))
            for row in 0..<23 {
                for col in 0..<80 {
                    rig.written = []
                    rig.dragTheMouse(.began, rig.at(col, row))
                    let numbers = try XCTUnwrap(rig.written.first?.split(separator: ";"))
                    let place = rig.selection.place(at: rig.at(col, row), in: rig.selection.readText())
                    XCTAssertEqual(place.col + 1, Int(numbers[1]), "\(state.debugDescription) row \(row), column \(col)")
                    if place.col != col { turned += 1 }
                }
            }
        }
        XCTAssertGreaterThan(turned, 3000, "nothing was drawn from the right")
    }

    /// SwiftTerm draws a line of very many rows as it is stored.
    func testAVeryLongLineIsNotTurnedRound() {
        for (rows, isTurned) in [(100, true), (510, false)] {
            let rig = Rig(columns: 40)
            // The last row has one word, which is drawn at its right or its left.
            rig.output(String(repeating: Self.hebrew[0] + " ", count: rows * 10 + 1) + "\u{1B}[?1000h\u{1B}[?1006h")
            let point = CGPoint(x: 1.5 * rig.cell.width, y: rig.view.bounds.maxY - 0.5 * rig.cell.height)
            rig.dragTheMouse(.began, point)
            let place = rig.selection.place(at: point, in: rig.selection.readText())
            XCTAssertEqual(place.col, isTurned ? 38 : 1, "\(rows)")
            XCTAssertEqual(rig.written.first?.split(separator: ";")[1], "\(place.col + 1)", "\(rows)")
        }
    }

    func testALongPressMarksTheHebrewWordUnderTheFinger() {
        let rig = Rig()
        rig.output(Self.hebrew.joined(separator: " ") + "\r\nthe \(Self.hebrew[1]) wall 12\r\n")
        // From the right: three cells, a blank, four, a blank, five.
        for (col, word, columns) in [(78, 0, 77..<80), (74, 1, 72..<76), (68, 2, 66..<71)] {
            rig.press(rig.at(col, 0))
            XCTAssertEqual(rig.selection.text, Self.hebrew[word])
            XCTAssertEqual(rig.marking.rect?.minX ?? 0, CGFloat(columns.lowerBound) * rig.cell.width, accuracy: 0.5, "\(word)")
            XCTAssertEqual(rig.marking.rect?.width ?? 0, CGFloat(columns.count) * rig.cell.width, accuracy: 0.5, "\(word)")
        }
        rig.press(rig.at(20, 0))
        XCTAssertEqual(rig.selection.text, Self.hebrew[2], "beside the row its last word")
        rig.selection.perform(.line)
        XCTAssertEqual(rig.selection.text, Self.hebrew.joined(separator: " "))
        XCTAssertEqual(rig.marking.rect?.minX ?? 0, 66 * rig.cell.width, accuracy: 0.5)
        rig.press(rig.at(5, 1))
        XCTAssertEqual(rig.selection.text, Self.hebrew[1])
        XCTAssertEqual(rig.marking.rect?.minX ?? 0, 4 * rig.cell.width, accuracy: 0.5)
        rig.press(rig.at(10, 1))
        XCTAssertEqual(rig.selection.text, "wall")
        rig.tap(rig.at(10, 1))
        XCTAssertEqual(rig.selection.text, "wall", "a tap on it")
        rig.press(rig.at(78, 0))
        rig.tap(rig.at(77, 0))
        XCTAssertEqual(rig.selection.text, Self.hebrew[0], "a tap on it")
        // The first letter of a row decides about its direction.
        rig.output("  " + Self.hebrew[0])
        rig.press(rig.at(76, 2))
        XCTAssertEqual(rig.selection.text, Self.hebrew[0])
        XCTAssertEqual(rig.marking.rect?.minX ?? 0, 75 * rig.cell.width, accuracy: 0.5)
        rig.output("\ra")
        XCTAssertEqual(rig.selection.text, Self.hebrew[0])
        XCTAssertEqual(rig.marking.rect?.minX ?? 0, 2 * rig.cell.width, accuracy: 0.5)
    }

    /// Such a word begins at its right side, and so does its marking.
    func testTheHandlesOfAHebrewWord() {
        let rig = Rig()
        rig.output(Self.hebrew.joined(separator: " ") + "\r\n")
        rig.press(rig.at(74, 0))
        let start = CGPoint(x: 76 * rig.cell.width, y: 0), end = CGPoint(x: 72 * rig.cell.width, y: rig.cell.height)
        // The handles are where a finger that did not move leaves everything.
        rig.drag(end, end)
        XCTAssertEqual(rig.selection.text, Self.hebrew[1])
        rig.drag(end, CGPoint(x: end.x - 3 * rig.cell.width, y: end.y))
        XCTAssertEqual(rig.selection.text, Self.hebrew[1] + " " + Self.hebrew[2].prefix(2))
        rig.drag(start, CGPoint(x: start.x + 2 * rig.cell.width, y: start.y))
        XCTAssertEqual(rig.selection.text, Self.hebrew[0].suffix(1) + " " + Self.hebrew[1] + " " + Self.hebrew[2].prefix(2))
    }

    /// Words of both kinds: what is marked is drawn in two places.
    func testAMarkingInTwoParts() {
        let rig = Rig()
        rig.output("the \(Self.hebrew[0]) \(Self.hebrew[1]) wall\r\n")
        rig.press(rig.at(1, 0), rig.at(10, 0))
        XCTAssertEqual(rig.selection.text, "the " + Self.hebrew[0])
        XCTAssertEqual(rig.marking.rows.map { Int(($0.minX / rig.cell.width).rounded()) }, [0, 9])
        XCTAssertEqual(rig.marking.rows.map { Int(($0.width / rig.cell.width).rounded()) }, [4, 3])
    }

    // MARK: - The marking

    /// The marking covers the cells that are copied: not the indentation, not
    /// the blanks at the ends, not the other pane.
    func testTheMarkingShowsWhatIsCopied() throws {
        let rig = Rig()
        let left = ["⏺ The list flickers because every lamp", "  asks for its own picture (the loader", "  has no queue).", "", "❯"]
        let rows = (0..<23).map { (left.indices.contains($0) ? left[$0] : "").padding(toLength: 40, withPad: " ", startingAt: 0) + "│ other" }
        rig.output(Self.other + Self.mouse + Self.screen(rows.joined(separator: "\n") + "\n[0] 0:claude*"))
        rig.press(rig.find("list"))
        rig.selection.perform(.paragraph)
        XCTAssertEqual(rig.selection.text, "The list flickers because every lamp asks for its own picture (the loader has no queue).")
        let rect = try XCTUnwrap(rig.marking.rect)
        XCTAssertEqual(rect.minX, 2 * rig.cell.width, accuracy: 0.5)
        XCTAssertEqual(rect.maxX, 38 * rig.cell.width, accuracy: 0.5)
        XCTAssertEqual(rect.height, 3 * rig.cell.height, accuracy: 0.5)
        XCTAssertFalse(rig.marking.isHidden)
        // SwiftTerm's own selection has no cells, so it draws none.
        XCTAssertFalse(rig.view.selection.hasSelectionRange)
    }

    /// It stays with its rows when a finger scrolls the scrollback.
    func testTheMarkingScrollsWithTheText() {
        let rig = Rig()
        rig.output((1...100).map { "lamp \($0)\r\n" }.joined())
        rig.press(rig.find("lamp 90"))
        let before = rig.marking.rect?.minY ?? 0
        rig.view.contentOffset.y -= 3 * rig.cell.height
        rig.view.layoutIfNeeded()
        XCTAssertEqual(rig.marking.rect?.minY ?? 0, before + 3 * rig.cell.height, accuracy: 0.5)
        XCTAssertEqual(rig.selection.text, "lamp")
    }

    /// A finger above the view takes the scrollback along, a row at a time.
    func testTheScrollbackComesByUnderAFingerOutside() {
        let rig = Rig()
        rig.output((1...100).map { "lamp \($0)\r\n" }.joined())
        let top = rig.view.contentOffset.y
        let row = Int((top / rig.cell.height).rounded())
        rig.press(rig.at(2, row + 2), CGPoint(x: 5, y: top - 60), lift: false)
        let scrolled = expectation(description: "scrolled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scrolled.fulfill() }
        wait(for: [scrolled], timeout: 10)
        rig.lift()
        let after = rig.view.contentOffset.y
        XCTAssertLessThan(after, top - 1.5 * rig.cell.height)
        let first = Int(after / rig.cell.height)
        XCTAssertTrue(rig.selection.text?.hasPrefix("lamp \(first + 1)\n") ?? false, "\(first): \(rig.selection.text?.prefix(20) ?? "")")
        let still = expectation(description: "still")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { still.fulfill() }
        wait(for: [still], timeout: 10)
        XCTAssertEqual(rig.view.contentOffset.y, after, "it went on without the finger")
    }
}
