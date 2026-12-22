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

    func testTheActivePaneDecidesTheContextAndTheHighestFigureIsTheLimit() {
        let files = file(10, context: 11) + file(20, fiveHour: "35.9", context: 22)
        let first = read(table + "C /dev/ttys009 /dev/ttys001\nC /dev/ttys050 /dev/ttys002\n" + files)
        XCTAssertEqual(first?.contextUsedPercentage, 11)
        XCTAssertEqual(first?.fiveHourUsedPercentage, 35, "The other session heard of the account last")
        XCTAssertEqual(read(table + "C /dev/ttys009 /dev/ttys002\n" + files)?.contextUsedPercentage, 22)
    }

    func testAnUnknownTerminalShowsOnlyLimitsAndOnlyWhereClaudeIsNamed() {
        let heads = [
            "P 10 ttys001\n",                                               // no terminal, as under meshyy
            "P 10 ttys001\nT ttys009 ttys010\n",                            // two terminals on one connection
            table,                                                          // a shell in the terminal itself
            table + "C /dev/ttys009 /dev/ttys003\n",                        // a shell in the active pane
            table + "C /dev/ttys009 /dev/ttys001\nC /dev/ttys009 /dev/ttys002\n",
            "P 10 ttys009\nP 20 ttys009\nT ttys009\n"                       // two in one terminal, one stopped
        ]
        for head in heads {
            let answer = head + file(10, context: 5) + file(20, context: 6)
            XCTAssertNil(read(answer), head)
            XCTAssertEqual(read(answer, named: true), ClaudeUsagePresentation(
                fiveHourUsedPercentage: 20, sevenDayUsedPercentage: 40, contextUsedPercentage: nil,
                modelDisplayName: nil, totalCostUSD: nil, nearLimitUntil: nil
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

    func testTwoAccountsAreNotMixed() {
        let files = file(10, context: 11) + file(20, fiveHour: "95", fiveHourResets: 1_797_905_000, context: 22)
        XCTAssertEqual(read(table + "C ttys009 ttys001\n" + files)?.fiveHourUsedPercentage, 20)
        XCTAssertEqual(read(table + "C ttys009 ttys002\n" + files)?.fiveHourUsedPercentage, 95)
        XCTAssertNil(read(table + files, named: true), "Either account could be the one on screen")
    }

    /// The session on screen is 10, and 20 is another one.
    func testAnotherSessionCountsOnlyWhenItIsOfTheSameAccount() {
        let ended = 1_797_899_000, other = 1_798_400_000
        let cases: [(what: String, own: String, another: String, fiveHour: Int?, sevenDay: Int?)] = [
            ("its own window has ended",
             file(10, fiveHour: "10", fiveHourResets: ended), file(20, fiveHour: "95"), nil, 40),
            ("it has no weekly figure",
             file(10, fiveHour: "10", sevenDay: nil), file(20, fiveHourResets: 1_797_905_000, sevenDay: "97"), 10, nil),
            ("the five hours end together, the weeks do not",
             file(10, fiveHour: "10"), file(20, fiveHour: "95", sevenDay: "97", sevenDayResets: other), 10, 40),
            ("the five hours end together, and no week is known",
             file(10, fiveHour: "10", sevenDay: nil), file(20, fiveHour: "95", sevenDay: nil), 10, nil),
            ("the weeks end together, the five hours do not",
             file(10, fiveHour: "10"), file(20, fiveHour: "95", fiveHourResets: 1_797_905_000, sevenDay: "97"), 10, 40),
            ("both end together", file(10, fiveHour: "10"), file(20, fiveHour: "35", sevenDay: "41"), 35, 41),
            ("the same week, and no five hours of its own",
             file(10, fiveHour: nil), file(20, fiveHour: "35", sevenDay: "41"), 35, 41)
        ]
        for each in cases {
            let usage = read(table + "C ttys009 ttys001\n" + each.own + each.another)
            XCTAssertEqual(usage?.fiveHourUsedPercentage, each.fiveHour, each.what)
            XCTAssertEqual(usage?.sevenDayUsedPercentage, each.sevenDay, each.what)
            XCTAssertNil(usage?.nearLimitUntil, each.what)
        }
    }

    func testASessionThatIsPaidPerUseDoesNotShowAnotherSessionsLimits() {
        let subscribed = file(20, fiveHour: "95", context: 22)
        let screen = table + "C ttys009 ttys001\n"
        // It has had an answer, and the answer named no limit.
        let paid = read(screen + file(10, fiveHour: nil, sevenDay: nil, context: 11) + subscribed)
        XCTAssertNil(paid?.fiveHourUsedPercentage)
        XCTAssertNil(paid?.sevenDayUsedPercentage)
        XCTAssertEqual(paid?.totalCostUSD, 1.5)
        // It has had none yet: the account's limits are the best there is.
        let fresh = read(screen + file(10, fiveHour: nil, sevenDay: nil) + subscribed)
        XCTAssertEqual(fresh?.fiveHourUsedPercentage, 95)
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
            "\u{1B}]0;x\u{7}", "context", "", "F", "T", "P 10", "C a", String(repeating: "context ", count: 4000)
        ]
        for row in rows { XCTAssertNil(read(own + row, named: true), row) }
    }

    func testNoAnswerCanStopTheApp() {
        var generator = SystemRandomNumberGenerator()
        let letters = Array("TCPF 0159ty/dev\ncontext.-e\u{1B}é".utf8)
        for _ in 0..<3000 {
            let bytes = (0..<Int.random(in: 0...200)).map { _ in letters.randomElement(using: &generator) ?? 0 }
            _ = read(alone + "F 10\n" + String(decoding: bytes, as: UTF8.self), named: Bool.random())
        }
    }
}
