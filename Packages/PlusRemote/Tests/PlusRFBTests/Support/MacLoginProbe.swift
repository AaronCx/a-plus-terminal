import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// The file the live login of a Mac reads its account from: two lines, the
/// account's name and then its password, in UTF-8, and nothing else. It has
/// to belong to the user who runs the test and be readable by nobody else
/// (mode 600 or 400), so that the test never carries a credential on its
/// command line or in its environment. What is in it is never printed: not
/// in an error, not in the report.
enum MacLoginFile {
    /// Names the file. The live login of a Mac is skipped without it.
    static let variable = "PLUSRFB_LIVE_MAC_LOGIN"

    struct Refusal: Error, CustomStringConvertible, Equatable {
        let description: String
    }

    static func read(path: String) throws -> RemoteCredential {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw Refusal(description: "\(variable) names a file whose attributes cannot be read (error \(errno)).")
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw Refusal(description: "\(variable) has to name a regular file, not a link or a folder.")
        }
        guard info.st_uid == getuid() else {
            throw Refusal(description: "\(variable) names a file that belongs to another user.")
        }
        let access = info.st_mode & 0o777
        guard access & 0o077 == 0 else {
            throw Refusal(description: "\(variable) names a file that others may read or write (mode "
                + "\(String(access, radix: 8))); make it 600.")
        }
        guard info.st_size <= 1_024, let data = FileManager.default.contents(atPath: path) else {
            throw Refusal(description: "\(variable) names a file that is too long or cannot be read.")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw Refusal(description: "The login file is not UTF-8.")
        }
        // A line ends at a line feed, a carriage return or both.
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if lines.last == "" { lines.removeLast() }
        guard lines.count == 2, !lines[0].isEmpty else {
            throw Refusal(description: "The login file has to hold two lines: the account's name, then its password.")
        }
        return .usernamePassword(username: lines[0], password: lines[1])
    }
}

/// The system's TCP connection with the first bytes the host sends kept, so
/// that the report can say what the host offered and announced without the
/// client having to show any of it. The client's own bytes are not kept:
/// they hold the login.
final class OpeningRecorder: RemoteByteStream {
    private struct State {
        var kept: [UInt8] = []
        var total = 0
    }

    private let inner: NetworkByteStream
    private let keep: Int
    private let state = Mutex(State())

    init?(_ server: LiveServer, keep: Int = 65_536) {
        guard let inner = NetworkByteStream(host: server.host, port: server.port) else { return nil }
        self.inner = inner
        self.keep = keep
    }

    /// The first bytes the host sent, at most `keep` of them.
    var opening: [UInt8] { state.withLock { $0.kept } }
    /// Every byte the host sent.
    var received: Int { state.withLock { $0.total } }

    func start(queue: DispatchSerialQueue, handler: @escaping @Sendable (RemoteByteStreamEvent) -> Void) {
        inner.start(queue: queue) { [self] event in
            if case .bytes(let data) = event {
                self.state.withLock { state in
                    state.total += data.count
                    let room = self.keep - state.kept.count
                    if room > 0 { state.kept += data.prefix(room) }
                }
            }
            handler(event)
        }
    }

    func receive(maximumLength: Int) { inner.receive(maximumLength: maximumLength) }
    func send(_ bytes: Data) { inner.send(bytes) }
    func cancel() { inner.cancel() }
}

