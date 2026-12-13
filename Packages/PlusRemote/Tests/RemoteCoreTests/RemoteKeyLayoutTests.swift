import XCTest
@testable import RemoteCore

/// The rule from one character to the keys that type it, and the small
/// rules beside it. Nothing here keeps state, so nothing here needs a
/// keyboard: these call `RemoteKeyLayout` and nothing else.
final class RemoteKeyLayoutTests: XCTestCase {
    private typealias Layout = RemoteKeyLayout

    /// The 21 pairs of a US keyboard, written out a second time so that a
    /// slip in the table cannot hide: plain characters, then shifted ones,
    /// in the same order.
    private let plain = Array("1234567890-=[]\\;'`,./")
    private let shifted = Array("!@#$%^&*()_+{}|:\"~<>?")

    func testTheTableHasTheTwentyOnePairsOfAUSKeyboard() {
        XCTAssertEqual(Layout.shiftPairs.count, 21)
        XCTAssertEqual(Layout.shiftPairs.map(\.plain), plain)
        XCTAssertEqual(Layout.shiftPairs.map(\.shifted), shifted)
        // 42 different characters: no character is on two keys.
        XCTAssertEqual(Set(plain + shifted).count, 42)
    }

    // MARK: Y1, the stroke for one character

    private func assertStroke(
        _ character: Character, _ keysyms: [UInt32], shift: Bool?,
        _ label: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        let stroke = Layout.stroke(for: character)
        let name = label.isEmpty ? String(reflecting: character) : label
        XCTAssertEqual(stroke?.keysyms.map(\.rawValue), keysyms, name, file: file, line: line)
        XCTAssertEqual(stroke?.wantShift, shift, name + ", Shift", file: file, line: line)
    }

    /// A small ASCII letter is its own value with Shift up; a capital is
    /// its own value with Shift down. (Rows T1, T2 and T17.)
    func testLettersAreTheirOwnValueUnderTheShiftOfTheirCase() {
        assertStroke("a", [0x61], shift: false)
        assertStroke("A", [0x41], shift: true)
        for scalar in UInt32(0x61)...0x7A {
            let small = Character(Unicode.Scalar(scalar)!)
            let capital = Character(Unicode.Scalar(scalar - 0x20)!)
            assertStroke(small, [scalar], shift: false)
            assertStroke(capital, [scalar - 0x20], shift: true)
        }
    }

    /// The plain half of a US key wants Shift up, the shifted half wants it
    /// down. (Rows T3 and T4.)
    func testTheTwoHalvesOfAUSKeyWantOppositeShift() {
        for (character, other) in zip(plain, shifted) {
            assertStroke(character, [character.unicodeScalars.first!.value], shift: false)
            assertStroke(other, [other.unicodeScalars.first!.value], shift: true)
        }
    }

    /// A space leaves Shift alone. (Row T5.)
    func testASpaceLeavesShiftAlone() {
        assertStroke(" ", [0x20], shift: nil)
    }

    /// Every line break is the Return key, once, and a tab is the Tab key,
    /// never keysym 9. (Rows T6 and T7.)
    func testLineBreaksAreReturnAndATabIsTab() {
        let breaks: [(Character, String)] = [
            ("\n", "LF"), ("\r", "CR"), ("\r\n", "CR LF, one character"), ("\u{2028}", "U+2028"),
            ("\u{000B}", "the vertical tab"), ("\u{000C}", "the form feed"),
            ("\u{0085}", "U+0085"), ("\u{2029}", "U+2029"),
        ]
        for (character, label) in breaks {
            assertStroke(character, [0xFF0D], shift: nil, label)
        }
        assertStroke("\t", [0xFF09], shift: nil, "a tab")
    }

    /// Letters outside ASCII: their own value below U+0100, the Unicode
    /// form above, and Shift by their case. (Rows T8, T9, T11 and T16.)
    func testLettersOutsideASCIIFollowTheirCase() {
        assertStroke("é", [0xE9], shift: false)
        assertStroke("É", [0xC9], shift: true)
        assertStroke("ż", [0x0100_017C], shift: false)
        assertStroke("Ω", [0x0100_03A9], shift: true)
        // "ß" is a small letter whose capital is two letters: Shift up.
        assertStroke("ß", [0xDF], shift: false)
    }

    /// A letter and a combining mark are composed first when a single form
    /// exists, and are one key per scalar when none does. (Rows T10, T18.)
    func testCombiningMarksAreComposedWhereASingleFormExists() {
        let decomposed: Character = "e\u{0301}"
        XCTAssertEqual(decomposed.unicodeScalars.count, 2)
        assertStroke(decomposed, [0xE9], shift: false, "e and a combining acute")
        let capital: Character = "X\u{0301}"
        assertStroke(capital, [0x58, 0x0100_0301], shift: true, "X and a combining acute")
    }

