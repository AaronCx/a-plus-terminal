import SwiftTerm
import XCTest
@testable import aPlusTerminal

/// A scheduler the test fires by hand: nothing waits, nothing sleeps.
@MainActor
private final class ManualScheduler {
    final class Entry {
        let delay: TimeInterval
        let fire: @MainActor () -> Void
        var cancelled = false
        var fired = false
        init(delay: TimeInterval, fire: @escaping @MainActor () -> Void) {
            self.delay = delay
            self.fire = fire
        }
    }

    private(set) var entries: [Entry] = []

    var live: [Entry] { entries.filter { !$0.cancelled && !$0.fired } }

    func schedule(_ delay: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> () -> Void {
        let entry = Entry(delay: delay, fire: fire)
        entries.append(entry)
        return { entry.cancelled = true }
    }

    /// Runs every scheduled fire not yet run, in order. `includingCancelled`
    /// also runs the cancelled ones: a scheduler that ignores cancellation.
    func fireAll(includingCancelled: Bool = false) {
        for entry in entries where !entry.fired && (includingCancelled || !entry.cancelled) {
            entry.fired = true
            entry.fire()
        }
    }
}

@MainActor
final class TrailingDebouncerTests: XCTestCase {
    private func debouncer(_ scheduler: ManualScheduler, into delivered: @escaping (Int) -> Void) -> TrailingDebouncer<Int> {
        TrailingDebouncer(delay: 0.12, schedule: { scheduler.schedule($0, $1) }, deliver: delivered)
    }

    func testOnlyTheLatestValueIsDeliveredAndOnlyOnce() {
        let scheduler = ManualScheduler()
        var delivered: [Int] = []
        let debouncer = debouncer(scheduler) { delivered.append($0) }
        debouncer.submit(1)
        debouncer.submit(2)
        debouncer.submit(3)
        XCTAssertEqual(delivered, [], "nothing goes out before the delay")
        XCTAssertEqual(debouncer.pending, 3)
        XCTAssertEqual(scheduler.live.count, 1, "each submission replaces the wait")
        XCTAssertEqual(scheduler.live.first?.delay, 0.12)
        scheduler.fireAll()
        XCTAssertEqual(delivered, [3])
        XCTAssertNil(debouncer.pending)
        scheduler.fireAll(includingCancelled: true)
        XCTAssertEqual(delivered, [3], "a superseded or spent fire delivers nothing")
    }

    func testASupersededFireIsANoOpEvenIfTheSchedulerRunsIt() {
        // The latest must win even if a cancelled wait still runs (a
        // DispatchWorkItem already started, say): it must neither deliver
        // the new value early nor an old one at all.
        let scheduler = ManualScheduler()
        var delivered: [Int] = []
        let debouncer = debouncer(scheduler) { delivered.append($0) }
        debouncer.submit(1)
        debouncer.submit(2)
        scheduler.entries[0].fire()  // the cancelled first wait
        XCTAssertEqual(delivered, [])
        XCTAssertEqual(debouncer.pending, 2)
        scheduler.fireAll()
        XCTAssertEqual(delivered, [2])
    }

    func testCancelDropsThePendingValue() {
        let scheduler = ManualScheduler()
        var delivered: [Int] = []
        let debouncer = debouncer(scheduler) { delivered.append($0) }
        debouncer.submit(1)
        debouncer.cancel()
        XCTAssertNil(debouncer.pending)
        scheduler.fireAll(includingCancelled: true)
        XCTAssertEqual(delivered, [])
    }

    func testEachQuietPeriodDeliversItsLatest() {
        let scheduler = ManualScheduler()
        var delivered: [Int] = []
        let debouncer = debouncer(scheduler) { delivered.append($0) }
        debouncer.submit(1)
        scheduler.fireAll()
        debouncer.submit(2)
        debouncer.submit(3)
        scheduler.fireAll()
        XCTAssertEqual(delivered, [1, 3])
    }

    func testTheMainQueueSchedulerWaitsThenDeliversTheLatest() {
        // The production scheduler, with a 30 ms delay.
        var delivered: [Int] = []
        let done = expectation(description: "delivered")
        let debouncer = TrailingDebouncer<Int>(delay: 0.03) {
            delivered.append($0)
            done.fulfill()
        }
        debouncer.submit(1)
        debouncer.submit(2)
        XCTAssertEqual(delivered, [], "delivery is never synchronous")
        wait(for: [done], timeout: 2)
        XCTAssertEqual(delivered, [2])
    }
}

/// The session side: a layout grid change marks the disruption and
/// remembers the size AT ONCE, and only the pty resize waits. The wire is
/// covered by SessionManagerTests.testLayoutResizesReachThePtyDebouncedAndTheLatestWins.
@MainActor
final class LayoutResizeDebounceTests: XCTestCase {
    private func bareSession() -> TerminalSession {
        let temporary = FileManager.default.temporaryDirectory
        let suffix = UUID().uuidString
        return TerminalSession(
            server: Server(name: "t", host: "127.0.0.1", username: "t"),
            keyStore: KeyStore(
                secrets: InMemorySecretStore(),
                metadataURL: temporary.appendingPathComponent("lk-\(suffix).json")
            ),
            serverStore: ServerStore(fileURL: temporary.appendingPathComponent("ls-\(suffix).json")),
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            settings: AppSettings(defaults: UserDefaults(suiteName: "LayoutResize-\(suffix)")!),
            profiles: ProfileStore(
                agents: [],
                multiplexers: [MultiplexerProfile(id: "none", displayName: "None (raw shell)")]
            )
        )
    }

    private func grid(_ session: TerminalSession) -> [Int] {
        let terminal = session.terminalView.getTerminal()
        return [terminal.cols, terminal.rows]
    }

    func testTheDelayIsAboutAFrameBurst() {
        XCTAssertEqual(TerminalSession.layoutResizeDelay, 0.12, accuracy: 0.03)
    }

    func testALayoutChangeIsRememberedAtOnceAndOnlyTheLastWaits() throws {
        let session = bareSession()
        let scheduler = ManualScheduler()
        session.layoutResizeDebouncer.schedule = { scheduler.schedule($0, $1) }
        let view = session.terminalView

        view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        view.layoutIfNeeded()
        let first = grid(session)
        XCTAssertNotNil(session.lastDisruptionAt, "the disruption mark must stay synchronous")
        XCTAssertEqual(session.lastRequestedSize.map { [$0.cols, $0.rows] }, first)

        view.frame = CGRect(x: 0, y: 0, width: 390, height: 450)
        view.layoutIfNeeded()
        let last = grid(session)
        XCTAssertNotEqual(first, last)
        XCTAssertEqual(session.lastRequestedSize.map { [$0.cols, $0.rows] }, last,
                       "a reconnect or keepalive in the meantime must already send the newest size")
        XCTAssertEqual(session.layoutResizeDebouncer.pending.map { [$0.cols, $0.rows] }, last)
        XCTAssertEqual(scheduler.live.count, 1, "one wait, for the newest size")

        scheduler.fireAll()
        XCTAssertNil(session.layoutResizeDebouncer.pending)
    }