/// A frame sink that says whether a whole picture came: whether every pixel
/// of the surface has been in some rectangle since the surface was made. It
/// keeps one bit a pixel.
final class CoverageSink: RemoteFrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private var width = 0
    private var height = 0
    private var bits: [UInt64] = []
    private var whole = false
    private var wholeAt: UInt64?
    private var ends = 0
    private var rectangles = 0
    private var surfaces = 0

    private func locked<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Whether a whole picture came, when, and how many end calls and
    /// rectangles with pixels there were.
    var seen: (whole: Bool, wholeAt: UInt64?, ends: Int, rectangles: Int, surfaces: Int) {
        locked { (whole, wholeAt, ends, rectangles, surfaces) }
    }

    func attach(source: AnyObject) {}
    func detach(source: AnyObject) {}

    func framebufferDidChange(_ surface: any RemoteFrameSurface, source: AnyObject) {
        locked {
            surfaces += 1
            width = surface.pixelWidth
            height = surface.pixelHeight
            bits = [UInt64](repeating: 0, count: (width * height + 63) / 64)
            whole = false
        }
    }

    func framebufferDidUpdate(_ surface: any RemoteFrameSurface, x: Int, y: Int, width w: Int, height h: Int,
                              source: AnyObject) {
        guard w > 0, h > 0 else { return }
        locked {
            rectangles += 1
            guard x >= 0, y >= 0, x + w <= width, y + h <= height else { return }
            for row in y..<(y + h) {
                var at = row * width + x
                let end = at + w
                while at < end {
                    let word = at / 64
                    let first = at % 64
                    let count = min(64 - first, end - at)
                    // Bits `first` to `first + count - 1` of the word.
                    let shift = UInt64(first)
                    var ones: UInt64 = ~0
                    if count < 64 {
                        let width = UInt64(count)
                        ones = (UInt64(1) << width) &- 1
                    }
                    bits[word] |= ones << shift
                    at += count
                }
            }
        }
    }

    func framebufferUpdateDidEnd(source: AnyObject) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        locked {
            ends += 1
            guard !whole, width > 0 else { return }
            let full = width * height
            var covered = 0
            for word in bits { covered += word.nonzeroBitCount }
            if covered == full {
                whole = true
                wholeAt = wholeAt ?? now
            }
        }
    }
}

/// What a live login of a Mac showed. Nothing in it is secret: no name, no
/// password, nothing derived from them, and not the desktop's name, which is
/// usually the computer's.
struct MacLoginReport {
    enum Fence: Equatable {
        /// The host sent a fence once SetEncodings listed it.
        case announced
        /// The host sent the end of continuous updates without a fence.
        case continuousUpdatesWithoutFence
        /// Nothing came in so many seconds.
        case notAnnounced(seconds: Double)
        /// The question was not put, and why.
        case notAsked(String)
    }

    var greeting: String?
    var securityTypes: [UInt8] = []
    var chosenType: UInt8?
    var generator: Int?
    var keySize: Int?
    var primeBeginsWithZero: Bool?
    var securityResult: UInt32?
    var serverInitWidth: Int?
    var serverInitHeight: Int?
    var pixelFormat: RFBPixelFormat?
    var nameLength: Int?
    var sizes: [String] = []
    var connected = false
    var loginSeconds: Double?
    var wholePicture = false
    var wholePictureSeconds: Double?
    var updates = 0
    var bytes = 0
    var encodings: [Int32: Int] = [:]
    var fence = Fence.notAsked("not reached")
    var end: String?
    var received = 0

    static func encodingName(_ number: Int32) -> String {
        switch number {
        case RFBNumbers.Encoding.raw: return "Raw"
        case RFBNumbers.Encoding.copyRect: return "CopyRect"
        case RFBNumbers.Encoding.hextile: return "Hextile"
        case RFBNumbers.Encoding.tight: return "Tight"
        case RFBNumbers.Encoding.zrle: return "ZRLE"
        case RFBNumbers.PseudoEncoding.cursor: return "Cursor"
        case RFBNumbers.PseudoEncoding.desktopSize: return "DesktopSize"
        case RFBNumbers.PseudoEncoding.lastRect: return "LastRect"
        default: return "number \(number)"
        }
    }

