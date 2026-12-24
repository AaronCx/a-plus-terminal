// Beta-only (`MESHYY`), like PlusARD: no other backend sends video.
#if MESHYY
import Metal
import QuartzCore
import RemoteCore
import UIKit

/// A refresh of the display that video may draw for.
struct VNCVideoRefresh {
    /// The display link's: when it began.
    var timestamp: CFTimeInterval
    /// When what is drawn for it comes on the glass. Nil: not known.
    var target: CFTimeInterval?

    /// How long it lasts at the link's rate now.
    var duration: TimeInterval { target.map { $0 - timestamp } ?? 1.0 / 60 }
}

/// Where the canvas shows a picture.
struct VNCVideoPlace: Equatable {
    /// The size of the remote screen the picture is one of.
    var screen: CGSize
    /// That screen's place, in the coordinates of the canvas's zooming view.
    var fitted: CGRect
    /// What the video layer covers, in the same coordinates.
    var frame: CGRect
    /// What is drawn into the layer.
    var placement: VNCVideoPlacement
}

/// Which of a video layer's drawables are in use, so that nobody ever asks
/// for one that is not free: `nextDrawable()` keeps the main thread waiting
/// until one is.
///
/// A drawable is in use from the moment it is taken until another one has its
/// place on the glass. That the GPU is done with it says nothing: it may wait
/// for its refresh. The glass is asked instead, each time (the drawable's
/// presented handler). One it skipped is free at the next refresh.
///
/// One exception, for the drawing of a refresh. An iPhone's glass takes two
/// refreshes and a millisecond, so the one on it leaves just after the tick
/// that needs it. It is then taken as free, and `nextDrawable()` waits for
/// that moment: 0.7 ms. Drawn after it instead, a picture on a canvas that
/// moves goes out with a second transaction in its refresh. The glass takes
/// that a refresh later, and every third picture was lost.
///
/// Its own lock: the glass answers on a thread of Metal's.
final class VNCVideoDrawables: @unchecked Sendable {
    static let count = 3
    /// The layer itself waits no longer than this for a drawable. One that
    /// nobody has heard of for so long is taken as free: video that stands
    /// still for good would be worse than one wait.
    private static let longestSilence: TimeInterval = 1
    /// The one on the glass is taken as free when the next one is expected
    /// there no further from now than this.
    private static let shortWait: TimeInterval = 0.004
    /// A drawing handed over later than this after its refresh began may come
    /// on the glass a refresh later than the others. Up to here an iPhone
    /// showed every one in time, 1,800 of them, also when the layer moved.
    private static let onTime: TimeInterval = 0.008
    /// Until after this time a skipped drawable is not taken as free. Less
    /// than a refresh: it has to be over when the next one draws.
    private static let skipLasts: TimeInterval = 1.0 / 120

    private let lock = NSLock()
    private var last = 0
    /// Taken, and on their way: when each was taken, and when the refresh
    /// began that it was drawn for. Nil: nobody knows when that one comes.
    private var out: [Int: (taken: TimeInterval, refresh: TimeInterval?)] = [:]
    /// From the beginning of a refresh until what was drawn for it is on the
    /// glass, the last time.
    private var way: TimeInterval?
    /// The layer had none for its whole second: not asked again before this,
    /// unless the glass says something.
    private var silentUntil: TimeInterval = 0
    /// Skipped, and free again at these times.
    private var skipped: [TimeInterval] = []
    private var hasOneOnGlass = false
    private var top: (number: Int, time: CFTimeInterval) = (0, 0)
    private var isWanted = false
    private var returned: (@Sendable () -> Void)?

    /// Called on any thread when a drawable has come back after `take` found
    /// none.
    func setReturnHandler(_ handler: (@Sendable () -> Void)?) {
        lock.lock()
        defer { lock.unlock() }
        returned = handler
    }

