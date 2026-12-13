import XCTest
@testable import RemoteCore

/// Text from a system keyboard, through `insertText`. Group T is one
/// character on a new keyboard at time 0; group L is several characters.
final class RemoteCharacterRuleTests: RemoteKeyboardTestCase {
    // MARK: T, one character

    /// T1.
    func testASmallLetterIsItsKeyAlone() {
        XCTAssertEqual(typed("a"), "a↓ a↑")
    }

    /// T2.
    func testACapitalIsWrappedInShift() {
        XCTAssertEqual(typed("A"), "Shift_L↓ A↓ A↑ Shift_L↑")
    }

    /// T3. Each of the 21 plain characters of the US pairs: the key down
    /// and up, and no Shift.
    func testThePlainHalfOfEveryUSKeyNeedsNoShift() {
        XCTAssertEqual(RemoteKeyLayout.shiftPairs.count, 21)
        for pair in RemoteKeyLayout.shiftPairs {
            XCTAssertEqual(typed(String(pair.plain)), "\(pair.plain)↓ \(pair.plain)↑")
        }
    }

    /// T4. Each of the 21 shifted characters of the same pairs.
    func testTheShiftedHalfOfEveryUSKeyIsWrappedInShift() {
        for pair in RemoteKeyLayout.shiftPairs {
            XCTAssertEqual(typed(String(pair.shifted)), "Shift_L↓ \(pair.shifted)↓ \(pair.shifted)↑ Shift_L↑")
        }
    }

    /// T5.
    func testASpace() {
        XCTAssertEqual(typed(" "), "0x20↓ 0x20↑")
    }

    /// T6. Every kind of line break is Return, once.
    func testALineBreakIsReturnOnce() {
        let breaks: [(String, String)] = [
            ("\n", "LF"), ("\r", "CR"), ("\r\n", "CR LF as one string"), ("\u{2028}", "U+2028"),
            ("\u{000B}", "the vertical tab"), ("\u{000C}", "the form feed"),
        ]
        for (text, label) in breaks {
            XCTAssertEqual(typed(text), "Return↓ Return↑", label)
        }
    }

    /// T7. A tab is the Tab key (0xFF09), never keysym 9.
    func testATabIsTheTabKey() {
        XCTAssertEqual(typed("\t"), "Tab↓ Tab↑")
        var fresh = RemoteKeyboard()
        XCTAssertEqual(fresh.insertText("\t", at: 0).map(\.keysym.rawValue), [0xFF09, 0xFF09])
    }

    /// T8.
    func testASmallLetterOutsideASCII() {
        XCTAssertEqual(typed("é"), "0xE9↓ 0xE9↑")
    }

    /// T9.
    func testACapitalOutsideASCIIIsWrappedInShift() {
        XCTAssertEqual(typed("É"), "Shift_L↓ 0xC9↓ 0xC9↑ Shift_L↑")
    }

    /// T10. A letter and a combining mark are composed first.
    func testADecomposedLetterIsComposedFirst() {
        let decomposed = "e\u{0301}"
        XCTAssertEqual(decomposed.unicodeScalars.count, 2)
        XCTAssertEqual(decomposed.count, 1)
        XCTAssertEqual(typed(decomposed), "0xE9↓ 0xE9↑")
    }

    /// T11.
    func testLettersAboveLatin1UseTheUnicodeForm() {
        XCTAssertEqual(typed("ż"), "0x0100017C↓ 0x0100017C↑")
        XCTAssertEqual(typed("Ω"), "Shift_L↓ 0x010003A9↓ 0x010003A9↑ Shift_L↑")
    }

    /// T12.
    func testCharactersWithNoCaseLeaveShiftAlone() {
        XCTAssertEqual(typed("€"), "0x010020AC↓ 0x010020AC↑")
        XCTAssertEqual(typed("中"), "0x01004E2D↓ 0x01004E2D↑")
    }

    /// T13.
    func testAnEmojiOfOneScalar() {
        XCTAssertEqual(typed("\u{1F600}"), "0x0101F600↓ 0x0101F600↑")
    }

    /// T14. One character of two scalars: one key per scalar, in order.
    func testAnEmojiOfTwoScalarsIsTwoKeys() {
        let thumb = "\u{1F44D}\u{1F3FD}"
        XCTAssertEqual(thumb.count, 1)
        XCTAssertEqual(typed(thumb), "0x0101F44D↓ 0x0101F44D↑ 0x0101F3FD↓ 0x0101F3FD↑")
    }

    /// T15.
    func testAControlCharacterTypesNothing() {
        XCTAssertEqual(typed("\u{0007}"), "")
        XCTAssertEqual(typed("\u{0080}"), "")
    }

    /// T16. "ß" counts as a small letter.
    func testSharpS() {
        XCTAssertEqual(typed("ß"), "0xDF↓ 0xDF↑")
    }

    /// T17. All 26 letters, both cases.
    func testAllTwentySixLettersInBothCases() {
        for small in "abcdefghijklmnopqrstuvwxyz" {
            let capital = Character(small.uppercased())
            XCTAssertEqual(typed(String(small)), "\(small)↓ \(small)↑")
            XCTAssertEqual(typed(String(capital)), "Shift_L↓ \(capital)↓ \(capital)↑ Shift_L↑")
        }
    }

    /// T18. A capital with a mark that has no single form: both keys under
    /// one Shift.
    func testACapitalWithAMarkThatHasNoSingleForm() {
        let marked = "X\u{0301}"
        XCTAssertEqual(marked.count, 1)
        XCTAssertEqual(typed(marked), "Shift_L↓ X↓ X↑ 0x01000301↓ 0x01000301↑ Shift_L↑")
    }

    // MARK: L, several characters

    /// L1. The 32 events a US keyboard produces for this text, which are
    /// also the 32 a real X server received untouched (docs/protocol/rfb.md,
    /// section 1.7, item 1).
    func testHelloWorldIsThirtyTwoEvents() {
        let events = keyboard.insertText("Hello, World!", at: 0)
        XCTAssertEqual(events.count, 32)
        XCTAssertEqual(
            keyText(events),
            "Shift_L↓ H↓ H↑ Shift_L↑ e↓ e↑ l↓ l↑ l↓ l↑ o↓ o↑ ,↓ ,↑ 0x20↓ 0x20↑ "
                + "Shift_L↓ W↓ W↑ Shift_L↑ o↓ o↑ r↓ r↑ l↓ l↑ d↓ d↑ Shift_L↓ !↓ !↑ Shift_L↑"
        )
        XCTAssertEqual(keyboard.heldKeysyms, [])
        XCTAssertEqual(keyboard.pendingTextCount, 0)
    }

    /// L2.
    func testALineBreakInsideText() {
        XCTAssertEqual(insert("ab\ncd"), "a↓ a↑ b↓ b↑ Return↓ Return↑ c↓ c↑ d↓ d↑")
    }

    /// L3. Each capital gets its own Shift, and the digit after it none.
    func testACapitalThenADigit() {
        XCTAssertEqual(insert("A1"), "Shift_L↓ A↓ A↑ Shift_L↑ 1↓ 1↑")
    }
}
