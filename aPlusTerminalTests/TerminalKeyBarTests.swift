import SwiftUI
import UIKit
import XCTest
@testable import aPlusTerminal

/// The terminal's key bar as values: which keys it has and where, what each
/// one sends, how a held arrow repeats, and how much room the bar takes. That
/// the keys on the screen do this under a finger is
/// `TerminalKeyBarTouchTests`', and how it feels is the checklist's
/// (docs/qa/terminal-key-bar.md).
@MainActor
final class TerminalKeyBarTests: XCTestCase {
    private let clock = TestInputClock()

    override func tearDown() async throws {
        clock.cancelSleeps()
        try await super.tearDown()
    }

    /// A bar's touches, and what they sent and asked for.
    @MainActor
    private final class Bench {
        let bridge = TerminalBridge()
        let view = TerminalEmulatorView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        private(set) var touch: TerminalBarTouch!
        private var sent: [String] = []
        private(set) var dictations = 0

        init(_ clock: TestInputClock) {
            bridge.terminalView = view
            bridge.sendData = { [unowned self] in sent.append(String(decoding: $0, as: UTF8.self)) }
            touch = TerminalBarTouch(bridge: bridge, repeating: KeyRepeat(sleep: clock.clock.sleep),
                                     onDictate: { [unowned self] in dictations += 1 })
        }

        /// What was sent since the last look, one text for each write.
        func take() -> [String] {
            defer { sent = [] }
            return sent
        }

        /// The key by its name, touched and let go of.
        func tap(_ name: String) {
            let key = TerminalKeyBarTests.key(name)
            if case .hold(let sent) = key.action {
                touch.press(key, sending: sent)
                touch.release(key)
            } else {
                touch.tap(key)
            }
        }

        func press(_ name: String) {
            let key = TerminalKeyBarTests.key(name)
            guard case .hold(let sent) = key.action else { return XCTFail("\(name) does not repeat") }
            touch.press(key, sending: sent)
        }

        func release(_ name: String) { touch.release(TerminalKeyBarTests.key(name)) }
    }

    private static let all = TerminalBarKey.fixed + KeyBarItem.forTheStrip.map(\.barKey)

    private static func key(_ name: String) -> TerminalBarKey {
        guard let key = all.first(where: { $0.id == "terminal.key.\(name)" }) else { fatalError("no key \(name)") }
        return key
    }

    private func names(_ keys: [TerminalBarKey]) -> [String] {
        keys.map { $0.id.replacingOccurrences(of: "terminal.key.", with: "") }
    }

    // MARK: - Which keys are where

    func testTheTenKeysThatAreAlwaysThere() {
        XCTAssertEqual(names(TerminalBarKey.fixed), ["esc", "tab", "ctrl", "left", "down", "up", "right", "dictate",
                                                     "attach", "keyboard"])
        XCTAssertEqual(TerminalBarKey.fixed.count, KeyBarLayout.fixedKeys)
        XCTAssertEqual(TerminalBarKey.fixed.map(\.label), [
            "Esc", "Tab", "Control", "Arrow Left", "Arrow Down", "Arrow Up", "Arrow Right", "Dictate",
            "Attach image or file", "Toggle Keyboard",
        ])
        XCTAssertEqual(TerminalBarKey.fixed.map(\.face), [
            .text("esc"), .text("tab"), .text("ctrl"), .symbol("arrow.left"), .symbol("arrow.down"),
            .symbol("arrow.up"), .symbol("arrow.right"), .symbol("mic.fill"), .symbol("paperclip"),
            .symbol("keyboard"),
        ])
    }

    func testTheKeysOfTheStrip() {
        let strip = KeyBarItem.defaultItems.map(\.barKey)
        XCTAssertEqual(names(strip), ["prefix", "ctrlC", "ctrlD", "pipe", "tilde", "dash", "slash", "paste", "home",
                                      "end", "pageUp", "pageDown"])
        XCTAssertEqual(strip.map(\.label), [
            "tmux prefix Control-B", "Ctrl-C (^C)", "Ctrl-D (^D)", "Pipe |", "Tilde ~", "Dash -", "Slash /", "Paste",
            "Home", "End", "Page Up", "Page Down",
        ])
        XCTAssertEqual(strip.map(\.face), [
            .text("C-b"), .text("^C"), .text("^D"), .text("|"), .text("~"), .text("-"), .text("/"),
            .symbol("doc.on.clipboard"), .text("home"), .text("end"), .text("pgup"), .text("pgdn"),
        ])
    }