    /// A number for the next drawable, or nil when none is free. `refresh`:
    /// when the one began that it is for. Nil: between two.
    func take(at now: TimeInterval, for refresh: TimeInterval? = nil) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        out = out.filter { now - $0.value.taken < Self.longestSilence }
        skipped.removeAll { $0 <= now }
        let staysOnGlass = hasOneOnGlass && !(refresh != nil && nextIsDue(at: now))
        guard now >= silentUntil, out.count + skipped.count + (staysOnGlass ? 1 : 0) < Self.count else {
            isWanted = true
            return nil
        }
        isWanted = false
        last += 1
        out[last] = (now, refresh)
        return last
    }

    /// The drawing is on its way. A late one says nothing about when it or
    /// another comes on the glass.
    func wasHandedOver(_ number: Int, at now: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        if let refresh = out[number]?.refresh, now - refresh > Self.onTime { out[number]?.refresh = nil }
    }

    /// The layer had no drawable for this one after all. Its number stays
    /// taken for a while. If the layer waited its whole second for one, the
    /// glass has stopped.
    func wasRefused(_ number: Int, askedAt: TimeInterval, at now: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        way = nil
        if now - askedAt > Self.longestSilence / 2 { silentUntil = now + Self.longestSilence }
    }

    /// Under the lock: the next one comes on the glass about now. One that is
    /// late may be late for long.
    private func nextIsDue(at now: TimeInterval) -> Bool {
        guard let way, let next = out.min(by: { $0.key < $1.key })?.value.refresh else { return false }
        return abs(next + way - now) <= Self.shortWait
    }

    /// It will never come on the glass: it was not used, or its drawing
    /// failed.
    func giveBack(_ number: Int) {
        lock.lock()
        defer { lock.unlock() }
        out[number] = nil
    }

    /// The glass has shown it (`time`), or skipped it (0). True when it now
    /// covers one that was drawn after it: two ways lead to the glass, with
    /// the layers' transaction and without, and one may overtake the other.
    func wasPresented(_ number: Int, time: CFTimeInterval, at now: TimeInterval) -> Bool {
        lock.lock()
        if time > 0, let refresh = out[number]?.refresh { way = time - refresh }
        silentUntil = 0
        out[number] = nil
        hasOneOnGlass = true
        var coversNewer = false
        if time == 0 {
            skipped.append(now + Self.skipLasts)
        } else if time > top.time {
            coversNewer = number < top.number
            top = (number, time)
        }
        let wake = isWanted ? returned : nil
        isWanted = false
        lock.unlock()
        wake?()
        return coversNewer
    }
}

#if targetEnvironment(simulator)
/// The simulator's drawables do not say when they were on the glass. One that
/// a test makes does.
protocol VNCVideoToldDrawable: AnyObject {
    var presentedTime: CFTimeInterval { get }
    func addPresentedHandler(_ block: @escaping MTLDrawablePresentedHandler)
}
#endif

/// Holds a video stream's pictures between the backend and the glass, and
/// draws them. `VNCFramebufferRenderer` owns it: it decides whose pictures
/// count, and whether the screen shows video or a surface.
///
/// A picture is held while it waits for its refresh (`VNCVideoPacer`: nine at
/// most, and no more than its `room`), while it is the one on the screen,
/// because a pinch draws it again at another size, and until the GPU is done
/// with it. Nothing ever waits for a picture here, so unlike the surface path
/// no lock is held while something is drawn. While nobody looks, only the
/// newest is held.
///
/// Threads: pictures come on any thread, drawing is the main thread's, Metal
/// reports on its own. The renderer calls this under its own lock, so nothing
/// here calls the renderer while holding this one.
final class VNCVideoPresenter: @unchecked Sendable {
    enum Outcome: Equatable {
        /// Nothing new to show, and the picture on the screen is right.
        case nothingNew
        /// There is something to draw, and it cannot be drawn now.
        case busy
        case drawn(VNCVideoPlace)
    }

    /// A picture, and the size of the surface it takes the place of: the
    /// shape it is shown in, also when the screen has got another one since.
    struct Picture {
        let picture: RemoteVideoPicture
        let screen: CGSize
        fileprivate let fate = Fate()
    }

