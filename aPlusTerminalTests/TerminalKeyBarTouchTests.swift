import SwiftUI
import UIKit
import XCTest
@testable import aPlusTerminal

/// The terminal's key bar under a finger (`MadeFinger`): that the keys on the
/// screen do what `TerminalKeyBarTests` finds in the values, one time for
/// each tap, and that a held arrow stops.
@MainActor
final class TerminalKeyBarTouchTests: XCTestCase {
    private static let left = "\u{1B}[D"
    private static let suite = "TerminalKeyBarTouchTests"

    private var windows: [UIWindow] = []

    override func tearDown() async throws {
        for window in windows {
            window.isHidden = true
            window.rootViewController = nil
        }
        windows = []
        UserDefaults.standard.removePersistentDomain(forName: Self.suite)
        try await super.tearDown()
    }

    /// What the bar is in, as far as the bar can see it.
    @Observable
    @MainActor
    fileprivate final class Surroundings {
        var scenePhase = ScenePhase.active
        var showsBar = true
    }

    /// A bar at the bottom of a window, and what it sent.
    @MainActor
    private final class Bench {
        let bridge = TerminalBridge()
        let surroundings = Surroundings()
        let window: UIWindow
        private let layout: KeyBarLayout
        private let safe: CGRect
        private(set) var sent: [String] = []

        init(_ window: UIWindow, insets: UIEdgeInsets, items: [KeyBarItem], direction: LayoutDirection) throws {
            self.window = window
            safe = window.bounds.inset(by: insets)
            layout = KeyBarLayout(width: safe.width)
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defaults.removePersistentDomain(forName: suite)
            let settings = AppSettings(defaults: defaults)
            settings.keyBarItems = items
            let host = UIHostingController(
                rootView: Screen(surroundings: surroundings, bridge: bridge)
                    .environment(settings)
                    .environment(\.layoutDirection, direction))
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            // What the window itself adds is taken away again, so the insets
            // are exactly the ones asked for.
            let own = host.view.safeAreaInsets
            host.additionalSafeAreaInsets = UIEdgeInsets(top: insets.top - own.top, left: insets.left - own.left,
                                                         bottom: insets.bottom - own.bottom, right: insets.right - own.right)
            host.view.layoutIfNeeded()
            bridge.sendData = { [weak self] in self?.sent.append(String(decoding: $0, as: UTF8.self)) }
        }

        /// What was sent since the last look, one text for each write.
        func take() -> [String] {
            defer { sent = [] }
            return sent
        }

        /// The middle of the key in this column of the ten that never page.
        func fixed(_ column: Int) -> CGPoint {
            let pitch = layout.rows == 1 ? KeyBarLayout.minimumPitch : (safe.width - 2 * KeyBarLayout.gridInset) / 10
            let start = layout.rows == 1 ? 0 : KeyBarLayout.gridInset
            return CGPoint(x: safe.minX + start + pitch * (CGFloat(column) + 0.5),
                           y: safe.maxY - (layout.rows == 1 ? 2 : 5) - KeyBarLayout.rowHeight / 2)
        }

        /// The middle of the key in this column of the strip. The columns go
        /// on past the page, to the edge of the screen.
        func strip(_ column: Int) -> CGPoint {
            let start = layout.rows == 1 ? 10 * KeyBarLayout.minimumPitch : KeyBarLayout.gridInset
            let end = layout.rows == 1 ? 0 : KeyBarLayout.gridInset
            let pitch = (safe.width - start - end) / CGFloat(layout.pageColumns)
            return CGPoint(x: safe.minX + start + pitch * (CGFloat(column) + 0.5),
                           y: safe.maxY - (layout.rows == 1 ? 2 : 47) - KeyBarLayout.rowHeight / 2)
        }

        func finger(on point: CGPoint) throws -> MadeFinger { try MadeFinger(on: point, in: window) }

        /// A tap at a person's pace.
        func tap(_ point: CGPoint) async throws {
            let finger = try finger(on: point)
            try await Task.sleep(for: .milliseconds(60))
            try finger.lift()
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    private struct Screen: View {
        let surroundings: Surroundings
        let bridge: TerminalBridge

        var body: some View {
            Color.gray
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if surroundings.showsBar {
                        KeyAccessoryBar(bridge: bridge, onMic: {}, onAttach: { _ in })
                    }
                }
                .environment(\.scenePhase, surroundings.scenePhase)
        }
    }

