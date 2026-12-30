import SwiftTerm

// The keys of the terminal's key bar as data, and what a touch on one does.
// The bar itself (`KeyAccessoryBar`) draws them on the Monitor's grid.

/// One key of the terminal's bar.
struct TerminalBarKey: BarKey, Equatable {
    enum Action: Equatable {
        /// Sent when the finger lifts inside the key.
        case send(TerminalKey)
        /// Sent when the finger lands, and again for as long as it stays.
        case hold(TerminalKey)
        /// Sticky: one tap arms it for the next key, another lets it go.
        case ctrl
        case prefix
        case paste
        case dictate
        case attach
        case toggleKeyboard
    }

    var id: String
    var face: KeyFace
    var label: String
    var action: Action

    init(_ name: String, _ face: KeyFace, _ label: String, _ action: Action) {
        id = "terminal.key.\(name)"
        self.face = face
        self.label = label
        self.action = action
    }

    /// The ten keys that never page, leading to trailing: those every bar
    /// has, Dictate before Attach, and the keyboard's own key at the end.
    static let fixed: [TerminalBarKey] = {
        var keys = KeyBarItem.alwaysThere.map(\.barKey)
        keys.insert(TerminalBarKey("dictate", .symbol("mic.fill"), "Dictate", .dictate), at: keys.count - 1)
        // The symbol does not say which way it goes. The bar cannot tell:
        // with a hardware keyboard the terminal has the keys, and there is no
        // keyboard on the screen to hide.
        keys.append(TerminalBarKey("keyboard", .symbol("keyboard"), "Toggle Keyboard", .toggleKeyboard))
        return keys
    }()
}

extension KeyBarItem {
    /// The item as a key of the bar.
    var barKey: TerminalBarKey {
        func key(_ face: KeyFace, _ action: TerminalBarKey.Action, label: String? = nil) -> TerminalBarKey {
            TerminalBarKey(rawValue, face, label ?? self.label, action)
        }
        return switch self {
        case .esc: key(.text("esc"), .send(.esc))
        case .tab: key(.text("tab"), .send(.tab))
        case .ctrl: key(.text("ctrl"), .ctrl)
        case .prefix: key(.text("C-b"), .prefix, label: "tmux prefix Control-B")
        case .up: key(.symbol("arrow.up"), .hold(.up))
        case .down: key(.symbol("arrow.down"), .hold(.down))
        case .left: key(.symbol("arrow.left"), .hold(.left))
        case .right: key(.symbol("arrow.right"), .hold(.right))
        case .pipe: key(.text("|"), .send(.pipe))
        case .tilde: key(.text("~"), .send(.tilde))
        case .dash: key(.text("-"), .send(.dash))
        case .paste: key(.symbol("doc.on.clipboard"), .paste)
        case .attach: key(.symbol("paperclip"), .attach)
        case .slash: key(.text("/"), .send(.slash))
        case .ctrlC: key(.text("^C"), .send(.ctrlC))
        case .ctrlD: key(.text("^D"), .send(.ctrlD))
        case .home: key(.text("home"), .send(.home))
        case .end: key(.text("end"), .send(.end))
        case .pageUp: key(.text("pgup"), .send(.pageUp))
        case .pageDown: key(.text("pgdn"), .send(.pageDown))
        }
    }
}

/// What the menu of the Attach key offers, in its order.
enum AttachSource: CaseIterable {
    case photoLibrary, files

    var label: String {
        switch self {
        case .photoLibrary: "Photo Library"
        case .files: "Files"
        }
    }

    var systemImage: String {
        switch self {
        case .photoLibrary: "photo"
        case .files: "folder"
        }
    }
}

/// What a touch on a key of the terminal's bar does.
@MainActor
struct TerminalBarTouch {
    let bridge: TerminalBridge
    let repeating: KeyRepeat
    let onDictate: () -> Void

    /// A finger landed on a key that repeats. An armed C-b goes with the first
    /// one, as with any key, and an armed ctrl goes out, which arrows know
    /// nothing of. One that is armed while the key is held waits for the next
    /// key.
    func press(_ key: TerminalBarKey, sending sent: TerminalKey) {
        repeating.press(key.id) { bridge.sendKey(sent) } again: { bridge.repeatKey(sent) }
    }

    /// It lifted, or left the key.
    func release(_ key: TerminalBarKey) {
        repeating.release(key.id)
    }

    /// A finger lifted inside any other key.
    func tap(_ key: TerminalBarKey) {
        switch key.action {
        case .send(let sent): bridge.sendKey(sent)
        case .ctrl: bridge.ctrlActive.toggle()
        case .prefix: bridge.prefixActive.toggle()
        case .paste: bridge.paste()
        case .dictate: onDictate()
        case .toggleKeyboard: bridge.toggleKeyboard()
        case .hold, .attach: break  // `press`, and the key's own menu
        }
    }
}

extension TerminalBridge {
    /// A key that is held repeats: the key alone, as the program at the other
    /// end wants its cursor keys now.
    func repeatKey(_ key: TerminalKey) {
        send(key.bytes(applicationCursor: terminalView?.getTerminal().applicationCursor ?? false))
    }
}
