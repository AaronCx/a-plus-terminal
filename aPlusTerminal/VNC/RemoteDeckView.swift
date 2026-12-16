import RemoteCore
import UIKit

/// The laptop pose's lower pane as one UIKit view: the drawn keyboard (this
/// view takes its touches and hands them to `RemoteDeckInput`) and the
/// trackpad, a `VNCTrackpadView` above it.
///
/// One view with raw touches, like the trackpad, and not a control per key:
/// any number of fingers, each with its own key, a gap between two caps that
/// still hits a key, and one place that says what a slide or a cancelled
/// touch does.
final class RemoteDeckView: UIView {
    let input = RemoteDeckInput()
    let trackpad = VNCTrackpadView(identifier: "monitorTrackpad", label: "Trackpad")
    /// A touch began on the keys: the screen makes sure the keys' focus is
    /// where it should be, as for a touch on the canvas.
    var onTouch: () -> Void = {}

    private let feedback = MonitorKeyFeedback()
    /// The caps, in a view of their own so that they dim together.
    private let caps = UIView()
    private var capViews: [RemoteDeckCapView] = []
    private var elements: [KeyElement] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true          // both flags default to NO (UIView.h)
        isExclusiveTouch = false
        backgroundColor = .black
        // Like the key bar: the Monitor is a black surface whatever the
        // app's theme.
        overrideUserInterfaceStyle = .dark
        accessibilityIdentifier = "monitor.deck"
        accessibilityLabel = "Keyboard"
        accessibilityContainerType = .semanticGroup
        caps.isUserInteractionEnabled = false
        addSubview(caps)
        trackpad.backgroundColor = .tertiarySystemFill
        trackpad.layer.cornerRadius = 14
        trackpad.layer.cornerCurve = .continuous
        addSubview(trackpad)
        feedback.attach(to: self)
        input.onHaptic = { [weak self] haptic in
            switch haptic {
            case .key: self?.feedback.keyActed(click: false)
            case .modifierLocked: self?.feedback.modifierLocked(click: false)
            }
        }
        input.onChange = { [weak self] in self?.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    /// Wires the deck to a session, once.
    func attach(to session: VNCMonitorSession) {
        guard input.session !== session else { return }
        input.session = session
        trackpad.onPointer = { [weak session] action, point in
            session?.sendPointer(action, at: point, from: .deckTrackpad)
        }
        trackpad.cursor = { [weak session] in session?.cursorPosition }
    }

    func show(_ model: RemoteDeckInput.Model, framebufferSize: CGSize) {
        let wasLive = input.model?.live
        trackpad.framebufferSize = framebufferSize
        if trackpad.frame != model.layout.trackpad { trackpad.frame = model.layout.trackpad }
        if wasLive != model.live {
            if !model.live { trackpad.cancel() }
            trackpad.isUserInteractionEnabled = model.live
            trackpad.isAccessibilityElement = model.live
        }
        input.model = model
    }

    // MARK: Touches

    /// UIKit keeps one touch object for as long as a finger is down; its
    /// address is the finger's number.
    private static func number(of touch: UITouch) -> Int { Int(bitPattern: ObjectIdentifier(touch)) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouch()
        input.landed(touches.map { (Self.number(of: $0), $0.location(in: self)) })
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { input.moved(Self.number(of: touch), to: touch.location(in: self)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        input.lifted(Set(touches.map(Self.number)))
    }

    /// "You must handle cancelled touches" (UIResponder.h): a key whose up
    /// never came would stay down on the host.
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        input.cancelled(Set(touches.map(Self.number)))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            input.letGo()
            trackpad.cancel()
        } else {
            feedback.prepare()
        }
    }

    // MARK: Drawing

    private func refresh() {
        guard let model = input.model else { return }
        if capViews.count != input.keys.count {
            capViews.forEach { $0.removeFromSuperview() }
            capViews = input.keys.map { _ in RemoteDeckCapView() }
            capViews.forEach(caps.addSubview)
            // Made once and kept: VoiceOver's place on a key must not be lost
            // because a modifier changed. Both pages have as many keys.
            elements = input.keys.indices.map { index in
                let element = KeyElement(accessibilityContainer: self)
                element.onActivate = { [weak self] in self?.input.activate(index) ?? false }
                return element
            }
        }
        caps.frame = bounds
        caps.alpha = model.live ? 1 : 0.4
        for index in input.keys.indices {
            let place = input.places[index], look = input.look(of: index)
            let frame = onPixels(place.cap)
            if capViews[index].frame != frame { capViews[index].frame = frame }
            capViews[index].unit = model.layout.unit
            capViews[index].look = look
            describe(elements[index], as: input.keys[index], at: place.cell, look: look, live: model.live)
        }
    }

    /// The layout is exact; what is drawn starts and ends on whole pixels.
    private func onPixels(_ rect: CGRect) -> CGRect {
        let scale = max(1, traitCollection.displayScale)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let x = snap(rect.minX), y = snap(rect.minY)
        return CGRect(x: x, y: y, width: snap(rect.maxX) - x, height: snap(rect.maxY) - y)
    }

    // MARK: Accessibility: every key is an element

    override var accessibilityElements: [Any]? {
        get { elements + (trackpad.isAccessibilityElement ? [trackpad] : []) }
        set {}
    }

    private func describe(_ element: KeyElement, as key: RemoteDeckKey, at cell: CGRect,
                          look: RemoteDeckInput.Look, live: Bool) {
        element.accessibilityFrameInContainerSpace = cell
        element.accessibilityIdentifier = key.id
        element.accessibilityLabel = look.label
        var traits: UIAccessibilityTraits = .keyboardKey
        if look.highlighted || look.light { traits.insert(.selected) }
        if !live { traits.insert(.notEnabled) }
        element.accessibilityTraits = traits
        if let modifier = input.stickyModifier(of: key) {
            element.accessibilityValue = RemoteKeyBar.spoken(input.session?.modifierStates[modifier] ?? .off)
            element.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Lock") { [weak self, weak element] _ in
                guard let self, let index = self.elements.firstIndex(where: { $0 === element }) else { return false }
                return self.input.lock(index)
            }]
        } else {
            let isSwitch = key.id == RemoteDeckKeys.capsLockID || key.action == .switchRow
            element.accessibilityValue = isSwitch ? (look.light || look.highlighted ? "on" : "off") : nil
            element.accessibilityCustomActions = nil
        }
    }

    private final class KeyElement: UIAccessibilityElement {
        var onActivate: () -> Bool = { false }
        override func accessibilityActivate() -> Bool { onActivate() }
    }
}

