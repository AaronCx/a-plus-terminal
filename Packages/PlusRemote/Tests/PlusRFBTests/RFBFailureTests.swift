import RemoteCore
import XCTest
@testable import PlusRFB

/// Every failure, with the category an owner acts on and the sentence a
/// person reads. The sentences are the table of the design this client was
/// built to; a failure that changes its words changes this test.
final class RFBFailureTests: XCTestCase {
    private let host = "example.invalid"
    private let port = 5901

    private func assertFailure(_ failure: RFBFailure, _ category: RemoteBackendError.Category, _ sentence: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(failure.message(host: host, port: port), sentence, file: file, line: line)
        XCTAssertEqual(failure.category, category, file: file, line: line)
        let error = failure.backendError(host: host, port: port)
        XCTAssertEqual(error, RemoteBackendError(category, message: sentence), file: file, line: line)
        XCTAssertEqual(error.errorDescription, sentence, file: file, line: line)
    }

    func testTheTransport() {
        assertFailure(.transport(.refused), .connection, "Nothing is listening at example.invalid, port 5901.")
        assertFailure(.transport(.unreachable("The operation timed out")), .connection,
                      "Could not reach example.invalid: The operation timed out.")
        assertFailure(.transport(.failed("Connection reset by peer.")), .connection,
                      "Could not reach example.invalid: Connection reset by peer.")
        assertFailure(.transport(.unreachable("")), .connection, "Could not reach example.invalid.")
        assertFailure(.transport(.failed("  \n")), .connection, "Could not reach example.invalid.")
    }

    func testBeforeAnyByteOfTheProtocol() {
        assertFailure(.badPort(70_000), .connection, "70000 is not a port number.")
        assertFailure(.badPort(0), .connection, "0 is not a port number.")
        assertFailure(.badPort(-1), .connection, "-1 is not a port number.")
    }

    func testTheVersion() {
        assertFailure(.notRFB, .connection, "example.invalid did not answer like a VNC server.")
        assertFailure(.unsupportedVersion(major: 3, minor: 2), .connection,
                      "The host speaks RFB 3.2, which this app does not support.")
        assertFailure(.unsupportedVersion(major: 2, minor: 0), .connection,
                      "The host speaks RFB 2.0, which this app does not support.")
    }

    func testARefusalWithAndWithoutAReason() {
        assertFailure(.refused(reason: "Too many clients"), .connection,
                      "The host refused the connection: Too many clients.")
        assertFailure(.refused(reason: nil), .connection, "The host refused the connection.")
        assertFailure(.refused(reason: ""), .connection, "The host refused the connection.")
        assertFailure(.refused(reason: "   "), .connection, "The host refused the connection.")
        // A reason that already ends a sentence gets no second full stop.
        assertFailure(.refused(reason: "Server is busy."), .connection,
                      "The host refused the connection: Server is busy.")
        assertFailure(.refused(reason: " Come back later! "), .connection,
                      "The host refused the connection: Come back later!")
    }

    func testNoSignInMethodThisAppSupports() {
        // A Mac's list while this build has no type 30 (rfb.md 15.1, 15.3).
        assertFailure(.noUsableSecurity(offered: [30, 33, 36, 2, 35]), .connection,
                      "The host offers only sign-in methods this app does not support (numbers 30, 33, 36, 2, 35).")
        assertFailure(.noUsableSecurity(offered: [16]), .connection,
                      "The host offers only sign-in methods this app does not support (numbers 16).")
    }

    func testCredentialsThatCannotBeUsedAreAuthenticationFailures() {
        assertFailure(.credentialMissing(.password), .authentication, "No password is saved for this host.")
        // An owner of an account login may hold a password and no name.
        assertFailure(.credentialMissing(.usernameAndPassword), .authentication,
                      "This host asks for an account name and a password, and they are not both saved for it.")
        assertFailure(.credentialWrongKind, .authentication,
                      "This host asks for an account name as well as a password.")
        assertFailure(.credentialUnusable, .authentication,
                      "The account name or the password cannot be used with this sign-in: each may be at most 63 bytes.")
    }

    func testARejectedLogin() {
        assertFailure(.loginRejected(reason: "Authentication failed", tooMany: false), .authentication,
                      "Authentication failed.")
        assertFailure(.loginRejected(reason: nil, tooMany: false), .authentication, "The host rejected the password.")
        assertFailure(.loginRejected(reason: "", tooMany: false), .authentication, "The host rejected the password.")
        assertFailure(.loginRejected(reason: nil, tooMany: true), .authentication,
                      "Too many failed attempts; the host asks you to wait.")
        // Status 2 is worded as what it is, whatever the host adds.
        assertFailure(.loginRejected(reason: "Authentication failed", tooMany: true), .authentication,
                      "Too many failed attempts; the host asks you to wait.")
    }

