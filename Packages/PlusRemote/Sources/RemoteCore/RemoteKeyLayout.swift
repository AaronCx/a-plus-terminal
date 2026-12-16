import Foundation

// Two tables and one rule, all internal. Nothing here keeps state.
//
// Where the tables come from: the USB HID usage numbers and the two
// characters printed on each key of a US keyboard are the comments of
// Apple's own header for hardware key codes (UIKit's UIKeyConstants.h in the
// iOS SDK: "1 or !", "- or _", "[ or {" and so on). No other source was used.
// For one key the header gives the two characters without their order
// ("Grave Accent and Tilde"): that the tilde is the shifted one is our
// reading, from every US keyboard we have typed on.

enum RemoteKeyLayout {
    /// The pairs of a US keyboard: the character a key types, and the one it
    /// types with Shift. Letters are not listed: their pairs are their cases.
    static let shiftPairs: [(plain: Character, shifted: Character)] = [
        ("1", "!"), ("2", "@"), ("3", "#"), ("4", "$"), ("5", "%"),
        ("6", "^"), ("7", "&"), ("8", "*"), ("9", "("), ("0", ")"),
        ("-", "_"), ("=", "+"), ("[", "{"), ("]", "}"), ("\\", "|"),
        (";", ":"), ("'", "\""), ("`", "~"), (",", "<"), (".", ">"), ("/", "?"),
    ]

    private static let shiftedByPlain: [Character: Character] =
        Dictionary(uniqueKeysWithValues: shiftPairs.map { ($0.plain, $0.shifted) })
    private static let shiftedSymbols: Set<Character> = Set(shiftPairs.map(\.shifted))

    /// Whether a real keyboard holds Shift for this character.
    enum ShiftLevel: Equatable {
        /// Typed with Shift down: a capital letter, or a symbol from the
        /// shifted half of a US key.
        case shifted
        /// Typed with Shift up: a small letter, a digit, or a symbol from the
        /// plain half of a US key.
        case plain
        /// Shift makes no difference: a space, a character with no case
        /// outside ASCII, an emoji.
        case none
    }

    static func shiftLevel(of character: Character) -> ShiftLevel {
        if shiftedSymbols.contains(character) { return .shifted }
        if shiftedByPlain[character] != nil { return .plain }
        if character.isUppercase, character.lowercased() != String(character) { return .shifted }
        if character.isLowercase, character.uppercased() != String(character) { return .plain }
        return .none
    }

    /// The character the same key types with Shift: the US pair, or the
    /// capital of a small letter when that capital is one character (it is
    /// not for "ß"). Anything else is returned as it is.
    static func shifted(_ character: Character) -> Character {
        if let symbol = shiftedByPlain[character] { return symbol }
        if character.isLowercase {
            let upper = character.uppercased()
            if upper.count == 1, let only = upper.first { return only }
        }
        return character
    }

    /// The capital of a small letter (Caps Lock), under the same rule.
    static func capital(_ character: Character) -> Character {
        guard character.isLowercase else { return character }
        let upper = character.uppercased()
        if upper.count == 1, let only = upper.first { return only }
        return character
    }

    /// The small letter of a capital, when that is one character. Anything
    /// else is returned as it is.
    static func small(_ character: Character) -> Character {
        guard character.isUppercase else { return character }
        let lower = character.lowercased()
        if lower.count == 1, let only = lower.first { return only }
        return character
    }

    /// The letter an accented letter is made of: "e" for "é". Anything that
    /// is not one letter with marks on it is returned as it is.
    static func withoutAccent(_ character: Character) -> Character {
        let scalars = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
        guard scalars.count > 1, let first = scalars.first, first.properties.isAlphabetic else { return character }
        return Character(first)
    }

    /// A letter of a script that is not Latin (Cyrillic, Greek, Hebrew and
    /// so on). The Latin letters, with and without marks, are the letters
    /// below U+0250 and those of U+1E00 to U+1EFF.
    static func isLetterOutsideLatin(_ character: Character) -> Bool {
        guard character.isLetter, let first = character.unicodeScalars.first else { return false }
        switch first.value {
        case ..<0x250, 0x1E00...0x1EFF: return false
        default: return true
        }
    }

    // MARK: Hardware key positions (USB HID usage numbers)

    /// Keys with a name: the same on every layout.
    static func namedKey(forUsage usage: Int) -> RemoteNamedKey? {
        switch usage {
        case 0x28, 0x58: return .return          // Return, keypad Enter
        case 0x29: return .escape
        case 0x2A: return .backspace
        case 0x2B: return .tab
        case 0x3A...0x45: return functionKeys[usage - 0x3A]
        case 0x49: return .insert
        case 0x4A: return .home
        case 0x4B: return .pageUp
        case 0x4C: return .forwardDelete
        case 0x4D: return .end
        case 0x4E: return .pageDown
        case 0x4F: return .rightArrow
        case 0x50: return .leftArrow
        case 0x51: return .downArrow
        case 0x52: return .upArrow
        default: return nil
        }
    }

