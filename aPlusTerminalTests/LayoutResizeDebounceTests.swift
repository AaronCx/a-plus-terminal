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

/// The scrollback place across a grid change (TerminalEmulatorView's
/// layoutSubviews): SwiftTerm alone pins the view to the newest line.
@MainActor
final class TerminalRelayoutScrollTests: XCTestCase {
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

    func testAViewAtTheNewestLineStaysThere() {
        let view = filledView()
        XCTAssertLessThan(below(view), view.font.lineHeight)
        view.frame.size.height = 400
        view.layoutIfNeeded()
        XCTAssertLessThan(below(view), view.font.lineHeight, "a view following the output must keep following it")
        XCTAssertGreaterThan(below(view), -view.font.lineHeight)
    }
}
