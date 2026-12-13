import XCTest
@testable import PlusRFB

/// One example of every message the client sends, byte for byte. Each vector
/// is the one docs/protocol/rfb.md prints in the section named.
final class ClientMessageTests: XCTestCase {
    // MARK: 5.1 SetPixelFormat

    func testSetPixelFormatForEachOfTheThreeFormats() {
        XCTAssertEqual(ClientMessage.setPixelFormat(.bits32),
                       hex("00 00 00 00 20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00"))
        XCTAssertEqual(ClientMessage.setPixelFormat(.bits16),
                       hex("00 00 00 00 10 10 00 01 00 1f 00 3f 00 1f 0b 05 00 00 00 00"))
        XCTAssertEqual(ClientMessage.setPixelFormat(.bits8),
                       hex("00 00 00 00 08 08 00 01 00 07 00 07 00 03 05 02 00 00 00 00"))
    }

    func testSetPixelFormatIsTwentyBytesWhateverTheFormat() {
        let odd = RFBPixelFormat(bitsPerPixel: 32, depth: 32, bigEndian: true, trueColour: false,
                                 redMax: 0xffff, greenMax: 0x0102, blueMax: 0, redShift: 255, greenShift: 0, blueShift: 7)
        let message = ClientMessage.setPixelFormat(odd)
        XCTAssertEqual(message.count, 20)
        // The maxima are big-endian whatever the big-endian flag says, and a
        // flag is sent as 1.
        XCTAssertEqual(message, hex("00 00 00 00  20 20 01 00  ff ff 01 02 00 00  ff 00 07  00 00 00"))
    }

    // MARK: 5.2 SetEncodings

    func testSetEncodingsWithTheListOfTheNotes() throws {
        // The list 1, 16, 5, 0, -239, -223, -224.
        let message = try XCTUnwrap(ClientMessage.setEncodings([1, 16, 5, 0, -239, -223, -224]))
        XCTAssertEqual(message, hex("""
            02 00 00 07  00 00 00 01  00 00 00 10  00 00 00 05  00 00 00 00
                         ff ff ff 11  ff ff ff 21  ff ff ff 20
            """))
    }

    func testSetEncodingsWithAnEmptyListIsFourBytes() throws {
        XCTAssertEqual(try XCTUnwrap(ClientMessage.setEncodings([])), hex("02 00 00 00"))
    }

    func testSetEncodingsAtTheEdgeOfItsCount() throws {
        let most = [Int32](repeating: 0, count: 65_535)
        let message = try XCTUnwrap(ClientMessage.setEncodings(most))
        XCTAssertEqual(message.count, 4 + 4 * 65_535)
        XCTAssertEqual(Array(message.prefix(4)), hex("02 00 ff ff"))
        XCTAssertNil(ClientMessage.setEncodings(most + [0]), "the count is 16 bits: one more cannot be said")
    }

    func testSetEncodingsWritesTheSmallestAndTheLargestNumber() throws {
        let message = try XCTUnwrap(ClientMessage.setEncodings([Int32.min, Int32.max, -1]))
        XCTAssertEqual(message, hex("02 00 00 03  80 00 00 00  7f ff ff ff  ff ff ff ff"))
    }

    // MARK: 5.3 FramebufferUpdateRequest

    func testUpdateRequestsForAnEightHundredBySixHundredFramebuffer() {
        XCTAssertEqual(ClientMessage.framebufferUpdateRequest(incremental: false, x: 0, y: 0, width: 800, height: 600),
                       hex("03 00 00 00 00 00 03 20 02 58"))
        XCTAssertEqual(ClientMessage.framebufferUpdateRequest(incremental: true, x: 0, y: 0, width: 800, height: 600),
                       hex("03 01 00 00 00 00 03 20 02 58"))
    }

    func testAnUpdateRequestForARegion() {
        // The still region the captures use: 128 by 64 at 400, 0.
        XCTAssertEqual(ClientMessage.framebufferUpdateRequest(incremental: true, x: 400, y: 0, width: 128, height: 64),
                       hex("03 01 01 90 00 00 00 80 00 40"))
        XCTAssertEqual(ClientMessage.framebufferUpdateRequest(incremental: false, x: 65_535, y: 65_535, width: 65_535, height: 65_535),
                       hex("03 00 ff ff ff ff ff ff ff ff"))
    }

    // MARK: 5.4 KeyEvent

    func testAKeyPressedAndReleased() {
        XCTAssertEqual(ClientMessage.keyEvent(keysym: 0x61, down: true), hex("04 01 00 00 00 00 00 61"))
        XCTAssertEqual(ClientMessage.keyEvent(keysym: 0x61, down: false), hex("04 00 00 00 00 00 00 61"))
    }

    func testAKeysymUsesAllFourBytes() {
        // BackSpace, and a character in the Unicode form (rfb.md 1.2, 1.3).
        XCTAssertEqual(ClientMessage.keyEvent(keysym: 0xff08, down: true), hex("04 01 00 00 00 00 ff 08"))
        XCTAssertEqual(ClientMessage.keyEvent(keysym: 0x0100_00e9, down: false), hex("04 00 00 00 01 00 00 e9"))
    }

