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
        return { _ in DebugRecordingBackend(log: monitorInputLog) }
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
/// step it is given to the log.
@MainActor
final class DebugRecordingBackend: RemoteDesktopBackend {
    static let framebufferSize = CGSize(width: 1280, height: 800)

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
        log.connectionStarted()
        Task { @MainActor [weak self] in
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

    func key(_ keysym: RemoteKeysym, down: Bool) {
        log.append("K\(down ? "+" : "-")\(String(keysym.rawValue, radix: 16))")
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

    var body: some View {
        let log = TestSeed.monitorInputLog
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("monitor.inputLog")
            .accessibilityLabel("Monitor input log")
            .accessibilityValue(Self.value(pillResting: pillResting, focus: focus, connections: log.connections,
                                           words: log.words))
    }

    static func value(pillResting: Bool, focus: MonitorKeyFocus, connections: Int, words: [String]) -> String {
        "pill=\(pillResting ? "resting" : "visible") focus=\(focus) connections=\(connections) | "
            + words.joined(separator: " ")
    }
}
#endif
