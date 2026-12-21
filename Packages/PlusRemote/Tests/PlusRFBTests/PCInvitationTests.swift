import Foundation
import XCTest
@testable import PlusRFB

/// Every line here is generated locally. No endpoint is contacted.
final class PCInvitationTests: XCTestCase {
    private var pin: String { String(repeating: "a5", count: 32) }
    private var token: String { String(repeating: "b6", count: 16) }

    private func parse(_ text: String, loopback: Bool = false) -> PCInvitation? {
        var bytes = Array(text.utf8)
        let parsed = PCInvitation(consuming: &bytes, allowLoopback: loopback)
        XCTAssertTrue(bytes.isEmpty)
        return parsed
    }

    private func line(_ address: [Int], _ port: Int = 1024) -> String {
        ["APV1", address.map(String.init).joined(separator: "."), String(port), pin, token]
            .joined(separator: " ")
    }

    func testCanonicalPrivateRangesAndPortEdges() throws {
        for octets in [[10, 0, 0, 0], [10, 255, 255, 255], [172, 16, 0, 1], [172, 31, 0, 0],
                       [192, 168, 255, 255], [100, 64, 0, 0], [100, 127, 255, 255]] {
            for number in [1024, 65535] {
                let parsed = try XCTUnwrap(parse(line(octets, number)))
                XCTAssertTrue(parsed.address.map(Int.init) == octets)
                XCTAssertTrue(Int(parsed.port) == number)
                XCTAssertTrue(parsed.pin == [UInt8](repeating: 0xa5, count: 32))
            }
        }
    }

    func testLoopbackIsExplicitAndExactlyOneAddress() {
        let loopback = line([127, 0, 0, 1])
        XCTAssertNil(parse(loopback))
        XCTAssertNotNil(parse(loopback, loopback: true))
        for octets in [[127, 0, 0, 2], [127, 1, 0, 1], [100, 63, 0, 1], [100, 128, 0, 1],
                       [172, 15, 1, 1], [172, 32, 1, 1], [192, 169, 1, 1], [169, 254, 1, 2],
                       [0, 0, 0, 0], [192, 0, 2, 1], [224, 0, 0, 1], [255, 255, 255, 255],
                       [10, 0, 0, 256], [10, 0, -1, 1], [10, 0, 1], [10, 0, 1, 2, 3]] {
            XCTAssertNil(parse(line(octets), loopback: true))
        }
    }

    func testStrictASCIIAndCanonicalFields() {
        let canonical = line([10, 1, 2, 3])
        let fields = canonical.components(separatedBy: " ")
        for (index, alternatives) in [
            (0, ["apv1", "APV2", "APV1:", "APV1\u{0}"]),
            (1, ["example.invalid", "::1", "10.0x1.2.3", "0" + fields[1], "10..2.3",
                 "+" + fields[1], ["10", "01", "2", "3"].joined(separator: "."),
                 fields[1] + ".", fields[1] + "/8", "１０.1.2.3"]),
            (2, ["0", "1023", "65536", "01024", "+1024", "1e04", "1024\u{0}"]),
            (3, [pin.uppercased(), String(pin.dropLast()), pin + "0", "g" + pin.dropFirst()]),
            (4, [token.uppercased(), String(token.dropLast()), token + "0", "g" + token.dropFirst()])
        ] {
            for replacement in alternatives + [""] {
                var bad = fields
                bad[index] = replacement
                XCTAssertNil(parse(bad.joined(separator: " ")))
            }
        }
        for separator in ["  ", "\t", "\n", "\u{a0}", "\u{200b}"] {
            XCTAssertNil(parse(fields.joined(separator: separator)))
        }
        for bad in ["", " " + canonical, canonical + " ", canonical + "\n", canonical + "\r\n",
                    canonical + "\u{0}", canonical + " 0", String(repeating: "x", count: 125)] {
            XCTAssertNil(parse(bad))
        }
        var invalid = Array(canonical.utf8)
        invalid[invalid.count - 1] = 255
        XCTAssertNil(PCInvitation(consuming: &invalid, allowLoopback: false))
        XCTAssertTrue(invalid.isEmpty)
    }

    func testSingleUseExactClaimAndRedaction() throws {
        let parsed = try XCTUnwrap(parse(line([10, 0, 0, 1])))
        XCTAssertEqual(String(describing: parsed), "PCInvitation")
        XCTAssertEqual(String(reflecting: parsed), "PCInvitation")
        XCTAssertTrue(Mirror(reflecting: parsed).children.isEmpty)
        var diagnostic = ""
        dump(parsed, to: &diagnostic)
        XCTAssertFalse(diagnostic.contains(pin) || diagnostic.contains(token) || diagnostic.contains("APV1"))
        XCTAssertTrue(parsed.takeClaim() == Data("APV1 \(token)\n".utf8))
        XCTAssertNil(parsed.takeClaim())

        let cancelled = try XCTUnwrap(parse(line([10, 0, 0, 1])))
        cancelled.discard()
        XCTAssertNil(cancelled.takeClaim())
    }
}
