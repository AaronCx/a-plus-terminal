import CoreGraphics
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The laptop pose's keyboard as data (`RemoteDeckKeys`): its rows, its key
/// numbers, and that it is the keyboard the hand-written caps table describes
/// (`MonitorDeckCaps`). What each cap sends is K5's and I1's, through the
/// session. Group K.
final class RemoteDeckKeysTests: XCTestCase {
    private let pages: [(pc: Bool, page: RemoteDeckTopRow)] = [
        (false, .shortcuts), (false, .function), (true, .shortcuts), (true, .function),
    ]

    private func name(_ pc: Bool, _ page: RemoteDeckTopRow) -> String {
        "\(pc ? "a PC" : "a Mac"), \(page)"
    }

    /// K1. Six rows, every one of them 14.5 units wide, 78 keys. Up and Down
    /// share one column: the upper half takes no width of its own.
    func testEveryRowAddsUpToFourteenAndAHalfUnitsAndThereAre78Keys() {
        for (pc, page) in pages {
            let rows = RemoteDeckKeys.rows(pc: pc, topRow: page)
            XCTAssertEqual(rows.count, RemoteDeckKeys.rowCount, name(pc, page))
            XCTAssertEqual(rows.map(\.count), [14, 14, 14, 13, 12, 11], name(pc, page))
            XCTAssertEqual(rows.joined().count, 78, name(pc, page))
            for (index, row) in rows.enumerated() {
                let units = row.filter { $0.slot != .upperHalf }.reduce(CGFloat(0)) { $0 + $1.width }
                XCTAssertEqual(units, RemoteDeckKeys.columns, accuracy: 1e-9, "\(name(pc, page)), row \(index)")
            }
        }
        XCTAssertEqual(RemoteDeckKeys.columns, 14.5)
        let bottom = RemoteDeckKeys.bottom(pc: false)
        XCTAssertEqual(bottom.map(\.slot), [.full, .full, .full, .full, .full, .full, .full,
                                            .lowCap, .upperHalf, .lowerHalf, .lowCap], "the inverted T")
    }

    /// K2. On a page every identifier and every key number is there once: two
    /// drawn keys with one number would be one key to the engine.
    func testEveryIdentifierAndKeyNumberIsOnAPageOnce() {
        for (pc, page) in pages {
            let keys = Array(RemoteDeckKeys.rows(pc: pc, topRow: page).joined())
            XCTAssertEqual(Set(keys.map(\.id)).count, keys.count, name(pc, page))
            let usages = keys.compactMap(\.usage)
            XCTAssertEqual(Set(usages).count, usages.count, name(pc, page))
            XCTAssertTrue(keys.allSatisfy { $0.id.hasPrefix("monitor.deck.key.") || $0.id.hasPrefix("monitor.deck.shortcut.") },
                          name(pc, page))
        }
        let fn = RemoteDeckKeys.bottom(pc: false)[0]
        XCTAssertEqual(fn.id, RemoteDeckKeys.functionID)
        XCTAssertEqual(fn.action, .modifier(usage: RemoteKeyPress.functionKeyUsage, .function))
        XCTAssertEqual(RemoteDeckKeys.home[0].id, RemoteDeckKeys.capsLockID)
        XCTAssertEqual(RemoteDeckKeys.home[0].usage, 0x39)
    }

    /// K3. The keys are the caps table's, in its order, on both pages and for
    /// both kinds of host. Two tables written apart that agree are the test.
    func testTheKeysAreTheCapsTableInItsOrder() {
        for (pc, page) in pages {
            let ours = RemoteDeckKeys.rows(pc: pc, topRow: page).map { row in
                row.map { String($0.id.dropFirst("monitor.deck.".count)) }
            }
            let table = MonitorDeckCaps.rows(pc: pc, functionPage: page == .function).map { $0.map(\.id) }
            XCTAssertEqual(ours, table, name(pc, page))
            // What kind of touch each key is agrees with the table's marks.
            let caps = Array(MonitorDeckCaps.rows(pc: pc, functionPage: page == .function).joined())
            for (key, cap) in zip(RemoteDeckKeys.rows(pc: pc, topRow: page).joined(), caps) {
                XCTAssertEqual(key.touchKind == .modifier, cap.isModifier, "\(cap.id), \(name(pc, page))")
            }
        }
    }

