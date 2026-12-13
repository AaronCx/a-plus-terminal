import XCTest
@testable import RemoteCore

/// Accents typed on a hardware keyboard: one key makes the accent, the next
/// the letter, and exactly one side may put them together. Group D.
///
/// Every string here that follows an Option accent is one iOS reported for
/// these very keys on a US layout (iOS 27.2 simulator, 2026-12-13): the
/// accent key reports no `characters`; the key after it reports the composed
/// letter ("é"), the bare accent for a space, or, where the two do not
/// combine, the accent and the key's own character together ("´x").
final class RemoteAccentKeyTests: RemoteKeyboardTestCase {
    /// Option, one key, Option up: what the host gets is an Alt chord.
    private func pressOptionAccent(_ usage: Int, _ key: String, reported: String = "") -> String {
        let stream = [
            keyDown(hardwareKey(0xE2, "", "", [.option])),
            keyDown(hardwareKey(usage, reported, key, [.option])),
            keyUp(usage), keyUp(0xE2),
        ]
        return stream.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func press(_ usage: Int, _ reported: String, _ plain: String,
                       _ modifiers: RemoteModifierFlags = []) -> String {
        [keyDown(hardwareKey(usage, reported, plain, modifiers)), keyUp(usage)]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// D1. Option with E, I, N, U or the grave key, then a letter. The host
    /// got the accent key as an Alt chord, so the letter goes out as itself
    /// and the host puts the two together: the stream a key bar's Option
    /// gives. The composed letter as well would make it two accents.
    func testTheLetterAfterAnOptionAccentIsSentAsItself() {
        let cases: [(accent: Int, accentKey: String, letter: Int, letterKey: String, reported: String)] = [
            (0x08, "e", 0x08, "e", "é"), (0x0C, "i", 0x12, "o", "ô"), (0x11, "n", 0x11, "n", "ñ"),
            (0x18, "u", 0x18, "u", "ü"), (0x35, "`", 0x04, "a", "à"),
        ]
        for row in cases {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(pressOptionAccent(row.accent, row.accentKey),
                           "Alt_L↓ \(row.accentKey)↓ \(row.accentKey)↑ Alt_L↑")
            XCTAssertEqual(press(row.letter, row.reported, row.letterKey), "\(row.letterKey)↓ \(row.letterKey)↑",
                           "after Option-\(row.accentKey), reported \(row.reported)")
            XCTAssertEqual(held, "")
            // The accent is used up: what the system composes next is typed.
            XCTAssertEqual(press(0x08, "é", "e"), "0xE9↓ 0xE9↑")
        }
        // The same from a key bar's Option, which the system knows nothing of.
        keyboard = RemoteKeyboard()
        XCTAssertEqual(tapModifier(.option), "")
        XCTAssertEqual(insert("e", at: 1) + " " + insert("e", at: 2), "Alt_L↓ e↓ e↑ Alt_L↑ e↓ e↑")
    }

    /// D2. A capital after an Option accent: Shift, or Caps Lock, applies to
    /// the letter as it would without the accent.
    func testACapitalAfterAnOptionAccent() {
        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
        XCTAssertEqual(press(0x08, "É", "e", [.shift]), "E↓ E↑")
        XCTAssertEqual(keyUp(0xE1), "Shift_L↑")

        keyboard = RemoteKeyboard()
        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(keyDown(hardwareKey(0x39, "", "", [.capsLock])), "")
        XCTAssertEqual(press(0x08, "É", "e", [.capsLock]), "Shift_L↓ E↓ Shift_L↑ E↑")
    }

    /// D3. A key the accent does not combine with. The system reports both
    /// characters at once; the host has the accent already, so the key goes
    /// out alone, and is not lost. A space is a space, not the bare accent.
    func testAKeyThatDoesNotCombineWithAnOptionAccentIsNotLost() {
        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(press(0x1B, "´x", "x"), "x↓ x↑")

        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(press(0x2C, "´", " "), "0x20↓ 0x20↑")

        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
        XCTAssertEqual(press(0x24, "´&", "7", [.shift]), "&↓ &↑")
        XCTAssertEqual(keyUp(0xE1), "Shift_L↑")
        XCTAssertEqual(held, "")
    }

    /// The key after an Option accent on a layout whose digit row holds
    /// letters (French): what the system reported beside the accent, or
    /// alone when it had no accent waiting any more, is the key's own
    /// character under Shift, and not the letter the key is without it.
    func testADigitOnAKeyThatIsALetterAfterAnOptionAccent() {
        for reported in ["˜2", "2"] {
            keyboard = RemoteKeyboard()
            XCTAssertEqual(pressOptionAccent(0x11, "n"), "Alt_L↓ n↓ n↑ Alt_L↑")
            XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift])), "Shift_L↓")
            XCTAssertEqual(press(0x1F, reported, "é", [.shift]), "Shift_L↑ 2↓ Shift_L↓ 2↑", "reported \(reported)")
            XCTAssertEqual(keyUp(0xE1), "Shift_L↑")
            XCTAssertEqual(held, "")
        }
        // The letter itself, which has its accent from the layout.
        keyboard = RemoteKeyboard()
        XCTAssertEqual(pressOptionAccent(0x11, "n"), "Alt_L↓ n↓ n↑ Alt_L↑")
        XCTAssertEqual(press(0x1F, "˜é", "é"), "0xE9↓ 0xE9↑")
    }

    /// D4. Two Option accents in a row: the second reports the first one's
    /// bare accent and leaves its own waiting, so the key after it is still
    /// the host's to compose.
    func testTwoOptionAccentsInARow() {
        XCTAssertEqual(pressOptionAccent(0x11, "n"), "Alt_L↓ n↓ n↑ Alt_L↑")
        XCTAssertEqual(pressOptionAccent(0x11, "n", reported: "˜"), "Alt_L↓ n↓ n↑ Alt_L↑")
        XCTAssertEqual(press(0x08, "˜e", "e"), "e↓ e↑")
    }

    /// D5. A key with a name, or a shortcut, ends the wait for a letter on
    /// the phone and on the host. What comes after is typed as reported.
    func testANamedKeyOrAShortcutEndsAnOptionAccent() {
        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(press(0x28, "´\r", "\r"), "Return↓ Return↑")
        XCTAssertEqual(press(0x08, "é", "e"), "0xE9↓ 0xE9↑")

        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command])), "Super_L↓")
        XCTAssertEqual(press(0x06, "´c", "c", [.command]), "c↓ c↑")
        XCTAssertEqual(keyUp(0xE3), "Super_L↑")
        XCTAssertEqual(press(0x08, "é", "e"), "0xE9↓ 0xE9↑")
    }

    /// D6. An accent key that needs no Option sends nothing, so the host
    /// knows nothing of it: the composed letter is typed, and where the two
    /// do not combine, the accent and then the key.
    func testAnAccentKeyWithoutOptionIsComposedByTheSystem() {
        XCTAssertEqual(press(0x2E, "", "´"), "")
        XCTAssertEqual(press(0x08, "é", "e"), "0xE9↓ 0xE9↑")

        XCTAssertEqual(press(0x35, "", "^"), "")
        XCTAssertEqual(keyDown(hardwareKey(0x1B, "^x", "x")), "Shift_L↓ ^↓ ^↑ Shift_L↑ x↓")
        XCTAssertEqual(held, "x")
        XCTAssertEqual(keyUp(0x1B), "x↑")

        // Also when it follows an Option accent: the host never got it.
        XCTAssertEqual(pressOptionAccent(0x11, "n"), "Alt_L↓ n↓ n↑ Alt_L↑")
        XCTAssertEqual(press(0x2E, "", "´"), "")
        XCTAssertEqual(press(0x08, "é", "e"), "0xE9↓ 0xE9↑")
    }

    /// An accent is no part of a shortcut. Command is locked on a key bar,
    /// which the system knows nothing of, so it goes on composing: the
    /// shortcut is still the letter's, in either case. (Found by the
    /// invariant test.)
    func testAShortcutNeverTakesAComposedLetter() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(press(0x2E, "", "´"), "0xB4↓ 0xB4↑")
        XCTAssertEqual(press(0x08, "é", "e"), "e↓ e↑")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift]), at: 1), "Shift_L↓")
        XCTAssertEqual(press(0x08, "É", "e", [.shift]), "E↓ E↑")
        XCTAssertEqual(held, "Super_L Shift_L")
    }

    /// D7. Two characters are typed only when both can be: the name the
    /// system gives a key without one is never text.
    func testANameOfAKeyIsNeverTyped() {
        XCTAssertEqual(press(0x68, "UIKeyInputF13", "UIKeyInputF13"), "")
        XCTAssertEqual(press(0x1B, "\u{1B}x", "x"), "")
        XCTAssertEqual(press(0x1B, "x\u{F700}", "x"), "")
        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(press(0x68, "UIKeyInputF13", "UIKeyInputF13"), "")
        XCTAssertEqual(held, "")
    }

    /// D8. Letting go of everything does not take an accent back from the
    /// host, and a keyboard that is gone has none waiting.
    func testWhatForgetsAnOptionAccent() {
        XCTAssertEqual(pressOptionAccent(0x08, "e"), "Alt_L↓ e↓ e↑ Alt_L↑")
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 1)), "")
        XCTAssertEqual(keyText(keyboard.keyDown(hardwareKey(0x08, "é", "e"), at: 2)), "e↓")
        XCTAssertEqual(keyUp(0x08, at: 3), "e↑")

        XCTAssertEqual(keyText(keyboard.keyDown(hardwareKey(0x08, "", "e", [.option]), at: 4)), "Alt_L↓ e↓")
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .hardware, at: 5)), "e↑ Alt_L↑")
        XCTAssertEqual(keyText(keyboard.keyDown(hardwareKey(0x08, "é", "e"), at: 6)), "0xE9↓")
        XCTAssertEqual(keyUp(0x08, at: 7), "0xE9↑")
    }
}
