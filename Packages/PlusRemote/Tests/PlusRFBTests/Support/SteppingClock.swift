import Synchronization
@testable import PlusRFB

/// A clock that is a second later at every look, for `RFBOptions.clock`:
/// the ceiling of 120 requests a second (docs/protocol/rfb.md 19, row 32)
/// then plays no part, and which requests leave does not depend on how fast
/// the test runs.
final class SteppingClock: Sendable {
    private let time = Atomic<UInt64>(1)

    init() {}

    func next() -> UInt64 { time.add(1_000_000_000, ordering: .relaxed).newValue }

    /// Options with this clock.
    static func options(_ options: RFBOptions = .standard) -> RFBOptions {
        let clock = SteppingClock()
        var options = options
        options.clock = { clock.next() }
        return options
    }
}
