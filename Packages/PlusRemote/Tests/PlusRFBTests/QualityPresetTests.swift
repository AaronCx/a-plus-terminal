import XCTest
@testable import PlusRFB

/// What each quality asks the host for, against docs/protocol/rfb.md,
/// sections 10.2 and 16.1.
final class QualityPresetTests: XCTestCase {
    func testThePresetTable() {
        let sharp = PlusRFBConfiguration.Quality.sharp.preset
        XCTAssertEqual(sharp.pixelFormat, .bits32)
        XCTAssertEqual(sharp.compressionLevel, 2)
        let balanced = PlusRFBConfiguration.Quality.balanced.preset
        XCTAssertEqual(balanced.pixelFormat, .bits32)
        XCTAssertEqual(balanced.compressionLevel, 6)
        let fast = PlusRFBConfiguration.Quality.fast.preset
        XCTAssertEqual(fast.pixelFormat, .bits16)
        XCTAssertEqual(fast.compressionLevel, 9)
    }

    func testTheListInOrder() {
        XCTAssertEqual(PlusRFBConfiguration.Quality.sharp.preset.encodings, [1, 16, 5, 0, -239, -223, -224, -254])
        XCTAssertEqual(PlusRFBConfiguration.Quality.balanced.preset.encodings, [1, 16, 5, 0, -239, -223, -224, -250])
        XCTAssertEqual(PlusRFBConfiguration.Quality.fast.preset.encodings, [1, 16, 5, 0, -239, -223, -224, -247])
    }

    func testNothingIsListedThatThisBuildCannotRead() {
        // Tight, ExtendedDesktopSize, ContinuousUpdates and Fence, a JPEG
        // quality level, and the two pointer-position numbers: each joins
        // with its code, or not at all (rfb.md 2.4, 8.5).
        let absent: [Int32] = [7, -308, -313, -312, -232, -225] + (-32 ... -23)
        for quality in PlusRFBConfiguration.Quality.allCases {
            let listed = quality.preset.encodings
            XCTAssertEqual(Set(listed).count, listed.count, "a number is listed twice")
            XCTAssertTrue(Set(listed).isDisjoint(with: absent), "\(quality)")
            // Whatever is listed and brings a rectangle has a reader: the
            // framer frames one of each.
            for number in listed where !(-256 ... -247).contains(number) {
                let data: [UInt8]
                switch number {
                case 1: data = u16(0) + u16(0)
                case 5: data = [2, 0, 0, 0, 0]
                case 16: data = u32(0)
                case 0: data = [0, 0, 0, 0]
                case -239: data = [0, 0, 0, 0, 0x80]
                default: data = []
                }
                let run = FramerRun.play(update([rectHeader(0, 0, 1, 1, number) + data]), listed: listed)
                XCTAssertNil(run.failure, "\(number) is listed and cannot be framed")
                XCTAssertTrue(run.isBetweenMessages, "\(number)")
            }
        }
    }

    func testALevelOutsideItsRangeIsTheNearestBound() {
        XCTAssertEqual(QualityPreset(pixelFormat: .bits32, compressionLevel: -1).encodings.last, -256)
        XCTAssertEqual(QualityPreset(pixelFormat: .bits32, compressionLevel: .max).encodings.last, -247)
    }
}