    /// K4. The top row: esc, the key bar's ten shortcuts in its order, then
    /// forward Delete or the Windows key, Dictate and the row switch; or F1
    /// to F12. Both pages have the same widths. And what a PC changes,
    /// spelled out.
    func testTheTopRowsPagesAndWhatAPCChanges() {
        for pc in [false, true] {
            let shortcuts = RemoteDeckKeys.top(pc: pc, page: .shortcuts)
            let function = RemoteDeckKeys.top(pc: pc, page: .function)
            XCTAssertEqual(shortcuts.map(\.width), function.map(\.width), "turning the page moves no key")
            XCTAssertEqual(shortcuts.map(\.width), [1.5] + Array(repeating: 1, count: 13))
            let bar = RemoteBarKeys.shortcuts(pc: pc)
            XCTAssertEqual(bar.count, 10, "the key bar's ten")
            XCTAssertEqual(shortcuts[1...10].map(\.label), bar.map(\.label), "the key bar's own, in its order")
            for (key, barKey) in zip(shortcuts[1...10], bar) {
                guard case .shortcut(let combination) = barKey.action else { return XCTFail("\(barKey.id) is no shortcut") }
                XCTAssertEqual(key.action, .shortcut(combination), key.id)
                XCTAssertEqual(key.id, barKey.id.replacingOccurrences(of: "monitor.shortcut.", with: "monitor.deck.shortcut."))
            }
            XCTAssertEqual(shortcuts[0].action, .key(usage: 0x29))
            XCTAssertEqual(shortcuts[12].action, .dictate)
            XCTAssertEqual(shortcuts[13].action, .switchRow)
            XCTAssertEqual(function[0].action, .key(usage: 0x29))
            XCTAssertEqual(function[1...12].map(\.usage), (0x3A...0x45).map { Optional($0) }, "F1 to F12")
            XCTAssertEqual(function[1...12].map(\.label), (1...12).map { "F\($0)" })
            XCTAssertEqual(function[13].action, .switchRow)
        }

        // A Mac: forward Delete in the twelfth place, the symbols of Control
        // and Option, and Command keys that say nothing more.
        let mac = RemoteDeckKeys.bottom(pc: false)
        XCTAssertEqual(RemoteDeckKeys.top(pc: false, page: .shortcuts)[11].action, .key(usage: 0x4C))
        XCTAssertEqual(mac.map(\.face)[1...3], [.symbol("control"), .symbol("option"), .symbol("command")])
        XCTAssertEqual(mac.map(\.label), ["Function", "Control", "Left Option", "Left Command", "Space",
                                          "Right Command", "Right Option",
                                          "Left Arrow", "Up Arrow", "Down Arrow", "Right Arrow"])
        // A PC: the Windows key, sticky, in that place; Control and Option
        // read ctrl and alt; the Command keys keep their sign and say what
        // they send. The rows below the top are otherwise the same.
        let pc = RemoteDeckKeys.bottom(pc: true)
        let windows = RemoteDeckKeys.top(pc: true, page: .shortcuts)[11]
        XCTAssertEqual(windows.id, "monitor.deck.key.windows")
        XCTAssertEqual(windows.action, .sticky(.windows))
        XCTAssertEqual(windows.touchKind, .action)
        XCTAssertEqual(pc.map(\.face)[1...3], [.text("ctrl"), .text("alt"), .symbol("command")])
        XCTAssertEqual(pc.map(\.label), ["Function", "Control", "Left Alt", "Left Command, sends Control", "Space",
                                         "Right Command, sends Control", "Right Alt",
                                         "Left Arrow", "Up Arrow", "Down Arrow", "Right Arrow"])
        XCTAssertEqual(pc.map(\.action), mac.map(\.action), "the same keys")
        XCTAssertEqual(pc.map(\.width), [1, 1, 1, 1.25, 5, 1.25, 1, 1, 1, 1, 1])
    }

