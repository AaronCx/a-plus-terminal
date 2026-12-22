import SwiftTerm
import XCTest
@testable import aPlusTerminal

/// Sticky-Ctrl chord behavior (§4.2): tap ctrl, tap C → 0x03.
@MainActor
final class TerminalBridgeTests: XCTestCase {
    private func makeBridge() -> (TerminalBridge, sent: () -> [Data]) {
        let bridge = TerminalBridge()
        var sent: [Data] = []
        bridge.sendData = { sent.append($0) }
        return (bridge, { sent })
    }

    func testCtrlCSendsETXOnce() {
        let (bridge, sent) = makeBridge()
        bridge.ctrlActive = true

        XCTAssertTrue(bridge.handleInsert("c"), "chord must consume the keystroke")
        XCTAssertEqual(sent(), [Data([0x03])], "Ctrl-C is the Claude Code interrupt")
        XCTAssertFalse(bridge.ctrlActive, "sticky Ctrl disarms after one use")

        XCTAssertFalse(bridge.handleInsert("c"), "next keystroke passes through")
        XCTAssertEqual(sent().count, 1)
    }

    func testCtrlChordsAcrossTheControlRange() {
        let (bridge, sent) = makeBridge()
        for (key, expected) in [("a", 0x01), ("z", 0x1A), ("[", 0x1B), ("_", 0x1F)] {
            bridge.ctrlActive = true
            XCTAssertTrue(bridge.handleInsert(key))
            XCTAssertEqual(sent().last, Data([UInt8(expected)]), "ctrl-\(key)")
        }
    }

    func testCtrlSpaceAndQuestionMark() {
        let (bridge, sent) = makeBridge()
        bridge.ctrlActive = true
        XCTAssertTrue(bridge.handleInsert(" "))
        XCTAssertEqual(sent().last, Data([0x00]), "Ctrl-Space is NUL")

        bridge.ctrlActive = true
        XCTAssertTrue(bridge.handleInsert("?"))
        XCTAssertEqual(sent().last, Data([0x7F]), "Ctrl-? is DEL")
    }

    func testUnmappableCharacterDisarmsAndPassesThrough() {
        let (bridge, sent) = makeBridge()
        bridge.ctrlActive = true
        XCTAssertFalse(bridge.handleInsert("é"), "non-ASCII inserts normally")
        XCTAssertTrue(sent().isEmpty)
        XCTAssertFalse(bridge.ctrlActive, "ctrl still disarms — no surprise control codes later")
    }

    func testInactiveCtrlNeverIntercepts() {
        let (bridge, sent) = makeBridge()
        XCTAssertFalse(bridge.handleInsert("c"))
        XCTAssertTrue(sent().isEmpty)
    }

    func testStickyPrefixPrependsToTypedKey() {
        let (bridge, sent) = makeBridge()
        bridge.prefixActive = true
        XCTAssertTrue(bridge.handleInsert("c"), "prefix chord must consume the keystroke")
        XCTAssertEqual(sent(), [Data([0x02, 0x63])], "C-b then c — new tmux window")
        XCTAssertFalse(bridge.prefixActive, "prefix disarms after one use")
        XCTAssertFalse(bridge.handleInsert("c"), "next keystroke passes through")
    }

    func testPrefixCombinesWithCtrlChord() {
        let (bridge, sent) = makeBridge()
        bridge.prefixActive = true
        bridge.ctrlActive = true
        XCTAssertTrue(bridge.handleInsert("c"))
        XCTAssertEqual(sent(), [Data([0x02, 0x03])], "C-b + Ctrl-C")
    }

    func testPrefixAppliesToAccessoryArrows() {
        let (bridge, sent) = makeBridge()
        bridge.prefixActive = true
        bridge.sendKey(.up)
        XCTAssertEqual(sent(), [Data([0x02, 0x1B, 0x5B, 0x41])], "C-b + Up — tmux pane navigation")
        XCTAssertFalse(bridge.prefixActive)
    }

    func testArrowKeysHonorApplicationCursorMode() {
        XCTAssertEqual(TerminalKey.up.bytes(applicationCursor: false), [0x1B, 0x5B, 0x41])  // ESC [ A
        XCTAssertEqual(TerminalKey.up.bytes(applicationCursor: true), [0x1B, 0x4F, 0x41])   // ESC O A
    }

