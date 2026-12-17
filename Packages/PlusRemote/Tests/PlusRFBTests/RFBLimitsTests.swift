import XCTest
@testable import PlusRFB

/// The bounds of docs/protocol/rfb.md, section 19, row by row. A number
/// changed here without the table, or in the table without this, fails.
final class RFBLimitsTests: XCTestCase {
    private let limits = RFBLimits.standard

    func testEveryNumberOfTheTable() {
        // Rows 1 and 2: the reason string and the desktop's name.
        XCTAssertEqual(limits.reasonKeptBytes, 4_096)
        XCTAssertEqual(limits.reasonLengthMaximum, 65_536)
        XCTAssertEqual(limits.nameKeptBytes, 1_024)
        XCTAssertEqual(limits.nameLengthMaximum, 65_536)
        // Rows 3 and 4: security type 30.
        XCTAssertEqual(limits.loginKeyBytes, 16...512)
        XCTAssertEqual(limits.loginCredentialBytes, 63)
        // Row 5: the framebuffer.
        XCTAssertEqual(limits.framebufferSide, 16_384)
        XCTAssertEqual(limits.framebufferPixels, 40_000_000)
        // Row 11: ZRLE.
        XCTAssertEqual(limits.zrleLengthSlack, 1_024)
        // Row 17: a Tight JPEG.
        XCTAssertEqual(limits.jpegLengthMinimum, 2)
        XCTAssertEqual(limits.jpegLengthFloor, 65_536)
        XCTAssertEqual(limits.jpegBytesPerPixel, 8)
        // Rows 19 to 22: the cursor, screens, cut text, a fence.
        XCTAssertEqual(limits.cursorSide, 1_024)
        XCTAssertEqual(limits.screensKept, 16)
        XCTAssertEqual(limits.cutTextKeptBytes, 1_048_576)
        XCTAssertEqual(limits.fencePayloadBytes, 64)
        // Rows 24 to 26: between the reader and the decoder.
        XCTAssertEqual(limits.receiveChunk, 262_144)
        XCTAssertEqual(limits.inboxHighWater, 8 * 1_048_576)
        XCTAssertEqual(limits.inboxLowWater, 2 * 1_048_576)
        XCTAssertEqual(limits.inboxItemHighWater, 32_768)
        XCTAssertEqual(limits.inboxItemLowWater, 8_192)
        XCTAssertEqual(limits.continuousUpdatesAhead, 16)
        XCTAssertEqual(limits.continuousUpdatesAheadWhenPaused, 8)
        // Rows 28 and 29.
        XCTAssertEqual(limits.jpegDecodedFloorBytes, 32 * 1_048_576)
        XCTAssertEqual(limits.outputPendingBytes, 4 * 1_048_576)
        // Rows 30 to 35: what the client itself never exceeds.
        XCTAssertEqual(limits.clientCutTextBytes, 1_048_576)
        XCTAssertEqual(limits.wheelStepsPerCall, 64)
        XCTAssertEqual(limits.requestsOutstanding, 2)
        XCTAssertEqual(limits.updatesInPipeline, 2)
        XCTAssertEqual(limits.requestsPerSecond, 120)
        XCTAssertEqual(limits.fullRequestRepeats, 3)
        XCTAssertEqual(limits.connectSeconds, 15)
        XCTAssertEqual(limits.handshakeSeconds, 20)
        XCTAssertEqual(limits.keepAliveIdleSeconds, 30)
        XCTAssertEqual(limits.keepAliveIntervalSeconds, 5)
        XCTAssertEqual(limits.keepAliveProbes, 3)
    }

