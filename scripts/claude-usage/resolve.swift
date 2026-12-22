import Foundation

/// What the app would show for an answer on stdin, for look_test.py. Compiled
/// together with the app's own ClaudeUsageHost and ClaudeUsageSample.
/// Arguments: "named" when the app has recognised Claude Code, and the time.
@main
struct Resolve {
    static func main() {
        let arguments = CommandLine.arguments
        let now = Date(timeIntervalSince1970: Double(arguments[2]) ?? 0)
        let answer = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        guard let usage = ClaudeUsageHost.sample(from: answer, claudeNamed: arguments[1] == "named", now: now)?
            .presentation(at: now) else { return print("nothing") }
        func text(_ value: Int?) -> String { value.map(String.init) ?? "-" }
        print("5h=\(text(usage.fiveHourUsedPercentage)) 7d=\(text(usage.sevenDayUsedPercentage))"
              + " context=\(text(usage.contextUsedPercentage)) model=\(usage.modelDisplayName ?? "-")"
              + " usd=\(usage.totalCostUSD.map { "\($0)" } ?? "-")"
              + (usage.isOfAnotherSession ? " other session" : "") + (usage.nearLimitUntil == nil ? "" : " warns"))
    }
}
