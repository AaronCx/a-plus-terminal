#if DEBUG
import CoreGraphics
import Foundation
import Observation
import OSLog
import RemoteCore
import SwiftUI

// DEBUG-only, like the rest of `TestSeed`: a Monitor that is connected to
// nothing, so UI tests can drive the Monitor's input with no server and read
// back what it would have sent. Compiled out of release builds entirely.

extension TestSeed {
    /// `APLUSTERMINAL_TEST_DOUBLE_TAP_WINDOW=<seconds>`: how far apart two
    /// taps on a modifier of the key bar may come and still lock it. The
    /// window is measured when the app handles each tap, and a busy CI
    /// runner once took longer than the 0.35 seconds a person gets for the
    /// two taps of one synthesized double tap. UI tests that lock a modifier
    /// widen it; the 0.35 seconds themselves are the keyboard layer's unit
    /// tests' to check.
    static let doubleTapWindow: TimeInterval? = ProcessInfo.processInfo
        .environment["APLUSTERMINAL_TEST_DOUBLE_TAP_WINDOW"].flatMap(TimeInterval.init).flatMap { $0 > 0 ? $0 : nil }

    /// `APLUSTERMINAL_TEST_NO_SYSTEM_KEYBOARD=1`: the Monitor's text view
    /// brings up its key bar and no keyboard, which is how iOS shows it with
    /// a hardware keyboard attached. Whether a simulator shows its software
    /// keyboard depends on what it was last used for.
    static let hidesSystemKeyboard =
        ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_NO_SYSTEM_KEYBOARD"] == "1"

    /// `APLUSTERMINAL_TEST_VNC_RECORDER=1`: every monitor this launch opens
    /// gets a `DebugRecordingBackend` instead of a real connection.
    static let recordsMonitorInput =
        ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_VNC_RECORDER"] == "1"

    /// What every recording backend of this launch was asked to send.
    @MainActor static let monitorInputLog = DebugMonitorInputLog()

    /// The monitor manager's `makeConnection` while the seam is on. Nil
    /// without the launch variable, which is every normal run: the manager
    /// then makes real connections.
    @MainActor static var recordingBackendFactory: ((Server) -> any RemoteDesktopBackend)? {
        guard recordsMonitorInput else { return nil }
        listenForDrops()
        return { _ in DebugRecordingBackend(log: monitorInputLog) }
    }

    /// The Darwin notification that cuts the recording backend's connection,
    /// as a network does: a UI test posts it from its own process, also
    /// while a menu is open and no touch could reach the app.
    static let monitorDropNotification = "com.aaroncx.aplusterminal.test.monitor-drop"

    @MainActor private static func listenForDrops() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                // Delivered on the run loop that registered: the main one.
                MainActor.assumeIsolated { DebugRecordingBackend.latest?.drop() }
            },
            monitorDropNotification as CFString, nil, .deliverImmediately
        )
    }

    /// `APLUSTERMINAL_TEST_DUO_FOLD_FLIPS_MS=650` or `650,650`: the Monitor
    /// folds into the laptop pose or out of it, whichever it is not in, once
    /// for each number, that long after a key went down on the recording
    /// backend. XCUITest cannot fold a phone, and while it presses a key it
    /// cannot do anything else; so the app folds itself, at a moment the
    /// test's own press sets. The start is what `APLUSTERMINAL_TEST_DUO_FOLD`
    /// says.
    static let foldFlipDelays: [TimeInterval] = (ProcessInfo.processInfo
        .environment["APLUSTERMINAL_TEST_DUO_FOLD_FLIPS_MS"] ?? "")
        .split(separator: ",").compactMap { Double($0) }.map { $0 / 1000 }

    @MainActor static let foldFlip = DebugFoldFlip()

    /// The Monitor's fold reading with the flip applied. Everything after the
    /// reading is the real path.
    @MainActor static func seamFold(_ fold: DuoFold) -> DuoFold {
        guard foldFlip.isFlipped else { return fold }
        let posture: DuoPosture = fold.posture == .laptop ? .flat : .laptop
        return DuoFold.reading(regions: fabricatedBand(for: posture, in: fold.window).map { [$0] } ?? [],
                               localOrigin: .zero, window: fold.window, contentTop: fold.contentTop)
    }
}

/// Folds and unfolds the Monitor under a UI test (`TestSeed.foldFlipDelays`).
@MainActor
@Observable
final class DebugFoldFlip {
    private(set) var isFlipped = false
    @ObservationIgnored private var delays = TestSeed.foldFlipDelays
    @ObservationIgnored private var isPending = false

    /// A key went down on the recording backend. That is also what a repeat
    /// of a held key looks like, and one can arrive after a flip and before
    /// SwiftUI has acted on it. So there are as many flips as the test asked
    /// for, however many downs arrive.
    func keyWentDown() {
        guard !isPending, !delays.isEmpty else { return }
        let delay = delays.removeFirst()
        isPending = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            isFlipped.toggle()
            isPending = false
        }
    }
}

/// The input every `DebugRecordingBackend` of this launch was asked to send,
/// one word per call, in order: `K+ffe1` and `K-ffe1` (a key down and up, the
/// keysym in hexadecimal), `P640,400,1` (the pointer's position and the
/// buttons that are down, as their bits) and `S640,400,0,1` (the wheel:
/// position, then the horizontal and the vertical steps). The newest
/// `limit` words are kept.
@MainActor
@Observable
final class DebugMonitorInputLog {
    static let limit = 400

