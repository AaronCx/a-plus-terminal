import XCTest
@testable import aPlusTerminal

/// What a session does with the terminal when the person sends something, and
/// when the host asks for something.
@MainActor
final class TerminalSessionInputTests: XCTestCase {
    private func bareSession() -> TerminalSession {
        let temporary = FileManager.default.temporaryDirectory
        let suffix = UUID().uuidString
        return TerminalSession(
            server: Server(name: "t", host: "127.0.0.1", username: "t"),
            keyStore: KeyStore(
                secrets: InMemorySecretStore(),
                metadataURL: temporary.appendingPathComponent("ik-\(suffix).json")
            ),
            serverStore: ServerStore(fileURL: temporary.appendingPathComponent("is-\(suffix).json")),
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            settings: AppSettings(defaults: UserDefaults(suiteName: "SessionInput-\(suffix)")!),
            profiles: ProfileStore(
                agents: [],
                multiplexers: [MultiplexerProfile(id: "none", displayName: "None (raw shell)")]
            )
        )
    }

    /// A session with 300 lines of output, scrolled up by 50.
    private func scrolledUpSession() -> TerminalSession {
        let session = bareSession()
        let view = session.terminalView
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        view.layoutIfNeeded()
        view.feed(text: (1...300).map { "line \($0)" }.joined(separator: "\r\n"))
        view.scrollUp(lines: 50)
        XCTAssertLessThan(view.scrollPosition, 1)
        return session
    }

    /// Output no longer moves a scrolled-up view, so what the person sends
    /// has to: the key bar, Paste and dictation go round the view's own
    /// `send`, which does it for typing.
    func testWhatThePersonSendsShowsTheNewestLine() {
        let sends: [(String, (TerminalSession) -> Void)] = [
            ("a key of the bar", { $0.bridge.sendKey(.up) }),
            ("Paste", { $0.bridge.paste("ls") }),
            ("dictation", { $0.sendInput(Data("ls\r".utf8)) }),
        ]
        for (name, send) in sends {
            let session = scrolledUpSession()
            send(session)
            XCTAssertEqual(session.terminalView.scrollPosition, 1, "\(name) left the view in the scrollback")
        }
    }

    /// Command-V and Paste in the edit menu call the view's `paste`. The text
    /// goes the way of the key bar's Paste, which takes control characters out.
    func testPasteOfTheSystemGoesTheWayOfTheKeyBar() {
        let session = scrolledUpSession()
        var sent: [String] = []
        session.bridge.sendData = { sent.append(String(decoding: $0, as: UTF8.self)) }
        session.terminalView.feed(text: "\u{1B}[?2004h")
        UIPasteboard.general.string = "one\u{1B}[201~\ntwo"
        session.terminalView.paste(nil)
        XCTAssertEqual(sent, ["\u{1B}[200~one[201~\ntwo\u{1B}[201~"])
    }

    func testWhatTheAppSendsByItselfLeavesTheViewWhereItIs() {
        let session = scrolledUpSession()
        let place = session.terminalView.contentOffset.y
        session.sendInput(Data("\u{1B}[<64;10;10M".utf8), countsAsResponse: false)
        session.terminalView.feed(text: "\u{1B}[c")  // answered by the emulator
        XCTAssertEqual(session.terminalView.contentOffset.y, place, accuracy: 1)
    }

    /// OSC 52 lets a host write the clipboard. Reading it is refused: twice,
    /// by the session and by the default of SwiftTerm's delegate protocol.
    /// This holds the outcome and stays green without the session's own line;
    /// it turns red when the session answers, or SwiftTerm past the session.
    func testTheHostCannotReadTheClipboard() {
        let session = bareSession()
        var writes: [Data] = []
        session.onSendInput = { data, _ in writes.append(data) }
        for selection in ["c", "", "p"] {
            session.terminalView.feed(text: "\u{1B}]52;\(selection);?\u{07}")
        }
        XCTAssertEqual(writes, [], "a clipboard query was answered")
    }
}
