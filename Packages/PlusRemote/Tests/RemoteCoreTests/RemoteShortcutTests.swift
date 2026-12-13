import XCTest
@testable import RemoteCore

/// A whole key combination sent as one action: the modifiers down in order,
/// the key pressed and released, the modifiers up in reverse. Group C.
final class RemoteShortcutTests: RemoteKeyboardTestCase {
    /// C1.
    func testCommandAndALetter() {
        XCTAssertEqual(perform([.command], .character("c")), "Super_L↓ c↓ c↑ Super_L↑")
        XCTAssertEqual(held, "")
    }

    /// C2. The key agrees with the shortcut's own Shift: "5" becomes "%".
    func testCommandShiftAndADigitSendsTheShiftedCharacter() {
        XCTAssertEqual(
            perform([.command, .shift], .character("5")),
            "Super_L↓ Shift_L↓ %↓ %↑ Shift_L↑ Super_L↑"
        )
    }

    /// C3. Control, Alt and forward Delete: the three downs, then the ups.
    func testControlAltDelete() {
        XCTAssertEqual(
            perform([.control, .option], .named(.forwardDelete)),
            "Control_L↓ Alt_L↓ 0xFFFF↓ 0xFFFF↑ Alt_L↑ Control_L↑"
        )
    }

    /// C4. The Windows key is always Super, with a key and on its own.
    func testTheWindowsKey() {
        XCTAssertEqual(perform([.windows], .character("d")), "Super_L↓ d↓ d↑ Super_L↑")
        XCTAssertEqual(perform([.windows], nil), "Super_L↓ Super_L↑")
        // Also when Command sends Control.
        configure { $0.commandSendsControl = true }
        XCTAssertEqual(perform([.windows], .character("d")), "Super_L↓ d↓ d↑ Super_L↑")
        XCTAssertEqual(perform([.command], .character("c")), "Control_L↓ c↓ c↑ Control_L↑")
    }

    /// C5. No modifier at all, and backward tab.
    func testTabAndBackwardTab() {
        XCTAssertEqual(perform([], .named(.tab)), "Tab↓ Tab↑")
        XCTAssertEqual(perform([.shift], .named(.tab)), "Shift_L↓ Tab↓ Tab↑ Shift_L↑")
    }

    /// C6.
    func testCommandAndASpace() {
        XCTAssertEqual(perform([.command], .character(" ")), "Super_L↓ 0x20↓ 0x20↑ Super_L↑")
    }

    /// C7. An armed modifier applies to a shortcut and is used up by it.
    func testAnArmedShiftAppliesToAShortcut() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(
            perform([.command], .character("z"), at: 1),
            "Shift_L↓ Super_L↓ Z↓ Z↑ Super_L↑ Shift_L↑"
        )
        XCTAssertEqual(keyboard.state(of: .shift), .off)
    }

    /// C8. A modifier that is already down is not pressed again and stays
    /// down afterwards.
    func testAShortcutUnderALockedModifier() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(perform([.command], .character("c"), at: 1), "c↓ c↑")
        XCTAssertEqual(keyboard.state(of: .command), .locked)
        XCTAssertEqual(held, "Super_L")
    }

    /// A shortcut whose key cannot be typed sends nothing, its modifiers
    /// included: a lone tap of one of them is not what was asked for.
    func testAShortcutWhoseKeyCannotBeTypedSendsNothing() {
        XCTAssertEqual(perform([.command, .shift], .character("\u{0007}")), "")
        XCTAssertEqual(held, "")
    }
}
