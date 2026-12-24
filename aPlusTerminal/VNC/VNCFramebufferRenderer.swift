import CoreGraphics
import CoreImage
import Foundation
import IOSurface
import Metal
import QuartzCore
import RemoteCore
import UIKit

// MARK: - Dirty region

/// A rectangle of framebuffer pixels, origin top-left: the RFB protocol's
/// coordinates, which are also Metal's texture coordinates.
struct VNCPixelRect: Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var isEmpty: Bool { width <= 0 || height <= 0 }

    func contains(_ other: VNCPixelRect) -> Bool {
        other.x >= x && other.y >= y
            && other.x + other.width <= x + width
            && other.y + other.height <= y + height
    }

    func union(_ other: VNCPixelRect) -> VNCPixelRect {
        let minX = min(x, other.x)
        let minY = min(y, other.y)
        let maxX = max(x + width, other.x + other.width)
        let maxY = max(y + height, other.y + other.height)
        return VNCPixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The part inside a `width` x `height` framebuffer: a copy outside the
    /// texture would fail Metal's validation, which aborts.
    func clipped(width: Int, height: Int) -> VNCPixelRect {
        let minX = max(0, x)
        let minY = max(0, y)
        let maxX = min(width, x + self.width)
        let maxY = min(height, y + self.height)
        return VNCPixelRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}

/// What changed in the framebuffer since the last copy: the rectangles the
/// backend reported, one callback per server rectangle. A short list rather than
/// one union, because a window drag dirties a few separate patches; past
/// `maxRectangles` (a full-screen update can arrive as dozens of strips)
/// it collapses to their bounding box, which is then nearly the whole screen
/// anyway and costs one copy instead of dozens.
struct VNCDirtyRegion: Equatable {
    static let maxRectangles = 16

    private(set) var rectangles: [VNCPixelRect] = []

    var isEmpty: Bool { rectangles.isEmpty }

    mutating func add(_ rect: VNCPixelRect) {
        guard !rect.isEmpty else { return }
        if rectangles.contains(where: { $0.contains(rect) }) { return }
        rectangles.removeAll { rect.contains($0) }
        rectangles.append(rect)
        if rectangles.count > Self.maxRectangles {
            rectangles = [rectangles.dropFirst().reduce(rectangles[0]) { $0.union($1) }]
        }
    }

    mutating func removeAll() {
        rectangles.removeAll()
    }
}

// MARK: - Copy path

/// How a framebuffer's pixels reach the texture the Monitor presents. Chosen
/// once per framebuffer (each has its own surface and size).
enum VNCFramebufferCopyPath: Equatable {
    /// GPU blit from a texture that wraps the framebuffer's IOSurface.
    case gpuBlit
    /// CPU upload of the dirty rectangles (`MTLTexture.replace`) from the
    /// framebuffer's memory, for surfaces Metal cannot wrap.
    case cpuUpload
    /// No Metal device, or no texture could be made: a downscaled CGImage
    /// per message, shown as layer contents (the pre-Metal path).
    case image

    /// `makeTexture(descriptor:iosurface:plane:)` ABORTS the process (a
    /// validation assertion, not a nil return: "bytesPerRow (5464) must be
    /// aligned to 16 bytes") when the surface's row stride is not aligned.
    /// The surface's stride is exactly width * 4, so any width not divisible by 4
    /// (a 1366-wide Windows desktop) must never reach that call.
    /// `alignment` is the device's `minimumLinearTextureAlignment` for BGRA;
    /// the check uses at least 16 bytes, upstream's (and Metal's message's)
    /// figure, whichever is larger.
    static func choose(bytesPerRow: Int?, alignment: Int?) -> VNCFramebufferCopyPath {
        guard let alignment else { return .image }
        guard let bytesPerRow, bytesPerRow > 0 else { return .cpuUpload }
        return bytesPerRow % max(16, alignment) == 0 ? .gpuBlit : .cpuUpload
    }

    /// The path while the app may not use the GPU (it is in the background,
    /// where iOS refuses Metal command buffers): a GPU blit becomes a CPU
    /// upload, the others need no GPU.
    var withoutGPU: VNCFramebufferCopyPath {
        self == .gpuBlit ? .cpuUpload : self
    }
}

// MARK: - Metal

/// The process's Metal device and the one command queue every Monitor uses
/// (command queues are thread-safe). Nil when the device has no Metal.
final class VNCMetalContext: @unchecked Sendable {
    static let shared = VNCMetalContext()

    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    /// Renders PiP snapshots on the same queue, so Metal orders its reads of
    /// the presentation texture after the copies that wrote it.
    let ciContext: CIContext
    /// The device's row alignment for linear BGRA textures.
    let linearAlignment: Int

    convenience init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.init(device: device, commandQueue: queue)
    }

    /// With a queue of the caller's own (tests).
    init(device: MTLDevice, commandQueue: MTLCommandQueue) {
        self.device = device
        self.commandQueue = commandQueue
        self.ciContext = CIContext(mtlCommandQueue: commandQueue)
        self.linearAlignment = device.minimumLinearTextureAlignment(for: .bgra8Unorm)
    }
}

// MARK: - Renderer