    /// Settings offers every key that is not in the bar anyway, and no other.
    func testEveryKeyIsEitherAlwaysThereOrForTheStrip() {
        XCTAssertEqual(Set(KeyBarItem.alwaysThere).union(KeyBarItem.forTheStrip), Set(KeyBarItem.allCases))
        XCTAssertTrue(Set(KeyBarItem.alwaysThere).isDisjoint(with: KeyBarItem.forTheStrip))
        XCTAssertEqual(Set(KeyBarItem.defaultItems), Set(KeyBarItem.forTheStrip))
        XCTAssertEqual(Set(Self.all.map(\.id)).count, Self.all.count, "two keys share an identifier")
        for key in Self.all {
            if case .symbol(let name) = key.face {
                XCTAssertNotNil(UIImage(systemName: name), "\(key.id): no such symbol")
            }
        }
    }

    func testThePagesAtEveryWidth() {
        let keys = KeyBarItem.defaultItems.map(\.barKey)
        let expected: [(width: CGFloat, height: CGFloat, pages: [Int])] = [
            (320, 94, [10, 2]), (375, 94, [10, 2]), (402, 94, [10, 2]), (440, 94, [10, 2]),
            (616, 52, [4, 4, 4]), (750, 52, [7, 5]), (900, 52, [10, 2]), (951, 52, [11, 1]),
        ]
        for (width, height, counts) in expected {
            let layout = KeyBarLayout(width: width)
            let pages = layout.pages(of: [keys])
            XCTAssertEqual(layout.height, height, "\(width)")
            XCTAssertEqual(pages.map(\.count), counts, "\(width)")
            XCTAssertEqual(pages.flatMap { $0 }, keys, "\(width): every key, in the user's order")
        }
        // The user's own order, across the edge of a page.
        let own = [KeyBarItem.home, .paste, .slash, .prefix, .end].map(\.barKey)
        XCTAssertEqual(KeyBarLayout(width: 616).pages(of: [own]).map(names),
                       [["home", "paste", "slash", "prefix"], ["end"]])
    }

    /// With nothing to page through, the ten keys are one row on a phone too.
    func testWithoutAStripTheBarIsOneRow() {
        for width: CGFloat in [320, 402, 616, 900] {
            let layout = KeyBarLayout(width: width, hasStrip: false)
            XCTAssertEqual(layout.rows, 1, "\(width)")
            XCTAssertEqual(layout.height, 52, "\(width)")
            XCTAssertEqual(layout.pages(of: [[TerminalBarKey]()]).count, 0, "\(width)")
        }
    }

    // MARK: - What the keys send

    func testWhatEachKeySends() {
        let bench = Bench(clock)
        let expected: [(name: String, plain: String, application: String)] = [
            ("esc", "\u{1B}", "\u{1B}"), ("tab", "\t", "\t"),
            ("left", "\u{1B}[D", "\u{1B}OD"), ("down", "\u{1B}[B", "\u{1B}OB"),
            ("up", "\u{1B}[A", "\u{1B}OA"), ("right", "\u{1B}[C", "\u{1B}OC"),
            ("ctrlC", "\u{03}", "\u{03}"), ("ctrlD", "\u{04}", "\u{04}"),
            ("pipe", "|", "|"), ("tilde", "~", "~"), ("dash", "-", "-"), ("slash", "/", "/"),
            ("home", "\u{1B}[H", "\u{1B}OH"), ("end", "\u{1B}[F", "\u{1B}OF"),
            ("pageUp", "\u{1B}[5~", "\u{1B}[5~"), ("pageDown", "\u{1B}[6~", "\u{1B}[6~"),
        ]
        for (name, plain, _) in expected {
            bench.tap(name)
            XCTAssertEqual(bench.take(), [plain], name)
        }
        bench.view.feed(text: "\u{1B}[?1h")  // DECCKM: the program wants application cursor keys
        for (name, _, application) in expected {
            bench.tap(name)
            XCTAssertEqual(bench.take(), [application], "\(name), DECCKM")
        }
    }

