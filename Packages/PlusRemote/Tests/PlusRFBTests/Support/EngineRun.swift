import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The whole client against a script: the real `PlusRFBBackend` with both of
/// its lanes, a `ScriptedStream` in place of the socket, and the recording
/// doubles in place of an app.
///
/// The test runs on the main thread, which is also where the client's events
/// arrive: they are delivered while one of the waiting calls here turns the
/// main run loop, and at no other time. So a test that does not wait plays a
/// main actor that is busy.
@MainActor
final class EngineRun {
    let stream: ScriptedStream
    let sink: RecordingSink
    let delegate: RecordingDelegate
    let stats: RecordingStats?
    /// The test lets go of it to see what becomes of a connection nobody
    /// holds any more.
    var backend: PlusRFBBackend?

    static let host = "example.invalid"
    static let port = 5999

    init(_ steps: [ScriptedStream.Step], chunking: StreamChunking = .whole, opening: RemoteByteStreamEvent = .ready,
         acknowledgesSends: Bool = true, quality: PlusRFBConfiguration.Quality = .sharp,
         options: RFBOptions = .standard, answer: RecordingDelegate.Answer = .give(nil),
         sink: RecordingSink = RecordingSink(), measures: Bool = false) {
        let stream = ScriptedStream(steps, chunking: chunking, opening: opening, acknowledgesSends: acknowledgesSends)
        self.stream = stream
        self.sink = sink
        delegate = RecordingDelegate(answer: answer)
        stats = measures ? RecordingStats(beside: sink) : nil
        let backend = PlusRFBBackend(configuration: PlusRFBConfiguration(host: Self.host, port: Self.port, quality: quality),
                                     options: options, makeStream: { stream })
        backend.delegate = delegate
        backend.frameSink = sink
        backend.statsSink = stats
        self.backend = backend
    }

    /// Begins and returns the run, for a test that starts with one line.
    @discardableResult
    func connected() -> EngineRun {
        backend?.connect()
        return self
    }

    // MARK: Waiting

    /// Turns the main run loop until `condition` holds. False when it did
    /// not in time.
    @discardableResult
    func wait(seconds: Double = 20, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return condition() }
            // An event wakes the loop at once. What the other two lanes do
            // does not, so it looks again soon.
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.000_5))
        }
        return true
    }

    /// Waits until `condition` holds without turning the main run loop, so
    /// that no event is delivered meanwhile. False when it did not in time.
    @discardableResult
    func spin(seconds: Double = 20, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return condition() }
            usleep(50)
        }
        return true
    }

    /// Waits for the final state.
    @discardableResult
    func waitForEnd(seconds: Double = 20) -> Bool {
        wait(seconds: seconds) { delegate.hasEnded }
    }

    /// Delivers what waits on the main queue, for a moment.
    func turn(seconds: Double = 0.03) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(mode: .default, before: deadline) }
    }

    /// Returns when the reading lane has done everything it was handed.
    /// Delivers no event.
    func settleLink() {
        backend?.link?.queue.sync {}
    }

    /// Returns when both lanes have nothing left to do. Not to be called
    /// while the sink is held: the decoding lane is inside it. Delivers no
    /// event.
    func settle() {
        guard let link = backend?.link else { return }
        Self.settle(link)
    }

    /// Settles both lanes until `condition` holds, without delivering an
    /// event: the main actor stays busy meanwhile. False when it did not in
    /// time.
    func settle(seconds: Double = 60, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return condition() }
            settle()
        }
        return true
    }

    static func settle(_ link: RFBLink) {
        // Each lane can hand the other something new; a hand-over is done
        // after one round, and what it causes after the next.
        for _ in 0..<4 {
            link.queue.sync {}
            let decoder = link.queue.sync { link.assumeIsolated { $0.decoder } }
            decoder?.queue.sync {}
        }
    }

    // MARK: Looking inside

    /// Reads something of the link on its own queue.
    func ofLink<R: Sendable>(_ read: @Sendable (isolated RFBLink) -> R) -> R? {
        guard let link = backend?.link else { return nil }
        return link.queue.sync { link.assumeIsolated { read($0) } }
    }

    var decoder: RFBDecoder? { ofLink { $0.decoder } ?? nil }

    /// The four ways each stream is cut (docs/protocol/rfb.md 2.4): at
    /// once, a byte at a time, in seeded pieces, and in pieces the size of
    /// what a network carries. The pieces a capture recorded take the last
    /// one's place in the tests that replay one.
    static let fourWays: [StreamChunking] = [
        .whole, .byteByByte, .seeded(0x5eed), .pieces([7, 1_448, 1_448, 93] + Array(repeating: 1_448, count: 4_000)),
    ]
}