    func testADirectResizeSupersedesAWaitingLayoutResize() throws {
        let session = bareSession()
        let scheduler = ManualScheduler()
        session.layoutResizeDebouncer.schedule = { scheduler.schedule($0, $1) }
        session.terminalView.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        session.terminalView.layoutIfNeeded()
        XCTAssertNotNil(session.layoutResizeDebouncer.pending)

        session.resize(cols: 50, rows: 20)
        XCTAssertNil(session.layoutResizeDebouncer.pending,
                     "the waiting layout size would land after the direct one and win")
        XCTAssertEqual(session.lastRequestedSize.map { [$0.cols, $0.rows] }, [50, 20])
        XCTAssertTrue(scheduler.live.isEmpty)
    }
}

/// The person's place in the scrollback, which SwiftTerm loses in the cases
/// that TerminalEmulatorView covers: a new size, the end of a flick, and a
/// clear that throws the scrollback away.
@MainActor
final class TerminalScrollPlaceTests: XCTestCase {
    private func filledView() -> TerminalEmulatorView {
        let view = TerminalEmulatorView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        view.layoutIfNeeded()
        view.feed(text: (1...300).map { "line \($0)" }.joined(separator: "\r\n"))
        view.layoutIfNeeded()
        return view
    }

    /// Points of scrollback below the viewport.
    private func below(_ view: TerminalEmulatorView) -> CGFloat {
        view.contentSize.height - (view.contentOffset.y + view.bounds.height)
    }

    private func cellHeight(_ view: TerminalEmulatorView) -> CGFloat {
        view.getOptimalFrameSize().height / CGFloat(view.getTerminal().rows)
    }

    /// The number in the last "line N" that is wholly on screen.
    private func lastNumber(_ view: TerminalEmulatorView) -> Int? {
        let row = Int(((view.contentOffset.y + view.bounds.height) / cellHeight(view) + 0.01).rounded(.down)) - 1
        let text = view.getTerminal().bufferLine(atRow: row)?.translateToString(trimRight: true)
        return text.flatMap { Int($0.dropFirst("line ".count)) }
    }

    /// The lines wholly in view, from the top. A row that does not exist is
    /// "(gone)".
    private func linesInView(_ view: TerminalEmulatorView) -> [String] {
        let top = Int((view.contentOffset.y / cellHeight(view) - 0.01).rounded(.up))
        return (top..<top + view.getTerminal().rows).map {
            view.getTerminal().bufferLine(atRow: $0)?.translateToString(trimRight: true) ?? "(gone)"
        }
    }

    /// Output is drawn a frame after it arrives.
    private func waitUntilDrawn() {
        let drawn = expectation(description: "drawn")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { drawn.fulfill() }
        wait(for: [drawn], timeout: 10)
    }

    /// Makes UIKit's `isTracking` (a finger on the glass), `isDragging` (one
    /// that moves) or `isDecelerating` (a flick that coasts) true for `view`: a
    /// test has no touches.
    private func pretend(_ states: Selector..., on view: TerminalEmulatorView) {
        let name = (["Pretend"] + states.map(\.description)).joined(separator: "_")
        let pretending: AnyClass = objc_lookUpClass(name) ?? {
            let made: AnyClass = objc_allocateClassPair(TerminalEmulatorView.self, name, 0)!
            let isTrue: @convention(block) (AnyObject) -> Bool = { _ in true }
            for state in states { class_addMethod(made, state, imp_implementationWithBlock(isTrue), "B@:") }
            objc_registerClassPair(made)
            return made
        }()
        object_setClass(view, pretending)
    }

    private func stopPretending(on view: TerminalEmulatorView) {
        object_setClass(view, TerminalEmulatorView.self)
    }

    func testAScrolledUpViewKeepsItsPlaceWhenTheGridShrinksAndGrows() throws {
        let view = filledView()
        try XCTSkipUnless(view.canScroll, "300 lines did not make scrollback")
        view.contentOffset.y -= 50 * view.font.lineHeight
        view.layoutIfNeeded()
        let place = below(view)
        XCTAssertGreaterThan(place, 40 * view.font.lineHeight)
        let rows = view.getTerminal().rows

        view.frame.size.height = 400  // a fold into laptop mode, the keyboard
        view.layoutIfNeeded()
        XCTAssertLessThan(view.getTerminal().rows, rows, "the grid did not shrink")
        XCTAssertEqual(below(view), place, accuracy: 1, "the shrink lost the scrolled-up place")

        view.frame.size.height = 700
        view.layoutIfNeeded()
        XCTAssertEqual(view.getTerminal().rows, rows)
        XCTAssertEqual(below(view), place, accuracy: 1, "the grow lost the scrolled-up place")
    }

    /// The same after a real scroll, which SwiftTerm knows about (setting
    /// `contentOffset` by hand, as above, it does not), and with output
    /// arriving afterwards, which must not move the view either.
    func testAScrolledUpPlaceHoldsThroughAResizeAndTheOutputAfterIt() throws {
        for size in [CGSize(width: 390, height: 400), CGSize(width: 700, height: 390)] {
            let view = filledView()
            view.scrollUp(lines: 50)
            let last = try XCTUnwrap(lastNumber(view))
            XCTAssertEqual(last, 250, accuracy: 1)

            view.frame.size = size
            view.layoutIfNeeded()
            XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "the resize to \(size) lost the place")
            view.feed(text: (301...340).map { "\r\nline \($0)" }.joined())
            XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "output after the resize to \(size) moved the view")