    func testThePrefixGoesBeforeTheNextKeyOnly() {
        let bench = Bench(clock)
        for (name, sent) in [("up", "\u{02}\u{1B}[A"), ("slash", "\u{02}/"), ("pageUp", "\u{02}\u{1B}[5~")] {
            bench.tap("prefix")
            XCTAssertTrue(bench.bridge.prefixActive)
            bench.tap(name)
            XCTAssertFalse(bench.bridge.prefixActive)
            XCTAssertEqual(bench.take(), [sent], name)
        }
        bench.tap("slash")
        XCTAssertEqual(bench.take(), ["/"])
    }

    func testCtrlIsForTheNextKeyOnly() {
        let bench = Bench(clock)
        bench.tap("ctrl")
        XCTAssertTrue(bench.bridge.ctrlActive)
        bench.tap("slash")  // no such chord: the key alone, and ctrl is used up
        XCTAssertFalse(bench.bridge.ctrlActive)
        bench.tap("ctrl")
        XCTAssertTrue(bench.bridge.handleInsert("c"), "ctrl, then a key of the keyboard")
        XCTAssertEqual(bench.take(), ["/", "\u{03}"])
    }

    func testASecondTapLetsGoOfCtrlAndThePrefix() {
        let bench = Bench(clock)
        for name in ["ctrl", "prefix", "ctrl", "prefix"] { bench.tap(name) }
        XCTAssertFalse(bench.bridge.ctrlActive)
        XCTAssertFalse(bench.bridge.prefixActive)
        XCTAssertEqual(bench.take(), [])
    }

    func testTheKeysThatActOnThePhoneSendNothing() throws {
        let bench = Bench(clock)
        bench.tap("dictate")
        XCTAssertEqual(bench.dictations, 1)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(bench.view)
        window.isHidden = false
        defer { window.isHidden = true }
        bench.tap("keyboard")
        XCTAssertTrue(bench.view.isFirstResponder)
        bench.tap("keyboard")
        XCTAssertFalse(bench.view.isFirstResponder)
        XCTAssertEqual(bench.take(), [])
    }

    func testPasteSendsTheClipboard() async {
        let bench = Bench(clock)
        UIPasteboard.general.string = "ls -l"
        bench.tap("paste")
        var sent: [String] = []
        await settle { sent += bench.take(); return !sent.isEmpty }
        XCTAssertEqual(sent, ["ls -l"])
    }

    func testAttachOffersAPhotoAndAFile() {
        XCTAssertEqual(AttachSource.allCases, [.photoLibrary, .files])
        XCTAssertEqual(AttachSource.allCases.map(\.label), ["Photo Library", "Files"])
        for source in AttachSource.allCases {
            XCTAssertNotNil(UIImage(systemName: source.systemImage), "\(source)")
        }
    }

    // MARK: - A held arrow

    /// Lets the time pass that the held key waits for, and says how long.
    private func pass() async -> TimeInterval? {
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(clock.sleeping.count, 1, "one key repeats at a time")
        let pause = clock.sleeping.first
        clock.releaseSleeps()
        return pause
    }

    func testOnlyTheArrowsRepeat() {
        let holds = Self.all.filter { if case .hold = $0.action { true } else { false } }
        XCTAssertEqual(names(holds), ["left", "down", "up", "right"])
    }

    func testAHeldArrowRepeatsUntilTheFingerLifts() async {
        let bench = Bench(clock)
        bench.press("left")
        XCTAssertEqual(bench.take(), ["\u{1B}[D"], "at once, when the finger lands")
        var pauses: [TimeInterval] = []
        for _ in 0..<4 {
            pauses.append(await pass() ?? 0)
            var sent: [String] = []
            await settle { sent += bench.take(); return !sent.isEmpty }
            XCTAssertEqual(sent, ["\u{1B}[D"], "one for each pause")
        }
        XCTAssertEqual(pauses[0], 0.4, accuracy: 0.001)
        for pause in pauses.dropFirst() { XCTAssertEqual(pause, 1.0 / 12, accuracy: 0.001) }

        await settle { self.clock.sleeping.count == 1 }
        bench.release("left")
        await settle { self.clock.sleeping.isEmpty }
        XCTAssertEqual(clock.sleeping, [], "nothing waits for another repeat")
        XCTAssertEqual(bench.take(), [])
    }

    /// The pause has ended, but the finger lifts before the repeat is made.
    func testNothingIsSentAfterTheFingerLifted() async {
        let bench = Bench(clock)
        bench.press("up")
        _ = await pass()
        bench.release("up")
        await settle { false }
        XCTAssertEqual(bench.take(), ["\u{1B}[A"])
    }

