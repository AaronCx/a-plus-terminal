// Beta-only (`MESHYY`), like the scroll trace: a measuring tool for the Monitor,
// not a feature, and App Review tests the exact uploaded binary (no dormant
// features), so App Store candidates compile it out.
#if MESHYY
import Foundation
import RemoteCore

/// Frame statistics for one VNC monitor session (Settings → Diagnostics →
/// Monitor telemetry overlay).
///
/// Fed from two threads: the backend's receive task reports each decoded
/// FramebufferUpdate message, and the main thread reports each frame put on
/// screen. Read on the main actor about twice a second by the overlay. One
/// lock guards everything; the arithmetic lives in `Core`, which takes its
/// timestamps as arguments so tests never sleep.
///
/// PlusRFB reports the total duration, the time spent reading and the
/// time spent calling the frame sink for each update. Subtracting the
/// latter two from the total gives the decode time.
///
/// Local only: nothing is written to disk and nothing leaves the phone.
final class VNCFrameTelemetry: @unchecked Sendable {
    /// What became of the pictures of a video stream.
    struct VideoCounts: Equatable {
        /// Pictures that came from the decoder.
        var decoded = 0
        /// Pictures that were on the glass.
        var shown = 0
        /// Pictures that were let go without ever being there.
        var dropped = 0
        /// Refreshes that showed a picture once more because the next one
        /// was late. A host with nothing to send for a while does not count.
        var doubled = 0

        static func += (sum: inout VideoCounts, more: VideoCounts) {
            sum.decoded += more.decoded
            sum.shown += more.shown
            sum.dropped += more.dropped
            sum.doubled += more.doubled
        }
    }

    /// What the backend measured of the network that video comes over
    /// (`RemoteStatsSink.backendDidMeasureVideo`).
    struct VideoNetwork: Equatable {
        /// Its last figures. The counts are since the connection's video began.
        var stats: RemoteVideoStats
        /// Key pictures asked for since the figures before, a second earlier.
        var keyPicturesAskedLately = 0
        /// Pictures that the Mac left a part out of, since then.
        var picturesCutLately = 0
        /// Pictures shown with old rows because something was lost, since then.
        var picturesPatchedLately = 0
        /// The longest silence of all figures.
        var longestSilenceMs = 0.0

        var keyPicturesAsked: Int { stats.keyPicturesRequested.values.reduce(0, +) }
    }

    /// Rates over the last `Core.window` seconds.
    struct Snapshot: Equatable {
        /// FramebufferUpdate messages per second.
        var updatesPerSecond = 0.0
        /// Frame rectangles per second (one message carries one or more).
        var rectanglesPerSecond = 0.0
        /// Decode time per message: its total time less the socket wait and
        /// the app's callbacks (never below zero). Wall clock, not CPU time.
        var decodeMeanMs = 0.0
        var decodeMaxMs = 0.0
        /// Time per message spent waiting on the socket for its bytes: inside
        /// the backend's reads, so the wait for data to arrive plus the cost of
        /// the read calls themselves.
        var readWaitMeanMs = 0.0
        /// Time per message spent in the app's frame callbacks
        /// (the frame render), which run on the receive task.
        var callbackMeanMs = 0.0
        /// Total time per message: decode + read wait + callbacks.
        var updateMeanMs = 0.0
        /// Frames put on screen per second.
        var presentedPerSecond = 0.0
        /// Distinct frames of the test server's animation put on screen per
        /// second, read from its frame marker (`VNCFrameMarker`). Zero unless
        /// a perf run switched the probe on (`readsFrameMarker`).
        var serverFramesPerSecond = 0.0
        var bytesPerSecond = 0.0
        /// How long presenting waited for the framebuffer (zero until the
        /// renderer reports it).
        var presentWaitMeanMs = 0.0
        var presentWaitMaxMs = 0.0
        /// Rectangle count per encoding type in the window.
        var encodings: [Int32: Int] = [:]
        /// Video pictures in the window, and how old the shown ones were:
        /// from their first byte's arrival to the refresh that showed them.
        var video = VideoCounts()
        var videoAgeMeanMs = 0.0
        var videoAgeMaxMs = 0.0
        /// The delay that evens video out, and how late its pictures come: as
        /// it was when the last one went out. Nil before the first.
        var videoPace: VNCVideoPace?
        /// Nil until the backend tells.
        var videoNetwork: VideoNetwork?
        /// Name of the encoding with the most rectangles in the window,
        /// "none" when there were none.
        var dominantEncoding = VNCFrameTelemetry.noEncodingName
    }

