import SwiftUI
import SwiftTerm

/// SwiftTerm view with an insert hook so the accessory bar's sticky Ctrl can
/// turn the next typed character into a control byte.
final class TerminalEmulatorView: TerminalView {
    var interceptInsert: ((String) -> Bool)?
    /// Takes the text of a paste that did not come from the key bar.
    var pasteText: ((String) -> Void)?
    /// Selecting and copying text; nil only while the view is being made.
    private(set) var textSelection: TerminalSelection?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Its own scroll delegate: `scrollViewDidEndDecelerating` below.
        delegate = self
        // On by default in SwiftTerm, and not something the app offers: a tap
        // on a prompt the shell marked with OSC 133 types arrow keys to move
        // the cursor there. Its guard against typing into a running program
        // sees only what goes through the view's `send(data:)`, so not the
        // key bar, Paste or dictation.
        getTerminal().semanticPromptClickBehavior = .disabled
        // The colour behind the text, which the view's layer has anyway.
        // SwiftTerm calls it clear, and since 1.21.0 it draws the character
        // under a block cursor in it: that one could not be seen. The colour
        // of that character (`caretTextColor`) is no way out, because a
        // program that ends resets it (OSC 112).
        nativeBackgroundColor = .black
        // SwiftTerm's own selection only holds a place, see `TerminalSelection`.
        selectionHandleColor = .clear
        textSelection = TerminalSelection(view: self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
    /// ScrollBridge's pan recognizer. SwiftTerm registers its press/drag mouse
    /// pan lazily — the moment an app enables mouse reporting (tmux `mouse on`)
    /// — which is after ScrollBridge attached. Any pan added later must yield
    /// to the wheel bridge or drags become copy-mode selections.
    weak var priorityPan: UIPanGestureRecognizer?

    override func insertText(_ text: String) {
        if interceptInsert?(text) == true { return }
        super.insertText(text)
    }

    /// Command-V and Paste in the edit menu. SwiftTerm marks the text for a
    /// program that asks for it, but leaves control characters in: text with
    /// the end mark in it would pass the rest off as typing.
    override func paste(_ sender: Any?) {
        textSelection?.clear()
        guard let pasteText else { return super.paste(sender) }
        if let text = UIPasteboard.general.string { pasteText(text) }
    }

    /// Command-C and Command-A.
    override func copy(_ sender: Any?) {
        textSelection?.copyText()
    }

    override func selectAll(_ sender: Any?) {
        textSelection?.selectAll()
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { textSelection?.accessibilityActions ?? super.accessibilityCustomActions }
        set { super.accessibilityCustomActions = newValue }
    }

    /// Hardware keys that SwiftTerm 1.21.0 sends in another way than 1.13.0
    /// did, and that the app keeps as they were. A program that switched on
    /// the kitty keyboard protocol asked for the new way, and gets it.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let terminal = getTerminal()
        let keys = presses.compactMap(\.key)
        guard terminal.keyboardEnhancementFlags.isEmpty, let key = keys.first else {
            return super.pressesBegan(presses, with: event)
        }

        // The number pad types, like every other key with a character: the
        // press goes up the responder chain to UIKit's text input, which
        // calls `insertText`. SwiftTerm encodes these keys itself, past
        // `interceptInsert`, and as ESC O q for a program that switched on
        // application keypad mode.
        if keys.allSatisfy(Self.typesOnTheNumberPad) {
            next?.pressesBegan(presses, with: event)
            return
        }

        // Command with a key that types nothing sends that key; SwiftTerm
        // sends nothing. Page Up and Page Down stay themselves with any
        // modifier; SwiftTerm scrolls only without one. While an input method
        // composes, the key is its own.
        let modifiers = key.modifierFlags.intersection([.shift, .control, .alternate, .command])
        let isPageKey = [.keyboardPageUp, .keyboardPageDown].contains(key.keyCode)
        if keys.count == 1, markedTextRange == nil,
           isPageKey ? !modifiers.isEmpty : [.command, [.command, .shift]].contains(modifiers),
           sendWithoutModifiers(key) {
            return
        }

        // Option with Left or Right sends ESC b or ESC f, the word jump every
        // shell binds. SwiftTerm sends ESC[1;3D or ESC[1;3C, which zsh does
        // not bind, unless `optionAsMetaKey` is off: it then still sends the
        // old pair.
        let jumpsAWord = optionAsMetaKey && keys.contains {
            [.keyboardLeftArrow, .keyboardRightArrow].contains($0.keyCode) && $0.modifierFlags.contains(.alternate)
        }
        if jumpsAWord { optionAsMetaKey = false }
        super.pressesBegan(presses, with: event)
        if jumpsAWord { optionAsMetaKey = true }
    }

