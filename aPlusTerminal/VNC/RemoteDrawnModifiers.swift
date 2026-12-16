import Foundation
import RemoteCore

/// The drawn keyboard's modifier keys, which are two things at once: a real
/// key that is down on the host while a finger holds it, and a sticky
/// modifier when it is only tapped (tap for the next key, double tap to lock,
/// tap to release).
///
/// Which of the two a touch is, is not known when the finger lands. So the
/// key's down waits: it goes to the host as soon as anything else happens
/// that it would modify (another key, a click, a wheel step), or when the
/// finger has stayed for `holdThreshold`. A finger that lifts before either
/// was a tap, and nothing of it ever reached the host. That is the rule the
/// key bar's modifiers have ("armed is lazy", `docs/keyboard.md`, section 7):
/// a lone tap of Alt or of the Windows key cannot act there.
///
/// Two landings are taken for a finger that missed:
/// - Control, Option or Command in the middle of typing. They sit beside the
///   space bar, where the thumbs are, and the next letter must not become a
///   shortcut, whether the thumb has lifted by then or not.
/// - Shift just after the key it was meant for, which is still down. That key
///   has gone out without it, and the next one must not get it instead.
/// A miss arms nothing, and what follows does not bring it down. Only a
/// finger that stays for `holdThreshold` is a hold after all.
///
/// Pure: the session owns one, gives it the time, and sends what it returns.
struct RemoteDrawnModifiers {
    /// A finger that stays this long holds the key down for real. The longest
    /// tap of the trackpad under the keys (`VNCTrackpadModel.tapMaxDuration`).
    static let holdThreshold: TimeInterval = 0.3
    /// How long after a drawn key that types a character went down or came up
    /// a finger on Control, Option or Command is still taken for a miss.
    static let typingWindow: TimeInterval = 0.3
    /// How long after another key landed a Shift still came late for that
    /// key. Two keys typed one after the other land further apart.
    static let lateShiftWindow: TimeInterval = 0.08

    enum Lift: Equatable {
        /// It was a tap: the sticky modifier's turn (`tapModifier`).
        case tap(RemoteModifier)
        /// Its down was sent, or everything was let go of since: send its up
        /// (`keyUp`, which sends nothing for a key that is not down).
        case release
        /// Nothing was sent and nothing is to do: the touch was cancelled,
        /// or it was a miss.
        case nothing
    }

    private struct Waiting {
        var press: RemoteKeyPress
        var modifier: RemoteModifier
        var since: TimeInterval
        var isMiss: Bool
    }

    /// In the order the fingers landed.
    private var waiting: [Waiting] = []
    /// The modifiers whose down was sent and that a finger still holds.
    private var held: [RemoteKeyPress.ID: RemoteModifier] = [:]
    /// The other drawn keys that are down: when each landed, and whether it
    /// typed a character.
    private var others: [RemoteKeyPress.ID: (landed: TimeInterval, types: Bool)] = [:]
    private var lastTyped: TimeInterval = -.infinity

    /// When the oldest waiting key becomes a real hold.
    var nextDeadline: TimeInterval? {
        waiting.first.map { $0.since + Self.holdThreshold }
    }

    /// A key that is no drawn modifier went down. `sticky`: the modifiers
    /// that are armed or locked. A key pressed in a shortcut, an arrow,
    /// Return or an F key is not typing: after it a Command is meant. That
    /// includes the digits, minus and equals while fn is on, which send F1 to
    /// F12 (the session has sent a waiting fn's down before this call).
    mutating func keyWentDown(_ id: RemoteKeyPress.ID, sticky: Set<RemoteModifier>, at time: TimeInterval) {
        guard id.source == .drawn else { return }
        let on = sticky.union(held.values)
        let inShortcut = on.contains { $0 != .shift && $0 != .function }
        let isFunctionKey = on.contains(.function) && Self.isFunctionKeyUnderFn(id.usage)
        let types = !inShortcut && !isFunctionKey && Self.typesCharacter(id.usage)
        others[id] = (time, types)
        if types { lastTyped = time }
    }

    mutating func keyCameUp(_ id: RemoteKeyPress.ID, at time: TimeInterval) {
        if others.removeValue(forKey: id)?.types == true { lastTyped = time }
    }

    /// Letters and digits (0x04 to 0x27), the space bar and the signs (0x2C
    /// to 0x38). Return, Escape, delete and Tab lie between the two.
    private static func typesCharacter(_ usage: Int) -> Bool {
        (0x04...0x27).contains(usage) || (0x2C...0x38).contains(usage)
    }

    /// The digits 1 to 0 (0x1E to 0x27), minus (0x2D) and equals (0x2E):
    /// F1 to F12 while fn is on, in `RemoteCore`'s fn layer and on the
    /// drawn keys' faces (`RemoteDeckKeys.numbers`).
    private static func isFunctionKeyUnderFn(_ usage: Int) -> Bool {
        (0x1E...0x27).contains(usage) || usage == 0x2D || usage == 0x2E
    }

    /// A finger landed on a modifier key. Nothing is sent yet. `isOn`: the
    /// modifier is armed or locked, so that a tap turns it off or locks it,
    /// which is always meant.
    mutating func down(_ press: RemoteKeyPress, _ modifier: RemoteModifier, isOn: Bool, at time: TimeInterval) {
        guard !waiting.contains(where: { $0.press.id == press.id }) else { return }
        let isMiss = switch modifier {
        case .control, .option, .command:
            others.values.contains { $0.types } || time - lastTyped < Self.typingWindow
        case .shift:
            others.values.contains { time - $0.landed < Self.lateShiftWindow }
        case .windows, .function:
            false
        }
        waiting.append(Waiting(press: press, modifier: modifier, since: time, isMiss: isMiss && !isOn))
    }

    /// The finger lifted, or its touch was cancelled. Call `take` first: a
    /// key that was held long enough is no tap because a wake-up came late.
    mutating func up(_ id: RemoteKeyPress.ID, cancelled: Bool) -> Lift {
        guard let index = waiting.firstIndex(where: { $0.press.id == id }) else {
            held[id] = nil
            return .release
        }
        let entry = waiting.remove(at: index)
        return cancelled || entry.isMiss ? .nothing : .tap(entry.modifier)
    }

    /// The presses whose down has to go to the host now, in the order the
    /// fingers landed: those held for `holdThreshold`, and, when
    /// `somethingFollows` that they would modify, the others too, but for a
    /// miss.
    mutating func take(at time: TimeInterval, somethingFollows: Bool) -> [RemoteKeyPress] {
        let goesDown = { (entry: Waiting) in
            time >= entry.since + Self.holdThreshold || (somethingFollows && !entry.isMiss)
        }
        let taken = waiting.filter(goesDown)
        waiting.removeAll(where: goesDown)
        for entry in taken { held[entry.press.id] = entry.modifier }
        return taken.map(\.press)
    }

    /// Everything is being let go of: nothing that waits is sent.
    mutating func removeAll() {
        waiting.removeAll()
        held.removeAll()
        others.removeAll()
    }
}
