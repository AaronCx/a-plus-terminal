// Every keysym value RemoteCore knows, each with its source. The sources are
// written out in docs/protocol/rfb.md, section 1; the short form is repeated
// beside each value so that nobody adds one without a source.
//
// "RFC" is RFC 6143, section 7.5.4, the table of commonly used keys.

public extension RemoteKeysym {
    // RFC.
    static let insert = RemoteKeysym(0xFF63)
    /// The forward delete key. RFC ("Delete").
    static let forwardDelete = RemoteKeysym(0xFFFF)
    static let home = RemoteKeysym(0xFF50)
    static let end = RemoteKeysym(0xFF57)
    static let pageUp = RemoteKeysym(0xFF55)
    static let pageDown = RemoteKeysym(0xFF56)
    static let leftArrow = RemoteKeysym(0xFF51)
    static let upArrow = RemoteKeysym(0xFF52)
    static let rightArrow = RemoteKeysym(0xFF53)
    static let downArrow = RemoteKeysym(0xFF54)
    static let shiftLeft = RemoteKeysym(0xFFE1)
    static let shiftRight = RemoteKeysym(0xFFE2)
    static let controlLeft = RemoteKeysym(0xFFE3)
    static let controlRight = RemoteKeysym(0xFFE4)
    static let altLeft = RemoteKeysym(0xFFE9)
    static let altRight = RemoteKeysym(0xFFEA)

    // Not in the RFC. Both are our own captures: docs/protocol/rfb.md,
    // section 1.4, says what was sent, what the host named it, and what is
    // not known about them.
    static let superLeft = RemoteKeysym(0xFFEB)
    static let superRight = RemoteKeysym(0xFFEC)
}

extension RemoteKeysym {
    /// F1 to F12. The RFC prints F1 to F4 (0xFFBE to 0xFFC1) and F12
    /// (0xFFC9) with a row of dots between them, so F5 to F11 are the values
    /// in between. Nil for any other number: the RFC has no value above F12.
    static func function(_ number: Int) -> RemoteKeysym? {
        guard (1...12).contains(number) else { return nil }
        return RemoteKeysym(0xFFBE + UInt32(number - 1))
    }

    /// The keysym that types one Unicode scalar, or nil when there is none.
    ///
    /// - U+0020 to U+007E: the scalar's own value. [RFC: "for most ordinary
    ///   keys, the keysym is the same as the corresponding ASCII value". The
    ///   RFC's word is "most"; that it holds for every printable ASCII
    ///   character is our reading, and our own capture for the ones a test
    ///   has sent.]
    /// - U+00A0 to U+00FF: the scalar's own value. This is not in the RFC.
    ///   It is our own capture: docs/protocol/rfb.md, section 1.3, says which
    ///   values were sent to a real server and what arrived.
    /// - U+0100 and above: the scalar with bit 0x01000000 set. [RFC: the
    ///   Unicode rule]
    /// - Control characters (below U+0020, and U+007F to U+009F): nil. [RFC:
    ///   "there are no keysyms for ASCII control characters"] Tab and line
    ///   breaks are keys, not characters, and `RemoteKeyboard` sends them as
    ///   the Tab and Return keys.
    init?(typing scalar: Unicode.Scalar) {
        let value = scalar.value
        switch value {
        case 0x20...0x7E, 0xA0...0xFF:
            self.init(value)
        case 0x100...:
            self.init(0x0100_0000 | value)
        default:
            return nil
        }
    }
}

extension RemoteNamedKey {
    /// The key's keysym.
    var keysym: RemoteKeysym {
        switch self {
        case .escape: return .escape
        case .tab: return .tab
        case .return: return .return
        case .backspace: return .backspace
        case .forwardDelete: return .forwardDelete
        case .insert: return .insert
        case .home: return .home
        case .end: return .end
        case .pageUp: return .pageUp
        case .pageDown: return .pageDown
        case .leftArrow: return .leftArrow
        case .upArrow: return .upArrow
        case .rightArrow: return .rightArrow
        case .downArrow: return .downArrow
        case .f1: return RemoteKeysym(0xFFBE)
        case .f2: return RemoteKeysym(0xFFBF)
        case .f3: return RemoteKeysym(0xFFC0)
        case .f4: return RemoteKeysym(0xFFC1)
        case .f5: return RemoteKeysym(0xFFC2)
        case .f6: return RemoteKeysym(0xFFC3)
        case .f7: return RemoteKeysym(0xFFC4)
        case .f8: return RemoteKeysym(0xFFC5)
        case .f9: return RemoteKeysym(0xFFC6)
        case .f10: return RemoteKeysym(0xFFC7)
        case .f11: return RemoteKeysym(0xFFC8)
        case .f12: return RemoteKeysym(0xFFC9)
        }
    }
}
