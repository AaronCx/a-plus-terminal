import XCTest
@testable import RemoteCore

/// The keysym table and the map from key numbers, value by value. The
/// numbers on the right-hand side are written out here on purpose: they are
/// the ones docs/protocol/rfb.md records, each with its source.
final class RemoteKeysymTableTests: XCTestCase {
    /// K1. Every named key of docs/protocol/rfb.md, section 1.2.
    func testEveryNamedKeysymHasItsRecordedValue() {
        let table: [(keysym: RemoteKeysym, value: UInt32, name: String)] = [
            (.backspace, 0xFF08, "backspace"),
            (.tab, 0xFF09, "tab"),
            (.return, 0xFF0D, "return"),
            (.escape, 0xFF1B, "escape"),
            (.insert, 0xFF63, "insert"),
            (.forwardDelete, 0xFFFF, "forwardDelete"),
            (.home, 0xFF50, "home"),
            (.end, 0xFF57, "end"),
            (.pageUp, 0xFF55, "pageUp"),
            (.pageDown, 0xFF56, "pageDown"),
            (.leftArrow, 0xFF51, "leftArrow"),
            (.upArrow, 0xFF52, "upArrow"),
            (.rightArrow, 0xFF53, "rightArrow"),
            (.downArrow, 0xFF54, "downArrow"),
            (.shiftLeft, 0xFFE1, "shiftLeft"),
            (.shiftRight, 0xFFE2, "shiftRight"),
            (.controlLeft, 0xFFE3, "controlLeft"),
            (.controlRight, 0xFFE4, "controlRight"),
            (.altLeft, 0xFFE9, "altLeft"),
            (.altRight, 0xFFEA, "altRight"),
            (.superLeft, 0xFFEB, "superLeft"),
            (.superRight, 0xFFEC, "superRight"),
        ]
        for row in table {
            XCTAssertEqual(row.keysym.rawValue, row.value, row.name)
        }
        // No two names share a value.
        XCTAssertEqual(Set(table.map(\.value)).count, table.count)
        // F1 to F4 and F12 are printed by the RFC; F5 to F11 lie between.
        let functionKeys: [UInt32] = [
            0xFFBE, 0xFFBF, 0xFFC0, 0xFFC1, 0xFFC2, 0xFFC3,
            0xFFC4, 0xFFC5, 0xFFC6, 0xFFC7, 0xFFC8, 0xFFC9,
        ]
        for (index, value) in functionKeys.enumerated() {
            XCTAssertEqual(RemoteKeysym.function(index + 1)?.rawValue, value, "F\(index + 1)")
        }
    }

    /// K1, the character rows of section 1.3: every printable ASCII
    /// character is its own keysym, a control character has none, and a
    /// character from U+0100 up is its code point with bit 0x01000000 set.
    func testACharacterHasTheKeysymOfItsRow() {
        for value in UInt32(0x20)...0x7E {
            XCTAssertEqual(keysym(typing: value), value, "U+00\(String(value, radix: 16))")
        }
        for value in Array(UInt32(0)..<0x20) + Array(UInt32(0x7F)...0x9F) {
            XCTAssertNil(keysym(typing: value), "U+00\(String(value, radix: 16)) is a control character")
        }
        let above: [(scalar: UInt32, keysym: UInt32)] = [
            (0x0100, 0x0100_0100), (0x017C, 0x0100_017C), (0x03A9, 0x0100_03A9), (0x0301, 0x0100_0301),
            (0x20AC, 0x0100_20AC), (0x4E2D, 0x0100_4E2D), (0xFFFD, 0x0100_FFFD),
            (0x1F600, 0x0101_F600), (0x1F3FD, 0x0101_F3FD),
        ]
        for row in above {
            XCTAssertEqual(keysym(typing: row.scalar), row.keysym, "U+\(String(row.scalar, radix: 16))")
        }
    }

    /// K1, the one row that rests on our own capture and nothing else: each
    /// of the 96 characters U+00A0 to U+00FF is its own keysym. If a host is
    /// found that needs the Unicode form for them instead, this is the test
    /// that changes with the one `case` in `RemoteKeysym.init(typing:)`.
    func testEveryCharacterFromA0ToFFIsItsOwnKeysym() {
        for value in UInt32(0xA0)...0xFF {
            XCTAssertEqual(keysym(typing: value), value, "U+00\(String(value, radix: 16))")
        }
    }

    /// K2. F1 to F12 and nothing else.
    func testFunctionKeysRunFromOneToTwelve() {
        for number in 1...12 {
            XCTAssertEqual(RemoteKeysym.function(number)?.rawValue, UInt32(0xFFBE + number - 1), "F\(number)")
        }
        XCTAssertNil(RemoteKeysym.function(0))
        XCTAssertNil(RemoteKeysym.function(13))
        XCTAssertNil(RemoteKeysym.function(-1))
        XCTAssertNil(RemoteKeysym.function(24))
    }

    /// K3. The character rule at every edge between two of its rows.
    func testTheCharacterRuleAtItsEdges() {
        XCTAssertNil(keysym(typing: 0x001F))
        XCTAssertEqual(keysym(typing: 0x0020), 0x20)
        XCTAssertEqual(keysym(typing: 0x007E), 0x7E)
        XCTAssertNil(keysym(typing: 0x007F))
        XCTAssertNil(keysym(typing: 0x009F))
        XCTAssertEqual(keysym(typing: 0x00A0), 0xA0)
        XCTAssertEqual(keysym(typing: 0x00FF), 0xFF)
        XCTAssertEqual(keysym(typing: 0x0100), 0x0100_0100)
        XCTAssertEqual(keysym(typing: 0x10FFFF), 0x0110_FFFF)
    }