/// A weak reference that can be passed around, for a test that asks whether
/// an object is still alive.
struct WeakReference<Object: AnyObject> {
    private(set) weak var object: Object?

    init(_ object: Object?) {
        self.object = object
    }
}

/// The server's side of a session with nothing to log in with
/// (docs/protocol/rfb.md 3.13).
enum ServerBytes {
    static let version38 = hex("52 46 42 20 30 30 33 2e 30 30 38 0a")
    /// A Mac's greeting (rfb.md 15.1).
    static let version889 = hex("52 46 42 20 30 30 33 2e 38 38 39 0a")
    static let challenge = hex("00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff")
    static let accepted = hex("00 00 00 00")

    static func serverInit(width: Int, height: Int, name: String = "test desktop") -> [UInt8] {
        u16(width) + u16(height) + RFBPixelFormat.bits32.wireBytes + u32(UInt32(name.utf8.count)) + Array(name.utf8)
    }

    /// Everything up to the end of ServerInit, with None offered alone.
    static func handshake(width: Int, height: Int, greeting: [UInt8] = version38) -> [UInt8] {
        greeting + [1, 1] + accepted + serverInit(width: width, height: height)
    }

    /// The same with the VNC password offered alone.
    static func passwordHandshake(width: Int, height: Int) -> [UInt8] {
        version38 + [1, 2] + challenge + accepted + serverInit(width: width, height: height)
    }

    /// What the client writes up to ClientInit in the first of the two.
    static let clientHandshake: [UInt8] = version38 + [1] + [1]

    /// One Raw rectangle of one colour, at 32 bits a pixel.
    static func painted(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ colour: UInt32) -> [UInt8] {
        let pixel = [UInt8(truncatingIfNeeded: colour), UInt8(truncatingIfNeeded: colour >> 8),
                     UInt8(truncatingIfNeeded: colour >> 16), 0]
        return rectHeader(x, y, width, height, RFBNumbers.Encoding.raw)
            + (0..<(width * height)).flatMap { _ in pixel }
    }

    /// The colour update `number` paints with, as the surface holds it: no
    /// two updates of a test share one.
    static func colour(ofUpdate number: Int) -> UInt32 {
        0xff00_0000 | 0x40_0000 | UInt32(truncatingIfNeeded: number & 0xffff)
    }

    /// Update `number` of a screen of this size: four rectangles that
    /// together cover all of it, each in the update's own colour.
    static func wholeUpdate(_ number: Int, width: Int, height: Int) -> [UInt8] {
        let colour = colour(ofUpdate: number)
        let left = width / 2
        let top = height / 2
        return update([
            painted(0, 0, left, top, colour), painted(left, 0, width - left, top, colour),
            painted(0, top, left, height - top, colour), painted(left, top, width - left, height - top, colour),
        ])
    }

    /// A Cursor rectangle of one colour, opaque everywhere, at 32 bits a
    /// pixel.
    static func cursor(hotspotX: Int, hotspotY: Int, width: Int, height: Int, _ colour: UInt32) -> [UInt8] {
        var bytes = painted(hotspotX, hotspotY, width, height, colour)
        bytes.replaceSubrange(8..<12, with: u32(UInt32(bitPattern: RFBNumbers.PseudoEncoding.cursor)))
        return bytes + [UInt8](repeating: 0xff, count: (width + 7) / 8 * height)
    }

    static func desktopSize(width: Int, height: Int) -> [UInt8] {
        rectHeader(0, 0, width, height, RFBNumbers.PseudoEncoding.desktopSize)
    }

    static func cutText(_ text: [UInt8]) -> [UInt8] {
        [3, 0, 0, 0] + u32(UInt32(text.count)) + text
    }
}
