import XCTest
@testable import PlusRFB

/// The protocol's numbers against docs/protocol/rfb.md. Where the notes
/// print a number's bytes on the wire, the bytes are what is compared.
final class RFBNumbersTests: XCTestCase {
    private func wire(_ number: Int32, file: StaticString = #filePath, line: UInt = #line) -> [UInt8] {
        guard let message = ClientMessage.setEncodings([number]) else {
            XCTFail("one number always fits", file: file, line: line)
            return []
        }
        return Array(message.dropFirst(4))
    }

    func testEncodingsAsSection7PrintsThem() {
        XCTAssertEqual(wire(RFBNumbers.Encoding.raw), hex("00 00 00 00"))
        XCTAssertEqual(wire(RFBNumbers.Encoding.copyRect), hex("00 00 00 01"))
        XCTAssertEqual(wire(RFBNumbers.Encoding.hextile), hex("00 00 00 05"))
        XCTAssertEqual(wire(RFBNumbers.Encoding.zrle), hex("00 00 00 10"))
        XCTAssertEqual(RFBNumbers.Encoding.tight, 7)
    }

    func testPseudoEncodingsAsSection8PrintsThem() {
        XCTAssertEqual(wire(RFBNumbers.PseudoEncoding.cursor), hex("ff ff ff 11"))
        XCTAssertEqual(wire(RFBNumbers.PseudoEncoding.desktopSize), hex("ff ff ff 21"))
        XCTAssertEqual(wire(RFBNumbers.PseudoEncoding.lastRect), hex("ff ff ff 20"))
    }

    func testTheNumbersOfTheExtensions() {
        // rfb.md 11.1, 12.1.
        XCTAssertEqual(RFBNumbers.PseudoEncoding.extendedDesktopSize, -308)
        XCTAssertEqual(RFBNumbers.PseudoEncoding.fence, -312)
        XCTAssertEqual(RFBNumbers.PseudoEncoding.continuousUpdates, -313)
        // rfb.md 10.1, 10.2: level n is -32 + n, and -256 + n.
        XCTAssertEqual(RFBNumbers.PseudoEncoding.jpegQualityLevel0, -32)
        XCTAssertEqual(RFBNumbers.PseudoEncoding.jpegQualityLevel0 + RFBNumbers.PseudoEncoding.highestLevel, -23)
        XCTAssertEqual(RFBNumbers.PseudoEncoding.compressionLevel0, -256)
        XCTAssertEqual(RFBNumbers.PseudoEncoding.compressionLevel0 + RFBNumbers.PseudoEncoding.highestLevel, -247)
        // rfb.md 12.1, 11.2: message types.
        XCTAssertEqual(RFBNumbers.ClientMessageType.enableContinuousUpdates, 150)
        XCTAssertEqual(RFBNumbers.ServerMessageType.endOfContinuousUpdates, 150)
        XCTAssertEqual(RFBNumbers.ClientMessageType.fence, 248)
        XCTAssertEqual(RFBNumbers.ServerMessageType.fence, 248)
        XCTAssertEqual(RFBNumbers.ClientMessageType.setDesktopSize, 251)
    }