/// Puts a VNC monitor's remote screen on a `CAMetalLayer`, one per monitor
/// session for the session's whole life (it survives reconnects).
///
/// RemoteFrameSink guarantees that the decoder will not write while
/// framebufferUpdateDidEnd copies the dirty regions. An IOSurface read
/// lock alone would not exclude the decoder. The display link presents
/// only the resulting app-owned texture, never a partially decoded frame.
///
/// Threads and the lock. One `NSCondition` guards all state. Three kinds of
/// caller:
///   - the backend's decoding thread:
///     `framebufferDidChange`, `framebufferDidUpdate`,
///     `framebufferUpdateDidEnd`;
///   - the main thread's display link: `present(in:)`;
///   - PiP: `snapshotNow()` on main when it binds, and a trailing snapshot
///     on a utility queue.
/// The copy sets `writing` under the lock and does the copy outside it. While
/// `writing`, `present(in:)` skips the tick (the main thread never waits for
/// the decoder) and snapshots wait. Before writing, the copy waits until no
/// snapshot is reading the presentation texture and every present's command
/// buffer has completed (a counter, decremented by each one's completion
/// handler, so no command buffer or drawable is kept alive), so the GPU is
/// never still reading the texture while it is overwritten: the CPU upload
/// needs that (Metal does not order CPU writes against GPU work); for the GPU
/// blit the shared queue would order it anyway, and the wait is usually
/// already over. One presentation texture, not two: double-buffering would
/// cost another full-size texture (59 MB at 5K) and a dirty-rect copy would
/// then have to bring the back buffer up to date with the front one's
/// changes too.
///
/// Copy paths, per framebuffer (`VNCFramebufferCopyPath`):
///   - aligned surfaces (width divisible by 4): a GPU blit of the dirty
///     rectangles from a texture wrapping the IOSurface into a private
///     texture (a shared one while PiP wants snapshots, see PiP below),
///     committed and waited for before the handler returns (the decoder must
///     not write until the GPU has read);
///   - unaligned ones (1366 wide): a CPU upload under `withReadAccess`
///     (stride width * 4, BGRA, top-down) into a shared texture;
///   - no Metal, or a texture that cannot be made: a CGImage per message
///     shown as layer contents.
/// In beta builds every copy reports how long it kept the receive task (the
/// wait for the last present, then the blit and its completion, or the
/// upload) as telemetry's present wait.
///
/// Background. A PiP pop-out keeps the connection up while the app is in the
/// background, where iOS refuses GPU work (a committed command buffer fails
/// with `MTLCommandBufferError.notPermitted`). From `didEnterBackground` to
/// `willEnterForeground` the renderer uses no GPU: copies take the CPU path
/// into a shared texture (so the Monitor is up to date when the app returns,
/// even if the remote screen then stays still), and PiP snapshots are scaled
/// with CoreGraphics (Core Image renders on the GPU, and its software-renderer
/// option needs OpenCL, which iOS does not have). A GPU copy that fails
/// anyway (one in flight at the transition) is not presented, and the next
/// message is copied in full.
///
/// PiP. The session's `lastFrame` is only for the pop-out. While PiP wants
/// frames (`setSnapshotsWanted`), a message renders it from the IOSurface on
/// the receive task, downscaled to `snapshotMaxEdge`, at most every
/// `snapshotInterval`. A message inside that window is not lost: a trailing
/// pass, `trailingGrace` after the window ends, renders it from the
/// presentation texture if no later message did it first (the receive task
/// only runs when a message arrives, and a still screen sends none; the
/// grace lets a steadily updating screen take the receive-task path).
/// `snapshotNow()` renders the presentation texture synchronously when PiP
/// binds, so a pop-out's first frame is the remote screen and not the
/// "Connecting…" placeholder. While PiP wants snapshots the presentation
/// texture is `.shared` on every path: a trailing pass can come due after
/// the app went to the background (PiP pops out on an app switch), and with
/// no GPU only the CPU can read the texture then; a private one would leave
/// the owed frame unrendered until the remote screen next changes. Every
/// scheduled pass consumes its `trailingGate()`, wanted or not: that call is
/// what tells the throttle no pass is pending any more.
///
/// Video (beta builds). A backend can send whole pictures of a video stream
/// instead of updates. They never touch the surface's texture or its waits:
/// `VNCVideoPresenter` keeps and draws them, in a layer of its own. This type
/// decides which of the two the screen shows (`showsVideo`): video from its
/// first picture on, and after its end the last picture until the next whole
/// update has been copied. The pop-out's stills come from whichever is shown.
///
/// Resize. The backend makes a new framebuffer (and IOSurface) on every resize,
/// sometimes at the same size, so everything is keyed on surface identity:
/// the wrapping texture is dropped at once (it would keep a 59 MB surface
/// alive), the next copy is a full one, and until the new framebuffer has
/// content the previous frame stays on screen.
final class VNCFramebufferRenderer: RemoteFrameSink, @unchecked Sendable {
    static let snapshotInterval: TimeInterval = 0.2
    /// How long after the snapshot window a trailing pass waits for the next
    /// message to render the snapshot on the receive task instead.
    static let trailingGrace: TimeInterval = 0.05
    /// The old renderer's cap, kept for the PiP snapshot (the pop-out's buffer
    /// is 960x600; the screen itself now shows full resolution).
    static let snapshotMaxEdge: CGFloat = 2560

