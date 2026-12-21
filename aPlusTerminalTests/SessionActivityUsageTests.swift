import Foundation
import XCTest
@testable import aPlusTerminal

final class SessionActivityUsageTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 10_000)

    private func state(sessionState: String = "connected") -> SessionActivityAttributes.ContentState {
        let session = SessionActivityAttributes.SessionSummary(
            id: UUID(), name: "Sample terminal", state: sessionState, startedAt: now
        )
        return .make(from: [session])
    }

    func testLegacyPayloadAndMalformedOptionalWarningStillDecode() throws {
        let legacy = Data(#"{"sessions":[],"activeCount":0}"#.utf8)
        let invalid = Data(#"{"sessions":[],"activeCount":0,"usageWarningUntil":"invalid"}"#.utf8)
        for payload in [legacy, invalid] {
            let state = try JSONDecoder().decode(SessionActivityAttributes.ContentState.self, from: payload)
            XCTAssertEqual(state.activeCount, 0)
            XCTAssertNil(state.usageWarningUntil)
            XCTAssertFalse(state.showsUsageWarning(isStale: false, at: now))
        }
    }

    func testActivityPayloadContainsOnlyTheWarningExpiry() throws {
        let sample = ClaudeUsageSample(
            observedAt: now,
            fiveHour: .init(usedPercentage: 93),
            sevenDay: .init(usedPercentage: 41),
            contextUsedPercentage: 57,
            modelDisplayName: "Sample Model",
            totalCostUSD: 2.75
        )
        var state = state()
        let encoder = JSONEncoder()
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(state)) as? [String: Any])
        state.usageWarningUntil = sample.activityWarningUntil(at: now, isEnabled: true)
        XCTAssertNotNil(state.usageWarningUntil)
        let encoded = try encoder.encode(state)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNotNil(fields.removeValue(forKey: "usageWarningUntil"))
        XCTAssertEqual(NSDictionary(dictionary: original), NSDictionary(dictionary: fields))
        XCTAssertEqual(try JSONDecoder().decode(SessionActivityAttributes.ContentState.self, from: encoded), state)
    }

    func testWarningIsLimitedToFreshConnectedActivity() {
        var state = state()
        XCTAssertFalse(state.showsUsageWarning(isStale: false, at: now))
        let expiry = now.addingTimeInterval(60)
        state.usageWarningUntil = expiry
        XCTAssertTrue(state.showsUsageWarning(isStale: false, at: now))
        XCTAssertFalse(state.showsUsageWarning(isStale: true, at: now))
        XCTAssertFalse(state.showsUsageWarning(isStale: false, at: expiry))
        state.sessions[0].state = "suspended"
        XCTAssertFalse(state.showsUsageWarning(isStale: false, at: now))
        state.sessions[0].state = "connected"
        state.usageWarningUntil = .distantFuture
        XCTAssertFalse(state.showsUsageWarning(isStale: false, at: now))
    }

    func testProjectionOnlyUsesTheSessionTheCompactIslandOpens() {
        let first = state().sessions[0]
        var second = state().sessions[0]
        second.startedAt = now.addingTimeInterval(1)
        var state = SessionActivityAttributes.ContentState.make(from: [second, first])
        let expiry = now.addingTimeInterval(60)

        state.updateUsageWarning(at: now) { $0 == second.id ? expiry : nil }
        XCTAssertNil(state.usageWarningUntil)
        state.updateUsageWarning(at: now) { $0 == first.id ? expiry : nil }
        XCTAssertEqual(state.usageWarningUntil, expiry)

        state.sessions[0].state = "suspended"
        state.updateUsageWarning(at: now) { _ in expiry }
        XCTAssertNil(state.usageWarningUntil)
    }

    func testProjectionClearsOnRevocationAndExpiry() {
        var state = state()
        let expiry = now.addingTimeInterval(60)
        state.updateUsageWarning(at: now) { _ in expiry }
        XCTAssertEqual(state.usageWarningUntil, expiry)
        state.updateUsageWarning(at: now) { _ in nil }
        XCTAssertNil(state.usageWarningUntil)

        state.updateUsageWarning(at: expiry) { _ in expiry }
        XCTAssertNil(state.usageWarningUntil)
        XCTAssertEqual(state.activeCount, 1)
    }

    func testWaitingForInputTakesPriorityWithoutSharingAHiddenDeadline() {
        let first = state().sessions[0]
        var second = state().sessions[0]
        second.startedAt = now.addingTimeInterval(1)
        second.agentStatus = "waiting"
        var state = SessionActivityAttributes.ContentState.make(from: [first, second])
        let expiry = now.addingTimeInterval(60)
        state.usageWarningUntil = expiry
        XCTAssertFalse(state.showsUsageWarning(isStale: false, at: now))

        var lookups = 0
        state.updateUsageWarning(at: now) { _ in
            lookups += 1
            return expiry
        }
        XCTAssertEqual(lookups, 0)
        XCTAssertNil(state.usageWarningUntil)

        state.sessions[1].agentStatus = "working"
        state.updateUsageWarning(at: now) { $0 == first.id ? expiry : nil }
        XCTAssertEqual(state.usageWarningUntil, expiry)
        state.updateUsageWarning(at: expiry) { _ in expiry }
        XCTAssertNil(state.usageWarningUntil)
    }
}