    func testATapSendsOne() async {
        let bench = Bench(clock)
        for name in ["left", "down", "up", "right"] { bench.tap(name) }
        await settle { false }
        XCTAssertEqual(bench.take(), ["\u{1B}[D", "\u{1B}[B", "\u{1B}[A", "\u{1B}[C"])
        XCTAssertEqual(clock.sleeping, [])
    }

    func testThePrefixGoesWithTheFirstOfAHeldArrowOnly() async {
        let bench = Bench(clock)
        bench.tap("prefix")
        bench.press("left")
        _ = await pass()
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(bench.take(), ["\u{02}\u{1B}[D", "\u{1B}[D"])

        // Armed while the arrow is held, it waits for the next key.
        bench.tap("prefix")
        bench.tap("ctrl")
        _ = await pass()
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(bench.take(), ["\u{1B}[D"])
        XCTAssertTrue(bench.bridge.prefixActive)
        XCTAssertTrue(bench.bridge.ctrlActive)
        bench.release("left")
    }

    func testAHeldArrowFollowsTheCursorKeysTheProgramAsksFor() async {
        let bench = Bench(clock)
        bench.press("down")
        bench.view.feed(text: "\u{1B}[?1h")
        _ = await pass()
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(bench.take(), ["\u{1B}[B", "\u{1B}OB"])
        bench.release("down")
    }

    /// Two thumbs: the arrow that went down last repeats, and lifting the
    /// other one does not stop it.
    func testTheLastArrowPressedRepeats() async {
        let bench = Bench(clock)
        bench.press("left")
        await settle { self.clock.sleeping.count == 1 }
        bench.press("right")
        bench.release("left")
        XCTAssertEqual(bench.take(), ["\u{1B}[D", "\u{1B}[C"])
        _ = await pass()
        await settle { self.clock.sleeping.count == 1 }
        XCTAssertEqual(bench.take(), ["\u{1B}[C"])
        bench.release("right")
        await settle { self.clock.sleeping.isEmpty }
        XCTAssertEqual(clock.sleeping, [])
    }

    func testReleasingEverythingStopsTheRepeat() async {
        // What the bar does when the app leaves the foreground or the bar the
        // screen: no finger lifts then.
        let bench = Bench(clock)
        bench.press("left")
        await settle { self.clock.sleeping.count == 1 }
        bench.touch.repeating.releaseAll()
        await settle { self.clock.sleeping.isEmpty }
        XCTAssertEqual(clock.sleeping, [])
        XCTAssertEqual(bench.take(), ["\u{1B}[D"])
    }

    // MARK: - The bar on the screen

    private func bar(_ items: [KeyBarItem], suite: String) throws -> some View {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.keyBarItems = items
        return KeyAccessoryBar(bridge: TerminalBridge(), onMic: {}, onAttach: { _ in }).environment(settings)
    }

    /// The bar says how tall it is when it is asked, for any width: the
    /// terminal above it is laid out once.
    func testTheBarTakesItsHeightFromItsWidth() throws {
        let full = UIHostingController(rootView: try bar(KeyBarItem.defaultItems, suite: "TerminalKeyBarTests.full"))
        let bare = UIHostingController(rootView: try bar([], suite: "TerminalKeyBarTests.bare"))
        full.safeAreaRegions = []
        bare.safeAreaRegions = []
        for (width, height) in [(320, 94), (402, 94), (440, 94), (615, 94), (616, 52), (900, 52)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(full.sizeThatFits(in: CGSize(width: width, height: 2000)), CGSize(width: width, height: height))
            XCTAssertEqual(bare.sizeThatFits(in: CGSize(width: width, height: 2000)), CGSize(width: width, height: 52))
        }
    }

    /// As the terminal's bottom inset it shrinks the terminal and covers
    /// nothing of it.
    func testTheTerminalEndsWhereTheBarBegins() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (width, height) in [(402, 94), (900, 52)] as [(CGFloat, CGFloat)] {
            var heights: [CGFloat] = []
            let screen = Color.black
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.append($0) }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) { try? bar(KeyBarItem.defaultItems, suite: "TerminalKeyBarTests.inset") }
                }
            let host = UIHostingController(rootView: screen)
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 500)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            await settle { heights.last == 500 - height }
            XCTAssertEqual(heights, [500 - height], "\(width): and it had no other height before")
        }
    }
}
