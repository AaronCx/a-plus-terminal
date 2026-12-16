import IOSurface

/// A size in whole pixels.
public struct RemotePixelSize: Sendable, Hashable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// The pixels of a remote screen, as one backend decodes them and one sink
/// reads them.
///
/// Layout: 32-bit BGRA, rows top-down, a row stride of exactly
/// `pixelWidth * 4` bytes, alpha ignored.
///
/// One object stands for one framebuffer for as long as that framebuffer
/// lives: a sink holds it weakly and tells framebuffers apart by identity, so
/// a backend keeps the object alive and never wraps the same pixels in a
/// second one. A resize is a new object.
///
/// A sink reads the pixels only inside
/// `RemoteFrameSink.framebufferUpdateDidEnd(source:)`, the one moment the
/// backend guarantees it is not writing them.
public protocol RemoteFrameSurface: AnyObject {
    var pixelWidth: Int { get }
    var pixelHeight: Int { get }

    /// The surface behind the pixels, which a sink can wrap as a GPU texture
    /// without copying. Nil when the pixels live in plain memory; a sink
    /// then reads them with `withReadAccess`.
    var ioSurface: IOSurface? { get }

    /// Calls `body` with the address of the first pixel while the memory is
    /// locked for reading, and returns what `body` returns. The lock makes
    /// the memory safe to read from the CPU. It does not hold back the
    /// backend's decoder; the rule above does that.
    func withReadAccess<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R
}

/// Takes a backend's decoded frames and puts them on screen. In a+Terminal
/// this is the Monitor's Metal renderer.
///
/// Threads. A sink accepts all five calls from any thread and guards its own
/// state. The three frame calls (2 to 4 below) come from the backend's
/// decoding thread, never through the main actor. `attach` and `detach` come
/// from wherever the backend starts and stops, and that can be the main
/// actor: a backend may make them inside its `connect()` and `disconnect()`.
///
/// The contract:
///
/// 1. `attach(source:)` once, before the first frame. `source` is only an
///    identity (the sink holds it weakly): pass the same object in every
///    later call. A later `attach` with another source replaces this one,
///    and calls from any source but the latest are ignored, which is how a
///    replaced connection's late frames are dropped.
/// 2. `framebufferDidChange` once for the first surface and once for every
///    new one.
/// 3. `framebufferDidUpdate` for each rectangle that changed, in pixels from
///    the top-left corner. It only notes the rectangle; nothing is copied.
/// 4. `framebufferUpdateDidEnd` when the surface holds one whole update and
///    nothing more. The sink copies what changed during this call, so the
///    call can block (it may wait for the display), and the backend does not
///    write to the surface until it returns. What reaches the screen is
///    therefore always a whole update, never half of one.
/// 5. `detach(source:)` when the owner disconnects the backend. A connection
///    that ends by itself (the host closed it, the link dropped) need not
///    make this call. A backend may then still finish drawing the whole
///    updates it had received before the end, also after its delegate has
///    heard the final state, and says so in its own documentation; after
///    them the sink hears nothing more from that source until the owner
///    disconnects it or attaches the next one.
public protocol RemoteFrameSink: AnyObject, Sendable {
    func attach(source: AnyObject)
    func framebufferDidChange(_ surface: any RemoteFrameSurface, source: AnyObject)
    func framebufferDidUpdate(
        _ surface: any RemoteFrameSurface, x: Int, y: Int, width: Int, height: Int, source: AnyObject
    )
    func framebufferUpdateDidEnd(source: AnyObject)
    func detach(source: AnyObject)
}
