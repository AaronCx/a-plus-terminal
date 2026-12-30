import XCTest
@testable import aPlusTerminal

/// Which keys the strip of the terminal's key bar has for what is stored,
/// and what is stored for them.
final class TerminalKeyBarSettingsTests: XCTestCase {
    private let suite = "TerminalKeyBarSettingsTests"
    private let key = "keyBarItems"
    private var defaults: UserDefaults!

    /// The bar as it was before the ten keys that are always there. Written
    /// out here, and not taken from the app, because phones have it stored.
    private let oldDefault = ["esc", "tab", "ctrl", "prefix", "up", "down", "left", "right", "pipe", "tilde", "dash",
                              "paste", "attach"]
    private let newDefault = ["prefix", "ctrlC", "ctrlD", "pipe", "tilde", "dash", "slash", "paste", "home", "end",
                              "pageUp", "pageDown"]

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func strip(stored: Any?) -> [String] {
        defaults.set(stored, forKey: key)
        return AppSettings(defaults: defaults).keyBarItems.map(\.rawValue)
    }

    func testNothingStoredIsTheDefault() {
        XCTAssertEqual(strip(stored: nil), newDefault)
        XCTAssertNil(defaults.object(forKey: key), "reading stores nothing")
    }

    func testTheOldDefaultCountsAsNeverChanged() {
        XCTAssertEqual(strip(stored: oldDefault), newDefault)
    }

    /// Any other list is a choice, and is kept, less what is always there.
    func testAChangedBarKeepsItsKeysInTheirOrder() {
        let changed: [(name: String, stored: [String], strip: [String])] = [
            ("fixed keys in another order",
             ["tab", "esc", "ctrl", "prefix", "up", "down", "left", "right", "pipe", "tilde", "dash", "paste", "attach"],
             ["prefix", "pipe", "tilde", "dash", "paste"]),
            ("the user's own order",
             ["paste", "esc", "tab", "dash", "ctrl", "prefix", "up", "down", "left", "right", "tilde", "pipe", "attach"],
             ["paste", "dash", "prefix", "tilde", "pipe"]),
            ("one key less",
             ["esc", "tab", "ctrl", "prefix", "up", "down", "left", "right", "pipe", "dash", "paste", "attach"],
             ["prefix", "pipe", "dash", "paste"]),
            ("a fixed key less",
             ["tab", "ctrl", "prefix", "up", "down", "left", "right", "pipe", "tilde", "dash", "paste", "attach"],
             ["prefix", "pipe", "tilde", "dash", "paste"]),
            ("keys more",
             oldDefault + ["ctrlC", "pageDown"],
             ["prefix", "pipe", "tilde", "dash", "paste", "ctrlC", "pageDown"]),
            ("nothing but fixed keys", ["esc", "up", "down", "attach"], []),
            ("a name that no build knows", ["esc", "laser", "slash"], ["slash"]),
        ]
        for bar in changed {
            XCTAssertEqual(strip(stored: bar.stored), bar.strip, bar.name)
        }
    }

    /// As before: a list in which nothing is left to read.
    func testAListWithoutAKnownKeyIsTheDefault() {
        XCTAssertEqual(strip(stored: [String]()), newDefault)
        XCTAssertEqual(strip(stored: ["laser", "warp"]), newDefault)
        XCTAssertEqual(strip(stored: "esc"), newDefault, "not a list")
    }

    func testAChangeIsThereAfterARestart() {
        for chosen: [KeyBarItem] in [[.paste, .prefix], [.pipe], [], [.prefix, .pipe, .tilde, .dash, .paste],
                                      KeyBarItem.defaultItems] {
            AppSettings(defaults: defaults).keyBarItems = chosen
            XCTAssertEqual(AppSettings(defaults: defaults).keyBarItems, chosen)
        }
    }

    /// An earlier build reads the same list as its whole bar: without these
    /// it would have no esc and no arrows.
    func testWhatIsStoredIsTheWholeBar() {
        AppSettings(defaults: defaults).keyBarItems = [.slash]
        XCTAssertEqual(defaults.stringArray(forKey: key),
                       ["esc", "tab", "ctrl", "left", "down", "up", "right", "attach", "slash"])
    }
}
