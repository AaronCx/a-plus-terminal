import CoreGraphics
import Foundation
import RemoteCore

// The laptop pose's keyboard as data: six rows of keys, each with what is
// drawn on it, how wide it is in key units, and what it does. Pure: no view,
// no session. `RemoteDeckLayout` turns the rows into frames; `RemoteDeckView`
// draws them and calls the session.

/// One key of the drawn keyboard.
struct RemoteDeckKey: Equatable, Identifiable {
    /// What is drawn on the key.
    enum Face: Equatable {
        case text(String)
        /// Two characters as a keyboard prints them: the shifted one above
        /// the plain one.
        case pair(shifted: String, plain: String)
        /// The name of a system symbol.
        case symbol(String)
    }

    enum Action: Equatable {
        /// A real key: down on the host when a finger lands, up when the
        /// last finger on it lifts. Named by its USB key number.
        case key(usage: Int)
        /// A modifier key: a real held key, and a sticky one when it is only
        /// tapped (`VNCMonitorSession.modifierKeyDown`).
        case modifier(usage: Int, RemoteModifier)
        /// A whole combination, sent when the finger lifts inside the key.
        case shortcut(RemoteShortcut)
        /// A sticky modifier that has no key position of its own (the
        /// Windows key): tap, double tap, tap, as on the key bar.
        case sticky(RemoteModifier)
        /// Presents the dictation sheet.
        case dictate
        /// Shows the other page of the top row.
        case switchRow
    }

    /// Which part of its column a key takes: the inverted T of the arrows.
    enum Slot: Equatable {
        case full
        /// Up and Down: one above the other in one key's place.
        case upperHalf, lowerHalf
        /// Left and Right: drawn in the lower half, touched anywhere in the
        /// column, because nothing else is above them.
        case lowCap
    }

    /// Also the key's accessibility identifier.
    var id: String
    var face: Face
    /// What VoiceOver says.
    var label: String
    var action: Action
    /// In key units: one letter key is 1.
    var width: CGFloat = 1
    var slot = Slot.full
    /// What the key shows, and is called, while fn is on. Nil: no change.
    var fnFace: Face?
    var fnLabel: String?

    /// The USB key number of a key that has a real down and up.
    var usage: Int? {
        switch action {
        case .key(let usage), .modifier(let usage, _): return usage
        default: return nil
        }
    }

    /// What a touch on the key is (`RemoteDeckTouches`).
    var touchKind: RemoteDeckTouches.Kind {
        switch action {
        case .key: return .key
        case .modifier: return .modifier
        case .shortcut, .sticky, .dictate, .switchRow: return .action
        }
    }
}

/// Which twelve keys the top row shows between esc and the row switch.
enum RemoteDeckTopRow: Equatable, Sendable {
    /// The key bar's shortcuts, then forward delete (or the Windows key) and
    /// Dictate.
    case shortcuts
    /// F1 to F12.
    case function
}

enum RemoteDeckKeys {
    /// Every row adds up to this many key units.
    static let columns: CGFloat = 14.5
    static let rowCount = 6
    /// The two keys whose look depends on more than their own state.
    static let functionID = id("fn")
    static let capsLockID = id("capsLock")

    /// The keyboard, top row first. `pc` is the monitor's "Command sends
    /// Ctrl": the legends of Control and Option change, and the top row
    /// carries that kind of host's shortcuts and a Windows key.
    static func rows(pc: Bool, topRow: RemoteDeckTopRow) -> [[RemoteDeckKey]] {
        [top(pc: pc, page: topRow), numbers, qwerty, home, lower, bottom(pc: pc)]
    }

    // MARK: Rows

    /// Both pages have the same widths, so turning the page moves no key.
    static func top(pc: Bool, page: RemoteDeckTopRow) -> [RemoteDeckKey] {
        let escape = key("esc", .text("esc"), "Escape", 0x29, width: 1.5)
        let toggle = RemoteDeckKey(id: id("rowSwitch"), face: .text("F1–12"), label: "Function Keys",
                                   action: .switchRow)
        switch page {
        case .function:
            return [escape] + (1...12).map { key("f\($0)", .text("F\($0)"), "F\($0)", 0x3A + $0 - 1) } + [toggle]
        case .shortcuts:
            let shortcuts = RemoteBarKeys.shortcuts(pc: pc).compactMap { bar -> RemoteDeckKey? in
                guard case .shortcut(let shortcut) = bar.action else { return nil }
                let name = bar.id.replacingOccurrences(of: "monitor.shortcut.", with: "")
                return RemoteDeckKey(id: "monitor.deck.shortcut.\(name)", face: face(bar.face), label: bar.label,
                                     action: .shortcut(shortcut))
            }
            // The eleventh place: forward delete for a Mac, whose keyboard
            // has none; the Windows key for any other host, where Command no
            // longer reaches it.
            let eleventh = pc
                ? RemoteDeckKey(id: id("windows"), face: .text("win"), label: "Windows", action: .sticky(.windows))
                : key("forwardDelete", .symbol("delete.right"), "Forward Delete", 0x4C)
            let dictate = RemoteDeckKey(id: id("dictate"), face: .symbol("mic.fill"), label: "Dictate",
                                        action: .dictate)
            return [escape] + shortcuts + [eleventh, dictate, toggle]
        }
    }

