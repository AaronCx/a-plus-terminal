import Observation
import XCTest
@testable import aPlusTerminal

final class AppSettingsTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "AppSettingsTests")
        defaults.removePersistentDomain(forName: "AppSettingsTests")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "AppSettingsTests")
        super.tearDown()
    }

    func testDefaults() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.autoReattachMultiplexer, "auto-reattach defaults ON (§4.1)")
        XCTAssertTrue(settings.scrollWheelBridge, "wheel bridge defaults ON (§4.3)")
        XCTAssertFalse(settings.autoSendDictation, "auto-send defaults OFF (§4.4)")
        XCTAssertFalse(settings.multiplexerHintShown)
        XCTAssertEqual(settings.defaultAgentProfileID, "auto")
        XCTAssertEqual(settings.defaultMultiplexerProfileID, "tmux")
        XCTAssertFalse(settings.popOutSessions, "Pop-Out Sessions beta defaults OFF (PiP brief §3.3)")
        XCTAssertFalse(settings.autoPopOutOnAppSwitch, "auto pop-out defaults OFF (PiP brief §3.3)")
        XCTAssertTrue(settings.laptopLayoutWhenHalfFolded, "iPhone Duo laptop layout defaults ON (1.0.5 B.4)")
    }

    func testPersistsAcrossInstances() {
        let settings = AppSettings(defaults: defaults)
        settings.autoReattachMultiplexer = false
        settings.scrollWheelBridge = false
        settings.autoSendDictation = true
        settings.multiplexerHintShown = true
        settings.defaultAgentProfileID = "codex"
        settings.defaultMultiplexerProfileID = "zellij"
        settings.popOutSessions = true
        settings.autoPopOutOnAppSwitch = true
        settings.laptopLayoutWhenHalfFolded = false

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.autoReattachMultiplexer)
        XCTAssertFalse(reloaded.scrollWheelBridge)
        XCTAssertTrue(reloaded.autoSendDictation)
        XCTAssertTrue(reloaded.multiplexerHintShown)
        XCTAssertEqual(reloaded.defaultAgentProfileID, "codex")
        XCTAssertEqual(reloaded.defaultMultiplexerProfileID, "zellij")
        XCTAssertTrue(reloaded.popOutSessions)
        XCTAssertTrue(reloaded.autoPopOutOnAppSwitch)
        XCTAssertFalse(reloaded.laptopLayoutWhenHalfFolded)

        reloaded.laptopLayoutWhenHalfFolded = true
        XCTAssertTrue(AppSettings(defaults: defaults).laptopLayoutWhenHalfFolded, "turning it back on persists too")
    }

    func testMigratesLegacyKeys() {
        // A pre-refactor install wrote the old keys; the new properties must
        // honor them when the new keys are absent.
        defaults.set(false, forKey: "autoReattachTmux")
        defaults.set(true, forKey: "tmuxMouseHintShown")

        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.autoReattachMultiplexer, "legacy autoReattachTmux must carry over")
        XCTAssertTrue(settings.multiplexerHintShown, "legacy tmuxMouseHintShown must carry over")
    }

    func testClaudeUsageLiveActivityRequiresOptIn() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.showClaudeUsageInLiveActivity)
        settings.showClaudeUsageInLiveActivity = true
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertTrue(reloaded.showClaudeUsageInLiveActivity)
        reloaded.showClaudeUsageInLiveActivity = false
        XCTAssertFalse(AppSettings(defaults: defaults).showClaudeUsageInLiveActivity)
    }

    func testClaudeUsageLiveActivityRejectsNonBooleanConsent() {
        let malformed: [Any] = ["YES", "true", "1", 1, 2, -1, 1.25, ["true"], ["flag": true]]
        for value in malformed {
            defaults.set(value, forKey: "showClaudeUsageInLiveActivity")
            XCTAssertFalse(AppSettings(defaults: defaults).showClaudeUsageInLiveActivity,
                           "Unexpected consent from \(value)")
        }
    }

    func testClaudeUsageServersAreOffUntilSwitchedOnAndRemembered() {
        let first = UUID(), second = UUID()
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.claudeUsageServers.isEmpty)
        settings.claudeUsageServers = [first, second]
        XCTAssertEqual(AppSettings(defaults: defaults).claudeUsageServers, [first, second])
        settings.claudeUsageServers.remove(first)
        XCTAssertEqual(AppSettings(defaults: defaults).claudeUsageServers, [second])
    }

    func testClaudeUsageServersRejectAnythingButAListOfIDs() {
        let id = UUID()
        let malformed: [Any] = [true, 1, id.uuidString, [1, 2], [id.uuidString, 1], [id.uuidString: true], ["*"], Data([1])]
        for value in malformed {
            defaults.set(value, forKey: "claudeUsageServers")
            XCTAssertTrue(AppSettings(defaults: defaults).claudeUsageServers.isEmpty, "Unexpected consent from \(value)")
        }
    }

    @MainActor
    func testClaudeUsageWarningNeedsConsentAndACurrentSession() throws {
        let settings = AppSettings(defaults: defaults)
        let firstID = UUID(), secondID = UUID()
        let first = ClaudeUsageSession(), second = ClaudeUsageSession()
        var connected = [firstID: first, secondID: second]
        let router = ClaudeUsageRouter(settings: settings) { connected[$0] }
        first.setConnected(true)
        second.setConnected(true)
        first.receive(.init(observedAt: .now, fiveHour: .init(usedPercentage: 96)),
                      connectionID: try XCTUnwrap(first.connectionID))
        XCTAssertNil(router.warningUntil(for: firstID))
        settings.showClaudeUsageInLiveActivity = true
        XCTAssertNotNil(router.warningUntil(for: firstID))
        XCTAssertNil(router.warningUntil(for: secondID))

        connected.removeValue(forKey: firstID)
        XCTAssertNil(router.warningUntil(for: firstID))
        connected[firstID] = first
        first.clear()
        XCTAssertNil(router.warningUntil(for: firstID), "Switched off for the server")
        settings.showClaudeUsageInLiveActivity = false
        XCTAssertNil(router.warningUntil(for: firstID))
    }

    #if MESHYY
    func testVNCTelemetryOverlayDefaultsOffAndPersists() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.vncTelemetryOverlay, "the Monitor telemetry overlay is opt-in")
        settings.vncTelemetryOverlay = true
        XCTAssertTrue(AppSettings(defaults: defaults).vncTelemetryOverlay)
        settings.vncTelemetryOverlay = false
        XCTAssertFalse(AppSettings(defaults: defaults).vncTelemetryOverlay)
    }

    func testVNCFPSCounterDefaultsOffPersistsAndIsObserved() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.vncFPSCounter, "the FPS counter is opt-in")
        var changed = false
        withObservationTracking {
            _ = settings.vncFPSCounter
        } onChange: {
            changed = true
        }
        settings.vncFPSCounter = true
        XCTAssertTrue(changed, "the Monitor screen has to hear of the change")
        XCTAssertTrue(AppSettings(defaults: defaults).vncFPSCounter)
        XCTAssertFalse(AppSettings(defaults: defaults).vncTelemetryOverlay, "a switch of its own")
        settings.vncFPSCounter = false
        XCTAssertFalse(AppSettings(defaults: defaults).vncFPSCounter)
    }

    /// The Monitor screen shows and hides the overlay from this value, so a
    /// change has to reach SwiftUI (the property sits inside `#if MESHYY`).
    func testVNCTelemetryOverlayChangesAreObserved() {
        let settings = AppSettings(defaults: defaults)
        var changed = false
        withObservationTracking {
            _ = settings.vncTelemetryOverlay
        } onChange: {
            changed = true
        }
        settings.vncTelemetryOverlay = true
        XCTAssertTrue(changed)
    }
    #endif
}

final class ThemeTypeSizeTests: XCTestCase {
    func testAppTypeSizeMapping() {
        let defaults = UserDefaults(suiteName: "ThemeTypeSizeTests")!
        defaults.removePersistentDomain(forName: "ThemeTypeSizeTests")
        let store = ThemeStore(defaults: defaults)

        store.appFontSize = 14
        XCTAssertEqual(store.appTypeSize, .small)
        store.appFontSize = ThemeStore.defaultAppFontSize
        XCTAssertEqual(store.appTypeSize, .large, "default 17pt maps to the system default size")
        store.appFontSize = 22
        XCTAssertEqual(store.appTypeSize, .xxxLarge)
        defaults.removePersistentDomain(forName: "ThemeTypeSizeTests")
    }
}