    func testTheNumbersThatDependOnEachOther() {
        // Row 25: a piece is asked for only while fewer items than the mark
        // wait, and one received piece adds at most half its bytes in items
        // and two more (an update of no rectangles is 4 bytes and two
        // items, and the first two bytes of a piece can make four), so the
        // count cannot pass 163,841.
        XCTAssertEqual((limits.inboxItemHighWater - 1) + (limits.receiveChunk / 2 + 2), 163_841)
        // Row 35: a dead path is noticed after about 45 seconds.
        XCTAssertEqual(limits.keepAliveIdleSeconds + limits.keepAliveIntervalSeconds * limits.keepAliveProbes, 45)
        // Reading resumes below the mark it stopped at.
        XCTAssertLessThan(limits.inboxLowWater, limits.inboxHighWater)
        XCTAssertLessThan(limits.inboxItemLowWater, limits.inboxItemHighWater)
        // Row 26: the brake is tighter while the reader is stopped.
        XCTAssertLessThan(limits.continuousUpdatesAheadWhenPaused, limits.continuousUpdatesAhead)
        // Row 4 and the sentence that names it (design 4.5).
        XCTAssertTrue(RFBFailure.credentialUnusable.message(host: "example.invalid", port: 5900)
            .contains("at most \(limits.loginCredentialBytes) bytes"))
        // Rows 21 and 22 against the protocol's own numbers.
        XCTAssertEqual(limits.fencePayloadBytes, RFBNumbers.Fence.payloadMaximum)
    }

    // MARK: Row 5

    private func assertFramebuffer(_ width: Int, _ height: Int, accepted: Bool,
                                   limits: RFBLimits = .standard, file: StaticString = #filePath, line: UInt = #line) {
        let failure = thrownFailure(file: file, line: line) {
            try limits.checkFramebuffer(width: width, height: height)
        }
        if accepted {
            XCTAssertNil(failure, "\(width) by \(height) was refused", file: file, line: line)
        } else {
            XCTAssertEqual(failure, .framebufferSize(width: width, height: height),
                           "\(width) by \(height)", file: file, line: line)
        }
    }

    func testFramebufferSizesAtTheBounds() {
        // Each side from 1 to 16,384.
        assertFramebuffer(1, 1, accepted: true)
        assertFramebuffer(16_384, 1, accepted: true)
        assertFramebuffer(1, 16_384, accepted: true)
        assertFramebuffer(16_385, 1, accepted: false)
        assertFramebuffer(1, 16_385, accepted: false)
        assertFramebuffer(0, 600, accepted: false)
        assertFramebuffer(800, 0, accepted: false)
        assertFramebuffer(0, 0, accepted: false)
        assertFramebuffer(-1, 600, accepted: false)
        assertFramebuffer(800, -600, accepted: false)
        // At most 40,000,000 pixels in all.
        assertFramebuffer(8_000, 5_000, accepted: true)
        assertFramebuffer(8_001, 5_000, accepted: false)
        assertFramebuffer(8_000, 5_001, accepted: false)
        assertFramebuffer(16_384, 2_441, accepted: true)    // 39,993,344
        assertFramebuffer(16_384, 2_442, accepted: false)   // 40,009,728
        assertFramebuffer(16_384, 16_384, accepted: false)
        // The largest size a U16 by U16 header can name, and beyond.
        assertFramebuffer(65_535, 65_535, accepted: false)
        assertFramebuffer(Int.max, Int.max, accepted: false)
        assertFramebuffer(Int.min, Int.min, accepted: false)
    }

    func testTheSizesTheNotesAndTheTestServerUse() {
        assertFramebuffer(800, 600, accepted: true)
        assertFramebuffer(810, 610, accepted: true)
        assertFramebuffer(1_920, 1_080, accepted: true)
        assertFramebuffer(2_560, 720, accepted: true)
        assertFramebuffer(5_120, 2_880, accepted: true)     // 5K: 14.7 million pixels
        assertFramebuffer(7_680, 4_320, accepted: true)     // 8K: 33.2 million pixels
    }

    func testALoweredLimitIsTheOneThatIsChecked() {
        var small = RFBLimits()
        small.framebufferSide = 100
        small.framebufferPixels = 5_000
        assertFramebuffer(100, 50, accepted: true, limits: small)
        assertFramebuffer(101, 1, accepted: false, limits: small)
        assertFramebuffer(100, 51, accepted: false, limits: small)
        XCTAssertNotEqual(small, .standard)
    }