    private static let keysThatTypeNothing: [UIKeyboardHIDUsage: TerminalKey] = [
        .keyboardUpArrow: .up, .keyboardDownArrow: .down, .keyboardLeftArrow: .left, .keyboardRightArrow: .right,
        .keyboardHome: .home, .keyboardEnd: .end, .keyboardPageUp: .pageUp, .keyboardPageDown: .pageDown,
        .keyboardEscape: .esc, .keyboardTab: .tab,
    ]

    /// What 1.13.0 did with these keys. (Of the function keys, F10 sent F9
    /// there and F12 nothing: here they are themselves.) `false` for every
    /// other key, which is the system's.
    private func sendWithoutModifiers(_ key: UIKey) -> Bool {
        let applicationCursor = getTerminal().applicationCursor
        let functionKey = key.keyCode.rawValue - UIKeyboardHIDUsage.keyboardF1.rawValue
        if EscapeSequences.cmdF.indices.contains(functionKey) {
            send(EscapeSequences.cmdF[functionKey])
        } else if key.keyCode == .keyboardDeleteForward {
            send(EscapeSequences.cmdDelKey)
        } else if key.keyCode == .keyboardTab, key.modifierFlags.contains(.shift) {
            send(EscapeSequences.cmdBackTab)
        } else if key.keyCode == .keyboardPageUp, !applicationCursor {
            pageUp()
        } else if key.keyCode == .keyboardPageDown, !applicationCursor {
            pageDown()
        } else if let same = Self.keysThatTypeNothing[key.keyCode] {
            send(same.bytes(applicationCursor: applicationCursor))
        } else {
            return false
        }
        return true
    }

    private static func typesOnTheNumberPad(_ key: UIKey) -> Bool {
        // "/", "*", "-", "+", Enter, 1 to 9, 0 and "." follow one another.
        let onThePad = (UIKeyboardHIDUsage.keypadSlash.rawValue...UIKeyboardHIDUsage.keypadPeriod.rawValue)
            .contains(key.keyCode.rawValue)
            || [.keypadEqualSign, .keypadEqualSignAS400, .keypadComma].contains(key.keyCode)
        return onThePad && key.modifierFlags.isDisjoint(with: [.control, .alternate, .command])
    }

    /// The host is never trusted with SwiftTerm's privileged requests. One of
    /// them, the checksum of a screen area (DECRQCRA, `CSI … * y`), ends the
    /// app in 1.21.0 when the cells of that area hold many stacked high code
    /// points: the sum overflows, and any program or file shown in the
    /// terminal can bring that about. Refused, it is answered with 0000.
    /// Upstream fixed the sum in commit 1eadf7df, which no 1.x release has
    /// yet; once the pinned release has it, this may go. `false` also drops
    /// OSC 7 and OSC 6 (the host's folder and document), which the app makes
    /// no use of; a feature that needs them needs that release first.
    override func isProcessTrusted(source: Terminal) -> Bool { false }

