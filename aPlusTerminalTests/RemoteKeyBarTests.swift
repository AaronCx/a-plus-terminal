import RemoteCore
import SwiftUI
import UIKit
import XCTest
@testable import aPlusTerminal

/// The Monitor's key bar as values: how many rows and columns it has at a
/// width, which keys it shows for a Mac and for another computer, and how
/// its container sizes itself inside a safe area. How it looks above a real
/// keyboard is the UI tests' and the checklist's.
@MainActor
final class RemoteKeyBarTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    // MARK: - The layout rule

    func testTwoRowsWhileOneRowCannotHoldTheFixedKeysAndFourMore() {
        // Every iPhone in portrait.
        for width: CGFloat in [375, 402, 440] {
            let layout = RemoteBarLayout(width: width)
            XCTAssertEqual(layout.rows, 2, "\(width)")
            XCTAssertEqual(layout.pageColumns, 10, "\(width): the keyboard's own ten columns")
            XCTAssertEqual(layout.height, 94, "\(width)")
        }
        // The threshold: ten fixed keys and four more at 44 points each.
        XCTAssertEqual(RemoteBarLayout(width: 615).rows, 2)
        XCTAssertEqual(RemoteBarLayout(width: 615.9).rows, 2)
        let atThreshold = RemoteBarLayout(width: 616)
        XCTAssertEqual(atThreshold.rows, 1)
        XCTAssertEqual(atThreshold.pageColumns, 4)
        XCTAssertEqual(atThreshold.height, 52)
        // Before the bar has been measured.
        XCTAssertEqual(RemoteBarLayout(width: 0).rows, 2)
    }

    func testOneRowInLandscapeAndOnTheDuoOpenFlat() {
        let expected: [(width: CGFloat, columns: Int)] = [(667, 5), (852, 9), (951, 11)]
        for (width, columns) in expected {
            let layout = RemoteBarLayout(width: width)
            XCTAssertEqual(layout.rows, 1, "\(width)")
            XCTAssertEqual(layout.pageColumns, columns, "\(width)")
            XCTAssertEqual(layout.height, 52, "\(width)")
        }
        // An iPhone in landscape, less the Dynamic Island's inset each side.
        XCTAssertEqual(RemoteBarLayout(width: 874 - 2 * 62).rows, 1)
        XCTAssertEqual(RemoteBarLayout(width: 874 - 2 * 62).pageColumns, 7)
    }

    func testEveryGroupStartsAPageAndNoPageIsLongerThanTheColumns() {
        for pc in [false, true] {
            let groups = RemoteBarKeys.groups(pc: pc)
            XCTAssertEqual(groups.map(\.count), [10, 10, 8, 3])
            for width: CGFloat in [375, 402, 440, 616, 667, 750, 852, 951] {
                let layout = RemoteBarLayout(width: width)
                let pages = layout.pages(of: groups)
                XCTAssertEqual(pages.flatMap { $0 }, groups.flatMap { $0 }, "\(width): every key, in order, once")
                for page in pages {
                    XCTAssertFalse(page.isEmpty, "\(width)")
                    XCTAssertLessThanOrEqual(page.count, layout.pageColumns, "\(width)")
                }
                // The first key of every group is the first key of a page.
                let firsts = Set(pages.compactMap { $0.first?.id })
                for group in groups {
                    XCTAssertTrue(firsts.contains(group[0].id), "\(width): \(group[0].id) does not start a page")
                }
            }
            // Ten columns: one page a group.
            XCTAssertEqual(RemoteBarLayout(width: 402).pages(of: groups).map(\.count), [10, 10, 8, 3])
            // Seven: a group runs over to a second page.
            XCTAssertEqual(RemoteBarLayout(width: 750).pages(of: groups).map(\.count), [7, 3, 7, 3, 7, 1, 3])
        }
    }

    /// A rotation changes the width of a page: the strip goes to the page
    /// that shows the first key that was in view, so the user's place is
    /// kept and the dots say the page that is shown.
    func testARotationKeepsTheKeysThatWereInView() {
        let portrait = RemoteBarLayout(width: 402), landscape = RemoteBarLayout(width: 750)
        for pc in [false, true] {
            let groups = RemoteBarKeys.groups(pc: pc)
            // Shortcuts, the function keys, the navigation keys, the
            // keyboard's own controls: each starts a page either way.
            XCTAssertEqual((0..<4).map { landscape.page(showing: $0, of: portrait, in: groups) }, [0, 2, 4, 6])
            XCTAssertEqual((0..<7).map { portrait.page(showing: $0, of: landscape, in: groups) }, [0, 0, 1, 1, 2, 2, 3])
            for width: CGFloat in [616, 667, 750, 852, 951] {
                let other = RemoteBarLayout(width: width)
                for (index, page) in portrait.pages(of: groups).enumerated() {
                    let target = other.page(showing: index, of: portrait, in: groups)
                    XCTAssertTrue(other.pages(of: groups)[target].contains(page[0]), "\(width), page \(index)")
                }
                for (index, page) in other.pages(of: groups).enumerated() {
                    let target = portrait.page(showing: index, of: other, in: groups)
                    XCTAssertTrue(portrait.pages(of: groups)[target].contains(page[0]), "\(width), page \(index)")
                }
            }
            // A page that does not exist: the first one.
            XCTAssertEqual(portrait.page(showing: -1, of: landscape, in: groups), 0)
            XCTAssertEqual(portrait.page(showing: 99, of: landscape, in: groups), 0)
        }
    }

    // MARK: - The keys

    private func faces(_ keys: [RemoteBarKey]) -> [String] {
        keys.map { key in
            switch key.face {
            case .text(let text): text
            case .symbol(let name): "<\(name)>"
            }
        }
    }

    private func names(_ keys: [RemoteBarKey]) -> [String] {
        keys.map { $0.id.replacingOccurrences(of: "monitor.key.", with: "").replacingOccurrences(of: "monitor.shortcut.", with: "s:") }
    }

    func testTheFixedKeysForAMac() {
        let keys = RemoteBarKeys.fixed(pc: false)
        XCTAssertEqual(names(keys), ["esc", "tab", "control", "option", "command", "shift", "left", "down", "up", "right"])
        XCTAssertEqual(faces(keys), ["esc", "tab", "⌃", "⌥", "⌘", "⇧", "<arrow.left>", "<arrow.down>", "<arrow.up>",
                                     "<arrow.right>"])
        XCTAssertEqual(keys.map(\.label), ["Escape", "Tab", "Control", "Option", "Command", "Shift", "Left Arrow",
                                           "Down Arrow", "Up Arrow", "Right Arrow"])
        XCTAssertEqual(keys.map(\.action), [
            .tap(.named(.escape)), .tap(.named(.tab)),
            .modifier(.control), .modifier(.option), .modifier(.command), .modifier(.shift),
            // The arrows by their USB key numbers: drawn keys with a real
            // down and up.
            .hold(usage: 0x50), .hold(usage: 0x51), .hold(usage: 0x52), .hold(usage: 0x4F),
        ])
    }

    func testTheFixedKeysForAnotherComputer() {
        let keys = RemoteBarKeys.fixed(pc: true)
        XCTAssertEqual(names(keys), ["esc", "tab", "control", "option", "windows", "shift", "left", "down", "up", "right"])
        XCTAssertEqual(faces(keys).prefix(6), ["esc", "tab", "ctrl", "alt", "win", "⇧"])
        XCTAssertEqual(keys.map(\.label).prefix(6), ["Escape", "Tab", "Control", "Alt", "Windows", "Shift"])
        XCTAssertEqual(keys.map(\.action).prefix(6), [
            .tap(.named(.escape)), .tap(.named(.tab)),
            .modifier(.control), .modifier(.option), .modifier(.windows), .modifier(.shift),
        ])
        // Command would send Control there, which the bar has already.
        XCTAssertFalse(keys.contains { $0.action == .modifier(.command) })
        XCTAssertEqual(RemoteBarKeys.fixed(pc: true).suffix(4), RemoteBarKeys.fixed(pc: false).suffix(4))
    }

    func testTheShortcutsForAMac() {
        let keys = RemoteBarKeys.shortcuts(pc: false)
        XCTAssertEqual(names(keys), ["s:copy", "s:paste", "s:cut", "s:undo", "s:selectAll", "s:spotlight",
                                     "s:appSwitcher", "s:quit", "s:missionControl", "s:screenshot"])
        XCTAssertEqual(keys.map(\.action), [
            .shortcut(RemoteShortcut([.command], .character("c"))),
            .shortcut(RemoteShortcut([.command], .character("v"))),
            .shortcut(RemoteShortcut([.command], .character("x"))),
            .shortcut(RemoteShortcut([.command], .character("z"))),
            .shortcut(RemoteShortcut([.command], .character("a"))),
            .shortcut(RemoteShortcut([.command], .character(" "))),
            .shortcut(RemoteShortcut([.command], .named(.tab))),
            .shortcut(RemoteShortcut([.command], .character("q"))),
            .shortcut(RemoteShortcut([.control], .named(.upArrow))),
            .shortcut(RemoteShortcut([.command, .shift], .character("5"))),
        ])
        XCTAssertEqual(keys.map(\.label), ["Copy", "Paste", "Cut", "Undo", "Select All", "Spotlight", "App Switcher",
                                           "Quit", "Mission Control", "Screenshot"])
    }

    func testTheShortcutsForAnotherComputer() {
        let keys = RemoteBarKeys.shortcuts(pc: true)
        XCTAssertEqual(names(keys), ["s:copy", "s:paste", "s:cut", "s:undo", "s:selectAll", "s:altTab", "s:altF4",
                                     "s:start", "s:ctrlAltDel", "s:screenshot"])
        XCTAssertEqual(keys.map(\.action), [
            .shortcut(RemoteShortcut([.control], .character("c"))),
            .shortcut(RemoteShortcut([.control], .character("v"))),
            .shortcut(RemoteShortcut([.control], .character("x"))),
            .shortcut(RemoteShortcut([.control], .character("z"))),
            .shortcut(RemoteShortcut([.control], .character("a"))),
            .shortcut(RemoteShortcut([.option], .named(.tab))),
            .shortcut(RemoteShortcut([.option], .named(.f4))),
            .shortcut(RemoteShortcut([.windows], nil)),
            .shortcut(RemoteShortcut([.control, .option], .named(.forwardDelete))),
            .shortcut(RemoteShortcut([.windows, .shift], .character("s"))),
        ])
        for key in keys {
            guard case .shortcut(let shortcut) = key.action else { return XCTFail("\(key.id) is not a shortcut") }
            XCTAssertFalse(shortcut.modifiers.contains(.command), "\(key.id): Command is Control on such a host")
        }
    }

    func testAShortcutsLetterIsASmallOne() {
        // A capital with no Shift down is what makes an X host switch its
        // Caps Lock on.
        for pc in [false, true] {
            for key in RemoteBarKeys.shortcuts(pc: pc) {
                guard case .shortcut(let shortcut) = key.action, case .character(let character)? = shortcut.key else {
                    continue
                }
                XCTAssertEqual(String(character), String(character).lowercased(), key.id)
            }
        }
    }

    func testTheOtherThreeGroupsAreTheSameForEveryHost() {
        XCTAssertEqual(RemoteBarKeys.groups(pc: false).dropFirst().map { $0 }, RemoteBarKeys.groups(pc: true).dropFirst().map { $0 })
        XCTAssertEqual(names(RemoteBarKeys.function), ["fn", "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9"])
        XCTAssertEqual(RemoteBarKeys.function.map(\.action), [
            .modifier(.function), .tap(.named(.f1)), .tap(.named(.f2)), .tap(.named(.f3)), .tap(.named(.f4)),
            .tap(.named(.f5)), .tap(.named(.f6)), .tap(.named(.f7)), .tap(.named(.f8)), .tap(.named(.f9)),
        ])
        XCTAssertEqual(names(RemoteBarKeys.more), ["f10", "f11", "f12", "forwardDelete", "home", "end", "pageUp",
                                                   "pageDown"])
        XCTAssertEqual(RemoteBarKeys.more.map(\.action), [
            .tap(.named(.f10)), .tap(.named(.f11)), .tap(.named(.f12)), .tap(.named(.forwardDelete)),
            .tap(.named(.home)), .tap(.named(.end)), .tap(.named(.pageUp)), .tap(.named(.pageDown)),
        ])
        XCTAssertEqual(names(RemoteBarKeys.keyboard), ["secureTyping", "dictate", "hideKeyboard"])
        XCTAssertEqual(RemoteBarKeys.keyboard.map(\.action), [.secureTyping, .dictate, .hideKeyboard])
        XCTAssertEqual(RemoteBarKeys.keyboard.map(\.label), ["Secure Typing", "Dictate", "Hide Keyboard"])
    }

    func testEveryKeyHasItsOwnIdentifierAndASpokenLabel() {
        for pc in [false, true] {
            let keys = RemoteBarKeys.fixed(pc: pc) + RemoteBarKeys.groups(pc: pc).flatMap { $0 }
            XCTAssertEqual(keys.count, 41)
            XCTAssertEqual(Set(keys.map(\.id)).count, keys.count, "pc \(pc): two keys share an identifier")
            for key in keys {
                XCTAssertFalse(key.label.isEmpty, key.id)
                XCTAssertTrue(key.id.hasPrefix("monitor.key.") || key.id.hasPrefix("monitor.shortcut."), key.id)
                // A face longer than five letters does not fit a key.
                if case .text(let text) = key.face {
                    XCTAssertLessThanOrEqual(text.count, 5, key.id)
                }
            }
        }
    }

    func testAModifiersStateAsItIsSpoken() {
        XCTAssertEqual(RemoteKeyBar.spoken(.off), "off")
        XCTAssertEqual(RemoteKeyBar.spoken(.armed), "on for the next key")
        XCTAssertEqual(RemoteKeyBar.spoken(.locked), "locked")
    }

    // MARK: - The container

    /// The bar's container pinned to the bottom of a view controller that
    /// adds `insets` to its safe area, as wide as `width`.
    private func hostedBar(width: CGFloat, insets: UIEdgeInsets) throws -> (host: RemoteKeyBarHost, layouts: () -> [RemoteBarLayout]) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 500)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
        // What the window itself adds is taken away again, so the insets
        // are exactly the ones asked for.
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        let own = controller.view.safeAreaInsets
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: insets.top - own.top, left: insets.left - own.left,
                                                           bottom: insets.bottom - own.bottom, right: insets.right - own.right)
        let host = RemoteKeyBarHost(content: AnyView(Color.clear))
        var seen: [RemoteBarLayout] = []
        host.onLayout = { seen.append($0) }
        controller.view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
        ])
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        host.layoutIfNeeded()
        return (host, { seen })
    }

    func testTheContainerMakesItsLayoutFromItsWidthLessTheSideInsets() throws {
        // Landscape: 874 points wide, 62 of them unusable at each side.
        let (host, layouts) = try hostedBar(width: 874, insets: UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62))
        XCTAssertEqual(host.safeAreaInsets.left, 62)
        XCTAssertEqual(host.safeAreaInsets.right, 62)
        XCTAssertEqual(host.layout, RemoteBarLayout(width: 750))
        XCTAssertEqual(host.layout.rows, 1)
        XCTAssertEqual(host.layout.pageColumns, 7)
        XCTAssertEqual(layouts().last, RemoteBarLayout(width: 750), "the hosted bar is told")
        XCTAssertEqual(host.frame.height, 52, "a keyboard is under it: no bottom inset")
        XCTAssertEqual(host.frame.width, 874, "the backdrop still runs edge to edge")
    }

    func testTheContainerHasTwoRowsInPortrait() throws {
        let (host, layouts) = try hostedBar(width: 402, insets: .zero)
        XCTAssertEqual(host.layout, RemoteBarLayout(width: 402))
        XCTAssertEqual(host.layout.rows, 2)
        XCTAssertEqual(host.frame.height, 94)
        XCTAssertEqual(layouts(), [], "nothing to tell: two rows is what the hosted bar starts with")
    }

    func testTheContainerGrowsByTheBottomInsetWhenItIsAloneAtTheBottom() throws {
        // A hardware keyboard: no keyboard under the bar, the home
        // indicator's inset below it.
        let (host, _) = try hostedBar(width: 402, insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 0))
        XCTAssertEqual(host.safeAreaInsets.bottom, 34)
        XCTAssertEqual(host.layout.height, 94)
        XCTAssertEqual(host.frame.height, 94 + 34, "the keys stay clear of the home indicator")

        let (landscape, _) = try hostedBar(width: 874, insets: UIEdgeInsets(top: 0, left: 62, bottom: 20, right: 62))
        XCTAssertEqual(landscape.layout.height, 52)
        XCTAssertEqual(landscape.frame.height, 52 + 20)
    }

    func testTheContainerSaysWhereItsTopEdgeIsOnTheScreen() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 500)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        let own = controller.view.safeAreaInsets
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: -own.top, left: -own.left, bottom: -own.bottom,
                                                           right: -own.right)

        let host = RemoteKeyBarHost(content: AnyView(Color.clear))
        var places: [CGFloat?] = []
        host.onPlace = { places.append($0) }
        XCTAssertEqual(places.count, 0, "not in a window: nowhere")
        controller.view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
        ])
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        host.layoutIfNeeded()
        // Two rows, at the bottom of a window 500 points tall.
        XCTAssertEqual(places.last, .some(.some(500 - 94)), "\(places)")

        // The keyboard says it moved: the bar looks again.
        let before = places.count
        NotificationCenter.default.post(name: UIResponder.keyboardDidShowNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertGreaterThan(places.count, before)
        XCTAssertEqual(places.last, .some(.some(500 - 94)))

        host.removeFromSuperview()
        XCTAssertEqual(places.last, .some(nil), "out of its window: nowhere again")
        let after = places.count
        NotificationCenter.default.post(name: UIResponder.keyboardDidShowNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(places.count, after, "and it has stopped listening")
    }

    func testTheContainerLetsItsKeysClick() throws {
        let host = RemoteKeyBarHost(content: AnyView(Color.clear))
        XCTAssertTrue(host.enableInputClicksWhenVisible)
        XCTAssertTrue(host.allowsSelfSizing)
        XCTAssertEqual(host.inputViewStyle, .keyboard)
        XCTAssertEqual(host.accessibilityIdentifier, "monitor.keybar")
    }
}