    /// Running sums since the collector was created or last reset, so a
    /// harness can average over a whole run (difference two readings).
    struct Totals: Equatable {
        var updates = 0
        var rectangles = 0
        var framesPresented = 0
        var bytes = 0
        /// The four per-message times of `Snapshot`, summed over every message.
        var decodeSeconds = 0.0
        var readWaitSeconds = 0.0
        var callbackSeconds = 0.0
        var updateSeconds = 0.0
        var elapsedSeconds = 0.0
        var encodings: [Int32: Int] = [:]
        /// Distinct frames of the test server's animation put on screen, and
        /// frame markers that were not whole at the end of an update. Zero
        /// unless the probe is on.
        var serverFrames = 0
        var tornMarkers = 0
        var video = VideoCounts()
    }

    /// The lock-free arithmetic. Timestamps are seconds on any monotonic
    /// clock and must not go backwards.
    struct Core {
        static let window: TimeInterval = 1

        private struct Update {
            var time: TimeInterval
            /// The whole message, and the three parts it is split into.
            var duration: TimeInterval
            var readWait: TimeInterval
            var callbackTime: TimeInterval
            var decode: TimeInterval
            var byteCount: Int
            var rectangleEncodings: [Int32]
        }

        private struct PresentWait {
            var time: TimeInterval
            var seconds: TimeInterval
        }

        private struct VideoEvent {
            var time: TimeInterval
            var counts: VideoCounts
            var age: TimeInterval?
        }

        private var updates: [Update] = []
        private var presentedFrames: [TimeInterval] = []
        private var presentWaits: [PresentWait] = []
        private var serverFrames: [TimeInterval] = []
        private var videoEvents: [VideoEvent] = []
        private var videoPace: VNCVideoPace?
        private var videoNetwork: VideoNetwork?
        /// The frame index the marker showed at the last end of an update,
        /// and the last index a present counted.
        private var markerIndex: Int?
        private var countedIndex: Int?
        private var sums = Totals()
        private var startedAt: TimeInterval

        init(now: TimeInterval) {
            startedAt = now
        }

        /// How many events the window holds. For tests: recording has to drop
        /// expired events itself, because with the overlay off nothing ever
        /// takes a snapshot, and that is not visible through `snapshot`.
        var retainedEventCount: Int {
            updates.count + presentedFrames.count + presentWaits.count + serverFrames.count + videoEvents.count
        }

        /// `duration` is the message's total time; `readWait` and
        /// `callbackTime` are the parts of it spent waiting on the socket and
        /// in the app's own callbacks. Decode time is the rest.
        mutating func recordUpdate(rectangleEncodings: [Int32], duration: TimeInterval, readWait: TimeInterval,
                                   callbackTime: TimeInterval, byteCount: Int, at now: TimeInterval) {
            dropExpired(at: now)
            // The parts are timed separately from the total (the callbacks on
            // the app's clock), so the remainder is clamped, not trusted to
            // stay positive.
            let decode = max(0, duration - readWait - callbackTime)
            updates.append(Update(time: now, duration: duration, readWait: readWait, callbackTime: callbackTime,
                                  decode: decode, byteCount: byteCount, rectangleEncodings: rectangleEncodings))
            sums.updates += 1
            sums.rectangles += rectangleEncodings.count
            sums.bytes += byteCount
            sums.decodeSeconds += decode
            sums.readWaitSeconds += readWait
            sums.callbackSeconds += callbackTime
            sums.updateSeconds += duration
            for encoding in rectangleEncodings {
                sums.encodings[encoding, default: 0] += 1
            }
        }

        mutating func recordPresentedFrame(at now: TimeInterval) {
            dropExpired(at: now)
            presentedFrames.append(now)
            sums.framesPresented += 1
            // A present shows the picture of the last end of an update. It
            // is a new frame of the server's animation when its index differs
            // from the one counted last: a present of a refresh update that
            // carries the same frame again is not.
            if let index = markerIndex, index != countedIndex {
                countedIndex = index
                serverFrames.append(now)
                sums.serverFrames += 1
            }
        }

