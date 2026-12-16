import CoreGraphics
import Foundation
import RemoteCore

/// The drawn keyboard without its drawing: fingers at points in, calls on the
/// session out, and what each cap shows. `RemoteDeckView` translates touches
/// into these calls and draws the looks. No UIKit, so every key and every
/// chord is tested with numbers, through the real session.
@MainActor
final class RemoteDeckInput {
    /// Everything the deck is drawn and acts by. Values only.
    struct Model: Equatable {
        var layout: RemoteDeckLayout
        /// The monitor's "⌘ sends Ctrl".
        var pc = false
        /// The session takes input: connected, with Control on.
        var live = false
        /// The page of the top row the user chose.
        var topRow = RemoteDeckTopRow.shortcuts
        // The session's two mirrors. They are read from the session itself;
        // here they only make a change of them reach `model`'s observer.
        var modifierStates: [RemoteModifier: RemoteModifierState] = [:]
        var capsLockOn = false
        /// The session's count of the times it let go of everything a finger
        /// held (`VNCMonitorSession.drawnKeyReleases`).
        var releases = 0
    }

    /// What one cap shows.
    struct Look: Equatable {
        var face: RemoteDeckKey.Face
        var label: String
        var pressed = false
        /// Filled with the tint: a modifier that is held, armed or locked,
        /// and the row switch while F1 to F12 show.
        var highlighted = false
        /// The bar at the cap's foot, as on the key bar.
        var locked = false
        /// Caps Lock's light.
        var light = false
    }

    enum Haptic: Equatable { case key, modifierLocked }

    weak var session: VNCMonitorSession?
    var onDictate: () -> Void = {}
    var onSwitchRow: () -> Void = {}
    /// A key acted. Never the system's key click: it plays only from an input
    /// view (UIDevice.h), which the deck is not.
    var onHaptic: (Haptic) -> Void = { _ in }
    /// The keys, their places or their looks may have changed.
    var onChange: () -> Void = {}

    private(set) var keys: [RemoteDeckKey] = []
    private(set) var places: [RemoteDeckLayout.Place] = []
    private var touches = RemoteDeckTouches()

    /// How far outside its key a finger may lift and still have meant a key
    /// that acts on lifting.
    private static let slideRoom: CGFloat = 10

    var model: Model? {
        didSet {
            guard model != oldValue, let model else { return }
            if oldValue?.layout != model.layout || oldValue?.pc != model.pc || oldValue?.live != model.live
                || oldValue?.releases != model.releases {
                // The keys moved or changed under the fingers, nothing can be
                // sent any more, or the host has let go of them already:
                // whatever a finger holds is let go of.
                run(touches.cancelAll())
            }
            refresh()
        }
    }

    // MARK: Fingers, each by a number that stays the same while it is down

    /// The fingers of one event have no order (`touchesBegan` gives a set),
    /// and a hand that means a chord means its modifier first. So the
    /// modifiers among them land first; and the others are looked up only
    /// then, because an fn turns the top row under them.
    func landed(_ fingers: [(touch: Int, point: CGPoint)]) {
        guard let model, model.live else { return }
        for modifiersTurn in [true, false] {
            let landings = fingers.compactMap { finger -> RemoteDeckTouches.Landing? in
                guard let key = model.layout.key(at: finger.point, in: places),
                      (keys[key].touchKind == .modifier) == modifiersTurn else { return nil }
                return RemoteDeckTouches.Landing(touch: finger.touch, key: key, kind: keys[key].touchKind)
            }
            guard !landings.isEmpty else { continue }
            run(touches.began(landings))
            refresh()
        }
    }

    func moved(_ touch: Int, to point: CGPoint) {
        guard let key = touches.key(of: touch), keys[key].touchKind == .action else { return }
        let before = touches.pressed
        touches.moved(touch, inside: places[key].cell.insetBy(dx: -Self.slideRoom, dy: -Self.slideRoom).contains(point))
        if touches.pressed != before { onChange() }
    }

    func lifted(_ fingers: Set<Int>) {
        run(touches.ended(fingers))
        refresh()
    }

    func cancelled(_ fingers: Set<Int>) {
        run(touches.cancelled(fingers))
        refresh()
    }

    /// The deck left the screen under the fingers (an unfold, the Monitor
    /// was left).
    func letGo() {
        run(touches.cancelAll())
        refresh()
    }

    // MARK: Keys

    /// fn is on: a finger is on the fn key, or it is armed or locked.
    var functionLayerOn: Bool {
        session?.modifierStates[.function] != nil
            || touches.held.contains { keys[$0].id == RemoteDeckKeys.functionID }
    }