    /// Characters with no case leave Shift alone, and an emoji of two
    /// scalars is two keys. (Rows T12, T13 and T14.)
    func testCharactersWithNoCaseLeaveShiftAlone() {
        assertStroke("€", [0x0100_20AC], shift: nil)
        assertStroke("中", [0x0100_4E2D], shift: nil)
        assertStroke("\u{1F600}", [0x0101_F600], shift: nil, "U+1F600")
        let thumb: Character = "\u{1F44D}\u{1F3FD}"
        XCTAssertEqual(thumb.unicodeScalars.count, 2)
        assertStroke(thumb, [0x0101_F44D, 0x0101_F3FD], shift: nil, "U+1F44D U+1F3FD")
    }

    /// A control character cannot be typed. (Row T15.)
    func testAControlCharacterHasNoStroke() {
        for value in [UInt32(0x00), 0x03, 0x07, 0x08, 0x1B, 0x1F, 0x7F, 0x80, 0x9F] {
            let character = Character(Unicode.Scalar(value)!)
            XCTAssertNil(Layout.stroke(for: character), "U+00" + String(value, radix: 16))
        }
    }

    // MARK: Y2, shifted, capital and small

    func testShiftedCapitalAndSmall() {
        // A letter of each case.
        XCTAssertEqual(Layout.shifted("a"), "A")
        XCTAssertEqual(Layout.shifted("A"), "A")
        XCTAssertEqual(Layout.capital("a"), "A")
        XCTAssertEqual(Layout.capital("A"), "A")
        XCTAssertEqual(Layout.small("A"), "a")
        XCTAssertEqual(Layout.small("a"), "a")
        XCTAssertEqual(Layout.shifted("ä"), "Ä")
        XCTAssertEqual(Layout.capital("é"), "É")
        XCTAssertEqual(Layout.small("Ω"), "ω")
        // Both halves of the 21 pairs: Shift turns the plain half into the
        // shifted one and changes nothing else; Caps Lock and "small" leave
        // both halves alone.
        for (character, other) in zip(plain, shifted) {
            XCTAssertEqual(Layout.shifted(character), other, String(character))
            XCTAssertEqual(Layout.shifted(other), other, String(other))
            XCTAssertEqual(Layout.capital(character), character, String(character))
            XCTAssertEqual(Layout.capital(other), other, String(other))
            XCTAssertEqual(Layout.small(character), character, String(character))
            XCTAssertEqual(Layout.small(other), other, String(other))
        }
        // "ß" has no capital of one character: unchanged by all three.
        XCTAssertEqual(Layout.shifted("ß"), "ß")
        XCTAssertEqual(Layout.capital("ß"), "ß")
        XCTAssertEqual(Layout.small("ß"), "ß")
        // A digit.
        XCTAssertEqual(Layout.shifted("5"), "%")
        XCTAssertEqual(Layout.capital("5"), "5")
        XCTAssertEqual(Layout.small("5"), "5")
        // Things with no pair at all.
        XCTAssertEqual(Layout.shifted(" "), " ")
        XCTAssertEqual(Layout.shifted("中"), "中")
    }

    // MARK: Y3, what a hardware key reported

    func testTypeableIsExactlyOneOrdinaryCharacter() {
        XCTAssertEqual(Layout.typeable("a"), "a")
        XCTAssertEqual(Layout.typeable("/"), "/")
        XCTAssertEqual(Layout.typeable("É"), "É")
        XCTAssertEqual(Layout.typeable(" "), " ")
        XCTAssertEqual(Layout.typeable("中"), "中")
        XCTAssertNil(Layout.typeable(""), "an empty string")
        XCTAssertNil(Layout.typeable("ab"), "two characters")
        XCTAssertNil(Layout.typeable("\u{0003}"), "U+0003, what Control and c report")
        XCTAssertNil(Layout.typeable("\u{007F}"), "U+007F")
        XCTAssertNil(Layout.typeable("\u{F700}"), "U+F700, a private-use scalar")
        XCTAssertNil(Layout.typeable("\u{0080}"), "U+0080")
        XCTAssertNil(Layout.typeable("\r"), "a carriage return")
    }

    // MARK: Y4, the Shift a character wants

    func testShiftLevel() {
        for (character, other) in zip(plain, shifted) {
            XCTAssertEqual(Layout.shiftLevel(of: character), .plain, String(character))
            XCTAssertEqual(Layout.shiftLevel(of: other), .shifted, String(other))
        }
        XCTAssertEqual(Layout.shiftLevel(of: "a"), .plain)
        XCTAssertEqual(Layout.shiftLevel(of: "A"), .shifted)
        XCTAssertEqual(Layout.shiftLevel(of: "é"), .plain)
        XCTAssertEqual(Layout.shiftLevel(of: "É"), .shifted)
        XCTAssertEqual(Layout.shiftLevel(of: " "), Layout.ShiftLevel.none)
        XCTAssertEqual(Layout.shiftLevel(of: "中"), Layout.ShiftLevel.none)
        XCTAssertEqual(Layout.shiftLevel(of: "€"), Layout.ShiftLevel.none)
    }
}
