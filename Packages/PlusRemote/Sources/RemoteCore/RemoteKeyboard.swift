import Foundation

/// Turns everything a person can do on a keyboard into key events for a
/// remote desktop.
///
/// Every source is reduced to the same few calls: text from a system
/// keyboard (`insertText`), keys of a key bar (`tap`, `tapModifier`,
/// `perform`), physical keys with a down and an up (`keyDown`, `keyUp`: a
/// hardware keyboard, or keys an app draws). Each call returns the key events
/// to send, in order; the caller passes each one to
/// `RemoteDesktopBackend.key(_:down:)`.
///
/// It is a value with no clock, no timer and no thread of its own. Every
/// call takes the time, and `nextDeadline` says when `advance(to:)` wants to
/// be called next (key repeat, text that is being paced). So a test drives
/// it with numbers and never waits.
///
/// What it guarantees, whatever the order of calls:
/// - a key it sent down it sends up exactly once, at the latest in
///   `releaseAll(at:)`;
/// - a letter's case and the Shift state it has sent always agree, and Shift
///   is put right around every character that needs it the other way;
/// - source calls take effect in the order they were made, also while text
///   is still being typed out. The two pointer hooks are the exception: a
///   click cannot wait, so they act at once (see `pointerButtonsWillGoDown`).
public struct RemoteKeyboard: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// The Command key, and `RemoteModifier.command` in a shortcut, send
        /// Control instead of Super. For hosts that are not Macs.
        public var commandSendsControl = false
        /// Whether a held key is repeated by this keyboard. Off for a host
        /// that is known to repeat held keys by itself.
        public var repeatsHeldKeys = true
        /// How long a key is held before it starts repeating, and the time
        /// between repeats.
        public var repeatDelay: TimeInterval = 0.4
        public var repeatInterval: TimeInterval = 0.1
        /// Two taps on a modifier within this time lock it.
        public var doubleTapWindow: TimeInterval = 0.35
        /// Text is typed `textBurst` characters at once, then `textSlice`
        /// characters every `textInterval` seconds.
        public var textBurst = 16
        public var textSlice = 8
        public var textInterval: TimeInterval = 0.016
        /// Text longer than this is not typed at all.
        public var maximumTextLength = 10_000

        public init() {}
    }

    public private(set) var configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        self.textBudget = configuration.textBurst
    }

    // MARK: State

    private var held = RemoteHeldKeys()
    private var pressed: [RemoteKeyPress.ID: PressRecord] = [:]
    private var sticky: [RemoteModifier: RemoteModifierState] = [:]
    private var armedAt: [RemoteModifier: TimeInterval] = [:]
    /// The armed modifiers that are down for a key or a click right now, and
    /// what they are down for.
    private var engaged: [RemoteModifier] = []
    private var oneShotHolder = OneShotHolder.none
    private var capsLock = false
    /// The accent key a hardware keyboard pressed last went to the host as
    /// an Option chord, so the host puts the accent on the next letter, and
    /// what the system composes from the two is not typed.
    private var hostHasAccent = false
    /// The held key that repeats, and the chord modifiers it was pressed
    /// under: it repeats under those and no others.
    private var repeating: (id: RemoteKeyPress.ID, nextFire: TimeInterval, chord: Set<RemoteKeysym>)?
    private var queue: [Operation] = []
    private var queueHead = 0
    private var textBudget: Int
    /// When the text budget grows next. Nil while it is full.
    private var nextRefill: TimeInterval?
    /// Modifier keysyms taken up for a run of literal text.
    private var suspended: [RemoteKeysym] = []
    private var clock: TimeInterval = 0

    private enum PressRecord: Sendable {
        /// A modifier key: this keysym is held for the press.
        case modifier(RemoteKeysym)
        /// A key that types: these keysyms are held for the press.
        case keys(RemoteKeyLayout.Stroke)
        /// A hardware key pressed in a shortcut: these keysyms are held for
        /// the press, which is kept so that a repeat can be decided again.
        case shortcutKeys(RemoteKeyLayout.Stroke, RemoteKeyPress)
        /// A key that sends nothing (Caps Lock, a drawn fn, an unknown key).
        case nothing
    }

    private enum OneShotHolder: Sendable, Equatable {
        case none
        case press(RemoteKeyPress.ID)
        case pointer
    }

    private enum Operation: Sendable {
        case character(Character, literal: Bool)
        case tap(RemoteKey)
        case keyDown(RemoteKeyPress)
        case keyUp(RemoteKeyPress.ID)
        case modifierTap(RemoteModifier, issuedAt: TimeInterval)
        case shortcut(RemoteShortcut)

        var isLiteralCharacter: Bool {
            if case .character(_, literal: true) = self { return true }
            return false
        }

        var isCharacter: Bool {
            if case .character = self { return true }
            return false
        }
    }

    // MARK: What a key bar shows

    public func state(of modifier: RemoteModifier) -> RemoteModifierState {
        sticky[modifier] ?? .off
    }

    /// Caps Lock as the last hardware key press reported it, or as a drawn
    /// Caps Lock key left it. It is never sent: letters are sent as capitals.
    public var isCapsLockOn: Bool { capsLock }

    /// Characters accepted by `insertText` and not typed yet.
    public var pendingTextCount: Int {
        queue[queueHead...].reduce(0) { $0 + ($1.isCharacter ? 1 : 0) }
    }

    /// The keysyms that are down on the host now, in the order they went
    /// down. Internal: tests read it, an owner has no use for it.
    var heldKeysyms: [RemoteKeysym] { held.downKeysyms }

    /// When `advance(to:)` should be called next, or nil when nothing is
    /// waiting for time to pass.
    public var nextDeadline: TimeInterval? {
        // While calls are waiting, only the text budget moves things on. A
        // held key does not repeat until the queue is empty, so its time is
        // no reason to wake: answering with it would have the owner wake
        // again and again, for nothing, until the text is done.
        if queueHead < queue.count { return nextRefill }
        return repeating?.nextFire
    }

    // MARK: Sources

    /// Text from a system keyboard, dictation or the clipboard.
    ///
    /// One character is a key press: armed and locked modifiers apply to it.
    /// Two or more are literal text: they are typed exactly as given, with
    /// every modifier taken up for as long as the text takes and put back
    /// after it, and an armed modifier stays armed. Text longer than
    /// `maximumTextLength` is not typed at all.
    public mutating func insertText(_ text: String, at time: TimeInterval) -> [RemoteKeyEvent] {
        let count = text.count
        guard count > 0, count <= configuration.maximumTextLength else { return [] }
        for character in text {
            queue.append(.character(character, literal: count > 1))
        }
        return run(at: time)
    }

    /// A key of a key bar: pressed and released at once.
    public mutating func tap(_ key: RemoteKey, at time: TimeInterval) -> [RemoteKeyEvent] {
        queue.append(.tap(key))
        return run(at: time)
    }

    /// A physical key went down. It stays down, and repeats, until `keyUp`
    /// with the same `id`.
    public mutating func keyDown(_ press: RemoteKeyPress, at time: TimeInterval) -> [RemoteKeyEvent] {
        queue.append(.keyDown(press))
        return run(at: time)
    }

    /// A physical key came up, or its press was cancelled.
    public mutating func keyUp(_ id: RemoteKeyPress.ID, at time: TimeInterval) -> [RemoteKeyEvent] {
        // A release never lets a late repeat through first: the repeat is
        // stopped here, before anything else runs.
        if repeating?.id == id { repeating = nil }
        queue.append(.keyUp(id))
        return run(at: time)
    }

    /// A tap on a modifier of a key bar: off, armed, locked, off.
    public mutating func tapModifier(_ modifier: RemoteModifier, at time: TimeInterval) -> [RemoteKeyEvent] {
        queue.append(.modifierTap(modifier, issuedAt: time))
        return run(at: time)
    }

    /// A whole key combination, from a shortcuts page.
    public mutating func perform(_ shortcut: RemoteShortcut, at time: TimeInterval) -> [RemoteKeyEvent] {
        queue.append(.shortcut(shortcut))
        return run(at: time)
    }

    // MARK: Pointer buttons

    /// Call before a pointer event that presses the first button. Armed
    /// modifiers go down, so the click carries them.
    ///
    /// This acts at once and does not wait behind text that is still being
    /// typed: the pointer event it belongs to is sent by the caller in the
    /// same turn. So a click made while text is pending lands in the middle
    /// of the text; modifiers that are taken up for the text are up for the
    /// click too; a modifier tap that is still waiting behind the text has
    /// not armed anything yet; and an armed modifier that does go down for
    /// the click is taken up again by the next character of the text.
    public mutating func pointerButtonsWillGoDown(at time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        if engageOneShots(&out) { oneShotHolder = .pointer }
        return out
    }

    /// Call after the pointer event that releases the last button.
    public mutating func pointerButtonsDidGoUp(at time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        if oneShotHolder == .pointer { releaseOneShots(&out) }
        return out
    }

    // MARK: Time

    /// Lets time pass: types the next slice of pending text and repeats a
    /// held key. A held key repeats here and nowhere else, and at most once
    /// per call.
    public mutating func advance(to time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        if queueHead == queue.count, let current = repeating, clock >= current.nextFire {
            repeatKey(current.id, &out)
        }
        out += run(at: time)
        return out
    }

    // MARK: Letting go

    /// Releases the keys one source holds (a hardware keyboard that was
    /// unplugged, drawn keys that left the screen). Pending text and bar
    /// modifiers are not touched.
    public mutating func releaseKeys(from source: RemoteKeyPress.Source, at time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        // Operations of this source that have not run yet must not run later.
        var kept: [Operation] = []
        for operation in queue[queueHead...] {
            switch operation {
            case .keyDown(let press) where press.id.source == source: continue
            case .keyUp(let id) where id.source == source: continue
            default: kept.append(operation)
            }
        }
        queue = kept
        queueHead = 0
        let ids = pressed.keys.filter { $0.source == source }.sorted { $0.usage < $1.usage }
        for id in ids where RemoteKeyLayout.modifier(forUsage: id.usage) == nil { release(id, &out) }
        for id in ids where RemoteKeyLayout.modifier(forUsage: id.usage) != nil { release(id, &out) }
        if source == .hardware {
            dropFlagModifiers(&out)
            // The keyboard whose light this was is gone, and with it the
            // system's half of an accent.
            capsLock = false
            hostHasAccent = false
        }
        return out
    }

    /// Turns the modifiers of a key bar off, because what showed them has
    /// left the screen. A locked one comes up, an armed one was never sent,
    /// and a tap that still waits behind text is forgotten. One that a held
    /// key or a click is using goes off with that key or click, as always.
    /// Pending text and keys that are down are not touched.
    public mutating func releaseStickyModifiers(at time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        // A tap that has not run yet must not run later.
        queue = queue[queueHead...].filter { operation in
            if case .modifierTap = operation { return false }
            return true
        }
        queueHead = 0
        for modifier in RemoteModifier.allCases where !engaged.contains(modifier) {
            drop(modifier, owner: .sticky(modifier), &out)
            sticky[modifier] = nil
            armedAt[modifier] = nil
        }
        return out
    }

    /// Releases everything that is down on the host and forgets everything
    /// that was pending: text not typed yet, a repeat, armed and locked
    /// modifiers. Keys that type come up first, then modifiers, each group
    /// in the reverse of the order it went down.
    public mutating func releaseAll(at time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        let down = held.downKeysyms
        for keysym in down.reversed() where !Self.modifierKeysyms.contains(keysym) { emit(keysym, false, &out) }
        for keysym in down.reversed() where Self.modifierKeysyms.contains(keysym) { emit(keysym, false, &out) }
        forget()
        return out
    }

    /// Forgets everything without sending anything: the connection is gone,
    /// or a new one has just opened with nothing down. Afterwards the
    /// keyboard is as a new one with the same configuration, Caps Lock
    /// included (the next hardware key press reports it again).
    public mutating func reset() {
        forget()
        capsLock = false
        hostHasAccent = false
    }

    /// Takes a new configuration. Everything is released first, because what
    /// is down was sent under the old one.
    public mutating func setConfiguration(_ new: Configuration, at time: TimeInterval) -> [RemoteKeyEvent] {
        guard new != configuration else { return [] }
        let out = releaseAll(at: time)
        configuration = new
        textBudget = new.textBurst
        return out
    }

    private mutating func forget() {
        held.removeAll()
        pressed.removeAll()
        sticky.removeAll()
        armedAt.removeAll()
        engaged.removeAll()
        oneShotHolder = .none
        repeating = nil
        queue.removeAll()
        queueHead = 0
        suspended.removeAll()
        textBudget = configuration.textBurst
        nextRefill = nil
    }

    // MARK: The pump

    private mutating func tick(_ time: TimeInterval) {
        // Time never runs backwards, whatever the caller's clock does.
        clock = max(clock, time)
    }

    private mutating func run(at time: TimeInterval) -> [RemoteKeyEvent] {
        var out: [RemoteKeyEvent] = []
        tick(time)
        refillTextBudget()
        while queueHead < queue.count {
            let operation = queue[queueHead]
            if operation.isCharacter {
                guard textBudget > 0 else { break }
                textBudget -= 1
                if nextRefill == nil { nextRefill = clock + configuration.textInterval }
            }
            // Anything but literal text runs with the modifiers back down.
            if !operation.isLiteralCharacter { resumeModifiers(&out) }
            queueHead += 1
            execute(operation, &out)
        }
        if queueHead == queue.count {
            queue.removeAll(keepingCapacity: true)
            queueHead = 0
            resumeModifiers(&out)
        }
        return out
    }

    /// One slice per interval that has passed, never beyond a full burst.
    /// The times are compared with the very values `nextDeadline` returned,
    /// so a caller that comes back exactly then always gets its slice.
    private mutating func refillTextBudget() {
        guard var due = nextRefill else { return }
        while clock >= due, textBudget < configuration.textBurst {
            textBudget = min(configuration.textBurst, textBudget + max(1, configuration.textSlice))
            due += max(configuration.textInterval, 0.001)
        }
        nextRefill = textBudget < configuration.textBurst ? due : nil
    }

    private mutating func execute(_ operation: Operation, _ out: inout [RemoteKeyEvent]) {
        switch operation {
        case .character(let character, literal: true):
            suspendModifiers(&out)
            press(RemoteKeyLayout.stroke(for: character), hold: nil, &out)
        case .character(let character, literal: false):
            strike(.character(character), &out)
        case .tap(let key):
            strike(key, &out)
        case .keyDown(let press):
            keyWentDown(press, &out)
        case .keyUp(let id):
            release(id, &out)
        case .modifierTap(let modifier, let issuedAt):
            modifierTapped(modifier, at: issuedAt, &out)
        case .shortcut(let shortcut):
            guard shortcut.key.map(canType) ?? true else { return }
            let ours = engageOneShots(&out)
            var taken: [RemoteKeysym] = []
            for modifier in shortcut.modifiers {
                guard let keysym = keysym(for: modifier, right: false) else { continue }
                if held.hold(keysym, for: .shortcut) { emit(keysym, true, &out) }
                taken.append(keysym)
            }
            if let key = shortcut.key { press(resolved(key), hold: nil, &out) }
            for keysym in taken.reversed() where held.drop(keysym, for: .shortcut) { emit(keysym, false, &out) }
            if ours { releaseOneShots(&out) }
        }
    }

    // MARK: Keys without a hold

    /// One key pressed and released: a key of a bar, or a single typed
    /// character. Armed modifiers apply to it and are used up by it.
    private mutating func strike(_ key: RemoteKey, _ out: inout [RemoteKeyEvent]) {
        // A key that types nothing must not leave a lone modifier tap behind.
        guard canType(key) else { return }
        let ours = engageOneShots(&out)
        press(resolved(key), hold: nil, &out)
        if ours { releaseOneShots(&out) }
    }

    private func canType(_ key: RemoteKey) -> Bool {
        switch key {
        case .named: return true
        case .character(let character): return RemoteKeyLayout.stroke(for: character) != nil
        }
    }

    /// A key of a bar, a shortcut or a single typed character as a stroke.
    /// Shift that is down on the host applies to it, as on a real keyboard:
    /// "a" becomes "A" and "1" becomes "!". The fn layer applies to named
    /// keys.
    private func resolved(_ key: RemoteKey) -> RemoteKeyLayout.Stroke? {
        switch key {
        case .named(let named):
            let effective = functionLayerOn ? RemoteKeyLayout.functionLayer(named) : named
            return RemoteKeyLayout.Stroke(keysyms: [effective.keysym], wantShift: nil)
        case .character(let character):
            return RemoteKeyLayout.stroke(for: shiftDown ? RemoteKeyLayout.shifted(character) : character)
        }
    }

    /// Sends a stroke. `hold` nil: every key goes down and comes up at once
    /// (a tap). `hold` set: the keys stay down for that press, and Shift is
    /// put back as it was straight after they went down.
    private mutating func press(_ stroke: RemoteKeyLayout.Stroke?, hold: RemoteKeyPress.ID?, _ out: inout [RemoteKeyEvent]) {
        guard let stroke else { return }
        let fix = fixShift(stroke.wantShift, &out)
        if let hold {
            for keysym in stroke.keysyms where held.hold(keysym, for: .press(hold)) { emit(keysym, true, &out) }
        } else {
            for keysym in stroke.keysyms {
                // A key that is already down is released first, so the host
                // sees a new press, and stays down for whoever holds it.
                let wasDown = held.isDown(keysym)
                emit(keysym, !wasDown, &out)
                emit(keysym, wasDown, &out)
            }
        }
        restoreShift(fix, &out)
    }

    private enum ShiftFix {
        case none
        /// Nobody holds Shift: it was pressed for this stroke.
        case pressed
        /// Somebody holds this Shift, but it is taken up for literal text:
        /// it was put down for this stroke only.
        case borrowed(RemoteKeysym)
        case masked([RemoteKeysym])
    }

    private mutating func fixShift(_ want: Bool?, _ out: inout [RemoteKeyEvent]) -> ShiftFix {
        guard let want else { return .none }
        let shifts = [RemoteKeysym.shiftLeft, .shiftRight]
        let down = shifts.filter { held.isDown($0) }
        if want, down.isEmpty {
            // A Shift that is held or locked, and taken up for literal text
            // (masked): it goes down for this one character and comes up
            // again after it. Its record is not touched, so the record and
            // the host agree again as soon as the character is done, and
            // `releaseAll` in the middle of the text leaves nothing down.
            if let taken = shifts.first(where: { held.isMasked($0) }) {
                emit(taken, true, &out)
                return .borrowed(taken)
            }
            _ = held.hold(.shiftLeft, for: .synthetic)
            emit(.shiftLeft, true, &out)
            return .pressed
        }
        if !want, !down.isEmpty {
            for keysym in down where held.mask(keysym) { emit(keysym, false, &out) }
            return .masked(down)
        }
        return .none
    }

    private mutating func restoreShift(_ fix: ShiftFix, _ out: inout [RemoteKeyEvent]) {
        switch fix {
        case .none:
            break
        case .pressed:
            if held.drop(.shiftLeft, for: .synthetic) { emit(.shiftLeft, false, &out) }
        case .borrowed(let keysym):
            emit(keysym, false, &out)
        case .masked(let keysyms):
            for keysym in keysyms where held.unmask(keysym) { emit(keysym, true, &out) }
        }
    }

    // MARK: Literal text

    /// Before every character of literal text: every modifier that is down
    /// comes up, and is remembered. Before the first character that is all
    /// of them; before a later one it is a modifier that went down since (an
    /// armed one that a click took down in the middle of the text).
    private mutating func suspendModifiers(_ out: inout [RemoteKeyEvent]) {
        for keysym in held.downKeysyms where Self.modifierKeysyms.contains(keysym) {
            if held.mask(keysym) { emit(keysym, false, &out) }
            if !suspended.contains(keysym) { suspended.append(keysym) }
        }
    }

    /// After literal text: the modifiers that are still wanted go down again.
    private mutating func resumeModifiers(_ out: inout [RemoteKeyEvent]) {
        guard !suspended.isEmpty else { return }
        for keysym in suspended where held.unmask(keysym) { emit(keysym, true, &out) }
        suspended.removeAll()
    }

    // MARK: Physical keys

    private mutating func keyWentDown(_ press: RemoteKeyPress, _ out: inout [RemoteKeyEvent]) {
        let id = press.id
        // A second down for a key that is down changes nothing.
        guard pressed[id] == nil else { return }
        if id.source == .hardware {
            capsLock = press.modifiers.contains(.capsLock)
        }
        if let (modifier, right) = RemoteKeyLayout.modifier(forUsage: id.usage) {
            guard let keysym = keysym(for: modifier, right: right) else {
                pressed[id] = .nothing
                return
            }
            if held.hold(keysym, for: .press(id)) { emit(keysym, true, &out) }
            pressed[id] = .modifier(keysym)
            return
        }
        if id.usage == RemoteKeyLayout.capsLockUsage {
            if id.source == .drawn { capsLock.toggle() }
            pressed[id] = .nothing
            return
        }
        if id.source == .hardware { reconcile(with: press.modifiers, &out) }
        // Decided with the armed modifiers counted as down, because they are
        // about to be: an armed Shift makes "a" an "A", an armed Command makes
        // the key a shortcut.
        let decision = decision(for: press)
        if id.source == .hardware { noteAccent(press) }
        guard let decision else {
            pressed[id] = .nothing
            return
        }
        if engageOneShots(&out) { oneShotHolder = .press(id) }
        if let accent = decision.accent { self.press(accent, hold: nil, &out) }
        self.press(decision.stroke, hold: id, &out)
        pressed[id] = decision.inShortcut ? .shortcutKeys(decision.stroke, press) : .keys(decision.stroke)
        repeating = configuration.repeatsHeldKeys ? (id, clock + configuration.repeatDelay, chordsDown) : nil
    }

    /// An Option accent is an Option chord to the host, which then has the
    /// accent: an accent key is one with a character of its own that reports
    /// none. A second one in a row keeps the host waiting. Every other key
    /// ends it, an accent key without Option included: that one sends
    /// nothing, so the system composes it.
    private mutating func noteAccent(_ press: RemoteKeyPress) {
        guard press.modifiers.contains(.option) else {
            hostHasAccent = false
            return
        }
        if press.characters.isEmpty, !press.charactersIgnoringModifiers.isEmpty { hostHasAccent = true }
    }

    /// What a physical key types, decided when it goes down.
    private struct Decision {
        var stroke: RemoteKeyLayout.Stroke
        /// A hardware key in a shortcut.
        var inShortcut = false
        /// An accent typed just before the key, with which it did not combine.
        var accent: RemoteKeyLayout.Stroke?
    }

    private func decision(for press: RemoteKeyPress) -> Decision? {
        let usage = press.id.usage
        let pending = pendingOneShots
        let shift = shiftDown || pending.contains(.shift)
        let chord = chordDown || pending.contains { $0 == .control || $0 == .option || $0 == .command || $0 == .windows }
        if functionLayerOn, let key = RemoteKeyLayout.functionLayerKey(forUsage: usage) {
            return Decision(stroke: RemoteKeyLayout.Stroke(keysyms: [key.keysym], wantShift: nil))
        }
        if let named = RemoteKeyLayout.namedKey(forUsage: usage) {
            return resolved(.named(named)).map { Decision(stroke: $0) }
        }
        if press.id.source == .hardware, chord {
            return shortcutStroke(for: press, shift: shift).map { Decision(stroke: $0, inShortcut: true) }
        }
        var character: Character
        var accent: Character?
        var shiftIsInCharacter = false
        if press.id.source == .hardware {
            // Plain typing: the system's own answer for the user's layout.
            // Nothing usable (an accent key, an unknown key) types nothing.
            guard let typed = typedCharacter(for: press) else { return nil }
            character = typed.character
            accent = typed.accent
            shiftIsInCharacter = press.modifiers.contains(.shift)
        } else {
            // A drawn key: the US character at its position.
            guard let base = RemoteKeyLayout.typeable(press.charactersIgnoringModifiers)
                ?? RemoteKeyLayout.plainCharacter(forUsage: usage) else { return nil }
            character = base
        }
        if capsLock, !chord { character = RemoteKeyLayout.capital(character) }
        if shift, !shiftIsInCharacter { character = RemoteKeyLayout.shifted(character) }
        return RemoteKeyLayout.stroke(for: character).map {
            Decision(stroke: $0, accent: accent.flatMap(RemoteKeyLayout.stroke(for:)))
        }
    }

    /// The character a hardware key types outside a shortcut: what the
    /// system reported, with the user's Shift applied. After an accent key
    /// the system reports the composed letter, or, for a key the accent does
    /// not go with, the accent and the key's own character together.
    ///
    /// When the accent went to the host (`hostHasAccent`), the host composes,
    /// and typing what the system composed as well would give the accent
    /// twice. The key's own character goes out instead: the second of two, a
    /// space for the bare accent, the letter without its accent. A character
    /// the key gives without any accent goes out as it is: the system may
    /// have had none waiting any more.
    private func typedCharacter(for press: RemoteKeyPress) -> (accent: Character?, character: Character)? {
        let reported = press.characters.map { RemoteKeyLayout.typeable(String($0)) }
        guard reported.count == 1 || reported.count == 2, let last = reported[reported.count - 1],
              let first = reported[0] else { return nil }
        guard hostHasAccent else { return (reported.count == 2 ? first : nil, last) }
        if reported.count == 2 { return (nil, last) }
        let own = RemoteKeyLayout.typeable(press.charactersIgnoringModifiers)
        if own == " " { return (nil, " ") }
        if let own, last == own || last == RemoteKeyLayout.shifted(own) { return (nil, last) }
        return (nil, RemoteKeyLayout.withoutAccent(last))
    }

    /// A hardware key pressed while Control, Alt or Super is down, or about
    /// to be: a shortcut. In a shortcut Shift is part of the meaning, so the
    /// host has to see exactly the modifiers the user holds: Shift is never
    /// pressed or taken up around the key (`wantShift` is nil), and Caps
    /// Lock does not apply.
    ///
    /// The key is what the user's own layout gives for it. Without Shift
    /// that is the key's character with no modifier; or the US character at
    /// its position, when the system reported nothing usable, and when it
    /// is a letter that is not a Latin one, because a host's shortcuts are
    /// named after Latin letters. With Shift it is the capital of a letter,
    /// or the US pair of any other key. Where the user's own Shift is held
    /// and the system reported for the press a usable character that is not
    /// the plain key, it is that character instead ("2" on the French key of
    /// "é"), unless Option (which makes other characters) is held, and
    /// unless both are letters: then it is the letter with an accent on it,
    /// which is no part of a shortcut. A Shift from a key bar has no layout
    /// to ask.
    private func shortcutStroke(for press: RemoteKeyPress, shift: Bool) -> RemoteKeyLayout.Stroke? {
        let position = RemoteKeyLayout.plainCharacter(forUsage: press.id.usage)
        var own = RemoteKeyLayout.typeable(press.charactersIgnoringModifiers)
        if position != nil, let letter = own, RemoteKeyLayout.isLetterOutsideLatin(letter) { own = nil }
        guard let base = own ?? position else { return nil }
        var character = RemoteKeyLayout.small(base)
        if shift {
            character = RemoteKeyLayout.shifted(character)
            if let own, press.modifiers.contains(.shift), !press.modifiers.contains(.option),
               let reported = RemoteKeyLayout.typeable(press.characters), reported != own,
               !own.isLetter || !reported.isLetter {
                character = reported
            }
        }
        guard var stroke = RemoteKeyLayout.stroke(for: character) else { return nil }
        stroke.wantShift = nil
        return stroke
    }

    private mutating func release(_ id: RemoteKeyPress.ID, _ out: inout [RemoteKeyEvent]) {
        guard let record = pressed.removeValue(forKey: id) else { return }
        if repeating?.id == id { repeating = nil }
        switch record {
        case .nothing:
            break
        case .modifier(let keysym):
            if held.drop(keysym, for: .press(id)) { emit(keysym, false, &out) }
        case .keys(let stroke), .shortcutKeys(let stroke, _):
            for keysym in stroke.keysyms.reversed() where held.drop(keysym, for: .press(id)) {
                emit(keysym, false, &out)
            }
        }
        if oneShotHolder == .press(id) { releaseOneShots(&out) }
        // A modifier known only from a key's flags lasts as long as hardware
        // keys that type are down: its own release may never be reported.
        if id.source == .hardware, !pressed.keys.contains(where: {
            $0.source == .hardware && RemoteKeyLayout.modifier(forUsage: $0.usage) == nil
        }) {
            dropFlagModifiers(&out)
        }
    }

    private mutating func repeatKey(_ id: RemoteKeyPress.ID, _ out: inout [RemoteKeyEvent]) {
        // Control, Alt or Super went down or came up since the key did: it
        // would now be another combination, which nobody pressed (a "z" typed
        // after Command-Z, a Command-W after a held "w"). The repeat is over;
        // the key stays down until it comes up.
        guard let chord = repeating?.chord, chord == chordsDown else {
            repeating = nil
            return
        }
        switch pressed[id] {
        case .keys(let stroke)?:
            repeatStroke(stroke, &out)
        case .shortcutKeys(let stroke, let press)?:
            // A key in a shortcut has no Shift fix: Shift is the user's and
            // part of the shortcut. So it repeats as what it is under the
            // Shift that is down now. Shift let go of (or pressed) since the
            // key went down then changes the key, as on a real keyboard, and
            // a letter's case still agrees with Shift.
            if let now = shortcutStroke(for: press, shift: shiftDown), now != stroke {
                for keysym in stroke.keysyms.reversed() where held.drop(keysym, for: .press(id)) {
                    emit(keysym, false, &out)
                }
                self.press(now, hold: id, &out)
                pressed[id] = .shortcutKeys(now, press)
            } else {
                repeatStroke(stroke, &out)
            }
        default:
            repeating = nil
            return
        }
        repeating = (id, clock + configuration.repeatInterval, chord)
    }

    /// Up, then down again: one more press, with nothing in it that the
    /// backend's contract does not already allow. What a host that also
    /// repeats held keys by itself makes of it has not been observed;
    /// `Configuration.repeatsHeldKeys` is the switch for such a host.
    private mutating func repeatStroke(_ stroke: RemoteKeyLayout.Stroke, _ out: inout [RemoteKeyEvent]) {
        for keysym in stroke.keysyms.reversed() where held.isDown(keysym) { emit(keysym, false, &out) }
        let fix = fixShift(stroke.wantShift, &out)
        for keysym in stroke.keysyms where held.isDown(keysym) { emit(keysym, true, &out) }
        restoreShift(fix, &out)
    }

    /// Makes the hardware modifiers that are down on the host agree with
    /// what a key press says is held. A modifier whose own press never
    /// arrived goes down; one whose release never arrived comes up.
    private mutating func reconcile(with flags: RemoteModifierFlags, _ out: inout [RemoteKeyEvent]) {
        let pairs: [(RemoteModifier, RemoteModifierFlags)] = [
            (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
        ]
        for (modifier, flag) in pairs {
            let reported = flags.contains(flag)
            let known = hardwareHolds(modifier) || holdsByFlag(modifier)
            if reported, !known, let keysym = keysym(for: modifier, right: false) {
                if held.hold(keysym, for: .flag(modifier)) { emit(keysym, true, &out) }
            } else if !reported, known {
                for id in pressed.keys.sorted(by: { $0.usage < $1.usage })
                where id.source == .hardware && RemoteKeyLayout.modifier(forUsage: id.usage)?.modifier == modifier {
                    if case .modifier(let keysym)? = pressed.removeValue(forKey: id),
                       held.drop(keysym, for: .press(id)) {
                        emit(keysym, false, &out)
                    }
                }
                drop(modifier, owner: .flag(modifier), &out)
            }
        }
    }

    private func hardwareHolds(_ modifier: RemoteModifier) -> Bool {
        pressed.keys.contains {
            $0.source == .hardware && RemoteKeyLayout.modifier(forUsage: $0.usage)?.modifier == modifier
        }
    }

    private func holdsByFlag(_ modifier: RemoteModifier) -> Bool {
        guard let keysym = keysym(for: modifier, right: false) else { return false }
        return held.owners(of: keysym).contains(.flag(modifier))
    }

    private mutating func dropFlagModifiers(_ out: inout [RemoteKeyEvent]) {
        for modifier in [RemoteModifier.command, .shift, .option, .control] {
            drop(modifier, owner: .flag(modifier), &out)
        }
    }

    // MARK: Modifiers of a key bar

    private mutating func modifierTapped(_ modifier: RemoteModifier, at time: TimeInterval, _ out: inout [RemoteKeyEvent]) {
        switch sticky[modifier] ?? .off {
        case .off:
            sticky[modifier] = .armed
            armedAt[modifier] = time
        case .armed:
            if let index = engaged.firstIndex(of: modifier) {
                // Tapped while a held key or a click is using it: off now.
                engaged.remove(at: index)
                drop(modifier, owner: .oneShot(modifier), &out)
                sticky[modifier] = nil
                armedAt[modifier] = nil
            } else if time - (armedAt[modifier] ?? time) <= configuration.doubleTapWindow {
                // Locked: down on the host from now on.
                sticky[modifier] = .locked
                armedAt[modifier] = nil
                if let keysym = keysym(for: modifier, right: false), held.hold(keysym, for: .sticky(modifier)) {
                    emit(keysym, true, &out)
                }
            } else {
                // Tapped again later: off. Nothing was sent for it.
                sticky[modifier] = nil
                armedAt[modifier] = nil
            }
        case .locked:
            drop(modifier, owner: .sticky(modifier), &out)
            sticky[modifier] = nil
        }
    }

    /// The armed modifiers that the next key or click will take down.
    private var pendingOneShots: [RemoteModifier] {
        guard oneShotHolder == .none else { return [] }
        return Self.oneShotOrder.filter { sticky[$0] == .armed }
    }

    /// Armed modifiers go down for the key or click that is about to happen.
    /// Returns whether any did, so the caller knows it has to release them.
    /// While a held key or a click already uses some, nothing changes.
    private mutating func engageOneShots(_ out: inout [RemoteKeyEvent]) -> Bool {
        let pending = pendingOneShots
        guard !pending.isEmpty else { return false }
        for modifier in pending {
            if let keysym = keysym(for: modifier, right: false), held.hold(keysym, for: .oneShot(modifier)) {
                emit(keysym, true, &out)
            }
        }
        engaged = pending
        return true
    }

    /// The key or click the armed modifiers were for is over: they come up
    /// and go off.
    private mutating func releaseOneShots(_ out: inout [RemoteKeyEvent]) {
        for modifier in engaged.reversed() {
            drop(modifier, owner: .oneShot(modifier), &out)
            sticky[modifier] = nil
            armedAt[modifier] = nil
        }
        engaged.removeAll()
        oneShotHolder = .none
    }

    private mutating func drop(_ modifier: RemoteModifier, owner: RemoteHeldKeys.Owner, _ out: inout [RemoteKeyEvent]) {
        guard let keysym = keysym(for: modifier, right: false) else { return }
        if held.drop(keysym, for: owner) { emit(keysym, false, &out) }
    }

    // MARK: Small things

    private static let oneShotOrder: [RemoteModifier] = [.control, .option, .shift, .command, .windows, .function]

    /// The modifiers that make a key a shortcut.
    private static let chordKeysyms: Set<RemoteKeysym> = [
        .controlLeft, .controlRight, .altLeft, .altRight, .superLeft, .superRight,
    ]

    private static let modifierKeysyms: Set<RemoteKeysym> = chordKeysyms.union([.shiftLeft, .shiftRight])

    /// The keysym a modifier sends. Nil for fn, which sends nothing.
    private func keysym(for modifier: RemoteModifier, right: Bool) -> RemoteKeysym? {
        switch modifier {
        case .shift: return right ? .shiftRight : .shiftLeft
        case .control: return right ? .controlRight : .controlLeft
        case .option: return right ? .altRight : .altLeft
        case .command:
            if configuration.commandSendsControl { return right ? .controlRight : .controlLeft }
            return right ? .superRight : .superLeft
        case .windows: return right ? .superRight : .superLeft
        case .function: return nil
        }
    }

    private var shiftDown: Bool {
        held.isDown(.shiftLeft) || held.isDown(.shiftRight)
    }

    /// The Control, Alt and Super keys that are down on the host.
    private var chordsDown: Set<RemoteKeysym> {
        Self.chordKeysyms.intersection(held.downKeysyms)
    }

    /// One of them is down: the next key is a shortcut.
    private var chordDown: Bool { !chordsDown.isEmpty }

    /// fn is armed or locked, or a drawn fn key is down.
    private var functionLayerOn: Bool {
        (sticky[.function] ?? .off) != .off
            || pressed[RemoteKeyPress.ID(source: .drawn, usage: RemoteKeyPress.functionKeyUsage)] != nil
    }

    private mutating func emit(_ keysym: RemoteKeysym, _ down: Bool, _ out: inout [RemoteKeyEvent]) {
        out.append(RemoteKeyEvent(keysym: keysym, down: down))
    }
}