    var lines: [String] {
        func value<T>(_ optional: T?) -> String { optional.map { "\($0)" } ?? "not seen" }
        var lines: [String] = []
        lines.append("greeting: \(greeting ?? "not seen")")
        lines.append("security types offered: \(securityTypes.map(String.init).joined(separator: ", "))")
        lines.append("security type chosen: \(value(chosenType))")
        lines.append("type 30: generator \(value(generator)), key size \(value(keySize)) bytes, "
            + "prime begins with a zero byte: \(value(primeBeginsWithZero))")
        lines.append("security result: \(value(securityResult))")
        lines.append("ServerInit size: \(value(serverInitWidth)) by \(value(serverInitHeight)); "
            + "desktop name: \(value(nameLength)) bytes, not shown")
        if let format = pixelFormat {
            let order = format.bigEndian ? "big-endian" : "little-endian"
            let kind = format.trueColour ? "true colour" : "colour map"
            let maxima = "\(format.redMax) \(format.greenMax) \(format.blueMax)"
            let shifts = "\(format.redShift) \(format.greenShift) \(format.blueShift)"
            lines.append("server's pixel format: \(format.bitsPerPixel) bits a pixel, depth \(format.depth), \(order), "
                + "\(kind), maxima \(maxima), shifts \(shifts)")
        } else {
            lines.append("server's pixel format: not seen")
        }
        lines.append("sizes the owner heard: \(sizes.isEmpty ? "none" : sizes.joined(separator: ", "))")
        lines.append("connected: \(connected); from the request for the account to connected: "
            + "\(loginSeconds.map { String(format: "%.3f s", $0) } ?? "not reached")")
        lines.append("whole picture: \(wholePicture ? "yes" : "no")"
            + (wholePictureSeconds.map { String(format: ", %.3f s after connected", $0) } ?? ""))
        let used = encodings.sorted { $0.key > $1.key }.map { "\(Self.encodingName($0.key)) \($0.value)" }
        lines.append("updates: \(updates); bytes received: \(received); rectangles by encoding: "
            + (used.isEmpty ? "none" : used.joined(separator: ", ")))
        switch fence {
        case .announced: lines.append("Fence: announced (a fence came once SetEncodings listed it)")
        case .continuousUpdatesWithoutFence: lines.append("Fence: not announced; EndOfContinuousUpdates came alone")
        case .notAnnounced(let seconds): lines.append(String(format: "Fence: not announced in %.1f s", seconds))
        case .notAsked(let why): lines.append("Fence: not asked (\(why))")
        }
        lines.append("end: \(end ?? "closed by the test")")
        return lines
    }

    /// Fills what the host's first bytes say: greeting, list, the login's
    /// header, the result, ServerInit. The client's order is 1, 30, 2.
    mutating func read(opening bytes: [UInt8]) {
        var at = 0
        func take(_ count: Int) -> [UInt8]? {
            guard count >= 0, bytes.count - at >= count else { return nil }
            at += count
            return Array(bytes[(at - count)..<at])
        }
        func number(_ size: Int) -> Int? { take(size)?.reduce(0) { $0 * 256 + Int($1) } }
        guard let version = take(12) else { return }
        greeting = String(decoding: version.dropLast(), as: UTF8.self)
        guard let (major, minor) = HandshakeMachine.parseVersion(version), major == 3, minor >= 7,
              let count = number(1), count > 0, let types = take(count) else { return }
        securityTypes = types
        guard let choice = RFBOptions.standard.securityOrder.first(where: { types.contains($0) }) else { return }
        chosenType = choice
        switch choice {
        case RFBNumbers.SecurityType.diffieHellman:
            guard let g = number(2), let size = number(2) else { return }
            generator = g
            keySize = size
            guard let prime = take(size), take(size) != nil else { return }
            primeBeginsWithZero = prime.first == 0
        case RFBNumbers.SecurityType.vncAuthentication:
            guard take(16) != nil else { return }
        default:
            break
        }
        guard let result = number(4) else { return }
        securityResult = UInt32(result)
        guard result == 0, let width = number(2), let height = number(2), let format = take(16),
              let length = number(4) else { return }
        serverInitWidth = width
        serverInitHeight = height
        var cursor = ByteCursor(Data(format))
        pixelFormat = try? RFBPixelFormat(reading: &cursor)
        nameLength = length
    }
}

