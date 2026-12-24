import CoreGraphics
import RemoteCore
import SwiftUI
import UIKit
import XCTest
@testable import aPlusTerminal

/// The Monitor's floating pill as values: where it is parked, which items it
/// shows and how wide, and when it rests. The view itself is driven by the UI
/// tests; `VNCMonitorPillLayoutTests` lays it out.
final class VNCMonitorPillTests: XCTestCase {
    private let pill = CGSize(width: 167, height: 44)
    /// An iPhone's safe area in portrait: below the Dynamic Island, above the
    /// home indicator.
    private let area = CGRect(x: 0, y: 62, width: 402, height: 778)

    // MARK: - Placement

    func testEachCornerParksThePillTwelvePointsInsideTheArea() {
        XCTAssertEqual(VNCPillCorner.margin, 12)
        XCTAssertEqual(VNCPillCorner.topLeading.frame(pill: pill, in: area),
                       CGRect(x: 12, y: 74, width: 167, height: 44))
        XCTAssertEqual(VNCPillCorner.topTrailing.frame(pill: pill, in: area),
                       CGRect(x: 223, y: 74, width: 167, height: 44))
        XCTAssertEqual(VNCPillCorner.bottomLeading.frame(pill: pill, in: area),
                       CGRect(x: 12, y: 784, width: 167, height: 44))
        XCTAssertEqual(VNCPillCorner.bottomTrailing.frame(pill: pill, in: area),
                       CGRect(x: 223, y: 784, width: 167, height: 44))
        for corner in VNCPillCorner.allCases {
            let frame = corner.frame(pill: pill, in: area)
            XCTAssertTrue(area.contains(frame), "\(corner) leaves the area: \(frame)")
            XCTAssertEqual(frame.size, pill, "\(corner) resizes the pill")
        }
    }