    /// K4. Every named key has the keysym of the table.
    func testEveryNamedKeyHasTheKeysymOfTheTable() {
        let table: [RemoteNamedKey: UInt32] = [
            .escape: 0xFF1B, .tab: 0xFF09, .return: 0xFF0D, .backspace: 0xFF08,
            .forwardDelete: 0xFFFF, .insert: 0xFF63,
            .home: 0xFF50, .end: 0xFF57, .pageUp: 0xFF55, .pageDown: 0xFF56,
            .leftArrow: 0xFF51, .upArrow: 0xFF52, .rightArrow: 0xFF53, .downArrow: 0xFF54,
            .f1: 0xFFBE, .f2: 0xFFBF, .f3: 0xFFC0, .f4: 0xFFC1, .f5: 0xFFC2, .f6: 0xFFC3,
            .f7: 0xFFC4, .f8: 0xFFC5, .f9: 0xFFC6, .f10: 0xFFC7, .f11: 0xFFC8, .f12: 0xFFC9,
        ]
        XCTAssertEqual(RemoteNamedKey.allCases.count, 26)
        XCTAssertEqual(table.count, RemoteNamedKey.allCases.count)
        for key in RemoteNamedKey.allCases {
            XCTAssertEqual(key.keysym.rawValue, table[key], key.rawValue)
        }
        // The named function keys are the numbered ones.
        for (index, key) in RemoteKeyLayout.functionKeys.enumerated() {
            XCTAssertEqual(key.keysym, RemoteKeysym.function(index + 1), key.rawValue)
        }
    }

    /// K5. Every key number of docs/protocol/rfb.md, section 1.6, and
    /// nothing for any other number from 0 to 0xFF.
    func testEveryKeyNumberMeansWhatTheTableSays() {
        var named: [Int: RemoteNamedKey] = [
            0x28: .return, 0x58: .return,
            0x29: .escape, 0x2A: .backspace, 0x2B: .tab,
            0x49: .insert, 0x4A: .home, 0x4B: .pageUp, 0x4C: .forwardDelete, 0x4D: .end, 0x4E: .pageDown,
            0x4F: .rightArrow, 0x50: .leftArrow, 0x51: .downArrow, 0x52: .upArrow,
        ]
        let functionKeys: [RemoteNamedKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]
        for (offset, key) in functionKeys.enumerated() {
            named[0x3A + offset] = key
        }
        let modifiers: [Int: (modifier: RemoteModifier, right: Bool)] = [
            0xE0: (.control, false), 0xE1: (.shift, false), 0xE2: (.option, false), 0xE3: (.command, false),
            0xE4: (.control, true), 0xE5: (.shift, true), 0xE6: (.option, true), 0xE7: (.command, true),
        ]
        var characters: [Int: Character] = [
            0x2C: " ", 0x2D: "-", 0x2E: "=", 0x2F: "[", 0x30: "]", 0x31: "\\",
            0x33: ";", 0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".", 0x38: "/",
            0x54: "/", 0x55: "*", 0x56: "-", 0x57: "+", 0x62: "0", 0x63: ".", 0x67: "=",
        ]
        for (offset, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() {
            characters[0x04 + offset] = letter
        }
        for (offset, digit) in "1234567890".enumerated() {
            characters[0x1E + offset] = digit
        }
        for (offset, digit) in "123456789".enumerated() {
            characters[0x59 + offset] = digit
        }
        XCTAssertEqual(named.count, 27)
        XCTAssertEqual(characters.count, 26 + 10 + 12 + 4 + 11 + 1)
        XCTAssertEqual(RemoteKeyLayout.capsLockUsage, 0x39)

        for usage in 0...0xFF {
            let label = "key number 0x" + String(usage, radix: 16)
            XCTAssertEqual(RemoteKeyLayout.namedKey(forUsage: usage), named[usage], label)
            XCTAssertEqual(RemoteKeyLayout.plainCharacter(forUsage: usage), characters[usage], label)
            let modifier = RemoteKeyLayout.modifier(forUsage: usage)
            XCTAssertEqual(modifier?.modifier, modifiers[usage]?.modifier, label)
            XCTAssertEqual(modifier?.right, modifiers[usage]?.right, label)
            // No key number is two kinds of key at once.
            let kinds = [named[usage] != nil, characters[usage] != nil, modifiers[usage] != nil, usage == 0x39]
            XCTAssertLessThanOrEqual(kinds.filter { $0 }.count, 1, label)
        }
        // Outside one byte nothing is a key either.
        for usage in [-1, 0x100, 0x1E0, 0xE000] {
            XCTAssertNil(RemoteKeyLayout.namedKey(forUsage: usage))
            XCTAssertNil(RemoteKeyLayout.plainCharacter(forUsage: usage))
            XCTAssertNil(RemoteKeyLayout.modifier(forUsage: usage))
        }
    }

    private func keysym(typing value: UInt32) -> UInt32? {
        guard let scalar = Unicode.Scalar(value) else {
            XCTFail("U+\(String(value, radix: 16)) is not a scalar")
            return nil
        }
        return RemoteKeysym(typing: scalar)?.rawValue
    }
}
