import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// A VNC server for the live tests: an address of this machine's loopback
/// and a port, named by an environment variable. Nothing else is taken, so
/// that no live test can reach another machine.
struct LiveServer: Equatable, Sendable {
    let host: String
    let port: Int

    /// Names the test container (docs/protocol/rfb.md, "How to read these
    /// notes"). Without it every live test is skipped.
    static let variable = "PLUSRFB_LIVE_SERVER"
    /// Names a second instance of it whose link is slowed down on purpose,
    /// for the figures that only a slow link shows. Optional.
    static let linkVariable = "PLUSRFB_LIVE_SERVER_LINK"

    struct Refusal: Error, CustomStringConvertible {
        let description: String
    }

    /// The server a variable names, nil when it is not set, and a refusal
    /// when it names anything but a loopback address with a port.
    static func named(_ variable: String,
                      in environment: [String: String] = ProcessInfo.processInfo.environment) throws -> LiveServer? {
        guard let text = environment[variable], !text.isEmpty else { return nil }
        guard let server = parse(text) else {
            throw Refusal(description: "\(variable) has to be a loopback address and a port, such as "
                + "127.0.0.1:5975 or [::1]:5975. Nothing was connected to: \(text)")
        }
        return server
    }

    /// `127.x.y.z:port` or `[::1]:port`. A host name is refused, also one
    /// that would resolve to loopback: what it resolves to is not ours to
    /// know.
    static func parse(_ text: String) -> LiveServer? {
        let host: Substring
        let port: Substring
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            let after = text[text.index(after: close)...]
            guard after.hasPrefix(":") else { return nil }
            host = text[text.index(after: text.startIndex)..<close]
            port = after.dropFirst()
        } else {
            // An IPv6 address needs its brackets, or its last group could
            // not be told from the port.
            guard let colon = text.firstIndex(of: ":"), colon == text.lastIndex(of: ":") else { return nil }
            host = text[..<colon]
            port = text[text.index(after: colon)...]
        }
        guard port.allSatisfy(\.isASCII), port.allSatisfy(\.isNumber), let number = Int(port),
              (1...65_535).contains(number), isLoopback(String(host)) else { return nil }
        return LiveServer(host: String(host), port: number)
    }

    /// An IPv4 address in 127.0.0.0/8, or the IPv6 address ::1.
    static func isLoopback(_ host: String) -> Bool {
        var four = in_addr()
        if inet_pton(AF_INET, host, &four) == 1 {
            return UInt32(bigEndian: four.s_addr) >> 24 == 127
        }
        var six = in6_addr()
        if inet_pton(AF_INET6, host, &six) == 1 {
            return withUnsafeBytes(of: &six) { Array($0) == [UInt8](repeating: 0, count: 15) + [1] }
        }
        return false
    }

    /// This server's address with another port.
    func port(_ other: Int) -> LiveServer {
        LiveServer(host: host, port: other)
    }
}

/// The frame marker the test container draws into every frame of its
/// picture, at the top left. Our own container, so this is how it is made
/// and not something a VNC server does:
///
/// - a stripe 8 pixels wide down the whole left edge, in the colour of the
///   lowest octal digit of the frame's number;
/// - four squares of 24 pixels, at x 14, 44, 74 and 104 and y 6 to 29, with
///   the four octal digits of the number, the most significant first;
/// - a digit is a colour whose red, green and blue are each fully on or
///   off: red 4, green 2, blue 1. A channel is read as on from half up.
///
/// Every size doubles on a screen of 2,160 rows or more. Numbers run from 0
/// to 1,199 and start again. The container draws the whole marker in one
/// request of its windowing system, so a server cannot send half of it: a
/// stripe of two colours, or a stripe that disagrees with the last square,
/// is a frame the client showed before all of an update had arrived.
enum FrameMarker {
    struct Reading: Equatable {
        /// The frame's number.
        var index: Int
        /// The stripe has more than one colour, or not the last square's.
        var torn: Bool
    }

    static let highestIndex = 1_199

