import CoreGraphics
import Foundation
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// A scripted `RemoteDesktopBackend` for the tests of the Monitor's input.
/// It records keys, pointer events and scrolls in ONE list, in the order they
/// were made, because the order between a key and a click is what several of
/// those tests are about. It opens nothing.
@MainActor
final class RecordingBackend: RemoteDesktopBackend {
    enum Event: Equatable {
        case key(RemoteKeysym, down: Bool)
        case pointer(x: Int, y: Int, buttons: RemotePointerButtons)
        case scroll(x: Int, y: Int, dx: Int, dy: Int)
    }

    weak var delegate: (any RemoteDesktopBackendDelegate)?
    let capabilities: RemoteBackendCapabilities = []
    var frameSink: (any RemoteFrameSink)?
    var statsSink: (any RemoteStatsSink)?
    private(set) var connectCalls = 0
    private(set) var disconnectCalls = 0
    private(set) var events: [Event] = []

    func connect() { connectCalls += 1 }
    func disconnect() { disconnectCalls += 1 }

    func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {
        events.append(.pointer(x: x, y: y, buttons: buttons))
    }

    func scroll(x: Int, y: Int, dx: Int, dy: Int) {
        events.append(.scroll(x: x, y: y, dx: dx, dy: dy))
    }

    func key(_ keysym: RemoteKeysym, down: Bool) {
        events.append(.key(keysym, down: down))
    }

    /// Everything recorded so far as one line (see `inputText`).
    var text: String { inputText(events) }

    /// The key events alone.
    var keys: [Event] {
        events.filter {
            if case .key = $0 { return true }
            return false
        }
    }

    /// The line of everything recorded since the last call, which is then
    /// forgotten: a test reads one step at a time.
    func take() -> String {
        defer { events.removeAll() }
        return text
    }

    func emit(_ state: RemoteConnectionState) {
        delegate?.backend(self, didChangeState: state)
    }

    func emitFramebufferSize(_ size: CGSize) {
        delegate?.backend(self, didChangeFramebufferSize: size)
    }

    /// The connection is up and has a screen: what a session needs before it
    /// forwards anything.
    func comeUp(size: CGSize = CGSize(width: 1920, height: 1080)) {
        emit(.connected)
        emitFramebufferSize(size)
    }
}

/// Makes a `RecordingBackend` per connection and keeps them, with the server
/// each was made for, in order.
@MainActor
final class RecordingBackendFactory {
    private(set) var created: [RecordingBackend] = []
    private(set) var servers: [Server] = []
    var latest: RecordingBackend { created.last! }

    func make(_ server: Server) -> any RemoteDesktopBackend {
        let backend = RecordingBackend()
        created.append(backend)
        servers.append(server)
        return backend
    }
}

/// Recorded input as one line of text, so that an expectation is one string:
/// `"P[]@100,200 Super_L↓ P[L]@100,200 P[]@100,200 Super_L↑"`.
///
/// A key is its name (see `keysymName`) with ↓ or ↑. A pointer event is `P`,
/// the buttons that are down (`L`, `M`, `R`) and the position. A scroll is
/// `S(dx,dy)` and the position.
func inputText(_ events: [RecordingBackend.Event]) -> String {
    events.map { event in
        switch event {
        case .key(let keysym, let down):
            return keysymName(keysym) + (down ? "↓" : "↑")
        case .pointer(let x, let y, let buttons):
            var names = ""
            if buttons.contains(.left) { names += "L" }
            if buttons.contains(.middle) { names += "M" }
            if buttons.contains(.right) { names += "R" }
            return "P[\(names)]@\(x),\(y)"
        case .scroll(let x, let y, let dx, let dy):
            return "S(\(dx),\(dy))@\(x),\(y)"
        }
    }.joined(separator: " ")
}

/// Key events alone as one line: `"Shift_L↓ H↓ H↑ Shift_L↑ i↓ i↑"`.
func keyText(_ events: [(keysym: RemoteKeysym, down: Bool)]) -> String {
    inputText(events.map { .key($0.keysym, down: $0.down) })
}

