import CoreGraphics

/// One connection to one remote desktop.
///
/// A backend is made for a single host, connected once, and thrown away when
/// it has disconnected: a reconnect is a new backend. Whoever owns it (in
/// a+Terminal, the Monitor's session) talks to the remote desktop through
/// this protocol and nothing else.
///
/// Threads. Every member is called on the main actor and every delegate event
/// arrives on the main actor. Pixels are the exception: they go from the
/// backend's decoding thread straight to `frameSink` and never cross the main
/// actor (see `RemoteFrameSink`).
///
/// Order. Set `delegate`, `frameSink` and `statsSink` before `connect()`. A
/// backend may read the two sinks once, in `connect()`, so changing them
/// while the connection is up has no defined effect.
@MainActor
public protocol RemoteDesktopBackend: AnyObject {
    /// Receives this connection's events. Implementations hold it weakly and
    /// deliver nothing once it is nil: that is how an owner silences a
    /// connection it has replaced.
    var delegate: (any RemoteDesktopBackendDelegate)? { get set }

    /// What this backend can do beyond the required members. It can grow
    /// once the connection is up (a host may allow more than the backend can
    /// promise beforehand), so read it after `.connected`.
    var capabilities: RemoteBackendCapabilities { get }

    /// Where decoded frames go. Nil: the connection runs and draws nothing.
    var frameSink: (any RemoteFrameSink)? { get set }

    /// Where the figures for each update go. Nil: the backend measures
    /// nothing. A backend without `.updateStatistics` never calls it.
    var statsSink: (any RemoteStatsSink)? { get set }

    /// Starts connecting and returns at once. Progress arrives as
    /// `backend(_:didChangeState:)` events.
    func connect()

    /// Starts closing and returns at once, without blocking: an app may call
    /// it from a background-task expiration handler. The backend stops
    /// feeding `frameSink`. The final `.disconnected` still arrives as an
    /// event, unless `delegate` was set to nil first.
    func disconnect()

    /// One key going down or coming up.
    ///
    /// `keysym` is an X11 keysym whatever the host is. The caller sends the
    /// generic keysym for each key (Alt for Option, Super for Command); a
    /// backend whose host expects other values translates them itself, so
    /// the caller never needs to know what kind of host is on the other end.
    /// The backend does not pair, delay or repeat keys: a key is down on the
    /// host from this call until the matching call with `down: false`. Key
    /// and pointer events reach the host in the order they were made.
    func key(_ keysym: RemoteKeysym, down: Bool)

    /// Moves the pointer to (`x`, `y`) and states which buttons are down
    /// once it is there.
    ///
    /// The position is in framebuffer pixels from the top-left corner, and
    /// the caller keeps it inside the framebuffer; a backend whose protocol
    /// has a narrower field clamps to what that field can carry. The caller owns the
    /// button state and passes the whole set every time: a drag is `[.left]`
    /// on every move until the release, and a click is one call with the
    /// button followed by one without it. A backend whose protocol can only
    /// change one button per message sends one message per changed button.
    func pointer(x: Int, y: Int, buttons: RemotePointerButtons)

    /// Turns the wheel by whole steps with the pointer at (`x`, `y`).
    ///
    /// `dy` above zero shows what is below (wheel down) and below zero what
    /// is above. `dx` above zero shows what is to the right and below zero
    /// what is to the left. The backend sends complete steps: when the call
    /// returns no wheel button is left pressed on the host, and the buttons
    /// last passed to `pointer` are still held. Vertical steps go out before
    /// horizontal ones. Fractions of a step are the caller's to keep.
    func scroll(x: Int, y: Int, dx: Int, dy: Int)

    /// Offers `text` to the host's clipboard. Returns false, and sends
    /// nothing, when the backend lacks `.clipboardSend`.
    @discardableResult
    func sendClipboard(_ text: String) -> Bool

    /// Asks the host for a display of `size` pixels. Returns false, and
    /// sends nothing, when the backend lacks `.displaySizeRequest`. True
    /// means the request went out, not that the host agreed: a change
    /// arrives as `backend(_:didChangeFramebufferSize:)`.
    @discardableResult
    func requestDisplay(size: RemotePixelSize) -> Bool
}

public extension RemoteDesktopBackend {
    /// The answer of a backend that cannot send clipboard text.
    @discardableResult
    func sendClipboard(_ text: String) -> Bool { false }

    /// The answer of a backend that cannot ask for a display size.
    @discardableResult
    func requestDisplay(size: RemotePixelSize) -> Bool { false }
}

/// The events of one `RemoteDesktopBackend`, all on the main actor.
///
/// A delegate rather than a stream, because the owner's rules depend on when
/// an event is seen: an owner that replaces a connection sets that
/// connection's delegate to nil and must not see one more event from it, and
/// a credential request needs its answer back.
@MainActor
public protocol RemoteDesktopBackendDelegate: AnyObject {
    /// The connection moved to `state`. `.disconnected` is the last event of
    /// a connection.
    func backend(_ backend: any RemoteDesktopBackend, didChangeState state: RemoteConnectionState)

    /// The host asks for a credential. Call `completion` exactly once, on
    /// the main actor, with the credential or with nil when there is none
    /// (the connection then fails as an authentication failure).
    func backend(
        _ backend: any RemoteDesktopBackend,
        didRequest request: RemoteCredentialRequest,
        completion: @escaping @MainActor (RemoteCredential?) -> Void
    )

    /// A new framebuffer, at the handshake or on a resize, in pixels. The
    /// pixels themselves go to the backend's `frameSink`, never through here.
    func backend(_ backend: any RemoteDesktopBackend, didChangeFramebufferSize size: CGSize)

    /// The host sent a new pointer shape. Nil is the empty shape. `hotspot`
    /// is the point of the image that sits on the pointer's position.
    func backend(_ backend: any RemoteDesktopBackend, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint)

    /// The host reported where its pointer is, in framebuffer pixels. Only
    /// some hosts do.
    func backend(_ backend: any RemoteDesktopBackend, didMovePointerTo position: CGPoint)

    /// The host's clipboard now holds `text`. Sent only by a backend with
    /// `.clipboardReceive`.
    func backend(_ backend: any RemoteDesktopBackend, didReceiveClipboard text: String)
}

public extension RemoteDesktopBackendDelegate {
    /// Clipboard text is ignored unless the delegate implements this.
    func backend(_ backend: any RemoteDesktopBackend, didReceiveClipboard text: String) {}
}
