import Foundation

struct ClaudeUsageSample: Equatable, Sendable {
    struct Limit: Equatable, Sendable {
        let usedPercentage: Double
        let resetsAt: Date?

        init(usedPercentage: Double, resetsAt: Date? = nil) {
            self.usedPercentage = usedPercentage
            self.resetsAt = resetsAt
        }
    }

    private struct Window: Equatable, Sendable {
        let usedPercentage: Int
        let expiresAt: Date

        init?(_ limit: Limit?, observedAt: Date, freshUntil: Date) {
            guard let limit, let percentage = ClaudeUsageSample.percentage(limit.usedPercentage) else {
                return nil
            }
            let reset = limit.resetsAt ?? freshUntil
            guard reset.timeIntervalSinceReferenceDate.isFinite, reset > observedAt else { return nil }
            usedPercentage = percentage
            expiresAt = min(reset, freshUntil)
        }

        var nearLimitUntil: Date? { usedPercentage >= 90 ? expiresAt : nil }
    }

    private static let freshness: TimeInterval = 5 * 60
    private static let maximumModelLabelBytes = 64
    private static let maximumCostUSD = 9_999.99

    private let freshnessWindow: Range<Date>?
    private var fiveHour: Window?
    private var sevenDay: Window?
    private let contextUsedPercentage: Int?
    private let modelDisplayName: String?
    private let totalCostUSD: Double?
    private let isOfAnotherSession: Bool

    init(
        observedAt: Date,
        fiveHour: Limit? = nil,
        sevenDay: Limit? = nil,
        contextUsedPercentage: Double? = nil,
        modelDisplayName: String? = nil,
        totalCostUSD: Double? = nil,
        isOfAnotherSession: Bool = false
    ) {
        let freshUntil = observedAt.addingTimeInterval(Self.freshness)
        if observedAt.timeIntervalSinceReferenceDate.isFinite,
           freshUntil.timeIntervalSinceReferenceDate.isFinite, observedAt < freshUntil {
            freshnessWindow = observedAt..<freshUntil
        } else {
            freshnessWindow = nil
        }
        self.fiveHour = Window(fiveHour, observedAt: observedAt, freshUntil: freshUntil)
        self.sevenDay = Window(sevenDay, observedAt: observedAt, freshUntil: freshUntil)
        self.contextUsedPercentage = Self.percentage(contextUsedPercentage)
        self.modelDisplayName = Self.modelLabel(modelDisplayName)
        self.totalCostUSD = totalCostUSD.flatMap { (0...Self.maximumCostUSD).contains($0) ? $0 : nil }
        self.isOfAnotherSession = isOfAnotherSession
    }

    var refreshDates: [Date] {
        guard let freshnessWindow, presentation(at: freshnessWindow.lowerBound) != nil else { return [] }
        let dates = [freshnessWindow.lowerBound, freshnessWindow.upperBound, fiveHour?.expiresAt, sevenDay?.expiresAt]
        return Set(dates.compactMap { $0 }).sorted()
    }

    /// Once the session has seen a reset, a clock correction must not
    /// restore the prior limit. Keep the other fields' original deadline.
    func droppingExpiredLimits(at now: Date) -> Self? {
        guard presentation(at: now) != nil else { return nil }
        var remaining = self
        if let fiveHour, now >= fiveHour.expiresAt { remaining.fiveHour = nil }
        if let sevenDay, now >= sevenDay.expiresAt { remaining.sevenDay = nil }
        return remaining
    }

    func presentation(at now: Date) -> ClaudeUsagePresentation? {
        guard let freshnessWindow, now.timeIntervalSinceReferenceDate.isFinite,
              freshnessWindow.contains(now) else { return nil }

        let fiveHour = self.fiveHour.flatMap { now < $0.expiresAt ? $0 : nil }
        let sevenDay = self.sevenDay.flatMap { now < $0.expiresAt ? $0 : nil }
        guard fiveHour != nil || sevenDay != nil || contextUsedPercentage != nil ||
                modelDisplayName != nil || totalCostUSD != nil else { return nil }

        let nearLimitUntil = [fiveHour?.nearLimitUntil, sevenDay?.nearLimitUntil].compactMap { $0 }.max()
        return ClaudeUsagePresentation(
            fiveHourUsedPercentage: fiveHour?.usedPercentage,
            sevenDayUsedPercentage: sevenDay?.usedPercentage,
            contextUsedPercentage: contextUsedPercentage,
            modelDisplayName: modelDisplayName,
            totalCostUSD: totalCostUSD,
            nearLimitUntil: isOfAnotherSession ? nil : nearLimitUntil,
            isOfAnotherSession: isOfAnotherSession
        )
    }

    func activityWarningUntil(at now: Date, isEnabled: Bool = false) -> Date? {
        guard isEnabled else { return nil }
        return presentation(at: now)?.nearLimitUntil
    }

    /// More than all of it is all of it. Dropping the figure would hide the
    /// limit, and its warning, just when it is used up.
    private static func percentage(_ value: Double?) -> Int? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return Int(min(value, 100))
    }

    private static func modelLabel(_ value: String?) -> String? {
        let disallowed = CharacterSet.controlCharacters.union(.newlines)
        guard let value, value.rangeOfCharacter(from: disallowed) == nil else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maximumModelLabelBytes else { return nil }
        return trimmed
    }
}

struct ClaudeUsagePresentation: Equatable, Sendable {
    let fiveHourUsedPercentage: Int?
    let sevenDayUsedPercentage: Int?
    let contextUsedPercentage: Int?
    let modelDisplayName: String?
    let totalCostUSD: Double?
    let nearLimitUntil: Date?
    /// The figures are not known to be those of the session on screen. They
    /// are labelled as another session's, and they never warn.
    var isOfAnotherSession = false
}