    /// Reads the marker from 32-bit surface words (blue lowest, red third).
    /// Nil for a screen too small to hold it.
    static func read(_ base: UnsafeRawPointer, width: Int, height: Int) -> Reading? {
        let scale = height >= 2_160 ? 2 : 1
        guard width >= 128 * scale, height >= 30 * scale else { return nil }
        let words = base.assumingMemoryBound(to: UInt32.self)
        func digit(x: Int, y: Int) -> Int {
            let word = words[y * width + x]
            let red = (word >> 16) & 0xff
            let green = (word >> 8) & 0xff
            let blue = word & 0xff
            return (red >= 128 ? 4 : 0) | (green >= 128 ? 2 : 0) | (blue >= 128 ? 1 : 0)
        }
        var index = 0
        var last = 0
        for left in [14, 44, 74, 104] {
            last = digit(x: (left + 12) * scale, y: 18 * scale)
            index = index * 8 + last
        }
        var torn = false
        let step = max(1, height / 40)
        for y in stride(from: 0, to: height, by: step) where digit(x: 4 * scale, y: y) != last {
            torn = true
        }
        if digit(x: 4 * scale, y: height - 1) != last { torn = true }
        return Reading(index: index, torn: torn)
    }
}

/// A frame sink for the live tests. At every end call it can read the frame
/// marker, take a picture of one region once all of it has arrived, and
/// sleep, to play a screen that is slow.
///
/// `@unchecked Sendable`: it keeps the surface, which is not `Sendable`,
/// and guards everything with a lock. A test double may.
final class LiveSink: RemoteFrameSink, @unchecked Sendable {
    struct Figures: Equatable {
        var ends = 0
        /// Rectangles with pixels.
        var rectangles = 0
        var surfaces = 0
        var size = RemotePixelSize(width: 0, height: 0)
        /// End calls at which the marker held another number than at the
        /// one before.
        var frames = 0
        var torn = 0
        /// Markers with a number the container never draws.
        var unreadable = 0
        /// Pixels read whose fourth byte was not 255.
        var seeThrough = 0
        var firstEnd: UInt64?
        var lastEnd: UInt64?
        /// When the first surface came, which is when the client sent its
        /// request for everything, give or take the decoder's hand-over.
        var firstSurface: UInt64?
        /// The first end call by which every pixel of the screen had come,
        /// when the sink times the whole picture.
        var wholeAt: UInt64?
        /// The first update held no pixel: the pointer's shape alone, or
        /// nothing (docs/protocol/rfb.md 5.3).
        var firstUpdateHadNoPixel = false

        /// Seconds from the first end call to the last.
        var span: Double {
            guard let firstEnd, let lastEnd, lastEnd > firstEnd else { return 0 }
            return Double(lastEnd - firstEnd) / 1e9
        }
    }

    private let lock = NSLock()
    private var figures = Figures()
    private weak var surface: (any RemoteFrameSurface)?
    private weak var source: AnyObject?
    private var lastIndex: Int?
    private let readsMarker: Bool
    private let sleepsInEnd: useconds_t
    private let region: PixelRect?
    private var covered: [Bool]
    private var picture: [UInt32]?
    private let timesWholePicture: Bool
    /// For each pixel of the screen, whether a rectangle has covered it, and
    /// how many are left.
    private var screenCovered: [Bool] = []
    private var screenLeft = 0

    /// - Parameters:
    ///   - readsMarker: read the frame marker at every end call.
    ///   - endMilliseconds: sleep this long in every end call.
    ///   - region: take a picture of this region at the first end call by
    ///     which every one of its pixels has arrived.
    ///   - timesWholePicture: note the first end call by which every pixel
    ///     of the screen has arrived.
    init(readsMarker: Bool = true, endMilliseconds: Int = 0, region: PixelRect? = nil, timesWholePicture: Bool = false) {
        self.readsMarker = readsMarker
        sleepsInEnd = useconds_t(max(0, endMilliseconds) * 1_000)
        self.region = region
        covered = [Bool](repeating: false, count: (region?.width ?? 0) * (region?.height ?? 0))
        self.timesWholePicture = timesWholePicture
    }

    private func locked<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var seen: Figures { locked { figures } }
    /// The region, as surface words, once all of it has arrived.
    var regionPicture: [UInt32]? { locked { picture } }

    // MARK: RemoteFrameSink

    func attach(source: AnyObject) {
        locked { self.source = source }
    }