    /// Brings the keys up to date with the page that shows now, and lets go
    /// of a key that is another one afterwards. Esc and everything below the
    /// top row are the same on both pages and go on.
    private func refresh() {
        guard let model else { return }
        let rows = RemoteDeckKeys.rows(pc: model.pc, topRow: functionLayerOn ? .function : model.topRow)
        let next = rows.flatMap { $0 }
        if next != keys {
            if keys.count == next.count {
                run(touches.cancelAll { next[$0] != keys[$0] })
            }
            keys = next
        }
        places = model.layout.places(for: rows)
        onChange()
    }

    private func run(_ effects: [RemoteDeckTouches.Effect]) {
        guard let session else { return }
        // The keys as they were when the fingers moved. The row switch can
        // turn the page in the middle of this loop, and a key that went down
        // as F9 must come up as F9 and not as whatever is in its place then.
        let keys = keys
        for effect in effects {
            switch effect {
            case .down(let index):
                switch keys[index].action {
                case .key(let usage): session.keyDown(RemoteKeyPress(source: .drawn, usage: usage))
                case .modifier(let usage, let modifier):
                    session.modifierKeyDown(RemoteKeyPress(source: .drawn, usage: usage), modifier)
                default: break
                }
                onHaptic(.key)
            case .up(let index, let cancelled):
                switch keys[index].action {
                case .key(let usage): session.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage))
                case .modifier(let usage, let modifier):
                    let before = session.modifierStates[modifier]
                    session.modifierKeyUp(RemoteKeyPress.ID(source: .drawn, usage: usage), cancelled: cancelled)
                    if before != .locked, session.modifierStates[modifier] == .locked { onHaptic(.modifierLocked) }
                default: break
                }
            case .perform(let index):
                perform(keys[index])
            }
        }
    }

    /// A key that acts when the finger lifts inside it.
    private func perform(_ key: RemoteDeckKey) {
        switch key.action {
        case .shortcut(let shortcut): session?.perform(shortcut)
        case .sticky(let modifier): session?.tapModifier(modifier)
        case .dictate: onDictate()
        case .switchRow: onSwitchRow()
        case .key, .modifier: return
        }
        if let modifier = stickyModifier(of: key), session?.modifierStates[modifier] == .locked {
            onHaptic(.modifierLocked)
        } else {
            onHaptic(.key)
        }
    }

    // MARK: Without a finger (VoiceOver, Switch Control, Voice Control)

    /// One activation: a press and a release of a real key, one tap of a
    /// modifier (so that a chord takes one activation at a time), the action
    /// of any other key.
    func activate(_ index: Int) -> Bool {
        guard let session, model?.live == true, keys.indices.contains(index) else { return false }
        switch keys[index].action {
        case .key(let usage):
            session.keyDown(RemoteKeyPress(source: .drawn, usage: usage))
            session.keyUp(RemoteKeyPress.ID(source: .drawn, usage: usage))
        case .modifier(_, let modifier):
            session.tapModifier(modifier)
        default:
            perform(keys[index])
        }
        refresh()
        return true
    }

    /// An activation cannot be the two taps that lock: two from off; from
    /// armed one more, or three when the first came too long ago to count as
    /// a double tap (that one then lets go).
    func lock(_ index: Int) -> Bool {
        guard let session, model?.live == true, let modifier = stickyModifier(of: keys[index]) else { return false }
        for _ in 0..<3 where session.modifierStates[modifier] != .locked { session.tapModifier(modifier) }
        onHaptic(.modifierLocked)
        refresh()
        return true
    }

    // MARK: What a cap shows

    /// The modifier a key stands for, if it is one.
    func stickyModifier(of key: RemoteDeckKey) -> RemoteModifier? {
        switch key.action {
        case .modifier(_, let modifier), .sticky(let modifier): return modifier
        default: return nil
        }
    }

    func look(of index: Int) -> Look {
        let key = keys[index], fnOn = functionLayerOn
        var look = Look(face: fnOn ? key.fnFace ?? key.face : key.face,
                        label: fnOn ? key.fnLabel ?? key.label : key.label)
        look.pressed = touches.pressed.contains(index)
        if let modifier = stickyModifier(of: key) {
            let state = session?.modifierStates[modifier] ?? .off
            look.locked = state == .locked
            look.highlighted = state != .off || (look.pressed && key.touchKind == .modifier)
        }
        if key.action == .switchRow { look.highlighted = model?.topRow == .function || fnOn }
        look.light = key.id == RemoteDeckKeys.capsLockID && session?.capsLockOn == true
        return look
    }
}
