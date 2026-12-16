// Compiled into three test bundles (project.yml), as MonitorInputLog.swift
// is: the unit tests and both UI test bundles compare the drawn keyboard
// with it.

/// What each cap of the drawn keyboard must send, written by hand from RFC
/// 6143's key table (section 7.5.4) and the package's own notes
/// (docs/protocol/rfb.md). Never generated from the app's key table: two
/// tables that agree are the test.
enum MonitorDeckCaps {
    /// One cap, in the order it is drawn, left to right.
    struct Cap: Equatable {
        /// The accessibility identifier without `monitor.deck.`.
        var id: String
        /// The keysyms go down in this order and come up in the reverse one.
        /// Empty: nothing is sent.
        var sends: [UInt32]
        /// A modifier key: a short tap arms it, so a test holds it for longer
        /// than `RemoteDrawnModifiers.holdThreshold`.
        var isModifier = false
        /// Acts inside the app only (Dictate, the row switch).
        var isLocal = false
    }

    private static func key(_ name: String, _ sends: UInt32...) -> Cap { Cap(id: "key.\(name)", sends: sends) }
    private static func modifier(_ name: String, _ sends: UInt32...) -> Cap {
        Cap(id: "key.\(name)", sends: sends, isModifier: true)
    }
    private static func shortcut(_ name: String, _ sends: UInt32...) -> Cap { Cap(id: "shortcut.\(name)", sends: sends) }
    private static func characters(_ text: String) -> [Cap] {
        text.unicodeScalars.map { Cap(id: "key.\($0)", sends: [$0.value]) }
    }

    static func rows(pc: Bool, functionPage: Bool) -> [[Cap]] {
        let esc = key("esc", 0xFF1B)
        let rowSwitch = Cap(id: "key.rowSwitch", sends: [], isLocal: true)
        let top: [Cap]
        if functionPage {
            top = [esc,
                   key("f1", 0xFFBE), key("f2", 0xFFBF), key("f3", 0xFFC0), key("f4", 0xFFC1),
                   key("f5", 0xFFC2), key("f6", 0xFFC3), key("f7", 0xFFC4), key("f8", 0xFFC5),
                   key("f9", 0xFFC6), key("f10", 0xFFC7), key("f11", 0xFFC8), key("f12", 0xFFC9), rowSwitch]
        } else if pc {
            top = [esc,
                   shortcut("copy", 0xFFE3, 0x63), shortcut("paste", 0xFFE3, 0x76), shortcut("cut", 0xFFE3, 0x78),
                   shortcut("undo", 0xFFE3, 0x7A), shortcut("selectAll", 0xFFE3, 0x61),
                   shortcut("altTab", 0xFFE9, 0xFF09), shortcut("altF4", 0xFFE9, 0xFFC1),
                   shortcut("start", 0xFFEB), shortcut("ctrlAltDel", 0xFFE3, 0xFFE9, 0xFFFF),
                   shortcut("screenshot", 0xFFEB, 0xFFE1, 0x53),
                   // Armed by the walk and used by nothing: nothing is sent.
                   Cap(id: "key.windows", sends: []),
                   Cap(id: "key.dictate", sends: [], isLocal: true), rowSwitch]
        } else {
            top = [esc,
                   shortcut("copy", 0xFFEB, 0x63), shortcut("paste", 0xFFEB, 0x76), shortcut("cut", 0xFFEB, 0x78),
                   shortcut("undo", 0xFFEB, 0x7A), shortcut("selectAll", 0xFFEB, 0x61),
                   shortcut("spotlight", 0xFFEB, 0x20), shortcut("appSwitcher", 0xFFEB, 0xFF09),
                   shortcut("quit", 0xFFEB, 0x71), shortcut("missionControl", 0xFFE3, 0xFF52),
                   shortcut("screenshot", 0xFFEB, 0xFFE1, 0x25),
                   key("forwardDelete", 0xFFFF),
                   Cap(id: "key.dictate", sends: [], isLocal: true), rowSwitch]
        }
        return [
            top,
            [key("grave", 0x60)] + characters("1234567890")
                + [key("minus", 0x2D), key("equals", 0x3D), key("delete", 0xFF08)],
            [key("tab", 0xFF09)] + characters("qwertyuiop")
                + [key("leftBracket", 0x5B), key("rightBracket", 0x5D), key("backslash", 0x5C)],
            [key("capsLock")] + characters("asdfghjkl")
                + [key("semicolon", 0x3B), key("quote", 0x27), key("return", 0xFF0D)],
            [modifier("leftShift", 0xFFE1)] + characters("zxcvbnm")
                + [key("comma", 0x2C), key("period", 0x2E), key("slash", 0x2F), modifier("rightShift", 0xFFE2)],
            [modifier("fn"), modifier("control", 0xFFE3), modifier("leftOption", 0xFFE9),
             modifier("leftCommand", pc ? 0xFFE3 : 0xFFEB), key("space", 0x20),
             modifier("rightCommand", pc ? 0xFFE4 : 0xFFEC), modifier("rightOption", 0xFFEA),
             key("left", 0xFF51), key("up", 0xFF52), key("down", 0xFF54), key("right", 0xFF53)],
        ]
    }

    /// The 47 character keys in reading order: plain, under a held Shift, and
    /// with Caps Lock on.
    static let plain = "`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./"
    static let shifted = "~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?"
    static let capsLock = "`1234567890-=QWERTYUIOP[]\\ASDFGHJKL;'ZXCVBNM,./"

    /// `words` (`K+61`, `K-61`, …) with a held key's repeats taken out: the
    /// pair `K-x K+x` in the middle of a press is what a repeat sends. A UI
    /// test on a busy machine can hold a key longer than it asked to, so how
    /// often a key repeated is not what such a test asserts. A release that
    /// is missing, or a key that goes down twice, is still seen.
    static func withoutRepeats(_ words: [String]) -> [String] {
        var out: [String] = []
        for word in words {
            if word.hasPrefix("K+"), out.count >= 2, out[out.count - 1] == "K-" + word.dropFirst(2),
               out[out.count - 2] == word {
                out.removeLast()
                continue
            }
            out.append(word)
        }
        return out
    }
}