    /// True while the emulator itself is writing to the pty. In SwiftTerm
    /// 1.21.0 every such write — a reply to a query in the output (DA, DSR
    /// and cursor position, mode reports, colors, window ops, the terminal's
    /// name and version, kitty keyboard flags and graphics), a mode-1004
    /// focus report (also the one sent as soon as a program asks for them),
    /// or a mouse report — goes through `Terminal.sendResponse` /
    /// `setTerminalFocus` to this `send(source:data:)`. Typing (soft and
    /// hardware keyboard, kitty encoding included), paste, dictation and the
    /// accessory keys go through the view's `send(data:)` or the bridge and
    /// never set it; `Terminal.sendUserInput` would, so the app must not use
    /// it. Marked HERE, the one funnel, rather than around the pumps' `feed`
    /// calls, so no output path can forget to mark its replies. A SwiftTerm
    /// bump must re-check that split.
    private(set) var isEmulatorWriting = false

    override func send(source: Terminal, data: ArraySlice<UInt8>) {
        isEmulatorWriting = true
        defer { isEmulatorWriting = false }
        super.send(source: source, data: data)
    }

    /// Drops the rows that a smaller grid left over. After the grid shrinks,
    /// SwiftTerm 1.21.0 keeps the rows it took off the end in its row store,
    /// and does not bring them to the new width when the grid later grows;
    /// 1.13.0 did. A row that comes back narrower than the grid must never
    /// happen. This may go once a pinned release does this itself.
    ///
    /// The history is made exactly as long as the rows there are, then as
    /// long as it was, which moves nothing. Called after every change of the
    /// grid; only the normal screen has a history, so a change under the
    /// alternate screen is followed up in `bufferActivated(source:)`.
    private func dropLeftoverRows(of terminal: Terminal) {
        guard !terminal.isCurrentBufferAlternate else { return }
        var rows = terminal.getTopVisibleRow() + terminal.rows
        while terminal.bufferLine(atRow: rows) != nil { rows += 1 }
        while rows > 0, terminal.bufferLine(atRow: rows - 1) == nil { rows -= 1 }
        let history = terminal.options.scrollback
        terminal.changeScrollback(max(0, rows - terminal.rows))
        terminal.changeScrollback(history)
    }

    /// SwiftTerm calls this, synchronously, for a change of the grid that does
    /// not come from the layout, such as a new font size.
    override func sizeChanged(source: Terminal) {
        dropLeftoverRows(of: source)
        textSelection?.clear()
        super.sizeChanged(source: source)
    }

    /// SwiftTerm calls this, synchronously, when it switches between the normal
    /// and the alternate screen, and after a reset. It goes to the newest line
    /// itself, but not while a finger is down, which cannot know of the other
    /// screen.
    override func bufferActivated(source: Terminal) {
        dropLeftoverRows(of: source)
        #if MESHYY
        noteBufferSwitch(alternate: source.isCurrentBufferAlternate)
        #endif
        super.bufferActivated(source: source)
        showNewestLine()
    }

    // MARK: - Where the view rests

    // At the newest line, following the output, or a number of points above it:
    // `below`. Whatever changes the size or the rows (a fold, the keyboard, a
    // rotation, a font, a clear, another screen) ends with `rest(below:)`.

    private var rowHeight: CGFloat {
        getOptimalFrameSize().height / CGFloat(max(getTerminal().rows, 1))
    }

    /// The height of what is on screen: the view's, or the grid's for a view
    /// that is lower. SwiftTerm keeps one row at a height of 0, and all of
    /// them at 0 by 0.
    private var viewportHeight: CGFloat {
        max(bounds.height, getOptimalFrameSize().height)
    }

    /// The scrollback below the viewport, in points. SwiftTerm keeps the number
    /// of the top row, which is another place as soon as lines wrap differently
    /// or a shrink pushes rows into the scrollback.
    private var below: CGFloat {
        contentSize.height - viewportHeight - contentOffset.y
    }