/// The live login of a Mac: the real `PlusRFBBackend` over the system's TCP
/// to a loopback address (a forward to the Mac), the standard options, the
/// account read from the login file. It waits for a whole picture, then
/// asks whether the host announces Fence, and closes. It sends no key, no
/// pointer event and no clipboard text: nothing but the handshake, the
/// pixel format, SetEncodings, update requests, and one more SetEncodings
/// that lists Fence and ContinuousUpdates.
///
/// PlusRFB does not take fences yet, so a host that announces one ends the
/// connection with "unknown message type 248" at that point; that end is
/// the answer, and it comes after the picture.
@MainActor
enum MacLoginProbe {
    static func run(_ server: LiveServer, credential: RemoteCredential, connectSeconds: Double = 30,
                    pictureSeconds: Double = 20, fenceSeconds: Double = 3) -> MacLoginReport {
        var report = MacLoginReport()
        guard let recorder = OpeningRecorder(server) else {
            report.end = "no stream for \(server.host), port \(server.port)"
            return report
        }
        let sink = CoverageSink()
        let stats = LiveStats()
        let delegate = RecordingDelegate(answer: .give(credential))
        let configuration = PlusRFBConfiguration(host: server.host, port: server.port, quality: .balanced)
        let backend = PlusRFBBackend(configuration: configuration, options: .standard, makeStream: { recorder })
        backend.delegate = delegate
        backend.frameSink = sink
        backend.statsSink = stats

        var askedAt: UInt64?
        var connectedAt: UInt64?
        delegate.react = { event, _ in
            let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            switch event {
            case .request: askedAt = askedAt ?? now
            case .state(.connected): connectedAt = connectedAt ?? now
            default: break
            }
        }
        func wait(_ seconds: Double, until condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(seconds)
            while !condition(), Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
        }

        backend.connect()
        wait(connectSeconds) { delegate.hasEnded || delegate.states.contains(.connected) }
        report.connected = delegate.states.contains(.connected)
        if report.connected {
            wait(pictureSeconds) { delegate.hasEnded || sink.seen.whole }
            if delegate.hasEnded {
                report.fence = .notAsked("the connection had ended")
            } else if let link = backend.link,
                      let list = ClientMessage.setEncodings(PlusRFBConfiguration.Quality.balanced.preset.encodings
                        + [RFBNumbers.PseudoEncoding.fence, RFBNumbers.PseudoEncoding.continuousUpdates]) {
                // Through the client's own writer, between two of its
                // messages.
                link.post { $0.send(list) }
                let start = Date()
                wait(fenceSeconds) { delegate.hasEnded }
                switch delegate.end {
                case .some(.some(let error)) where error.message.contains("unknown message type 248"):
                    report.fence = .announced
                case .some(.some(let error)) where error.message.contains("unknown message type 150"):
                    report.fence = .continuousUpdatesWithoutFence
                case .some:
                    report.fence = .notAsked("the connection ended for another reason")
                case .none:
                    report.fence = .notAnnounced(seconds: Date().timeIntervalSince(start))
                }
            }
        } else {
            report.fence = .notAsked("not connected")
        }
        let failure: String?
        switch delegate.end {
        case .some(.some(let error)): failure = "\(error.category): \(error.message)"
        case .some(.none): failure = "closed without an error"
        case .none: failure = nil
        }
        backend.disconnect()
        wait(10) { delegate.hasEnded }
        report.end = failure

        if let askedAt, let connectedAt, connectedAt > askedAt {
            report.loginSeconds = Double(connectedAt - askedAt) / 1e9
        }
        let seen = sink.seen
        report.wholePicture = seen.whole
        if let at = seen.wholeAt, let connectedAt, at > connectedAt {
            report.wholePictureSeconds = Double(at - connectedAt) / 1e9
        }
        report.sizes = delegate.events.compactMap { event in
            if case .size(let width, let height) = event { return "\(width) by \(height)" }
            return nil
        }
        let sums = stats.sums
        report.updates = sums.updates
        report.bytes = sums.bytes
        report.encodings = sums.encodings
        report.received = recorder.received
        report.read(opening: recorder.opening)
        return report
    }
}
