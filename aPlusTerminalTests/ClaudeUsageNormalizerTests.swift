import XCTest
@testable import aPlusTerminal

final class ClaudeUsageNormalizerTests: XCTestCase {
    private let observedAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testDocumentedFieldsAndIndependentResets() throws {
        let sample = try XCTUnwrap(normalize("""
            {
              "rate_limits": {
                "five_hour": {"used_percentage": 98.25, "resets_at": 1800000060.25},
                "seven_day": {"used_percentage": 90, "resets_at": 1800000120}
              },
              "context_window": {"used_percentage": 42.9},
              "model": {"display_name": "  Sample Model  "},
              "cost": {"total_cost_usd": 0.125}
            }
            """))
        let fiveHourReset = observedAt.addingTimeInterval(60.25)
        let sevenDayReset = observedAt.addingTimeInterval(120)

        XCTAssertEqual(sample.presentation(at: observedAt), ClaudeUsagePresentation(
            fiveHourUsedPercentage: 98,
            sevenDayUsedPercentage: 90,
            contextUsedPercentage: 42,
            modelDisplayName: "Sample Model",
            totalCostUSD: 0.125,
            nearLimitUntil: sevenDayReset
        ))
        XCTAssertNil(sample.presentation(at: fiveHourReset)?.fiveHourUsedPercentage)
        XCTAssertEqual(sample.presentation(at: fiveHourReset)?.sevenDayUsedPercentage, 90)
        XCTAssertNil(sample.presentation(at: sevenDayReset)?.nearLimitUntil)
        XCTAssertEqual(sample.refreshDates, [observedAt, fiveHourReset, sevenDayReset, observedAt.addingTimeInterval(300)])
    }

    func testMalformedOrEmptyEnvelopeYieldsNoSample() {
        for json in ["", "{", "{}{}", "null", "[]", "42", "\"sample\"", "{}"] {
            XCTAssertNil(normalize(json))
        }
        XCTAssertNil(ClaudeUsageNormalizer.sample(from: Data([0xFF]), observedAt: observedAt))
    }

    func testMalformedBranchesLeaveIndependentFieldsAvailable() throws {
        let presentation = try XCTUnwrap(normalize("""
            {
              "rate_limits": {"five_hour": [], "seven_day": {"used_percentage": 21}},
              "context_window": [],
              "model": {"display_name": 42},
              "cost": {"total_cost_usd": 0}
            }
            """)?.presentation(at: observedAt))

        XCTAssertNil(presentation.fiveHourUsedPercentage)
        XCTAssertEqual(presentation.sevenDayUsedPercentage, 21)
        XCTAssertNil(presentation.contextUsedPercentage)
        XCTAssertNil(presentation.modelDisplayName)
        XCTAssertEqual(presentation.totalCostUSD, 0)
        XCTAssertEqual(normalize("""
            {"rate_limits": false, "model": {"display_name": "Sample Model"}}
            """)?.presentation(at: observedAt)?.modelDisplayName, "Sample Model")
    }

    func testMissingResetUsesSampleFreshness() throws {
        let sample = try XCTUnwrap(normalize("""
            {"rate_limits": {"five_hour": {"used_percentage": 100}}}
            """))
        let expiresAt = observedAt.addingTimeInterval(300)

        XCTAssertEqual(sample.presentation(at: observedAt)?.nearLimitUntil, expiresAt)
        XCTAssertNil(sample.presentation(at: expiresAt))
    }

    func testInvalidProvidedResetSuppressesOnlyItsWindow() throws {
        let invalidResets = ["null", "true", "\"1800000120\"", "[]", "-1", "1800000000",
                             "1799999999", "1800000120000", "1e999"]
        for reset in invalidResets {
            let presentation = try XCTUnwrap(normalize("""
                {"rate_limits": {
                  "five_hour": {"used_percentage": 95, "resets_at": \(reset)},
                  "seven_day": {"used_percentage": 15}
                }}
                """)?.presentation(at: observedAt), reset)

            XCTAssertNil(presentation.fiveHourUsedPercentage, reset)
            XCTAssertEqual(presentation.sevenDayUsedPercentage, 15, reset)
            XCTAssertNil(presentation.nearLimitUntil, reset)
        }
    }

    func testInvalidDisplayFieldsYieldNoSample() {
        let invalidNumbers = ["true", "false", "\"0\"", "null", "-0.01", "10001", "1e999"]
        for number in invalidNumbers {
            XCTAssertNil(normalize("""
                {
                  "rate_limits": {"five_hour": {"used_percentage": \(number)}},
                  "context_window": {"used_percentage": \(number)},
                  "cost": {"total_cost_usd": \(number)},
                  "model": {"display_name": "  "}
                }
                """), number)
        }
    }

    func testUnknownFieldsDoNotAffectTheSample() throws {
        XCTAssertNil(normalize(#"{"unrelated":{"used_percentage":75}}"#))

        let expected = try XCTUnwrap(normalize(#"{"context_window":{"used_percentage":10}}"#))
        XCTAssertEqual(normalize("""
            {
              "unrelated": {"label": "Sample metadata", "value": [1, 2, 3]},
              "context_window": {"used_percentage": 10, "unknown": true}
            }
            """), expected)
    }

    func testPayloadSizeIsBoundedBeforeDecoding() {
        let json = #"{"context_window":{"used_percentage":10}}"#
        let limit = 64 * 1024
        let boundedJSON = json + String(repeating: " ", count: limit - json.utf8.count)

        XCTAssertNotNil(normalize(boundedJSON))
        XCTAssertNil(normalize(boundedJSON + " "))
    }

    private func normalize(_ json: String) -> ClaudeUsageSample? {
        ClaudeUsageNormalizer.sample(from: Data(json.utf8), observedAt: observedAt)
    }
}