        /// Only the newest picture can be presented. A missing or torn
        /// marker replaces any queued index, but leaves the last index
        /// actually counted on screen alone.
        mutating func recordFrameMarker(_ reading: VNCFrameMarker.Reading?) {
            markerIndex = nil
            guard let reading else { return }
            if reading.torn {
                sums.tornMarkers += 1
            } else {
                markerIndex = reading.index
            }
        }

        mutating func recordPresentWait(seconds: TimeInterval, at now: TimeInterval) {
            dropExpired(at: now)
            presentWaits.append(PresentWait(time: now, seconds: seconds))
        }

        mutating func recordVideo(_ counts: VideoCounts, age: TimeInterval?, at now: TimeInterval) {
            dropExpired(at: now)
            videoEvents.append(VideoEvent(time: now, counts: counts, age: age))
            sums.video += counts
        }

        mutating func recordVideoPace(_ pace: VNCVideoPace) {
            videoPace = pace
        }

        mutating func recordVideoNetwork(_ stats: RemoteVideoStats) {
            var network = VideoNetwork(stats: stats)
            network.keyPicturesAskedLately = max(0, network.keyPicturesAsked - (videoNetwork?.keyPicturesAsked ?? 0))
            network.picturesCutLately = max(0, stats.picturesCut - (videoNetwork?.stats.picturesCut ?? 0))
            network.picturesPatchedLately = max(0, stats.picturesPatched - (videoNetwork?.stats.picturesPatched ?? 0))
            network.longestSilenceMs = max(stats.longestSilenceMilliseconds, videoNetwork?.longestSilenceMs ?? 0)
            videoNetwork = network
        }

        mutating func snapshot(at now: TimeInterval) -> Snapshot {
            dropExpired(at: now)
            var result = Snapshot()
            result.videoPace = videoPace
            result.videoNetwork = videoNetwork
            var decodeSum = 0.0
            var decodeMax = 0.0
            var readWaitSum = 0.0
            var callbackSum = 0.0
            var durationSum = 0.0
            var rectangles = 0
            var bytes = 0
            for update in updates {
                decodeSum += update.decode
                decodeMax = max(decodeMax, update.decode)
                readWaitSum += update.readWait
                callbackSum += update.callbackTime
                durationSum += update.duration
                rectangles += update.rectangleEncodings.count
                bytes += update.byteCount
                for encoding in update.rectangleEncodings {
                    result.encodings[encoding, default: 0] += 1
                }
            }
            result.updatesPerSecond = Double(updates.count) / Self.window
            result.rectanglesPerSecond = Double(rectangles) / Self.window
            result.bytesPerSecond = Double(bytes) / Self.window
            result.presentedPerSecond = Double(presentedFrames.count) / Self.window
            result.serverFramesPerSecond = Double(serverFrames.count) / Self.window
            if !updates.isEmpty {
                let count = Double(updates.count)
                result.decodeMeanMs = decodeSum / count * 1000
                result.decodeMaxMs = decodeMax * 1000
                result.readWaitMeanMs = readWaitSum / count * 1000
                result.callbackMeanMs = callbackSum / count * 1000
                result.updateMeanMs = durationSum / count * 1000
            }
            if !presentWaits.isEmpty {
                result.presentWaitMeanMs = presentWaits.reduce(0) { $0 + $1.seconds } / Double(presentWaits.count) * 1000
                result.presentWaitMaxMs = (presentWaits.map(\.seconds).max() ?? 0) * 1000
            }
            for event in videoEvents { result.video += event.counts }
            let ages = videoEvents.compactMap(\.age)
            if !ages.isEmpty {
                result.videoAgeMeanMs = ages.reduce(0, +) / Double(ages.count) * 1000
                result.videoAgeMaxMs = (ages.max() ?? 0) * 1000
            }
            result.dominantEncoding = VNCFrameTelemetry.dominantEncodingName(in: result.encodings)
            return result
        }

        func totals(at now: TimeInterval) -> Totals {
            var totals = sums
            totals.elapsedSeconds = max(0, now - startedAt)
            return totals
        }

        mutating func reset(at now: TimeInterval) {
            self = Core(now: now)
        }