    func testADragSnapsToTheQuadrantThatHoldsThePillsCentre() {
        // The area's middle is (201, 451).
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: 100, y: 200), in: area), .topLeading)
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: 300, y: 200), in: area), .topTrailing)
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: 100, y: 700), in: area), .bottomLeading)
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: 300, y: 700), in: area), .bottomTrailing)
        // A flick can carry the centre outside the area: still a quadrant.
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: -500, y: 2000), in: area), .bottomLeading)
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: 900, y: -40), in: area), .topTrailing)
        // Exactly on a middle line: the trailing and the bottom side.
        XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: 201, y: 451), in: area), .bottomTrailing)
        // Every corner's own frame snaps back to that corner.
        for corner in VNCPillCorner.allCases {
            let frame = corner.frame(pill: pill, in: area)
            XCTAssertEqual(VNCPillCorner.nearest(to: CGPoint(x: frame.midX, y: frame.midY), in: area), corner)
        }
    }

    func testABottomCornerRidesAboveTheKeyboard() {
        // The keyboard takes the lower 336 points of the area.
        let above = CGRect(x: 0, y: 62, width: 402, height: 442)
        for corner in [VNCPillCorner.bottomLeading, .bottomTrailing] {
            let frame = corner.frame(pill: pill, in: above)
            XCTAssertEqual(frame.maxY, above.maxY - 12, "\(corner) sits 12 points above the keyboard's top edge")
            XCTAssertLessThan(frame.maxY, VNCPillCorner.bottomLeading.frame(pill: pill, in: area).maxY)
        }
        // A top corner does not move when the keyboard comes up.
        XCTAssertEqual(VNCPillCorner.topTrailing.frame(pill: pill, in: above),
                       VNCPillCorner.topTrailing.frame(pill: pill, in: area))
    }

    func testABottomCornerRidesAboveTheFoldInTheLaptopPose() throws {
        // The iPhone Duo simulator's band in the laptop pose (iOS 27.2), as
        // `VNCLaptopPoseTests` has it.
        let window = CGRect(x: 0, y: 0, width: 669, height: 951)
        let band = CGRect(x: 0, y: 455.5, width: 669, height: 40)
        let fold = DuoFold.reading(regions: [band], localOrigin: .zero, window: window, contentTop: 102)
        let pose = try XCTUnwrap(VNCLaptopPose(fold: fold, enabled: true, insets: RemoteDeckInsets(bottom: 34)))
        // The pill's area in that pose is the remote screen's: what is above the fold.
        for corner in VNCPillCorner.allCases {
            let frame = corner.frame(pill: pill, in: pose.screen)
            XCTAssertTrue(pose.screen.contains(frame), "\(corner): \(frame)")
            XCTAssertFalse(frame.intersects(pose.split.band), "\(corner) is on the band")
            XCTAssertFalse(frame.intersects(pose.split.input), "\(corner) is on the deck")
        }
        XCTAssertEqual(VNCPillCorner.bottomTrailing.frame(pill: pill, in: pose.screen).maxY, band.minY - 12)
    }

    func testTheRawValuesAreWhatIsStored() {
        XCTAssertEqual(VNCPillCorner.allCases.map(\.rawValue),
                       ["topLeading", "topTrailing", "bottomLeading", "bottomTrailing"])
    }

    func testTheCornerSurvivesANewAppSettingsOnTheSameDefaults() throws {
        let name = "VNCMonitorPillTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(AppSettings(defaults: defaults).monitorPillCorner, .topTrailing, "nothing stored: top trailing")
        for corner in VNCPillCorner.allCases {
            AppSettings(defaults: defaults).monitorPillCorner = corner
            XCTAssertEqual(defaults.string(forKey: "monitorPillCorner"), corner.rawValue)
            XCTAssertEqual(AppSettings(defaults: defaults).monitorPillCorner, corner)
        }
    }

    func testAnUnknownStoredCornerIsTopTrailing() throws {
        let name = "VNCMonitorPillTests.unknown"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        defaults.set("middle", forKey: "monitorPillCorner")
        XCTAssertEqual(AppSettings(defaults: defaults).monitorPillCorner, .topTrailing)
        // Not a string at all, as another build might have written it.
        defaults.set(3, forKey: "monitorPillCorner")
        XCTAssertEqual(AppSettings(defaults: defaults).monitorPillCorner, .topTrailing)
    }

    // MARK: - Items

    func testConnectedAndViewOnlyShowsCloseTheControlSwitchAndQuality() {
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: false, pipAvailable: false),
                       [.close, .pointer, .quality])
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: false, pipAvailable: true),
                       [.close, .pointer, .quality, .popOut])
    }

    func testControlOnAddsTheKeyboard() {
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: true, pipAvailable: false),
                       [.close, .keyboard, .pointer, .quality])
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: true, pipAvailable: true),
                       [.close, .keyboard, .pointer, .quality, .popOut])
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: true, pipAvailable: true,
                                            displayChoice: true, sound: true),
                       VNCPillItem.allCases, "every item, in the order the pill lays them out")
    }

    func testTheSpeakerIsBetweenTheDisplaysAndThePopOutAndNeedsAConnection() {
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: false, pipAvailable: true, sound: true),
                       [.close, .pointer, .quality, .sound, .popOut])
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: false, pipAvailable: true,
                                            displayChoice: true, sound: true),
                       [.close, .pointer, .quality, .displays, .sound, .popOut])
        for state in [VNCMonitorSessionState.connecting, .reconnecting, .suspended, .closed] {
            XCTAssertEqual(VNCPillItems.visible(state: state, controlEnabled: false, pipAvailable: true, sound: true),
                           [.close], "\(state)")
        }
    }

    // MARK: - Width

    /// The widths iPhones have, upright, with Display Zoom (320) and without.
    func testEveryItemFitsBetweenTheMarginsOfEveryIPhone() {
        let all = VNCPillItem.allCases.count
        XCTAssertEqual(VNCPillWidth.pill(count: all, item: VNCPillWidth.widestItem), 355)
        for width: CGFloat in [320, 375, 390, 393, 402, 420, 430, 440] {
            for count in 1...all {
                let item = VNCPillWidth.item(count: count, in: width)
                XCTAssertLessThanOrEqual(VNCPillWidth.pill(count: count, item: item),
                                         width - 2 * VNCPillCorner.margin, "\(count) items in \(width)")
                XCTAssertGreaterThanOrEqual(item, 35, "\(count) items in \(width)")
            }
        }
        // Narrower only where they do not fit: every item from 390 on, and
        // as many as a pill had before the speaker everywhere but at 320.
        XCTAssertEqual(VNCPillWidth.item(count: all, in: 390), 44)
        XCTAssertEqual(VNCPillWidth.item(count: all, in: 375), 43)
        XCTAssertEqual(VNCPillWidth.item(count: all - 1, in: 375), 44)
        XCTAssertEqual(VNCPillWidth.item(count: all, in: 320), 35)
        XCTAssertEqual(VNCPillWidth.item(count: 5, in: 320), 44)
        // Before the first layout there is no area.
        XCTAssertEqual(VNCPillWidth.item(count: all, in: 0), 32)
    }

    func testReconnectingKeepsTheKeyboardAndDropsWhatNeedsAConnection() {
        XCTAssertEqual(VNCPillItems.visible(state: .reconnecting, controlEnabled: true, pipAvailable: true),
                       [.close, .keyboard])
        XCTAssertEqual(VNCPillItems.visible(state: .reconnecting, controlEnabled: false, pipAvailable: true),
                       [.close])
    }

    /// F5. In the laptop pose the pill has no keyboard item, in any state:
    /// the system keyboard never comes up there, and an item whose action
    /// cannot work is not shown. Everything else is as in the Standard
    /// layout.
    func testTheLaptopPoseHasNoKeyboardItemInAnyState() {
        let every: [VNCMonitorSessionState] = [
            .idle, .connecting, .authenticating, .connected, .reconnecting, .suspended,
            .failed("The host closed the connection."), .closed,
        ]
        for state in every {
            for control in [false, true] {
                for pip in [false, true] {
                    let standard = VNCPillItems.visible(state: state, controlEnabled: control, pipAvailable: pip)
                    let posed = VNCPillItems.visible(state: state, controlEnabled: control, pipAvailable: pip,
                                                     laptopPose: true)
                    XCTAssertFalse(posed.contains(.keyboard), "\(state), Control \(control), pop-out \(pip)")
                    XCTAssertEqual(posed, standard.filter { $0 != .keyboard }, "\(state), Control \(control)")
                }
            }
        }
        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: true, pipAvailable: true, laptopPose: true),
                       [.close, .pointer, .quality, .popOut])
    }

    func testCloseIsThereInEveryStateAndAloneWhenNotConnected() {
        let notConnected: [VNCMonitorSessionState] = [
            .idle, .connecting, .authenticating, .suspended, .failed("The host closed the connection."), .closed,
        ]
        for state in notConnected {
            for control in [false, true] {
                XCTAssertEqual(VNCPillItems.visible(state: state, controlEnabled: control, pipAvailable: true),
                               [.close], "\(state), Control \(control)")
            }
        }
        let every: [VNCMonitorSessionState] = notConnected + [.connected, .reconnecting]
        for state in every {
            for control in [false, true] {
                for pip in [false, true] {
                    let items = VNCPillItems.visible(state: state, controlEnabled: control, pipAvailable: pip)
                    XCTAssertEqual(items.first, .close, "the only way out is missing: \(state)")
                    XCTAssertEqual(items, VNCPillItem.allCases.filter(items.contains), "out of order: \(state)")
                }
            }
        }
    }

    // MARK: - Menus

    func testCloseIsAMenuTitledWithTheMonitorsNameAndNeverDisconnectsFirst() {
        let menu = VNCPillMenu.close(name: "Studio Mac", state: .connected)
        XCTAssertEqual(menu.title, "Studio Mac")
        XCTAssertEqual(menu.entries.map(\.title), ["Back to Sessions", "Disconnect"])
        XCTAssertEqual(menu.entries.map(\.choice), [.backToSessions, .disconnect])
        XCTAssertEqual(menu.entries.map(\.isDestructive), [false, true])
        // Every state with a connection or an attempt to end.
        for state in [VNCMonitorSessionState.connecting, .authenticating, .reconnecting] {
            XCTAssertEqual(VNCPillMenu.close(name: "Studio Mac", state: state).entries.last?.title, "Disconnect")
        }
    }

    func testTheSecondEntryReadsCloseWhenThereIsNothingToDisconnect() {
        for state in [VNCMonitorSessionState.failed("Connection closed."), .suspended, .idle] {
            let menu = VNCPillMenu.close(name: "Studio Mac", state: state)
            XCTAssertEqual(menu.entries.map(\.title), ["Back to Sessions", "Close"], "\(state)")
            XCTAssertEqual(menu.entries.last?.choice, .disconnect, "it still ends the monitor: \(state)")
            XCTAssertEqual(menu.entries.last?.isDestructive, true)
        }
    }

    func testThePointerMenuHasTheTwoModesAndUnderADividerTheWayBackToViewOnly() {
        let trackpad = VNCPillMenu.pointer(mode: .trackpad)
        XCTAssertEqual(trackpad.title, "Pointer Mode")
        XCTAssertEqual(trackpad.entries.map(\.title), ["Trackpad", "Touch", "View Only"])
        XCTAssertEqual(trackpad.entries.map(\.choice), [.pointerMode(.trackpad), .pointerMode(.touch), .viewOnly])
        XCTAssertEqual(trackpad.entries.map(\.isOn), [true, false, false], "the mode in effect is ticked")
        XCTAssertEqual(trackpad.entries.map(\.afterDivider), [false, false, true],
                       "the way out of Control is set apart from the two modes")
        XCTAssertEqual(trackpad.entries.filter(\.isDestructive).count, 0)

        let touch = VNCPillMenu.pointer(mode: .touch)
        XCTAssertEqual(touch.entries.map(\.isOn), [false, true, false])
        XCTAssertEqual(touch.entries.map(\.title), trackpad.entries.map(\.title))
        // View Only is never the ticked one: with Control off there is no menu.
        XCTAssertEqual(touch.entries.last?.choice, .viewOnly)
    }

    func testThePointerItemShowsTheModeInEffect() {
        XCTAssertEqual(VNCPillMenu.pointerTitle(.trackpad), "Trackpad")
        XCTAssertEqual(VNCPillMenu.pointerTitle(.touch), "Touch")
        XCTAssertEqual(VNCPillMenu.pointerSymbol(.trackpad), "rectangle.and.hand.point.up.left")
        XCTAssertEqual(VNCPillMenu.pointerSymbol(.touch), "hand.tap")
        // Both are symbols the system has: a name it lacks draws nothing.
        for mode in VNCPointerMode.allCases {
            XCTAssertNotNil(UIImage(systemName: VNCPillMenu.pointerSymbol(mode)), "\(mode)")
        }
        // No other menu of the pill has a divider.
        let close = VNCPillMenu.close(name: "Studio Mac", state: .connected)
        let quality = VNCPillMenu.quality(current: .balanced, framebufferSize: .zero)
        XCTAssertEqual((close.entries + quality.entries).filter(\.afterDivider).count, 0)
    }

    func testTheQualityMenuSaysTheModeAndTheSizeAndTicksThePresetInEffect() {
        let menu = VNCPillMenu.quality(current: .balanced, framebufferSize: CGSize(width: 2560, height: 1440))
        XCTAssertEqual(menu.title, "VNC · 2560 × 1440")
        XCTAssertEqual(menu.entries.map(\.title), ["Sharp", "Balanced", "Fast"])
        XCTAssertEqual(menu.entries.map(\.isOn), [false, true, false])
        XCTAssertEqual(menu.entries.map(\.choice), [.quality(.sharp), .quality(.balanced), .quality(.fast)])
        XCTAssertEqual(menu.entries.filter(\.isDestructive).count, 0)

        XCTAssertEqual(VNCPillMenu.quality(current: .fast, framebufferSize: CGSize(width: 1280, height: 800))
            .entries.map(\.isOn), [false, false, true])
        // Before the host has said how large its screen is.
        XCTAssertEqual(VNCPillMenu.quality(current: .sharp, framebufferSize: .zero).title, "VNC")
    }

    // MARK: - Rest

    func testThePillRestsThreeSecondsAfterTheLastThingThatWokeIt() {
        let rest = VNCPillRest(connected: true)
        XCTAssertEqual(VNCPillRest.delay, 3)
        XCTAssertFalse(rest.keptAwake)
        XCTAssertFalse(rest.isResting(idleFor: 0))
        XCTAssertFalse(rest.isResting(idleFor: 2.99))
        XCTAssertTrue(rest.isResting(idleFor: 3))
        XCTAssertTrue(rest.isResting(idleFor: 600))
    }

    func testThePillNeverRestsWithVoiceOverAnOpenMenuADragOrNoConnection() {
        let kept: [(String, VNCPillRest)] = [
            ("VoiceOver or Switch Control", VNCPillRest(connected: true, assistiveTechnology: true)),
            ("an open menu", VNCPillRest(connected: true, menuOpen: true)),
            ("a drag", VNCPillRest(connected: true, dragging: true)),
            ("not connected", VNCPillRest(connected: false)),
        ]
        for (name, rest) in kept {
            XCTAssertTrue(rest.keptAwake, name)
            XCTAssertFalse(rest.isResting(idleFor: 3), name)
            XCTAssertFalse(rest.isResting(idleFor: 600), name)
        }
    }

    func testRestingIsAGhostAndNeverInvisible() {
        XCTAssertEqual(VNCPillLook.of(resting: false, increasedContrast: false), .awake)
        XCTAssertEqual(VNCPillLook.of(resting: false, increasedContrast: true), .awake)
        XCTAssertEqual(VNCPillLook.awake, VNCPillLook(symbols: 1, material: 1, shade: 0))
        let ghost = VNCPillLook.of(resting: true, increasedContrast: false)
        let strong = VNCPillLook.of(resting: true, increasedContrast: true)
        XCTAssertLessThan(ghost.symbols, 0.75, "it fades")
        XCTAssertLessThan(ghost.shade, 0.75, "and the remote screen shows through")
        XCTAssertGreaterThan(strong.symbols, ghost.symbols)
        XCTAssertGreaterThan(strong.shade, ghost.shade)
        // The material would fade to light grey over a white page.
        XCTAssertEqual(ghost.material, 0)
        XCTAssertEqual(strong.material, 0)
    }

    /// The resting pill is the only way out of the Monitor, over whatever the
    /// remote screen shows: its symbols stay at least three to one apart from
    /// the pill under them (WCAG's least for a control), over white, black
    /// and everything between, and more with Increase Contrast.
    func testTheRestingPillCanBeReadOverEveryBackground() {
        func luminance(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        for (increased, least) in [(false, 3.0), (true, 4.5)] {
            let look = VNCPillLook.of(resting: true, increasedContrast: increased)
            for step in 0...20 {
                let background = Double(step) / 20
                let pill = background * (1 - look.shade)
                let symbol = pill + (1 - pill) * look.symbols
                let contrast = (luminance(symbol) + 0.05) / (luminance(pill) + 0.05)
                XCTAssertGreaterThanOrEqual(contrast, least, "over \(background), Increase Contrast \(increased)")
            }
        }
    }
}

