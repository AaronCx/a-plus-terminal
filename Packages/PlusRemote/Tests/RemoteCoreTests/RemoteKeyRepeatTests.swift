import XCTest
@testable import RemoteCore

/// A held key repeats as an up and a down, after 0.4 seconds and then every
/// 0.1 seconds, and only inside `advance(to:)`. Group R. "x" is the
/// hardware key 0x1B.
final class RemoteKeyRepeatTests: RemoteKeyboardTestCase {
    private let x = hardwareKey(0x1B, "x", "x")

    /// R1. The delay, the interval, and the release.
    func testAHeldKeyRepeatsAfterTheDelayAndThenEveryInterval() throws {
        XCTAssertEqual(keyDown(x, at: 0), "x↓")
        XCTAssertEqual(keyboard.nextDeadline, 0.4)
        XCTAssertEqual(advance(to: 0.39), "")
        XCTAssertEqual(advance(to: 0.4), "x↑ x↓")
        let second = try XCTUnwrap(keyboard.nextDeadline)
        XCTAssertEqual(second, 0.5, accuracy: 1e-9)
        XCTAssertEqual(advance(to: second), "x↑ x↓")
        let third = try XCTUnwrap(keyboard.nextDeadline)
        XCTAssertEqual(third, second + 0.1, accuracy: 1e-9)
        XCTAssertEqual(keyUp(0x1B, at: third), "x↑")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(held, "")
    }

    /// R2. A late caller gets one repeat, not one per interval missed.
    func testALateCallerGetsOneRepeat() throws {
        XCTAssertEqual(keyDown(x, at: 0), "x↓")
        XCTAssertEqual(advance(to: 1.0), "x↑ x↓")
        XCTAssertEqual(try XCTUnwrap(keyboard.nextDeadline), 1.1, accuracy: 1e-9)
    }

    /// R3. A release that comes before the late wake-up: no repeat follows it.
    func testNoRepeatAfterTheRelease() {
        XCTAssertEqual(keyDown(x, at: 0), "x↓")
        XCTAssertEqual(keyUp(0x1B, at: 0.9), "x↑")
        XCTAssertEqual(advance(to: 1.0), "")
        XCTAssertNil(keyboard.nextDeadline)
    }

    /// R4. Only the key that went down last repeats, and an older key that
    /// is still held does not start again when it comes up.
    func testOnlyTheLastKeyRepeats() {
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a"), at: 0), "a↓")
        XCTAssertEqual(keyDown(hardwareKey(0x05, "b", "b"), at: 0.1), "b↓")
        XCTAssertEqual(advance(to: 0.4), "")
        XCTAssertEqual(advance(to: 0.5), "b↑ b↓")
        XCTAssertEqual(keyUp(0x05, at: 0.52), "b↑")
        XCTAssertEqual(advance(to: 1.0), "")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(keyUp(0x04, at: 1.1), "a↑")
    }

