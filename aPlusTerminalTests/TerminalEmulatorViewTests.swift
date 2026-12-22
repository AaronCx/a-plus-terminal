import SwiftTerm
import UIKit
import XCTest
@testable import aPlusTerminal

/// What the app needs from SwiftTerm, checked through its own view class: a
/// SwiftTerm bump has to keep these green.
@MainActor
final class TerminalEmulatorViewTests: XCTestCase {
    /// Everything the view writes to the host.
    private final class Host: TerminalViewDelegate {
        var written: [String] = []

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            written.append(String(decoding: data, as: UTF8.self))
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }

    private func makeView() -> (view: TerminalEmulatorView, host: Host) {
        let view = TerminalEmulatorView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let host = Host()
        view.terminalDelegate = host
        return (view, host)
    }

    private func firstLine(_ view: TerminalEmulatorView) -> String {
        view.getTerminal().getLine(row: 0)?.translateToString(trimRight: true) ?? ""
    }

    // MARK: - Output that must not stop the app

    /// GHSA-9jmh-5x69-6m2p: seven bytes from any host ended the process in
    /// SwiftTerm 1.13.0. A DECRQSS whose argument is half a UTF-8 character.
    func testAStatusRequestCutInsideACharacterDoesNotStopTheApp() {
        let (view, _) = makeView()
        view.feed(byteArray: [0x1B, 0x50, 0x24, 0x71, 0xC3, 0x1B, 0x5C])
        view.feed(text: "still here")
        XCTAssertEqual(firstLine(view), "still here")
    }

    /// A checksum request (DECRQCRA) over a screen whose code points add up
    /// to more than 32 bits ends the process in 1.21.0 unless the request is
    /// refused: `isProcessTrusted` is what refuses it.
    func testAChecksumRequestIsRefused() {
        let (view, host) = makeView()
        let terminal = view.getTerminal()
        let cell = "a" + String(repeating: "\u{E01EF}", count: 4)
        let cells = terminal.cols * terminal.rows
        XCTAssertGreaterThan(cells * 4 * 0xE01EF, Int(UInt32.max), "this screen would not overflow the sum")
        view.feed(text: String(repeating: cell, count: cells))

        view.feed(text: "\u{1B}[1;1;1;1;\(terminal.rows);\(terminal.cols)*y")
        XCTAssertEqual(host.written, ["\u{1B}P1!~0000\u{1B}\\"], "the request was not refused")
    }

    // MARK: - What a tap and a key send

    /// SwiftTerm can answer a tap on a prompt marked with OSC 133 by typing
    /// arrow keys. The app does not offer that.
    func testATapOnAMarkedPromptSendsNothing() {
        let (view, host) = makeView()
        let terminal = view.getTerminal()
        view.feed(text: "\u{1B}]133;A;cl=line\u{07}$ \u{1B}]133;B\u{07}hello world")
        XCTAssertFalse(terminal.handleSemanticPromptClick(at: Position(col: 4, row: 0)))
        XCTAssertEqual(host.written, [])

        // The same prompt does send with the feature on: the check above is
        // about the setting, not about a prompt SwiftTerm did not recognise.
        terminal.semanticPromptClickBehavior = .enabled
        XCTAssertTrue(terminal.handleSemanticPromptClick(at: Position(col: 4, row: 0)))
        XCTAssertFalse(host.written.isEmpty)
    }

    private final class ScriptedKey: UIKey {
        private let usage: UIKeyboardHIDUsage
        private let flags: UIKeyModifierFlags
        private let text: String

        init(_ usage: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags, _ text: String) {
            self.usage = usage
            self.flags = flags
            self.text = text
            super.init()
        }

        required init?(coder: NSCoder) { nil }

        override var keyCode: UIKeyboardHIDUsage { usage }
        override var characters: String { text }
        override var charactersIgnoringModifiers: String { text }
        override var modifierFlags: UIKeyModifierFlags { flags }
    }

    private final class ScriptedPress: UIPress {
        private let scripted: UIKey

        init(_ key: UIKey) {
            scripted = key
            super.init()
        }

        override var key: UIKey? { scripted }
    }