    /// Rests the view with `below` points under it, or as close as there are
    /// rows; less than a line is the newest line. `scrollTo` goes there, unless
    /// a finger is down, and brings `contentSize` up to date. Any other place
    /// the view takes as a finger would (`isTracking`): SwiftTerm follows
    /// `contentOffset` only then, and would return to the row it knows with the
    /// next output.
    private func rest(below: CGFloat) {
        scrollTo(row: .max, notifyAccessibility: false)
        let newest = max(0, contentSize.height - viewportHeight)
        let offsetY = below < rowHeight ? newest : max(0, newest - below)
        guard offsetY < newest || isTracking else { return }
        isPlacing = true
        contentOffset.y = offsetY
        isPlacing = false
    }

    private var isPlacing = false
    /// `dynamic`, so that a test can stand in for the finger.
    override dynamic var isTracking: Bool { isPlacing || super.isTracking }

    /// `below` as it was before the view got a new size, until it is laid out
    /// at that size. 0 before the first layout: a new view is at the newest
    /// line.
    private var belowBeforeNewSize: CGFloat? = 0

    /// UIKit moves a view that a new height leaves past the end of its content
    /// right here, before `layoutSubviews`, which can no longer tell a view
    /// that was at the newest line from one the person scrolled up.
    override var frame: CGRect {
        willSet { rememberThePlace(before: newValue.size) }
    }

    override var bounds: CGRect {
        willSet { rememberThePlace(before: newValue.size) }
    }

    private func rememberThePlace(before size: CGSize) {
        guard belowBeforeNewSize == nil, size != bounds.size else { return }
        belowBeforeNewSize = belowToKeep
    }

    /// Also when the height changes by less than a row and the grid not at all:
    /// SwiftTerm does nothing then, and the newest line would be cut off.
    override func layoutSubviews() {
        let terminal = getTerminal()
        let gridBefore = (cols: terminal.cols, rows: terminal.rows)
        super.layoutSubviews()
        if terminal.cols != gridBefore.cols || terminal.rows != gridBefore.rows {
            dropLeftoverRows(of: terminal)
            textSelection?.clear()
        }
        textSelection?.layOut()
        guard let below = belowBeforeNewSize else { return }
        belowBeforeNewSize = nil
        rest(below: below)
    }

    /// Back to the newest line, following the output from there. Without a
    /// scrollback that is the screen, which a view can have lost too.
    func showNewestLine() {
        if belowBeforeNewSize != nil { belowBeforeNewSize = 0 }
        rest(below: 0)
    }

    /// SwiftTerm calls this once for each batch of output it draws, which is
    /// where a view whose rows are gone goes to the newest line. A program can
    /// throw the scrollback away (ESC[3J, which `clear` sends); SwiftTerm then
    /// takes the rows out and leaves the view where they were: a blank screen,
    /// until enough output scrolls. A view the person scrolled up stays there
    /// as long as its rows exist, and a finger on the glass comes first.
    override func setNeedsDisplay(_ rect: CGRect) {
        super.setNeedsDisplay(rect)
        textSelection?.screenChanged()
        guard belowBeforeNewSize == nil else { return }  // the layout does it
        if isTracking { catchUpWhenTheFingerLifts() } else { catchUp() }
    }

    private var itsRowsAreGone: Bool {
        let rowsBefore = Int((contentSize.height / rowHeight).rounded())
        return getTerminal().bufferLine(atRow: rowsBefore - 1) == nil
    }

    private var hasLostItsPlace: Bool { hasFallenBehindUnderAFinger || itsRowsAreGone }

    /// `below`, or the newest line for a view that has lost its place: what
    /// `below` says then belongs to rows that are gone. On the other screen
    /// always the newest line: it has no history, but after a shrink SwiftTerm
    /// can keep more rows of it than the view shows.
    private var belowToKeep: CGFloat {
        hasLostItsPlace || getTerminal().isCurrentBufferAlternate ? 0 : below
    }

    private func catchUp() {
        guard hasLostItsPlace else { return }
        hasFallenBehindUnderAFinger = false
        showNewestLine()
    }