    private func window(_ size: CGSize) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        windows.append(window)
        return window
    }

    private func bench(_ size: CGSize = CGSize(width: 402, height: 500), insets: UIEdgeInsets = .zero,
                       items: [KeyBarItem] = KeyBarItem.defaultItems,
                       direction: LayoutDirection = .leftToRight) throws -> Bench {
        try Bench(window(size), insets: insets, items: items, direction: direction)
    }

    /// Longer than a held key waits before it repeats.
    private func aWhile() async throws { try await Task.sleep(for: .seconds(KeyRepeat.delay + 0.3)) }

    // MARK: - One tap, one key

    /// While the main thread is busy the parts of a tap wait, and then come
    /// together. The button acts then before it says that it was pressed.
    func testATapThatComesAllAtOnceSendsOne() async throws {
        let bench = try bench()
        try bench.finger(on: bench.fixed(3)).lift()
        try await aWhile()
        XCTAssertEqual(bench.take(), [Self.left])

        bench.bridge.prefixActive = true
        try bench.finger(on: bench.fixed(3)).lift()
        try await aWhile()
        XCTAssertEqual(bench.take(), ["\u{02}\(Self.left)"], "C-b and one arrow, and no other arrow after them")
    }

    /// The same when the touches come from a source of the run loop: tasks
    /// that a tap starts run then before SwiftUI draws again.
    func testATapFromASourceOfTheRunLoopSendsOne() async throws {
        let bench = try bench()
        var context = CFRunLoopSourceContext()
        let work = Work { try bench.finger(on: bench.fixed(3)).lift() }
        context.info = Unmanaged.passUnretained(work).toOpaque()
        context.perform = { info in
            MainActor.assumeIsolated { Unmanaged<Work>.fromOpaque(info!).takeUnretainedValue().run() }
        }
        let source = CFRunLoopSourceCreate(nil, 0, &context)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        defer { CFRunLoopSourceInvalidate(source) }
        CFRunLoopSourceSignal(source)
        CFRunLoopWakeUp(CFRunLoopGetMain())
        await settle { work.hasRun }
        XCTAssertNil(work.error)
        try await aWhile()
        XCTAssertEqual(bench.take(), [Self.left])
    }

    @MainActor
    private final class Work {
        private let work: () throws -> Void
        private(set) var hasRun = false
        private(set) var error: Error?

        init(_ work: @escaping () throws -> Void) { self.work = work }

        func run() {
            do { try work() } catch { self.error = error }
            hasRun = true
        }
    }

    func testTwoTapsThatComeAllAtOnceSendTwo() async throws {
        let bench = try bench()
        try bench.finger(on: bench.fixed(3)).lift()
        try bench.finger(on: bench.fixed(3)).lift()
        try await aWhile()
        XCTAssertEqual(bench.take(), [Self.left, Self.left])
    }

    /// Two quick taps, and the main thread is busy from before the first one
    /// ends until the second one has begun, or has ended too.
    func testTwoTapsWithAStallBetweenThemSendTwo() async throws {
        let bench = try bench()
        var finger = try bench.finger(on: bench.fixed(3))
        try await Task.sleep(for: .milliseconds(60))
        try finger.lift()
        finger = try bench.finger(on: bench.fixed(3))
        try await Task.sleep(for: .milliseconds(60))
        try finger.lift()
        try await aWhile()
        XCTAssertEqual(bench.take(), [Self.left, Self.left])

        finger = try bench.finger(on: bench.fixed(3))
        try await Task.sleep(for: .milliseconds(60))
        try finger.lift()
        try bench.finger(on: bench.fixed(3)).lift()
        try await aWhile()
        XCTAssertEqual(bench.take(), [Self.left, Self.left], "and the arrow does not go on by itself")
    }

    func testTheKeysAreWhereTheUserPutThem() async throws {
        let bench = try bench(items: [.slash, .home, .pipe])
        for column in 0..<4 { try await bench.tap(bench.strip(column)) }
        XCTAssertEqual(bench.take(), ["/", "\u{1B}[H", "|"], "the user's three keys, and nothing after them")
        for column in [0, 1, 3, 4, 5, 6] { try await bench.tap(bench.fixed(column)) }
        XCTAssertEqual(bench.take(), ["\u{1B}", "\t", Self.left, "\u{1B}[B", "\u{1B}[A", "\u{1B}[C"])
    }

