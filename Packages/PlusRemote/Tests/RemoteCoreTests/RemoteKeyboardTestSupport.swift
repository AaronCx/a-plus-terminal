import XCTest
@testable import RemoteCore

/// A list of key events as one line of text, so that a test vector is one
/// string: `"Shift_L↓ A↓ A↑ Shift_L↑"`. An empty list is the empty string.
///
/// A named key is its name. A printable ASCII character other than a space
/// is itself. Everything else is its keysym in hexadecimal: `0x20` for a
/// space, `0xE9` for "é", `0x0100017C` for a Unicode keysym, `0xFFFF` for
/// the forward delete key.
func keyText(_ events: [RemoteKeyEvent]) -> String {
    events.map { keyName($0.keysym) + ($0.down ? "↓" : "↑") }.joined(separator: " ")
}

func keyName(_ keysym: RemoteKeysym) -> String {
    let names: [UInt32: String] = [
        0xFFE1: "Shift_L", 0xFFE2: "Shift_R", 0xFFE3: "Control_L", 0xFFE4: "Control_R",
        0xFFE9: "Alt_L", 0xFFEA: "Alt_R", 0xFFEB: "Super_L", 0xFFEC: "Super_R",
        0xFF08: "BackSpace", 0xFF09: "Tab", 0xFF0D: "Return", 0xFF1B: "Escape", 0xFF63: "Insert",
        0xFF50: "Home", 0xFF57: "End", 0xFF55: "PageUp", 0xFF56: "PageDown",
        0xFF51: "Left", 0xFF52: "Up", 0xFF53: "Right", 0xFF54: "Down",
    ]
    let value = keysym.rawValue
    if let name = names[value] { return name }
    if (0xFFBE...0xFFC9).contains(value) { return "F\(value - 0xFFBE + 1)" }
    if (0x21...0x7E).contains(value), let scalar = Unicode.Scalar(value) { return String(Character(scalar)) }
    let digits = String(value, radix: 16, uppercase: true)
    let width = value >= 0x0100_0000 ? 8 : 2
    return "0x" + String(repeating: "0", count: max(0, width - digits.count)) + digits
}

/// A key of a hardware keyboard going down, as the system would report it.
func hardwareKey(
    _ usage: Int, _ characters: String = "", _ charactersIgnoringModifiers: String = "",
    _ modifiers: RemoteModifierFlags = []
) -> RemoteKeyPress {
    RemoteKeyPress(
        source: .hardware, usage: usage, characters: characters,
        charactersIgnoringModifiers: charactersIgnoringModifiers, modifiers: modifiers
    )
}

/// A key an app drew: a position and nothing else.
func drawnKey(_ usage: Int) -> RemoteKeyPress {
    RemoteKeyPress(source: .drawn, usage: usage)
}

/// Drives one `RemoteKeyboard` and answers in text. Every test of the
/// keyboard goes through it, so a vector reads as the calls it names.
class RemoteKeyboardTestCase: XCTestCase {
    var keyboard = RemoteKeyboard()

    override func setUp() {
        super.setUp()
        keyboard = RemoteKeyboard()
    }

    /// A new keyboard with one thing changed in its configuration.
    func configure(_ change: (inout RemoteKeyboard.Configuration) -> Void) {
        var configuration = RemoteKeyboard.Configuration()
        change(&configuration)
        keyboard = RemoteKeyboard(configuration: configuration)
    }

    func insert(_ text: String, at time: TimeInterval = 0) -> String {
        keyText(keyboard.insertText(text, at: time))
    }

    func tap(_ key: RemoteKey, at time: TimeInterval = 0) -> String {
        keyText(keyboard.tap(key, at: time))
    }

    func tapModifier(_ modifier: RemoteModifier, at time: TimeInterval = 0) -> String {
        keyText(keyboard.tapModifier(modifier, at: time))
    }

    func keyDown(_ press: RemoteKeyPress, at time: TimeInterval = 0) -> String {
        keyText(keyboard.keyDown(press, at: time))
    }

    /// A hardware key coming up.
    func keyUp(_ usage: Int, at time: TimeInterval = 0) -> String {
        keyText(keyboard.keyUp(RemoteKeyPress.ID(source: .hardware, usage: usage), at: time))
    }

    /// A drawn key coming up.
    func drawnKeyUp(_ usage: Int, at time: TimeInterval = 0) -> String {
        keyText(keyboard.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage), at: time))
    }

    func perform(_ modifiers: [RemoteModifier], _ key: RemoteKey?, at time: TimeInterval = 0) -> String {
        keyText(keyboard.perform(RemoteShortcut(modifiers, key), at: time))
    }

    func advance(to time: TimeInterval) -> String {
        keyText(keyboard.advance(to: time))
    }

    /// Two taps within the double-tap window: the modifier is locked.
    /// Returns what the second tap sent.
    func lock(_ modifier: RemoteModifier, at time: TimeInterval = 0) -> String {
        XCTAssertEqual(tapModifier(modifier, at: time), "", "the first tap only arms")
        let sent = tapModifier(modifier, at: time + 0.2)
        XCTAssertEqual(keyboard.state(of: modifier), .locked)
        return sent
    }

    /// What a new keyboard sends for one inserted string at time 0.
    func typed(_ text: String) -> String {
        var fresh = RemoteKeyboard()
        return keyText(fresh.insertText(text, at: 0))
    }

    /// The keysyms that are down, by name.
    var held: String {
        keyboard.heldKeysyms.map(keyName).joined(separator: " ")
    }
}