    func testTheCoreMessageTypesAndSizesOfSection2Point5() {
        XCTAssertEqual(RFBNumbers.ClientMessageType.setPixelFormat, 0)
        XCTAssertEqual(RFBNumbers.ClientMessageType.setEncodings, 2)
        XCTAssertEqual(RFBNumbers.ClientMessageType.framebufferUpdateRequest, 3)
        XCTAssertEqual(RFBNumbers.ClientMessageType.keyEvent, 4)
        XCTAssertEqual(RFBNumbers.ClientMessageType.pointerEvent, 5)
        XCTAssertEqual(RFBNumbers.ClientMessageType.clientCutText, 6)
        XCTAssertEqual(RFBNumbers.ServerMessageType.framebufferUpdate, 0)
        XCTAssertEqual(RFBNumbers.ServerMessageType.setColourMapEntries, 1)
        XCTAssertEqual(RFBNumbers.ServerMessageType.bell, 2)
        XCTAssertEqual(RFBNumbers.ServerMessageType.serverCutText, 3)

        XCTAssertEqual(RFBNumbers.MessageLength.setPixelFormat, 20)
        XCTAssertEqual(RFBNumbers.MessageLength.setEncodingsHeader, 4)
        XCTAssertEqual(RFBNumbers.MessageLength.framebufferUpdateRequest, 10)
        XCTAssertEqual(RFBNumbers.MessageLength.keyEvent, 8)
        XCTAssertEqual(RFBNumbers.MessageLength.pointerEvent, 6)
        XCTAssertEqual(RFBNumbers.MessageLength.cutTextHeader, 8)
        XCTAssertEqual(RFBNumbers.MessageLength.framebufferUpdateHeader, 4)
        XCTAssertEqual(RFBNumbers.MessageLength.rectangleHeader, 12)
        XCTAssertEqual(RFBNumbers.MessageLength.setColourMapEntriesHeader, 6)
        XCTAssertEqual(RFBNumbers.MessageLength.colourMapEntry, 6)
        // The examples of the notes have these sizes: one update of one Raw
        // pixel at 32 bits (rfb.md 8.3) is 4 + 12 + 4 bytes before LastRect.
        XCTAssertEqual(hex("00 00 ff ff  00 00 00 00 00 01 00 01 00 00 00 00  00 00 ff 00").count,
                       RFBNumbers.MessageLength.framebufferUpdateHeader + RFBNumbers.MessageLength.rectangleHeader + 4)
        // SetColourMapEntries for two colours (rfb.md 6.2).
        XCTAssertEqual(hex("01 00 00 00 00 02  00 00 00 00 00 00  ff ff ff ff ff ff").count,
                       RFBNumbers.MessageLength.setColourMapEntriesHeader + 2 * RFBNumbers.MessageLength.colourMapEntry)
    }

    func testTheHandshakesNumbers() {
        XCTAssertEqual(RFBNumbers.registeredPort, 5900)
        // rfb.md 3.2: the three version messages are 12 bytes.
        for message in ["52 46 42 20 30 30 33 2e 30 30 33 0a", "52 46 42 20 30 30 33 2e 30 30 37 0a",
                        "52 46 42 20 30 30 33 2e 30 30 38 0a", "52 46 42 20 30 30 33 2e 38 38 39 0a"] {
            XCTAssertEqual(hex(message).count, RFBNumbers.Version.messageLength)
        }
        XCTAssertEqual([RFBNumbers.Version.minor3, RFBNumbers.Version.minor7, RFBNumbers.Version.minor8], [3, 7, 8])
        XCTAssertEqual(RFBNumbers.Version.major, 3)
        XCTAssertEqual(RFBNumbers.Version.appleMinor, 889)
        // rfb.md 3.4, 15.1: a Mac's list is 30, 33, 36, 2, 35.
        XCTAssertEqual(RFBNumbers.SecurityType.invalid, 0)
        XCTAssertEqual(RFBNumbers.SecurityType.none, 1)
        XCTAssertEqual(RFBNumbers.SecurityType.vncAuthentication, 2)
        XCTAssertEqual(RFBNumbers.SecurityType.diffieHellman, 30)
        XCTAssertEqual(hex("05 1e 21 24 02 23")[1], RFBNumbers.SecurityType.diffieHellman)
        XCTAssertEqual(RFBNumbers.VNCAuthentication.challengeLength, hex("00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff").count)
        XCTAssertEqual(RFBNumbers.VNCAuthentication.keyLength, hex("70 6c 75 73 72 66 62 00").count)
        XCTAssertEqual(RFBNumbers.SecurityResult.accepted, 0)
        XCTAssertEqual(RFBNumbers.SecurityResult.failed, 1)
        XCTAssertEqual(RFBNumbers.SecurityResult.tooManyAttempts, 2)
        XCTAssertEqual(RFBNumbers.Init.sharedFlag, 1)
        // rfb.md 3.10: width, height, the pixel format, the name's length.
        XCTAssertEqual(RFBNumbers.Init.serverInitFixedLength, 2 + 2 + RFBNumbers.Init.pixelFormatLength + 4)
        XCTAssertEqual(RFBNumbers.Init.pixelFormatLength, RFBPixelFormat.bits32.wireBytes.count)
    }

