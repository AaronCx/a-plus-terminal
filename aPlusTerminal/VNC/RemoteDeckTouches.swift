/// Fingers on the drawn keyboard in, key effects out. Pure, so every rule is
/// tested without touches: the view says which finger landed on which key and
/// which lifted, and passes what comes back to the session.
///
/// The rules:
/// - A finger belongs to the key it landed on until it lifts or is cancelled.
///   Sliding presses nothing else and lets go of nothing: the key is down on
///   a host and cannot turn into another one, and a thumb that holds Shift
///   drifts.
/// - A real key goes down with its first finger and comes up with its last
///   (two thumbs on the space bar are one press).
/// - Every other key acts once, when its finger lifts inside it. Sliding off
///   takes it back.
/// - Of the fingers that lift in one event modifiers come up after the other
///   keys: UIKit gives those fingers no order. Of those that land in one
///   event they have to go down first, and the caller sees to that, because
///   an fn among them changes what the other fingers are on
///   (`RemoteDeckInput.landed`).
struct RemoteDeckTouches {
    /// What a key is to this tracker.
    enum Kind: Equatable {
        /// Down when the finger lands, up when it lifts.
        case key, modifier
        /// Acts when the finger lifts inside it.
        case action
    }

    /// One finger that landed. `touch` is the same number for as long as the
    /// finger is down; `key` is an index the view chooses.
    struct Landing: Equatable {
        var touch: Int
        var key: Int
        var kind: Kind
    }

    enum Effect: Equatable {
        /// A real key's first finger landed.
        case down(key: Int)
        /// Its last finger lifted, or was taken (`cancelled`).
        case up(key: Int, cancelled: Bool)
        /// The finger on a key that acts on lifting lifted inside it.
        case perform(key: Int)
    }

    private struct Finger {
        var touch: Int
        var key: Int
        var kind: Kind
        var inside = true
    }

    /// In the order they landed, so that what comes up together comes up in
    /// a fixed order.
    private var fingers: [Finger] = []

    /// The keys to draw as pressed.
    var pressed: Set<Int> { Set(fingers.filter { $0.kind != .action || $0.inside }.map(\.key)) }
    /// The real keys that are down for a finger.
    var held: Set<Int> { Set(fingers.filter { $0.kind != .action }.map(\.key)) }

    /// The key a finger belongs to. Nil for a finger that landed on no key,
    /// or whose key was let go of meanwhile.
    func key(of touch: Int) -> Int? { fingers.first { $0.touch == touch }?.key }

    mutating func began(_ landings: [Landing]) -> [Effect] {
        var effects: [Effect] = []
        for landing in landings where key(of: landing.touch) == nil {
            let first = !held.contains(landing.key)
            fingers.append(Finger(touch: landing.touch, key: landing.key, kind: landing.kind))
            if landing.kind != .action, first { effects.append(.down(key: landing.key)) }
        }
        return effects
    }

    /// Whether a finger is still on its own key. Only a key that acts on
    /// lifting cares.
    mutating func moved(_ touch: Int, inside: Bool) {
        guard let index = fingers.firstIndex(where: { $0.touch == touch }) else { return }
        fingers[index].inside = inside
    }

    mutating func ended(_ touches: Set<Int>) -> [Effect] { finish(touches, cancelled: false) }

    /// The system took these fingers. Their keys come up, and nothing else
    /// of them acts.
    mutating func cancelled(_ touches: Set<Int>) -> [Effect] { finish(touches, cancelled: true) }

    /// Lets go of every key for which `matches` is true while the fingers are
    /// still down; what those fingers do afterwards is nothing.
    mutating func cancelAll(where matches: (Int) -> Bool = { _ in true }) -> [Effect] {
        finish(Set(fingers.filter { matches($0.key) }.map(\.touch)), cancelled: true)
    }

    private mutating func finish(_ touches: Set<Int>, cancelled: Bool) -> [Effect] {
        let leaving = fingers.filter { touches.contains($0.touch) }
        fingers.removeAll { touches.contains($0.touch) }
        var effects: [Effect] = []
        for finger in leaving.filter({ $0.kind != .modifier }) + leaving.filter({ $0.kind == .modifier }) {
            if finger.kind == .action {
                if !cancelled, finger.inside { effects.append(.perform(key: finger.key)) }
            } else if !held.contains(finger.key), !effects.contains(.up(key: finger.key, cancelled: cancelled)) {
                effects.append(.up(key: finger.key, cancelled: cancelled))
            }
        }
        return effects
    }
}