    func testHomeEndHonorApplicationCursorMode() {
        XCTAssertEqual(TerminalKey.home.bytes(applicationCursor: false), [0x1B, 0x5B, 0x48])  // ESC [ H
        XCTAssertEqual(TerminalKey.home.bytes(applicationCursor: true), [0x1B, 0x4F, 0x48])   // ESC O H
        XCTAssertEqual(TerminalKey.end.bytes(applicationCursor: false), [0x1B, 0x5B, 0x46])   // ESC [ F
        XCTAssertEqual(TerminalKey.end.bytes(applicationCursor: true), [0x1B, 0x4F, 0x46])    // ESC O F
    }

    func testStickyCtrlIsConsumedByAccessoryKeyAndDoesNotLeak() {
        let (bridge, sent) = makeBridge()
        bridge.ctrlActive = true
        bridge.sendKey(.tab)  // no Ctrl-Tab chord exists — sends plain Tab
        XCTAssertEqual(sent(), [Data([0x09])], "accessory key is sent normally")
        XCTAssertFalse(bridge.ctrlActive, "sticky Ctrl must disarm, never leak onto the next key")

        // The next typed character must therefore be unaffected.
        XCTAssertFalse(bridge.handleInsert("c"), "Ctrl already disarmed — plain c, no 0x03")
        XCTAssertEqual(sent().count, 1, "no stray control byte was emitted")
    }

    // MARK: - Paste

    /// What Paste sends for `text` to a program whose output so far is
    /// `output`.
    private func pasted(_ text: String, after output: String, prefix: Bool = false) -> [String] {
        let (bridge, sent) = makeBridge()
        let view = TerminalEmulatorView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        bridge.terminalView = view
        view.feed(text: output)
        bridge.prefixActive = prefix
        bridge.paste(text)
        return sent().map { String(decoding: $0, as: UTF8.self) }
    }

    /// ESC[?2004h: the program asks for pastes to be marked (mode 2004).
    private let asksForMarks = "\u{1B}[?2004h"

    func testPasteSendsTheTextAsItIsToAProgramThatDidNotAskForMarks() {
        let text = "echo one\r\necho two\n\ttabbed \u{1B}[31m é 日本 👩‍💻"
        XCTAssertEqual(pasted(text, after: ""), [text])
        XCTAssertEqual(pasted(text, after: asksForMarks + "\u{1B}[?2004l"), [text], "the program took its request back")
    }

    func testPasteMarksSeveralLinesForAProgramThatAskedForIt() {
        XCTAssertEqual(pasted("echo one\necho two\n", after: asksForMarks),
                       ["\u{1B}[200~echo one\necho two\n\u{1B}[201~"],
                       "one write, the lines as they are, between the two marks")
        XCTAssertEqual(pasted("a\r\nb\tc é 日本 👩‍💻", after: asksForMarks),
                       ["\u{1B}[200~a\r\nb\tc é 日本 👩‍💻\u{1B}[201~"])
    }

    /// Text that carries the end mark would close the paste early, and the
    /// program would take the rest as typed: "rm" would run.
    func testPastedTextCannotEndThePaste() {
        let end = "\u{1B}[201~"
        for text in ["safe\(end)\nrm -rf x\n",
                     "safe\u{1B}[20\(end)1~\nrm -rf x\n",  // a second mark once the first is cut out
                     "safe\u{9B}201~\nrm -rf x\n",         // the one-character form of ESC [
                     "safe\u{03}\nrm -rf x\n"] {            // Ctrl-C, which the host's terminal acts on
            let sent = pasted(text, after: asksForMarks)
            XCTAssertEqual(sent.count, 1)
            let whole = sent.first ?? ""
            XCTAssertTrue(whole.hasPrefix("\u{1B}[200~safe"), whole.debugDescription)
            XCTAssertTrue(whole.hasSuffix("\nrm -rf x\n" + end), whole.debugDescription)
            let body = whole.dropFirst(6).dropLast(6).unicodeScalars
            XCTAssertFalse(body.contains { ["\u{1B}", "\u{9B}", "\u{03}"].contains($0) }, whole.debugDescription)
        }
    }

    func testAnArmedPrefixGoesBeforeTheMarks() {
        XCTAssertEqual(pasted("x", after: asksForMarks, prefix: true), ["\u{02}\u{1B}[200~x\u{1B}[201~"])
        XCTAssertEqual(pasted("x", after: "", prefix: true), ["\u{02}x"])
    }

    func testAnEmptyPasteSendsNothing() {
        XCTAssertEqual(pasted("", after: asksForMarks), [])
    }
}
