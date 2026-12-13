import XCTest
import PlusRFB

/// The configuration as an app sees it: through the public interface alone.
final class PlusRFBConfigurationTests: XCTestCase {
    func testTheDefaults() {
        let configuration = PlusRFBConfiguration(host: "example.invalid")
        XCTAssertEqual(configuration.host, "example.invalid")
        XCTAssertEqual(configuration.port, 5900)
        XCTAssertEqual(configuration.quality, .balanced)
    }

    func testItIsAValue() {
        let first = PlusRFBConfiguration(host: "example.invalid", port: 5901, quality: .fast)
        var second = first
        XCTAssertEqual(first, second)
        second.quality = .sharp
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.quality, .fast)
    }

    func testTheQualitiesHaveStableNames() {
        // An app may keep the choice by its name.
        XCTAssertEqual(PlusRFBConfiguration.Quality.allCases.map(\.rawValue), ["sharp", "balanced", "fast"])
        XCTAssertEqual(PlusRFBConfiguration.Quality(rawValue: "fast"), .fast)
    }
}