            view.frame.size = CGSize(width: 390, height: 700)
            view.layoutIfNeeded()
            XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "the resize back from \(size) lost the place")
        }
    }

    /// Lines that wrap differently at the new width: SwiftTerm keeps the
    /// number of its top row, which then belongs to other text. What the view
    /// keeps is the scrollback below it, also when the finger had lifted
    /// somewhere else than where the view is now (a flick that still coasts).
    func testAResizeThatRewrapsTheLinesKeepsTheScrollbackBelow() {
        for coast in [0, 30, -30] as [CGFloat] {
            for size in [CGSize(width: 700, height: 390), CGSize(width: 300, height: 700)] {
                let view = TerminalEmulatorView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
                view.layoutIfNeeded()
                let words = String(repeating: "word ", count: 18)
                view.feed(text: (1...120).map { "\($0) \(words)" }.joined(separator: "\r\n"))
                view.scrollUp(lines: 60)
                view.contentOffset.y += coast * cellHeight(view)
                let place = below(view)

                view.frame.size = size
                view.layoutIfNeeded()
                XCTAssertEqual(below(view), place, accuracy: 1, "coast \(coast), resize to \(size)")
                let top = view.contentOffset.y
                view.feed(text: "\r\nmore\r\nand more")
                XCTAssertEqual(view.contentOffset.y, top, accuracy: cellHeight(view),
                               "coast \(coast): output after the resize to \(size) moved the view")
            }
        }
    }

    func testAViewAtTheNewestLineStaysThere() {
        let view = filledView()
        XCTAssertLessThan(below(view), view.font.lineHeight)
        view.frame.size.height = 400
        view.layoutIfNeeded()
        XCTAssertLessThan(below(view), view.font.lineHeight, "a view following the output must keep following it")
        XCTAssertGreaterThan(below(view), -view.font.lineHeight)
        view.feed(text: "\r\nline 301")
        XCTAssertEqual(lastNumber(view), 301)
    }

    func testANewFontSizeEndsAtTheNewestLine() {
        for height in [700, 400] as [CGFloat] {
            let view = filledView()
            view.scrollUp(lines: 50)
            view.frame.size.height = height  // not laid out yet
            view.setFontSize(20)
            view.layoutIfNeeded()
            XCTAssertEqual(view.scrollPosition, 1)
            XCTAssertLessThan(below(view), 1)
            view.feed(text: "\r\nline 301")
            XCTAssertEqual(lastNumber(view), 301)
        }
    }

    /// After a flick SwiftTerm only knows the row where the finger lifted,
    /// and the next output would take the view back there.
    func testTheViewStaysWhereAFlickCameToRest() throws {
        let view = filledView()
        view.scrollUp(lines: 20)  // the finger
        view.contentOffset.y -= 100.4 * cellHeight(view)  // the coast
        view.delegate?.scrollViewDidEndDecelerating?(view)
        let last = try XCTUnwrap(lastNumber(view))
        XCTAssertEqual(last, 180, accuracy: 1)
        view.feed(text: "\r\nline 301\r\nline 302")
        XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "output took the view back to where the finger lifted")

        view.contentOffset.y = 0  // a tap on the status bar
        view.delegate?.scrollViewDidScrollToTop?(view)
        view.feed(text: "\r\nline 303")
        XCTAssertEqual(view.contentOffset.y, 0, "output moved the view away from the top")
    }

    /// SwiftTerm takes the cursor away when output arrives out of sight, and
    /// puts it back only with the next output.
    func testTheCursorIsBackWhenTheViewIsBackAtTheNewestLine() {
        let ends: [(String, (TerminalEmulatorView) -> Void)] = [
            ("a flick", { $0.delegate?.scrollViewDidEndDecelerating?($0) }),
            ("a drag", { $0.delegate?.scrollViewDidEndDragging?($0, willDecelerate: false) }),
        ]
        for (name, end) in ends {
            let view = filledView()
            let cursor = { view.subviews.contains { String(describing: type(of: $0)) == "CaretView" } }
            XCTAssertTrue(cursor())
            view.scrollUp(lines: 20)
            view.feed(text: "\r\nline 301\r\n$ ")
            view.scrollUp(lines: 1)  // draws: output alone is drawn a frame later
            XCTAssertFalse(cursor(), "SwiftTerm keeps the cursor now: the app's repair can go")

            view.contentOffset.y = view.contentSize.height - view.bounds.height
            end(view)
            XCTAssertTrue(cursor(), "no cursor after \(name) back to the newest line")
            XCTAssertEqual(view.scrollPosition, 1)
            XCTAssertLessThan(below(view), 1)
        }
    }

    // MARK: - Rows that are gone

    /// What /usr/bin/clear writes. ESC[3J throws the scrollback away.
    private let clear = "\u{1B}[3J\u{1B}[H\u{1B}[2J"

    /// SwiftTerm takes the scrollback out and leaves the view where it was:
    /// on rows that are gone, a blank screen.
    func testTheScreenIsInViewAfterAClear() {
        for scrolledUp in [0, 3, 50] {
            let view = filledView()
            view.scrollUp(lines: scrolledUp)
            view.feed(text: clear + "prompt")
            waitUntilDrawn()
            XCTAssertEqual(linesInView(view).first, "prompt", "scrolled up by \(scrolledUp): blank before the first key")
            XCTAssertFalse(linesInView(view).contains("(gone)"))
            XCTAssertEqual(view.contentOffset.y, 0)

            view.feed(text: "s" + (1...20).map { "\r\nline \($0)" }.joined())
            waitUntilDrawn()
            XCTAssertEqual(Array(linesInView(view).prefix(3)), ["prompts", "line 1", "line 2"])

            view.feed(text: (21...200).map { "\r\nline \($0)" }.joined())
            XCTAssertEqual(lastNumber(view), 200, "scrolled up by \(scrolledUp): the view no longer follows the output")
        }
    }

    /// A coding agent that draws its whole history again clears and writes it
    /// in one go, some inside a synchronized update (mode 2026).
    func testAScrolledUpViewFollowsAgainWhenItsRowsAreGone() {
        let history = (1...200).map { "line \($0)" }.joined(separator: "\r\n")
        for (before, after) in [("", ""), ("\u{1B}[?2026h", "\u{1B}[?2026l")] {
            let view = filledView()
            view.scrollUp(lines: 50)
            view.feed(text: before + clear + history + after)
            waitUntilDrawn()
            XCTAssertEqual(lastNumber(view), 200)

            view.scrollUp(lines: 50)
            view.feed(text: before + clear + "short" + after)
            waitUntilDrawn()
            XCTAssertEqual(linesInView(view).first, "short")
            view.feed(text: "\r\n" + history)
            XCTAssertEqual(lastNumber(view), 200)

            view.scrollUp(lines: 50)
            view.feed(text: before + clear + "short" + after)
            view.frame.size.height = 400  // not laid out yet
            view.feed(text: "\r\n" + history)
            view.layoutIfNeeded()
            XCTAssertEqual(lastNumber(view), 200, "a new size right after the clear")
        }
    }

    func testAScrolledUpViewStaysWhileItsRowsExist() throws {
        let view = filledView()
        view.scrollUp(lines: 50)
        let last = try XCTUnwrap(lastNumber(view))
        view.feed(text: "\u{1B}[H\u{1B}[2J" + "prompt")  // Ctrl-L: the scrollback stays
        waitUntilDrawn()
        view.feed(text: (1...100).map { "\r\nmore \($0)" }.joined())
        waitUntilDrawn()
        XCTAssertEqual(lastNumber(view), last, "the view left the place it was scrolled to")
    }

    /// The rows go while a finger rests on them. The view stays under the
    /// finger, and goes to the newest line when it lifts, with no output, key
    /// or drag to help.
    func testTheScreenIsInViewOnceAFingerLiftsFromRowsThatAreGone() {
        let view = filledView()
        view.scrollUp(lines: 50)
        let place = view.contentOffset.y
        pretend(#selector(getter: UIScrollView.isTracking), on: view)
        view.feed(text: clear + "prompt")
        waitUntilDrawn()
        waitUntilDrawn()
        XCTAssertEqual(view.contentOffset.y, place, "the view moved under the finger")

        stopPretending(on: view)
        let back = expectation(for: NSPredicate { _, _ in view.contentOffset.y == 0 }, evaluatedWith: nil)
        wait(for: [back], timeout: 5)
        XCTAssertEqual(linesInView(view).first, "prompt")
        view.feed(text: (1...200).map { "\r\nline \($0)" }.joined())
        XCTAssertEqual(lastNumber(view), 200)
    }

    /// The same when other rows are there by the time the finger lifts, as
    /// after a coding agent that writes its whole history again, and when the
    /// finger rested on the newest line (a tap, while output runs). A place
    /// whose rows were there all the time is kept.
    func testAFingerThatLiftsLeavesTheViewWhereItFollowedOrWhereItsRowsAre() throws {
        let history = (1...300).map { "line \($0)" }.joined(separator: "\r\n")
        let more = (301...310).map { "\r\nline \($0)" }.joined()
        for drawnBeforeTheLift in [true, false] {
            let cases = [(50, [clear, history], 300), (50, [clear + history], 300), (0, [more], 310),
                         (0, ["\r\nline 301", "\r\nline 302"], 302), (50, [more], 250)]
                .map { (view: filledView(), scrolledUp: $0.0, output: $0.1, last: $0.2) }
            for (view, scrolledUp, _, _) in cases {
                view.scrollUp(lines: scrolledUp)
                pretend(#selector(getter: UIScrollView.isTracking), on: view)
            }
            for step in 0..<2 {
                for (view, _, output, _) in cases where step < output.count { view.feed(text: output[step]) }
                if drawnBeforeTheLift { waitUntilDrawn() }
            }
            for (view, _, _, _) in cases { stopPretending(on: view) }
            for _ in 0..<4 { waitUntilDrawn() }
            for (view, scrolledUp, output, last) in cases {
                let when = "up \(scrolledUp) lines, \(output.count) times output, drawn before the lift: \(drawnBeforeTheLift)"
                XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, when)
                view.feed(text: "\r\nline 999")
                XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last == 250 ? 250 : 999, when + ", output after it")
            }
        }
    }

    /// Who scrolls up with the finger stays there, whatever arrived before.
    func testADragAfterARestIsAScroll() throws {
        let view = filledView()
        pretend(#selector(getter: UIScrollView.isTracking), on: view)
        view.feed(text: "\r\nline 301\r\nline 302")
        view.delegate?.scrollViewWillBeginDragging?(view)
        view.contentOffset.y -= 20 * cellHeight(view)
        stopPretending(on: view)
        view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: false)
        let last = try XCTUnwrap(lastNumber(view))
        XCTAssertEqual(last, 280, accuracy: 1)
        view.feed(text: "\r\nline 303")
        for _ in 0..<4 { waitUntilDrawn() }
        XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1)
    }

    /// The same when the output comes while the finger moves.
    func testADragDuringOutputIsAScroll() throws {
        let view = filledView()
        view.delegate?.scrollViewWillBeginDragging?(view)
        pretend(#selector(getter: UIScrollView.isTracking), #selector(getter: UIScrollView.isDragging), on: view)
        view.feed(text: "\r\nline 301\r\nline 302")
        view.contentOffset.y -= 20 * cellHeight(view)
        let last = try XCTUnwrap(lastNumber(view))
        waitUntilDrawn()
        stopPretending(on: view)
        view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: false)
        for _ in 0..<4 { waitUntilDrawn() }
        XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "the view left the place it was dragged to")
        view.feed(text: "\r\nline 303")
        XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1)
    }

    /// But a place whose rows went under the moving finger is none, also when
    /// others are there by the time it lifts, with a flick or without.
    func testADragOverRowsThatAreGoneEndsAtTheNewestLine() {
        for (lines, flick) in [(0, false), (50, false), (0, true), (50, true)] {
            let view = filledView()
            view.scrollUp(lines: lines)
            view.delegate?.scrollViewWillBeginDragging?(view)
            pretend(#selector(getter: UIScrollView.isTracking), #selector(getter: UIScrollView.isDragging), on: view)
            view.feed(text: clear + (1...300).map { "line \($0)" }.joined(separator: "\r\n"))
            stopPretending(on: view)
            view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: flick)
            if flick { view.delegate?.scrollViewDidEndDecelerating?(view) }
            for _ in 0..<4 { waitUntilDrawn() }
            XCTAssertEqual(lastNumber(view), 300, "up \(lines) lines, a flick: \(flick)")
            view.feed(text: "\r\nline 301")
            XCTAssertEqual(lastNumber(view), 301, "up \(lines) lines, a flick: \(flick), output after it")
        }
    }

    /// A program leaves the other screen (vim, less) while a finger rests on
    /// it. The finger knows nothing of the history that is back above the
    /// screen: the view showed its oldest lines, and stayed there.
    func testTheNewestLineIsInViewWhenAProgramLeavesTheOtherScreenUnderAFinger() {
        for (history, moves) in [(0, false), (20, false), (200, false), (200, true)] {
            let (view, last) = view(withHistory: history)
            view.scrollUp(lines: 10)
            let finger = [#selector(getter: UIScrollView.isTracking)] + (moves ? [#selector(getter: UIScrollView.isDragging)] : [])
            if moves { pretend(finger[0], finger[1], on: view) } else { pretend(finger[0], on: view) }
            view.feed(text: "\u{1B}[?1049h\u{1B}[2J")
            XCTAssertEqual(view.contentOffset.y, 0)
            waitUntilDrawn()
            view.feed(text: "\u{1B}[?1049l")
            let when = "\(history) lines of history, the finger moves: \(moves)"
            assertAtTheNewestLine(view, last, when)
            view.feed(text: (1...60).map { "\r\nline \(last + $0)" }.joined())
            stopPretending(on: view)
            guard !moves else { continue }  // then the person scrolls
            for _ in 0..<4 { waitUntilDrawn() }
            assertAtTheNewestLine(view, last + 60, when + ", output before the lift")
            view.feed(text: (61...120).map { "\r\nline \(last + $0)" }.joined())
            assertAtTheNewestLine(view, last + 120, when + ", output after the lift")
        }
    }

    /// vim, less or tmux, started after the keyboard had made the grid
    /// smaller, scrolls under a finger that rests. The end of its screen could
    /// stay out of view, up to three quarters of it.
    func testTheOtherScreenIsWholeAfterItScrolledUnderAFinger() {
        for history in [0, 200] {
            for lines in [1, 5, 40] {
                let (view, _) = view(withHistory: history)
                view.frame.size.height = 400
                view.layoutIfNeeded()
                let rows = view.getTerminal().rows
                view.feed(text: "\u{1B}[?1049h\u{1B}[2J\u{1B}[H" + (1...rows).map { "line \($0)" }.joined(separator: "\r\n"))
                waitUntilDrawn()
                pretend(#selector(getter: UIScrollView.isTracking), on: view)
                view.feed(text: (1...lines).map { "\r\nline \(rows + $0)" }.joined())
                waitUntilDrawn()
                stopPretending(on: view)
                for _ in 0..<4 { waitUntilDrawn() }
                assertAtTheNewestLine(view, rows + lines, "\(history) lines of history, \(lines) scrolled")
            }
        }
    }

    /// A drag that ends without a flick, less than a line above the newest one,
    /// ends there, and the view follows the output again.
    func testADragThatEndsLessThanALineUpFollowsTheOutput() {
        for part in [0.3, 0.6, 0.95] {
            let view = filledView()
            view.delegate?.scrollViewWillBeginDragging?(view)
            pretend(#selector(getter: UIScrollView.isTracking), #selector(getter: UIScrollView.isDragging), on: view)
            view.contentOffset.y -= part * cellHeight(view)
            stopPretending(on: view)
            view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: false)
            view.feed(text: (301...360).map { "\r\nline \($0)" }.joined())
            for _ in 0..<4 { waitUntilDrawn() }
            XCTAssertEqual(lastNumber(view), 360, "\(part) of a line")
        }
    }

    /// The same screens under a finger that moves, and after a tap on the
    /// status bar. SwiftTerm can keep more rows of such a screen than the view
    /// shows, which are no history to stay in.
    func testTheOtherScreenIsWholeAfterADragDuringOutput() {
        for (history, flick) in [(0, false), (200, false), (0, true), (200, true)] {
            for lines in [1, 8, 40] {
                let (view, _) = view(withHistory: history)
                view.frame.size.height = 400
                view.layoutIfNeeded()
                let rows = view.getTerminal().rows
                view.feed(text: "\u{1B}[?1049h\u{1B}[2J\u{1B}[H" + (1...rows).map { "line \($0)" }.joined(separator: "\r\n"))
                waitUntilDrawn()
                view.delegate?.scrollViewWillBeginDragging?(view)
                pretend(#selector(getter: UIScrollView.isTracking), #selector(getter: UIScrollView.isDragging), on: view)
                view.feed(text: (1...lines).map { "\r\nline \(rows + $0)" }.joined())
                waitUntilDrawn()
                stopPretending(on: view)
                view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: flick)
                if flick { view.delegate?.scrollViewDidEndDecelerating?(view) }
                let when = "\(history) lines of history, \(lines) scrolled, a flick: \(flick)"
                assertAtTheNewestLine(view, rows + lines, when)

                view.contentOffset.y = 0
                view.delegate?.scrollViewDidScrollToTop?(view)
                assertAtTheNewestLine(view, rows + lines, when + ", the status bar tapped")
                view.feed(text: (1...9).map { "\r\nline \(rows + lines + $0)" }.joined())
                for _ in 0..<4 { waitUntilDrawn() }
                assertAtTheNewestLine(view, rows + lines + 9, when + ", output after it")
            }
        }
    }

    /// The person drags down to the newest line, and before the finger lifts
    /// output moves that line on. The view follows; a drag that leaves the
    /// place again stays where it ends.
    func testADragBackToTheNewestLineDuringOutputFollowsIt() {
        for (up, lines) in [(0, 1), (0, 3), (0, 60), (0.4, 3), (20, 3)] as [(CGFloat, Int)] {
            let view = filledView()
            let row = cellHeight(view)
            let newest = view.contentOffset.y
            view.scrollUp(lines: 30)
            view.delegate?.scrollViewWillBeginDragging?(view)
            pretend(#selector(getter: UIScrollView.isTracking), #selector(getter: UIScrollView.isDragging), on: view)
            view.contentOffset.y = newest
            view.feed(text: (1...lines).map { "\r\nline \(300 + $0)" }.joined())
            waitUntilDrawn()
            view.contentOffset.y = newest - up * row
            stopPretending(on: view)
            view.delegate?.scrollViewDidEndDragging?(view, willDecelerate: false)
            view.feed(text: (1...50).map { "\r\nline \(300 + lines + $0)" }.joined())
            for _ in 0..<4 { waitUntilDrawn() }
            XCTAssertEqual(lastNumber(view), up < 1 ? 350 + lines : 300 - Int(up), "\(up) lines up, \(lines) scrolled")
        }
    }

    /// A clear, and then a new height, while a finger is down.
    func testTheScreenIsInViewAfterAClearAndANewHeightUnderAFinger() {
        for lines in [0, 50] {
            for change in [-5, 5, -100, 100] as [CGFloat] {
                let view = filledView()
                view.scrollUp(lines: lines)
                pretend(#selector(getter: UIScrollView.isTracking), on: view)
                view.feed(text: clear + "prompt")
                waitUntilDrawn()
                view.frame.size.height += change
                view.layoutIfNeeded()
                XCTAssertEqual(linesInView(view).first, "prompt", "up \(lines) lines, \(change) pt")
                stopPretending(on: view)
                for _ in 0..<4 { waitUntilDrawn() }
                XCTAssertEqual(linesInView(view).first, "prompt", "up \(lines) lines, \(change) pt, the finger lifted")
                view.feed(text: (1...200).map { "\r\nline \($0)" }.joined())
                XCTAssertEqual(lastNumber(view), 200)
            }
        }
    }

    // MARK: - A new size

    /// Less than a row, so the grid stays the same: SwiftTerm does nothing,
    /// and the bottom of the newest line was cut off, or a strip left empty.
    func testTheNewestLineStaysWholeWhenTheHeightChangesByLessThanARow() {
        let view = filledView()
        let row = cellHeight(view)
        let rows = view.getTerminal().rows
        for extra in [row - 1, 0, row / 2, 1] {
            view.frame.size.height = CGFloat(rows) * row + extra
            view.layoutIfNeeded()
            XCTAssertEqual(view.getTerminal().rows, rows)
            XCTAssertEqual(below(view), 0, accuracy: 1, "\(extra) pt more than \(rows) rows")
        }

        // Scrolled up, the same: what is below the view stays below it.
        view.scrollUp(lines: 50)
        let place = below(view)
        for extra in [row / 2, row - 1, 0] {
            view.frame.size.height = CGFloat(rows) * row + extra
            view.layoutIfNeeded()
            XCTAssertEqual(below(view), place, accuracy: 1, "scrolled up, \(extra) pt more than \(rows) rows")
        }
    }

    /// A height that changes a little at a time, as it may while the keyboard
    /// or a fold moves: a part of a row lost at every step adds up to rows.
    func testAPlaceHoldsWhileTheHeightChangesInSmallSteps() throws {
        for step in [1, 4, 16] as [CGFloat] {
            for (from, to) in [(400, 704), (704, 400)] as [(CGFloat, CGFloat)] {
                for lines in [0, 2, 10, 50] {
                    for outputAtEachStep in [false, true] {
                        var (view, newest) = view(withHistory: 150)
                        view.frame.size.height = from
                        view.layoutIfNeeded()
                        view.scrollUp(lines: lines)
                        var last = try XCTUnwrap(lastNumber(view))
                        for height in stride(from: from, through: to, by: from < to ? step : -step) {
                            view.frame.size.height = height
                            view.layoutIfNeeded()
                            guard outputAtEachStep else { continue }
                            newest += 1
                            view.feed(text: "\r\nline \(newest)")
                        }
                        let when = "up \(lines) lines, \(from) to \(to) pt by \(step), output at each step: \(outputAtEachStep)"
                        if lines == 0 { last = newest }
                        XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: lines == 0 ? 0 : 1, when)
                        view.feed(text: "\r\nline \(newest + 1)")
                        XCTAssertEqual(try XCTUnwrap(lastNumber(view)), lines == 0 ? newest + 1 : last,
                                       accuracy: lines == 0 ? 0 : 1, when + ", output after them")
                    }
                }
            }
        }
    }

    /// Output that comes when the view has its new size and is not laid out at
    /// it yet.
    func testAPlaceSurvivesOutputBetweenANewSizeAndItsLayout() throws {
        for size in sizes.flatMap(\.steps) + [CGSize(width: 390, height: 700)] {
            for lines in [0, 7, 50] {
                let (view, newest) = view(withHistory: 200)
                view.scrollUp(lines: lines)
                let last = try XCTUnwrap(lastNumber(view))
                view.frame.size = size
                view.feed(text: (1...20).map { "\r\nline \(newest + $0)" }.joined())
                // A program that scrolls only a part of the screen adds nothing
                // to the scrollback.
                view.feed(text: "\u{1B}7\u{1B}[2;4r\u{1B}[4;1H\n\n\n\u{1B}[r\u{1B}8")
                view.layoutIfNeeded()
                XCTAssertEqual(try XCTUnwrap(lastNumber(view)), lines == 0 ? newest + 20 : last,
                               accuracy: lines == 0 ? 0 : 1, "up \(lines) lines, \(size)")
            }
        }
    }

    /// Less than a line above the newest one, a view is at the newest line. It
    /// would stop following the output there, with next to nothing to see of
    /// it.
    func testAViewLessThanALineUpFollowsTheOutput() {
        let ends: [(String, (TerminalEmulatorView) -> Void)] = [
            ("a flick", { $0.delegate?.scrollViewDidEndDecelerating?($0) }),
            ("a new size", { $0.frame.size.height -= 1; $0.layoutIfNeeded() }),
        ]
        for (name, end) in ends {
            let (view, last) = view(withHistory: 200)
            view.scrollUp(lines: 1)
            view.contentOffset.y = view.contentSize.height - view.bounds.height - 0.8 * cellHeight(view)
            XCTAssertLessThan(view.scrollPosition, 1)
            end(view)
            assertAtTheNewestLine(view, last, name)
            view.feed(text: "\r\nline \(last + 1)\r\nline \(last + 2)")
            assertAtTheNewestLine(view, last + 2, "output after \(name)")
        }
    }

    /// The keyboard up and down, both rotations, and the 16 pt line above the
    /// key bar coming and going, one after another on the same view.
    private let sizes: [(name: String, steps: [CGSize])] = [
        ("keyboard", [400, 704, 388, 704].map { CGSize(width: 390, height: $0) }),
        ("rotation", [CGSize(width: 704, height: 390), CGSize(width: 390, height: 704), CGSize(width: 844, height: 300),
                      CGSize(width: 390, height: 704)]),
        ("16 pt steps", [688, 704, 688, 672, 656, 672, 688, 704].map { CGSize(width: 390, height: $0) }),
    ]

    /// A view with `history` lines above the screen, at the newest line. The
    /// last line written is "line N", with N returned.
    private func view(withHistory history: Int) -> (view: TerminalEmulatorView, last: Int) {
        let view = TerminalEmulatorView(frame: CGRect(x: 0, y: 0, width: 390, height: 704))
        view.layoutIfNeeded()
        let last = history == 0 ? 5 : view.getTerminal().rows + history
        view.feed(text: (1...last).map { "line \($0)" }.joined(separator: "\r\n"))
        XCTAssertEqual(view.contentSize.height, CGFloat(view.getTerminal().rows + history) * cellHeight(view), accuracy: 1)
        return (view, last)
    }

    /// The end of the content is the end of the view, but for the part of a
    /// row that is left over, and the last line is in view.
    private func assertAtTheNewestLine(_ view: TerminalEmulatorView, _ last: Int, _ when: String, line: UInt = #line) {
        XCTAssertLessThan(below(view), 1, "\(when): above the newest line", line: line)
        XCTAssertGreaterThan(below(view), -cellHeight(view), "\(when): past the newest line", line: line)
        XCTAssertTrue(linesInView(view).contains("line \(last)"), "\(when): line \(last) is out of view", line: line)
    }

    /// UIKit moves a view that a new height leaves past the end of its content,
    /// before `layoutSubviews` runs: what was the newest line then looked like
    /// a place in the scrollback, and output ran on out of sight.
    func testAViewAtTheNewestLineFollowsTheOutputThroughEverySize() {
        for history in [0, 20, 100, 200, 454, 500] {
            for (name, steps) in sizes {
                for outputAfterEach in [0, 1, 7] {
                    var (view, last) = view(withHistory: history)
                    for (step, size) in steps.enumerated() {
                        view.frame.size = size
                        view.layoutIfNeeded()
                        let when = "\(history) lines of history, \(name) \(step + 1), \(outputAfterEach) new lines"
                        assertAtTheNewestLine(view, last, when)
                        for _ in 0..<outputAfterEach {
                            last += 1
                            view.feed(text: "\r\nline \(last)")
                        }
                        assertAtTheNewestLine(view, last, when + ", after them")
                    }
                    view.feed(text: (1...60).map { "\r\nline \(last + $0)" }.joined())
                    assertAtTheNewestLine(view, last + 60, "\(history) lines of history, \(name), 60 lines at the end")
                }
            }
        }
    }

    /// The same clamp for a view that is scrolled up by fewer rows than the
    /// grid gains.
    func testAViewScrolledUpByFewerRowsThanTheGridGainsKeepsItsPlace() throws {
        for steps in [[CGSize(width: 390, height: 704)], [CGSize(width: 844, height: 300), CGSize(width: 390, height: 704)]] {
            for lines in [2, 7, 15] {
                let (view, _) = view(withHistory: 200)
                view.frame.size.height = 400
                view.layoutIfNeeded()
                view.scrollUp(lines: lines)
                let last = try XCTUnwrap(lastNumber(view))
                for size in steps {
                    view.frame.size = size
                    view.layoutIfNeeded()
                    XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "up \(lines) lines, then \(size)")
                    view.feed(text: "\r\nmore\r\nand more")
                    XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "up \(lines) lines, output after \(size)")
                }
            }
        }
    }

    /// The bigger screen takes its rows from the history. The view then goes
    /// up as far as there are rows, and follows the output once all of them
    /// are on the screen.
    func testAScrolledUpViewRestsWhereTheRowsEnd() {
        for (left, follows) in [(5, false), (0, true)] {
            let (view, last) = view(withHistory: left)
            view.frame.size.height = 400
            view.layoutIfNeeded()
            view.scrollUp(lines: left + 3)
            view.frame.size.height = 704
            view.layoutIfNeeded()
            XCTAssertEqual(view.contentOffset.y, 0, accuracy: 1, "\(left) rows of history")
            XCTAssertEqual(linesInView(view).first, "line 1")
            view.feed(text: (1...60).map { "\r\nline \(last + $0)" }.joined())
            if follows {
                assertAtTheNewestLine(view, last + 60, "nothing left to scroll")
            } else {
                XCTAssertEqual(linesInView(view).first, "line 1")
            }
        }
    }

    /// More than one new size before the next layout, and a height of 0 for a
    /// while, as a view gets that is taken off the screen and put back.
    func testAPlaceSurvivesSizesInAPassAndAHeightOfZero() throws {
        let ways: [(String, (TerminalEmulatorView) -> Void)] = [
            ("up and down in a pass", { $0.frame.size.height = 704; $0.frame.size.height = 400 }),
            ("bounds instead of frame", { $0.bounds.size.height = 704; $0.layoutIfNeeded(); $0.bounds.size.height = 400 }),
            ("0 in a pass", { $0.frame.size.height = 0; $0.frame.size.height = 400 }),
            ("0 laid out", { $0.frame.size.height = 0; $0.layoutIfNeeded(); $0.frame.size.height = 400 }),
            ("0 by 0", { $0.frame.size = .zero; $0.layoutIfNeeded(); $0.frame.size = CGSize(width: 390, height: 400) }),
            ("0, then taller", { $0.frame.size.height = 0; $0.layoutIfNeeded(); $0.frame.size.height = 704 }),
            ("less than a row", { $0.frame.size.height = 10; $0.layoutIfNeeded(); $0.frame.size.height = 400 }),
        ]
        for (name, way) in ways {
            for lines in [0, 7, 50] {
                let (view, newest) = view(withHistory: 200)
                view.frame.size.height = 400
                view.layoutIfNeeded()
                view.scrollUp(lines: lines)
                let last = try XCTUnwrap(lastNumber(view))
                way(view)
                view.layoutIfNeeded()
                XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: lines == 0 ? 0 : 1, "\(name), up \(lines) lines")
                view.feed(text: "\r\nline \(newest + 1)")
                XCTAssertEqual(try XCTUnwrap(lastNumber(view)), lines == 0 ? newest + 1 : last, accuracy: lines == 0 ? 0 : 1,
                               "\(name), up \(lines) lines, output after it")
            }
        }
    }

    func testAPlaceSurvivesOutputAtAHeightOfZero() throws {
        for lines in [0, 7, 50] {
            let (view, newest) = view(withHistory: 200)
            view.scrollUp(lines: lines)
            let last = try XCTUnwrap(lastNumber(view))
            view.frame.size.height = 0
            view.layoutIfNeeded()
            view.feed(text: (1...9).map { "\r\nline \(newest + $0)" }.joined())
            view.frame.size.height = 704
            view.layoutIfNeeded()
            XCTAssertEqual(try XCTUnwrap(lastNumber(view)), lines == 0 ? newest + 9 : last, accuracy: lines == 0 ? 0 : 1, "up \(lines) lines")
        }
    }

    /// What the person sends goes to the newest line, also while the view has
    /// no height.
    func testAKeyAtAHeightOfZeroGoesToTheNewestLine() {
        let (view, last) = view(withHistory: 200)
        view.scrollUp(lines: 50)
        view.frame.size.height = 0
        view.layoutIfNeeded()
        view.showNewestLine()
        view.frame.size.height = 704
        view.layoutIfNeeded()
        assertAtTheNewestLine(view, last, "back from a height of 0")
    }

    /// A flick that still coasts, and a finger that stays on the glass, while
    /// the keyboard comes and goes.
    func testAPlaceSurvivesSizesUnderAFingerAndInAFlick() throws {
        for touch in [#selector(getter: UIScrollView.isTracking), #selector(getter: UIScrollView.isDecelerating)] {
            for lines in [0, 7, 50] {
                let (view, newest) = view(withHistory: 200)
                view.scrollUp(lines: lines)
                pretend(touch, on: view)
                if lines > 7 { view.contentOffset.y -= 10 * cellHeight(view) }
                let last = try XCTUnwrap(lastNumber(view))
                for size in sizes.flatMap(\.steps) {
                    view.frame.size = size
                    view.layoutIfNeeded()
                    XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: lines == 0 ? 0 : 1, "\(touch), up \(lines) lines, \(size)")
                }
                stopPretending(on: view)
                view.feed(text: "\r\nline \(newest + 1)")
                XCTAssertEqual(try XCTUnwrap(lastNumber(view)), lines == 0 ? newest + 1 : last, accuracy: lines == 0 ? 0 : 1,
                               "\(touch), up \(lines) lines, output after it")
            }
        }
    }

    /// A tap that opens the keyboard while output runs: the finger is down for
    /// some of the output, and the new size comes as it lifts.
    func testATapThatOpensTheKeyboardWhileOutputRunsKeepsFollowing() {
        let cases = [(704, 400, true), (704, 400, false), (400, 704, true), (400, 704, false)]
            .map { (view: view(withHistory: 200), before: CGFloat($0.0), after: CGFloat($0.1), liftsFirst: $0.2) }
        for ((view, last), before, _, _) in cases {
            view.frame.size.height = before
            view.layoutIfNeeded()
            pretend(#selector(getter: UIScrollView.isTracking), on: view)
            view.feed(text: (1...10).map { "\r\nline \(last + $0)" }.joined())
        }
        waitUntilDrawn()
        for ((view, _), _, after, liftsFirst) in cases {
            if liftsFirst { stopPretending(on: view) }
            view.frame.size.height = after
            view.layoutIfNeeded()
            stopPretending(on: view)
        }
        for _ in 0..<4 { waitUntilDrawn() }
        for ((view, last), before, after, liftsFirst) in cases {
            let when = "\(before) to \(after) pt, the finger lifted before it: \(liftsFirst)"
            assertAtTheNewestLine(view, last + 10, when)
            view.feed(text: (11...60).map { "\r\nline \(last + $0)" }.joined())
            assertAtTheNewestLine(view, last + 60, when + ", output after it")
        }
    }

    /// A new font size, the alternate screen, an inset and the first layout,
    /// each together with new sizes.
    func testTheNewestLineStaysInViewWhenMoreThanTheSizeChanges() {
        let changes: [(String, (TerminalEmulatorView) -> Void)] = [
            ("font", { $0.setFontSize($0.font.pointSize == 14 ? 11 : 14) }),
            ("font before the layout", { $0.frame.size.height += 100; $0.setFontSize($0.font.pointSize == 14 ? 11 : 14) }),
            ("bottom inset", { $0.contentInset.bottom = $0.contentInset.bottom == 0 ? 34 : 0 }),
            ("top inset", { $0.contentInset.top = $0.contentInset.top == 0 ? 20 : 0 }),
        ]
        for history in [0, 20, 200, 500] {
            for (name, change) in changes {
                var (view, last) = view(withHistory: history)
                for size in sizes.flatMap(\.steps) {
                    change(view)
                    view.frame.size = size
                    view.layoutIfNeeded()
                    last += 1
                    view.feed(text: "\r\nline \(last)")
                    XCTAssertTrue(linesInView(view).contains("line \(last)"), "\(history) lines of history, \(name), \(size)")
                    XCTAssertEqual(view.scrollPosition, view.canScroll ? 1 : 0, "\(history) lines of history, \(name), \(size)")
                }
            }

            // In and out of the other screen (vim), with a new size in it.
            var (view, last) = view(withHistory: history)
            for size in sizes.flatMap(\.steps) {
                view.feed(text: "\u{1B}[?1049h\u{1B}[2J")
                view.frame.size = size
                view.layoutIfNeeded()
                XCTAssertEqual(view.contentOffset.y, 0)
                view.feed(text: "\u{1B}[?1049l")
                last += 1
                view.feed(text: "\r\nline \(last)")
                assertAtTheNewestLine(view, last, "\(history) lines of history, alternate screen, \(size)")
            }

            // Output that is there before the first layout.
            let early = TerminalEmulatorView(frame: .zero)
            early.feed(text: (1...(history + 100)).map { "line \($0)" }.joined(separator: "\r\n"))
            early.frame.size = CGSize(width: 390, height: 704)
            early.layoutIfNeeded()
            assertAtTheNewestLine(early, history + 100, "first layout")
        }
    }

    /// The app drops the rows that SwiftTerm keeps when the grid shrinks,
    /// whichever way it shrinks.
    func testTheRowsThatASmallerGridLeftOverAreDropped() {
        struct Row { weak var line: BufferLine? }
        let ways: [(String, (TerminalEmulatorView) -> Void)] = [
            ("a new height", { $0.frame.size.height = 400; $0.layoutIfNeeded() }),
            ("a new font size", { $0.setFontSize(20) }),
            ("a new height under the other screen", {
                $0.feed(text: "\u{1B}[?1049h")
                $0.frame.size.height = 400
                $0.layoutIfNeeded()
                $0.feed(text: "\u{1B}[?1049l")
            }),
        ]
        for (name, shrink) in ways {
            let (view, _) = view(withHistory: 0)
            let terminal = view.getTerminal()
            let before = (0..<terminal.rows).map { Row(line: terminal.bufferLine(atRow: $0)) }
            XCTAssertFalse(before.contains { $0.line == nil })
            shrink(view)
            XCTAssertLessThan(terminal.rows, before.count, name)
            XCTAssertEqual(before.filter { $0.line != nil }.count, terminal.rows, name)
        }
    }

    /// The history, its length and the place in it are not part of that.
    func testTheHistoryItsLengthAndThePlaceSurviveNewSizes() throws {
        let view = filledView()
        let terminal = view.getTerminal()
        func history() -> [String] {
            var lines: [String] = []
            while let line = terminal.bufferLine(atRow: lines.count) {
                lines.append(line.translateToString(trimRight: true))
            }
            return lines
        }
        let written = (1...300).map { "line \($0)" }
        view.scrollUp(lines: 50)
        let last = try XCTUnwrap(lastNumber(view))
        for size in [CGSize(width: 390, height: 300), CGSize(width: 700, height: 390), CGSize(width: 200, height: 900),
                     CGSize(width: 390, height: 700)] {
            view.frame.size = size
            view.layoutIfNeeded()
            XCTAssertEqual(history().filter { !$0.isEmpty }, written, "\(size)")
            XCTAssertEqual(terminal.options.scrollback, 500, "\(size)")
            XCTAssertEqual(try XCTUnwrap(lastNumber(view)), last, accuracy: 1, "\(size)")
        }

        // On the other screen (tmux, vim), and through the font.
        view.feed(text: "\u{1B}[?1049h")
        for size in [CGSize(width: 390, height: 300), CGSize(width: 700, height: 900), CGSize(width: 390, height: 700)] {
            view.frame.size = size
            view.layoutIfNeeded()
        }
        view.feed(text: "\u{1B}[?1049l")
        for font in [20.0, 9, 14] {
            view.setFontSize(font)
            XCTAssertEqual(history().filter { !$0.isEmpty }, written, "\(font) pt")
            XCTAssertEqual(terminal.options.scrollback, 500, "\(font) pt")
        }

        view.feed(text: (301...2000).map { "\r\nline \($0)" }.joined())
        XCTAssertEqual(history().count, 500 + terminal.rows, "the history no longer holds 500 lines")
        XCTAssertEqual(lastNumber(view), 2000)
    }
}
