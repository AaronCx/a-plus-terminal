import SwiftUI

private struct UsageAccessibilityTypeSizeKey: EnvironmentKey {
    static let defaultValue: DynamicTypeSize? = nil
}

extension EnvironmentValues {
    var usageAccessibilityTypeSize: DynamicTypeSize? {
        get { self[UsageAccessibilityTypeSizeKey.self] }
        set { self[UsageAccessibilityTypeSizeKey.self] = newValue }
    }
}

/// The strip between the terminal and the key bar. The terminal gets what this
/// leaves, and every change of its height is a resize on the host: the
/// programs redraw, and the agent's signals are muted for two seconds
/// (`TerminalSession.disruptionQuietPeriod`), just when a finished turn brings
/// a new reading and its bell together. So the strip has one height, and once
/// a connection has had a reading it stays.
struct ClaudeUsageDock: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var appTypeSize
    @Environment(\.usageAccessibilityTypeSize) private var accessibilityTypeSize

    let usage: ClaudeUsageSession

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if usage.hadReading {
                ClaudeUsageChip(sample: usage.sample)
                    .dynamicTypeSize(accessibilityTypeSize ?? appTypeSize)
                    // Keeps the figures out of the app switcher's picture.
                    // Taking the strip away instead would resize the terminal
                    // on every way out of the app and back.
                    .opacity(scenePhase == .active ? 1 : 0)
            }
        }
    }
}

struct ClaudeUsageChip: View {
    static let noReading = "No Claude Code reading for this pane"
    /// In front of limits that are not known to be this terminal's.
    static let otherSession = "Other session"

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let sample: ClaudeUsageSample?

    var body: some View {
        let now = Date.now
        TimelineView(.explicit([now] + (sample?.refreshDates ?? []).filter { $0 > now })) { context in
            let usage = sample?.presentation(at: max(context.date, .now))
            let warning = usage?.nearLimitUntil != nil
            let reached = usage?.fiveHourUsedPercentage == 100 || usage?.sevenDayUsedPercentage == 100
            let warningTitle = reached ? "Claude Code usage limit reached" : "Claude Code near usage limit"
            let (fields, shortLimit) = usage.map(details) ?? ([], nil)
            // The tallest row there can be sets the height, whatever is shown.
            // One line at every type size: a long reading scrolls sideways.
            HStack(spacing: 6) {
                warningIcon
                Text(verbatim: "0")
            }
            .padding(.bottom, Self.indicatorSpace)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                HStack(spacing: 6) {
                    if warning { warningIcon }
                    scrollingReading(fields, shortLimit: shortLimit, reached: reached)
                }
            }
            .font(.caption)
            .monospacedDigit()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.bar, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(warning ? warningTitle : "Claude Code usage")
            .accessibilityValue(fields.isEmpty ? Self.noReading : fields.joined(separator: ", "))
            .accessibilityIdentifier("terminal.claudeUsage")
            .privacySensitive()
        }
    }

    /// Below the text, for the scroll indicator.
    private static let indicatorSpace: CGFloat = 4

    private var warningIcon: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
    }

    private func scrollingReading(_ fields: [String], shortLimit: String?, reached: Bool) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if let shortLimit, let first = fields.first {
                    let status = reached ? "at limit" : "near limit"
                    if dynamicTypeSize.isAccessibilitySize {
                        // Fit the whole warning in the first viewport. Never
                        // shrink the user's font to make a long label fit.
                        ViewThatFits(in: .horizontal) {
                            Text("\(first) \(status)").fixedSize()
                            Text("\(shortLimit) \(status)").fixedSize()
                            Text("Limit \(shortLimit)").fixedSize()
                            Text(shortLimit).fixedSize()
                        }
                        .fontWeight(.semibold)
                        .containerRelativeFrame(.horizontal, alignment: .leading)
                    } else {
                        Text("\(first) \(status)").fontWeight(.semibold)
                    }
                    if fields.count > 1 {
                        Text(fields.dropFirst().joined(separator: " · "))
                    }
                } else if fields.isEmpty {
                    Text(Self.noReading).foregroundStyle(.secondary)
                } else {
                    Text(fields.joined(separator: " · "))
                }
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.bottom, Self.indicatorSpace)
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollIndicatorsFlash(onAppear: true)
    }

    private func details(for usage: ClaudeUsagePresentation) -> (fields: [String], shortLimit: String?) {
        var limits: [(name: String, short: String, used: Int)] = []
        if let percent = usage.fiveHourUsedPercentage { limits.append(("5-hour", "5h", percent)) }
        if let percent = usage.sevenDayUsedPercentage { limits.append(("Weekly", "7d", percent)) }
        // A narrow row may show just the first field. Lead with the limit
        // that triggered the warning, or the fuller one if both qualify.
        var shortLimit: String?
        if usage.nearLimitUntil != nil {
            limits.sort { $0.used > $1.used }
            shortLimit = limits.first.map { "\($0.short) \($0.used)%" }
        }
        var fields = limits.map { "\($0.name) \($0.used)%" }
        if usage.isOfAnotherSession { fields.insert(Self.otherSession, at: 0) }
        if let percent = usage.contextUsedPercentage { fields.append("Context \(percent)%") }
        if let model = usage.modelDisplayName { fields.append(model) }
        if let cost = usage.totalCostUSD { fields.append(cost.formatted(.currency(code: "USD"))) }
        return (fields, shortLimit)
    }
}

#if DEBUG
#Preview("Synthetic usage sample") {
    ClaudeUsageChip(sample: ClaudeUsageSample(
        observedAt: .now,
        fiveHour: .init(usedPercentage: 92),
        sevenDay: .init(usedPercentage: 58),
        contextUsedPercentage: 34,
        modelDisplayName: "Sample Model",
        totalCostUSD: 1.25
    ))
    .padding()
}

#Preview("Synthetic usage sample at large type") {
    ClaudeUsageChip(sample: ClaudeUsageSample(
        observedAt: .now,
        fiveHour: .init(usedPercentage: 92),
        sevenDay: .init(usedPercentage: 58),
        contextUsedPercentage: 34,
        modelDisplayName: "Sample Model with a long display name",
        totalCostUSD: 1.25
    ))
    .frame(width: 280)
    .dynamicTypeSize(.accessibility3)
    .padding()
}
#endif