        /// An event is in the window while it is less than `window` old.
        private mutating func dropExpired(at now: TimeInterval) {
            let cutoff = now - Self.window
            updates.removeFirst(updates.prefix { $0.time <= cutoff }.count)
            presentedFrames.removeFirst(presentedFrames.prefix { $0 <= cutoff }.count)
            presentWaits.removeFirst(presentWaits.prefix { $0.time <= cutoff }.count)
            serverFrames.removeFirst(serverFrames.prefix { $0 <= cutoff }.count)
            videoEvents.removeFirst(videoEvents.prefix { $0.time <= cutoff }.count)
        }
    }

    /// One consistent reading for the overlay: window, totals and the
    /// framebuffer size, taken under a single lock.
    struct Report: Equatable {
        var snapshot = Snapshot()
        var totals = Totals()
        var framebufferWidth = 0
        var framebufferHeight = 0
        /// The Quality preset the session's current connection was built with.
        var quality = VNCQuality.balanced
        /// The backend of the current connection, as the session named the
        /// object it built (`VNCMacBackendChoice.shortName`). Empty until then.
        var backend = ""
        /// The current connection's session mode, as its backend reported
        /// it (PlusARD). Empty for a backend with one kind.
        var mode = ""
        /// The backend's last diagnostic (`RemoteStatsSink.backendDidNote`),
        /// "code: detail". Empty until one comes.
        var lastNote = ""
        /// The frame-marker probe is on (`readsFrameMarker`).
        var readsFrameMarker = false
    }

    private let lock = NSLock()
    private let clock: () -> TimeInterval
    private var core: Core
    private var framebufferWidth = 0
    private var framebufferHeight = 0
    private var quality = VNCQuality.balanced
    private var backend = ""
    private var mode = ""
    private var lastNote = ""
    private var probesFrameMarker = false

    /// `clock` is read under the collector's lock, so it must not call back
    /// into the collector. The default is system uptime (monotonic).
    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
        self.core = Core(now: clock())
    }

    /// One decoded FramebufferUpdate message (called on the backend's receive
    /// task). `duration` is the message's total time; `readWait` is the part
    /// of it spent waiting on the socket and `callbackTime` the part spent in
    /// the app's frame callbacks. Decode time is what is left.
    func recordUpdate(rectangleEncodings: [Int32], duration: TimeInterval, readWait: TimeInterval,
                      callbackTime: TimeInterval, byteCount: Int) {
        lock.lock()
        defer { lock.unlock() }
        core.recordUpdate(rectangleEncodings: rectangleEncodings, duration: duration, readWait: readWait,
                          callbackTime: callbackTime, byteCount: byteCount, at: clock())
    }

    /// One new frame put on screen.
    func recordPresentedFrame() {
        lock.lock()
        defer { lock.unlock() }
        core.recordPresentedFrame(at: clock())
    }

    /// Video pictures that came, were shown, dropped or doubled, on any
    /// thread. A shown one is a new frame on the screen like any other, and
    /// comes with its `age`.
    func recordVideo(_ counts: VideoCounts, age: TimeInterval? = nil) {
        guard counts != VideoCounts() else { return }
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        core.recordVideo(counts, age: age, at: now)
        for _ in 0..<counts.shown { core.recordPresentedFrame(at: now) }
    }

    /// The delay video has now, at each picture that goes out.
    func recordVideoPace(_ pace: VNCVideoPace) {
        lock.lock()
        defer { lock.unlock() }
        core.recordVideoPace(pace)
    }

    /// How long one present waited for the framebuffer.
    func recordPresentWait(seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        core.recordPresentWait(seconds: seconds, at: clock())
    }

    /// The remote framebuffer's size in pixels. Not cleared by `reset()`.
    func recordFramebufferSize(width: Int, height: Int) {
        lock.lock()
        defer { lock.unlock() }
        framebufferWidth = width
        framebufferHeight = height
    }

    /// The Quality preset of the connection being measured. Not cleared by
    /// `reset()`: the session records it after each reset.
    func recordQuality(_ quality: VNCQuality) {
        lock.lock()
        defer { lock.unlock() }
        self.quality = quality
    }

    /// The backend of the connection being measured. Not cleared by
    /// `reset()`: the session records it after each reset, as the quality.
    func recordBackend(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        backend = name
    }

    /// The session mode of the connection being measured; empty for none.
    /// Recorded by the session with the backend, and at each report.
    func recordMode(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        mode = name
        if name.isEmpty {
            lastNote = ""
        }
    }

    /// The backend's last diagnostic, on one of its own threads.
    func recordNote(_ diagnostic: RemoteDiagnostic) {
        lock.lock()
        defer { lock.unlock() }
        lastNote = "\(diagnostic.code): \(diagnostic.detail)"
    }

    /// Perf runs against our own test server only (the seed's `frameMarker`):
    /// read the server's frame marker at the end of every update and count
    /// the distinct frames that reach the screen. Off by default; not
    /// changed by `reset()`. The marker exists on that server and nowhere
    /// else.
    var readsFrameMarker: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return probesFrameMarker
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            probesFrameMarker = newValue
        }
    }

    /// Called when the renderer publishes a picture. A nil reading
    /// means the probe is off or this surface has no readable marker.
    func recordFrameMarker(_ reading: VNCFrameMarker.Reading?) {
        lock.lock()
        defer { lock.unlock() }
        core.recordFrameMarker(reading)
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return core.snapshot(at: clock())
    }

    func totals() -> Totals {
        lock.lock()
        defer { lock.unlock() }
        return core.totals(at: clock())
    }

    func report() -> Report {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        return Report(snapshot: core.snapshot(at: now), totals: core.totals(at: now),
                      framebufferWidth: framebufferWidth, framebufferHeight: framebufferHeight,
                      quality: quality, backend: backend, mode: mode, lastNote: lastNote,
                      readsFrameMarker: probesFrameMarker)
    }

    /// Empties the window and zeroes the totals; elapsed time restarts.
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        core.reset(at: clock())
    }
}

