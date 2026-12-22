import XCTest
@testable import aPlusTerminal

/// The reading of what a host answered. scripts/check-claude-usage.sh checks
/// the other half, the snippet and the command, against real processes.
final class ClaudeUsageHostTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_900_000)
    /// Two running Claude Codes, and a connection whose own terminal is a third.
    private let table = "P 10 ttys001\nP 20 ttys002\nT ttys009\n"
    /// One Claude Code, in the connection's own terminal.
    private let alone = "P 10 ttys009\nT ttys009\n"

    private func file(
        _ pid: Int, fiveHour: String? = "20", fiveHourResets: Int = 1_797_910_000,
        sevenDay: String? = "40", sevenDayResets: Int = 1_798_300_000, context: Int? = nil
    ) -> String {
        var rows = ["F \(pid)"]
        if let fiveHour { rows += ["five_hour \(fiveHour)", "five_hour_resets \(fiveHourResets)"] }
        if let sevenDay { rows += ["seven_day \(sevenDay)", "seven_day_resets \(sevenDayResets)"] }
        if let context { rows.append("context \(context)") }
        rows += ["cost_usd 1.5", "model Opus 5.6", "", ""]
        return rows.joined(separator: "\n")
    }

    private func read(_ answer: String, named: Bool = false) -> ClaudeUsagePresentation? {
        ClaudeUsageHost.sample(from: answer, claudeNamed: named, now: now)?.presentation(at: now)
    }

    func testTheAppCarriesTheSnippetAndTheCommand() {
        XCTAssertTrue(ClaudeUsageHost.snippet.contains("exec <<APLUS_END\n$aplus_in\nAPLUS_END\n"))
        // Pasted under an existing #! line, so it must not bring its own.
        XCTAssertFalse(ClaudeUsageHost.snippet.contains("#!"))
        let command = ClaudeUsageHost.lookCommand
        XCTAssertTrue(command.hasPrefix("/bin/sh -c '"))
        XCTAssertTrue(command.hasSuffix("'"))
        // One line with no quote inside, so any login shell passes it on whole.
        XCTAssertFalse(command.contains("\n"))
        XCTAssertEqual(command.filter { $0 == "'" }.count, 2)
    }

    func testAnOrdinaryTerminalShowsItsOwnClaudeCode() {
        XCTAssertEqual(read(alone + file(10, context: 5)), ClaudeUsagePresentation(
            fiveHourUsedPercentage: 20, sevenDayUsedPercentage: 40, contextUsedPercentage: 5,
            modelDisplayName: "Opus 5.6", totalCostUSD: 1.5, nearLimitUntil: nil
        ))
    }

    func testTheActivePaneDecidesWhoseFiguresShow() {
        let files = file(10, context: 11) + file(20, fiveHour: "35.9", context: 22)
        let first = read(table + "C /dev/ttys009 /dev/ttys001\nC /dev/ttys050 /dev/ttys002\n" + files)
        XCTAssertEqual(first?.contextUsedPercentage, 11)
        XCTAssertEqual(first?.fiveHourUsedPercentage, 20)
        let second = read(table + "C /dev/ttys009 /dev/ttys002\n" + files)
        XCTAssertEqual(second?.contextUsedPercentage, 22)
        XCTAssertEqual(second?.fiveHourUsedPercentage, 35)
    }

    func testAnUnknownTerminalShowsOnlyLimitsAndOnlyWhereClaudeIsNamed() {
        let heads = [
            "P 10 ttys001\n",                                               // no terminal, as under meshyy
            "P 10 ttys001\nT ttys009 ttys010\n",                            // two terminals on one connection
            table,                                                          // a shell in the terminal itself
            table + "C /dev/ttys009 /dev/ttys003\n",                        // a shell in the active pane
            table + "C /dev/ttys009 /dev/ttys001\nC /dev/ttys009 /dev/ttys002\n",
            "P 10 ttys009\nP 20 ttys009\nT ttys009\n"                       // two in one terminal
        ]
        for head in heads {
            let answer = head + file(10, context: 5) + file(20, context: 6)
            XCTAssertNil(read(answer), head)
            XCTAssertEqual(read(answer, named: true), ClaudeUsagePresentation(
                fiveHourUsedPercentage: 20, sevenDayUsedPercentage: 40, contextUsedPercentage: nil,
                modelDisplayName: nil, totalCostUSD: nil, nearLimitUntil: nil, isOfAnotherSession: true
            ), head)
        }
    }

    func testAnEndedClaudeCodeDoesNotCount() {
        XCTAssertNil(read("T ttys009\n" + file(10, context: 5), named: true))
        XCTAssertNil(read("", named: true))
    }

    func testALimitNeedsAResetThatIsAheadAndNear() {
        for reset in [1_797_899_999, 1_797_900_000, 1_798_600_000, 0] {
            let usage = read(alone + file(10, fiveHour: "95", fiveHourResets: reset, context: 5))
            XCTAssertNil(usage?.fiveHourUsedPercentage, "\(reset)")
            XCTAssertNil(usage?.nearLimitUntil, "\(reset)")
            XCTAssertEqual(usage?.sevenDayUsedPercentage, 40, "\(reset)")
        }
        XCTAssertNil(read(alone + "F 10\nfive_hour 50\ncontext 3\n")?.fiveHourUsedPercentage)
    }

    /// The session on screen is 10. The other one, 20, is near both its limits.
    /// Nothing says whose account that is, so nothing of it shows on 10.
    func testLimitsAndWarningsComeOnlyFromTheSessionOnScreen() {
        let ended = 1_797_899_000
        let cases: [(what: String, own: String, fiveHour: Int?, sevenDay: Int?)] = [
            ("it has both limits", file(10, context: 11), 20, 40),
            ("it has just started", file(10, fiveHour: nil, sevenDay: nil), nil, nil),
            ("it is paid per use", file(10, fiveHour: nil, sevenDay: nil, context: 11), nil, nil),
            ("it has no weekly figure", file(10, sevenDay: nil), 20, nil),
            ("it has no five hours", file(10, fiveHour: nil), nil, 40),
            ("its own window has ended", file(10, fiveHourResets: ended), nil, 40)
        ]
        for each in cases {
            let another = file(20, fiveHour: "95", sevenDay: "97", context: 22)
            for named in [false, true] {
                let usage = read(table + "C ttys009 ttys001\n" + each.own + another, named: named)
                XCTAssertEqual(usage?.fiveHourUsedPercentage, each.fiveHour, each.what)
                XCTAssertEqual(usage?.sevenDayUsedPercentage, each.sevenDay, each.what)
                XCTAssertNil(usage?.nearLimitUntil, each.what)
                XCTAssertEqual(usage?.isOfAnotherSession, false, each.what)
                XCTAssertEqual(usage?.modelDisplayName, "Opus 5.6", each.what)
                XCTAssertEqual(usage?.totalCostUSD, 1.5, each.what)
            }
        }
        let near = read(table + "C ttys009 ttys002\n" + file(10) + file(20, fiveHour: "95"))
        XCTAssertNotNil(near?.nearLimitUntil, "Its own limit still warns")
    }

    /// It runs in the terminal on screen and has written nothing: not in that
    /// terminal itself, and not in a tmux pane.
    func testAClaudeCodeWithoutFiguresShowsNoOtherSessionsLimits() {
        let another = "P 20 ttys002\n"
        let near = file(20, fiveHour: "95", sevenDay: "97", context: 22)
        XCTAssertNil(read("N ttys009\n" + another + "T ttys009\n" + near, named: true))
        XCTAssertNil(read("N ttys001\n" + another + "T ttys009\nC /dev/ttys009 /dev/ttys001\n" + near, named: true))
        // It runs somewhere else, so it says nothing about the screen.
        XCTAssertEqual(
            read("N ttys001\n" + another + "T ttys009\n" + near, named: true)?.isOfAnotherSession, true)
        // One with figures and one without in one terminal, as when the first
        // has started the second.
        XCTAssertEqual(read("N ttys009\n" + alone + file(10, context: 5))?.contextUsedPercentage, 5)
    }

    /// The session on screen cannot be told. 10 and 20 run somewhere.
    func testLimitsOfAnotherSessionNeedOneAccountAndNeverWarn() {
        let other = 1_798_400_000
        let near = file(10, fiveHour: "95", sevenDay: "97")
        let cases: [(what: String, files: String, fiveHour: Int?, sevenDay: Int?)] = [
            ("both windows end together", near + file(20), 95, 97),
            ("one has no limits", near + file(20, fiveHour: nil, sevenDay: nil), 95, 97),
            ("the five hours do not end together", near + file(20, fiveHourResets: 1_797_905_000), nil, nil),
            ("the weeks do not end together", near + file(20, sevenDayResets: other), nil, nil),
            ("one has no weekly figure", near + file(20, sevenDay: nil), nil, nil),
            ("one has no five hours", near + file(20, fiveHour: nil), nil, nil),
            ("there is only one", near, 95, 97),
            ("there is only one, without a weekly figure", file(10, fiveHour: "95", sevenDay: nil), 95, nil)
        ]
        for each in cases {
            XCTAssertNil(read(table + each.files), each.what)
            let usage = read(table + each.files, named: true)
            XCTAssertEqual(usage?.fiveHourUsedPercentage, each.fiveHour, each.what)
            XCTAssertEqual(usage?.sevenDayUsedPercentage, each.sevenDay, each.what)
            XCTAssertNil(usage?.nearLimitUntil, each.what)
            XCTAssertEqual(usage?.isOfAnotherSession, usage == nil ? nil : true, each.what)
        }
    }

    func testOveruseIsAHundredPercent() {
        XCTAssertEqual(read(alone + file(10, fiveHour: "104.2"))?.fiveHourUsedPercentage, 100)
    }

    func testHostileAnswersShowNothing() {
        let own = alone + "F 10\n"
        let rows = [
            "five_hour nan", "context inf", "context -1", "context +1", "context 1e2", "context 0x10", "cost_usd 1e400",
            "context " + String(repeating: "1", count: 21), "context 5\u{0}", "context 5 5", "context \u{0665}",
            "model \u{202E}evil", "model a\u{0}b", "model " + String(repeating: "x", count: 65),
            "\u{1B}]0;x\u{7}", "context", "", "F", "T", "N", "P 10", "C a", String(repeating: "context ", count: 4000)
        ]
        for row in rows { XCTAssertNil(read(own + row, named: true), row) }
    }

    func testNoAnswerCanStopTheApp() {
        var generator = SystemRandomNumberGenerator()
        let letters = Array("TCPNF 0159ty/dev\ncontext.-e\u{1B}é".utf8)
        for _ in 0..<3000 {
            let bytes = (0..<Int.random(in: 0...200)).map { _ in letters.randomElement(using: &generator) ?? 0 }
            _ = read(alone + "F 10\n" + String(decoding: bytes, as: UTF8.self), named: Bool.random())
        }
    }
}