    /// A keyboard's keys do not trade places in a language that is written
    /// from right to left.
    func testTheKeysKeepTheirPlacesInARightToLeftLanguage() async throws {
        let bench = try bench(items: [.slash, .home, .pipe], direction: .rightToLeft)
        for column in [0, 3, 6] { try await bench.tap(bench.fixed(column)) }
        try await bench.tap(bench.strip(0))
        XCTAssertEqual(bench.take(), ["\u{1B}", Self.left, "\u{1B}[C", "/"])
    }

    // MARK: - A held arrow

    /// Holds the left arrow until it repeats, lets `end` happen, and looks
    /// whether anything is sent after it. Gives back the finger, which may
    /// still be on the glass.
    @discardableResult
    private func hold(_ bench: Bench, until end: (MadeFinger) throws -> Void, _ what: String) async throws -> MadeFinger {
        let finger = try bench.finger(on: bench.fixed(3))
        await settle { bench.sent.count >= 3 }
        XCTAssertGreaterThanOrEqual(bench.take().count, 3, "\(what): held, it repeats")
        try end(finger)
        // Some ends are told only when the bar is drawn again, which a slow
        // Mac may do late. In a quarter of a second a held key sends three.
        for _ in 0..<4 {
            _ = bench.take()
            try await Task.sleep(for: .milliseconds(250))
            if bench.sent.isEmpty { break }
        }
        try await aWhile()
        XCTAssertEqual(bench.take(), [], what)
        return finger
    }

    func testAHeldArrowStops() async throws {
        let bench = try bench()
        try await hold(bench, until: { try $0.lift() }, "the finger lifted")
        try await hold(bench, until: { try $0.cancel() }, "the system took the touch")
        try await hold(bench, until: { try $0.move(to: CGPoint(x: 201, y: 100)) }, "the finger slid off").lift()
        XCTAssertEqual(bench.take(), [], "and lifted beside the key")
    }

    func testAHeldArrowStopsWhenTheAppOrTheBarGoes() async throws {
        let bench = try bench()
        try await hold(bench, until: { _ in bench.surroundings.scenePhase = .inactive }, "the app is not in front").lift()
        bench.surroundings.scenePhase = .active
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(bench.take(), [], "back in front")
        try await hold(bench, until: { _ in bench.surroundings.showsBar = false }, "the bar is gone").lift()
    }

    /// The finger trembles on the edge of the key while the main thread is
    /// busy: off, back and off again, all at once.
    func testAHeldArrowStopsWhenTheFingerLeftItMoreThanOnce() async throws {
        let bench = try bench()
        let key = bench.fixed(3), beside = CGPoint(x: 201, y: 100)
        try await hold(bench, until: { finger in
            for point in [beside, key, beside] { try finger.move(to: point) }
        }, "off, back and off").lift()
        try await hold(bench, until: { finger in
            try finger.cancel()
            try bench.finger(on: key).cancel()
        }, "two touches that the system took")
    }

    /// A tap that came all at once does not make the key deaf to the next
    /// finger, which may have landed in the same moment.
    func testAnArrowRepeatsAfterTapsThatCameAllAtOnce() async throws {
        let bench = try bench()
        for taps in 1...3 {
            for _ in 0..<taps { try bench.finger(on: bench.fixed(3)).lift() }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(bench.take().count, taps)
            try await hold(bench, until: { try $0.lift() }, "after \(taps)")
        }
        try bench.finger(on: bench.fixed(3)).lift()
        try await hold(bench, until: { try $0.lift() }, "at once with the tap before it")
    }

    // MARK: - Beside the camera