    /// Output scrolled, at the newest line, under a finger that rests.
    /// SwiftTerm leaves the view to the finger then, but takes the growing
    /// content for a scroll by it, and the view would no longer follow the
    /// output: a tap is enough for that. The other screen has no scrollback, so
    /// there a finger that rests is always at the newest line. Or it scrolled
    /// where the rows under the finger were gone, and others may be there when
    /// it lifts.
    private var hasFallenBehindUnderAFinger = false

    /// Where the newest line was when output first moved it away from under a
    /// drag that had it in view. The content grows and the view stays, so a
    /// drag that ends there ends above the newest line, but meant it.
    private var newestUnderTheDrag: CGFloat?

    /// SwiftTerm calls this, synchronously, for every line that scrolls. All
    /// but those of a region further down the screen go into the scrollback.
    override func scrolled(source: Terminal, yDisp: Int) {
        let restsAtNewestLine = !isDragging && (scrollPosition >= 1 || source.isCurrentBufferAlternate)
        if isTracking, restsAtNewestLine || itsRowsAreGone { hasFallenBehindUnderAFinger = true }
        if isDragging, scrollPosition >= 1, newestUnderTheDrag == nil {
            newestUnderTheDrag = min(contentOffset.y, max(0, contentSize.height - viewportHeight))
        }
        if let below = belowBeforeNewSize, below >= rowHeight, source.buffer.scrollTop == 0 {
            belowBeforeNewSize = below + rowHeight
        }
        super.scrolled(source: source, yDisp: yDisp)
    }

    /// From here on the person scrolls.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        hasFallenBehindUnderAFinger = false
        newestUnderTheDrag = nil
    }

    /// Scrolls by rows for a finger that holds an end of the marked text at the
    /// edge of the view, as far as there are rows; returns the points it moved.
    func scrollUnderAFinger(rows: Int) -> CGFloat {
        let before = contentOffset.y
        hasFallenBehindUnderAFinger = false
        isPlacing = true
        contentOffset.y = min(max(0, before + CGFloat(rows) * rowHeight), max(0, contentSize.height - viewportHeight))
        isPlacing = false
        return contentOffset.y - before
    }

    private var isWaitingForTheFinger = false

    /// UIKit reports the end of a drag, but not of a touch that never became
    /// one, nor when a long press took the touch over. So this looks, for as
    /// long as a finger rests on a screen that changes.
    private func catchUpWhenTheFingerLifts() {
        guard !isWaitingForTheFinger else { return }
        isWaitingForTheFinger = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            isWaitingForTheFinger = false
            if isTracking { catchUpWhenTheFingerLifts() } else { catchUp() }
        }
    }

    /// Ends at the newest line: the lines wrap differently at a new size, and
    /// SwiftTerm would keep a row number that belongs to other text.
    func setFontSize(_ size: Double) {
        font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        showNewestLine()
    }

    /// The end of a flick: SwiftTerm still has the row where the finger
    /// lifted, and the next output would take the view back there.
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        restWhereTheFingerLeftIt()
    }

    /// The same after a tap on the status bar.
    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        rest(below: belowToKeep)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }  // the end of the flick does it
        restWhereTheFingerLeftIt()
    }

    private func restWhereTheFingerLeftIt() {
        let isAtTheNewestItHad = newestUnderTheDrag.map { abs(contentOffset.y - $0) < rowHeight } ?? false
        newestUnderTheDrag = nil
        rest(below: isAtTheNewestItHad ? 0 : belowToKeep)
        redrawCursorAtNewestLine()
    }

    /// Output that arrives while the newest line is out of sight makes
    /// SwiftTerm take the cursor away, and a finger that scrolls back down
    /// does not bring it back. `scrollTo` does, but only when it changes the
    /// row, so it goes there from the row above.
    private func redrawCursorAtNewestLine() {
        guard canScroll, scrollPosition >= 1 else { return }
        scrollTo(row: getTerminal().getTopVisibleRow() - 1, notifyAccessibility: false)
        rest(below: 0)
    }

    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        if let priorityPan, gestureRecognizer !== priorityPan,
           gestureRecognizer is UIPanGestureRecognizer {
            gestureRecognizer.require(toFail: priorityPan)
        }
        // SwiftTerm's own; UIKit's are subclasses, and ScrollBridge's has a delegate.
        if type(of: gestureRecognizer) == UIPanGestureRecognizer.self, gestureRecognizer.delegate == nil,
           let drag = gestureRecognizer as? UIPanGestureRecognizer {
            textSelection?.watch(drag)
        }
    }

    #if MESHYY
    /// When the emulator's mouse-mode belief last moved (scroll trace). Every
    /// scroll bug so far was this belief diverging from the far side's, so
    /// the trace needs to say how fresh it was when a swipe was routed on it.
    ///
    /// Stamped only on an actual change: SwiftTerm calls `mouseModeChanged`
    /// on every assignment, and meshyy's `.modes` frames re-assert the same
    /// mode, so stamping every call would make an unchanged belief look as
    /// if it had just flipped.
    private(set) var lastMouseModeChangeAt: Date?
    /// The mode before the last change (nil until one happens).
    private(set) var previousMouseMode: Terminal.MouseMode?
    private var currentMouseMode: Terminal.MouseMode = .off
    /// When the emulator last switched between the primary and alt buffer
    /// (SwiftTerm reports a re-entry into the buffer already active too).
    private(set) var lastBufferSwitchAt: Date?
    private var currentBufferIsAlternate = false

    private func noteBufferSwitch(alternate: Bool) {
        guard alternate != currentBufferIsAlternate else { return }
        currentBufferIsAlternate = alternate
        lastBufferSwitchAt = Date()
    }

    override func mouseModeChanged(source: Terminal) {
        let mode = source.mouseMode
        if mode != currentMouseMode {
            previousMouseMode = currentMouseMode
            currentMouseMode = mode
            lastMouseModeChangeAt = Date()
        }
        super.mouseModeChanged(source: source)
    }
    #endif
}

