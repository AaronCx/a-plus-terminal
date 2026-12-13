import XCTest
@testable import PlusRFB

/// The failure a body ends with, or nil when it throws nothing. The client's
/// own code throws `RFBFailure` and nothing else: any other error fails the
/// test that asked.
func thrownFailure(file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) -> RFBFailure? {
    do {
        try body()
        return nil
    } catch {
        guard let failure = error as? RFBFailure else {
            XCTFail("threw \(error), which is not an RFBFailure", file: file, line: line)
            return nil
        }
        return failure
    }
}