    /// Stands where UIKit's text input does, at the end of the responder
    /// chain: a press that nobody took is typed.
    private final class TextInput: UIView {
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let view = subviews.first as? TerminalEmulatorView
            for case let key? in presses.map(\.key) where !key.characters.isEmpty { view?.insertText(key.characters) }
        }
    }

    /// What a hardware key writes, pressed and let go.
    private func written(_ usage: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags, _ text: String = "",
                         after output: String = "", intercept: ((String) -> Bool)? = nil) -> [String] {
        let (view, host) = makeView()
        view.interceptInsert = intercept
        let textInput = TextInput()
        textInput.addSubview(view)
        view.feed(text: output)
        let presses: Set<UIPress> = [ScriptedPress(ScriptedKey(usage, flags, text))]
        view.pressesBegan(presses, with: nil)
        view.pressesEnded(presses, with: nil)
        XCTAssertTrue(view.optionAsMetaKey, "Option no longer works as Meta after the key")
        return host.written
    }

    /// Option with Left or Right jumps a word in every shell. The newer
    /// ESC[1;3D is unbound in zsh, which types its last characters instead.
    func testOptionArrowsStillJumpAWord() {
        XCTAssertEqual(written(.keyboardLeftArrow, .alternate), ["\u{1B}b"])
        XCTAssertEqual(written(.keyboardRightArrow, .alternate), ["\u{1B}f"])

        XCTAssertEqual(written(.keyboardLeftArrow, []), ["\u{1B}[D"])
        XCTAssertEqual(written(.keyboardLeftArrow, .control), ["\u{1B}[1;5D"])
    }

    /// A program that switched on the kitty keyboard protocol asked for the
    /// modifiers and gets them.
    func testOptionArrowsKeepTheirModifierForAProgramThatAskedForIt() {
        XCTAssertEqual(written(.keyboardLeftArrow, .alternate, after: "\u{1B}[>1u"), ["\u{1B}[1;3D"])
    }

    /// The number pad types, as every other key with a character does: also
    /// for a program that switched on application keypad mode (ESC =), which
    /// SwiftTerm would send ESC O u for the 5. Sticky Ctrl and the tmux
    /// prefix see only what is typed.
    func testTheNumberPadTypes() {
        let keys: [(UIKeyboardHIDUsage, String)] = [
            (.keypad0, "0"), (.keypad1, "1"), (.keypad5, "5"), (.keypad9, "9"), (.keypadPeriod, "."),
            (.keypadPlus, "+"), (.keypadHyphen, "-"), (.keypadAsterisk, "*"), (.keypadSlash, "/"),
            (.keypadEqualSign, "="), (.keypadComma, ","),
        ]
        for output in ["", "\u{1B}="] {
            for (usage, text) in keys {
                XCTAssertEqual(written(usage, .numericPad, text, after: output), [text], "after \(output.debugDescription)")
                var typed: [String] = []
                XCTAssertEqual(written(usage, .numericPad, text, after: output) { typed.append($0); return true }, [])
                XCTAssertEqual(typed, [text], "sticky Ctrl and the prefix did not see the key")
            }
            XCTAssertEqual(written(.keypadEnter, .numericPad, "\n", after: output), ["\r"])
        }
    }

    /// With Control, and for a program with the kitty protocol, SwiftTerm
    /// encodes the number pad.
    func testTheNumberPadIsEncodedWhereThatWasAskedFor() {
        var typed: [String] = []
        XCTAssertEqual(written(.keypad5, [.numericPad, .control], "5") { typed.append($0); return true }, ["5"])
        XCTAssertEqual(written(.keypad5, .numericPad, "5", after: "\u{1B}[>1u") { typed.append($0); return true },
                       ["\u{1B}[57404u"])
        XCTAssertEqual(typed, [])
    }

    /// Command with an arrow sends the arrow, as before SwiftTerm 1.21.0.
    func testCommandWithAnArrowSendsTheArrow() {
        let arrows: [(UIKeyboardHIDUsage, String)] = [
            (.keyboardUpArrow, "A"), (.keyboardDownArrow, "B"), (.keyboardRightArrow, "C"), (.keyboardLeftArrow, "D"),
        ]
        for (usage, letter) in arrows {
            XCTAssertEqual(written(usage, .command), ["\u{1B}[" + letter])
            XCTAssertEqual(written(usage, .command, after: "\u{1B}[?1h"), ["\u{1B}O" + letter])
        }

        let (view, host) = makeView()
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        for usage in [UIKeyboardHIDUsage.keyboardLeftArrow, .keyboardEscape, .keyboardTab] {
            view.pressesBegan([ScriptedPress(ScriptedKey(usage, .command, ""))], with: nil)
        }
        XCTAssertEqual(host.written, [], "the key belongs to the input method")
    }

    /// The same for the other keys that type nothing.
    func testCommandWithAKeyThatTypesNothingSendsThatKey() {
        let keys: [(UIKeyboardHIDUsage, String)] = [
            (.keyboardEscape, "\u{1B}"), (.keyboardTab, "\t"), (.keyboardDeleteForward, "\u{1B}[3~"),
            (.keyboardF1, "\u{1B}OP"), (.keyboardF5, "\u{1B}[15~"), (.keyboardF11, "\u{1B}[23~"),
        ]
        for (usage, bytes) in keys {
            XCTAssertEqual(written(usage, .command), [bytes])
        }
        XCTAssertEqual(written(.keyboardTab, [.command, .shift]), ["\u{1B}[Z"])

        for (usage, letter) in [(.keyboardHome, "H"), (.keyboardEnd, "F")] as [(UIKeyboardHIDUsage, String)] {
            XCTAssertEqual(written(usage, .command), ["\u{1B}[" + letter])
            XCTAssertEqual(written(usage, .command, after: "\u{1B}[?1h"), ["\u{1B}O" + letter])
        }

        // The page keys scroll, and go to a program that takes the cursor keys.
        XCTAssertEqual(written(.keyboardPageUp, .command, after: "\u{1B}[?1h"), ["\u{1B}[5~"])
        XCTAssertEqual(written(.keyboardPageDown, .command, after: "\u{1B}[?1h"), ["\u{1B}[6~"])
        let (view, host) = makeView()
        view.feed(text: String(repeating: "line\r\n", count: 300))
        let end = view.contentOffset.y
        view.pressesBegan([ScriptedPress(ScriptedKey(.keyboardPageUp, .command, ""))], with: nil)
        XCTAssertLessThan(view.contentOffset.y, end)
        view.pressesBegan([ScriptedPress(ScriptedKey(.keyboardPageDown, .command, ""))], with: nil)
        XCTAssertEqual(view.contentOffset.y, end, accuracy: 1)
        XCTAssertEqual(host.written, [])

        // A key that types is the system's: Command-C copies.
        XCTAssertEqual(written(.keyboardC, .command), [])
    }

    /// Page Up and Page Down do the same with Shift, Control, Option or
    /// Command as alone, as before SwiftTerm 1.21.0: they scroll, or go to a
    /// program that takes the cursor keys or the whole screen.
    func testThePageKeysScrollWithAnyModifier() {
        for modifier in [.shift, .control, .alternate, .command, [.shift, .control]] as [UIKeyModifierFlags] {
            let (view, host) = makeView()
            view.feed(text: String(repeating: "line\r\n", count: 300))
            let end = view.contentOffset.y
            let page = CGFloat(view.getTerminal().rows - 1) * view.font.lineHeight
            view.pressesBegan([ScriptedPress(ScriptedKey(.keyboardPageUp, modifier, ""))], with: nil)
            XCTAssertLessThan(view.contentOffset.y, end - 0.8 * page, "\(modifier)")
            view.pressesBegan([ScriptedPress(ScriptedKey(.keyboardPageDown, modifier, ""))], with: nil)
            XCTAssertEqual(view.contentOffset.y, end, accuracy: 1, "\(modifier)")
            XCTAssertEqual(host.written, [], "\(modifier)")

            for output in ["\u{1B}[?1h", "\u{1B}[?1049h"] {
                XCTAssertEqual(written(.keyboardPageUp, modifier, after: output), ["\u{1B}[5~"], "\(modifier)")
                XCTAssertEqual(written(.keyboardPageDown, modifier, after: output), ["\u{1B}[6~"], "\(modifier)")
            }
        }
        // A program with the kitty protocol gets the modifier.
        XCTAssertEqual(written(.keyboardPageUp, .shift, after: "\u{1B}[?1h\u{1B}[>1u"), ["\u{1B}[5;2~"])
    }

    // MARK: - Drawing

    /// A block cursor shows the character it stands on, also after a program
    /// has reset the cursor's colour, and on a screen in reverse video.
    func testTheCharacterUnderTheCursorCanBeSeen() throws {
        for (state, name) in [("", "as it starts"), ("\u{1B}]12;red\u{07}\u{1B}]112\u{07}", "after a reset"), ("\u{1B}[?5h", "in reverse")] {
            let (view, _) = makeView()
            view.caretViewTracksFocus = false  // no window, so no focus
            view.layoutIfNeeded()
            view.feed(text: state + "\u{1B}[2 qM\u{1B}[H")
            let drawn = expectation(description: "drawn")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { drawn.fulfill() }
            wait(for: [drawn], timeout: 10)

            let cursor = try XCTUnwrap(view.subviews.first { String(describing: type(of: $0)) == "CaretView" })
            let (width, height) = (Int(cursor.bounds.width), Int(cursor.bounds.height))
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                UIGraphicsPushContext(context)
                cursor.draw(cursor.bounds)
                UIGraphicsPopContext()
            }
            let greens = stride(from: 1, to: pixels.count, by: 4).map { Int(pixels[$0]) }
            let contrast = try XCTUnwrap(greens.max()) - (try XCTUnwrap(greens.min()))
            XCTAssertGreaterThan(contrast, 60, "\(name): one colour all over")
        }
    }

    /// Cells are drawn on a transparent ground: an opaque view shows doubled
    /// text there while scrolling.
    func testTheViewIsNotOpaque() {
        XCTAssertFalse(makeView().view.isOpaque)
    }
}