    func framebufferDidChange(_ surface: any RemoteFrameSurface, source: AnyObject) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        locked {
            self.surface = surface
            figures.surfaces += 1
            figures.size = RemotePixelSize(width: surface.pixelWidth, height: surface.pixelHeight)
            if figures.firstSurface == nil { figures.firstSurface = now }
            if timesWholePicture, figures.wholeAt == nil {
                screenLeft = surface.pixelWidth * surface.pixelHeight
                screenCovered = [Bool](repeating: false, count: screenLeft)
            }
        }
    }

    func framebufferDidUpdate(_ surface: any RemoteFrameSurface, x: Int, y: Int, width: Int, height: Int,
                              source: AnyObject) {
        guard width > 0, height > 0 else { return }
        locked {
            figures.rectangles += 1
            if timesWholePicture, figures.wholeAt == nil, screenCovered.count == surface.pixelWidth * surface.pixelHeight {
                let screenWidth = surface.pixelWidth
                for row in y..<min(y + height, surface.pixelHeight) {
                    for column in x..<min(x + width, screenWidth) where !screenCovered[row * screenWidth + column] {
                        screenCovered[row * screenWidth + column] = true
                        screenLeft -= 1
                    }
                }
            }
            guard let region, picture == nil else { return }
            let left = max(x, region.x)
            let right = min(x + width, region.x + region.width)
            let top = max(y, region.y)
            let bottom = min(y + height, region.y + region.height)
            guard left < right, top < bottom else { return }
            for row in top..<bottom {
                for column in left..<right { covered[(row - region.y) * region.width + column - region.x] = true }
            }
        }
    }

    func framebufferUpdateDidEnd(source: AnyObject) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        locked {
            figures.ends += 1
            if figures.firstEnd == nil { figures.firstEnd = now }
            figures.lastEnd = now
            if figures.ends == 1 { figures.firstUpdateHadNoPixel = figures.rectangles == 0 }
            if timesWholePicture, figures.wholeAt == nil, !screenCovered.isEmpty, screenLeft == 0 {
                figures.wholeAt = now
                screenCovered = []
            }
            guard let surface else { return }
            let width = surface.pixelWidth
            let height = surface.pixelHeight
            surface.withReadAccess { base in
                if readsMarker, let reading = FrameMarker.read(base, width: width, height: height) {
                    if reading.torn { figures.torn += 1 }
                    if reading.index > FrameMarker.highestIndex { figures.unreadable += 1 }
                    if reading.index != lastIndex { figures.frames += 1 }
                    lastIndex = reading.index
                    // The marker's corner and the stripe's foot, for the
                    // fourth byte.
                    let words = base.assumingMemoryBound(to: UInt32.self)
                    for at in [0, width * (height - 1)] where words[at] >> 24 != 0xff { figures.seeThrough += 1 }
                }
                if let region, picture == nil, !covered.contains(false),
                   region.isInside(width: width, height: height) {
                    let words = base.assumingMemoryBound(to: UInt32.self)
                    var taken: [UInt32] = []
                    taken.reserveCapacity(region.width * region.height)
                    for row in region.y..<(region.y + region.height) {
                        let start = row * width + region.x
                        taken.append(contentsOf: UnsafeBufferPointer(start: words + start, count: region.width))
                    }
                    figures.seeThrough += taken.filter { $0 >> 24 != 0xff }.count
                    picture = taken
                }
            }
        }
        if sleepsInEnd > 0 { usleep(sleepsInEnd) }
    }

    func detach(source: AnyObject) {
        locked { self.source = nil }
    }
}

/// What a connection's updates cost, summed.
final class LiveStats: RemoteStatsSink {
    struct Sums: Equatable, Sendable {
        var updates = 0
        var bytes = 0
        var duration = 0.0
        var readWait = 0.0
        var callbacks = 0.0
        var encodings: [Int32: Int] = [:]

        /// Decoding work per update in milliseconds: the update's time less
        /// its waits for bytes and its time in the owner's callbacks.
        var decodeMilliseconds: Double {
            updates == 0 ? 0 : (duration - readWait - callbacks) / Double(updates) * 1_000
        }

        var readWaitMilliseconds: Double {
            updates == 0 ? 0 : readWait / Double(updates) * 1_000
        }

        /// "16: 412, 5: 3" for the encodings of the rectangles with pixels.
        var encodingList: String {
            encodings.sorted { $0.key > $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        }
    }