/// The Debug-only backend the UI tests of the Monitor's input stand on: it
/// has to come up like a connection, and its words are what those tests read.
@MainActor
final class DebugRecordingBackendTests: XCTestCase {
    /// Collects what a backend tells its owner.
    private final class Owner: RemoteDesktopBackendDelegate {
        var states: [RemoteConnectionState] = []
        var sizes: [CGSize] = []

        func backend(_ backend: any RemoteDesktopBackend, didChangeState state: RemoteConnectionState) {
            states.append(state)
        }

        func backend(_ backend: any RemoteDesktopBackend, didRequest request: RemoteCredentialRequest,
                     completion: @escaping @MainActor (RemoteCredential?) -> Void) {
            completion(nil)
        }

        func backend(_ backend: any RemoteDesktopBackend, didChangeFramebufferSize size: CGSize) {
            sizes.append(size)
        }

        func backend(_ backend: any RemoteDesktopBackend, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint) {}
        func backend(_ backend: any RemoteDesktopBackend, didMovePointerTo position: CGPoint) {}
    }

    func testItComesUpOnTheNextTurnAndReportsItsEnd() async {
        let log = DebugMonitorInputLog()
        let backend = DebugRecordingBackend(log: log)
        let owner = Owner()
        backend.delegate = owner

        backend.connect()
        XCTAssertEqual(owner.states, [], "nothing before connect() returns")
        XCTAssertEqual(log.connections, 1)
        await settle { owner.states.count == 2 }
        XCTAssertEqual(owner.states, [.connecting, .connected])
        XCTAssertEqual(owner.sizes, [CGSize(width: 1280, height: 800)])

        backend.disconnect()
        await settle { owner.states.count == 3 }
        XCTAssertEqual(owner.states.last, .disconnected(nil))
        backend.disconnect()
        await Task.yield()
        XCTAssertEqual(owner.states.count, 3, "one end per connection")
    }