    /// R5. A modifier never repeats.
    func testAModifierNeverRepeats() {
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift]), at: 0), "Shift_L↓")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: 1), "")
        XCTAssertNil(keyboard.nextDeadline)
    }

    /// R6. A repeat has the same Shift fix as the press: the Caps Lock "a".
    func testARepeatGetsTheSameShiftFixAsThePress() {
        XCTAssertEqual(keyDown(hardwareKey(0x39, "", "", [.capsLock]), at: 0), "")
        XCTAssertEqual(keyUp(0x39, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a", [.capsLock]), at: 0), "Shift_L↓ A↓ Shift_L↑")
        XCTAssertEqual(advance(to: 0.4), "A↑ Shift_L↓ A↓ Shift_L↑")
        XCTAssertEqual(held, "A")
    }

    /// R7. A key that holds an armed Shift repeats under it.
    func testAKeyThatHoldsAnArmedShiftRepeatsUnderIt() {
        XCTAssertEqual(tapModifier(.shift, at: 0), "")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a"), at: 1), "Shift_L↓ A↓")
        XCTAssertEqual(advance(to: 1.4), "A↑ A↓")
        XCTAssertEqual(held, "Shift_L A")
    }

    /// R8. While text is pending a held key does not repeat, and the next
    /// deadline is the text's, not the repeat's.
    func testAHeldKeyDoesNotRepeatWhileTextIsPending() throws {
        XCTAssertEqual(keyDown(x, at: 0), "x↓")
        let first = keyboard.insertText(String(repeating: "a", count: 40), at: 0.39)
        XCTAssertEqual(first.count, 32)
        var deadline = try XCTUnwrap(keyboard.nextDeadline)
        XCTAssertEqual(deadline, 0.39 + 0.016, accuracy: 1e-9)
        for _ in 0..<3 {
            let slice = keyboard.advance(to: deadline)
            XCTAssertEqual(slice.count, 16)
            XCTAssertFalse(slice.contains { $0.keysym == RemoteKeysym(0x78) }, "no x among them")
            XCTAssertEqual(keyText(slice), Array(repeating: "a↓ a↑", count: 8).joined(separator: " "))
            deadline = try XCTUnwrap(keyboard.nextDeadline)
        }
        XCTAssertEqual(keyboard.pendingTextCount, 0)
        // The text is done: what is left is the repeat, which is overdue.
        XCTAssertEqual(advance(to: deadline), "x↑ x↓")
    }

    /// Not one of the design's vectors: added when the invariant test first
    /// ran and found a Caps Lock flip the vectors had not thought of. A
    /// hardware key in a shortcut has no Shift fix, so it repeats as what it
    /// is under the Shift that is down at the repeat. Command, Shift and Z
    /// held, then Shift let go of: the repeat is "z", never the capital with
    /// no Shift; Shift pressed again: "Z" again. Shift is never made up, and
    /// the key's release is the key that is down. The same for a key that is
    /// not a letter: "%" becomes "5".
    func testAShortcutKeyRepeatsAsWhatItIsUnderTheShiftOfTheMoment() throws {
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command]), at: 0), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.command, .shift]), at: 0), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x1D, "Z", "z", [.command, .shift]), at: 0), "Z↓")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "Z↑ Z↓")
        XCTAssertEqual(keyUp(0xE1, at: 0.45), "Shift_L↑")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "Z↑ z↓")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "z↑ z↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.command, .shift]), at: 0.65), "Shift_L↓")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "z↑ Z↓")
        XCTAssertEqual(keyUp(0x1D, at: 0.75), "Z↑")
        XCTAssertEqual(held, "Super_L Shift_L")

        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command]), at: 0), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.command, .shift]), at: 0), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x22, "%", "5", [.command, .shift]), at: 0), "%↓")
        XCTAssertEqual(keyUp(0xE1, at: 0.1), "Shift_L↑")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "%↑ 5↓")
        XCTAssertEqual(keyUp(0x22, at: 0.5), "5↑")
        XCTAssertEqual(held, "Super_L")
    }

    /// Command and Z held, and Command let go of first: the repeat stops.
    /// Going on would type a plain "z" into the document. The key stays
    /// down until it comes up, as the host sees a real keyboard's.
    func testAShortcutStopsRepeatingWhenItsModifierComesUp() throws {
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command]), at: 0), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x1D, "z", "z", [.command]), at: 0), "z↓")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "z↑ z↓")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "z↑ z↓")
        XCTAssertEqual(keyUp(0xE3, at: 0.55), "Super_L↑")
        XCTAssertEqual(advance(to: 0.65), "")
        XCTAssertNil(keyboard.nextDeadline, "and nothing asks to be woken for it")
        XCTAssertEqual(advance(to: 5), "")
        XCTAssertEqual(held, "z")
        XCTAssertEqual(keyUp(0x1D, at: 6), "z↑")
    }

    /// The other way round: a letter held for text does not turn into a
    /// shortcut when a modifier goes down beside it (W and then Command
    /// would close a window). From every source of a modifier.
    func testAHeldLetterStopsRepeatingWhenAModifierGoesDown() {
        let w = hardwareKey(0x1A, "w", "w")
        XCTAssertEqual(keyDown(w, at: 0), "w↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command]), at: 0.2), "Super_L↓")
        XCTAssertEqual(advance(to: 0.4), "")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(held, "w Super_L")

        // Locked on a key bar.
        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyDown(w, at: 0), "w↓")
        XCTAssertEqual(lock(.control, at: 0.1), "Control_L↓")
        XCTAssertEqual(advance(to: 0.4), "")
        XCTAssertNil(keyboard.nextDeadline)

        // Armed, and taken down by a click made meanwhile.
        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyDown(w, at: 0), "w↓")
        XCTAssertEqual(tapModifier(.command, at: 0.1), "")
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 0.3)), "Super_L↓")
        XCTAssertEqual(advance(to: 0.4), "")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 0.5)), "Super_L↑")
        XCTAssertEqual(keyUp(0x1A, at: 0.6), "w↑")
    }

    /// What does not stop it: Shift, which is part of what a key types and
    /// not a shortcut, and a modifier that was down all along, also when a
    /// second source takes it over or it is taken up for text meanwhile.
    func testWhatDoesNotStopARepeat() throws {
        let arrow = hardwareKey(0x4F)
        XCTAssertEqual(keyDown(arrow, at: 0), "Right↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift]), at: 0.1), "Shift_L↓")
        XCTAssertEqual(advance(to: 0.4), "Right↑ Right↓")
        XCTAssertEqual(keyUp(0xE1, at: 0.45), "Shift_L↑")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "Right↑ Right↓")

        keyboard = RemoteKeyboard()
        XCTAssertEqual(keyDown(hardwareKey(0xE3, "", "", [.command]), at: 0), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x1D, "z", "z", [.command]), at: 0.3), "z↓")
        XCTAssertEqual(lock(.command, at: 0.31), "")
        XCTAssertEqual(keyUp(0xE3, at: 0.52), "", "the lock still holds it")
        XCTAssertEqual(insert("hi", at: 0.6), "Super_L↑ h↓ h↑ i↓ i↑ Super_L↓")
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "z↑ z↓")
    }

    /// R9. With repeat switched off nothing repeats and nothing asks to be
    /// woken.
    func testRepeatCanBeSwitchedOff() {
        configure { $0.repeatsHeldKeys = false }
        XCTAssertEqual(keyDown(x, at: 0), "x↓")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(advance(to: 1), "")
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(keyUp(0x1B, at: 2), "x↑")
    }
}
