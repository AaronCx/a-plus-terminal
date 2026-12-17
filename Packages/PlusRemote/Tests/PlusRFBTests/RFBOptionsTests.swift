import XCTest
@testable import PlusRFB

/// What a connection uses unless a test says otherwise.
final class RFBOptionsTests: XCTestCase {
    func testTheStandardOptions() {
        let options = RFBOptions.standard
        XCTAssertNil(options.pixelFormat, "the quality decides the format")
        XCTAssertNil(options.encodings, "the client's own list")
        XCTAssertNil(options.requestRegion, "the whole framebuffer")
        XCTAssertEqual(options.highestVersion, 8)
        XCTAssertEqual(options.limits, .standard)
    }

    func testTheAccountLoginComesBeforeTheVNCPassword() {
        // docs/protocol/rfb.md 15.3, row 1: None, then the login with an
        // account's name, then the VNC password. So a Mac, which lists both
        // logins, is never given an account's password as a type 2 answer.
        XCTAssertEqual(RFBOptions.standard.securityOrder, [1, 30, 2])
    }

    func testTheLoginsRandomBytesAreTheSystems() {
        // Two draws of 32 bytes from the system's generator: filled, and not
        // the same.
        var first = [UInt8](repeating: 0, count: 32)
        var second = [UInt8](repeating: 0, count: 32)
        XCTAssertTrue(first.withUnsafeMutableBytes { RFBOptions.standard.random($0) })
        XCTAssertTrue(second.withUnsafeMutableBytes { RFBOptions.standard.random($0) })
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(first, [UInt8](repeating: 0, count: 32))
    }

    func testTheClockNeverRunsBackwards() {
        let clock = RFBOptions.standard.clock
        var last = clock()
        XCTAssertGreaterThan(last, 0)
        for _ in 0..<1_000 {
            let now = clock()
            XCTAssertGreaterThanOrEqual(now, last)
            last = now
        }
    }

    func testATestCanTurnEveryOption() {
        var options = RFBOptions.standard
        options.pixelFormat = .bits8
        options.encodings = [RFBNumbers.Encoding.hextile]
        options.securityOrder = [RFBNumbers.SecurityType.none]
        options.highestVersion = 3
        options.requestRegion = PixelRect(x: 400, y: 0, width: 128, height: 64)
        options.limits.cursorSide = 8
        options.clock = { 42 }
        options.random = { buffer in
            for index in 0..<buffer.count { buffer[index] = 7 }
            return true
        }
        XCTAssertEqual(options.pixelFormat, .bits8)
        XCTAssertEqual(options.encodings, [5])
        XCTAssertEqual(options.securityOrder, [1])
        XCTAssertEqual(options.highestVersion, 3)
        XCTAssertEqual(options.requestRegion, PixelRect(x: 400, y: 0, width: 128, height: 64))
        XCTAssertEqual(options.limits.cursorSide, 8)
        XCTAssertEqual(options.clock(), 42)
        var drawn = [UInt8](repeating: 0, count: 3)
        XCTAssertTrue(drawn.withUnsafeMutableBytes { options.random($0) })
        XCTAssertEqual(drawn, [7, 7, 7])
        // The standard options are a value: changing a copy changes nothing
        // else.
        XCTAssertEqual(RFBOptions.standard.limits.cursorSide, 1_024)
        XCTAssertNil(RFBOptions.standard.pixelFormat)
    }
}