    private let state = Mutex(Sums())

    var sums: Sums { state.withLock { $0 } }

    func backendDidFinishUpdate(_ stats: RemoteUpdateStats) {
        state.withLock { sums in
            sums.updates += 1
            sums.bytes += stats.byteCount
            sums.duration += stats.duration
            sums.readWait += stats.readWait
            sums.callbacks += stats.callbackTime
            for encoding in stats.rectangleEncodings { sums.encodings[encoding, default: 0] += 1 }
        }
    }
}

/// The system's TCP connection with the host's bytes held back after its
/// greeting, for as long as the test likes: a connection stopped in the
/// middle of the handshake on purpose.
final class HeldStream: RemoteByteStream {
    private struct State {
        var greeted = false
        var held = 0
    }

    private let inner: NetworkByteStream
    private let state = Mutex(State())

    init?(_ server: LiveServer) {
        guard let inner = NetworkByteStream(host: server.host, port: server.port) else { return nil }
        self.inner = inner
    }

    /// Pieces of the host's that arrived after its greeting and were not
    /// passed on.
    var heldPieces: Int { state.withLock { $0.held } }

    func start(queue: DispatchSerialQueue, handler: @escaping @Sendable (RemoteByteStreamEvent) -> Void) {
        inner.start(queue: queue) { [self] event in
            let passes = self.state.withLock { state -> Bool in
                guard case .bytes = event else { return true }
                if state.greeted {
                    state.held += 1
                    return false
                }
                state.greeted = true
                return true
            }
            if passes { handler(event) }
        }
    }

    func receive(maximumLength: Int) {
        inner.receive(maximumLength: maximumLength)
    }

    func send(_ bytes: Data) {
        inner.send(bytes)
    }

    func cancel() {
        inner.cancel()
    }
}

/// One live connection: the real `PlusRFBBackend` over the system's TCP, a
/// sink, an owner that records what it hears, and the figures.
///
/// Events arrive on the main thread, while one of the waiting calls here
/// turns the main run loop.
@MainActor
final class LiveConnection {
    let backend: PlusRFBBackend
    let delegate = RecordingDelegate()
    let stats = LiveStats()

    init(_ server: LiveServer, quality: PlusRFBConfiguration.Quality = .balanced, options: RFBOptions = .standard,
         sink: any RemoteFrameSink, stream: (any RemoteByteStream)? = nil) {
        let configuration = PlusRFBConfiguration(host: server.host, port: server.port, quality: quality)
        if let stream {
            backend = PlusRFBBackend(configuration: configuration, options: options, makeStream: { stream })
        } else {
            // As the public initialiser makes its stream, with these options.
            backend = PlusRFBBackend(configuration: configuration, options: options) { () throws(RFBFailure) in
                guard let made = NetworkByteStream(host: server.host, port: server.port, limits: options.limits) else {
                    throw .badPort(server.port)
                }
                return made
            }
        }
        backend.delegate = delegate
        backend.frameSink = sink
        backend.statsSink = stats
    }

    func connect() {
        backend.connect()
    }

    /// Turns the main run loop until `condition` holds. False when it did
    /// not in time.
    @discardableResult
    func wait(seconds: Double, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return condition() }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        return true
    }

    /// Turns the main run loop for this long, or until the connection ends.
    func run(seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !delegate.hasEnded {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    var isConnected: Bool { delegate.states.contains(.connected) && !delegate.hasEnded }

    /// Disconnects and waits for the final state. False when it did not come
    /// in time.
    @discardableResult
    func close(seconds: Double = 10) -> Bool {
        backend.disconnect()
        return wait(seconds: seconds) { delegate.hasEnded }
    }
}

extension RFBOptions {
    /// The standard options with these changes.
    static func live(format: RFBPixelFormatChoice? = nil, encodings: [Int32]? = nil, region: PixelRect? = nil,
                     highestVersion: Int? = nil, requestsOutstanding: Int? = nil) -> RFBOptions {
        var options = RFBOptions.standard
        options.pixelFormat = format
        options.encodings = encodings
        options.requestRegion = region
        if let highestVersion { options.highestVersion = highestVersion }
        if let requestsOutstanding { options.limits.requestsOutstanding = requestsOutstanding }
        return options
    }
}
