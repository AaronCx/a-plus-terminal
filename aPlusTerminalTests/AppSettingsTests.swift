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

    #if MESHYY
    func testVNCTelemetryOverlayDefaultsOffAndPersists() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.vncTelemetryOverlay, "the Monitor telemetry overlay is opt-in")
        settings.vncTelemetryOverlay = true
        XCTAssertTrue(AppSettings(defaults: defaults).vncTelemetryOverlay)
        settings.vncTelemetryOverlay = false
        XCTAssertFalse(AppSettings(defaults: defaults).vncTelemetryOverlay)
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