    private(set) var words: [String] = []
    /// How many connections were started this launch: a monitor that was
    /// left and opened again without reconnecting still counts one.
    private(set) var connections = 0

    func append(_ word: String) {
        words.append(word)
        if words.count > Self.limit {
            words.removeFirst(words.count - Self.limit)
        }
    }

    func connectionStarted() {
        connections += 1
    }
}

/// One line for every call the system makes on the Monitor's key views (a
/// press, a key command, inserted text, a delete, focus), in the unified log
/// under the category `monitor.keys`: how to see what a keyboard really
/// delivers. Only while the recording backend is in use, when nothing typed
/// reaches any host, so no key meant for a real host is ever logged.
enum MonitorKeyTrace {
    private static let log = Logger(subsystem: "com.aaroncx.aplusterminal", category: "monitor.keys")

    static func note(_ line: String) {
        guard TestSeed.recordsMonitorInput else { return }
        log.notice("\(line, privacy: .public)")
    }
}

/// A `RemoteDesktopBackend` that opens no socket and draws nothing. It
/// reports connecting, connected and a 1280 by 800 framebuffer on the next
/// turn of the main actor, and writes every key, pointer event and wheel
/// step it is given to the log. A connection after the first of a log takes
/// `reconnectTime` to come up, as a real one does, so that the Monitor is
/// seen while it reconnects.
@MainActor
final class DebugRecordingBackend: RemoteDesktopBackend {
    static let framebufferSize = CGSize(width: 1280, height: 800)
    static let reconnectTime: TimeInterval = 2
    /// The one that was started last, for `TestSeed.monitorDropNotification`.
    static private(set) weak var latest: DebugRecordingBackend?

    weak var delegate: (any RemoteDesktopBackendDelegate)?
    let capabilities: RemoteBackendCapabilities = []
    var frameSink: (any RemoteFrameSink)?
    var statsSink: (any RemoteStatsSink)?

    private let log: DebugMonitorInputLog
    private var isUp = false

    init(log: DebugMonitorInputLog) {
        self.log = log
    }

    func connect() {
        isUp = true
        Self.latest = self
        log.connectionStarted()
        let wait = log.connections > 1 ? Self.reconnectTime : 0
        Task { @MainActor [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard let self, self.isUp else { return }
            self.delegate?.backend(self, didChangeState: .connecting)
            self.delegate?.backend(self, didChangeState: .connected)
            self.delegate?.backend(self, didChangeFramebufferSize: Self.framebufferSize)
        }
    }

    /// Like a real backend: the last event of the connection still arrives,
    /// unless the owner stopped listening first.
    func disconnect() {
        guard isUp else { return }
        isUp = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.backend(self, didChangeState: .disconnected(nil))
        }
    }

    /// The connection is gone, and nobody asked for it.
    func drop() {
        guard isUp else { return }
        isUp = false
        delegate?.backend(self, didChangeState: .disconnected(
            RemoteBackendError(.connection, message: "The test cut the connection.")))
    }

    func key(_ keysym: RemoteKeysym, down: Bool) {
        log.append("K\(down ? "+" : "-")\(String(keysym.rawValue, radix: 16))")
        if down { TestSeed.foldFlip.keyWentDown() }
    }

    func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {
        log.append("P\(x),\(y),\(buttons.rawValue)")
    }

    func scroll(x: Int, y: Int, dx: Int, dy: Int) {
        log.append("S\(x),\(y),\(dx),\(dy)")
    }
}

/// What a UI test reads to see what the Monitor sent: a one-point element,
/// `monitor.inputLog`, whose accessibility value is the probe's fields
/// (`name=value`, separated by spaces), a bar, and the log's words. Shown
/// only while the recording backend is in use.
struct MonitorInputProbe: View {
    /// The pill's state: resting, or fully visible.
    var pillResting: Bool
    /// Which key view has the keys: `none`, `hardwareKeys` or
    /// `systemKeyboard`.
    var focus: MonitorKeyFocus
    /// The laptop pose's arrangement: `under` or `beside`; nil is `none`, the
    /// Standard layout.
    var arrangement: RemoteDeckLayout.Arrangement?
    /// How often the pill went from resting to fully visible. It rests again
    /// after three seconds, so a test that asks "did this wake it?" by the
    /// pill's state alone is a race.
    @State private var wakes = 0

    var body: some View {
        let log = TestSeed.monitorInputLog
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("monitor.inputLog")
            .accessibilityLabel("Monitor input log")
            .accessibilityValue(Self.value(pillResting: pillResting, wakes: wakes, focus: focus, arrangement: arrangement,
                                           connections: log.connections, words: log.words))
            .onChange(of: pillResting) { _, resting in
                if !resting { wakes += 1 }
            }
    }

    static func value(pillResting: Bool, wakes: Int, focus: MonitorKeyFocus,
                      arrangement: RemoteDeckLayout.Arrangement? = nil, connections: Int, words: [String]) -> String {
        let pose = switch arrangement {
        case nil: "none"
        case .trackpadUnder: "under"
        case .trackpadBeside: "beside"
        }
        return "pill=\(pillResting ? "resting" : "visible") wakes=\(wakes) focus=\(focus) pose=\(pose) connections=\(connections) | "
            + words.joined(separator: " ")
    }
}
#endif
