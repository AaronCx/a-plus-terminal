#if MESHYY
import XCTest
@testable import aPlusTerminal

/// The VNC launch seed's beta fields (`backend`, `frameMarker`), which the
/// perf runs and the live keyboard tests set: how they decode, what a seed
/// that does not decode says, and that the backend is written both ways.
@MainActor
final class VNCSeedTests: XCTestCase {
    private let suiteName = "VNCSeedTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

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
        XCTAssertNil(without.backend)
        XCTAssertNil(without.frameMarker)

        let ours = try seed(#"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","quality":"fast","backend":"plusrfb","frameMarker":true}"#)
        XCTAssertEqual(ours.backend, .plusRFB)
        XCTAssertEqual(ours.frameMarker, true)
        XCTAssertEqual(ours.quality, .fast)

        let shipping = try seed(#"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","backend":"royalvnc","frameMarker":false}"#)
        XCTAssertEqual(shipping.backend, .royalVNC)
        XCTAssertEqual(shipping.frameMarker, false)
    }

    /// A seed that does not decode is not used, and the reason names the
    /// field, so the run's log says why no monitor opened.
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

    /// Both ways, as the quality: a seed that names no backend gets RoyalVNC
    /// over a PlusRFB an earlier run left, so one run cannot leave the next
    /// on the wrong backend.
    func testTheBackendIsWrittenBothWays() throws {
        let settings = AppSettings(defaults: defaults)
        settings.vncBackend = .plusRFB

        TestSeed.applyVNCBackend(of: try seed(plain), to: settings)
        XCTAssertEqual(settings.vncBackend, .royalVNC, "a seed without a backend left PlusRFB chosen")
        XCTAssertEqual(defaults.string(forKey: VNCBackendChoice.defaultsKey), "royalvnc")

        TestSeed.applyVNCBackend(of: try seed(#"{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","backend":"plusrfb"}"#),
                                 to: settings)
        XCTAssertEqual(settings.vncBackend, .plusRFB)
        XCTAssertEqual(defaults.string(forKey: VNCBackendChoice.defaultsKey), "plusrfb")
    }
}
#endif