    /// A phone on its side keeps the keys out of the strips beside the
    /// screen's round corners. The next page has not begun there.
    func testNothingOfTheNextPageIsInTheSideInset() async throws {
        let items: [KeyBarItem] = [.pipe, .tilde, .dash, .slash, .ctrlC, .ctrlD, .home, .end, .pageUp, .pageDown]
        let bench = try bench(CGSize(width: 874, height: 402), insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62),
                              items: items)
        for column in 0..<7 { try await bench.tap(bench.strip(column)) }
        XCTAssertEqual(bench.take(), ["|", "~", "-", "/", "\u{03}", "\u{04}", "\u{1B}[H"], "the page")
        for x in stride(from: 816, to: 874, by: 8) as StrideTo<CGFloat> {
            try await bench.tap(CGPoint(x: x, y: bench.strip(0).y))
            XCTAssertEqual(bench.take(), [], "a tap at \(x)")
        }

        // Beside the page it looks as at the other side of the screen, where
        // the bar has no keys.
        func colours(from x: CGFloat) throws -> Set<[UInt8]> {
            try self.colours(in: CGRect(x: x, y: bench.strip(0).y - 19, width: 60, height: 38), of: bench.window)
        }
        let empty = try colours(from: 1)
        XCTAssertTrue(try colours(from: 813).isSubset(of: empty), "something is drawn in the inset")
        XCTAssertFalse(try colours(from: 751).isSubset(of: empty), "the last key of the page is drawn")
    }

    /// The colours in a part of `window`, rounded, so that a material's grain
    /// does not count.
    private func colours(in part: CGRect, of window: UIWindow) throws -> Set<[UInt8]> {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: part.size, format: format).image { _ in
            window.drawHierarchy(in: CGRect(origin: CGPoint(x: -part.minX, y: -part.minY), size: window.bounds.size),
                                 afterScreenUpdates: true)
        }
        let width = Int(part.width), height = Int(part.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try XCTUnwrap(picture.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        return Set(stride(from: 0, to: bytes.count, by: 4).map { start in
            bytes[start..<start + 3].map { $0 / 8 }
        })
    }

    // MARK: - Attach

    /// Notes what the screen would show, and does not show it.
    private final class NotingController: UIHostingController<AnyView> {
        private(set) var shown: [UIViewController] = []

        override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
            shown.append(controller)
        }
    }

    private struct AttachScreen: View {
        let session: TerminalSession
        @State private var attaching: AttachSource?

        var body: some View {
            KeyAccessoryBar(bridge: session.bridge, onMic: {}, onAttach: { attaching = $0 })
                .modifier(AttachPickers(attaching: $attaching, session: session))
        }
    }

    /// From the entry in the key's menu to the picker that comes up, with the
    /// bar and the pickers put together as on the terminal's screen.
    func testAttachOpensThePhotosAndTheFiles() async throws {
        func screen() throws -> NotingController {
            let id = UUID().uuidString
            let folder = FileManager.default.temporaryDirectory
            let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: id)))
            addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: id) }
            let session = TerminalSession(
                server: Server(name: "sample", host: "example.invalid", username: "u"),
                keyStore: KeyStore(secrets: InMemorySecretStore(), metadataURL: folder.appendingPathComponent("\(id)-keys.json")),
                serverStore: ServerStore(fileURL: folder.appendingPathComponent("\(id)-servers.json")),
                passwords: PasswordStore(secrets: InMemorySecretStore()), settings: settings,
                profiles: ProfileStore(agents: [], multiplexers: []))
            let host = NotingController(rootView: AnyView(AttachScreen(session: session).environment(settings)))
            let window = try window(CGSize(width: 402, height: 500))
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            return host
        }
        func menuButton(in view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.menu != nil { return button }
            return view.subviews.lazy.compactMap(menuButton).first
        }

        for (index, title) in ["Photo Library", "Files"].enumerated() {
            let host = try screen()
            await settle { menuButton(in: host.view) != nil }
            let button = try XCTUnwrap(menuButton(in: host.view), "the Attach key")
            // SwiftUI fills the menu in when it is about to open.
            button.sendActions(for: .menuActionTriggered)
            let entries = button.menu?.children.compactMap { $0 as? UIAction } ?? []
            XCTAssertEqual(entries.map(\.title), ["Photo Library", "Files"])
            guard entries.count == 2 else { return }
            entries[index].performWithSender(nil, target: nil)
            await settle { !host.shown.isEmpty }
            XCTAssertEqual(host.shown.count, 1, title)
            XCTAssertEqual(host.shown.first is UIDocumentPickerViewController, title == "Files",
                           "\(title) shows \(String(describing: host.shown.first))")
        }
    }
}
