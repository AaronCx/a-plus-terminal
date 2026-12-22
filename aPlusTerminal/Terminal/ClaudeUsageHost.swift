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
    ///     F pid           the fields that Claude Code wrote follow, one a line
    ///
    /// nil means there is nothing that belongs to the terminal on screen.
    static func sample(from answer: String, claudeNamed: Bool, now: Date) -> ClaudeUsageSample? {
        var own: Set<String> = []
        var panesOfClient: [String: Set<String>] = [:]
        var terminalOfClaude: [String: String] = [:]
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
            case "F":
                current = words[1]
                fields[words[1]] = [:]
            default: if let current { fields[current]?[words[0]] = words[1] }
            }
        }
        // A file outlives its Claude Code. Only one that is running counts.
        let readings = fields.filter { terminalOfClaude[$0.key] != nil }

        // What is on screen is the connection's own terminal or, when a tmux
        // client runs in it, that client's active pane. Anything but exactly
        // one terminal with exactly one Claude Code in it is unknown.
        var onScreen: [String: String]?
        if own.count == 1, let terminal = own.first {
            let panes = panesOfClient[terminal] ?? [terminal]
            let here = readings.filter { panes.contains(terminalOfClaude[$0.key] ?? "") }
            if panes.count == 1, here.count == 1 { onScreen = here.first?.value }
        }
        // Unknown: the account's limits alone, and only where the app itself
        // has recognised Claude Code.
        guard onScreen != nil || claudeNamed else { return nil }

        let account = readingsOfOneAccount(among: Array(readings.values), onScreen: onScreen)
        return ClaudeUsageSample(
            observedAt: now,
            fiveHour: limit("five_hour", in: account, now: now),
            sevenDay: limit("seven_day", in: account, now: now),
            contextUsedPercentage: onScreen?["context"].flatMap(number),
            modelDisplayName: onScreen?["model"],
            totalCostUSD: onScreen?["cost_usd"].flatMap(number)
        )
    }

    /// The readings that may speak for the terminal on screen, once for both
    /// limits. A limit belongs to the account, and each session knows it only
    /// as of its own last answer, so another session may know more. It counts
    /// only when nothing speaks for a second account.
    private static func readingsOfOneAccount(
        among readings: [[String: String]], onScreen: [String: String]?
    ) -> [[String: String]] {
        func hasLimit(_ reading: [String: String]) -> Bool {
            reading["five_hour"] != nil || reading["seven_day"] != nil
        }
        if let onScreen {
            if hasLimit(onScreen) { return [onScreen] + readings.filter { isSameAccount($0, onScreen) } }
            // The context is known from the first answer on, and so are the
            // limits of a subscription. A session with the one and none of the
            // others is paid per use, and another account is not its own.
            if onScreen["context"] != nil { return [] }
        }
        let limited = readings.filter(hasLimit)
        let isOneAccount = limited.indices.allSatisfy { index in
            limited[..<index].allSatisfy { isSameAccount($0, limited[index]) }
        }
        return isOneAccount ? limited : []
    }

    /// Nothing names the account, so the ends of its windows have to. The weeks
    /// must end together, and the five hours too where both are known. The five
    /// hours alone prove little: two accounts used at the same time of day can
    /// have them end together.
    private static func isSameAccount(_ one: [String: String], _ other: [String: String]) -> Bool {
        func endTogether(_ name: String) -> Bool? {
            guard let end = one[name].flatMap(number), let otherEnd = other[name].flatMap(number) else { return nil }
            return abs(end - otherEnd) <= 300
        }
        return endTogether("seven_day_resets") == true && endTogether("five_hour_resets") != false
    }

    /// Use only grows inside one window, so the highest figure is the newest.
    private static func limit(_ name: String, in account: [[String: String]], now: Date) -> ClaudeUsageSample.Limit? {
        account.compactMap { reading -> ClaudeUsageSample.Limit? in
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