    func testHextileAndZRLE() {
        // rfb.md 7.4: the masks one server used are all made of the five
        // bits.
        XCTAssertEqual(RFBNumbers.Hextile.tileSide, 16)
        XCTAssertEqual(RFBNumbers.Hextile.raw | RFBNumbers.Hextile.backgroundSpecified
            | RFBNumbers.Hextile.foregroundSpecified | RFBNumbers.Hextile.anySubrects
            | RFBNumbers.Hextile.subrectsColoured, RFBNumbers.Hextile.definedBits)
        for mask: UInt8 in [0, 1, 2, 8, 10, 12, 14, 24, 26, 0x0e, 0x18] {
            XCTAssertEqual(mask & ~RFBNumbers.Hextile.definedBits, 0)
        }
        // The first tile of the worked example, 0e: background, foreground,
        // subrectangles.
        XCTAssertEqual(RFBNumbers.Hextile.backgroundSpecified | RFBNumbers.Hextile.foregroundSpecified
            | RFBNumbers.Hextile.anySubrects, 0x0e)
        XCTAssertEqual(RFBNumbers.Hextile.anySubrects | RFBNumbers.Hextile.subrectsColoured, 0x18)

        // rfb.md 7.6, 7.7.
        XCTAssertEqual(RFBNumbers.ZRLE.tileSide, 64)
        XCTAssertEqual(RFBNumbers.ZRLE.raw, 0)
        XCTAssertEqual(RFBNumbers.ZRLE.solid, 1)
        XCTAssertEqual(RFBNumbers.ZRLE.packedPalette, 2...16)
        XCTAssertEqual(RFBNumbers.ZRLE.plainRunLength, 128)
        XCTAssertEqual(RFBNumbers.ZRLE.paletteRunLength, 130...255)
        XCTAssertEqual(RFBNumbers.ZRLE.runLengthBit, 0x80)
        // The palette run-length tile of the notes, 83: a palette of 3.
        XCTAssertTrue(RFBNumbers.ZRLE.paletteRunLength.contains(0x83))
        XCTAssertEqual(0x83 & ~RFBNumbers.ZRLE.runLengthBit, 3)
        // The subencodings a decoder must refuse are in neither range.
        for refused: UInt8 in [17, 126, 127, 129] {
            XCTAssertFalse(RFBNumbers.ZRLE.packedPalette.contains(refused))
            XCTAssertFalse(RFBNumbers.ZRLE.paletteRunLength.contains(refused))
        }
        // A run of 256 is ff 00: 255 says another byte follows.
        XCTAssertEqual(RFBNumbers.ZRLE.runLengthContinues, 255)
    }

