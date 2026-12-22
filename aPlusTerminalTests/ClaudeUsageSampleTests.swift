import XCTest
@testable import aPlusTerminal

final class ClaudeUsageSampleTests: XCTestCase {
    private let observedAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testAbsentFieldsProduceNoPresentationOrRefreshDates() {
        let sample = ClaudeUsageSample(observedAt: observedAt)

        XCTAssertNil(sample.presentation(at: observedAt))
        XCTAssertTrue(sample.refreshDates.isEmpty)
        XCTAssertNil(sample.activityWarningUntil(at: observedAt, isEnabled: true))
    }

    func testFreshnessIncludesObservationAndExcludesFiveMinuteExpiry() {
        let expiresAt = observedAt.addingTimeInterval(300)
        let sample = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: .init(usedPercentage: 100, resetsAt: expiresAt.addingTimeInterval(600)),
            sevenDay: .init(usedPercentage: 0),
            contextUsedPercentage: 72.99
        )

        XCTAssertNil(sample.presentation(at: observedAt.addingTimeInterval(-1)))
        XCTAssertEqual(sample.presentation(at: observedAt)?.fiveHourUsedPercentage, 100)
        XCTAssertEqual(sample.presentation(at: observedAt)?.sevenDayUsedPercentage, 0)
        XCTAssertEqual(sample.presentation(at: observedAt)?.contextUsedPercentage, 72)
        XCTAssertEqual(sample.presentation(at: expiresAt.addingTimeInterval(-1))?.nearLimitUntil, expiresAt)
        XCTAssertNil(sample.presentation(at: expiresAt))
        XCTAssertEqual(sample.refreshDates, [observedAt, expiresAt])
    }

    func testLimitResetsIndependentlyAndWarningUsesLatestActiveExpiry() {
        let fiveHourReset = observedAt.addingTimeInterval(60)
        let sevenDayReset = observedAt.addingTimeInterval(120)
        let sample = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: .init(usedPercentage: 98.25, resetsAt: fiveHourReset),
            sevenDay: .init(usedPercentage: 90, resetsAt: sevenDayReset),
            contextUsedPercentage: 0
        )

        XCTAssertEqual(sample.presentation(at: observedAt)?.fiveHourUsedPercentage, 98)
        XCTAssertEqual(sample.presentation(at: observedAt)?.nearLimitUntil, sevenDayReset)
        XCTAssertNil(sample.presentation(at: fiveHourReset)?.fiveHourUsedPercentage)
        XCTAssertEqual(sample.presentation(at: fiveHourReset)?.sevenDayUsedPercentage, 90)
        XCTAssertEqual(sample.presentation(at: fiveHourReset)?.nearLimitUntil, sevenDayReset)
        XCTAssertNil(sample.presentation(at: sevenDayReset)?.sevenDayUsedPercentage)
        XCTAssertNil(sample.presentation(at: sevenDayReset)?.nearLimitUntil)
        XCTAssertEqual(sample.presentation(at: sevenDayReset)?.contextUsedPercentage, 0)
        XCTAssertEqual(sample.refreshDates, [observedAt, fiveHourReset, sevenDayReset, observedAt.addingTimeInterval(300)])
    }

    func testInvalidPercentagesOmitFieldsIndependently() {
        let invalidPercentages: [Double] = [-0.01, .nan, .infinity, -.infinity]
        for invalidPercentage in invalidPercentages {
            let sample = ClaudeUsageSample(
                observedAt: observedAt,
                fiveHour: .init(usedPercentage: invalidPercentage),
                sevenDay: .init(usedPercentage: 21.9),
                contextUsedPercentage: invalidPercentage
            )

            XCTAssertNil(sample.presentation(at: observedAt)?.fiveHourUsedPercentage)
            XCTAssertEqual(sample.presentation(at: observedAt)?.sevenDayUsedPercentage, 21)
            XCTAssertNil(sample.presentation(at: observedAt)?.contextUsedPercentage)
            XCTAssertNil(sample.activityWarningUntil(at: observedAt, isEnabled: true))
        }
    }

    func testMoreThanAHundredPercentReadsAsAHundredAndStillWarns() {
        let reset = observedAt.addingTimeInterval(60)
        for percentage in [100.01, 104, 1e300] {
            let sample = ClaudeUsageSample(
                observedAt: observedAt,
                fiveHour: .init(usedPercentage: percentage, resetsAt: reset),
                contextUsedPercentage: percentage
            )

            XCTAssertEqual(sample.presentation(at: observedAt)?.fiveHourUsedPercentage, 100)
            XCTAssertEqual(sample.presentation(at: observedAt)?.contextUsedPercentage, 100)
            XCTAssertEqual(sample.presentation(at: observedAt)?.nearLimitUntil, reset)
        }
    }

    func testInvalidResetOmittedAndInvalidObservationHidesSample() {
        let invalidDate = Date(timeIntervalSinceReferenceDate: .infinity)
        for invalidReset in [observedAt, observedAt.addingTimeInterval(-1), invalidDate] {
            let sample = ClaudeUsageSample(
                observedAt: observedAt,
                fiveHour: .init(usedPercentage: 100, resetsAt: invalidReset),
                sevenDay: .init(usedPercentage: 20)
            )

            XCTAssertNil(sample.presentation(at: observedAt)?.fiveHourUsedPercentage)
            XCTAssertEqual(sample.presentation(at: observedAt)?.sevenDayUsedPercentage, 20)
            XCTAssertEqual(sample.refreshDates, [observedAt, observedAt.addingTimeInterval(300)])
        }

        let sample = ClaudeUsageSample(observedAt: invalidDate, contextUsedPercentage: 20)
        XCTAssertNil(sample.presentation(at: observedAt))
        XCTAssertTrue(sample.refreshDates.isEmpty)
    }

    func testActivityWarningRequiresOptInAndRateLimitAtLeastNinetyPercent() {
        let reset = observedAt.addingTimeInterval(60)
        let below = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: .init(usedPercentage: 89.99),
            contextUsedPercentage: 100
        )
        let nearLimit = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: .init(usedPercentage: 90, resetsAt: reset),
            modelDisplayName: "Sample Model",
            totalCostUSD: 0.12
        )

        XCTAssertEqual(below.presentation(at: observedAt)?.fiveHourUsedPercentage, 89)
        XCTAssertNil(below.activityWarningUntil(at: observedAt, isEnabled: true))
        XCTAssertNil(nearLimit.activityWarningUntil(at: observedAt))
        XCTAssertNil(nearLimit.activityWarningUntil(at: observedAt, isEnabled: false))
        XCTAssertEqual(nearLimit.activityWarningUntil(at: observedAt, isEnabled: true), reset)
        XCTAssertNil(nearLimit.activityWarningUntil(at: reset, isEnabled: true))
    }

    func testLimitsOfAnotherSessionShowAndNeverWarn() {
        for used in [90.0, 100] {
            let sample = ClaudeUsageSample(
                observedAt: observedAt, fiveHour: .init(usedPercentage: used), sevenDay: .init(usedPercentage: used),
                isOfAnotherSession: true
            )
            let presentation = sample.presentation(at: observedAt)
            XCTAssertEqual(presentation?.fiveHourUsedPercentage, Int(used))
            XCTAssertEqual(presentation?.sevenDayUsedPercentage, Int(used))
            XCTAssertEqual(presentation?.isOfAnotherSession, true)
            XCTAssertNil(presentation?.nearLimitUntil)
            XCTAssertNil(sample.activityWarningUntil(at: observedAt, isEnabled: true))
        }
    }

    func testModelAndCostCanMakePresentationWithoutUsagePercentages() {
        let sample = ClaudeUsageSample(observedAt: observedAt, modelDisplayName: "  Sample Model  ", totalCostUSD: 0)
        let presentation = sample.presentation(at: observedAt)

        XCTAssertEqual(presentation?.modelDisplayName, "Sample Model")
        XCTAssertEqual(presentation?.totalCostUSD, 0)
        XCTAssertNil(presentation?.fiveHourUsedPercentage)
        XCTAssertNil(presentation?.sevenDayUsedPercentage)
        XCTAssertNil(presentation?.contextUsedPercentage)
        XCTAssertNil(sample.activityWarningUntil(at: observedAt, isEnabled: true))
    }

    func testMalformedModelLabelsAndCostsAreOmitted() {
        let invalidLabels = ["  ", "Sample\nModel", "Sample\tModel", "Sample\u{2028}Model",
                             "Sample\u{202E}Model", String(repeating: "é", count: 33)]
        for label in invalidLabels {
            let sample = ClaudeUsageSample(observedAt: observedAt, modelDisplayName: label, totalCostUSD: 1)
            XCTAssertNil(sample.presentation(at: observedAt)?.modelDisplayName)
            XCTAssertEqual(sample.presentation(at: observedAt)?.totalCostUSD, 1)
        }

        let invalidCosts: [Double] = [-0.01, 10_000, .nan, .infinity, -.infinity]
        for cost in invalidCosts {
            let sample = ClaudeUsageSample(observedAt: observedAt, modelDisplayName: "Sample Model", totalCostUSD: cost)
            XCTAssertNil(sample.presentation(at: observedAt)?.totalCostUSD)
            XCTAssertEqual(sample.presentation(at: observedAt)?.modelDisplayName, "Sample Model")
        }
    }
}