/// Connects the SwiftUI layer (accessory bar, screens) to the UIKit terminal
/// view and the SSH channel. ScrollBridge (PR 6) plugs in here too.
@Observable
final class TerminalBridge {
    /// Sticky Ctrl: armed by the accessory bar, consumed by the next key.
    var ctrlActive = false
    /// Sticky tmux prefix (C-b): armed by the accessory bar, prepended to the
    /// next key — typed, ctrl-chorded, or an accessory arrow (pane nav).
    var prefixActive = false

    @ObservationIgnored weak var terminalView: TerminalEmulatorView?
    @ObservationIgnored var sendData: ((Data) -> Void)?

    func send(_ bytes: [UInt8]) {
        sendData?(Data(bytes))
    }

    func sendKey(_ key: TerminalKey) {
        let applicationCursor = terminalView?.getTerminal().applicationCursor ?? false
        let keyBytes = key.bytes(applicationCursor: applicationCursor)
        let prefix = consumePrefixBytes()
        // Sticky Ctrl arms the *next* key. Apply it to a single-byte accessory
        // key the same way the typed path does, and always disarm it so it
        // can't silently leak onto a later typed character.
        if ctrlActive {
            ctrlActive = false
            if keyBytes.count == 1, let control = Self.controlByte(forByte: keyBytes[0]) {
                send(prefix + [control])
                return
            }
        }
        send(prefix + keyBytes)
    }

    private func consumePrefixBytes() -> [UInt8] {
        guard prefixActive else { return [] }
        prefixActive = false
        return [0x02]
    }