    // MARK: K5, the legends against the engine

    /// The keysyms legends that are words or symbols promise, written by hand
    /// from RFC 6143's key table: not read from the engine's tables.
    private static let wordLegends: [String: UInt32] = [
        "esc": 0xFF1B, "home": 0xFF50, "end": 0xFF57, "pgup": 0xFF55, "pgdn": 0xFF56,
    ]
    private static let symbolLegends: [String: UInt32] = [
        "delete.left": 0xFF08, "delete.right": 0xFFFF, "arrow.right.to.line": 0xFF09, "return": 0xFF0D,
        "arrow.left": 0xFF51, "arrow.up": 0xFF52, "arrow.down": 0xFF54, "arrow.right": 0xFF53,
    ]

    /// What a key drawn with `face` has to send: the shifted character of a
    /// pair or the capital of a letter under Shift, the plain one otherwise;
    /// a word's or a symbol's key whatever the modifiers. Empty: nothing
    /// (Caps Lock). Zero: a legend this table does not know, which fails.
    private static func promised(by face: RemoteDeckKey.Face, shifted: Bool) -> [UInt32] {
        switch face {
        case .pair(let upper, let lower):
            return (shifted ? upper : lower).unicodeScalars.map(\.value)
        case .text(let text):
            if text.isEmpty { return [0x20] }
            if let word = wordLegends[text] { return [word] }
            if text.hasPrefix("F"), let number = UInt32(text.dropFirst()) { return [0xFFBE + number - 1] }
            // A letter, drawn as a capital.
            return (shifted ? text.uppercased() : text.lowercased()).unicodeScalars.map(\.value)
        case .symbol(let name):
            if name == "capslock" { return [] }
            return [symbolLegends[name] ?? 0]
        }
    }

    /// K5. Every legend agrees with what the engine makes of its key, through
    /// a real session: plain, under a held Shift, and under a held fn, where
    /// a key shows its fn legend (or its own, where fn changes nothing).
    /// Every key that has a real down and up, on both pages, for both kinds
    /// of host. The keysyms of modifiers held around a key are left out.
    @MainActor
    func testK5EveryLegendAgreesWithWhatTheEngineMakesOfTheKey() {
        typealias Held = (usage: Int, modifier: RemoteModifier)
        let cases: [(under: String, held: Held?)] = [
            ("plain", nil),
            ("Shift", (usage: 0xE1, modifier: .shift)),
            ("fn", (usage: RemoteKeyPress.functionKeyUsage, modifier: .function)),
        ]
        var checked = 0
        for (pc, page) in pages {
            let keys = RemoteDeckKeys.rows(pc: pc, topRow: page).joined().filter { $0.usage != nil && $0.touchKind == .key }
            for (under, held) in cases {
                let deck = DeckBench(pc: pc)
                defer { deck.close() }
                if let held {
                    deck.session.modifierKeyDown(RemoteKeyPress(source: .drawn, usage: held.usage), held.modifier)
                    deck.run(0.35)
                }
                for key in keys {
                    guard let usage = key.usage else { continue }
                    _ = deck.take()
                    deck.session.keyDown(RemoteKeyPress(source: .drawn, usage: usage))
                    deck.session.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage))
                    let sent = deck.backend.events.compactMap { event -> UInt32? in
                        guard case .key(let keysym, true) = event, !(0xFFE1...0xFFEE).contains(keysym.rawValue) else { return nil }
                        return keysym.rawValue
                    }
                    let face = under == "fn" ? key.fnFace ?? key.face : key.face
                    let wanted = Self.promised(by: face, shifted: under == "Shift")
                    XCTAssertEqual(sent, wanted, "\(key.id) \(under), \(name(pc, page)): the legend is \(face)")
                    if key.id == RemoteDeckKeys.capsLockID {
                        // Back off, so that what follows is as the legends say.
                        deck.session.keyDown(RemoteKeyPress(source: .drawn, usage: usage))
                        deck.session.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage))
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 700)
    }
}
