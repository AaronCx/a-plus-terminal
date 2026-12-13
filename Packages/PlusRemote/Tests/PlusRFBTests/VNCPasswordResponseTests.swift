import XCTest
@testable import PlusRFB

/// The response of security type 2, against the vectors of
/// docs/protocol/rfb.md, section 3.7. Every key string here was made up for
/// these notes and is the password of no host.
final class VNCPasswordResponseTests: XCTestCase {
    private let challenge = hex("00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff")

    private func response(_ password: String) -> [UInt8]? {
        VNCPasswordResponse.make(password: SecretBytes(utf8: password), challenge: challenge)
    }

    private func response(bytes: [UInt8]) -> [UInt8]? {
        VNCPasswordResponse.make(password: SecretBytes(bytes), challenge: challenge)
    }

    func testTheFourKeyStringsOfTheNotes() {
        XCTAssertEqual(response("plusrfb"), hex("69 9c 4a a8 87 26 a0 f0 cc 4f 72 53 87 6f 67 c7"))
        XCTAssertEqual(response("12345678"), hex("8b 96 03 ea 1b 64 94 30 d5 95 c4 24 7b d2 bb 95"))
        XCTAssertEqual(response("123456789abc"), hex("8b 96 03 ea 1b 64 94 30 d5 95 c4 24 7b d2 bb 95"))
        XCTAssertEqual(response(""), hex("74 f4 ae 77 7a a4 31 e8 9c a4 75 7b 24 14 f4 d7"))
    }

    func testEachKeyByteIsMirrored() {
        // The notes' own line: 70 6c 75 73 72 66 62 00 becomes
        // 0e 36 ae ce 4e 66 46 00.
        XCTAssertEqual(hex("70 6c 75 73 72 66 62 00").map(VNCPasswordResponse.mirrored),
                       hex("0e 36 ae ce 4e 66 46 00"))
        XCTAssertEqual(VNCPasswordResponse.mirrored(0x01), 0x80)
        XCTAssertEqual(VNCPasswordResponse.mirrored(0x80), 0x01)
        XCTAssertEqual(VNCPasswordResponse.mirrored(0xff), 0xff)
        for byte in UInt8.min...UInt8.max {
            XCTAssertEqual(VNCPasswordResponse.mirrored(VNCPasswordResponse.mirrored(byte)), byte)
        }
        // A key that is not mirrored gives another response.
        XCTAssertNotEqual(response(bytes: hex("0e 36 ae ce 4e 66 46 00")), response("plusrfb"))
    }

    func testOnlyTheFirstEightBytesCount() {
        XCTAssertEqual(response("12345678"), response("12345678 and whatever follows"))
        XCTAssertNotEqual(response("12345678"), response("1234567"))
        // Fewer than 8 bytes are filled up with zero bytes.
        XCTAssertEqual(response("plusrfb"), response(bytes: hex("70 6c 75 73 72 66 62 00")))
        XCTAssertEqual(response(""), response(bytes: [0, 0, 0, 0, 0, 0, 0, 0]))
    }

    func testTheTopBitOfAPasswordByteIsTheParityBitDESDrops() {
        // rfb.md 3.7, "What we checked": the top bit of every password byte
        // is ignored.
        let plain = hex("70 6c 75 73 72 66 62 00")
        XCTAssertEqual(response(bytes: plain.map { $0 | 0x80 }), response(bytes: plain))
        // The lowest bit is not.
        XCTAssertNotEqual(response(bytes: plain.map { $0 ^ 0x01 }), response(bytes: plain))
    }

    func testAPasswordOutsideASCIIIsItsFirstEightUTF8Bytes() {
        // "é" is two bytes in UTF-8, c3 a9. Four of them are 8 bytes, and a
        // fifth plays no part.
        let four = hex("c3 a9 c3 a9 c3 a9 c3 a9")
        XCTAssertEqual(Array("éééé".utf8), four)
        XCTAssertEqual(response("éééé"), response(bytes: four))
        XCTAssertEqual(response("ééééé"), response(bytes: four))
        // The cut falls where the eighth byte is, also inside a character.
        XCTAssertEqual(response("aééééz"), response(bytes: hex("61 c3 a9 c3 a9 c3 a9 c3")))
        XCTAssertNotEqual(response("aééééz"), response(bytes: four))
    }

    func testAChallengeThatIsNotSixteenBytesGivesNothing() {
        let password = SecretBytes(utf8: "plusrfb")
        XCTAssertNil(VNCPasswordResponse.make(password: password, challenge: []))
        XCTAssertNil(VNCPasswordResponse.make(password: password, challenge: Array(challenge.dropLast())))
        XCTAssertNil(VNCPasswordResponse.make(password: password, challenge: challenge + [0]))
    }

    func testThePasswordBufferIsLeftAsItWas() {
        // Making the response reads the buffer in place; wiping it is its
        // holder's, afterwards.
        let password = SecretBytes(utf8: "plusrfb")
        _ = VNCPasswordResponse.make(password: password, challenge: challenge)
        XCTAssertEqual(password.withBytes { Array($0) }, Array("plusrfb".utf8))
    }
}