    enum PresentResult {
        /// No new frame since the last present.
        case nothingNew
        /// A frame is waiting but could not go out this tick (a copy was in
        /// progress, or no drawable was free); try again next tick.
        case busy
        /// The presentation texture went to a drawable of this pixel size.
        case presented(CGSize)
        /// No-Metal fallback: show this image as layer contents.
        case image(CGImage)
    }

    let metal: VNCMetalContext?

    private let lock = NSCondition()
    private let clock: () -> TimeInterval
    private let scheduleAfter: (TimeInterval, @escaping () -> Void) -> Void
    private let snapshotThrottle: VNCFrameThrottle
    private let snapshotDelivery = VNCLatestFrameBox()
    private let fallbackCIContext: CIContext?
    private var appStateObservers: [NSObjectProtocol] = []

    // Feed side: the current connection's framebuffer.
    private weak var activeSource: AnyObject?
    private weak var framebuffer: (any RemoteFrameSurface)?
    private var surfaceKey: ObjectIdentifier?
    private var framebufferWidth = 0
    private var framebufferHeight = 0
    private var copyPath = VNCFramebufferCopyPath.image
    private var surfaceTexture: MTLTexture?
    private var dirty = VNCDirtyRegion()
    private var needsFullCopy = true

    // Presentation side.
    private var presentationTexture: MTLTexture?
    private var fallbackImage: CGImage?
    private var frameReady = false
    private var writing = false
    /// Snapshots reading the presentation texture right now (PiP's bind on
    /// main and a trailing pass can overlap): a copy waits for all of them.
    private var snapshotReaders = 0
    /// Presents committed whose command buffer has not completed: each still
    /// reads the presentation texture.
    private var presentsInFlight = 0
    private var consumerIdle = false
    private var frameReadyHandler: (() -> Void)?
    private var snapshotsWanted = false
    /// False while the app is in the background (see the type's comment).
    private var gpuAllowed = true
    /// `releaseResources()` ran: nothing is kept any more.
    private var isClosed = false

    /// Called on the main actor with each PiP snapshot (image, framebuffer
    /// size). Set by the session.
    @MainActor var onSnapshot: ((CGImage, CGSize) -> Void)?

    #if DEBUG
    /// Tests: GPU work submitted so far (`DebugState.gpuWork`). Its own lock:
    /// `present(in:)` counts while holding the renderer's.
    private let gpuWorkCount = VNCDebugCounter()
    #endif

    /// GPU work is about to go out: a command buffer, or a Core Image render
    /// (Core Image renders on the GPU). Counted in DEBUG builds, so tests can
    /// prove the background submits none: the simulator does not refuse it.
    private func noteGPUWork() {
        #if DEBUG
        gpuWorkCount.increment()
        #endif
    }

    /// What an untagged framebuffer's values are taken as.
    static let plainColourSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var feedColourSpace = VNCFramebufferRenderer.plainColourSpace
    /// Of what is in `presentationTexture`.
    private var presentationColourSpace = VNCFramebufferRenderer.plainColourSpace

    /// The colours the numbers of the next connection's framebuffers stand
    /// for: on the screen, and in the pop-out's stills. Set before it starts.
    /// The picture that is shown keeps its own until a new one is copied.
    var surfaceColourSpace: CGColorSpace {
        get { withLock { feedColourSpace } }
        set { withLock { feedColourSpace = newValue } }
    }

    #if MESHYY
    private var telemetry: VNCFrameTelemetry?
    /// Beta-only: where presented frames and present waits are counted.
    var frameTelemetry: VNCFrameTelemetry? {
        get { withLock { telemetry } }
        set { withLock { telemetry = newValue } }
    }

    let video: VNCVideoPresenter
    /// From the first video picture until the source ends video or leaves.
    private var videoRunning = false
    /// The last video picture is newer than the last surface copy.
    private var videoIsNewest = false
    #endif