/// A keysym by name. A named key is its name; a printable ASCII character
/// other than a space is itself; everything else is its number in
/// hexadecimal (`0x20` for a space, `0xE9` for "é").
func keysymName(_ keysym: RemoteKeysym) -> String {
    let names: [UInt32: String] = [
        0xFFE1: "Shift_L", 0xFFE2: "Shift_R", 0xFFE3: "Control_L", 0xFFE4: "Control_R",
        0xFFE9: "Alt_L", 0xFFEA: "Alt_R", 0xFFEB: "Super_L", 0xFFEC: "Super_R",
        0xFF08: "BackSpace", 0xFF09: "Tab", 0xFF0D: "Return", 0xFF1B: "Escape", 0xFF63: "Insert",
        0xFFFF: "Delete", 0xFF50: "Home", 0xFF57: "End", 0xFF55: "PageUp", 0xFF56: "PageDown",
        0xFF51: "Left", 0xFF52: "Up", 0xFF53: "Right", 0xFF54: "Down",
    ]
    let value = keysym.rawValue
    if let name = names[value] { return name }
    if (0xFFBE...0xFFC9).contains(value) { return "F\(value - 0xFFBE + 1)" }
    if (0x21...0x7E).contains(value), let scalar = Unicode.Scalar(value) { return String(Character(scalar)) }
    return "0x" + String(value, radix: 16, uppercase: true)
}

/// A key of a hardware keyboard going down, as the system would report it.
func hardwareKey(
    _ usage: Int, _ characters: String = "", _ charactersIgnoringModifiers: String? = nil,
    _ modifiers: RemoteModifierFlags = []
) -> RemoteKeyPress {
    RemoteKeyPress(source: .hardware, usage: usage, characters: characters,
                   charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters.lowercased(),
                   modifiers: modifiers)
}

/// The id of that key, for its `keyUp`.
func hardwareKeyID(_ usage: Int) -> RemoteKeyPress.ID {
    RemoteKeyPress.ID(source: .hardware, usage: usage)
}

/// A clock a test sets by hand and a sleep it ends itself, as the
/// `VNCInputClock` of a session or a manager. Nothing ever waits for real
/// time: a session's wake-up sleeps until the test calls `releaseSleeps()`
/// (or, more often, the test calls `advanceKeyboard()` itself and the sleep
/// is cancelled by the next one).
@MainActor
final class TestInputClock {
    /// What the clock reads, in seconds.
    var now: TimeInterval = 0
    private let gate = SleepGate()

    var clock: VNCInputClock {
        let gate = gate
        return VNCInputClock(now: { self.now }, sleep: { try await gate.sleep($0) })
    }

    /// How long each sleep that is waiting now was asked to last.
    var sleeping: [TimeInterval] { gate.waiting }

    /// Ends every sleep that is waiting, as if its time had passed.
    func releaseSleeps() {
        gate.finish(throwing: nil)
    }

    /// Ends every sleep that is waiting as a cancelled one. For a test's
    /// tear-down: nothing is left suspended.
    func cancelSleeps() {
        gate.finish(throwing: CancellationError())
    }
}

/// The sleeps of a `TestInputClock`: each waits until the test ends it or its
/// task is cancelled.
private final class SleepGate: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [UUID: (delay: TimeInterval, continuation: CheckedContinuation<Void, Error>)] = [:]
    private var order: [UUID] = []

    var waiting: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return order.compactMap { pending[$0]?.delay }
    }

    func sleep(_ delay: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                // Under the lock: a task is marked cancelled before its
                // handler below runs, and the handler takes the same lock.
                // So either this sees the mark, or the handler finds the
                // entry.
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                pending[id] = (delay, continuation)
                order.append(id)
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let entry = pending.removeValue(forKey: id)
            order.removeAll { $0 == id }
            lock.unlock()
            entry?.continuation.resume(throwing: CancellationError())
        }
    }

    func finish(throwing error: Error?) {
        lock.lock()
        let entries = order.compactMap { pending[$0] }
        pending.removeAll()
        order.removeAll()
        lock.unlock()
        for entry in entries {
            if let error {
                entry.continuation.resume(throwing: error)
            } else {
                entry.continuation.resume()
            }
        }
    }
}

/// Lets tasks that are ready on the main actor run until `condition` holds,
/// for at most a second. For what a test started and cannot await: a task
/// that goes on after a `TestInputClock` sleep was ended.
@MainActor
func settle(until condition: @escaping @MainActor () -> Bool) async {
    var rounds = 0
    while !condition(), rounds < 200 {
        rounds += 1
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(5))
    }
}