    // MARK: 5.5 PointerEvent

    func testTheFourPointerEventsOfTheNotes() {
        let left = RFBNumbers.PointerMask.left
        let wheelDown = RFBNumbers.PointerMask.wheelDown
        // The left button goes down at 100, 200.
        XCTAssertEqual(ClientMessage.pointerEvent(mask: left, x: 100, y: 200), hex("05 01 00 64 00 c8"))
        // One wheel step down with the left button still held: with the
        // wheel bit, then without it.
        XCTAssertEqual(ClientMessage.pointerEvent(mask: left | wheelDown, x: 100, y: 200), hex("05 11 00 64 00 c8"))
        XCTAssertEqual(ClientMessage.pointerEvent(mask: left, x: 100, y: 200), hex("05 01 00 64 00 c8"))
        // The left button comes up.
        XCTAssertEqual(ClientMessage.pointerEvent(mask: 0, x: 100, y: 200), hex("05 00 00 64 00 c8"))
    }

    func testEveryBitOfThePointerMaskHasTheValueOfTheNotes() {
        XCTAssertEqual(RFBNumbers.PointerMask.left, 0x01)
        XCTAssertEqual(RFBNumbers.PointerMask.middle, 0x02)
        XCTAssertEqual(RFBNumbers.PointerMask.right, 0x04)
        XCTAssertEqual(RFBNumbers.PointerMask.wheelUp, 0x08)
        XCTAssertEqual(RFBNumbers.PointerMask.wheelDown, 0x10)
        XCTAssertEqual(RFBNumbers.PointerMask.wheelLeft, 0x20)
        XCTAssertEqual(RFBNumbers.PointerMask.wheelRight, 0x40)
    }

    func testAPointerEventAtTheLargestPosition() {
        XCTAssertEqual(ClientMessage.pointerEvent(mask: 0x7f, x: 65_535, y: 0), hex("05 7f ff ff 00 00"))
    }

    // MARK: 5.6 ClientCutText

    func testCutTextOfTwoLettersAndALineFeed() throws {
        XCTAssertEqual(try XCTUnwrap(ClientMessage.clientCutText(latin1: hex("68 69 0a"))),
                       hex("06 00 00 00 00 00 00 03 68 69 0a"))
    }

    func testAnEmptyCutTextIsEightBytes() throws {
        XCTAssertEqual(try XCTUnwrap(ClientMessage.clientCutText(latin1: [])), hex("06 00 00 00 00 00 00 00"))
    }

    func testCutTextCarriesLatinOneBytesAsTheyAre() throws {
        // "café" as Latin-1 (rfb.md 14.1): the e-acute is the one byte e9.
        XCTAssertEqual(try XCTUnwrap(ClientMessage.clientCutText(latin1: hex("63 61 66 e9"))),
                       hex("06 00 00 00 00 00 00 04 63 61 66 e9"))
    }

    func testTheLengthOfACutTextIsThirtyTwoBitsBigEndian() throws {
        let text = [UInt8](repeating: 0x41, count: 0x0001_0203)
        let message = try XCTUnwrap(ClientMessage.clientCutText(latin1: text))
        XCTAssertEqual(Array(message.prefix(8)), hex("06 00 00 00 00 01 02 03"))
        XCTAssertEqual(message.count, 8 + text.count)
    }

    // MARK: 2.5 Sizes at a glance

    func testEveryMessageHasTheSizeTheNotesGive() throws {
        XCTAssertEqual(ClientMessage.setPixelFormat(.bits32).count, 20)
        for count in [0, 1, 7, 13] {
            let list = [Int32](repeating: 0, count: count)
            XCTAssertEqual(try XCTUnwrap(ClientMessage.setEncodings(list)).count, 4 + 4 * count)
        }
        XCTAssertEqual(ClientMessage.framebufferUpdateRequest(incremental: true, x: 1, y: 2, width: 3, height: 4).count, 10)
        XCTAssertEqual(ClientMessage.keyEvent(keysym: 1, down: true).count, 8)
        XCTAssertEqual(ClientMessage.pointerEvent(mask: 0, x: 0, y: 0).count, 6)
        for count in [0, 1, 300] {
            let text = [UInt8](repeating: 0x20, count: count)
            XCTAssertEqual(try XCTUnwrap(ClientMessage.clientCutText(latin1: text)).count, 8 + count)
        }
    }

    func testTheFirstByteOfEveryMessageIsItsType() throws {
        XCTAssertEqual(ClientMessage.setPixelFormat(.bits8).first, 0)
        XCTAssertEqual(try XCTUnwrap(ClientMessage.setEncodings([0])).first, 2)
        XCTAssertEqual(ClientMessage.framebufferUpdateRequest(incremental: false, x: 0, y: 0, width: 1, height: 1).first, 3)
        XCTAssertEqual(ClientMessage.keyEvent(keysym: 0, down: false).first, 4)
        XCTAssertEqual(ClientMessage.pointerEvent(mask: 0, x: 0, y: 0).first, 5)
        XCTAssertEqual(try XCTUnwrap(ClientMessage.clientCutText(latin1: [])).first, 6)
    }
}
