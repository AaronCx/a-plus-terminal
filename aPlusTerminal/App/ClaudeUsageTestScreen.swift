#if DEBUG
import SwiftUI

/// Offline UI fixture for the real usage dock. Only fixed synthetic samples
/// enter this screen and it never creates a TerminalSession or an Activity.
struct ClaudeUsageTestScreen: View {
    // Preserve a test's opt-in through relaunches without reusing a previous
    // run's consent. Use the same settings instance as the app and manager.
    static let testDefaults: UserDefaults? = {
        guard let value = ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_CLAUDE_USAGE"],
              let run = UUID(uuidString: value) else { return nil }
        return UserDefaults(suiteName: "ClaudeUsageUITests.\(run.uuidString)")
    }()

    private static let layout = ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_USAGE_LAYOUT"]

    static var testTheme: ThemeStore? {
        guard let testDefaults else { return nil }
        let theme = ThemeStore(defaults: testDefaults)
        if layout == "long" || layout == "narrowApp" { theme.appFontSize = 22 }
        return theme
    }

    @Environment(\.usageAccessibilityTypeSize) private var usageSize
    @Environment(\.dynamicTypeSize) private var appSize
    @State private var first = ClaudeUsageSession()
    @State private var second = ClaudeUsageSession()
    @State private var showingFirst = true
    @State private var fold = DuoFold.flat
    @State private var keyboardTop: CGFloat?
    @State private var coversDeck = false
    @State private var remainingWidth: Int?
    @State private var nextReading = 0
    private var longReading: Bool { Self.layout == "long" }
    private var narrow: Bool { Self.layout == "narrow" || Self.layout == "narrowApp" }
    /// The deck stands in for the key bar and is lower than it, so that the
    /// largest text has room above the fold on a small phone too.
    private static let deckHeight: CGFloat = 44
    private var testWidth: CGFloat { narrow ? 320 : (longReading ? 375 : .infinity) }

    /// The form of a server that is in no list: Save has only the consent to
    /// store, and that goes to this run's own defaults.
    private static let server = Server(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000001") ?? UUID(),
        name: "Sample", host: "sample.invalid", username: "sample"
    )

    var body: some View {
        if Self.layout == "server" {
            ServerEditView(server: Self.server)
        } else {
            dockScreen
        }
    }

    @ViewBuilder
    private var dockScreen: some View {
        let split = fold.laptopSplit(enabled: true)
        let dock = split?.dock(keyboardTop: coversDeck ? split?.band.minY : keyboardTop)
        VStack {
            Text("Synthetic usage")
                .font(.headline)
                .accessibilityValue(sizeReading)
            if let remainingWidth {
                Text(remainingWidth == 0 ? "End of reading" : "More details")
                    .accessibilityIdentifier("usage.readingPosition")
                    .accessibilityValue(String(remainingWidth))
            }
            Group {
                Button(showingFirst ? "Show empty session" : "Show sampled session") {
                    showingFirst.toggle()
                }
                Button("Expire sample") {
                    first.expire(at: .now.addingTimeInterval(301))
                }
                if dock != nil {
                    Button(coversDeck ? "Move keys below fold" : "Move keys above fold") {
                        coversDeck.toggle()
                    }
                } else if Self.layout == "reset" {
                    Button("Schedule limit reset") {
                        loadResetSample(reset: .now.addingTimeInterval(6))
                    }
                } else if Self.layout == "values" {
                    Button("Next reading") {
                        loadNextReading()
                    }
                }
            }
            .buttonStyle(.bordered)
            .tint(.primary)
            if dock == nil {
                // The rest of Settings requests StoreKit products.
                ClaudeUsageActivitySection(hasUsage: first.sample != nil)
            }
            Spacer()
            Text("Synthetic prompt")
                .font(.caption.monospaced())
                .accessibilityIdentifier("usage.testPrompt")
        }
        .padding()
        .modifier(ClaudeUsageDock(usage: showingFirst ? first : second))
        .frame(maxWidth: testWidth)
        .onScrollGeometryChange(for: Int?.self) { geometry in
            guard geometry.contentSize.width > geometry.containerSize.width else { return nil }
            return Int(max(0, geometry.contentSize.width - geometry.visibleRect.maxX).rounded())
        } action: { _, remaining in
            if longReading || narrow { remainingWidth = remaining }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let split, let dock {
                VStack(spacing: 0) {
                    if dock == .belowBand {
                        Color.clear.frame(height: split.band.height)
                    }
                    Text("Synthetic key deck")
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.deckHeight)
                        .foregroundStyle(Color(uiColor: .label))
                        .background(Color(uiColor: .secondarySystemBackground))
                        .accessibilityIdentifier("usage.testDeck")
                    Color.clear.frame(height: dock == .aboveBand
                        ? split.band.height + split.input.height
                        : split.input.height - Self.deckHeight)
                }
            }
        }
        .modifier(DuoLaptopProbes(fold: $fold, keyboardTop: $keyboardTop, laptop: dock != nil))
        .onAppear {
            guard first.connectionID == nil else { return }
            first.setConnected(true)
            second.setConnected(true)
            guard let connectionID = first.connectionID else { return }
            if Self.layout == "reset" {
                // Let the test observe the whole reading before starting the
                // short reset clock. Until then the regular freshness applies.
                loadResetSample()
                return
            }
            let model = longReading ? String(repeating: "W", count: 64) : "Sample Model"
            let fiveHour: Double = longReading || narrow ? 32 : 93
            let weekly: Double = narrow ? 100 : (longReading ? 98 : 41)
            first.receive(ClaudeUsageSample(
                observedAt: .now,
                fiveHour: .init(usedPercentage: fiveHour),
                sevenDay: .init(usedPercentage: weekly),
                contextUsedPercentage: 57,
                modelDisplayName: model,
                totalCostUSD: 1.25
            ), connectionID: connectionID)
        }
    }

    /// A warning, long values, one field, another session's limits and nothing
    /// at all, in turn.
    private func loadNextReading() {
        guard let connectionID = first.connectionID else { return }
        let readings: [ClaudeUsageSample?] = [
            .init(observedAt: .now, fiveHour: .init(usedPercentage: 12), sevenDay: .init(usedPercentage: 100)),
            .init(observedAt: .now, modelDisplayName: String(repeating: "W", count: 64), totalCostUSD: 1234.56),
            .init(observedAt: .now, contextUsedPercentage: 7),
            .init(observedAt: .now, fiveHour: .init(usedPercentage: 95), sevenDay: .init(usedPercentage: 100),
                  isOfAnotherSession: true),
            nil
        ]
        first.receive(readings[nextReading % readings.count], connectionID: connectionID)
        nextReading += 1
    }

    private func loadResetSample(reset: Date? = nil) {
        guard let connectionID = first.connectionID else { return }
        first.receive(ClaudeUsageSample(
            observedAt: .now,
            fiveHour: .init(usedPercentage: 97, resetsAt: reset),
            sevenDay: .init(usedPercentage: 32),
            contextUsedPercentage: 58
        ), connectionID: connectionID)
    }

    private var sizeReading: String {
        let system = UIApplication.shared.preferredContentSizeCategory
        let systemName = system == .accessibilityExtraExtraExtraLarge ? "maximum"
            : (system.isAccessibilityCategory ? "accessibility" : "standard")
        let chipName: String
        switch usageSize ?? appSize {
        case .accessibility5: chipName = "maximum"
        case .xxxLarge: chipName = "app maximum"
        case let size where size.isAccessibilitySize: chipName = "accessibility"
        default: chipName = "standard"
        }
        return "System \(systemName), chip \(chipName)"
    }
}
#endif
