/// The pointer buttons that are down, as passed to
/// `RemoteDesktopBackend.pointer(x:y:buttons:)`. The wheel is not a button
/// here: it has its own call, `scroll(x:y:dx:dy:)`.
///
/// The raw values are RemoteCore's own. A backend maps them to its
/// protocol's numbering.
public struct RemotePointerButtons: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let left = RemotePointerButtons(rawValue: 1 << 0)
    public static let middle = RemotePointerButtons(rawValue: 1 << 1)
    public static let right = RemotePointerButtons(rawValue: 1 << 2)
}

/// An X11 keysym: the number that names a key in
/// `RemoteDesktopBackend.key(_:down:)`, whatever the host is.
///
/// Only the four keys the app sends by name today are named here. The full
/// table, the rule that turns a character into a keysym, the map from
/// hardware key codes and the keyboard layer that produces key events with
/// real timing arrive with the remote keyboard (docs/protocol/rfb.md says
/// where each value comes from).
public struct RemoteKeysym: RawRepresentable, Sendable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let backspace = RemoteKeysym(0xFF08)
    public static let tab = RemoteKeysym(0xFF09)
    public static let `return` = RemoteKeysym(0xFF0D)
    public static let escape = RemoteKeysym(0xFF1B)
}
