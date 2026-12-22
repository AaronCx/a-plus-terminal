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
    private var testWidth: CGFloat { narrow ? 320 : (longReading ? 375 : .infinity) }

    var body: some View {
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
                        .frame(height: DuoLaptopSplit.minimumInputHeight)
                        .foregroundStyle(Color(uiColor: .label))
                        .background(Color(uiColor: .secondarySystemBackground))
                        .accessibilityIdentifier("usage.testDeck")
                    Color.clear.frame(height: dock == .aboveBand
                        ? split.band.height + split.input.height
                        : split.input.height - DuoLaptopSplit.minimumInputHeight)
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
            let fiveHour = longReading || narrow ? 32 : 93
            let weekly = narrow ? 100 : (longReading ? 98 : 41)
            first.receive(Data("""
                {"rate_limits":{"five_hour":{"used_percentage":\(fiveHour)},"seven_day":{"used_percentage":\(weekly)}},
                 "context_window":{"used_percentage":57},"model":{"display_name":"\(model)"},
                 "cost":{"total_cost_usd":1.25}}
                """.utf8), connectionID: connectionID)
        }
    }

    /// A warning, long values, one field and nothing at all, in turn.
    private func loadNextReading() {
        guard let connectionID = first.connectionID else { return }
        let readings = [
            #"{"rate_limits":{"five_hour":{"used_percentage":12},"seven_day":{"used_percentage":100}}}"#,
            #"{"model":{"display_name":"\#(String(repeating: "W", count: 64))"},"cost":{"total_cost_usd":1234.56}}"#,
            #"{"context_window":{"used_percentage":7}}"#,
            "{}"
        ]
        first.receive(Data(readings[nextReading % readings.count].utf8), connectionID: connectionID)
        nextReading += 1
    }

    private func loadResetSample(reset: Date? = nil) {
        guard let connectionID = first.connectionID else { return }
        let deadline = reset.map { ",\"resets_at\":\($0.timeIntervalSince1970)" } ?? ""
        first.receive(Data("""
            {"rate_limits":{"five_hour":{"used_percentage":97\(deadline)},
                            "seven_day":{"used_percentage":32}},
             "context_window":{"used_percentage":58}}
            """.utf8), connectionID: connectionID)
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
