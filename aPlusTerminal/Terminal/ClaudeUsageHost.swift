import Foundation

/// Where the usage chip's numbers come from: the lines a person adds to their
/// Claude Code status line script, the one fixed command that looks at what
/// those lines wrote, and the reading of its answer.
///
/// The answer is data from a host. It is bounded before it gets here
/// (`SSHConnection.runBounded`), it is matched to the terminal on screen here
/// on the phone, and nothing of it ever goes back into a command.
enum ClaudeUsageHost {
    /// Shown and copied on the set-up page. It is a file of its own so that
    /// scripts/check-claude-usage.sh runs exactly what ships.
    static let snippet = text("ClaudeUsageSnippet", "sh")
    /// The same for the command. It writes nothing on the host.
    static let lookCommand = text("ClaudeUsageLook", "txt").trimmingCharacters(in: .newlines)
    static let lookTimeout: Duration = .seconds(6)
    static let maximumAnswerBytes = 16 * 1024

    /// For someone without a status line: the entry in settings.json.
    static let statusLineSetting = #""statusLine": { "type": "command", "command": "~/.claude/statusline.sh" }"#

    private static func text(_ name: String, _ type: String) -> String {
        Bundle.main.url(forResource: name, withExtension: type)
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    /// The rows of an answer:
    ///
    ///     T tty           the terminal of this SSH connection
    ///     C client pane   a tmux client, and the terminal of its active pane
    ///     P pid tty       a Claude Code that is running, and its terminal
    ///     N tty           the terminal of one that has written nothing lately
    ///     F pid           the fields that Claude Code wrote follow, one a line
    ///
    /// nil means there is nothing that belongs to the terminal on screen.
    static func sample(from answer: String, claudeNamed: Bool, now: Date) -> ClaudeUsageSample? {
        var own: Set<String> = []
        var panesOfClient: [String: Set<String>] = [:]
        var terminalOfClaude: [String: String] = [:]
        var terminalsWithoutFigures: Set<String> = []
        var fields: [String: [String: String]] = [:]
        var current: String?
        for line in answer.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard words.count == 2 else { continue }
            let rest = words[1].split(separator: " ").map { terminal(String($0)) }
            switch words[0] {
            case "T": own.formUnion(rest)
            case "C": if rest.count == 2 { panesOfClient[rest[0], default: []].insert(rest[1]) }
            case "P": if rest.count == 2 { terminalOfClaude[rest[0]] = rest[1] }
            case "N": terminalsWithoutFigures.formUnion(rest)
            case "F":
                current = words[1]
                fields[words[1]] = [:]
            default: if let current { fields[current]?[words[0]] = words[1] }
            }
        }
        // A file outlives its Claude Code. Only one that is running counts.
        let readings = fields.filter { terminalOfClaude[$0.key] != nil }

        // What is on screen is the connection's own terminal or, when a tmux
        // client runs in it, that client's active pane.
        if own.count == 1, let terminal = own.first {
            let panes = panesOfClient[terminal] ?? [terminal]
            let here = readings.filter { panes.contains(terminalOfClaude[$0.key] ?? "") }
            if panes.count == 1, here.count == 1, let reading = here.first?.value {
                // Nothing names the account in a reading. So its limits, and
                // their warning, are its own or none, whatever others know.
                return ClaudeUsageSample(
                    observedAt: now,
                    fiveHour: limit("five_hour", in: [reading], now: now),
                    sevenDay: limit("seven_day", in: [reading], now: now),
                    contextUsedPercentage: reading["context"].flatMap(number),
                    modelDisplayName: reading["model"],
                    totalCostUSD: reading["cost_usd"].flatMap(number)
                )
            }
            if here.isEmpty, panes.count == 1, panes.isSubset(of: terminalsWithoutFigures) { return nil }
        }

        // It cannot be told which one is on screen, or whether one is. Where
        // the app itself has recognised Claude Code, the limits of the others
        // are shown as theirs, if all of them seem to be of one account.
        guard claudeNamed else { return nil }
        let limited = readings.values.filter { $0["five_hour"] != nil || $0["seven_day"] != nil }
        guard endTogether(limited) else { return nil }
        return ClaudeUsageSample(
            observedAt: now,
            fiveHour: limit("five_hour", in: limited, now: now),
            sevenDay: limit("seven_day", in: limited, now: now),
            isOfAnotherSession: true
        )
    }

    /// Two accounts used at the same time of day can have their five hours end
    /// together, and now and then their weeks. Hardly ever both.
    private static func endTogether(_ readings: [[String: String]]) -> Bool {
        readings.count < 2 || ["five_hour_resets", "seven_day_resets"].allSatisfy { name in
            let ends = readings.compactMap { $0[name].flatMap(number) }.sorted()
            guard ends.count == readings.count, let first = ends.first, let last = ends.last else { return false }
            return last - first <= 300
        }
    }

    /// Use only grows inside one window, so the highest figure is the newest.
    private static func limit(_ name: String, in readings: [[String: String]], now: Date) -> ClaudeUsageSample.Limit? {
        readings.compactMap { reading -> ClaudeUsageSample.Limit? in
            guard let used = reading[name].flatMap(number),
                  let resets = reading[name + "_resets"].flatMap(number),
                  resets > now.timeIntervalSince1970,
                  resets < now.timeIntervalSince1970 + 8 * 86_400 else { return nil }
            return .init(usedPercentage: used, resetsAt: Date(timeIntervalSince1970: resets))
        }.max { $0.usedPercentage < $1.usedPercentage }
    }

    /// Plain decimals, which is all the snippet lets through: no sign, no
    /// exponent, no "nan".
    private static func number(_ text: String) -> Double? {
        guard text.utf8.count <= 20,
              text.utf8.allSatisfy({ (0x30...0x39).contains($0) || $0 == 0x2E }) else { return nil }
        return Double(text)
    }

    /// tmux writes /dev/ttys001 where ps writes ttys001.
    private static func terminal(_ name: String) -> String {
        name.hasPrefix("/dev/") ? String(name.dropFirst(5)) : name
    }
}