    func paste() {
        // Never read the pasteboard synchronously on the main thread: the
        // paste-permission gate (libRPAC) can block on user consent, wedging
        // the entire UI (observed live: main thread parked in
        // dispatch_semaphore_wait under -[UIPasteboard string]).
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let text = UIPasteboard.general.string else { return }
            await MainActor.run { self?.paste(text) }
        }
    }

    func paste(_ text: String) {
        guard !text.isEmpty else { return }
        let marked = terminalView?.getTerminal().bracketedPasteMode ?? false
        send(consumePrefixBytes() + (marked ? Self.markedPaste(text) : Array(text.utf8)))
    }

    /// `text` between the marks of bracketed paste, for a program that asked
    /// for them (mode 2004): a shell then waits for Return in place of running
    /// each line, and an editor takes the lines as text. Control characters
    /// other than tab and line ends stay out. With ESC the text could carry
    /// the end mark, and Ctrl-C makes a shell drop the paste: what follows
    /// either would count as typed, and run.
    private static func markedPaste(_ text: String) -> [UInt8] {
        let kept = text.unicodeScalars.filter {
            $0.properties.generalCategory != .control || ["\t", "\n", "\r"].contains($0)
        }
        return EscapeSequences.bracketedPasteStart
            + Array(String(String.UnicodeScalarView(kept)).utf8)
            + EscapeSequences.bracketedPasteEnd
    }

    func focus() {
        terminalView?.becomeFirstResponder()
    }

    func dismissKeyboard() {
        terminalView?.resignFirstResponder()
    }

    /// Deterministic keyboard affordance: tap-to-refocus on the canvas can be
    /// swallowed by system UI, so the accessory bar button toggles instead.
    func toggleKeyboard() {
        guard let terminalView else { return }
        if terminalView.isFirstResponder {
            terminalView.resignFirstResponder()
        } else {
            terminalView.becomeFirstResponder()
        }
    }

    /// Sticky-Ctrl chord: consumes one typed character and sends its control
    /// byte instead (tap ctrl, tap C → 0x03 — Claude Code interrupt, §4.2).
    func handleInsert(_ text: String) -> Bool {
        // Chords apply to single keystrokes only. Multi-character inserts
        // (keyboard dictation results, autocomplete) must pass through
        // untouched — and must not consume an armed chord.
        guard text.count == 1 else { return false }
        let prefix = consumePrefixBytes()
        if ctrlActive {
            ctrlActive = false
            if let control = Self.controlByte(for: text) {
                send(prefix + [control])
                return true
            }
            // Unmappable chord: fall through, still honoring an armed prefix.
        }
        if !prefix.isEmpty {
            send(prefix + Array(text.utf8))
            return true
        }
        return false
    }

    private static func controlByte(for text: String) -> UInt8? {
        guard text.count == 1,
              let scalar = text.unicodeScalars.first,
              scalar.isASCII else {
            return nil
        }
        return controlByte(forByte: UInt8(scalar.value))
    }

    /// The control byte for a single ASCII byte (e.g. `c`/`C` → 0x03), or nil
    /// if it has no control mapping. Letters are normalized to uppercase.
    private static func controlByte(forByte byte: UInt8) -> UInt8? {
        let upper = (0x61...0x7A).contains(byte) ? byte - 0x20 : byte
        switch upper {
        case 0x40...0x5F:
            return upper & 0x1F
        case 0x20:
            return 0x00
        case 0x3F:
            return 0x7F
        default:
            return nil
        }
    }
}

/// Mounts a session's persistent terminal view, so emulator state survives
/// navigating away and back.
struct TerminalHostView: UIViewRepresentable {
    let session: TerminalSession
    var fontSize: Double

    func makeUIView(context: Context) -> TerminalEmulatorView {
        let view = session.terminalView
        view.setFontSize(fontSize)
        // Lets a UI test find the terminal's frame (DuoLayoutUITests checks
        // the column count against it). Not spoken by VoiceOver.
        view.accessibilityIdentifier = "terminalView"
        return view
    }

    func updateUIView(_ view: TerminalEmulatorView, context: Context) {
        if abs(view.font.pointSize - fontSize) > 0.5 {
            view.setFontSize(fontSize)
        }
    }
}