/// What is down on the host, and who wants it down. A key goes down for its
/// first holder and comes up when its last holder lets go, so a Shift locked
/// on a key bar outlives a hardware Shift that is pressed and released while
/// it is locked.
struct RemoteHeldKeys: Sendable {
    enum Owner: Hashable, Sendable {
        /// A physical key that is down.
        case press(RemoteKeyPress.ID)
        /// A hardware modifier known only from a key press's flags.
        case flag(RemoteModifier)
        /// A modifier locked on a key bar.
        case sticky(RemoteModifier)
        /// A modifier armed on a key bar, down for one key or click.
        case oneShot(RemoteModifier)
        /// A shortcut that is being sent.
        case shortcut
        /// Shift pressed for one character.
        case synthetic
    }

    private struct Entry: Sendable {
        var keysym: RemoteKeysym
        var owners: [Owner]
        /// Wanted down, but taken up for a moment (Shift around a character
        /// that needs it up, modifiers around literal text).
        var masked: Bool
    }

    private var entries: [Entry] = []

    func isDown(_ keysym: RemoteKeysym) -> Bool {
        entries.contains { $0.keysym == keysym && !$0.masked }
    }

    /// Wanted down by somebody, and taken up for a moment.
    func isMasked(_ keysym: RemoteKeysym) -> Bool {
        entries.contains { $0.keysym == keysym && $0.masked }
    }