    /// A UI test cuts the connection: the owner hears of an error, once, and
    /// the session's quiet reconnect takes a moment, as a real one does.
    func testACutConnectionIsReportedAndTheNextOneTakesAMoment() async {
        let log = DebugMonitorInputLog()
        let backend = DebugRecordingBackend(log: log)
        let owner = Owner()
        backend.delegate = owner
        backend.connect()
        XCTAssertTrue(DebugRecordingBackend.latest === backend)
        await settle { owner.states.count == 2 }
        backend.drop()
        backend.drop()
        XCTAssertEqual(owner.states.count, 3)
        guard case .disconnected(let error?) = owner.states.last else { return XCTFail("\(owner.states)") }
        XCTAssertEqual(error.category, .connection)

        let next = DebugRecordingBackend(log: log)
        let nextOwner = Owner()
        next.delegate = nextOwner
        next.connect()
        XCTAssertEqual(log.connections, 2)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(nextOwner.states, [], "not on the next turn")
        try? await Task.sleep(for: .seconds(DebugRecordingBackend.reconnectTime))
        await settle { nextOwner.states.count == 2 }
        XCTAssertEqual(nextOwner.states, [.connecting, .connected])
    }

    func testAnOwnerThatStoppedListeningHearsNothing() async {
        let backend = DebugRecordingBackend(log: DebugMonitorInputLog())
        let owner = Owner()
        backend.delegate = owner
        backend.connect()
        backend.delegate = nil
        backend.disconnect()
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(owner.states, [])
    }