    static let numbers: [RemoteDeckKey] = {
        let digits: [(plain: String, shifted: String, usage: Int)] = [
            ("1", "!", 0x1E), ("2", "@", 0x1F), ("3", "#", 0x20), ("4", "$", 0x21), ("5", "%", 0x22),
            ("6", "^", 0x23), ("7", "&", 0x24), ("8", "*", 0x25), ("9", "(", 0x26), ("0", ")", 0x27),
        ]
        var row = [pair("grave", "~", "`", "Grave Accent", 0x35)]
        row += digits.enumerated().map { index, digit in
            pair(digit.plain, digit.shifted, digit.plain, digit.plain, digit.usage).underFn("F\(index + 1)")
        }
        row += [pair("minus", "_", "-", "Minus", 0x2D).underFn("F11"),
                pair("equals", "+", "=", "Equals", 0x2E).underFn("F12"),
                key("delete", .symbol("delete.left"), "Delete", 0x2A, width: 1.5)
                    .underFn(.symbol("delete.right"), "Forward Delete")]
        return row
    }()

    static let qwerty: [RemoteDeckKey] =
        [key("tab", .symbol("arrow.right.to.line"), "Tab", 0x2B, width: 1.5)]
        + letters("qwertyuiop")
        + [pair("leftBracket", "{", "[", "Left Bracket", 0x2F),
           pair("rightBracket", "}", "]", "Right Bracket", 0x30),
           pair("backslash", "|", "\\", "Backslash", 0x31)]

    static let home: [RemoteDeckKey] =
        [key("capsLock", .symbol("capslock"), "Caps Lock", 0x39, width: 1.75)]
        + letters("asdfghjkl")
        + [pair("semicolon", ":", ";", "Semicolon", 0x33),
           pair("quote", "\"", "'", "Apostrophe", 0x34),
           key("return", .symbol("return"), "Return", 0x28, width: 1.75)]

    static let lower: [RemoteDeckKey] =
        [modifier("leftShift", .symbol("shift"), "Left Shift", 0xE1, .shift, width: 2.25)]
        + letters("zxcvbnm")
        + [pair("comma", "<", ",", "Comma", 0x36),
           pair("period", ">", ".", "Period", 0x37),
           pair("slash", "?", "/", "Slash", 0x38),
           modifier("rightShift", .symbol("shift"), "Right Shift", 0xE5, .shift, width: 2.25)]

    static func bottom(pc: Bool) -> [RemoteDeckKey] {
        // On a host with "Command sends Ctrl" the Command keys send Control,
        // as a hardware Command key does there; they keep their legend, and
        // VoiceOver says what they send.
        let sends = pc ? ", sends Control" : ""
        // Symbols, not the characters the key bar draws: at this size the
        // character for Control comes out small and high.
        let control: RemoteDeckKey.Face = pc ? .text("ctrl") : .symbol("control")
        let option: RemoteDeckKey.Face = pc ? .text("alt") : .symbol("option")
        return [
            modifier("fn", .text("fn"), "Function", RemoteKeyPress.functionKeyUsage, .function),
            modifier("control", control, "Control", 0xE0, .control),
            modifier("leftOption", option, pc ? "Left Alt" : "Left Option", 0xE2, .option),
            modifier("leftCommand", .symbol("command"), "Left Command" + sends, 0xE3, .command, width: 1.25),
            key("space", .text(""), "Space", 0x2C, width: 5),
            modifier("rightCommand", .symbol("command"), "Right Command" + sends, 0xE7, .command, width: 1.25),
            modifier("rightOption", option, pc ? "Right Alt" : "Right Option", 0xE6, .option),
            key("left", .symbol("arrow.left"), "Left Arrow", 0x50).underFn(.text("home"), "Home").placed(.lowCap),
            // Up before Down: the layout puts the second half under the first.
            key("up", .symbol("arrow.up"), "Up Arrow", 0x52).underFn(.text("pgup"), "Page Up").placed(.upperHalf),
            key("down", .symbol("arrow.down"), "Down Arrow", 0x51).underFn(.text("pgdn"), "Page Down").placed(.lowerHalf),
            key("right", .symbol("arrow.right"), "Right Arrow", 0x4F).underFn(.text("end"), "End").placed(.lowCap),
        ]
    }

    // MARK: Builders

    private static func id(_ name: String) -> String { "monitor.deck.key.\(name)" }

    private static func key(_ name: String, _ face: RemoteDeckKey.Face, _ label: String, _ usage: Int,
                            width: CGFloat = 1) -> RemoteDeckKey {
        RemoteDeckKey(id: id(name), face: face, label: label, action: .key(usage: usage), width: width)
    }

    private static func modifier(_ name: String, _ face: RemoteDeckKey.Face, _ label: String, _ usage: Int,
                                 _ modifier: RemoteModifier, width: CGFloat = 1) -> RemoteDeckKey {
        RemoteDeckKey(id: id(name), face: face, label: label, action: .modifier(usage: usage, modifier), width: width)
    }

    private static func pair(_ name: String, _ shifted: String, _ plain: String, _ label: String,
                             _ usage: Int) -> RemoteDeckKey {
        key(name, .pair(shifted: shifted, plain: plain), label, usage)
    }

    /// Letter keys by US position: the key number of "a" is 0x04, and the
    /// others follow the alphabet.
    private static func letters(_ row: String) -> [RemoteDeckKey] {
        row.unicodeScalars.map { scalar in
            let letter = String(scalar)
            return key(letter, .text(letter.uppercased()), letter.uppercased(), 0x04 + Int(scalar.value) - 0x61)
        }
    }

    private static func face(_ face: RemoteBarKey.Face) -> RemoteDeckKey.Face {
        switch face {
        case .text(let text): return .text(text)
        case .symbol(let name): return .symbol(name)
        }
    }
}

private extension RemoteDeckKey {
    func underFn(_ face: Face, _ label: String) -> RemoteDeckKey {
        var key = self
        key.fnFace = face
        key.fnLabel = label
        return key
    }

    func underFn(_ name: String) -> RemoteDeckKey { underFn(.text(name), name) }

    func placed(_ slot: Slot) -> RemoteDeckKey {
        var key = self
        key.slot = slot
        return key
    }
}