    func testAProductThatDoesNotFitIsRefusedAndDoesNotTrap() {
        var huge = RFBLimits()
        huge.framebufferSide = Int.max
        huge.framebufferPixels = Int.max
        assertFramebuffer(Int.max, Int.max, accepted: false, limits: huge)
        assertFramebuffer(Int.max, 2, accepted: false, limits: huge)
        assertFramebuffer(Int.max, 1, accepted: true, limits: huge)
    }

    // MARK: Row 11

    func testTheZRLELengthBound() {
        // 2 * (tiles + width * height * (bytes per CPIXEL + 1)) + 1024.
        XCTAssertEqual(limits.zrleLengthMaximum(width: 1, height: 1, cpixelBytes: 4), 2 * (1 + 5) + 1_024)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 64, height: 64, cpixelBytes: 3), 2 * (1 + 4_096 * 4) + 1_024)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 65, height: 64, cpixelBytes: 3), 2 * (2 + 65 * 64 * 4) + 1_024)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 68, height: 5, cpixelBytes: 3), 2 * (2 + 68 * 5 * 4) + 1_024)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 1_920, height: 1_080, cpixelBytes: 3),
                       2 * (30 * 17 + 1_920 * 1_080 * 4) + 1_024)
        // A rectangle of no size has no tiles: the slack is what is left.
        XCTAssertEqual(limits.zrleLengthMaximum(width: 0, height: 0, cpixelBytes: 3), 1_024)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 0, height: 9, cpixelBytes: 1), 1_024)
    }

    func testTheSmallestMarginOfTheZRLEBoundIsTheOneTheNotesState() {
        // rfb.md 7.7: the bound is never below what the tiles can need, and
        // the smallest margin, 525 bytes, is at a rectangle of one pixel
        // with 4-byte CPIXELs. The most one tile can take is the larger of
        // 1 + p * (c + 1) and 1 + 127 * c + 2 * p (rfb.md 7.6).
        func largestTile(pixels: Int, cpixel: Int) -> Int {
            max(1 + pixels * (cpixel + 1), 1 + 127 * cpixel + 2 * pixels)
        }
        XCTAssertEqual(largestTile(pixels: 1, cpixel: 4), 511)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 1, height: 1, cpixelBytes: 4) - largestTile(pixels: 1, cpixel: 4), 525)
        // The four figures of the notes for a whole tile.
        XCTAssertEqual((1...4).map { largestTile(pixels: 4_096, cpixel: $0) }, [8_320, 12_289, 16_385, 20_481])
        // Every rectangle of one tile, at every CPIXEL size, has room.
        var smallest = Int.max
        for width in 1...64 {
            for height in 1...64 {
                for cpixel in 1...4 {
                    let margin = limits.zrleLengthMaximum(width: width, height: height, cpixelBytes: cpixel)
                        - largestTile(pixels: width * height, cpixel: cpixel)
                    smallest = min(smallest, margin)
                }
            }
        }
        XCTAssertEqual(smallest, 525)
    }

    func testTheZRLEBoundForArgumentsNoHeaderCanGive() {
        XCTAssertEqual(limits.zrleLengthMaximum(width: -1, height: 5, cpixelBytes: 3), 0)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 5, height: 65_536, cpixelBytes: 3), 0)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 5, height: 5, cpixelBytes: 0), 0)
        XCTAssertEqual(limits.zrleLengthMaximum(width: 5, height: 5, cpixelBytes: 5), 0)
        XCTAssertEqual(limits.zrleLengthMaximum(width: Int.max, height: Int.max, cpixelBytes: 4), 0)
        // The largest rectangle a header can name does not trap.
        XCTAssertEqual(limits.zrleLengthMaximum(width: 65_535, height: 65_535, cpixelBytes: 4),
                       2 * (1_024 * 1_024 + 65_535 * 65_535 * 5) + 1_024)
    }

    // MARK: Rows 17 and 28

    func testTheJPEGLengthBound() {
        // The larger of 65,536 and 8 times width times height.
        XCTAssertEqual(limits.jpegLengthMaximum(width: 1, height: 1), 65_536)
        XCTAssertEqual(limits.jpegLengthMaximum(width: 90, height: 91), 65_536)       // 8 * 8,190 = 65,520
        XCTAssertEqual(limits.jpegLengthMaximum(width: 91, height: 91), 8 * 91 * 91)  // 66,248
        XCTAssertEqual(limits.jpegLengthMaximum(width: 256, height: 128), 262_144)
        // Never more than a compact length can say (rfb.md 9.8).
        XCTAssertEqual(limits.jpegLengthMaximum(width: 2_048, height: 2_048), 4_194_303)
        XCTAssertEqual(limits.jpegLengthMaximum(width: 65_535, height: 65_535), 4_194_303)
        XCTAssertEqual(limits.jpegLengthMaximum(width: 0, height: 0), 65_536)
        XCTAssertEqual(limits.jpegLengthMaximum(width: -1, height: 4), 0)
        XCTAssertEqual(limits.jpegLengthMaximum(width: 4, height: 65_536), 0)
    }

    func testTheBudgetOfDecodedJPEGPixels() {
        // The larger of 32 MiB and the framebuffer's own size.
        XCTAssertEqual(limits.jpegDecodedBudget(width: 800, height: 600), 32 * 1_048_576)
        XCTAssertEqual(limits.jpegDecodedBudget(width: 1_920, height: 1_080), 32 * 1_048_576)
        XCTAssertEqual(limits.jpegDecodedBudget(width: 5_120, height: 2_880), 5_120 * 2_880 * 4)
        XCTAssertEqual(limits.jpegDecodedBudget(width: -1, height: 5), 32 * 1_048_576)
        XCTAssertEqual(limits.jpegDecodedBudget(width: Int.max, height: Int.max), Int.max)
    }

    // MARK: Rows 7 and 8: a rectangle inside the framebuffer

    func testARectangleInsideTheFramebuffer() {
        func inside(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Bool {
            PixelRect(x: x, y: y, width: width, height: height).isInside(width: 800, height: 600)
        }
        XCTAssertTrue(inside(0, 0, 800, 600))
        XCTAssertTrue(inside(799, 599, 1, 1))
        XCTAssertTrue(inside(2, 1, 2, 2))
        XCTAssertFalse(inside(0, 0, 801, 600))
        XCTAssertFalse(inside(0, 0, 800, 601))
        XCTAssertFalse(inside(1, 0, 800, 600))
        XCTAssertFalse(inside(0, 1, 800, 600))
        XCTAssertFalse(inside(800, 0, 1, 1))
        XCTAssertFalse(inside(0, 600, 1, 1))
        // A width or height of zero is legal and draws nothing (rfb.md 7.1,
        // rule 2): it is inside when its corner is.
        XCTAssertTrue(inside(0, 0, 0, 0))
        XCTAssertTrue(inside(800, 600, 0, 0))
        XCTAssertTrue(inside(800, 0, 0, 600))
        XCTAssertFalse(inside(801, 0, 0, 0))
        // The largest numbers a header can carry, and numbers no header can.
        XCTAssertFalse(inside(65_535, 65_535, 65_535, 65_535))
        XCTAssertFalse(inside(-1, 0, 1, 1))
        XCTAssertFalse(inside(0, 0, -1, 1))
        XCTAssertFalse(inside(Int.max, Int.max, Int.max, Int.max))
        XCTAssertFalse(inside(Int.max, 0, 1, 1))
        XCTAssertFalse(inside(Int.min, Int.min, Int.min, Int.min))
    }

    func testARectangleAgainstAFramebufferOfNoSizeOrAnImpossibleOne() {
        let empty = PixelRect(x: 0, y: 0, width: 0, height: 0)
        XCTAssertTrue(empty.isInside(width: 0, height: 0))
        XCTAssertFalse(empty.isInside(width: -1, height: 5))
        XCTAssertFalse(PixelRect(x: 0, y: 0, width: 1, height: 1).isInside(width: 0, height: 0))
        XCTAssertTrue(PixelRect(x: 0, y: 0, width: 1, height: 1).isInside(width: Int.max, height: Int.max))
    }
}