    /// What becomes of a picture, which can be drawn more than once and is
    /// counted once: as shown when any of its drawings was on the glass, as
    /// dropped when a newer one has its place and none of them ever was.
    /// Guarded by the presenter's lock.
    fileprivate final class Fate {
        var drawingsOut = 0
        var isReplaced = false
        var isCounted = false
    }

    private final class Drawing: @unchecked Sendable {
        let number: Int
        let fate: Fate
        let arrivedAt: TimeInterval
        var isOver = false
        /// It was handed to the glass, which will say what became of it.
        var isOut = false

        init(number: Int, fate: Fate, arrivedAt: TimeInterval) {
            self.number = number
            self.fate = fate
            self.arrivedAt = arrivedAt
        }
    }

    /// How long before its refresh a drawing may go out: enough for the two
    /// clocks' rounding, less than any refresh is long.
    private static let presentMargin: CFTimeInterval = 0.002

    private let metal: VNCMetalContext?
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var pacer = VNCVideoPacer<Picture>()
    private var shown: Picture?
    /// What is on the screen has to be drawn again: the GPU refused it, an
    /// older drawing came out on top, or the layer it was in is gone.
    private var needsDrawing = false
    /// A canvas shows video. Without one only the newest picture is held.
    private var isOnScreen = true
    /// Counts `removeAll()`: a drawing that began before one must not put its
    /// picture back afterwards.
    private var era = 0

    /// Called on any thread when the picture on the screen has to be drawn
    /// again. Set once, by the renderer.
    var onNeedsDrawing: (@Sendable () -> Void)?

