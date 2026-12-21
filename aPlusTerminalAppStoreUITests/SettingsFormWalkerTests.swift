import XCTest

final class SettingsFormWalkerTests: XCTestCase {
    private typealias Page = SettingsFormWalker.Page
    private typealias WalkError = SettingsFormWalker.WalkError

    func testOneStationaryDragDoesNotEndTheWalkOrLoseEvidence() throws {
        let top: Set<String> = ["First", "Shared"]
        let bottom: Set<String> = ["Shared", "Last"]
        let first = Page(texts: ["Start"], rows: top)
        var script = [
            Page(texts: ["meshyy"], rows: top),
            Page(texts: ["Last"], rows: bottom),
            Page(texts: ["Still here"], rows: bottom),
            Page(texts: ["Confirmed"], rows: bottom)
        ].makeIterator()
        let pages = try SettingsFormWalker.collectPages(from: first, maxDrags: 6) {
            try XCTUnwrap(script.next(), "Dragged past the confirmed bottom")
        }
        XCTAssertEqual(pages.flatMap(\.texts), ["Start", "meshyy", "Last", "Still here", "Confirmed"])
        XCTAssertEqual(pages.flatMap(\.meshyyHits), ["meshyy"])
    }

    func testFirstStationaryDragAtTheLimitDoesNotGrantAnotherDrag() {
        let first = Page(texts: [], rows: ["First", "Shared"])
        var drags = 0
        XCTAssertThrowsError(try SettingsFormWalker.collectPages(from: first, maxDrags: 2) {
            drags += 1
            return Page(texts: [], rows: ["Shared", "Last"])
        }) { error in
            XCTAssertEqual(error as? WalkError, .unconfirmedBottom(maxDrags: 2))
        }
        XCTAssertEqual(drags, 2)
    }

    func testConfirmationCanUseTheLastAllowedDrag() throws {
        let page = Page(texts: ["Only page"], rows: ["Row"])
        let pages = try SettingsFormWalker.collectPages(from: page, maxDrags: 2) { page }
        XCTAssertEqual(pages.count, 3)
    }

    func testEmptySnapshotsCannotConfirmTheBottom() {
        let empty = Page(texts: [], rows: [])
        XCTAssertThrowsError(try SettingsFormWalker.collectPages(from: empty, maxDrags: 2) { empty }) { error in
            XCTAssertEqual(error as? WalkError, .gap(previous: [], next: []))
        }
    }

    func testDisjointPagesFailImmediately() {
        let first = Page(texts: [], rows: ["First"])
        var drags = 0
        XCTAssertThrowsError(try SettingsFormWalker.collectPages(from: first, maxDrags: 4) {
            drags += 1
            return Page(texts: [], rows: ["Last"])
        }) { error in
            XCTAssertEqual(error as? WalkError, .gap(previous: ["First"], next: ["Last"]))
        }
        XCTAssertEqual(drags, 1)
    }

    func testSnapshotFailureIsNotRetried() {
        enum SnapshotError: Error { case unavailable }
        let first = Page(texts: [], rows: ["First"])
        var drags = 0
        XCTAssertThrowsError(try SettingsFormWalker.collectPages(from: first, maxDrags: 4) {
            drags += 1
            throw SnapshotError.unavailable
        }) { error in
            XCTAssertEqual(error as? SnapshotError, .unavailable)
        }
        XCTAssertEqual(drags, 1)
    }
}
