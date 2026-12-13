import RemoteCore
import XCTest
@testable import PlusRFB

/// Keys, the pointer and the wheel as bytes, against docs/protocol/rfb.md,
/// sections 5.4, 5.5 and 15.5, row 11.
final class InputEncoderTests: XCTestCase {
    private func encoder(width: Int = 800, height: Int = 600, limits: RFBLimits = .standard) -> InputEncoder {
        var encoder = InputEncoder(limits: limits)
        encoder.framebufferSize = RemotePixelSize(width: width, height: height)
        return encoder
    }

    /// The wheel messages as (mask, x, y).
    private func events(_ bytes: [UInt8]) -> [[Int]] {
        stride(from: 0, to: bytes.count, by: 6).map { start in
            XCTAssertEqual(bytes[start], 5)
            return [Int(bytes[start + 1]), Int(bytes[start + 2]) << 8 | Int(bytes[start + 3]),
                    Int(bytes[start + 4]) << 8 | Int(bytes[start + 5])]
        }
    }

    // MARK: Keys

    func testOneMessageForOneCall() {
        let encoder = encoder()
        XCTAssertEqual(encoder.key(RemoteKeysym(0x61), down: true), hex("04 01 00 00 00 00 00 61"))
        XCTAssertEqual(encoder.key(RemoteKeysym(0x61), down: false), hex("04 00 00 00 00 00 00 61"))
        // A keysym outside the first 16 bits, whole.
        XCTAssertEqual(encoder.key(RemoteKeysym(0x0102_0304), down: true), hex("04 01 00 00 01 02 03 04"))
    }

    func testTheModifiersOfAHostThatGreetsAsAMacDoes() {
        var encoder = encoder()
        let translated: [(RemoteKeysym, UInt32)] = [
            (.altLeft, 0xffe7), (.altRight, 0xffe8), (.superLeft, 0xffed), (.superRight, 0xffee),
        ]
        for (keysym, _) in translated {
            XCTAssertEqual(encoder.key(keysym, down: true), ClientMessage.keyEvent(keysym: keysym.rawValue, down: true),
                           "any other host is sent what the owner said")
        }
        encoder.isAppleHost = true
        for (keysym, value) in translated {
            XCTAssertEqual(encoder.key(keysym, down: true), ClientMessage.keyEvent(keysym: value, down: true))
            XCTAssertEqual(encoder.key(keysym, down: false), ClientMessage.keyEvent(keysym: value, down: false))
        }
        // Four values and no other.
        let changed = (UInt32(0xff00)...0xffff).filter { AppleKeyMap.translate($0) != $0 }
        XCTAssertEqual(changed, [0xffe9, 0xffea, 0xffeb, 0xffec])
        XCTAssertEqual(encoder.key(.shiftLeft, down: true), ClientMessage.keyEvent(keysym: 0xffe1, down: true))
        XCTAssertEqual(encoder.key(.controlLeft, down: true), ClientMessage.keyEvent(keysym: 0xffe3, down: true))
    }

    // MARK: The pointer

    func testTheExamplesOfTheNotes() {
        // rfb.md 5.5, at x 100, y 200: the left button goes down, one wheel
        // step down with it held, the button comes up.
        var encoder = encoder()
        XCTAssertEqual(encoder.pointer(x: 100, y: 200, buttons: .left), hex("05 01 00 64 00 c8"))
        XCTAssertEqual(encoder.scroll(x: 100, y: 200, dx: 0, dy: 1), hex("05 11 00 64 00 c8  05 01 00 64 00 c8"))
        XCTAssertEqual(encoder.pointer(x: 100, y: 200, buttons: []), hex("05 00 00 64 00 c8"))
    }

    func testEverySetOfButtonsIsOneMessage() {
        var encoder = encoder()
        for raw in UInt8(0)...7 {
            let bytes = encoder.pointer(x: 1, y: 2, buttons: RemotePointerButtons(rawValue: raw))
            XCTAssertEqual(bytes, [5, raw, 0, 1, 0, 2])
            XCTAssertEqual(encoder.heldButtons, raw)
        }
        // A bit the interface has no name for never reaches the host, where
        // it would turn the wheel.
        XCTAssertEqual(encoder.pointer(x: 0, y: 0, buttons: RemotePointerButtons(rawValue: 0xff))[1], 0x07)
    }