    init(metal: VNCMetalContext?, clock: @escaping () -> TimeInterval) {
        self.metal = metal
        self.clock = clock
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: Pictures

    /// Returns how many pictures were let go for it.
    func add(_ picture: RemoteVideoPicture, screen: CGSize) -> Int {
        withLock {
            // A source that never had a surface: the picture's own shape.
            let size = CGSize(width: picture.pixelWidth, height: picture.pixelHeight)
            let waiting = Picture(picture: picture, screen: screen == .zero ? size : screen)
            if isOnScreen {
                // Three bytes for each pixel: one of brightness, two of colour.
                return pacer.add(waiting, hostTime: picture.hostTime,
                                 byteCount: picture.pixelWidth * picture.pixelHeight * 3, at: clock())
            }
            needsDrawing = true
            return replaceShown(with: waiting)
        }
    }

    /// The last picture that came: what a still is made from.
    var newest: Picture? {
        withLock { pacer.waiting.last?.picture ?? shown }
    }

    /// Whether a refresh would draw something, this one or a later one: a
    /// picture that waits for its time needs the refreshes to go on.
    var hasWork: Bool {
        withLock { !pacer.waiting.isEmpty || (needsDrawing && shown != nil) }
    }

    func setNeedsDrawing() {
        withLock { needsDrawing = true }
    }

    /// Lets go of every picture but those the GPU still reads.
    func removeAll() {
        withLock {
            pacer.removeAll()
            _ = replaceShown(with: nil)
            needsDrawing = false
            era += 1
        }
    }

    /// The canvas has left the screen, or the app went to the background.
    /// Returns how many pictures were let go for the newest, which stays for
    /// the pop-out and for the way back.
    func screenWentAway() -> Int {
        withLock {
            isOnScreen = false
            needsDrawing = true
            guard let newest = pacer.waiting.last?.picture else { return 0 }
            let dropped = pacer.waiting.count - 1 + replaceShown(with: newest)
            pacer.removeAll()
            return dropped
        }
    }

    /// Under the lock. Returns 1 when the picture before was never seen.
    private func replaceShown(with next: Picture?) -> Int {
        let old = shown
        shown = next
        guard let old else { return 0 }
        old.fate.isReplaced = true
        return countAsDropped(old.fate)
    }

    /// Under the lock: 1 once it is certain that a picture was not and will
    /// not be on the glass.
    private func countAsDropped(_ fate: Fate) -> Int {
        guard fate.isReplaced, fate.drawingsOut == 0, !fate.isCounted else { return 0 }
        fate.isCounted = true
        return 1
    }

    // MARK: Drawing

    /// A refresh of the display begins, whether or not something is drawn for
    /// it.
    func refreshBegins() {
        withLock { pacer.refreshBegins() }
    }

    /// Draws into the next drawable of `view`, if one is free or, for a
    /// refresh, about to be: that is the only one this waits for.
    ///
    /// `refresh`: the refresh whose turn it is, so the next picture may go
    /// out. Without it only the picture on the screen is drawn, again.
    /// `shownAt`: where that one is. It is drawn again when its place has
    /// changed (`placing`: where a picture of a screen of this size belongs),
    /// and then goes out with the transaction in which the layer moves. A
    /// steady picture goes out at its refresh and not at an earlier one,
    /// which a 120 Hz screen has.
    @MainActor
    func present(in view: VNCVideoLayerView, for refresh: VNCVideoRefresh?, shownAt: VNCVideoPlace?,
                 placing: (CGSize) -> VNCVideoPlace, telemetry: VNCFrameTelemetry?) -> Outcome {
        lock.lock()
        isOnScreen = true
        let era = self.era
        let again = shown
        let mustDraw = needsDrawing
        // Not every picture that waits is for this refresh. No drawable is
        // asked for before one is.
        let hasNew = refresh.map { pacer.isDue(at: $0.timestamp, refresh: $0.duration) } ?? false
        lock.unlock()
        if !hasNew {
            guard let again, mustDraw || placing(again.screen) != shownAt else { return .nothingNew }
        }
        guard let painter = VNCVideoPainter.shared,
              let number = view.drawables.take(at: clock(), for: refresh?.timestamp) else { return .busy }

        var choice = VNCVideoPacer<Picture>.Choice()
        if hasNew, let refresh {
            let pace: VNCVideoPace?
            (choice, pace) = withLock { (pacer.take(at: refresh.timestamp, refresh: refresh.duration), pacer.pace) }
            if let pace { telemetry?.recordVideoPace(pace) }
        }
        telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(dropped: choice.dropped, doubled: choice.doubled))
        let next = choice.next?.picture ?? again
        let place = next.map { placing($0.screen) }
        let askedAt = clock()
        guard let next, let place,
              let drawable = view.nextDrawable(for: place.placement, withTransaction: place != shownAt),
              let commands = metal?.commandQueue.makeCommandBuffer() else {
            view.drawables.wasRefused(number, askedAt: askedAt, at: clock())
            if let next = choice.next {
                let dropped = withLock { era == self.era ? pacer.putBack(next) : 0 }
                telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(dropped: dropped))
            }
            return .busy
        }
        guard painter.draw(next.picture, at: place.placement, into: drawable.texture, with: commands) else {
            // Metal cannot read it, and will not at the next refresh either.
            view.drawables.giveBack(number)
            telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(dropped: choice.next == nil ? 0 : 1))
            return .nothingNew
        }

        let drawing = Drawing(number: number, fate: next.fate, arrivedAt: next.picture.arrivalTime)
        let dropped = withLock { () -> Int in
            next.fate.drawingsOut += 1
            guard era == self.era else {
                next.fate.isReplaced = true
                return 0
            }
            needsDrawing = false
            return choice.next == nil ? 0 : replaceShown(with: next)
        }
        telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(dropped: dropped))
        let drawables = view.drawables
        whenPresented(drawable, or: commands) { [weak self] time in
            self?.wasPresented(drawing, time: time, from: drawables, telemetry: telemetry)
        }
        commands.addCompletedHandler { [weak self] commands in
            if commands.status == .error { self?.hasFailed(drawing, from: drawables, telemetry: telemetry) }
        }
        if place != shownAt {
            commands.commit()
            commands.waitUntilScheduled()
            withLock { drawing.isOut = true }
            drawable.present()
        } else {
            nonisolated(unsafe) let drawable = drawable
            let time = refresh?.target.map { $0 - Self.presentMargin }
            commands.addScheduledHandler { [weak self] _ in
                self?.withLock { drawing.isOut = true }
                if let time { drawable.present(at: time) } else { drawable.present() }
            }
            commands.commit()
        }
        drawables.wasHandedOver(number, at: clock())
        return .drawn(place)
    }

    /// Calls `body` once with the moment the drawable came on the glass, or 0
    /// when it never did. The simulator does not tell: there it is the end of
    /// the GPU's work.
    private func whenPresented(_ drawable: CAMetalDrawable, or commands: MTLCommandBuffer,
                               _ body: @escaping @Sendable (CFTimeInterval) -> Void) {
        #if targetEnvironment(simulator)
        if let drawable = drawable as? VNCVideoToldDrawable {
            drawable.addPresentedHandler { [weak drawable] _ in body(drawable?.presentedTime ?? 0) }
        } else {
            nonisolated(unsafe) let clock = self.clock
            commands.addCompletedHandler { _ in body(clock()) }
        }
        #else
        drawable.addPresentedHandler { body($0.presentedTime) }
        #endif
    }

    /// Counts a picture as shown at the moment it is on the glass, which is
    /// also when its age is known.
    private func wasPresented(_ drawing: Drawing, time: CFTimeInterval, from drawables: VNCVideoDrawables,
                              telemetry: VNCFrameTelemetry?) {
        end(drawing, at: time, telemetry: telemetry)
        if drawables.wasPresented(drawing.number, time: time, at: clock()) { drawAgain() }
    }

    /// The GPU refused the drawing: the app was on its way to the background.
    private func hasFailed(_ drawing: Drawing, from drawables: VNCVideoDrawables, telemetry: VNCFrameTelemetry?) {
        if withLock({ !drawing.isOut }) { drawables.giveBack(drawing.number) }
        end(drawing, at: 0, telemetry: telemetry)
        drawAgain()
    }

    /// One drawing is over: it was on the glass at `time`, or never (0).
    private func end(_ drawing: Drawing, at time: CFTimeInterval, telemetry: VNCFrameTelemetry?) {
        let (shown, dropped) = withLock { () -> (Int, Int) in
            guard !drawing.isOver else { return (0, 0) }
            drawing.isOver = true
            drawing.fate.drawingsOut -= 1
            guard time > 0, !drawing.fate.isCounted else { return (0, countAsDropped(drawing.fate)) }
            drawing.fate.isCounted = true
            return (1, 0)
        }
        telemetry?.recordVideo(VNCFrameTelemetry.VideoCounts(shown: shown, dropped: dropped),
                               age: shown > 0 ? time - drawing.arrivedAt : nil)
    }

    private func drawAgain() {
        setNeedsDrawing()
        onNeedsDrawing?()
    }
}

/// The video's own layer. What is drawn into it has exactly as many pixels as
/// it covers on the glass, so Core Animation does not scale it.
final class VNCVideoLayerView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    // swiftlint:disable:next force_cast
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
    let drawables = VNCVideoDrawables()

    convenience init(device: MTLDevice?) {
        self.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = true
        let layer = metalLayer
        layer.device = device
        layer.pixelFormat = VNCVideoPainter.pixelFormat
        layer.framebufferOnly = true
        layer.maximumDrawableCount = VNCVideoDrawables.count
        layer.isOpaque = true
        layer.colorspace = VNCVideoPainter.colourSpace
    }

    /// A drawable of the placement's size. Only after `drawables.take`, which
    /// knows that one is free, or about to be.
    fileprivate func nextDrawable(for placement: VNCVideoPlacement, withTransaction: Bool) -> CAMetalDrawable? {
        guard !placement.isEmpty else { return nil }
        let layer = metalLayer
        let size = CGSize(width: placement.paneWidth, height: placement.paneHeight)
        if layer.drawableSize != size { layer.drawableSize = size }
        layer.presentsWithTransaction = withTransaction
        return layer.nextDrawable()
    }
}
#endif
