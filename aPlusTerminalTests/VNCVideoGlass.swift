#if MESHYY
import Metal
import ObjectiveC
import QuartzCore
import XCTest
@testable import aPlusTerminal

// What video needs to be tested without a screen: a layer whose drawables and
// refreshes the test decides, and a GPU that finishes, or fails, when told.

// MARK: - The glass

/// The drawables of one layer and the screen they go to. A drawable is in use
/// from the moment it is taken until another one has taken its place on the
/// glass, or until the refresh that skipped it, as with a real layer.
final class TestGlass: @unchecked Sendable {
    private let lock = NSLock()
    private let device: MTLDevice
    private let maximum: Int
    private var made: [TestDrawable] = []
    private var inUse: Set<Int> = []
    private var queued: [(number: Int, time: CFTimeInterval)] = []
    private var shown: Int?
    private var waitCount = 0
    /// The refresh with which a drawable comes on the glass at the earliest,
    /// by when it was presented and whether with a transaction of its own,
    /// after the tick's turn.
    typealias Way = (_ now: CFTimeInterval, _ inSecondTransaction: Bool) -> CFTimeInterval
    private let way: Way?
    private let clock: RendererTestClock?
    private var coming: CFTimeInterval?
    private var isStopped = false
    private var isTicksTurn = false
    /// What the next drawing takes from its drawable to its presentation.
    private var drawingTakes: CFTimeInterval = 0

    init(device: MTLDevice, maximum: Int = 3, clock: RendererTestClock? = nil, way: Way? = nil) {
        self.device = device
        self.maximum = maximum
        self.way = way
        self.clock = clock
    }