    func testASignInThatEndedWithoutACredentialIsAConnectionFailure() {
        // The name and the password are not what is wrong, so an owner must
        // not put "check the username and password" in front of these.
        assertFailure(.securityFailed(reason: "No authentication types available"), .connection,
                      "The host ended the sign-in: No authentication types available.")
        assertFailure(.securityFailed(reason: nil), .connection, "The host ended the sign-in.")
        assertFailure(.loginParameters(keySize: 4_096), .connection,
                      "The host sent sign-in values this app refuses (key size 4096 bytes).")
    }

    func testTheFourStepsOfTheHandshake() {
        assertFailure(.closedDuringHandshake(.version), .connection,
                      "The host closed the connection while agreeing a version.")
        assertFailure(.closedDuringHandshake(.security), .connection,
                      "The host closed the connection while choosing a sign-in method.")
        assertFailure(.closedDuringHandshake(.credential), .connection,
                      "The host closed the connection while waiting for the password.")
        assertFailure(.closedDuringHandshake(.serverInit), .connection,
                      "The host closed the connection before sending its screen.")
        assertFailure(.handshakeTimeout(.version), .connection,
                      "The host stopped answering while agreeing a version.")
        assertFailure(.handshakeTimeout(.security), .connection,
                      "The host stopped answering while choosing a sign-in method.")
        assertFailure(.handshakeTimeout(.credential), .connection,
                      "The host stopped answering while waiting for the password.")
        assertFailure(.handshakeTimeout(.serverInit), .connection,
                      "The host stopped answering before sending its screen.")
    }

    func testTheScreen() {
        assertFailure(.framebufferSize(width: 65_535, height: 65_535), .connection,
                      "The host's screen is 65535 by 65535 pixels, which this app cannot show.")
        assertFailure(.framebufferSize(width: 0, height: 600), .connection,
                      "The host's screen is 0 by 600 pixels, which this app cannot show.")
        assertFailure(.outOfMemory(width: 5_120, height: 2_880), .connection,
                      "There is not enough memory for a 5120 by 2880 screen.")
    }

    func testAfterTheHandshake() {
        assertFailure(.protocolError("unknown message type 252"), .connection,
                      "The host sent data this app could not read (unknown message type 252).")
        assertFailure(.protocolError("ZRLE, rectangle 128,64 256x64: run past the end of the tile"), .connection,
                      "The host sent data this app could not read (ZRLE, rectangle 128,64 256x64: run past the end of the tile).")
        assertFailure(.closedMidMessage, .connection, "The connection ended in the middle of an update.")
        assertFailure(.notReading, .connection, "The host stopped accepting input.")
        assertFailure(.internalError, .connection, "This app hit an internal error while reading from the host.")
    }

    func testOnlyTheFourCredentialFailuresAreAuthenticationFailures() {
        let all: [RFBFailure] = [
            .transport(.refused), .transport(.unreachable("x")), .transport(.failed("x")), .badPort(0), .notRFB,
            .unsupportedVersion(major: 3, minor: 0), .refused(reason: nil), .noUsableSecurity(offered: []),
            .credentialMissing(.password), .credentialMissing(.usernameAndPassword), .credentialWrongKind,
            .credentialUnusable, .loginRejected(reason: nil, tooMany: false), .securityFailed(reason: nil), .loginParameters(keySize: 0),
            .closedDuringHandshake(.version), .handshakeTimeout(.serverInit), .framebufferSize(width: 0, height: 0),
            .outOfMemory(width: 1, height: 1), .protocolError(""), .closedMidMessage, .notReading, .internalError,
        ]
        let authentication = all.filter { $0.category == .authentication }
        XCTAssertEqual(authentication, [
            .credentialMissing(.password), .credentialMissing(.usernameAndPassword), .credentialWrongKind,
            .credentialUnusable, .loginRejected(reason: nil, tooMany: false),
        ])
        for failure in all {
            let message = failure.message(host: host, port: port)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.hasSuffix("."), "\(failure): \(message)")
        }
    }

    func testFailuresCompareByWhatTheyHold() {
        XCTAssertEqual(RFBFailure.refused(reason: "a"), .refused(reason: "a"))
        XCTAssertNotEqual(RFBFailure.refused(reason: "a"), .refused(reason: "b"))
        XCTAssertNotEqual(RFBFailure.closedDuringHandshake(.version), .handshakeTimeout(.version))
        XCTAssertNotEqual(RFBFailure.transport(.unreachable("x")), .transport(.failed("x")))
    }
}
