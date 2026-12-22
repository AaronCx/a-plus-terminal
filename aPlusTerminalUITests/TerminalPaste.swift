import UIKit
import XCTest

extension XCUIApplication {
    /// Puts `text` into the terminal over the shared pasteboard and the key
    /// bar's Paste button: XCUITest's keyboard-focus detection is unreliable
    /// for a custom UIKeyInput view. A line end after the text is pressed as a
    /// key. Pasted, it would run nothing: a shell that asks for bracketed paste
    /// (zsh, newer bash) takes it as part of the text.
    func pasteIntoTerminal(_ text: String) {
        let line = text.trimmingCharacters(in: .newlines)
        if !line.isEmpty {
            UIPasteboard.general.string = line
            buttons["Paste"].tap()
            // The first paste per install raises the system's alert.
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow Paste"]
            if allow.waitForExistence(timeout: 3) { allow.tap() }
        }
        guard text != line else { return }
        // A simulator with a hardware keyboard has the on-screen one below the
        // edge of the screen. (`.return` types nothing there.)
        let onScreen = keyboards.buttons["Return"]
        if onScreen.isHittable { onScreen.tap() } else { typeKey("\n", modifierFlags: []) }
    }
}