    func owners(of keysym: RemoteKeysym) -> [Owner] {
        entries.first { $0.keysym == keysym }?.owners ?? []
    }

    var downKeysyms: [RemoteKeysym] {
        entries.filter { !$0.masked }.map(\.keysym)
    }

    /// Returns true when the key has to go down on the host now.
    mutating func hold(_ keysym: RemoteKeysym, for owner: Owner) -> Bool {
        if let index = entries.firstIndex(where: { $0.keysym == keysym }) {
            if !entries[index].owners.contains(owner) { entries[index].owners.append(owner) }
            return false
        }
        entries.append(Entry(keysym: keysym, owners: [owner], masked: false))
        return true
    }

    /// Returns true when the key has to come up on the host now.
    mutating func drop(_ keysym: RemoteKeysym, for owner: Owner) -> Bool {
        guard let index = entries.firstIndex(where: { $0.keysym == keysym }),
              let position = entries[index].owners.firstIndex(of: owner) else { return false }
        entries[index].owners.remove(at: position)
        guard entries[index].owners.isEmpty else { return false }
        let wasMasked = entries[index].masked
        entries.remove(at: index)
        return !wasMasked
    }

    /// Takes a key up for a moment without forgetting who holds it. Returns
    /// true when an up has to be sent.
    mutating func mask(_ keysym: RemoteKeysym) -> Bool {
        guard let index = entries.firstIndex(where: { $0.keysym == keysym }), !entries[index].masked else {
            return false
        }
        entries[index].masked = true
        return true
    }

    /// Puts a masked key back. Returns true when a down has to be sent: the
    /// key still has a holder.
    mutating func unmask(_ keysym: RemoteKeysym) -> Bool {
        guard let index = entries.firstIndex(where: { $0.keysym == keysym }), entries[index].masked else {
            return false
        }
        entries[index].masked = false
        return true
    }

    mutating func removeAll() {
        entries.removeAll()
    }
}
