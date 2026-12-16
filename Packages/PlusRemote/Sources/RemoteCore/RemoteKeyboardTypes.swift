import Foundation

// The value types that go into and come out of `RemoteKeyboard`. They are
// plain values on purpose: an app turns whatever its platform gives it (a
// hardware key press, text from a system keyboard, a tap on a key it drew)
// into these, so RemoteCore needs no user-interface framework.

/// One key going down or coming up on the host, as `RemoteKeyboard` decided
/// it. The owner passes each one to `RemoteDesktopBackend.key(_:down:)` in
/// the order it was returned, in the same turn.
public struct RemoteKeyEvent: Sendable, Hashable {
    public var keysym: RemoteKeysym
    public var down: Bool

    public init(keysym: RemoteKeysym, down: Bool) {
        self.keysym = keysym
        self.down = down
    }
}

/// The modifiers a keyboard has, by what the key is called on the client.
/// What each one sends is `RemoteKeyboard`'s business: `command` sends Super,
/// or Control when the configuration says so; `windows` always sends Super;
/// `function` sends nothing and only changes what other keys mean.
public enum RemoteModifier: String, Sendable, Hashable, CaseIterable {
    case control
    case option
    case shift
    case command
    case windows
    case function
}

/// A modifier as a key bar shows it.
public enum RemoteModifierState: Sendable, Equatable {
    /// Not in use.
    case off
    /// Tapped once: it applies to the next key or click, then goes off.
    case armed
    /// Tapped twice: it is down on the host until it is tapped again.
    case locked
}

/// The modifier state a hardware keyboard reports with a key press.
public struct RemoteModifierFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let capsLock = RemoteModifierFlags(rawValue: 1 << 0)
    public static let shift = RemoteModifierFlags(rawValue: 1 << 1)
    public static let control = RemoteModifierFlags(rawValue: 1 << 2)
    public static let option = RemoteModifierFlags(rawValue: 1 << 3)
    public static let command = RemoteModifierFlags(rawValue: 1 << 4)
    public static let numericPad = RemoteModifierFlags(rawValue: 1 << 5)
}

/// A key that has a name and no character.
public enum RemoteNamedKey: String, Sendable, Hashable, CaseIterable {
    case escape, tab, `return`, backspace, forwardDelete, insert
    case home, end, pageUp, pageDown
    case leftArrow, upArrow, rightArrow, downArrow
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
}

/// What a key bar's key, or the key of a shortcut, is.
public enum RemoteKey: Sendable, Hashable {
    case character(Character)
    case named(RemoteNamedKey)
}

/// One physical key going down: a key of a hardware keyboard, or a key an
/// app drew. The key is named by its USB HID usage number (a position on the
/// keyboard, not a character).
public struct RemoteKeyPress: Sendable, Equatable {
    public enum Source: Sendable, Hashable {
        /// A hardware keyboard. `characters`, `charactersIgnoringModifiers`
        /// and `modifiers` are what the system reported with the press.
        case hardware
        /// A key an app drew. It has a position only: the two strings are
        /// empty and `modifiers` is empty, and the key means what a US
        /// keyboard has at that position.
        case drawn
    }

    /// Names the physical key for the matching `keyUp`.
    public struct ID: Sendable, Hashable {
        public var source: Source
        public var usage: Int

        public init(source: Source, usage: Int) {
            self.source = source
            self.usage = usage
        }
    }

    /// The key number of an fn key an app draws. fn has no USB key number
    /// (those end at 0xFFFF), so this one is RemoteCore's own, above them.
    /// While a drawn key with this number is down the fn layer is on, as it
    /// is while `RemoteModifier.function` is armed or locked. Nothing is sent
    /// for the key itself, and it never repeats.
    public static let functionKeyUsage = 0x1_0000

    public var id: ID
    public var characters: String
    public var charactersIgnoringModifiers: String
    public var modifiers: RemoteModifierFlags

    public init(
        source: Source,
        usage: Int,
        characters: String = "",
        charactersIgnoringModifiers: String = "",
        modifiers: RemoteModifierFlags = []
    ) {
        self.id = ID(source: source, usage: usage)
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.modifiers = modifiers
    }
}

/// A key combination sent as one action: the modifiers go down in the order
/// given, the key is pressed and released, the modifiers come up in reverse.
/// With no key it is the modifiers alone, pressed and released (the Windows
/// key on its own opens the Start menu).
public struct RemoteShortcut: Sendable, Hashable {
    public var modifiers: [RemoteModifier]
    public var key: RemoteKey?

    public init(_ modifiers: [RemoteModifier], _ key: RemoteKey?) {
        self.modifiers = modifiers
        self.key = key
    }
}
