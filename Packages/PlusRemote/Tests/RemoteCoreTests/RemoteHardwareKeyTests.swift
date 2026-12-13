import XCTest
@testable import RemoteCore

/// Physical keys: a hardware keyboard, given as key number, `characters`,
/// `charactersIgnoringModifiers` and flags, and keys an app drew, given as
/// a key number alone. Group H.
final class RemoteHardwareKeyTests: RemoteKeyboardTestCase {
    /// H1. A capital under the user's own Shift: nothing is made up.
    func testACapitalUnderTheUsersOwnShift() {
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "A", "a", [.shift])), "A↓")
        XCTAssertEqual(keyUp(0x04), "A↑")
        XCTAssertEqual(keyUp(0xE1), "Shift_L↑")
    }

    /// H2. The right Shift is its own key.
    func testTheRightShiftIsItsOwnKeysym() {
        XCTAssertEqual(keyDown(hardwareKey(0xE5, "", "", [.shift])), "Shift_R↓")
        XCTAssertEqual(keyUp(0xE5), "Shift_R↑")
    }

    /// H3. Caps Lock is never sent: letters become capitals, each inside
    /// its own Shift, whether or not the system already made the capital.
    func testCapsLockIsNeverSentAndMakesCapitals() {
        for reported in ["a", "A"] {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(keyDown(hardwareKey(0x39, "", "", [.capsLock])), "")
            XCTAssertEqual(keyUp(0x39), "")
            XCTAssertEqual(keyDown(hardwareKey(0x04, reported, "a", [.capsLock])), "Shift_L↓ A↓ Shift_L↑", reported)
            XCTAssertEqual(keyUp(0x04), "A↑", reported)
            XCTAssertTrue(keyboard.isCapsLockOn)
        }
    }

    /// H4. Command and "c".
    func testCommandAndALetter() {
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command])), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyUp(0xE3), "Super_L↑")
    }

    /// H5. "Command sends Control" keeps left and right apart; without the
    /// switch the right Command key is the second Super value.
    func testCommandSendsControlKeepsItsSide() {
        configure { $0.commandSendsControl = true }
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command])), "Control_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyUp(0xE3), "Control_L↑")

        configure { $0.commandSendsControl = true }
        XCTAssertEqual(keyDown(hardwareKey(0xE7, "", "", [.command])), "Control_R↓")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyUp(0xE7), "Control_R↑")

        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyDown(hardwareKey(0xE7, "", "", [.command])), "Super_R↓")
        XCTAssertEqual(keyboard.heldKeysyms.map(\.rawValue), [0xFFEC])
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyUp(0xE7), "Super_R↑")
    }

    /// H6. Under Control the system reports a control character, or
    /// nothing: the key is then the letter, and failing that the position.
    func testControlAndALetterFallsBackToThePosition() {
        XCTAssertEqual(keyDown(hardwareKey(0xE0, "", "", [.control])), "Control_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "\u{0003}", "c", [.control])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "", "", [.control])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyUp(0xE0), "Control_L↑")
    }

    /// H7. A layout where Shift and a key give a US-plain character (German
    /// Shift and 7 is "/"): the user's Shift is taken up for that one key.
    func testAPlainCharacterUnderAHeldShiftTakesShiftUpForOneKey() {
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x24, "/", "7", [.shift])), "Shift_L↑ /↓ Shift_L↓")
        XCTAssertEqual(keyUp(0x24), "/↑")
        XCTAssertEqual(keyUp(0xE1), "Shift_L↑")
    }

    /// H8. A modifier whose own press never arrived is taken from the flags
    /// of the key that types, and released with it.
    func testAModifierKnownOnlyFromFlags() {
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command])), "Super_L↓ c↓")
        XCTAssertEqual(keyUp(0x06), "c↑ Super_L↑")
        XCTAssertEqual(held, "")
    }

    /// H9. A modifier whose release never arrived is let go when the flags
    /// of the next key no longer have it.
    func testAModifierWhoseReleaseNeverArrived() {
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a", [])), "Shift_L↑ a↓")
        XCTAssertEqual(held, "a")
    }

    /// H10. A named key, and backward tab as Tab under Shift.
    func testNamedKeysAndBackwardTab() {
        XCTAssertEqual(keyDown(hardwareKey(0x4F)), "Right↓")
        XCTAssertEqual(keyUp(0x4F), "Right↑")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x2B, "\t", "\t", [.shift])), "Tab↓")
        XCTAssertEqual(keyboard.heldKeysyms.map(\.rawValue), [0xFFE1, 0xFF09])
    }

    /// H11. A key that reports no character (a dead key) types nothing, and
    /// its release is still matched.
    func testAKeyThatReportsNoCharacterTypesNothing() {
        XCTAssertEqual(keyDown(hardwareKey(0x2F, "", "", [])), "")
        XCTAssertEqual(keyUp(0x2F), "")
        XCTAssertEqual(held, "")
        XCTAssertNil(keyboard.nextDeadline)
    }

    /// H12. The keypad: Enter is Return, a digit is its character.
    func testTheKeypad() {
        XCTAssertEqual(keyDown(hardwareKey(0x58)), "Return↓")
        XCTAssertEqual(keyDown(hardwareKey(0x59, "1", "1", [.numericPad])), "1↓")
    }

    /// H13. Option is always the Alt modifier: the composed character the
    /// system reports is not sent.
    func testOptionIsAlwaysAlt() {
        XCTAssertEqual(keyDown(hardwareKey(0xE2, "", "", [.option])), "Alt_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "ç", "c", [.option])), "c↓")
        XCTAssertEqual(keyUp(0x06), "c↑")
        XCTAssertEqual(keyUp(0xE2), "Alt_L↑")
    }

    /// H14. A Shift locked on a bar and a hardware Shift are two owners of
    /// one key: one down, and one up when the last lets go.
    func testALockedShiftAndAHardwareShiftShareOneKey() {
        XCTAssertEqual(lock(.shift), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift]), at: 1), "")
        XCTAssertEqual(keyUp(0xE1, at: 2), "")
        XCTAssertEqual(held, "Shift_L")
        XCTAssertEqual(tapModifier(.shift, at: 3), "Shift_L↑")
    }

    /// H15. A drawn key is the US character at its position, and takes the
    /// Shift that is down.
    func testADrawnKeyIsTheUSCharacterAtItsPosition() {
        XCTAssertEqual(keyDown(drawnKey(0x04)), "a↓")
        XCTAssertEqual(drawnKeyUp(0x04), "a↑")
        XCTAssertEqual(keyDown(drawnKey(0xE1)), "Shift_L↓")
        XCTAssertEqual(keyDown(drawnKey(0x04)), "A↓")
    }

    /// H16. A drawn Caps Lock key toggles the same flag.
    func testADrawnCapsLockKey() {
        XCTAssertEqual(keyDown(drawnKey(0x39)), "")
        XCTAssertEqual(drawnKeyUp(0x39), "")
        XCTAssertTrue(keyboard.isCapsLockOn)
        XCTAssertEqual(keyDown(drawnKey(0x04)), "Shift_L↓ A↓ Shift_L↑")
    }

    /// H17. While fn is on, the digit row is F1 to F12 for physical keys,
    /// and the left arrow is Home.
    func testTheFnLayerForPhysicalKeys() {
        XCTAssertEqual(lock(.function), "")
        XCTAssertEqual(keyDown(drawnKey(0x1E), at: 1), "F1↓")
        XCTAssertEqual(keyDown(drawnKey(0x2E), at: 1), "F12↓")
        XCTAssertEqual(keyDown(hardwareKey(0x50), at: 1), "Home↓")
    }

    /// H18. Keys that have no value send nothing at all: Print Screen, F13,
    /// Num Lock, the application key, mute.
    func testKeysWithNoValueSendNothing() {
        for usage in [0x46, 0x68, 0x53, 0x65, 0x7F] {
            XCTAssertEqual(keyDown(hardwareKey(usage)), "", String(usage, radix: 16))
            XCTAssertEqual(keyUp(usage), "", String(usage, radix: 16))
        }
        XCTAssertEqual(held, "")
        XCTAssertNil(keyboard.nextDeadline)
    }

    /// H19. A second down for a key that is down changes nothing, and an up
    /// for a key that never went down sends nothing.
    func testASecondDownAndAnUnmatchedUp() {
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a")), "a↓")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a")), "")
        XCTAssertEqual(keyUp(0x05), "")
        XCTAssertEqual(held, "a")
        XCTAssertEqual(keyUp(0x04), "a↑")
        XCTAssertEqual(keyUp(0x04), "")
    }

    /// H20. German Command, Shift and 7: the layout's own shifted character
    /// ("/"), under the Shift that is down. Shift is not taken up.
    func testAShortcutUsesTheLayoutsOwnShiftedCharacter() {
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command])), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.command, .shift])), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x24, "/", "7", [.command, .shift])), "/↓")
        XCTAssertEqual(keyUp(0x24), "/↑")
        XCTAssertEqual(held, "Super_L Shift_L")
    }

    /// H21. French Command and the key that types "&" unshifted: no Shift
    /// is made up.
    func testAShortcutNeverGetsAShiftNobodyPressed() {
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command])), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x1E, "&", "&", [.command])), "&↓")
        XCTAssertEqual(held, "Super_L &")
    }

    /// H22. Command, Shift and a letter is the capital; Command, Shift and
    /// 5 is "%". The US pair is the answer when the system reported nothing
    /// usable.
    func testAShortcutWithShiftIsTheCapitalOrTheUSPair() {
        let cases: [(usage: Int, reported: String, plain: String, expected: String)] = [
            (0x1D, "Z", "z", "Z↓"), (0x1D, "", "z", "Z↓"),
            (0x22, "%", "5", "%↓"), (0x22, "", "5", "%↓"),
        ]
        for row in cases {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command])), "Super_L↓")
            XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.command, .shift])), "Shift_L↓")
            XCTAssertEqual(
                keyDown(hardwareKey(row.usage, row.reported, row.plain, [.command, .shift])), row.expected,
                "characters \(row.reported.debugDescription)"
            )
        }
    }

    /// H23. Caps Lock does not touch a shortcut.
    func testCapsLockDoesNotTouchAShortcut() {
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command, .capsLock])), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "C", "c", [.command, .capsLock])), "c↓")
    }

    /// H24. Shift and Command armed on a bar, then a hardware key: a bar's
    /// Shift has no layout to ask, so the capital.
    func testArmedShiftAndCommandWithAHardwareKey() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(tapModifier(.command, at: 0.5), "")
        XCTAssertEqual(keyDown(hardwareKey(0x1D, "z", "z", []), at: 1), "Shift_L↓ Super_L↓ Z↓")
    }
}