/// One cap as it is drawn. It takes no touches and knows nothing: the deck
/// gives it a frame and a look. A press changes one background colour and
/// draws nothing again, and nothing is ever drawn outside the cap.
final class RemoteDeckCapView: UIView {
    var look: RemoteDeckInput.Look? {
        didSet { if look != oldValue { apply(from: oldValue) } }
    }
    var unit: CGFloat = 0 {
        didSet { if unit != oldValue, let look { draw(look.face) } }
    }

    private let upper = UILabel(), lower = UILabel(), symbol = UIImageView()
    private let lockBar = UIView(), light = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 6
        for label in [upper, lower] {
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            // A five-letter legend ("F1–12", "altF4") at the narrowest key
            // unit the layout takes, 26 points, needs 0.58 of the 9-point
            // floor. On the Duo nothing shrinks below 0.7.
            label.minimumScaleFactor = 0.55
            label.baselineAdjustment = .alignCenters
        }
        symbol.contentMode = .center
        lockBar.backgroundColor = .white
        lockBar.layer.cornerRadius = 1
        light.backgroundColor = .systemGreen
        light.layer.cornerRadius = 2.5
        [upper, lower, symbol, lockBar, light].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.insetBy(dx: 2, dy: 0)
        if case .pair? = look?.face {
            // Two lines that meet in the middle of the cap.
            let line = min(bounds.height / 2, (unit * 0.40).rounded())
            upper.frame = CGRect(x: area.minX, y: bounds.midY - line, width: area.width, height: line)
            lower.frame = CGRect(x: area.minX, y: bounds.midY, width: area.width, height: line)
        } else {
            lower.frame = area
        }
        symbol.frame = bounds
        lockBar.frame = CGRect(x: bounds.midX - 7, y: bounds.maxY - 6, width: 14, height: 2)
        light.frame = CGRect(x: 6, y: 6, width: 5, height: 5)
    }

    private func apply(from old: RemoteDeckInput.Look?) {
        guard let look else { return }
        if look.face != old?.face { draw(look.face) }
        let ink: UIColor = look.highlighted ? .white : .label
        lower.textColor = ink
        upper.textColor = look.highlighted ? .white : .secondaryLabel
        symbol.tintColor = ink
        lockBar.isHidden = !look.locked
        light.isHidden = !look.light
        let fill: UIColor = look.highlighted ? tintColor : (look.pressed ? .systemGray2 : .tertiarySystemFill)
        if old?.pressed == true, !look.pressed {
            // Down shows at once; up fades, so that the quickest tap is seen.
            UIView.animate(withDuration: 0.12, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.backgroundColor = fill
            }
        } else {
            layer.removeAllAnimations()
            backgroundColor = fill
        }
    }

    /// Legends shrink with a narrow key unit, all of them alike. They do not
    /// follow Dynamic Type, like the key bar's: a cap cannot grow.
    private func draw(_ face: RemoteDeckKey.Face) {
        func font(_ ratio: CGFloat) -> UIFont {
            .monospacedSystemFont(ofSize: max(9, (unit * ratio).rounded()), weight: .medium)
        }
        upper.text = nil
        lower.text = nil
        symbol.image = nil
        switch face {
        case .text(let text):
            lower.font = font(text.count <= 1 ? 0.36 : (text.count <= 3 ? 0.29 : 0.245))
            lower.text = text
        case .pair(let shifted, let plain):
            upper.font = font(0.31)
            lower.font = font(0.31)
            upper.text = shifted
            lower.text = plain
        case .symbol(let name):
            symbol.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(
                pointSize: max(9, (unit * 0.34).rounded()), weight: .medium))
        }
        setNeedsLayout()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        if look?.highlighted == true { backgroundColor = tintColor }
    }
}
