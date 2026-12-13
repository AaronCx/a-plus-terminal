import XCTest
import RemoteCore

final class RemoteStateTests: XCTestCase {
    func testDisconnectedStatesCompareByTheirError() {
        let refused = RemoteBackendError(.authentication, message: "Refused.")
        let dropped = RemoteBackendError(.connection, message: "Dropped.")
        XCTAssertEqual(RemoteConnectionState.disconnected(refused), .disconnected(refused))
        XCTAssertNotEqual(RemoteConnectionState.disconnected(refused), .disconnected(dropped))
        XCTAssertNotEqual(RemoteConnectionState.disconnected(nil), .disconnected(dropped))
        XCTAssertNotEqual(RemoteConnectionState.connected, .connecting)
    }

    /// Code that only knows `Error` still gets the backend's sentence.
    func testAnErrorDescribesItselfWithItsMessage() {
        let error: any Error = RemoteBackendError(.connection, message: "The host closed the connection.")
        XCTAssertEqual(error.localizedDescription, "The host closed the connection.")
    }

    /// A request says what to answer with. It is built here the way a
    /// backend in another module builds it: through the public initializer.
    func testACredentialRequestSaysWhatToAnswerWith() {
        let account = RemoteCredentialRequest(form: .usernameAndPassword)
        XCTAssertEqual(account.form, .usernameAndPassword)
        XCTAssertEqual(account, RemoteCredentialRequest(form: .usernameAndPassword))
        XCTAssertNotEqual(account, RemoteCredentialRequest(form: .password))
    }

    func testACredentialNeverPrintsWhatItHolds() {
        // Made-up values. Variables, not literals at the call, so that no
        // line here has the shape a secret scanner looks for.
        let account = "nobody"
        let hidden = "not-a-real-one"
        let credentials: [RemoteCredential] = [
            .password(hidden),
            .usernamePassword(username: account, password: hidden),
        ]
        /// A value that holds a credential, as a backend's own state does.
        struct Holder {
            var credential: RemoteCredential
        }
        for credential in credentials {
            // `dump` takes a value's own line from `debugDescription` and
            // then lists the value's parts, which `Mirror` supplies, so both
            // are checked as well: on the credential alone, inside a struct
            // and inside a collection.
            var dumped = ""
            dump(credential, to: &dumped)
            dump(Holder(credential: credential), to: &dumped)
            dump([credential], to: &dumped)
            let texts = [String(describing: credential), String(reflecting: credential), "\(credential)", dumped]
            for text in texts {
                XCTAssertFalse(text.contains(hidden), text)
                XCTAssertFalse(text.contains(account), text)
            }
            XCTAssertTrue(dumped.contains("<redacted>"), dumped)
            XCTAssertTrue(Mirror(reflecting: credential).children.isEmpty)
        }
    }
}
