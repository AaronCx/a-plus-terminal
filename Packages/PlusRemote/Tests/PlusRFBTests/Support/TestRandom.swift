import Foundation
import Synchronization
@testable import PlusRFB

/// Random bytes that a test knows, for the account login: first the pieces
/// of a script, in order, each exactly as long as the bytes asked for; then
/// bytes from a seeded generator. A piece of the wrong length makes the
/// source report a failure, which the login turns into an error a test sees.
final class TestRandom: Sendable {
    private struct State {
        var script: [[UInt8]]
        var generator: SplitMix64
        var calls = 0
        var asked: [Int] = []
    }

    private let state: Mutex<State>

    init(script: [[UInt8]] = [], seed: UInt64 = 30) {
        state = Mutex(State(script: script, generator: SplitMix64(seed: seed)))
    }

    /// How many times bytes were asked for, and how many each time.
    var asked: [Int] { state.withLock { $0.asked } }

    /// What the login is given.
    var source: @Sendable (UnsafeMutableRawBufferPointer) -> Bool {
        { [self] buffer in self.fill(buffer) }
    }

    private func fill(_ buffer: UnsafeMutableRawBufferPointer) -> Bool {
        state.withLock { state in
            state.calls += 1
            state.asked.append(buffer.count)
            if !state.script.isEmpty {
                let piece = state.script.removeFirst()
                guard piece.count == buffer.count else { return false }
                for index in 0..<piece.count { buffer[index] = piece[index] }
                return true
            }
            for index in 0..<buffer.count { buffer[index] = UInt8(truncatingIfNeeded: state.generator.next()) }
            return true
        }
    }
}
