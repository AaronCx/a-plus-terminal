import XCTest
@testable import RemoteCore

/// The modifiers of a key bar: one tap arms, two taps lock, and an armed one
/// is used up by the next key or click. Group S.
final class RemoteStickyModifierTests: RemoteKeyboardTestCase {
    /// S1. An armed Shift and one character.
    func testAnArmedShiftWrapsTheNextCharacter() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(keyboard.state(of: .shift), .armed)
        XCTAssertEqual(insert("a", at: 1), "Shift_L↓ A↓ A↑ Shift_L↑")
        XCTAssertEqual(keyboard.state(of: .shift), .off)
    }

    /// S2. An armed Command and one character.
    func testAnArmedCommandWrapsTheNextCharacter() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(insert("c", at: 1), "Super_L↓ c↓ c↑ Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
    }

    /// S3. S2 when Command sends Control.
    func testAnArmedCommandSendsControlWhenConfigured() {
        configure { $0.commandSendsControl = true }
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(insert("c", at: 1), "Control_L↓ c↓ c↑ Control_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
    }

    /// S4. A locked Shift stays down, and the characters agree with it.
    func testALockedShiftStaysDownUntilItIsTappedAgain() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(tapModifier(.shift, at: 0.2), "Shift_L↓")
        XCTAssertEqual(keyboard.state(of: .shift), .locked)
        XCTAssertEqual(insert("a", at: 1), "A↓ A↑")
        XCTAssertEqual(insert("1", at: 2), "!↓ !↑")
        XCTAssertEqual(tap(.named(.leftArrow), at: 3), "Left↓ Left↑")
        XCTAssertEqual(keyboard.state(of: .shift), .locked)
        XCTAssertEqual(tapModifier(.shift, at: 4), "Shift_L↑")
        XCTAssertEqual(keyboard.state(of: .shift), .off)
    }

    /// S5. A second tap after the window switches an armed modifier off,
    /// and nothing was ever sent for it.
    func testASecondTapThatComesTooLateDisarms() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(tapModifier(.shift, at: 0.5), "")
        XCTAssertEqual(keyboard.state(of: .shift), .off)
        XCTAssertEqual(held, "")
    }

    /// S6. Text of two characters is literal: an armed modifier is neither
    /// used nor disarmed.
    func testLiteralTextLeavesAnArmedModifierArmed() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(insert("hi", at: 1), "h↓ h↑ i↓ i↑")
        XCTAssertEqual(keyboard.state(of: .command), .armed)
    }

    /// S7. A locked modifier is taken up around literal text and put back.
    func testALockedModifierIsTakenUpAroundLiteralText() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(insert("hi", at: 1), "Super_L↑ h↓ h↑ i↓ i↑ Super_L↓")
        XCTAssertEqual(keyboard.state(of: .command), .locked)
        XCTAssertEqual(held, "Super_L")
    }

    /// S8. An armed modifier never expires.
    func testAnArmedModifierNeverExpires() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: 3600), "")
        XCTAssertEqual(keyboard.state(of: .command), .armed)
        XCTAssertEqual(insert("c", at: 3601), "Super_L↓ c↓ c↑ Super_L↑")
    }

    /// S9. A click uses an armed modifier up.
    func testAClickUsesAnArmedModifierUp() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 1)), "Super_L↓")
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 1.1)), "Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
    }

    /// S10. A locked modifier is simply down for a click.
    func testAClickLeavesALockedModifierAlone() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 1)), "")
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 1.1)), "")
        XCTAssertEqual(keyboard.state(of: .command), .locked)
    }

    /// S11. All armed modifiers go together, down in a fixed order and up
    /// in reverse.
    func testTwoArmedModifiersGoTogether() {
        XCTAssertEqual(tapModifier(.control, at: 0), "")
        XCTAssertEqual(tapModifier(.shift, at: 0.1), "")
        XCTAssertEqual(tap(.named(.tab), at: 1), "Control_L↓ Shift_L↓ Tab↓ Tab↑ Shift_L↑ Control_L↑")
        XCTAssertEqual(keyboard.state(of: .control), .off)
        XCTAssertEqual(keyboard.state(of: .shift), .off)
    }

    /// S12. An armed Shift and a physical key: the modifier stays down
    /// until that key comes up.
    func testAnArmedShiftStaysDownForAHeldKey() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a"), at: 1), "Shift_L↓ A↓")
        XCTAssertEqual(keyUp(0x04, at: 1.2), "A↑ Shift_L↑")
        XCTAssertEqual(keyboard.state(of: .shift), .off)
    }

    /// S13. An armed Command makes a hardware key a shortcut.
    func testAnArmedCommandStaysDownForAHeldKey() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c"), at: 1), "Super_L↓ c↓")
        XCTAssertEqual(keyUp(0x06, at: 1.2), "c↑ Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
    }

    /// S14. A character that cannot be typed sends nothing and leaves the
    /// modifier armed: no lone modifier tap reaches the host.
    func testACharacterThatCannotBeTypedLeavesTheModifierArmed() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(insert("\u{0007}", at: 1), "")
        XCTAssertEqual(keyboard.state(of: .command), .armed)
    }

    /// A click while a held key is using an armed modifier: the modifier is
    /// the key's, so the click neither takes it down again nor lets it go.
    func testAClickDoesNotReleaseTheModifierAHeldKeyIsUsing() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a"), at: 1), "Shift_L↓ A↓")
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 1.1)), "")
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 1.2)), "")
        XCTAssertEqual(held, "Shift_L A")
        XCTAssertEqual(keyUp(0x04, at: 1.3), "A↑ Shift_L↑")
    }

    /// Two taps that wait behind paced text are measured between the taps,
    /// not from when the text lets them through: far apart they cancel,
    /// close together they lock.
    func testADoubleTapBehindTextIsMeasuredBetweenTheTaps() {
        for (second, state) in [(0.6, RemoteModifierState.off), (0.2, .locked)] {
            keyboard = RemoteKeyboard()
            _ = insert(String(repeating: "a", count: 60), at: 0)
            _ = tapModifier(.command, at: 0.001)
            _ = tapModifier(.command, at: second)
            XCTAssertGreaterThan(keyboard.pendingTextCount, 0, "both taps wait behind the text")
            XCTAssertEqual(keyboard.state(of: .command), .off, "and have done nothing yet")
            _ = advance(to: 2)
            _ = advance(to: 3)
            XCTAssertEqual(keyboard.pendingTextCount, 0)
            XCTAssertEqual(keyboard.state(of: .command), state, "the second tap at \(second)")
            XCTAssertEqual(held, state == .locked ? "Super_L" : "")
        }
    }

    /// S15. fn sends nothing and changes what an arrow means.
    func testAnArmedFnTurnsTheLeftArrowIntoHome() {
        XCTAssertEqual(tapModifier(.function, at: 0), "")
        XCTAssertEqual(tap(.named(.leftArrow), at: 1), "Home↓ Home↑")
        XCTAssertEqual(keyboard.state(of: .function), .off)
    }

    /// S16. S12, with the modifier tapped again while the key is held: it
    /// comes up at once, and the key's release sends the key alone.
    func testAnArmedModifierTappedWhileItsKeyIsHeldComesUpAtOnce() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a"), at: 1), "Shift_L↓ A↓")
        XCTAssertEqual(tapModifier(.shift, at: 1.1), "Shift_L↑")
        XCTAssertEqual(keyboard.state(of: .shift), .off)
        XCTAssertEqual(keyUp(0x04, at: 1.2), "A↑")
        XCTAssertEqual(held, "")
    }

    /// S17. Literal text under a locked Shift: Shift is taken up for the
    /// text, borrowed for the capital, and put back after the text.
    func testLiteralTextUnderALockedShiftBorrowsItForACapital() {
        XCTAssertEqual(lock(.shift), "Shift_L↓")
        XCTAssertEqual(insert("Ab", at: 1), "Shift_L↑ Shift_L↓ A↓ A↑ Shift_L↑ b↓ b↑ Shift_L↓")
        XCTAssertEqual(keyboard.state(of: .shift), .locked)
        XCTAssertEqual(held, "Shift_L")
    }

    /// S18. The same under a hardware Shift, left and right.
    func testLiteralTextUnderAHardwareShiftBorrowsThatShift() {
        for (usage, name) in [(0xE1, "Shift_L"), (0xE5, "Shift_R")] {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(keyDown(hardwareKey(usage, "", "", [.shift]), at: 0), "\(name)↓")
            XCTAssertEqual(
                insert("A1b", at: 1),
                "\(name)↑ \(name)↓ A↓ A↑ \(name)↑ 1↓ 1↑ b↓ b↑ \(name)↓"
            )
            XCTAssertEqual(keyUp(usage, at: 2), "\(name)↑")
            XCTAssertEqual(held, "")
        }
    }

    /// S19. Text that is stopped half way under a locked Shift leaves
    /// nothing down on the host.
    func testStoppingTextUnderALockedShiftLeavesNothingDown() {
        XCTAssertEqual(lock(.shift), "Shift_L↓")
        let events = keyboard.insertText(String(repeating: "Ab", count: 20), at: 1)
        XCTAssertEqual(events.count, 49)
        XCTAssertEqual(
            keyText(events),
            "Shift_L↑ " + Array(repeating: "Shift_L↓ A↓ A↑ Shift_L↑ b↓ b↑", count: 8).joined(separator: " ")
        )
        XCTAssertEqual(keyboard.pendingTextCount, 24)
        // What the host has down now, from the events alone: Shift went
        // down once for the lock and came up for the text.
        var down: Set<RemoteKeysym> = [.shiftLeft]
        for event in events {
            if event.down { down.insert(event.keysym) } else { down.remove(event.keysym) }
        }
        XCTAssertEqual(down, [])
        XCTAssertEqual(keyboard.heldKeysyms, [])

        XCTAssertEqual(keyText(keyboard.releaseAll(at: 1.001)), "")
        XCTAssertEqual(keyboard.heldKeysyms, [])
        XCTAssertEqual(keyboard.state(of: .shift), .off)
        XCTAssertEqual(keyboard.pendingTextCount, 0)
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: 5), "")
    }
}