    static let functionKeys: [RemoteNamedKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]

    /// The modifier a key is, and whether it is the right-hand one.
    static func modifier(forUsage usage: Int) -> (modifier: RemoteModifier, right: Bool)? {
        switch usage {
        case 0xE0: return (.control, false)
        case 0xE1: return (.shift, false)
        case 0xE2: return (.option, false)
        case 0xE3: return (.command, false)
        case 0xE4: return (.control, true)
        case 0xE5: return (.shift, true)
        case 0xE6: return (.option, true)
        case 0xE7: return (.command, true)
        // A drawn fn key. It has no keysym, so nothing is sent for it.
        case RemoteKeyPress.functionKeyUsage: return (.function, false)
        default: return nil
        }
    }

    static let capsLockUsage = 0x39

    /// The character a US keyboard has at this position, without Shift. Used
    /// for a key an app drew, and for a hardware key in a shortcut when the
    /// system reported no usable character. Nil for every other key.
    static func plainCharacter(forUsage usage: Int) -> Character? {
        switch usage {
        case 0x04...0x1D: return Character(Unicode.Scalar(UInt8(0x61 + usage - 0x04)))   // a to z
        case 0x1E...0x26: return Character(Unicode.Scalar(UInt8(0x31 + usage - 0x1E)))   // 1 to 9
        case 0x27: return "0"
        case 0x2C: return " "
        case 0x2D: return "-"
        case 0x2E: return "="
        case 0x2F: return "["
        case 0x30: return "]"
        case 0x31: return "\\"
        case 0x33: return ";"
        case 0x34: return "'"
        case 0x35: return "`"
        case 0x36: return ","
        case 0x37: return "."
        case 0x38: return "/"
        case 0x54: return "/"   // keypad
        case 0x55: return "*"
        case 0x56: return "-"
        case 0x57: return "+"
        case 0x59...0x61: return Character(Unicode.Scalar(UInt8(0x31 + usage - 0x59)))   // keypad 1 to 9
        case 0x62: return "0"
        case 0x63: return "."
        case 0x67: return "="
        default: return nil
        }
    }

    /// What a key means while fn is on. Our own choice, after the fn layer
    /// of compact Apple keyboards; nothing is sent for fn itself.
    static func functionLayer(_ key: RemoteNamedKey) -> RemoteNamedKey {
        switch key {
        case .leftArrow: return .home
        case .rightArrow: return .end
        case .upArrow: return .pageUp
        case .downArrow: return .pageDown
        case .backspace: return .forwardDelete
        default: return key
        }
    }

    /// The top row of digits as F1 to F12 while fn is on (drawn and hardware
    /// keys only).
    static func functionLayerKey(forUsage usage: Int) -> RemoteNamedKey? {
        switch usage {
        case 0x1E...0x27: return functionKeys[usage - 0x1E]   // 1 to 0: F1 to F10
        case 0x2D: return .f11
        case 0x2E: return .f12
        default: return nil
        }
    }

    // MARK: A character as key presses

    /// The keys that type one character.
    struct Stroke: Equatable, Sendable {
        var keysyms: [RemoteKeysym]
        /// True: Shift must be down around the keys. False: it must be up.
        /// Nil: leave it as it is.
        var wantShift: Bool?
    }

    /// The stroke for `character`, or nil when it cannot be typed (a control
    /// character). A line break is the Return key and a tab the Tab key. A
    /// line break is every character the standard library calls a newline:
    /// LF, the vertical tab U+000B, the form feed U+000C, CR, CR LF, U+0085,
    /// U+2028 and U+2029. A
    /// character of several Unicode scalars (most emoji with a modifier, a
    /// letter with a combining mark that has no single form) is one key per
    /// scalar, in order, under the Shift the whole character asks for.
    static func stroke(for character: Character) -> Stroke? {
        if character.isNewline { return Stroke(keysyms: [.return], wantShift: nil) }
        if character == "\t" { return Stroke(keysyms: [.tab], wantShift: nil) }
        let scalars = String(character).precomposedStringWithCanonicalMapping.unicodeScalars
        let keysyms = scalars.compactMap { RemoteKeysym(typing: $0) }
        guard !keysyms.isEmpty else { return nil }
        switch shiftLevel(of: character) {
        case .shifted: return Stroke(keysyms: keysyms, wantShift: true)
        case .plain: return Stroke(keysyms: keysyms, wantShift: false)
        case .none: return Stroke(keysyms: keysyms, wantShift: nil)
        }
    }

    /// Whether a string a hardware key reported is one character that can be
    /// typed: not empty, not a name such as the system uses for arrow keys,
    /// no control character, nothing from the private use area.
    static func typeable(_ reported: String) -> Character? {
        guard reported.count == 1, let character = reported.first else { return nil }
        for scalar in character.unicodeScalars {
            switch scalar.value {
            case 0..<0x20, 0x7F...0x9F, 0xE000...0xF8FF: return nil
            default: continue
            }
        }
        return character
    }
}