// MARK: - Encoding names

extension VNCFrameTelemetry {
    static let noEncodingName = "none"

    /// Stable overlay names for RFB frame encodings. Anything
    /// else is shown as its number.
    static func encodingName(_ type: Int32) -> String {
        switch type {
        case 0: return "raw"
        case 1: return "copyRect"
        case 2: return "rre"
        case 4: return "coRRE"
        case 5: return "hextile"
        case 6: return "zlib"
        case 7: return "tight"
        case 16: return "zrle"
        default: return String(type)
        }
    }

    /// The encoding with the most rectangles; a tie goes to the lower number
    /// so the answer is stable.
    static func dominantEncodingName(in histogram: [Int32: Int]) -> String {
        let dominant = histogram.max { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key
        }
        return dominant.map { encodingName($0.key) } ?? noEncodingName
    }

    static func namedHistogram(_ histogram: [Int32: Int]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: histogram.map { (encodingName($0.key), $0.value) })
    }
}

// MARK: - Presentation

extension VNCFrameTelemetry.Report {
    /// The overlay's text, one entry per line.
    var lines: [String] {
        var lines = [
            String(format: "updates %.1f/s  rects %.0f/s", snapshot.updatesPerSecond, snapshot.rectanglesPerSecond),
            String(format: "decode %.1f ms (max %.1f)", snapshot.decodeMeanMs, snapshot.decodeMaxMs),
            // The rest of a message's time: socket wait, and the app's own
            // callbacks (the frame render).
            String(format: "wait %.1f ms  app %.1f ms", snapshot.readWaitMeanMs, snapshot.callbackMeanMs),
            String(format: "presented %.1f fps", snapshot.presentedPerSecond),
        ]
        // Only once this connection has sent video.
        if totals.video.decoded > 0 {
            lines.append("video \(snapshot.video.decoded) in  \(snapshot.video.shown) shown")
            lines.append("dropped \(snapshot.video.dropped)  doubled \(snapshot.video.doubled)")
            lines.append(String(format: "age %.1f ms (max %.1f)", snapshot.videoAgeMeanMs, snapshot.videoAgeMaxMs))
            lines += videoWayLines
        }
        // Only while a perf run reads the test server's frame marker.
        if readsFrameMarker {
            lines.append(String(format: "server frames %.1f/s", snapshot.serverFramesPerSecond)
                + "  torn \(totals.tornMarkers)")
        }
        lines.append("\(Self.formatRate(bytesPerSecond: snapshot.bytesPerSecond))  \(snapshot.dominantEncoding)")
        if snapshot.presentWaitMaxMs > 0 {
            lines.append(String(format: "present wait %.2f ms (max %.2f)", snapshot.presentWaitMeanMs, snapshot.presentWaitMaxMs))
        }
        // The last line says what is being measured: size, preset, backend.
        var last = "\(framebufferWidth)x\(framebufferHeight)  \(quality.rawValue)"
        if !backend.isEmpty {
            last += "  \(backend)"
        }
        lines.append(last)
        // A backend with more than one kind of session says which runs, and
        // what it noted last.
        if !mode.isEmpty {
            lines.append(mode)
        }
        if !lastNote.isEmpty {
            lines.append(String(lastNote.prefix(80)))
        }
        return lines
    }