    func testTight() {
        // rfb.md 9.3: the control bytes one server sent.
        XCTAssertEqual(0x80 & RFBNumbers.Tight.typeBits, RFBNumbers.Tight.fill)
        XCTAssertEqual(0x90 & RFBNumbers.Tight.typeBits, RFBNumbers.Tight.jpeg)
        // F5 of rfb.md 9.14, 8f: a fill with all four reset bits.
        XCTAssertEqual(0x8f & RFBNumbers.Tight.typeBits, RFBNumbers.Tight.fill)
        XCTAssertEqual(0x8f & RFBNumbers.Tight.resetBits, 0x0f)
        // 50: basic, stream 1, a filter byte. 60: stream 2, a filter byte.
        // 00: stream 0, no filter byte. 70 (vector C2): stream 3.
        for (control, stream, filter) in [(UInt8(0x50), UInt8(1), true), (0x60, 2, true), (0x00, 0, false), (0x70, 3, true), (0x20, 2, false)] {
            XCTAssertEqual(control & RFBNumbers.Tight.notBasicBit, 0)
            XCTAssertEqual((control >> RFBNumbers.Tight.streamShift) & RFBNumbers.Tight.streamMask, stream)
            XCTAssertEqual(control & RFBNumbers.Tight.filterByteFollows != 0, filter)
        }
        XCTAssertEqual(RFBNumbers.Tight.streamCount, 4)
        XCTAssertEqual([RFBNumbers.Tight.filterCopy, RFBNumbers.Tight.filterPalette, RFBNumbers.Tight.filterGradient], [0, 1, 2])
        XCTAssertEqual(RFBNumbers.Tight.uncompressedBelow, 12)
        // rfb.md 9.8: ff ff ff is the largest compact length, 22 bits.
        XCTAssertEqual(RFBNumbers.Tight.compactLengthMaximum, 0x7f | 0x7f << 7 | 0xff << 14)
        XCTAssertEqual(RFBNumbers.Tight.compactLengthMaximum, 4_194_303)
        XCTAssertEqual(RFBNumbers.Tight.paletteMaximum, 256)
    }

    func testFenceAndDesktopSize() {
        // rfb.md 12.2: the flags of the exchanges one server answered.
        XCTAssertEqual(RFBNumbers.Fence.blockBefore, 1)
        XCTAssertEqual(RFBNumbers.Fence.blockAfter, 2)
        XCTAssertEqual(RFBNumbers.Fence.syncNext, 4)
        XCTAssertEqual(RFBNumbers.Fence.request, 0x8000_0000)
        XCTAssertEqual(RFBNumbers.Fence.blockBefore | RFBNumbers.Fence.blockAfter | RFBNumbers.Fence.syncNext,
                       RFBNumbers.Fence.understoodBits)
        XCTAssertEqual(RFBNumbers.Fence.payloadMaximum, 64)
        XCTAssertEqual(RFBNumbers.Fence.headerLength, 1 + 3 + 4 + 1)
        // rfb.md 11.1.
        XCTAssertEqual([RFBNumbers.DesktopSize.reasonServer, RFBNumbers.DesktopSize.reasonThisClient,
                        RFBNumbers.DesktopSize.reasonOtherClient], [0, 1, 2])
        XCTAssertEqual(RFBNumbers.DesktopSize.statusCarriedOut, 0)
        XCTAssertEqual(RFBNumbers.DesktopSize.screenListHeader, 4)
        XCTAssertEqual(RFBNumbers.DesktopSize.screenEntry, 4 + 2 + 2 + 2 + 2 + 4)
    }

    func testTheModifierKeysymsOfAnAppleHost() {
        // rfb.md 15.5, row 11: Alt goes as Meta and Super as Hyper.
        XCTAssertEqual(RFBNumbers.AppleModifier.altLeft, 0xffe9)
        XCTAssertEqual(RFBNumbers.AppleModifier.altRight, 0xffea)
        XCTAssertEqual(RFBNumbers.AppleModifier.metaLeft, 0xffe7)
        XCTAssertEqual(RFBNumbers.AppleModifier.metaRight, 0xffe8)
        XCTAssertEqual(RFBNumbers.AppleModifier.superLeft, 0xffeb)
        XCTAssertEqual(RFBNumbers.AppleModifier.superRight, 0xffec)
        XCTAssertEqual(RFBNumbers.AppleModifier.hyperLeft, 0xffed)
        XCTAssertEqual(RFBNumbers.AppleModifier.hyperRight, 0xffee)
    }
}
