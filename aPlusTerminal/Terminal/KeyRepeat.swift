import Foundation

/// Repeats a key for as long as it is held, the way a keyboard does: once at
/// the press, again after a pause, and then at a steady pace. One key at a
/// time: the last one pressed.
@MainActor
final class KeyRepeat {
    /// From the press to the first repeat, in seconds.
    static let delay: TimeInterval = 0.4
    /// From one repeat to the next.
    static let interval: TimeInterval = 1.0 / 12

    typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    private let sleep: Sleep
    private var held: (id: String, repeating: Task<Void, Never>)?

    init(sleep: @escaping Sleep = { try await Task.sleep(for: .seconds($0)) }) {
        self.sleep = sleep
    }

    /// The key `id` went down: `first` now, `again` for every repeat.
    func press(_ id: String, first: () -> Void, again: @escaping @MainActor () -> Void) {
        releaseAll()
        first()
        held = (id, Task { [sleep] in
            var pause = Self.delay
            // A release cancels the sleep. One that has just ended all the
            // same must not type once more.
            while (try? await sleep(pause)) != nil, !Task.isCancelled {
                again()
                pause = Self.interval
            }
        })
    }

    /// The key `id` came up. Says nothing about another key that went down
    /// after it.
    func release(_ id: String) {
        if held?.id == id { releaseAll() }
    }

    func releaseAll() {
        held?.repeating.cancel()
        held = nil
    }
}