    init(
        metal: VNCMetalContext? = .shared,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        scheduleAfter: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.metal = metal
        self.clock = clock
        self.scheduleAfter = scheduleAfter
        self.snapshotThrottle = VNCFrameThrottle(minInterval: Self.snapshotInterval, clock: clock)
        self.fallbackCIContext = metal == nil ? CIContext() : nil
        #if MESHYY
        self.video = VNCVideoPresenter(metal: metal, clock: clock)
        #endif
        // Posted on the main thread; the flag is read by the backend's threads.
        let center = NotificationCenter.default
        appStateObservers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) {
                [weak self] _ in self?.setGPUAllowed(false)
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) {
                [weak self] _ in self?.setGPUAllowed(true)
            },
        ]
        #if MESHYY
        video.onNeedsDrawing = { [weak self] in self?.wakeConsumer() }
        #endif
    }

    deinit {
        appStateObservers.forEach(NotificationCenter.default.removeObserver)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Whether the app may use the GPU: false in the background. Driven by
    /// the app-state notifications; internal for tests.
    func setGPUAllowed(_ allowed: Bool) {
        withLock {
            gpuAllowed = allowed
            #if MESHYY
            if allowed {
                // A drawing that was on its way out may have been refused.
                video.setNeedsDrawing()
            } else {
                // No refresh comes for the pictures that wait for one, up to
                // 100 MB of them, and with a pop-out more keep coming.
                let dropped = video.screenWentAway()
                telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(dropped: dropped))
            }
            #endif
        }
    }

    // MARK: Feed (backend threads)

    /// A connection is about to start: only its callbacks count from now on
    /// (a closing connection's late ones are ignored).
    func attach(source: AnyObject) {
        withLock {
            isClosed = false
            activeSource = source
            dropFramebuffer()
            #if MESHYY
            videoRunning = false
            #endif
        }
        #if MESHYY
        // Building the shader can take half a second: long before a backend
        // asks `canShowVideo`, which waits for it.
        if metal != nil {
            DispatchQueue.global(qos: .userInitiated).async { _ = VNCVideoPainter.shared }
        }
        #endif
    }

    /// The connection closed: let go of its framebuffer and surface at once.
    /// The last frame stays on screen (under the Paused or failure card).
    func detach(source: AnyObject) {
        withLock {
            guard activeSource === source else { return }
            activeSource = nil
            dropFramebuffer()
            #if MESHYY
            videoRunning = false
            #endif
        }
    }

    private func dropFramebuffer() {
        framebuffer = nil
        surfaceKey = nil
        surfaceTexture = nil
        dirty.removeAll()
        needsFullCopy = true
    }

    /// The session closed for good: let go of every texture and image now,
    /// and of a copy still in flight when it ends. The session object can
    /// outlive its close (measured on the simulator: after Close, SwiftUI
    /// still holds the last full-screen cover's session, in this build and
    /// the one before it), and the presentation texture is 59 MB at 5K.
    func releaseResources() {
        withLock {
            isClosed = true
            activeSource = nil
            dropFramebuffer()
            presentationTexture = nil
            fallbackImage = nil
            frameReady = false
            snapshotsWanted = false
            #if MESHYY
            videoRunning = false
            videoIsNewest = false
            video.removeAll()
            #endif
        }
    }

    /// A new framebuffer, including a resize.
    func framebufferDidChange(_ framebuffer: any RemoteFrameSurface, source: AnyObject) {
        let surface = framebuffer.ioSurface
        let key = surface.map { ObjectIdentifier($0) } ?? ObjectIdentifier(framebuffer)
        let path = VNCFramebufferCopyPath.choose(bytesPerRow: surface?.bytesPerRow,
                                                 alignment: metal?.linearAlignment)
        withLock {
            // Only the very same framebuffer on the very same surface is not
            // a change; a new one at the same size is.
            guard source === activeSource,
                  framebuffer !== self.framebuffer || key != surfaceKey else { return }
            self.framebuffer = framebuffer
            surfaceKey = key
            framebufferWidth = framebuffer.pixelWidth
            framebufferHeight = framebuffer.pixelHeight
            copyPath = path
            surfaceTexture = nil
            dirty.removeAll()
            needsFullCopy = true
        }
    }

    /// One server rectangle, decoded.
    func framebufferDidUpdate(_ framebuffer: any RemoteFrameSurface, x: Int, y: Int, width: Int, height: Int,
                              source: AnyObject) {
        withLock {
            guard source === activeSource, framebuffer === self.framebuffer else { return }
            dirty.add(VNCPixelRect(x: x, y: y, width: width, height: height)
                .clipped(width: framebufferWidth, height: framebufferHeight))
        }
    }

    /// The decoder holds the surface steady until this call returns.
    /// Copy the changed rectangles into the presentation texture.
    func framebufferUpdateDidEnd(source: AnyObject) {
        lock.lock()
        guard source === activeSource, let framebuffer, !dirty.isEmpty else {
            lock.unlock()
            return
        }
        let width = framebufferWidth
        let height = framebufferHeight
        let full = VNCPixelRect(x: 0, y: 0, width: width, height: height)
        var rects = needsFullCopy ? [full] : dirty.rectangles
        dirty.removeAll()
        needsFullCopy = false
        #if MESHYY
        let started = clock()
        // The collector this update reports to, read under the lock.
        let probe = telemetry
        #endif
        // Nothing may still be reading the texture this overwrites. The
        // presents get a deadline: a GPU that never completes must not stall
        // the decoder for good.
        let presentDeadline = Date(timeIntervalSinceNow: 1)
        while writing || snapshotReaders > 0 || (presentsInFlight > 0 && Date() < presentDeadline) {
            if writing || snapshotReaders > 0 {
                lock.wait()
            } else {
                _ = lock.wait(until: presentDeadline)
            }
        }
        // A reconnect can replace the source while a previous copy drains.
        guard source === activeSource, framebuffer === self.framebuffer else {
            lock.unlock()
            return
        }
        writing = true
        let gpu = gpuAllowed
        let colourSpace = feedColourSpace
        // PiP reads snapshots from this texture, possibly after the app went
        // to the background: keep it CPU-readable (see the type's comment).
        let cpuReadable = snapshotsWanted
        var path = gpu ? copyPath : copyPath.withoutGPU
        let previousTexture = presentationTexture
        var target = previousTexture
        var surfaceTexture = gpu ? self.surfaceTexture : nil
        lock.unlock()

        // A path this framebuffer turned out not to support (no texture could
        // be made); it sticks for the framebuffer's life.
        var demotedTo: VNCFramebufferCopyPath?
        if path == .gpuBlit, surfaceTexture == nil {
            surfaceTexture = makeSurfaceTexture(for: framebuffer, width: width, height: height)
            if surfaceTexture == nil {
                path = .cpuUpload
                demotedTo = .cpuUpload
            }
        }
        if path != .image {
            let storage: MTLStorageMode = path == .gpuBlit && !cpuReadable ? .private : .shared
            if let existing = target, existing.width == width, existing.height == height,
               existing.storageMode == storage {
                // Reused: only what changed has to be copied.
            } else {
                // A new texture starts blank: copy the whole framebuffer.
                target = makePresentationTexture(width: width, height: height, storage: storage)
                rects = [full]
            }
            if target == nil {
                path = .image
                demotedTo = .image
            }
        }
        var image: CGImage?
        let copied: Bool
        switch path {
        case .gpuBlit:
            if let surfaceTexture, let target {
                copied = blit(rects, from: surfaceTexture, to: target)
            } else {
                copied = false
            }
        case .cpuUpload:
            if let target {
                upload(rects, from: framebuffer, stride: width * 4, to: target)
                copied = true
            } else {
                copied = false
            }
        case .image:
            target = nil
            image = makeSnapshotImage(from: framebuffer, gpu: gpu, colourSpace: colourSpace)
            copied = image != nil
        }
        #if MESHYY
        let copySeconds = clock() - started
        // Perf runs against the test server: its frame marker, read here,
        // after the copy is timed and while the frame cannot be presented yet
        // (`writing` holds presents back), so the present that shows this
        // frame counts its index. Nothing is read while the probe is off.
        let marker = probe?.readsFrameMarker == true ? VNCFrameMarker.read(framebuffer) : nil
        #endif

        lock.lock()
        writing = false
        guard !isClosed, source === activeSource, framebuffer === self.framebuffer else {
            // An in-place upload may already have overwritten the texture.
            // Prevent snapshots and presents from using that abandoned copy.
            if let target, target === presentationTexture {
                presentationTexture = nil
                frameReady = false
            }
            lock.broadcast()
            lock.unlock()
            return
        }
        if let demotedTo { copyPath = demotedTo }
        if gpu { self.surfaceTexture = surfaceTexture }
        let wake: (() -> Void)?
        let snapshot: VNCFrameThrottle.Decision?
        if copied {
            #if MESHYY
            probe?.recordFrameMarker(marker)
            #endif
            presentationTexture = target
            presentationColourSpace = colourSpace
            fallbackImage = image
            frameReady = true
            #if MESHYY
            // While video runs this is an update that was still being copied
            // when it began, and older.
            if videoIsNewest, !videoRunning {
                videoIsNewest = false
                video.removeAll()
            }
            #endif
            wake = consumerIdle ? frameReadyHandler : nil
            consumerIdle = false
            // PiP bound during this copy, which may then have gone to a
            // GPU-only texture that a later trailing pass could not read in
            // the background: snapshot this message now, from the IOSurface.
            snapshot = snapshotsWanted ? snapshotThrottle.decide(force: !cpuReadable) : nil
        } else {
            // The previous frame stays on screen; the next message brings
            // the texture up to date in full.
            presentationTexture = previousTexture
            needsFullCopy = true
            wake = nil
            snapshot = nil
        }
        #if MESHYY
        let telemetry = self.telemetry
        #endif
        lock.broadcast()
        lock.unlock()

        #if MESHYY
        telemetry?.recordPresentWait(seconds: copySeconds)
        #endif
        wake?()
        switch snapshot {
        case .emit:
            // The leading edge renders from the IOSurface, here on the
            // receive task, where it is consistent.
            if let snapshotImage = image ?? makeSnapshotImage(from: framebuffer, gpu: gpu, colourSpace: colourSpace),
               withLock({ source === activeSource && framebuffer === self.framebuffer }) {
                deliverSnapshot(snapshotImage, size: CGSize(width: width, height: height))
            }
        case .suppressed(let trailingAfter):
            if let trailingAfter { scheduleTrailingSnapshot(after: trailingAfter) }
        case nil:
            break
        }
    }

    private func makeSurfaceTexture(for framebuffer: any RemoteFrameSurface, width: Int, height: Int) -> MTLTexture? {
        guard let metal, let surface = framebuffer.ioSurface,
              VNCFramebufferCopyPath.choose(bytesPerRow: surface.bytesPerRow,
                                            alignment: metal.linearAlignment) == .gpuBlit else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        return metal.device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
    }

    private func makePresentationTexture(width: Int, height: Int, storage: MTLStorageMode) -> MTLTexture? {
        guard let metal, width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        // shaderRead: CoreImage reads it for PiP snapshots.
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = storage
        return metal.device.makeTexture(descriptor: descriptor)
    }

    /// True when the GPU ran the copy.
    private func blit(_ rects: [VNCPixelRect], from source: MTLTexture, to target: MTLTexture) -> Bool {
        // The command buffer is autoreleased and holds the surface's texture
        // (and so the surface): drain it here, on the receive task, not
        // whenever that thread's pool happens to drain.
        autoreleasepool {
            guard let metal, let commandBuffer = metal.commandQueue.makeCommandBuffer(),
                  let encoder = commandBuffer.makeBlitCommandEncoder() else { return false }
            for rect in rects where !rect.isEmpty {
                let origin = MTLOrigin(x: rect.x, y: rect.y, z: 0)
                encoder.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: origin,
                             sourceSize: MTLSize(width: rect.width, height: rect.height, depth: 1),
                             to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: origin)
            }
            encoder.endEncoding()
            noteGPUWork()
            commandBuffer.commit()
            // The decoder resumes when this handler returns: the GPU must have
            // read the surface by then.
            commandBuffer.waitUntilCompleted()
            return commandBuffer.status == .completed
        }
    }

    /// `stride`: the framebuffer's row stride (width * 4), captured with the
    /// framebuffer's size under the lock.
    private func upload(_ rects: [VNCPixelRect], from framebuffer: any RemoteFrameSurface, stride: Int,
                        to target: MTLTexture) {
        framebuffer.withReadAccess { base in
            for rect in rects where !rect.isEmpty {
                let bytes = base.advanced(by: rect.y * stride + rect.x * 4)
                target.replace(region: MTLRegionMake2D(rect.x, rect.y, rect.width, rect.height),
                               mipmapLevel: 0, withBytes: bytes, bytesPerRow: stride)
            }
        }
    }

    /// Wrap the IOSurface while the backend holds it steady. In the
    /// background, with plain memory or if Core Image fails, scale the
    /// same top-down BGRA pixels on the CPU.
    private func makeSnapshotImage(from framebuffer: any RemoteFrameSurface, gpu: Bool,
                                   colourSpace: CGColorSpace) -> CGImage? {
        framebuffer.withReadAccess { base in
            let width = framebuffer.pixelWidth
            let height = framebuffer.pixelHeight
            if gpu, let surface = framebuffer.ioSurface {
                let image = CIImage(ioSurface: surface, options: [.colorSpace: colourSpace])
                if let rendered = render(image, size: CGSize(width: width, height: height), colourSpace: colourSpace) {
                    return rendered
                }
            }
            return Self.cpuDownscale(bytes: base, width: width, height: height, bytesPerRow: width * 4,
                                     colourSpace: colourSpace)
        }
    }

    private func render(_ image: CIImage, size: CGSize, colourSpace: CGColorSpace) -> CGImage? {
        guard let context = metal?.ciContext ?? fallbackCIContext else { return nil }
        let scale = min(1, Self.snapshotMaxEdge / max(size.width, max(size.height, 1)))
        let scaled = scale < 1 ? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : image
        noteGPUWork()
        // CoreImage's intermediates (and what they hold: the surface or the
        // presentation texture) go when this returns.
        return autoreleasepool {
            context.createCGImage(scaled, from: scaled.extent, format: .RGBA8, colorSpace: colourSpace)
        }
    }

    /// BGRA rows (top-down) scaled to at most `snapshotMaxEdge` on the CPU,
    /// with CoreGraphics: no GPU, for the background.
    static func cpuDownscale(bytes: UnsafeRawPointer, width: Int, height: Int, bytesPerRow: Int,
                             colourSpace: CGColorSpace = plainColourSpace) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, snapshotMaxEdge / CGFloat(max(width, height)))
        let outWidth = max(1, Int((CGFloat(width) * scale).rounded()))
        let outHeight = max(1, Int((CGFloat(height) * scale).rounded()))
        // B, G, R, A in memory = a little-endian 32-bit xRGB pixel.
        let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        // No copy: the bytes outlive the synchronous draw below.
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: bytesPerRow * height,
                                            releaseData: { _, _, _ in }),
              let source = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: bytesPerRow, space: colourSpace,
                                   bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider,
                                   decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let context = CGContext(data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colourSpace, bitmapInfo: bitmapInfo) else { return nil }
        context.interpolationQuality = .medium
        context.draw(source, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
        return context.makeImage()
    }

    // MARK: Present (main thread)

    /// Hands a new display link (a canvas that just came on screen) the
    /// frame already copied, so a still remote screen is not blank until it
    /// next changes.
    func requestRedisplay() {
        withLock {
            if presentationTexture != nil || fallbackImage != nil { frameReady = true }
        }
    }

    /// Called from any thread when a frame becomes ready while the consumer
    /// had gone idle (see `consumerWillIdle`). Set by the canvas.
    func setFrameReadyHandler(_ handler: (() -> Void)?) {
        withLock { frameReadyHandler = handler }
    }

    /// The display link wants to pause: true if it may (nothing is waiting).
    /// The next ready frame then calls the frame-ready handler once.
    func consumerWillIdle() -> Bool {
        withLock {
            #if MESHYY
            if videoIsNewest {
                consumerIdle = !video.hasWork
                return consumerIdle
            }
            #endif
            guard !frameReady, !writing else { return false }
            consumerIdle = true
            return true
        }
    }

    /// A display-link tick: put the newest copied frame into the layer's next
    /// drawable. Never waits for the decoder: while a copy is in progress the
    /// tick is skipped.
    @MainActor
    func present(in layer: CAMetalLayer) -> PresentResult {
        lock.lock()
        guard frameReady else {
            lock.unlock()
            return .nothingNew
        }
        guard !writing else {
            lock.unlock()
            return .busy
        }
        if let image = fallbackImage {
            markFramePresented()
            lock.unlock()
            return .image(image)
        }
        guard let texture = presentationTexture, let metal else {
            frameReady = false
            lock.unlock()
            return .nothingNew
        }
        // The display link is paused in the background; a tick that slips in
        // at the transition must not submit GPU work.
        guard gpuAllowed else {
            lock.unlock()
            return .busy
        }
        let colourSpace = presentationColourSpace
        lock.unlock()

        let size = CGSize(width: texture.width, height: texture.height)
        if layer.drawableSize != size { layer.drawableSize = size }
        if layer.colorspace != colourSpace { layer.colorspace = colourSpace }
        // Outside the lock: this can block until a drawable is free.
        guard let drawable = layer.nextDrawable(),
              drawable.texture.width == texture.width, drawable.texture.height == texture.height else { return .busy }

        lock.lock()
        // A copy may have started (and replaced the texture) meanwhile.
        guard frameReady, !writing, gpuAllowed, presentationTexture === texture,
              let commandBuffer = metal.commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeBlitCommandEncoder() else {
            lock.unlock()
            return .busy
        }
        encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                     sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                     to: drawable.texture, destinationSlice: 0, destinationLevel: 0,
                     destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        encoder.endEncoding()
        #if MESHYY
        // The turn from video back to the surface: the drawable goes out with
        // the transaction that uncovers its layer (below).
        let withTransaction = layer.presentsWithTransaction
        if !withTransaction { commandBuffer.present(drawable) }
        #else
        commandBuffer.present(drawable)
        #endif
        // Counted under the lock before the commit, so a copy that starts
        // after this waits for it before overwriting the texture.
        presentsInFlight += 1
        commandBuffer.addCompletedHandler { [weak self] buffer in
            self?.presentDidComplete(failed: buffer.status == .error)
        }
        noteGPUWork()
        commandBuffer.commit()
        markFramePresented()
        lock.unlock()
        #if MESHYY
        if withTransaction {
            commandBuffer.waitUntilScheduled()
            drawable.present()
        }
        #endif
        return .presented(size)
    }

    /// Under the renderer lock, like publication of the frame marker.
    /// After unlocking, a new update could replace the marker before the
    /// collector counts the frame we just presented.
    private func markFramePresented() {
        frameReady = false
        #if MESHYY
        telemetry?.recordPresentedFrame()
        #endif
    }

    /// A present's command buffer completed (on a Metal thread). `failed`:
    /// the GPU refused it (the app was going to the background), so the
    /// frame never reached the screen: the next tick presents it again.
    private func presentDidComplete(failed: Bool) {
        lock.lock()
        presentsInFlight -= 1
        var wake: (() -> Void)?
        if failed {
            frameReady = true
            if consumerIdle {
                wake = frameReadyHandler
                consumerIdle = false
            }
        }
        lock.broadcast()
        lock.unlock()
        wake?()
    }

    #if MESHYY
    // MARK: Video

    /// Whether the screen shows video now, and not the surface.
    var showsVideo: Bool { withLock { videoIsNewest } }

    /// Not in the background, where there is no GPU: a session that comes
    /// back to the front offers video again.
    var canShowVideo: Bool {
        guard metal != nil, withLock({ gpuAllowed && !isClosed }) else { return false }
        return VNCVideoPainter.shared != nil
    }

    func videoPictureDidArrive(_ picture: RemoteVideoPicture, source: AnyObject) {
        lock.lock()
        guard source === activeSource, !isClosed else {
            lock.unlock()
            return
        }
        videoRunning = true
        videoIsNewest = true
        let dropped = video.add(picture, screen: CGSize(width: framebufferWidth, height: framebufferHeight))
        let telemetry = self.telemetry
        let snapshot = snapshotsWanted ? snapshotThrottle.decide(force: false) : nil
        let wake = consumerIdle ? frameReadyHandler : nil
        consumerIdle = false
        lock.unlock()

        telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(decoded: 1, dropped: dropped))
        wake?()
        // Never here: the next picture waits for this call.
        switch snapshot {
        case .emit: scheduleAfter(0) { [weak self] in self?.deliverSnapshotFromPresentation() }
        case .suppressed(let trailingAfter?): scheduleTrailingSnapshot(after: trailingAfter)
        case .suppressed(nil), nil: break
        }
    }

    /// The last picture stays until the next whole update is copied.
    func videoDidEnd(source: AnyObject) {
        withLock {
            if source === activeSource { videoRunning = false }
        }
    }

    /// A refresh of the display begins while video shows.
    func videoRefreshBegins() {
        video.refreshBegins()
    }

    /// `VNCVideoPresenter.present`, unless the app may not use the GPU.
    @MainActor
    func presentVideo(in view: VNCVideoLayerView, for refresh: VNCVideoRefresh?, shownAt: VNCVideoPlace?,
                      placing: (CGSize) -> VNCVideoPlace) -> VNCVideoPresenter.Outcome {
        let (allowed, telemetry) = withLock { (gpuAllowed, self.telemetry) }
        guard allowed else { return .busy }
        let outcome = video.present(in: view, for: refresh, shownAt: shownAt, placing: placing, telemetry: telemetry)
        if case .drawn = outcome { noteGPUWork() }
        return outcome
    }

    /// The canvas has left the screen, and its video layer is gone.
    func videoScreenWentAway() {
        let dropped = video.screenWentAway()
        frameTelemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(dropped: dropped))
    }

    private func wakeConsumer() {
        let wake = withLock { () -> (() -> Void)? in
            defer { consumerIdle = false }
            return consumerIdle ? frameReadyHandler : nil
        }
        wake?()
    }
    #endif

    // MARK: PiP snapshots

    /// PiP is bound (the session's `pipInvalidate` is set) and reads
    /// `lastFrame`. Off: no snapshot is rendered at all.
    func setSnapshotsWanted(_ wanted: Bool) {
        withLock { snapshotsWanted = wanted }
    }

    /// The current frame as a downscaled image, rendered now from the
    /// presentation texture (main thread, when PiP binds). Counts towards the
    /// snapshot rate. Nil before the first frame.
    @MainActor
    func snapshotNow() -> CGImage? {
        guard let image = snapshotFromPresentation(maxWait: 0.05) else { return nil }
        withLock { _ = snapshotThrottle.decide(force: true) }
        return image
    }

    private func scheduleTrailingSnapshot(after delay: TimeInterval) {
        scheduleAfter(delay + Self.trailingGrace) { [weak self] in self?.runTrailingSnapshot() }
    }

    private func runTrailingSnapshot() {
        // Always through the gate, even with PiP unbound: it is the only
        // place the throttle learns the scheduled pass has run. Skipped, it
        // would wait for this pass for good and never schedule another, so
        // after PiP bound again a burst's last update would never arrive.
        // Unbound, a pass that may emit renders nothing.
        let (decision, wanted) = withLock { (snapshotThrottle.trailingGate(), snapshotsWanted) }
        switch decision {
        case .emit:
            if wanted { deliverSnapshotFromPresentation() }
        case .retry(let delay):
            scheduleTrailingSnapshot(after: delay)
        case .skip:
            break
        }
    }

    private func deliverSnapshotFromPresentation() {
        guard let image = snapshotFromPresentation(maxWait: 1) else { return }
        deliverSnapshot(image, size: withLock { CGSize(width: framebufferWidth, height: framebufferHeight) })
    }

    /// Renders the presentation texture (consistent between copies: a copy
    /// waits while there are `snapshotReaders`, and this waits up to
    /// `maxWait` while a copy is `writing`). Without the GPU only a shared
    /// texture can be read: the CPU path's, which the background uses, and
    /// every path's while PiP wants snapshots.
    private func snapshotFromPresentation(maxWait: TimeInterval) -> CGImage? {
        #if MESHYY
        if let picture = withLock({ videoIsNewest ? video.newest : nil }) {
            return VNCVideoStill.make(from: picture.picture, shape: picture.screen)
        }
        #endif
        lock.lock()
        let deadline = Date(timeIntervalSinceNow: maxWait)
        while writing {
            if !lock.wait(until: deadline) { break }
        }
        if writing {
            lock.unlock()
            return nil
        }
        if let image = fallbackImage {
            lock.unlock()
            return image
        }
        let gpu = gpuAllowed
        let colourSpace = presentationColourSpace
        guard let texture = presentationTexture, gpu || texture.storageMode == .shared else {
            lock.unlock()
            return nil
        }
        snapshotReaders += 1
        lock.unlock()
        defer {
            lock.lock()
            snapshotReaders -= 1
            lock.broadcast()
            lock.unlock()
        }
        guard gpu else {
            let bytesPerRow = texture.width * 4
            var bytes = [UInt8](repeating: 0, count: bytesPerRow * texture.height)
            return bytes.withUnsafeMutableBytes { raw -> CGImage? in
                guard let base = raw.baseAddress else { return nil }
                texture.getBytes(base, bytesPerRow: bytesPerRow,
                                 from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
                return Self.cpuDownscale(bytes: base, width: texture.width, height: texture.height,
                                         bytesPerRow: bytesPerRow, colourSpace: colourSpace)
            }
        }
        // CoreImage's y axis points up; row 0 of a Metal texture is the top.
        guard let image = CIImage(mtlTexture: texture, options: [.colorSpace: colourSpace])?
            .oriented(.downMirrored) else { return nil }
        return render(image, size: CGSize(width: texture.width, height: texture.height), colourSpace: colourSpace)
    }

    private func deliverSnapshot(_ image: CGImage, size: CGSize) {
        guard snapshotDelivery.submit(image, size: size) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            while let frame = self.snapshotDelivery.take() {
                self.onSnapshot?(frame.image, frame.size)
            }
        }
    }
}

#if DEBUG
extension VNCFramebufferRenderer {
    /// Tests: what the renderer holds right now.
    struct DebugState {
        var copyPath: VNCFramebufferCopyPath
        var dirty: VNCDirtyRegion
        var needsFullCopy: Bool
        var hasSurfaceTexture: Bool
        var presentationTexture: MTLTexture?
        var frameReady: Bool
        var framebufferWidth: Int
        var framebufferHeight: Int
        var presentsInFlight: Int
        /// Command buffers committed plus Core Image renders, since init.
        var gpuWork: Int
    }

    var debugState: DebugState {
        withLock {
            DebugState(copyPath: copyPath, dirty: dirty, needsFullCopy: needsFullCopy,
                       hasSurfaceTexture: surfaceTexture != nil, presentationTexture: presentationTexture,
                       frameReady: frameReady, framebufferWidth: framebufferWidth,
                       framebufferHeight: framebufferHeight, presentsInFlight: presentsInFlight,
                       gpuWork: gpuWorkCount.value)
        }
    }
}

/// A lock-guarded count, for tests.
final class VNCDebugCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        count += 1
    }
}
#endif