    /// What holds video back, or could: how unevenly it comes and what evening
    /// it out costs, and what the network lost. For one screenshot.
    private var videoWayLines: [String] {
        var lines: [String] = []
        if let pace = snapshot.videoPace {
            lines.append(String(format: "delay %.0f ms  late %.0f ms (max %.0f)", pace.delay * 1000, pace.lateness * 1000,
                                pace.latest * 1000))
        }
        guard let network = snapshot.videoNetwork else { return lines }
        let stats = network.stats
        lines.append(String(format: "silence %.0f ms (max %.0f)", stats.longestSilenceMilliseconds, network.longestSilenceMs))
        lines.append(String(format: "packets lost \(stats.packetsLost)  jitter %.1f ms", stats.jitterMilliseconds)
            + (stats.isRateLowered ? "  low rate" : ""))
        lines.append("key pictures \(network.keyPicturesAsked) asked (\(network.keyPicturesAskedLately)/s)"
            + "  \(stats.keyPicturesReceived) came")
        if stats.picturesCut > 0 {
            lines.append("pictures cut \(stats.picturesCut) (\(network.picturesCutLately)/s)")
        }
        if stats.picturesPatched > 0 {
            lines.append("pictures patched \(stats.picturesPatched) (\(network.picturesPatchedLately)/s)")
        }
        // By reason, the most frequent first. Three fit the width.
        let reasons = stats.keyPicturesRequested.sorted { ($1.value, $0.key.rawValue) < ($0.value, $1.key.rawValue) }
        if !reasons.isEmpty {
            lines.append(reasons.prefix(3).map { "\($0.value) \(Self.name(of: $0.key))" }.joined(separator: "  "))
        }
        return lines
    }

    private static func name(of reason: RemoteVideoStats.KeyPictureReason) -> String {
        switch reason {
        case .packetsMissing: return "lost"
        case .pictureUnfinished: return "unfinished"
        case .streamEndMissing: return "end lost"
        case .partLeftOut: return "left out"
        case .decoderFellBehind: return "decoder late"
        case .decoderRefused: return "decoder error"
        case .unreadable: return "unreadable"
        case .noBeginning: return "no beginning"
        }
    }

    /// What the FPS counter shows: new pictures put on screen in the last
    /// second. A screen on which nothing changes shows 0, but for a Mac's video:
    /// it goes on then with some 40 a second, each like the one before. Nothing
    /// here can tell that from a Mac that sends fewer while things move, so the
    /// counter does not say which it is.
    var fpsText: String {
        String(format: "%.0f fps", snapshot.presentedPerSecond)
    }

    static func formatRate(bytesPerSecond: Double) -> String {
        switch bytesPerSecond {
        case 1_000_000...: return String(format: "%.2f MB/s", bytesPerSecond / 1_000_000)
        case 1_000...: return String(format: "%.1f kB/s", bytesPerSecond / 1_000)
        default: return String(format: "%.0f B/s", bytesPerSecond)
        }
    }

