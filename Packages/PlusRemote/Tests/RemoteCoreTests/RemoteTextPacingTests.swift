import XCTest
@testable import RemoteCore

/// Text is typed 16 characters at once and then 8 every 16 milliseconds,
/// and whatever is done meanwhile waits its turn behind it. Group P.
final class RemoteTextPacingTests: RemoteKeyboardTestCase {
    private func letters(_ count: Int) -> String {
        String(repeating: "a", count: count)
    }

    private func pairs(_ count: Int) -> String {
        Array(repeating: "a↓ a↑", count: count).joined(separator: " ")
    }

    /// P1. Forty characters: sixteen at once, then three slices of eight.
    func testFortyCharactersArePaced() throws {
        XCTAssertEqual(insert(letters(40), at: 0), pairs(16))
        XCTAssertEqual(keyboard.pendingTextCount, 24)
        XCTAssertEqual(try XCTUnwrap(keyboard.nextDeadline), 0.016, accuracy: 1e-12)
        for remaining in [16, 8, 0] {
            let deadline = try XCTUnwrap(keyboard.nextDeadline)
            let slice = keyboard.advance(to: deadline)
            XCTAssertEqual(slice.count, 16)
            XCTAssertEqual(keyText(slice), pairs(8))
            XCTAssertEqual(keyboard.pendingTextCount, remaining)
        }
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: 10), "")
    }

    /// P2. A key tapped while text is pending waits behind the text.
    func testAKeyWaitsBehindPendingText() throws {
        XCTAssertEqual(insert(letters(20), at: 0), pairs(16))
        XCTAssertEqual(tap(.named(.return), at: 0.001), "")
        let deadline = try XCTUnwrap(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: deadline), pairs(4) + " Return↓ Return↑")
        XCTAssertNil(keyboard.nextDeadline)
    }

    /// P3. Text longer than the limit is not typed at all.
    func testTextLongerThanTheLimitIsRefused() {
        XCTAssertEqual(insert(letters(10_001), at: 0), "")
        XCTAssertEqual(keyboard.pendingTextCount, 0)
        XCTAssertNil(keyboard.nextDeadline)
        // Exactly the limit is accepted.
        XCTAssertEqual(insert(letters(10_000), at: 0), pairs(16))
        XCTAssertEqual(keyboard.pendingTextCount, 9_984)
    }

    /// P4. Releasing everything drops what is pending.
    func testReleasingEverythingStopsTheText() {
        XCTAssertEqual(insert(letters(40), at: 0), pairs(16))
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 0.001)), "")
        XCTAssertEqual(keyboard.pendingTextCount, 0)
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: 1), "")
    }

    /// P5. A late caller gets one burst, not everything it missed.
    func testALateCallerGetsOneBurst() {
        XCTAssertEqual(insert(letters(40), at: 0), pairs(16))
        XCTAssertEqual(advance(to: 1.0), pairs(16))
        XCTAssertEqual(keyboard.pendingTextCount, 8)
    }

    /// What one call can send. The pace counts characters, so the number of
    /// key events depends on them: 2 for a plain one, 4 for one under its
    /// own Shift, and 2 for every scalar of one that is made of several.
    /// Modifiers taken up for the text add their own.
    func testHowManyKeyEventsOneCallSends() {
        XCTAssertEqual(keyboard.insertText(letters(100), at: 0).count, 16 * 2)
        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyboard.insertText(String(repeating: "A", count: 100), at: 0).count, 16 * 4)
        XCTAssertEqual(keyboard.advance(to: 0.016).count, 8 * 4)

        keyboard = RemoteKeyboard()
        XCTAssertEqual(lock(.command, at: 0), "Super_L↓")
        XCTAssertEqual(lock(.shift, at: 1), "Shift_L↓")
        XCTAssertEqual(keyboard.insertText(String(repeating: "A", count: 16), at: 2).count, 2 + 16 * 4 + 2)

        // Four people joined into one character: seven scalars.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        XCTAssertEqual(family.count, 1)
        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyboard.insertText(String(repeating: family, count: 16), at: 0).count, 16 * 7 * 2)
    }

    /// P6. A locked modifier is back down before the key that wants it.
    func testALockedModifierIsBackBeforeTheKeyBehindTheText() throws {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(tapModifier(.command, at: 0), "Super_L↓")
        XCTAssertEqual(insert(letters(20), at: 0), "Super_L↑ " + pairs(16))
        XCTAssertEqual(tap(.character("c"), at: 0.001), "")
        let deadline = try XCTUnwrap(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: deadline), pairs(4) + " Super_L↓ c↓ c↑")
        XCTAssertEqual(keyboard.state(of: .command), .locked)
        XCTAssertEqual(held, "Super_L")
    }

    /// P7. A click in the middle of paced text does not wait. The armed
    /// modifier it takes down comes up again for the rest of the text and
    /// is back after it.
    func testAClickInTheMiddleOfPacedText() throws {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(tapModifier(.control, at: 1), "")
        XCTAssertEqual(tapModifier(.control, at: 1.2), "Control_L↓")
        XCTAssertEqual(insert(letters(20), at: 2), "Control_L↑ " + pairs(16))
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 2.001)), "Super_L↓")
        let deadline = try XCTUnwrap(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: deadline), "Super_L↑ " + pairs(4) + " Control_L↓ Super_L↓")
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 3)), "Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
        XCTAssertEqual(keyboard.state(of: .control), .locked)
        XCTAssertEqual(held, "Control_L")
    }
}
