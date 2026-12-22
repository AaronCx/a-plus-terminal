import XCTest
@testable import aPlusTerminal

@MainActor
final class ClaudeUsageSessionTests: XCTestCase {
    private let observedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let contextSnapshot = Data(#"{"context_window":{"used_percentage":42}}"#.utf8)
    private let costSnapshot = Data(#"{"cost":{"total_cost_usd":1.25}}"#.utf8)

    func testTerminalsKeepIndependentSnapshotsAndDisconnectClearsOne() throws {
        let first = ClaudeUsageSession()
        let second = ClaudeUsageSession()
        first.setConnected(true)
        second.setConnected(true)
        let firstID = try XCTUnwrap(first.connectionID)
        let secondID = try XCTUnwrap(second.connectionID)

        XCTAssertNotEqual(firstID, secondID)
        XCTAssertTrue(first.receive(contextSnapshot, connectionID: firstID, at: observedAt))
        XCTAssertFalse(second.receive(contextSnapshot, connectionID: firstID, at: observedAt))
        XCTAssertNil(second.sample)
        XCTAssertTrue(second.receive(costSnapshot, connectionID: secondID, at: observedAt))

        first.setConnected(false)

        XCTAssertNil(first.sample)
        XCTAssertNil(first.connectionID)
        XCTAssertEqual(second.sample?.presentation(at: observedAt)?.totalCostUSD, 1.25)
    }

    func testReconnectRejectsLateSnapshotsFromPreviousConnection() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let previousID = try XCTUnwrap(session.connectionID)
        session.setConnected(true)
        XCTAssertEqual(session.connectionID, previousID)
        XCTAssertTrue(session.receive(contextSnapshot, connectionID: previousID, at: observedAt))

        session.setConnected(false)
        XCTAssertFalse(session.receive(contextSnapshot, connectionID: previousID, at: observedAt))
        session.setConnected(true)
        let newID = try XCTUnwrap(session.connectionID)
        XCTAssertNotEqual(newID, previousID)
        XCTAssertNil(session.sample)
        XCTAssertTrue(session.receive(costSnapshot, connectionID: newID, at: observedAt))

        XCTAssertFalse(session.receive(contextSnapshot, connectionID: previousID, at: observedAt))
        XCTAssertFalse(session.receive(Data(), connectionID: previousID, at: observedAt))
        XCTAssertEqual(session.sample?.presentation(at: observedAt)?.totalCostUSD, 1.25)
    }

    func testResetNotifiesWhileOtherFieldsRemainAndFreshnessClearsSnapshot() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let connectionID = try XCTUnwrap(session.connectionID)
        let reset = observedAt.addingTimeInterval(60)
        let expiry = observedAt.addingTimeInterval(300)
        let snapshot = Data("""
            {
                "rate_limits":{"five_hour":{"used_percentage":93,"resets_at":\(reset.timeIntervalSince1970)}},
                "context_window":{"used_percentage":20}
            }
            """.utf8)
        var changes = 0
        session.onChange = { changes += 1 }

        XCTAssertTrue(session.receive(snapshot, connectionID: connectionID, at: observedAt))
        XCTAssertEqual(session.sample?.activityWarningUntil(at: observedAt, isEnabled: true), reset)
        session.expire(at: reset.addingTimeInterval(-1))
        XCTAssertEqual(changes, 1)

        session.expire(at: reset)
        XCTAssertEqual(changes, 2)
        XCTAssertNil(session.sample?.activityWarningUntil(at: reset, isEnabled: true))
        XCTAssertEqual(session.sample?.presentation(at: reset)?.contextUsedPercentage, 20)
        session.expire(at: reset)
        XCTAssertEqual(changes, 2)

        session.expire(at: expiry)
        XCTAssertNil(session.sample)
        XCTAssertEqual(changes, 3)
    }

    func testMalformedAndAbsentSnapshotsClearCurrentSample() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let connectionID = try XCTUnwrap(session.connectionID)
        var changes = 0
        session.onChange = { changes += 1 }

        for emptySnapshot in [Data("{".utf8), Data("{}".utf8)] {
            XCTAssertTrue(session.receive(contextSnapshot, connectionID: connectionID, at: observedAt))
            XCTAssertNotNil(session.sample)
            XCTAssertTrue(session.receive(emptySnapshot, connectionID: connectionID, at: observedAt))
            XCTAssertNil(session.sample)
        }

        XCTAssertEqual(changes, 4)
    }

    func testTheStripKeepsItsPlaceFromTheFirstReadingToTheDisconnect() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let connectionID = try XCTUnwrap(session.connectionID)
        session.receive(Data("{}".utf8), connectionID: connectionID, at: observedAt)
        XCTAssertFalse(session.hadReading, "Nothing was read yet")

        session.receive(contextSnapshot, connectionID: connectionID, at: observedAt)
        XCTAssertTrue(session.hadReading)
        session.receive(Data("{}".utf8), connectionID: connectionID, at: observedAt)
        XCTAssertNil(session.sample)
        XCTAssertTrue(session.hadReading)

        session.setConnected(false)
        XCTAssertFalse(session.hadReading)
        session.setConnected(true)
        XCTAssertFalse(session.hadReading)
    }

    func testClockCorrectionCannotRestoreAResetLimit() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let id = try XCTUnwrap(session.connectionID)
        let reset = observedAt.addingTimeInterval(60)
        let reading = Data("""
            {"rate_limits":{"five_hour":{"used_percentage":95,"resets_at":\(reset.timeIntervalSince1970)},
                            "seven_day":{"used_percentage":31}},
             "context_window":{"used_percentage":42}}
            """.utf8)
        XCTAssertTrue(session.receive(reading, connectionID: id, at: observedAt))
        XCTAssertEqual(session.sample?.activityWarningUntil(at: observedAt, isEnabled: true), reset)

        session.expire(at: reset)
        let corrected = reset.addingTimeInterval(-2)
        session.expire(at: corrected)
        let usage = try XCTUnwrap(session.sample?.presentation(at: corrected))
        XCTAssertNil(usage.fiveHourUsedPercentage)
        XCTAssertNil(usage.nearLimitUntil)
        XCTAssertEqual(usage.sevenDayUsedPercentage, 31)
        XCTAssertEqual(usage.contextUsedPercentage, 42)
        XCTAssertNil(session.sample?.activityWarningUntil(at: corrected, isEnabled: true))
        session.expire(at: observedAt.addingTimeInterval(300))
        XCTAssertNil(session.sample, "A reset must never extend the snapshot's lifetime")
    }

    func testScheduledResetClearsWarningWithoutAnotherSnapshot() async throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let connectionID = try XCTUnwrap(session.connectionID)
        let now = Date.now
        let reset = now.addingTimeInterval(0.5)
        let snapshot = Data("""
            {"rate_limits":{"five_hour":{"used_percentage":98,"resets_at":\(reset.timeIntervalSince1970)}},
             "context_window":{"used_percentage":31}}
            """.utf8)
        XCTAssertTrue(session.receive(snapshot, connectionID: connectionID, at: now))
        XCTAssertNotNil(session.sample?.activityWarningUntil(at: now, isEnabled: true))

        let refreshed = expectation(description: "Notified at the limit reset")
        session.onChange = { refreshed.fulfill() }
        await fulfillment(of: [refreshed], timeout: 5)
        session.onChange = nil
        let remaining = try XCTUnwrap(session.sample?.presentation(at: .now))
        XCTAssertNil(remaining.nearLimitUntil)
        XCTAssertNil(remaining.fiveHourUsedPercentage)
        XCTAssertEqual(remaining.contextUsedPercentage, 31)
    }
}
