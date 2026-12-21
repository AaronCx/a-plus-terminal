#if MESHYY
import XCTest
@testable import aPlusTerminal

/// Monitor seeds still configure the picture, never the client.
@MainActor
final class VNCSeedTests: XCTestCase {
    private let plain = #"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":""}"#

    private func seed(_ json: String, file: StaticString = #filePath, line: UInt = #line) throws -> TestSeed.SeedServer {
        switch TestSeed.decodeVNCSeed(json) {
        case .success(let seed):
            return seed
        case .failure(let error):
            XCTFail("the seed does not decode: \(error)", file: file, line: line)
            throw error
        }
    }

    func testASeedDecodesWithAndWithoutTheBetaFields() throws {
        let without = try seed(plain)
        XCTAssertEqual(without.name, "perf-5901")
        XCTAssertEqual(without.port, 5901)
        XCTAssertNil(without.quality)
        XCTAssertNil(without.frameMarker)

        let marked = try seed(#"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","quality":"fast","pointer":"touch","frameMarker":true}"#)
        XCTAssertEqual(marked.frameMarker, true)
        XCTAssertEqual(marked.quality, .fast)
        XCTAssertEqual(marked.pointer, .touch)

        let unmarked = try seed(#"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","frameMarker":false}"#)
        XCTAssertEqual(unmarked.frameMarker, false)
    }

    func testASeedThatDoesNotDecodeSaysWhichField() {
        for (field, json) in [
            ("backend", #"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","backend":"PlusRFB"}"#),
            ("frameMarker", #"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","frameMarker":"yes"}"#),
        ] {
            guard case .failure(let error) = TestSeed.decodeVNCSeed(json) else {
                XCTFail("a seed with a bad \(field) decoded")
                continue
            }
            XCTAssertTrue(String(describing: error).contains(field), "the reason does not name \(field): \(error)")
        }
    }

    func testObsoleteSelectorsAreRejectedEvenWhenTheyNameTheCurrentClient() {
        for value in [#""plusrfb""#, #""other""#, "null", "false"] {
            let invalid = String(plain.dropLast()) + #","backend":\#(value)}"#
            XCTAssertThrowsError(try TestSeed.decodeVNCSeed(invalid).get())
        }
        XCTAssertNoThrow(try TestSeed.decodeVNCSeed(plain).get())
    }
}
#endif
