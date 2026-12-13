import XCTest
import RemoteCore

final class RemoteInputTests: XCTestCase {
    /// The four named keys, by the values docs/protocol/rfb.md records.
    func testNamedKeysymsHaveTheirX11Values() {
        XCTAssertEqual(RemoteKeysym.backspace.rawValue, 0xFF08)
        XCTAssertEqual(RemoteKeysym.tab.rawValue, 0xFF09)
        XCTAssertEqual(RemoteKeysym.return.rawValue, 0xFF0D)
        XCTAssertEqual(RemoteKeysym.escape.rawValue, 0xFF1B)
    }

    /// Any keysym can be carried, named here or not.
    func testAKeysymIsItsNumber() {
        XCTAssertEqual(RemoteKeysym(0x41).rawValue, 0x41)
        XCTAssertEqual(RemoteKeysym(rawValue: 0x0100_017C), RemoteKeysym(0x0100_017C))
        XCTAssertNotEqual(RemoteKeysym.tab, .escape)
    }

    func testPointerButtonsAreThreeSeparateBits() {
        XCTAssertEqual(RemotePointerButtons.left.rawValue, 1)
        XCTAssertEqual(RemotePointerButtons.middle.rawValue, 2)
        XCTAssertEqual(RemotePointerButtons.right.rawValue, 4)
        let held: RemotePointerButtons = [.left, .right]
        XCTAssertEqual(held.symmetricDifference([.left]), [.right])
    }
}