    func testEveryCallIsOneWordInOrder() {
        let log = DebugMonitorInputLog()
        let backend = DebugRecordingBackend(log: log)
        backend.key(.shiftLeft, down: true)
        backend.key(RemoteKeysym(rawValue: 0x48), down: true)
        backend.key(RemoteKeysym(rawValue: 0x48), down: false)
        backend.key(.shiftLeft, down: false)
        backend.pointer(x: 640, y: 400, buttons: [.left])
        backend.pointer(x: 640, y: 400, buttons: [])
        backend.pointer(x: 1, y: 2, buttons: [.left, .right])
        backend.scroll(x: 640, y: 400, dx: 0, dy: 1)
        backend.scroll(x: 3, y: 4, dx: -2, dy: 0)
        XCTAssertEqual(log.words, ["K+ffe1", "K+48", "K-48", "K-ffe1", "P640,400,1", "P640,400,0", "P1,2,5",
                                   "S640,400,0,1", "S3,4,-2,0"])
        XCTAssertEqual(MonitorInputProbe.value(pillResting: false, wakes: 0, focus: .systemKeyboard, connections: 1,
                                               words: ["K+ffe1", "K-ffe1"]),
                       "pill=visible wakes=0 focus=systemKeyboard pose=none connections=1 | K+ffe1 K-ffe1")
        XCTAssertEqual(MonitorInputProbe.value(pillResting: true, wakes: 3, focus: .none, connections: 2, words: []),
                       "pill=resting wakes=3 focus=none pose=none connections=2 | ")
        XCTAssertEqual(MonitorInputProbe.value(pillResting: true, wakes: 3, focus: .hardwareKeys, connections: 2,
                                               words: []),
                       "pill=resting wakes=3 focus=hardwareKeys pose=none connections=2 | ")
        // The laptop pose, as the UI tests read it.
        XCTAssertEqual(MonitorInputProbe.value(pillResting: false, wakes: 1, focus: .hardwareKeys,
                                               arrangement: .trackpadUnder, connections: 1, words: []),
                       "pill=visible wakes=1 focus=hardwareKeys pose=under connections=1 | ")
        XCTAssertEqual(MonitorInputProbe.value(pillResting: false, wakes: 1, focus: .none,
                                               arrangement: .trackpadBeside, connections: 1, words: ["K+61"]),
                       "pill=visible wakes=1 focus=none pose=beside connections=1 | K+61")
    }