    /// One line of compact JSON with sorted keys: what a UI test reads from
    /// the overlay's accessibility value instead of parsing the display text.
    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(JSONPayload(self))) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private struct JSONPayload: Encodable {
        let updatesPerSec: Double
        let rectsPerSec: Double
        let decodeMeanMs: Double
        let decodeMaxMs: Double
        let readWaitMeanMs: Double
        let callbackMeanMs: Double
        let updateMeanMs: Double
        let presentedPerSec: Double
        let serverFramesPerSec: Double
        let bytesPerSec: Int
        let presentWaitMeanMs: Double
        let presentWaitMaxMs: Double
        let encoding: String
        let encodings: [String: Int]
        let fbWidth: Int
        let fbHeight: Int
        let quality: String
        let backend: String
        let mode: String
        let lastNote: String
        let totalUpdates: Int
        let totalRects: Int
        let totalFrames: Int
        let totalBytes: Int
        let totalDecodeSec: Double
        let totalReadWaitSec: Double
        let totalCallbackSec: Double
        let totalUpdateSec: Double
        let totalElapsedSec: Double
        let totalEncodings: [String: Int]
        let totalServerFrames: Int
        let tornMarkers: Int
        let videoDecodedPerSec: Int
        let videoShownPerSec: Int
        let videoDroppedPerSec: Int
        let videoDoubledPerSec: Int
        let videoAgeMeanMs: Double
        let videoAgeMaxMs: Double
        let totalVideoDecoded: Int
        let totalVideoShown: Int
        let totalVideoDropped: Int
        let totalVideoDoubled: Int
        let videoDelayMs: Double
        let videoLateMs: Double
        let videoLateMaxMs: Double
        let videoSilenceMs: Double
        let videoSilenceMaxMs: Double
        let videoJitterMs: Double
        let videoKeyPicturesAskedPerSec: Int
        let totalVideoPacketsLost: Int
        let totalVideoKeyPicturesAsked: [String: Int]
        let totalVideoKeyPicturesCame: Int
        let totalVideoPicturesCut: Int
        let totalVideoPicturesPatched: Int
        let videoRateLowered: Bool

        init(_ report: VNCFrameTelemetry.Report) {
            func rounded(_ value: Double, places: Double) -> Double {
                (value * places).rounded() / places
            }
            let snapshot = report.snapshot
            let totals = report.totals
            updatesPerSec = rounded(snapshot.updatesPerSecond, places: 10)
            rectsPerSec = rounded(snapshot.rectanglesPerSecond, places: 10)
            decodeMeanMs = rounded(snapshot.decodeMeanMs, places: 100)
            decodeMaxMs = rounded(snapshot.decodeMaxMs, places: 100)
            readWaitMeanMs = rounded(snapshot.readWaitMeanMs, places: 100)
            callbackMeanMs = rounded(snapshot.callbackMeanMs, places: 100)
            updateMeanMs = rounded(snapshot.updateMeanMs, places: 100)
            presentedPerSec = rounded(snapshot.presentedPerSecond, places: 10)
            serverFramesPerSec = rounded(snapshot.serverFramesPerSecond, places: 10)
            bytesPerSec = Int(snapshot.bytesPerSecond.rounded())
            presentWaitMeanMs = rounded(snapshot.presentWaitMeanMs, places: 100)
            presentWaitMaxMs = rounded(snapshot.presentWaitMaxMs, places: 100)
            encoding = snapshot.dominantEncoding
            encodings = VNCFrameTelemetry.namedHistogram(snapshot.encodings)
            fbWidth = report.framebufferWidth
            fbHeight = report.framebufferHeight
            quality = report.quality.rawValue
            backend = report.backend
            mode = report.mode
            lastNote = report.lastNote
            totalUpdates = totals.updates
            totalRects = totals.rectangles
            totalFrames = totals.framesPresented
            totalBytes = totals.bytes
            totalDecodeSec = rounded(totals.decodeSeconds, places: 10_000)
            totalReadWaitSec = rounded(totals.readWaitSeconds, places: 10_000)
            totalCallbackSec = rounded(totals.callbackSeconds, places: 10_000)
            totalUpdateSec = rounded(totals.updateSeconds, places: 10_000)
            totalElapsedSec = rounded(totals.elapsedSeconds, places: 1_000)
            totalEncodings = VNCFrameTelemetry.namedHistogram(totals.encodings)
            totalServerFrames = totals.serverFrames
            tornMarkers = totals.tornMarkers
            videoDecodedPerSec = snapshot.video.decoded
            videoShownPerSec = snapshot.video.shown
            videoDroppedPerSec = snapshot.video.dropped
            videoDoubledPerSec = snapshot.video.doubled
            videoAgeMeanMs = rounded(snapshot.videoAgeMeanMs, places: 100)
            videoAgeMaxMs = rounded(snapshot.videoAgeMaxMs, places: 100)
            totalVideoDecoded = totals.video.decoded
            totalVideoShown = totals.video.shown
            totalVideoDropped = totals.video.dropped
            totalVideoDoubled = totals.video.doubled
            let pace = snapshot.videoPace ?? VNCVideoPace()
            videoDelayMs = rounded(pace.delay * 1000, places: 100)
            videoLateMs = rounded(pace.lateness * 1000, places: 100)
            videoLateMaxMs = rounded(pace.latest * 1000, places: 100)
            let network = snapshot.videoNetwork
            videoSilenceMs = rounded(network?.stats.longestSilenceMilliseconds ?? 0, places: 100)
            videoSilenceMaxMs = rounded(network?.longestSilenceMs ?? 0, places: 100)
            videoJitterMs = rounded(network?.stats.jitterMilliseconds ?? 0, places: 100)
            videoKeyPicturesAskedPerSec = network?.keyPicturesAskedLately ?? 0
            totalVideoPacketsLost = network?.stats.packetsLost ?? 0
            totalVideoKeyPicturesAsked = Dictionary(uniqueKeysWithValues: (network?.stats.keyPicturesRequested ?? [:])
                .map { ($0.key.rawValue, $0.value) })
            totalVideoKeyPicturesCame = network?.stats.keyPicturesReceived ?? 0
            totalVideoPicturesCut = network?.stats.picturesCut ?? 0
            totalVideoPicturesPatched = network?.stats.picturesPatched ?? 0
            videoRateLowered = network?.stats.isRateLowered ?? false
        }
    }
}