    func testAPositionIsKeptInsideTheFramebuffer() {
        var encoder = encoder(width: 800, height: 600)
        for (x, y, expected) in [(-1, -1, [0, 0]), (800, 600, [799, 599]), (799, 599, [799, 599]),
                                 (Int.max, Int.min, [799, 0]), (Int.min, Int.max, [0, 599])] {
            XCTAssertEqual(events(encoder.pointer(x: x, y: y, buttons: []))[0], [0] + expected, "\(x),\(y)")
            XCTAssertEqual(events(encoder.scroll(x: x, y: y, dx: 0, dy: 1))[1], [0] + expected, "\(x),\(y)")
        }
        // A side no framebuffer of this client has: the field's own bound.
        encoder.framebufferSize = RemotePixelSize(width: Int.max, height: 100_000)
        XCTAssertEqual(events(encoder.pointer(x: Int.max, y: Int.max, buttons: []))[0], [0, 65_535, 65_535])
    }

    func testThereIsNoPointerBeforeTheFramebufferIsKnown() {
        var encoder = InputEncoder()
        XCTAssertEqual(encoder.pointer(x: 1, y: 1, buttons: .left), [])
        XCTAssertEqual(encoder.heldButtons, 0, "the host was not told, so no later step may repeat it")
        XCTAssertEqual(encoder.scroll(x: 1, y: 1, dx: 1, dy: 1), [])
        encoder.framebufferSize = RemotePixelSize(width: 0, height: 5)
        XCTAssertEqual(encoder.pointer(x: 1, y: 1, buttons: .left), [])
    }

    // MARK: The wheel

    func testEachDirectionHasItsBit() {
        let encoder = encoder()
        XCTAssertEqual(events(encoder.scroll(x: 5, y: 6, dx: 0, dy: 2)), [[0x10, 5, 6], [0, 5, 6], [0x10, 5, 6], [0, 5, 6]])
        XCTAssertEqual(events(encoder.scroll(x: 5, y: 6, dx: 0, dy: -1)), [[0x08, 5, 6], [0, 5, 6]])
        XCTAssertEqual(events(encoder.scroll(x: 5, y: 6, dx: 1, dy: 0)), [[0x40, 5, 6], [0, 5, 6]])
        XCTAssertEqual(events(encoder.scroll(x: 5, y: 6, dx: -1, dy: 0)), [[0x20, 5, 6], [0, 5, 6]])
        XCTAssertEqual(encoder.scroll(x: 5, y: 6, dx: 0, dy: 0), [])
    }

    func testVerticalStepsFirstAndTheHeldButtonsStayHeld() {
        var encoder = encoder()
        _ = encoder.pointer(x: 1, y: 1, buttons: [.left, .right])
        XCTAssertEqual(events(encoder.scroll(x: 9, y: 9, dx: -1, dy: -1)),
                       [[0x0d, 9, 9], [0x05, 9, 9], [0x25, 9, 9], [0x05, 9, 9]])
    }

    func testTheStepsOfOneCallAreCapped() {
        // rfb.md 19, row 31: 64 on each axis.
        let encoder = encoder()
        XCTAssertEqual(events(encoder.scroll(x: 0, y: 0, dx: 0, dy: 64)).count, 128)
        XCTAssertEqual(events(encoder.scroll(x: 0, y: 0, dx: 0, dy: 65)).count, 128)
        let most = events(encoder.scroll(x: 0, y: 0, dx: Int.min, dy: Int.max))
        XCTAssertEqual(most.count, 256)
        XCTAssertEqual(most.filter { $0[0] == 0x10 }.count, 64)
        XCTAssertEqual(most.filter { $0[0] == 0x20 }.count, 64)
        XCTAssertEqual(most.last?[0], 0, "no wheel button is left down")
    }
}