    func testTheLogKeepsTheNewestFourHundredWords() {
        let log = DebugMonitorInputLog()
        let backend = DebugRecordingBackend(log: log)
        for x in 0..<450 {
            backend.pointer(x: x, y: 0, buttons: [])
        }
        XCTAssertEqual(DebugMonitorInputLog.limit, 400)
        XCTAssertEqual(log.words.count, 400)
        XCTAssertEqual(log.words.first, "P50,0,0")
        XCTAssertEqual(log.words.last, "P449,0,0")
    }

    func testASessionOnItConnectsAndRecordsOnlyWithControlOn() async {
        let log = DebugMonitorInputLog()
        let session = VNCMonitorSession(
            server: Server(name: "Recorder", host: "127.0.0.1", port: 5900, username: "", kind: .vncMonitor,
                           vncAuthMethod: .ard),
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { _ in DebugRecordingBackend(log: log) }
        )
        session.connect()
        await settle { session.state == .connected && session.framebufferSize.width > 0 }
        XCTAssertEqual(session.state, .connected)
        XCTAssertEqual(session.framebufferSize, CGSize(width: 1280, height: 800))

        session.sendTap(at: CGPoint(x: 640, y: 400))
        XCTAssertEqual(log.words, [], "a monitor opens view-only")
        session.setControlEnabled(true)
        session.sendTap(at: CGPoint(x: 640, y: 400))
        XCTAssertEqual(log.words, ["P640,400,0", "P640,400,1", "P640,400,0"])
        session.close()
    }
}