    /// Makes `layer` hand out this glass's drawables from now on.
    func takeOver(_ layer: CAMetalLayer) {
        object_setClass(layer, TestGlassLayer.self)
        objc_setAssociatedObject(layer, &TestGlassLayer.key, self, .OBJC_ASSOCIATION_RETAIN)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Every drawable that was handed out, in order.
    var drawables: [TestDrawable] { withLock { made } }
    var onGlass: TestDrawable? { withLock { shown.map { made[$0] } } }
    /// What was drawn has been handed over: Metal does that on a thread of
    /// its own, and on GitHub's Macs it once took longer than half a second.
    @MainActor
    func handedOver() async throws {
        for _ in 0..<20_000 {
            guard drawables.contains(where: { $0.presentations.isEmpty }) else { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    /// The refresh at `time` begins a moment after the tick: whoever finds no
    /// drawable free waits for it, and for no later one.
    func refreshIsComing(at time: CFTimeInterval) { withLock { coming = time } }
    func ticksTurn(_ isIt: Bool) { withLock { isTicksTurn = isIt } }
    func nextDrawingTakes(_ time: CFTimeInterval) { withLock { drawingTakes = time } }
    /// No refresh comes any more, and nobody is told.
    func stop() { withLock { isStopped = true } }

    /// How often a real layer would have kept the main thread waiting, and
    /// for longer than until a refresh that `refreshIsComing` announced.
    var waits: Int { withLock { waitCount } }
    var inUseCount: Int { withLock { inUse.count } }

    fileprivate func next(for layer: CAMetalLayer) -> TestDrawable? {
        let size = layer.drawableSize
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: layer.pixelFormat, width: Int(size.width), height: Int(size.height), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let maximum = min(self.maximum, layer.maximumDrawableCount)
        let soon = withLock { () -> CFTimeInterval? in
            guard inUse.count >= maximum else { return nil }
            defer { coming = nil }
            return isStopped ? nil : coming
        }
        if let soon {
            if let clock { clock.now = max(clock.now, soon) }
            refresh(at: soon)
        }
        return withLock {
            guard inUse.count < maximum else {
                waitCount += 1
                // So long a real layer waits before it gives up.
                clock?.now += 1
                return nil
            }
            let drawable = TestDrawable(number: made.count, texture: texture, layer: layer, glass: self,
                                        withTransaction: layer.presentsWithTransaction)
            made.append(drawable)
            inUse.insert(drawable.number)
            return drawable
        }
    }

    fileprivate func queue(_ number: Int, at time: CFTimeInterval, withTransaction: Bool) {
        let isSecond = withLock {
            clock?.now += drawingTakes
            drawingTakes = 0
            return withTransaction && !isTicksTurn
        }
        let soonest = clock.flatMap { way?($0.now, isSecond) } ?? 0
        withLock { queued.append((number, max(time, soonest))) }
    }

    /// The display's refresh at `time`: the last drawable that is due goes on
    /// the glass, those before it are skipped, and the one that was there is
    /// free again. `reversed`: the first one queued ends on top, as when two
    /// ways to the screen overtake each other. `tellsTime`: false for a screen
    /// that never says when.
    func refresh(at time: CFTimeInterval, reversed: Bool = false, tellsTime: Bool = true) {
        let told = withLock { () -> [(TestDrawable, CFTimeInterval)] in
            guard !isStopped else { return [] }
            var due = queued.filter { $0.time <= time }.map(\.number)
            queued.removeAll { $0.time <= time }
            guard !due.isEmpty else { return [] }
            if reversed { due.reverse() }
            if let shown { inUse.remove(shown) }
            var told: [(TestDrawable, CFTimeInterval)] = []
            for (index, number) in due.enumerated() {
                let isLast = index == due.count - 1
                if isLast { shown = number } else { inUse.remove(number) }
                // Overtaken: the glass showed the later one first.
                let when = isLast ? time : reversed ? time - 0.001 : 0
                told.append((made[number], tellsTime ? when : 0))
            }
            return told
        }
        for (drawable, when) in told { drawable.tell(when) }
    }
}

/// Without stored properties: it takes the place of a layer that is there.
private final class TestGlassLayer: CAMetalLayer {
    static var key = 0

    override func nextDrawable() -> CAMetalDrawable? {
        (objc_getAssociatedObject(self, &Self.key) as? TestGlass)?.next(for: self)
    }
}

final class TestDrawable: NSObject, CAMetalDrawable, @unchecked Sendable {
    let number: Int
    let texture: MTLTexture
    /// Not held: a test sees whether the layer goes.
    private weak var home: CAMetalLayer?
    var layer: CAMetalLayer { home ?? CAMetalLayer() }
    private weak var glass: TestGlass?
    private let withTransaction: Bool
    private let lock = NSLock()
    private var handlers: [MTLDrawablePresentedHandler] = []
    private var time: CFTimeInterval = 0
    private var asked: [CFTimeInterval?] = []

    init(number: Int, texture: MTLTexture, layer: CAMetalLayer, glass: TestGlass, withTransaction: Bool) {
        self.number = number
        self.texture = texture
        self.home = layer
        self.glass = glass
        self.withTransaction = withTransaction
    }

    /// Each time it was presented, with the time that was asked for.
    var presentations: [CFTimeInterval?] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    var drawableID: Int { number }
    var presentedTime: CFTimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return time
    }

    func present() { present(when: nil) }
    func present(at presentationTime: CFTimeInterval) { present(when: presentationTime) }
    func present(afterMinimumDuration duration: CFTimeInterval) { present(when: nil) }

    private func present(when: CFTimeInterval?) {
        // First: `handedOver` looks at `asked`.
        glass?.queue(number, at: when ?? 0, withTransaction: withTransaction)
        lock.lock()
        asked.append(when)
        lock.unlock()
    }

    func addPresentedHandler(_ block: @escaping MTLDrawablePresentedHandler) {
        lock.lock()
        defer { lock.unlock() }
        handlers.append(block)
    }

    fileprivate func tell(_ when: CFTimeInterval) {
        lock.lock()
        time = when
        let handlers = self.handlers
        self.handlers = []
        lock.unlock()
        for handler in handlers { handler(self) }
    }
}

#if targetEnvironment(simulator)
extension TestDrawable: VNCVideoToldDrawable {}
#endif

// MARK: - The GPU

/// A command queue whose command buffers run as always, but say that they are
/// done when the test says so, and in the way it says.
final class TestCommandQueue: NSObject, @unchecked Sendable {
    private let real: MTLCommandQueue
    private let lock = NSLock()
    private var held: [TestCommandBuffer] = []
    private var holds = false
    private var failures = 0
    private var runningCount = 0

    init(_ real: MTLCommandQueue) { self.real = real }

    /// For `VNCMetalContext`: everything not named here goes to the real one.
    var queue: MTLCommandQueue { unsafeBitCast(self, to: MTLCommandQueue.self) }

    override func forwardingTarget(for aSelector: Selector!) -> Any? { real }
    override func responds(to aSelector: Selector!) -> Bool { super.responds(to: aSelector) || real.responds(to: aSelector) }

    /// Command buffers made from now on do not end until `finish()`.
    func hold() {
        lock.lock()
        defer { lock.unlock() }
        holds = true
    }

    /// The next `count` command buffers that end have failed.
    func failNext(_ count: Int = 1) {
        lock.lock()
        defer { lock.unlock() }
        failures = count
    }

    /// Command buffers that have not ended.
    var running: Int {
        lock.lock()
        defer { lock.unlock() }
        return runningCount
    }

    fileprivate func count(_ change: Int) {
        lock.lock()
        defer { lock.unlock() }
        runningCount += change
    }

    /// The held ones end, in order.
    func finish() {
        lock.lock()
        let ending = held
        held = []
        holds = false
        lock.unlock()
        for buffer in ending { buffer.end() }
    }

    @objc(commandBuffer) func makeCommandBuffer() -> AnyObject? {
        guard let buffer = real.makeCommandBuffer() else { return nil }
        return TestCommandBuffer(buffer, queue: self)
    }

    /// Nil: not now.
    fileprivate func endNow(_ buffer: TestCommandBuffer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if holds { held.append(buffer) }
        return !holds
    }

    fileprivate func takeFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard failures > 0 else { return false }
        failures -= 1
        return true
    }
}

final class TestCommandBuffer: NSObject, @unchecked Sendable {
    private let real: MTLCommandBuffer
    private let queue: TestCommandQueue
    private let lock = NSLock()
    private var handlers: [MTLCommandBufferHandler] = []
    private var failed = false

    init(_ real: MTLCommandBuffer, queue: TestCommandQueue) {
        self.real = real
        self.queue = queue
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? { real }
    override func responds(to aSelector: Selector!) -> Bool { super.responds(to: aSelector) || real.responds(to: aSelector) }

    @objc var status: MTLCommandBufferStatus { failed ? .error : real.status }

    @objc(addCompletedHandler:) func addCompletedHandler(_ block: @escaping MTLCommandBufferHandler) {
        lock.lock()
        defer { lock.unlock() }
        handlers.append(block)
    }

    /// The real one asks more of a drawable than a `TestDrawable` can do.
    @objc(presentDrawable:) func present(_ drawable: MTLDrawable) {
        real.addScheduledHandler { _ in drawable.present() }
    }

    @objc func commit() {
        queue.count(1)
        real.addCompletedHandler { _ in
            if self.queue.endNow(self) { self.end() }
        }
        real.commit()
    }

    fileprivate func end() {
        failed = queue.takeFailure()
        lock.lock()
        let handlers = self.handlers
        self.handlers = []
        lock.unlock()
        for handler in handlers { handler(unsafeBitCast(self, to: MTLCommandBuffer.self)) }
        queue.count(-1)
    }
}
#endif
