import XCTest
@testable import RemoteCore

/// Letting go: one source's keys, everything, a new configuration, and a
/// reset that sends nothing. Group X. "x" is the hardware key 0x1B.
final class RemoteReleaseTests: RemoteKeyboardTestCase {
    private let x = hardwareKey(0x1B, "x", "x")

    /// X1. Everything comes up: keys that type first, then modifiers.
    func testReleaseAllSendsEveryKeyUp() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(keyDown(x, at: 1), "x↓")
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 2)), "x↑ Super_L↑")
        XCTAssertEqual(keyboard.heldKeysyms, [])
        XCTAssertEqual(keyboard.state(of: .command), .off)
        XCTAssertNil(keyboard.nextDeadline)
        // The key's own release, arriving later, finds nothing to do.
        XCTAssertEqual(keyUp(0x1B, at: 3), "")
    }

    /// X2. A reset forgets everything and sends nothing.
    func testResetSendsNothing() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(keyDown(x, at: 1), "x↓")
        keyboard.reset()
        XCTAssertEqual(keyboard.heldKeysyms, [])
        XCTAssertEqual(keyboard.state(of: .command), .off)
        XCTAssertNil(keyboard.nextDeadline)
        XCTAssertEqual(keyUp(0x1B, at: 3), "")
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 4)), "")
    }

    /// X3. Releasing one source leaves a bar's modifier alone.
    func testReleasingTheHardwareKeysLeavesALockedModifier() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0xE1, "", "", [.shift]), at: 1), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "A", "a", [.shift]), at: 1), "A↓")
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .hardware, at: 2)), "A↑ Shift_L↑")
        XCTAssertEqual(held, "Super_L")
        XCTAssertEqual(keyboard.state(of: .command), .locked)
    }

    /// The keyboard is unplugged while a key is down under a modifier that
    /// only the key's flags told of (H8): both come up.
    func testReleasingTheHardwareKeysReleasesAModifierKnownOnlyFromFlags() {
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command]), at: 0), "Super_L↓ c↓")
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .hardware, at: 1)), "c↑ Super_L↑")
        XCTAssertEqual(held, "")
    }

    /// A hardware key waits behind paced text and its keyboard goes away:
    /// the key never goes down, because nothing would ever let it come up.
    /// The text goes on, and so does a drawn key that waits with it.
    func testReleasingASourceDropsItsKeysThatWaitBehindText() throws {
        XCTAssertEqual(keyboard.insertText(String(repeating: "a", count: 20), at: 0).count, 32)
        XCTAssertEqual(keyDown(x, at: 0.001), "")
        XCTAssertEqual(keyDown(drawnKey(0x05), at: 0.002), "")
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .hardware, at: 0.003)), "")
        XCTAssertEqual(keyboard.pendingTextCount, 4)
        XCTAssertEqual(advance(to: try XCTUnwrap(keyboard.nextDeadline)), "a↓ a↑ a↓ a↑ a↓ a↑ a↓ a↑ b↓")
        XCTAssertEqual(held, "b")
        // The same for drawn keys that leave the screen.
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .drawn, at: 1)), "b↑")
        XCTAssertEqual(held, "")
    }

    /// Drawn keys leave the screen: their own go up and nothing else does.
    /// The hardware keyboard keeps its key, its modifier from flags and its
    /// Caps Lock.
    func testReleasingTheDrawnKeysLeavesTheHardwareKeyboardAlone() {
        XCTAssertEqual(keyDown(hardwareKey(0x06, "c", "c", [.command, .capsLock]), at: 0), "Super_L↓ c↓")
        XCTAssertEqual(keyDown(drawnKey(0x4F), at: 0.1), "Right↓")
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .drawn, at: 1)), "Right↑")
        XCTAssertEqual(held, "Super_L c")
        XCTAssertTrue(keyboard.isCapsLockOn)
        XCTAssertEqual(keyUp(0x06, at: 2), "c↑ Super_L↑")
    }

    /// A call with an earlier time than the one before it: the keyboard
    /// stays at the latest time it has seen, so neither a repeat nor a slice
    /// of text comes early.
    func testTimeNeverRunsBackwards() throws {
        XCTAssertEqual(keyDown(x, at: 10), "x↓")
        XCTAssertEqual(keyDown(hardwareKey(0x05, "b", "b"), at: 2), "b↓")
        XCTAssertEqual(try XCTUnwrap(keyboard.nextDeadline), 10.4, accuracy: 1e-9)
        XCTAssertEqual(advance(to: 2.5), "")
        XCTAssertEqual(advance(to: 10.4), "b↑ b↓")

        keyboard = RemoteKeyboard()
        XCTAssertEqual(advance(to: 10), "")
        XCTAssertEqual(keyboard.insertText(String(repeating: "a", count: 20), at: 3).count, 32)
        XCTAssertEqual(try XCTUnwrap(keyboard.nextDeadline), 10.016, accuracy: 1e-9)
        XCTAssertEqual(advance(to: 4), "")
        XCTAssertEqual(keyboard.pendingTextCount, 4)
    }

    /// X4. A new configuration releases everything first: what is down was
    /// sent under the old one.
    func testANewConfigurationReleasesEverythingFirst() {
        XCTAssertEqual(lock(.command), "Super_L↓")
        var configuration = RemoteKeyboard.Configuration()
        configuration.commandSendsControl = true
        XCTAssertEqual(keyText(keyboard.setConfiguration(configuration, at: 1)), "Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
        XCTAssertEqual(keyboard.configuration, configuration)
        XCTAssertEqual(lock(.command, at: 2), "Control_L↓")
        // And what it says counts from now on: text is paced by its numbers.
        var quick = configuration
        quick.textBurst = 3
        XCTAssertEqual(keyText(keyboard.setConfiguration(quick, at: 2.5)), "Control_L↑")
        XCTAssertEqual(insert("aaaaa", at: 2.6), "a↓ a↑ a↓ a↑ a↓ a↑")
        XCTAssertEqual(keyText(keyboard.setConfiguration(configuration, at: 2.7)), "")
        XCTAssertEqual(lock(.command, at: 2.8), "Control_L↓")
        // The same configuration again changes nothing and releases nothing.
        XCTAssertEqual(keyText(keyboard.setConfiguration(configuration, at: 3)), "")
        XCTAssertEqual(held, "Control_L")
    }

    /// X5. Keys that type come up before modifiers.
    func testKeysThatTypeComeUpBeforeModifiers() {
        XCTAssertEqual(lock(.shift), "Shift_L↓")
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a", []), at: 1), "A↓")
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 2)), "A↑ Shift_L↑")
    }

    /// X6. An armed modifier that a click is holding comes up too.
    func testReleaseAllDuringAClickThatHoldsAnArmedModifier() {
        XCTAssertEqual(tapModifier(.command, at: 0), "")
        XCTAssertEqual(keyText(keyboard.pointerButtonsWillGoDown(at: 1)), "Super_L↓")
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 2)), "Super_L↑")
        XCTAssertEqual(keyboard.state(of: .command), .off)
        XCTAssertEqual(keyText(keyboard.pointerButtonsDidGoUp(at: 3)), "")
    }

    /// X7. A key tapped while the same keysym is held: up, then down. The
    /// host sees a new press, and the key stays down for whoever holds it.
    func testAKeyTappedWhileItsKeysymIsHeld() {
        XCTAssertEqual(keyDown(hardwareKey(0x04, "a", "a"), at: 0), "a↓")
        XCTAssertEqual(insert("a", at: 0.1), "a↑ a↓")
        XCTAssertEqual(held, "a")
        XCTAssertEqual(keyUp(0x04, at: 0.2), "a↑")
    }

    /// X8. Caps Lock outlives `releaseAll`, whose keyboard is still there,
    /// and ends with the hardware keyboard and with a reset.
    func testWhatForgetsCapsLock() {
        XCTAssertEqual(keyDown(hardwareKey(0x39, "", "", [.capsLock]), at: 0), "")
        XCTAssertEqual(keyUp(0x39, at: 0), "")
        XCTAssertTrue(keyboard.isCapsLockOn)
        XCTAssertEqual(keyText(keyboard.releaseAll(at: 1)), "")
        XCTAssertTrue(keyboard.isCapsLockOn)
        XCTAssertEqual(keyText(keyboard.releaseKeys(from: .hardware, at: 2)), "")
        XCTAssertFalse(keyboard.isCapsLockOn)

        XCTAssertEqual(keyDown(hardwareKey(0x39, "", "", [.capsLock]), at: 3), "")
        XCTAssertEqual(keyUp(0x39, at: 3), "")
        XCTAssertTrue(keyboard.isCapsLockOn)
        keyboard.reset()
        XCTAssertFalse(keyboard.isCapsLockOn)
    }
}
