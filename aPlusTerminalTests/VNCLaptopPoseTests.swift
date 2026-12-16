import CoreGraphics
import XCTest
@testable import aPlusTerminal

/// The Monitor's laptop pose (`VNCLaptopPose`): the remote screen above the
/// fold, nothing on the band, the drawn keyboard and the trackpad below it,
/// from the terminal's split, the setting and the window's insets. They took
/// over the three tests of the layout that went with the trackpad-only deck.
/// Group M.
final class VNCLaptopPoseTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 669, height: 951)
    /// The iPhone Duo simulator's band in the laptop pose (iOS 27.2).
    private let duoBand = CGRect(x: 0, y: 455.5, width: 669, height: 40)
    private let duoInsets = RemoteDeckInsets(bottom: 34)
    private let macRows = RemoteDeckKeys.rows(pc: false, topRow: .shortcuts)

    private func fold(band: CGRect?, contentTop: CGFloat = 102) -> DuoFold {
        DuoFold.reading(regions: band.map { [$0] } ?? [], localOrigin: .zero, window: window, contentTop: contentTop)
    }

    /// M1. The Duo's window: the Mac above the fold, the band, and below it
    /// the keys and the trackpad where the design's section 3.2 puts them.
    func testTheDuosWindowHasTheMacAboveTheFoldAndTheDeckBelowIt() throws {
        let pose = try XCTUnwrap(VNCLaptopPose(fold: fold(band: duoBand), enabled: true, insets: duoInsets))
        XCTAssertEqual(pose.screen, CGRect(x: 0, y: 102, width: 669, height: 353.5), "the screen ends at the fold")
        XCTAssertEqual(pose.split.band, duoBand)
        XCTAssertEqual(pose.split.input, CGRect(x: 0, y: 495.5, width: 669, height: 455.5))
        XCTAssertEqual(pose.lowerHeight, window.maxY - duoBand.minY, "the inset runs from the fold to the bottom")
        XCTAssertEqual(pose.deck.arrangement, .trackpadUnder)
        XCTAssertEqual(pose.inWindow(pose.deck.keys), CGRect(x: 6, y: 503.5, width: 657, height: 272))
        XCTAssertEqual(pose.inWindow(pose.deck.trackpad), CGRect(x: 6, y: 783.5, width: 657, height: 133.5))
        XCTAssertEqual(pose.inWindow(pose.deck.trackpad).maxY, window.maxY - 34, "it ends at the safe area")
        XCTAssertEqual(pose.inWindow(pose.deck.touchArea).minY, duoBand.maxY, "touches start below the band")
    }

    /// M2. Wherever the fold is: nothing of the deck and nothing of the
    /// screen on the band, the screen above it and the deck below it.
    func testNothingIsOnTheBandWhereverTheFoldIs() {
        var posed = 0
        for y in stride(from: CGFloat(-40), through: 991, by: 7.5) {
            for thickness in [CGFloat(1), 20, 40, 80] {
                let band = CGRect(x: 0, y: y, width: 669, height: thickness)
                guard let pose = VNCLaptopPose(fold: fold(band: band), enabled: true, insets: duoInsets) else { continue }
                posed += 1
                let what = "band at \(y), \(thickness) points"
                let split = pose.split
                let deck = pose.deck.places(for: macRows).map { pose.inWindow($0.cell) }
                    + [pose.inWindow(pose.deck.trackpad), pose.inWindow(pose.deck.touchArea)]
                for rect in deck + [pose.screen] {
                    XCTAssertFalse(rect.insetBy(dx: 0.001, dy: 0.001).intersects(split.band), "on the band: \(what)")
                }
                XCTAssertEqual(pose.screen.maxY, split.band.minY, "the screen ends at the fold: \(what)")
                XCTAssertGreaterThanOrEqual(pose.screen.height, VNCLaptopPose.minimumScreenHeight, what)
                for rect in deck {
                    XCTAssertTrue(split.input.insetBy(dx: -0.001, dy: -0.001).contains(rect), "below the fold: \(what)")
                }
            }
        }
        XCTAssertGreaterThan(posed, 100, "the sweep exercised the pose")
    }

    /// M3. Everything that is the Standard layout, with the system keyboard:
    /// the setting off, flat, a book, closed or any other phone, too little
    /// room above the fold or below it, and the window's insets not read yet.
    func testEveryOtherCaseIsTheStandardLayout() {
        XCTAssertNotNil(VNCLaptopPose(fold: fold(band: duoBand), enabled: true, insets: duoInsets), "the pose itself")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: duoBand), enabled: false, insets: duoInsets), "setting off")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: duoBand), enabled: true, insets: nil), "insets not read yet")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: nil), enabled: true, insets: duoInsets), "flat")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: CGRect(x: 314.5, y: 0, width: 40, height: 951)), enabled: true,
                                   insets: duoInsets), "book")
        XCTAssertNil(VNCLaptopPose(fold: .flat, enabled: true, insets: duoInsets), "closed, or any other phone")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: CGRect(x: 0, y: 820, width: 669, height: 40)), enabled: true,
                                   insets: duoInsets), "too little room for the keyboard below the fold")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: CGRect(x: 0, y: 150, width: 669, height: 40)), enabled: true,
                                   insets: duoInsets), "too little room for the remote screen above it")
        // A pane that holds the keyboard beside the trackpad is still a pose;
        // one that holds neither arrangement is not.
        XCTAssertEqual(VNCLaptopPose(fold: fold(band: CGRect(x: 0, y: 600, width: 669, height: 40)), enabled: true,
                                     insets: duoInsets)?.deck.arrangement, .trackpadBeside, "a lower fold")
        XCTAssertNil(VNCLaptopPose(fold: fold(band: CGRect(x: 0, y: 650, width: 669, height: 40)), enabled: true,
                                   insets: duoInsets), "a pane of 261 points")
    }
}
