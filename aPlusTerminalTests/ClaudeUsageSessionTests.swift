import XCTest
@testable import aPlusTerminal

@MainActor
final class ClaudeUsageSessionTests: XCTestCase {
    private let observedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private var contextSnapshot: ClaudeUsageSample { .init(observedAt: observedAt, contextUsedPercentage: 42) }
    private var costSnapshot: ClaudeUsageSample { .init(observedAt: observedAt, totalCostUSD: 1.25) }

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
        XCTAssertFalse(session.receive(nil, connectionID: previousID, at: observedAt))
        XCTAssertEqual(session.sample?.presentation(at: observedAt)?.totalCostUSD, 1.25)
    }

    func testResetNotifiesWhileOtherFieldsRemainAndFreshnessClearsSnapshot() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let connectionID = try XCTUnwrap(session.connectionID)
        let reset = observedAt.addingTimeInterval(60)
        let expiry = observedAt.addingTimeInterval(300)
        let snapshot = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: .init(usedPercentage: 93, resetsAt: reset),
            contextUsedPercentage: 20
        )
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

    func testEmptyAndAbsentSnapshotsClearCurrentSample() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let connectionID = try XCTUnwrap(session.connectionID)
        var changes = 0
        session.onChange = { changes += 1 }

        for emptySnapshot in [nil, ClaudeUsageSample(observedAt: observedAt)] {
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
        session.receive(nil, connectionID: connectionID, at: observedAt)
        XCTAssertFalse(session.hadReading, "Nothing was read yet")

        session.receive(contextSnapshot, connectionID: connectionID, at: observedAt)
        XCTAssertTrue(session.hadReading)
        session.receive(nil, connectionID: connectionID, at: observedAt)
        XCTAssertNil(session.sample)
        XCTAssertTrue(session.hadReading)

        session.setConnected(false)
        XCTAssertFalse(session.hadReading)
        session.setConnected(true)
        XCTAssertFalse(session.hadReading)

        let nextID = try XCTUnwrap(session.connectionID)
        session.receive(contextSnapshot, connectionID: nextID, at: observedAt)
        session.clear()
        XCTAssertNil(session.sample)
        XCTAssertFalse(session.hadReading, "Switched off for the server")
        XCTAssertEqual(session.connectionID, nextID)
    }

    func testClockCorrectionCannotRestoreAResetLimit() throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let id = try XCTUnwrap(session.connectionID)
        let reset = observedAt.addingTimeInterval(60)
        let reading = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: .init(usedPercentage: 95, resetsAt: reset),
            sevenDay: .init(usedPercentage: 31),
            contextUsedPercentage: 42
        )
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
        let snapshot = ClaudeUsageSample(
            observedAt: now,
            fiveHour: .init(usedPercentage: 98, resetsAt: reset),
            contextUsedPercentage: 31
        )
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

    // MARK: - Looking at the host

    /// A host that answers from a list, and a clock that only counts.
    private final class Host {
        var answers: [String?]
        var looks = 0
        var pauses: [Duration] = []
        var beforeAnswer: () -> Void = {}

        init(_ answers: [String?]) { self.answers = answers }

        func look() -> String? {
            looks += 1
            beforeAnswer()
            return answers.removeFirst()
        }

        /// Ends the loop, as leaving the terminal does, when the list is empty.
        func pause(_ duration: Duration) throws {
            pauses.append(duration)
            if answers.isEmpty { throw CancellationError() }
        }
    }

    private let reading = "P 10 ttys009\nT ttys009\nF 10\ncontext 5\n"

    private func follow(
        _ session: ClaudeUsageSession, _ host: Host, named: Bool = false, isOn: @escaping () -> Bool = { true }
    ) async {
        await session.follow(isOn: isOn, look: { host.look() }, claudeNamed: { named }, pause: { try host.pause($0) })
    }

    /// A person looks at a shell pane and comes back to the Claude pane.
    func testLooksStayFrequentForFiveMinutesAfterAReading() async throws {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let host = Host(["", reading, reading] + Array(repeating: "", count: 5))
        await follow(session, host)
        XCTAssertEqual(host.pauses.map(\.components.seconds), [2, 120, 30, 30, 30, 30, 30, 30, 30])
        XCTAssertNil(session.sample)
        XCTAssertTrue(session.hadReading)

        // Leaving the app and coming back does not start it afresh.
        host.answers = Array(repeating: "", count: 6)
        host.pauses = []
        await follow(session, host)
        XCTAssertEqual(host.pauses.map(\.components.seconds), [2, 30, 30, 30, 30, 120, 120])

        host.answers = [reading, ""]
        host.pauses = []
        await follow(session, host)
        XCTAssertEqual(host.pauses.map(\.components.seconds), [2, 30, 30])

        // Another connection knows nothing of it.
        session.setConnected(false)
        session.setConnected(true)
        host.answers = [""]
        host.pauses = []
        await follow(session, host)
        XCTAssertEqual(host.pauses.map(\.components.seconds), [2, 120])
    }

    func testAServerThatIsOffIsNeverLookedAt() async {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let host = Host([reading, reading, reading])
        await follow(session, host, isOn: { false })
        XCTAssertEqual(host.looks, 0)
        XCTAssertNil(session.sample)

        // Switched off between two looks.
        await follow(session, host, isOn: { host.looks < 1 })
        XCTAssertEqual(host.looks, 1)
    }

    func testNoLookWithoutAConnectionOrAfterLeaving() async {
        let session = ClaudeUsageSession()
        let unconnected = Host([reading])
        await follow(session, unconnected)
        XCTAssertEqual(unconnected.looks, 0)

        session.setConnected(true)
        let left = Host([])
        await follow(session, left)
        XCTAssertEqual(left.looks, 0)
        XCTAssertEqual(left.pauses, [ClaudeUsageSession.settling])
    }

    func testTwoFailuresInARowEndTheLooksAndKeepTheReading() async {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let host = Host([nil, reading, nil, reading, nil, nil, reading])
        await follow(session, host)
        XCTAssertEqual(host.looks, 6)
        XCTAssertEqual(session.sample?.presentation(at: .now)?.contextUsedPercentage, 5)
    }

    func testAnAnswerAfterTheConnectionChangedOrTheTerminalWentIsDropped() async {
        let reconnected = ClaudeUsageSession()
        reconnected.setConnected(true)
        let late = Host([reading, reading])
        late.beforeAnswer = {
            reconnected.setConnected(false)
            reconnected.setConnected(true)
        }
        await follow(reconnected, late)
        XCTAssertEqual(late.looks, 1)
        XCTAssertNil(reconnected.sample)

        let left = ClaudeUsageSession()
        left.setConnected(true)
        let host = Host([reading, reading])
        let task = Task { await follow(left, host) }
        host.beforeAnswer = { task.cancel() }
        await task.value
        XCTAssertEqual(host.looks, 1)
        XCTAssertNil(left.sample)
        XCTAssertFalse(left.hadReading)
    }

    func testTheAgentNameIsReadWithEachAnswer() async {
        let session = ClaudeUsageSession()
        session.setConnected(true)
        let limits = "P 10 ttys001\nF 10\nfive_hour 20\nfive_hour_resets \(Int(Date.now.timeIntervalSince1970) + 600)\n"
        let host = Host([limits])
        await follow(session, host)
        XCTAssertNil(session.sample)
        host.answers = [limits]
        await follow(session, host, named: true)
        XCTAssertEqual(session.sample?.presentation(at: .now)?.fiveHourUsedPercentage, 20)
    }
}
