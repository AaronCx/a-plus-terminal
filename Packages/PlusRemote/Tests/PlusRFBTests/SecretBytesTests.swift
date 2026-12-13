import RemoteCore
import XCTest
@testable import PlusRFB

/// The buffer a credential's bytes live in while PlusRFB holds them.
final class SecretBytesTests: XCTestCase {
    /// Made up, and marked so that a leak would be found by searching for it.
    private let marker = "MARKER-not-a-password"

    func testItHoldsTheUTF8BytesAndWipesThemInPlace() {
        let secret = SecretBytes(utf8: "pässword")
        XCTAssertEqual(secret.count, 9)
        XCTAssertEqual(secret.withBytes { Array($0) }, Array("pässword".utf8))
        let address = secret.withBytes { UInt(bitPattern: $0.baseAddress) }

        secret.wipe()
        // The same bytes, where they were, are zero: not a copy of them.
        XCTAssertEqual(secret.count, 9)
        XCTAssertEqual(secret.withBytes { Array($0) }, [UInt8](repeating: 0, count: 9))
        XCTAssertEqual(secret.withBytes { UInt(bitPattern: $0.baseAddress) }, address)

        // Wiping twice, and wiping nothing, is harmless.
        secret.wipe()
        SecretBytes([]).wipe()
        XCTAssertEqual(SecretBytes(utf8: "").count, 0)
    }

    func testItNeverShowsWhatItHolds() {
        let secret = SecretBytes(utf8: marker)
        var dumped = ""
        dump(secret, to: &dumped)
        for text in [String(describing: secret), String(reflecting: secret), "\(secret)", dumped] {
            XCTAssertFalse(text.contains("MARKER"), text)
            XCTAssertTrue(text.contains("redacted"), text)
        }
        XCTAssertTrue(Mirror(reflecting: secret).children.isEmpty)
    }

    func testACredentialBecomesBuffersAndNeverShowsThem() {
        let password = CredentialBytes(.password(marker))
        guard case .password(let bytes) = password else { return XCTFail("\(password)") }
        XCTAssertEqual(bytes.withBytes { Array($0) }, Array(marker.utf8))

        let both = CredentialBytes(.usernamePassword(username: "ann", password: marker))
        guard case .namePassword(let name, let secret) = both else { return XCTFail("\(both)") }
        XCTAssertEqual(name.withBytes { Array($0) }, Array("ann".utf8))
        XCTAssertEqual(secret.withBytes { Array($0) }, Array(marker.utf8))
        // The password is the same buffer whichever form the answer had.
        XCTAssertTrue(both.password === secret)
        XCTAssertTrue(password.password === bytes)

        for credential in [password, both] {
            var dumped = ""
            dump(credential, to: &dumped)
            for text in [String(describing: credential), String(reflecting: credential), dumped] {
                XCTAssertFalse(text.contains("MARKER"), text)
                XCTAssertFalse(text.contains("ann"), text)
                XCTAssertTrue(text.contains("redacted"), text)
            }
            XCTAssertTrue(Mirror(reflecting: credential).children.isEmpty)
        }

        both.wipe()
        XCTAssertEqual(name.withBytes { Array($0) }, [0, 0, 0])
        XCTAssertTrue(secret.withBytes { $0.allSatisfy { $0 == 0 } })
        password.wipe()
        XCTAssertTrue(bytes.withBytes { $0.allSatisfy { $0 == 0 } })
    }
}
