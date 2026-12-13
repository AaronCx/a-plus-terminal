import Foundation
import RemoteCore

/// Measures what one FramebufferUpdate message cost, for the owner's
/// statistics sink.
///
/// It runs on the decoder's queue and exists only when the owner supplied a
/// sink: without one, decoding reads no clock.
///
/// From an update's header to its end, every moment goes into one of three
/// sums:
///
/// - busy: the decoder worked on the update's items;
/// - waiting: the decoder had nothing to do, because the update's next item
///   had not arrived. The head of the line starved for bytes;
/// - in callbacks: the decoder was inside the owner's frame sink.
///
/// `duration` is the three together, so that a reader who takes the waiting
/// and the callbacks off it is left with the decoding the update cost. The
/// sink's end call comes after the measurement and is in none of them.
/// Nothing is counted between two updates.
struct UpdateMeter {
    private enum Stretch {
        /// No update is open.
        case none
        /// The decoder is working since `mark`.
        case busy
        /// The decoder has run out of items since `mark`.
        case waiting
    }

    private let clock: @Sendable () -> UInt64
    private var stretch = Stretch.none
    /// When the stretch in hand began, in nanoseconds.
    private var mark: UInt64 = 0
    private var busy: UInt64 = 0
    private var waited: UInt64 = 0
    private var inCallbacks: UInt64 = 0
    private var encodings: [Int32] = []

    init(clock: @escaping @Sendable () -> UInt64) {
        self.clock = clock
    }

    /// An update's header is the decoder's next item.
    mutating func begin() {
        busy = 0
        waited = 0
        inCallbacks = 0
        encodings.removeAll(keepingCapacity: true)
        stretch = .busy
        mark = clock()
    }

    /// The decoder has taken every item there was.
    mutating func ranDry() {
        guard stretch == .busy else { return }
        busy &+= lap()
        stretch = .waiting
    }

    /// Items have arrived and the decoder goes on.
    mutating func goesOn() {
        guard stretch == .waiting else { return }
        waited &+= lap()
        stretch = .busy
    }

    /// A pixel rectangle of this encoding was decoded. Rectangles that
    /// carry no pixels are not counted.
    mutating func rectangle(encoding: Int32) {
        encodings.append(encoding)
    }

    /// Calls into the owner's frame sink, and counts the time apart from
    /// decoding when an update is open.
    mutating func callback(_ body: () -> Void) {
        guard stretch == .busy else { return body() }
        busy &+= lap()
        body()
        inCallbacks &+= lap()
    }

    /// The update is complete. `byteCount`: the whole message, its type
    /// byte included. Nil when no update was open.
    mutating func finish(byteCount: Int, framebufferSize: RemotePixelSize?) -> RemoteUpdateStats? {
        guard stretch == .busy else { return nil }
        busy &+= lap()
        stretch = .none
        return RemoteUpdateStats(
            rectangleEncodings: encodings,
            duration: Self.seconds(busy &+ waited &+ inCallbacks),
            readWait: Self.seconds(waited),
            callbackTime: Self.seconds(inCallbacks),
            byteCount: byteCount,
            framebufferSize: framebufferSize)
    }

    /// The time since `mark`, which moves to now. Zero for a clock that
    /// went backwards: the client's own never does.
    private mutating func lap() -> UInt64 {
        let now = clock()
        defer { mark = now }
        return now > mark ? now - mark : 0
    }

    private static func seconds(_ nanoseconds: UInt64) -> TimeInterval {
        TimeInterval(nanoseconds) / 1_000_000_000
    }
}