// MARK: - The test server's frame marker

/// The frame marker our test server draws into every frame
/// (`scripts/vnc-perf/workload.py`): four cells at the top left whose colours
/// spell the frame's index in octal, most significant digit first, and a
/// stripe down the left edge in the colour of the last digit. A colour is a
/// digit by its red, green and blue channels (4, 2 and 1), each read as set
/// from 128 up, so a lossy encoding does not change it. Everything is drawn
/// larger by the screen's height over 1,080, and at least 1. The index runs
/// from 0 to 1,199.
///
/// On the server every frame is whole. A stripe that disagrees with itself or
/// with the last cell, or cells that spell no index the server draws, is a
/// picture that is not one frame: a torn marker.
enum VNCFrameMarker {
    struct Reading: Equatable {
        var index: Int
        var torn: Bool
    }

    static let highestIndex = 1_199

    /// Reads the marker from a surface whose pixels are whole (the end of an
    /// update). Nil for a screen too small to hold it.
    static func read(_ surface: any RemoteFrameSurface) -> Reading? {
        let width = surface.pixelWidth
        let height = surface.pixelHeight
        let scale = max(1, height / 1_080)
        guard width >= 128 * scale, height >= 36 * scale else { return nil }
        return surface.withReadAccess { base in
            // 32-bit BGRA: blue is the lowest byte of a pixel's word.
            let words = base.assumingMemoryBound(to: UInt32.self)
            func digit(x: Int, y: Int) -> Int {
                let word = words[y * width + x]
                let red = (word >> 16) & 0xff
                let green = (word >> 8) & 0xff
                let blue = word & 0xff
                var value = 0
                if red >= 128 { value += 4 }
                if green >= 128 { value += 2 }
                if blue >= 128 { value += 1 }
                return value
            }
            var index = 0
            var last = 0
            for left in [14, 44, 74, 104] {
                last = digit(x: (left + 12) * scale, y: 18 * scale)
                index = index * 8 + last
            }
            var torn = index > highestIndex
            for y in [height / 4, height / 2, height * 3 / 4] where digit(x: 4 * scale, y: y) != last {
                torn = true
            }
            return Reading(index: index, torn: torn)
        }
    }
}

/// The session hands this collector to each connection as its `statsSink`,
/// before `connect()`. One update's figures become the two records the
/// overlay is built from.
extension VNCFrameTelemetry: RemoteStatsSink {
    func backendDidFinishUpdate(_ stats: RemoteUpdateStats) {
        recordUpdate(rectangleEncodings: stats.rectangleEncodings, duration: stats.duration,
                     readWait: stats.readWait, callbackTime: stats.callbackTime, byteCount: stats.byteCount)
        if let size = stats.framebufferSize {
            recordFramebufferSize(width: size.width, height: size.height)
        }
    }

    func backendDidNote(_ diagnostic: RemoteDiagnostic) {
        recordNote(diagnostic)
    }

    func backendDidMeasureVideo(_ stats: RemoteVideoStats) {
        lock.lock()
        defer { lock.unlock() }
        core.recordVideoNetwork(stats)
    }
}
#endif
