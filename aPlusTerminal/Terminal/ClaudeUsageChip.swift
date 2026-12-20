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

struct ClaudeUsageDock: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var appTypeSize
    @Environment(\.usageAccessibilityTypeSize) private var accessibilityTypeSize

    let sample: ClaudeUsageSample?
    var compact = false

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if scenePhase == .active, let sample {
                ClaudeUsageChip(sample: sample, compact: compact)
                    .dynamicTypeSize(accessibilityTypeSize ?? appTypeSize)
            }
        }
    }
}

struct ClaudeUsageChip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    let sample: ClaudeUsageSample
    var compact = false

    var body: some View {
        let now = Date.now
        TimelineView(.explicit([now] + sample.refreshDates.filter { $0 > now })) { context in
            if let usage = sample.presentation(at: max(context.date, .now)) {
                let warning = usage.nearLimitUntil != nil
                let reached = usage.fiveHourUsedPercentage == 100 || usage.sevenDayUsedPercentage == 100
                let warningTitle = reached ? "Claude Code usage limit reached" : "Claude Code near usage limit"
                let title = warning ? warningTitle : "Claude Code usage"
                let (percentages, other, shortLimit) = details(for: usage)
                let fields = percentages + other
                let reading = fields.joined(separator: " · ")
                Group {
                    if compact || verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize {
                        // Keep the whole reading available at large type without
                        // growing into the terminal or moving the key bar.
                        HStack(spacing: 6) {
                            if warning { warningIcon }
                            scrollingReading(fields, shortLimit: shortLimit, reached: reached)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            if warning {
                                Label {
                                    ViewThatFits(in: .horizontal) {
                                        Text(title).fixedSize()
                                        Text(reached ? "Usage limit reached" : "Near usage limit").fixedSize()
                                    }
                                    .fontWeight(.semibold)
                                } icon: { warningIcon }
                            } else {
                                Text(title)
                                    .lineLimit(1)
                            }
                            ViewThatFits(in: .horizontal) {
                                Text(reading).fixedSize()
                                if !percentages.isEmpty && !other.isEmpty {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(percentages.joined(separator: " · "))
                                        Text(other.joined(separator: " · "))
                                    }
                                    .fixedSize()
                                }
                                scrollingReading(fields)
                            }
                        }
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.bar, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(fields.joined(separator: ", "))
                .accessibilityIdentifier("terminal.claudeUsage")
                .privacySensitive()
            }
        }
    }

    private var warningIcon: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
    }

    private func scrollingReading(_ fields: [String], shortLimit: String? = nil, reached: Bool = false) -> some View {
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
                } else {
                    Text(fields.joined(separator: " · "))
                }
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.bottom, 4) // Keep the scroll indicator below the text.
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollIndicatorsFlash(onAppear: true)
    }

    private func details(for usage: ClaudeUsagePresentation) -> ([String], [String], String?) {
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
        var percentages = limits.map { "\($0.name) \($0.used)%" }
        if let percent = usage.contextUsedPercentage { percentages.append("Context \(percent)%") }
        var other: [String] = []
        if let model = usage.modelDisplayName { other.append(model) }
        if let cost = usage.totalCostUSD { other.append(cost.formatted(.currency(code: "USD"))) }
        return (percentages, other, shortLimit)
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
