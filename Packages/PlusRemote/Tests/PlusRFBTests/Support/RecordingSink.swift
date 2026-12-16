import Foundation
import RemoteCore
@testable import PlusRFB

/// A frame sink that records every call it gets, in order, with what the
/// surface held at each end call, and that a test can hold inside one of
/// them for as long as it likes.
///
/// It keeps the contract of `RemoteFrameSink` as a real one does: it holds
/// the source and the surface weakly, tells surfaces apart by identity, and
/// reads pixels only inside the end call.
///
/// `@unchecked Sendable`: it keeps a surface, which is not `Sendable`, and
/// guards everything with a lock. A test double may.
final class RecordingSink: RemoteFrameSink, @unchecked Sendable {
    enum Call: Equatable, Sendable {
        case attach
        case change(width: Int, height: Int)
        case update(x: Int, y: Int, width: Int, height: Int)
        case end
        case detach
    }

    /// Stops the sink inside one end call.
    final class Gate: Sendable {
        fileprivate let entered = DispatchSemaphore(value: 0)
        fileprivate let letGo = DispatchSemaphore(value: 0)

        /// Waits until the sink is inside the call.
        func waitUntilHeld(seconds: Double = 20) -> Bool {
            let held = entered.wait(timeout: .now() + seconds) == .success
            if held { entered.signal() }
            return held
        }

        var isHeld: Bool {
            guard entered.wait(timeout: .now()) == .success else { return false }
            entered.signal()
            return true
        }

        func open() { letGo.signal() }
    }

    private let lock = NSLock()
    private var calls: [Call] = []
    private var ends = 0
    private var pictures: [[UInt32]] = []
    private var sizes: [RemotePixelSize] = []
    private weak var surface: (any RemoteFrameSurface)?
    private weak var source: AnyObject?
    private var surfaces: [Weak] = []
    private var gates: [Int: Gate] = [:]
    private var heldPictures: [Int: (entered: [UInt32], letGo: [UInt32])] = [:]
    private var detached = false
    private var lateCalls = 0
    private var wrongSources = 0
    private var wrongSurfaces = 0
    private var onMainThread = 0
    private var labels: Set<String> = []

    private struct Weak { weak var object: (any RemoteFrameSurface)? }

    /// Whether the surface's pixels are copied at each end call. Off for a
    /// test that makes thousands of updates.
    let keepsPictures: Bool
    /// Runs inside each end call, with the number of the call from 1.
    private let duringEnd: (@Sendable (Int) -> Void)?

    init(keepsPictures: Bool = true, duringEnd: (@Sendable (Int) -> Void)? = nil) {
        self.keepsPictures = keepsPictures
        self.duringEnd = duringEnd
    }

    private func locked<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: What a test asks for

    /// Holds the end call with this number, counted from 1, until the gate
    /// is opened.
    func holdEnd(_ number: Int) -> Gate {
        let gate = Gate()
        locked { gates[number] = gate }
        return gate
    }

    var recorded: [Call] { locked { calls } }
    /// How many end calls have begun, each counted once its picture, if
    /// one is kept, is in `picturesAtEnd`.
    var endCount: Int { locked { ends } }
    /// The whole surface as it was at each end call.
    var picturesAtEnd: [[UInt32]] { locked { pictures } }
    /// Its size at each end call.
    var sizesAtEnd: [RemotePixelSize] { locked { sizes } }
    /// What the surface held when a held end call began and when it was let
    /// go: the same, if nobody wrote in between.
    func picturesWhileHeld(_ number: Int) -> (entered: [UInt32], letGo: [UInt32])? { locked { heldPictures[number] } }
    /// Frame calls that began after `detach` had returned.
    var callsAfterDetach: Int { locked { lateCalls } }
    /// Calls with another source than the one that was attached, or about
    /// another surface than the one last announced.
    var foreignCalls: Int { locked { wrongSources + wrongSurfaces } }
    var callsOnTheMainThread: Int { locked { onMainThread } }
    /// The queues the frame calls were made on.
    var queueLabels: Set<String> { locked { labels } }
    /// Surfaces that were announced and still exist.
    var livingSurfaces: Int { locked { surfaces.filter { $0.object != nil }.count } }

    // MARK: RemoteFrameSink

    func attach(source: AnyObject) {
        locked {
            self.source = source
            detached = false
            calls.append(.attach)
        }
    }

    func framebufferDidChange(_ surface: any RemoteFrameSurface, source: AnyObject) {
        locked {
            note(.change(width: surface.pixelWidth, height: surface.pixelHeight), source)
            self.surface = surface
            surfaces.append(Weak(object: surface))
        }
    }

    func framebufferDidUpdate(_ surface: any RemoteFrameSurface, x: Int, y: Int, width: Int, height: Int,
                              source: AnyObject) {
        locked {
            note(.update(x: x, y: y, width: width, height: height), source)
            if surface !== self.surface { wrongSurfaces += 1 }
        }
    }

    func framebufferUpdateDidEnd(source: AnyObject) {
        let (number, gate, surface): (Int, Gate?, (any RemoteFrameSurface)?) = locked {
            note(.end, source)
            return (ends + 1, gates[ends + 1], self.surface)
        }
        var picture: [UInt32]?
        if keepsPictures || gate != nil, let surface {
            picture = Self.pixels(of: surface)
        }
        // The count goes up together with the call's picture, so that a
        // test that waits for the count finds the picture there too.
        locked {
            ends += 1
            if keepsPictures, let picture, let surface {
                pictures.append(picture)
                sizes.append(RemotePixelSize(width: surface.pixelWidth, height: surface.pixelHeight))
            }
        }
        if let gate {
            gate.entered.signal()
            gate.letGo.wait()
            if let picture, let surface {
                let after = Self.pixels(of: surface)
                locked { heldPictures[number] = (picture, after) }
            }
        }
        duringEnd?(number)
    }

    func detach(source: AnyObject) {
        locked {
            if source !== self.source { wrongSources += 1 }
            calls.append(.detach)
            detached = true
        }
    }

    /// Under the lock.
    private func note(_ call: Call, _ source: AnyObject) {
        calls.append(call)
        if source !== self.source { wrongSources += 1 }
        if detached { lateCalls += 1 }
        if Thread.isMainThread { onMainThread += 1 }
        labels.insert(String(cString: __dispatch_queue_get_label(nil)))
    }

    static func pixels(of surface: any RemoteFrameSurface) -> [UInt32] {
        surface.withReadAccess { base in
            Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt32.self),
                                      count: surface.pixelWidth * surface.pixelHeight))
        }
    }
}

/// A statistics sink that records what it is given and when: how many end
/// calls the frame sink had had by then.
final class RecordingStats: RemoteStatsSink, @unchecked Sendable {
    private let lock = NSLock()
    private let sink: RecordingSink?
    private var all: [RemoteUpdateStats] = []
    private var endsBefore: [Int] = []
    private var labels: Set<String> = []

    init(beside sink: RecordingSink? = nil) {
        self.sink = sink
    }

    private func locked<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var recorded: [RemoteUpdateStats] { locked { all } }
    /// For each call, the number of end calls that had begun before it.
    var endCallsBefore: [Int] { locked { endsBefore } }
    var queueLabels: Set<String> { locked { labels } }

    func backendDidFinishUpdate(_ stats: RemoteUpdateStats) {
        let ends = sink?.endCount ?? 0
        let label = String(cString: __dispatch_queue_get_label(nil))
        locked {
            all.append(stats)
            endsBefore.append(ends)
            labels.insert(label)
        }
    }
}
