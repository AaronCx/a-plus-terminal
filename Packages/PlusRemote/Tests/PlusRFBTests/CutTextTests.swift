import XCTest
@testable import PlusRFB

/// Clipboard text in both directions, against docs/protocol/rfb.md, sections
/// 5.6, 14.1 and 14.2.
final class CutTextTests: XCTestCase {
    private func out(_ text: String, limit: Int = 1 << 20) -> [UInt8]? { CutText.latin1(text, limit: limit) }
    private func into(_ bytes: [UInt8]) -> String { bytes.withUnsafeBytes { CutText.text($0) } }

    // MARK: To the host

    func testTheTextsOfTheNotes() {
        // rfb.md 14.1: "café" as one byte a letter, and the euro sign,
        // which Latin-1 lacks, as a question mark.
        XCTAssertEqual(out("plain ascii"), Array("plain ascii".utf8))
        XCTAssertEqual(out("caf\u{e9}"), hex("63 61 66 e9"))
        XCTAssertEqual(out("caf\u{e9} \u{20ac}"), hex("63 61 66 e9 20 3f"))
        // Section 5.6's example, as the whole message.
        XCTAssertEqual(ClientMessage.clientCutText(latin1: out("hi\n") ?? []), hex("06 00 00 00 00 00 00 03 68 69 0a"))
    }

    func testEveryLineEndBecomesOneLineFeed() {
        XCTAssertEqual(out("a\r\nb\nc\rd"), Array("a\nb\nc\nd".utf8))
        XCTAssertEqual(out("\r\r\n\n\r"), Array("\n\n\n\n".utf8))
        XCTAssertEqual(out("\r\n"), [0x0a])
    }

    func testEveryCharacterOfLatin1IsItself() {
        for value in UInt32(0)...255 where value != 0x0d {
            guard let scalar = Unicode.Scalar(value) else { return XCTFail("\(value)") }
            XCTAssertEqual(out(String(Character(scalar))), [UInt8(value)], "\(value)")
        }
        XCTAssertEqual(out("\u{100}"), [0x3f])
    }

    func testOneCharacterIsOneByteHoweverItIsSpelled() {
        // An e and a separate accent are the letter Latin-1 has.
        XCTAssertEqual(out("cafe\u{301}"), hex("63 61 66 e9"))
        // A letter with an accent Latin-1 has no letter for, and an emoji of
        // several code points: one question mark each.
        XCTAssertEqual(out("x\u{301}y"), Array("?y".utf8))
        XCTAssertEqual(out("a\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}b"), Array("a?b".utf8))
    }

    func testATextAboveTheLimitIsRefusedAndNotCut() {
        XCTAssertEqual(out("abc", limit: 3), Array("abc".utf8))
        XCTAssertNil(out("abcd", limit: 3))
        // The limit counts what is sent: three line ends of two characters.
        XCTAssertEqual(out("\r\n\r\n\r\n", limit: 3)?.count, 3)
        XCTAssertEqual(out("", limit: 0), [])
        XCTAssertNil(out("a", limit: 0))
        let whole = String(repeating: "x", count: 1 << 20)
        XCTAssertEqual(out(whole)?.count, 1 << 20)
        XCTAssertNil(out(whole + "x"))
    }

    // MARK: From the host

    func testEveryByteIsTheCodePointOfTheSameNumber() {
        let all = (0...255).map { UInt8($0) }
        XCTAssertEqual(into(all).unicodeScalars.map { $0.value }, all.map { UInt32($0) })
        XCTAssertEqual(into(hex("63 61 66 e9 20 3f")), "caf\u{e9} ?")
        XCTAssertEqual(into([]), "")
        // Bytes that happen to be UTF-8 are not read as that: 14.1's two
        // wrong characters, the other way round.
        XCTAssertEqual(into(hex("63 61 66 c3 a9")), "caf\u{c3}\u{a9}")
    }

    func testBackAndForth() {
        let text = "line one\nline \u{a7} two\n"
        XCTAssertEqual(out(text).map(into), text)
    }
}