@MainActor
final class VNCMonitorPillLayoutTests: XCTestCase {
    /// The pill itself, laid out: where the buttons behind its menus really
    /// are says where the grip begins and the last item ends.
    func testTheLaidOutPillLiesBetweenTheMargins() async throws {
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: "VNCMonitorPillTests.layout")))
        let pip = PiPCoordinator(settings: settings)
        let passwords = PasswordStore(secrets: InMemorySecretStore())
        let backend = EverythingBackend()
        let manager = VNCMonitorManager(passwords: passwords, makeConnection: { _ in backend })
        let session = manager.open(server: Server(name: "mini", host: "mini.local", port: 5900, username: "me",
                                                  kind: .vncMonitor, vncAuthMethod: .ard))
        backend.comeUp()
        session.setControlEnabled(true)
        let items = VNCPillItems.visible(state: session.state, controlEnabled: true, pipAvailable: pip.isAvailable,
                                         displayChoice: session.canChooseDisplay, sound: session.hasSound)
        XCTAssertEqual(items, VNCPillItem.allCases.filter { $0 != .popOut || pip.isAvailable })

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for width: CGFloat in [320, 375, 402] {
            let area = CGRect(x: 0, y: 0, width: width, height: 600)
            let host = UIHostingController(rootView: VNCMonitorPill(
                session: session, area: area, keyboardUp: false, resting: .constant(false),
                onKeyboard: {}, onLeave: {})
                .frame(width: width, height: area.height)
                .environment(manager)
                .environment(ServerStore(fileURL: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)))
                .environment(pip)
                .environment(settings))
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: scene)
            window.frame = area
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.frame = area
            func frame(of item: VNCPillItem) -> CGRect? {
                host.view.layoutIfNeeded()
                return Self.button("monitor.pill.\(item.rawValue)", in: host.view).map { $0.convert($0.bounds, to: host.view) }
            }
            let side = VNCPillWidth.item(count: items.count, in: width)
            // The pill measures itself first and then goes to its corner.
            await settle { (frame(of: .close)?.minX ?? 0) >= VNCPillCorner.margin + VNCPillWidth.grip }
            let close = try XCTUnwrap(frame(of: .close), "\(width)")
            let displays = try XCTUnwrap(frame(of: .displays), "\(width)")
            XCTAssertEqual(close.size, CGSize(width: side, height: VNCMonitorPill.height), "\(width)")
            XCTAssertEqual(displays.size, close.size, "\(width)")
            XCTAssertGreaterThanOrEqual(close.minX - VNCPillWidth.grip, VNCPillCorner.margin - 0.5, "the grip, \(width)")
            let after = CGFloat(items.count - 1 - (try XCTUnwrap(items.firstIndex(of: .displays))))
            XCTAssertEqual(displays.maxX + after * side + VNCPillWidth.end, width - VNCPillCorner.margin,
                           accuracy: 0.5, "the last item, \(width)")
        }
    }

    private static func button(_ identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        return view.subviews.lazy.compactMap { button(identifier, in: $0) }.first
    }

    /// A Mac with two displays and sound.
    private final class EverythingBackend: RemoteDesktopBackend {
        weak var delegate: (any RemoteDesktopBackendDelegate)?
        let capabilities: RemoteBackendCapabilities = [.displayChoice, .sound]
        var frameSink: (any RemoteFrameSink)?
        var statsSink: (any RemoteStatsSink)?
        func connect() {}
        func disconnect() {}
        func key(_ keysym: RemoteKeysym, down: Bool) {}
        func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {}
        func scroll(x: Int, y: Int, dx: Int, dy: Int) {}

        func comeUp() {
            delegate?.backend(self, didUpdateDisplays: [1, 2].map { id in
                RemoteDisplay(id: id, isMain: id == 1, pixelSize: RemotePixelSize(width: 1920, height: 1080))
            }, current: nil)
            delegate?.backend(self, didChangeState: .connected)
        }
    }
}
