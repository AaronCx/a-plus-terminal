import XCTest
@testable import aPlusTerminal

/// iPhone Duo laptop mode's pure logic: posture from fabricated division
/// frames, and the content / band / input split. No fold API is touched, so
/// these run on every simulator, iOS 26 included.
final class DuoPostureTests: XCTestCase {
    /// The inner panel in portrait, about 669 x 951 pt.
    private let window = CGRect(x: 0, y: 0, width: 669, height: 951)
    private let horizontal = CGRect(x: 0, y: 455, width: 669, height: 40)
    private let vertical = CGRect(x: 314, y: 0, width: 40, height: 951)

    // MARK: classify

    func testNoRegionIsFlat() {
        XCTAssertEqual(DuoPosture.classify(regions: [], in: window), .flat)
    }

    func testAHorizontalBandIsLaptopAndAVerticalOneIsBook() {
        XCTAssertEqual(DuoPosture.classify(regions: [horizontal], in: window), .laptop)
        XCTAssertEqual(DuoPosture.classify(regions: [vertical], in: window), .book)
    }

    func testOnlyTheFirstRegionCounts() {
        // Apple's sample: the Duo has one fold, so the first division decides.
        XCTAssertEqual(DuoPosture.classify(regions: [horizontal, vertical], in: window), .laptop)
        XCTAssertEqual(DuoPosture.classify(regions: [vertical, horizontal], in: window), .book)
    }

    func testARegionOutsideTheViewIsFlat() {
        // The caller passes only ACTIVE regions; one that misses the view
        // entirely (stale, or another view's) says nothing about this one.
        let below = CGRect(x: 0, y: 2000, width: 669, height: 40)
        XCTAssertEqual(DuoPosture.classify(regions: [below], in: window), .flat)
    }

    func testABandRunningPastTheViewIsJudgedByThePartOverIt() {
        // Frames can start at negative coordinates or run past the view.
        // Taller than wide as a whole, but 669 x 21 over this view: laptop.
        let tall = CGRect(x: 0, y: 930, width: 669, height: 2000)
        XCTAssertEqual(DuoPosture.classify(regions: [tall], in: window), .laptop)
        // Wider than tall as a whole, but 30 x 400 over this view: book.
        let wide = CGRect(x: -2000, y: 300, width: 2030, height: 400)
        XCTAssertEqual(DuoPosture.classify(regions: [wide], in: window), .book)
    }

    func testABandTouchingAnEdgeIsStillClassified() {
        let top = CGRect(x: 0, y: 0, width: 669, height: 40)
        XCTAssertEqual(DuoPosture.classify(regions: [top], in: window), .laptop)
        let leading = CGRect(x: 0, y: 0, width: 40, height: 951)
        XCTAssertEqual(DuoPosture.classify(regions: [leading], in: window), .book)
    }

    func testZeroSizeBoundsIsFlat() {
        XCTAssertEqual(DuoPosture.classify(regions: [horizontal], in: .zero), .flat)
        XCTAssertEqual(DuoPosture.classify(regions: [horizontal], in: CGRect(x: 0, y: 0, width: 669, height: 0)), .flat)
    }

    func testASquareOrEmptyBandIsFlat() {
        XCTAssertEqual(DuoPosture.classify(regions: [CGRect(x: 100, y: 100, width: 40, height: 40)], in: window), .flat)
        XCTAssertEqual(DuoPosture.classify(regions: [CGRect(x: 100, y: 100, width: 0, height: 0)], in: window), .flat)
    }

    // MARK: DuoFold.reading

    func testAReadingMovesTheBandIntoGlobalCoordinates() {
        // The probe's own space starts at (0, 116), below the bars: its
        // (0, 301) is the window's (0, 417).
        let local = CGRect(x: 0, y: 301, width: 669, height: 40)
        let fold = DuoFold.reading(regions: [local], localOrigin: CGPoint(x: 0, y: 116),
                                   window: window, contentTop: 116)
        XCTAssertEqual(fold.posture, .laptop)
        XCTAssertEqual(fold.band, CGRect(x: 0, y: 417, width: 669, height: 40))
        XCTAssertEqual(fold.window, window)
        XCTAssertEqual(fold.splitArea, CGRect(x: 0, y: 116, width: 669, height: 835),
                       "from below the bars to the window's bottom edge")
    }

    func testAFlatReadingHasNoBand() {
        let fold = DuoFold.reading(regions: [], localOrigin: .zero, window: window, contentTop: 116)
        XCTAssertEqual(fold.posture, .flat)
        XCTAssertNil(fold.band)
        let nowhere = DuoFold.reading(regions: [horizontal], localOrigin: .zero, window: .zero, contentTop: 0)
        XCTAssertEqual(nowhere.posture, .flat, "no window, no fold")
        XCTAssertEqual(DuoFold.flat.splitArea, .zero)
    }

    // MARK: split

    func testTheSplitNeverOverlapsTheBand() throws {
        let safeArea = CGRect(x: 0, y: 64, width: 669, height: 853)
        let split = try XCTUnwrap(DuoLaptopSplit.split(band: horizontal, in: safeArea))
        XCTAssertEqual(split.content, CGRect(x: 0, y: 64, width: 669, height: 391))
        XCTAssertEqual(split.band, horizontal)
        XCTAssertEqual(split.input, CGRect(x: 0, y: 495, width: 669, height: 422))
        XCTAssertFalse(split.content.intersects(split.band))
        XCTAssertFalse(split.input.intersects(split.band))
        XCTAssertEqual(split.content.maxY, split.band.minY)
        XCTAssertEqual(split.band.maxY, split.input.minY)
        XCTAssertEqual(split.content.minY, safeArea.minY)
        XCTAssertEqual(split.input.maxY, safeArea.maxY)
    }

    func testTheBandIsClippedAndWidenedToTheArea() throws {
        // Narrower than the area and running past its top: the band is the
        // full width, from the area's top edge to the region's bottom.
        let area = CGRect(x: 0, y: 100, width: 669, height: 800)
        let band = CGRect(x: 100, y: 90, width: 400, height: 30)
        XCTAssertNil(DuoLaptopSplit.split(band: band, in: area), "no content above a band at the top")
        let middle = CGRect(x: 100, y: 480, width: 400, height: 30)
        let split = try XCTUnwrap(DuoLaptopSplit.split(band: middle, in: area))
        XCTAssertEqual(split.band, CGRect(x: 0, y: 480, width: 669, height: 30))
    }

    func testNoSplitWithoutRoomOnBothSides() {
        let area = CGRect(x: 0, y: 0, width: 669, height: 951)
        XCTAssertNil(DuoLaptopSplit.split(band: CGRect(x: 0, y: 0, width: 669, height: 40), in: area), "band at the top edge")
        XCTAssertNil(DuoLaptopSplit.split(band: CGRect(x: 0, y: 911, width: 669, height: 40), in: area), "band at the bottom edge")
        XCTAssertNil(DuoLaptopSplit.split(band: CGRect(x: 0, y: -40, width: 669, height: 40), in: area), "band outside")
    }

    func testNoSplitForAVerticalBandOrZeroBounds() {
        XCTAssertNil(DuoLaptopSplit.split(band: vertical, in: window), "a book fold has no above and below")
        XCTAssertNil(DuoLaptopSplit.split(band: horizontal, in: .zero))
    }

    func testTheInputSideMustHoldTheKeyBarAboveTheKeyboard() throws {
        let split = try XCTUnwrap(DuoLaptopSplit.split(band: horizontal, in: window))
        XCTAssertTrue(split.fitsInput(keyboardTop: nil), "no keyboard")
        XCTAssertTrue(split.fitsInput(keyboardTop: 951), "a keyboard frame off the bottom of the screen")
        XCTAssertTrue(split.fitsInput(keyboardTop: 495 + DuoLaptopSplit.minimumInputHeight), "keyboard right under the bar")
        XCTAssertFalse(split.fitsInput(keyboardTop: 495 + DuoLaptopSplit.minimumInputHeight - 1), "keyboard over the bar")
        XCTAssertFalse(split.fitsInput(keyboardTop: 300), "keyboard reaching above the fold")
        // The Duo's own keyboard in the laptop pose (iOS 27.2 simulator): its
        // frame starts at the band's top edge and fills the lower half.
        XCTAssertFalse(split.fitsInput(keyboardTop: horizontal.minY), "the Duo's laptop keyboard")
        let cramped = try XCTUnwrap(DuoLaptopSplit.split(
            band: CGRect(x: 0, y: 900, width: 669, height: 40), in: window))
        XCTAssertFalse(cramped.fitsInput(keyboardTop: nil), "11 pt below the fold holds no key bar")
    }

    // MARK: dock

    func testTheBarDocksBelowTheBandWhenTheKeyboardLeavesItRoom() throws {
        let split = try XCTUnwrap(DuoLaptopSplit.split(band: horizontal, in: window))
        XCTAssertEqual(split.dock(keyboardTop: nil), .belowBand, "no software keyboard")
        XCTAssertEqual(split.dock(keyboardTop: 951), .belowBand, "a keyboard frame off the bottom of the screen")
        XCTAssertEqual(split.dock(keyboardTop: 495 + DuoLaptopSplit.minimumInputHeight), .belowBand,
                       "keyboard right under the bar")
    }

    func testTheBarNeverLandsOnTheBandWhereverTheKeyboardStarts() throws {
        // Every keyboard top from above the band to past the bar's place
        // under it. Below the band the bar takes input.minY ..< +bar; above
        // it, the bar ends at the band's top edge and the keyboard starts on
        // the band or under it; nil is the normal layout, where the bar rides
        // on a keyboard that is above the band.
        let split = try XCTUnwrap(DuoLaptopSplit.split(band: horizontal, in: window))
        let bar = DuoLaptopSplit.minimumInputHeight
        for keyboardTop in stride(from: CGFloat(300), through: 600, by: 0.5) {
            switch split.dock(keyboardTop: keyboardTop) {
            case .belowBand:
                XCTAssertGreaterThanOrEqual(keyboardTop, split.input.minY + bar, "keyboard at \(keyboardTop) would cover the bar below the band")
            case .aboveBand:
                XCTAssertGreaterThanOrEqual(keyboardTop, split.band.minY, "keyboard at \(keyboardTop) would cover the bar above the band")
                XCTAssertLessThan(keyboardTop, split.input.minY + bar, "keyboard at \(keyboardTop) leaves the bar room below the band")
            case nil:
                XCTAssertLessThan(keyboardTop, split.band.minY, "keyboard at \(keyboardTop): the bar on it would be on the band")
            }
        }
    }

    func testTheDuoKeyboardPutsTheBarRightAboveTheBand() throws {
        let split = try XCTUnwrap(DuoLaptopSplit.split(band: horizontal, in: window))
        // The Duo's own laptop keyboard (iOS 27.2 simulator): from the band's
        // top edge down.
        XCTAssertEqual(split.dock(keyboardTop: horizontal.minY), .aboveBand)
        // A keyboard starting below the fold, or on its lower margin: the bar
        // still goes above the band, not on it.
        XCTAssertEqual(split.dock(keyboardTop: horizontal.maxY), .aboveBand)
        XCTAssertEqual(split.dock(keyboardTop: 470), .aboveBand)
        // One reaching above the fold: the normal layout, the bar on it.
        XCTAssertNil(split.dock(keyboardTop: 400))
        // UIKit's scaled keyboard frame mid-rotation (seen on the iOS 27.2
        // simulator: y 46 of a 402 pt landscape window): the normal layout,
        // whose geometry is the system's keyboard safe area, not this value.
        XCTAssertNil(split.dock(keyboardTop: 46.455))
    }

    func testNoRoomBelowTheBandDocksAboveItEvenWithoutAKeyboard() throws {
        let cramped = try XCTUnwrap(DuoLaptopSplit.split(
            band: CGRect(x: 0, y: 900, width: 669, height: 40), in: window))
        XCTAssertEqual(cramped.dock(keyboardTop: nil), .aboveBand)
    }

    // MARK: the DEBUG seam's fabricated fold

    func testTheSeamFabricatesABandAcrossTheMiddle() throws {
        // The geometry, not the environment read (fixed for the process).
        XCTAssertEqual(TestSeed.fabricatedBandThickness, 40)
        XCTAssertNil(TestSeed.fabricatedBand(for: .flat, in: window))
        let laptop = try XCTUnwrap(TestSeed.fabricatedBand(for: .laptop, in: window))
        XCTAssertEqual(laptop, CGRect(x: 0, y: 455.5, width: 669, height: 40))
        XCTAssertEqual(DuoPosture.classify(regions: [laptop], in: window), .laptop)
        XCTAssertNotNil(DuoLaptopSplit.split(band: laptop, in: window))
        let book = try XCTUnwrap(TestSeed.fabricatedBand(for: .book, in: window))
        XCTAssertEqual(book, CGRect(x: 314.5, y: 0, width: 40, height: 951))
        XCTAssertEqual(DuoPosture.classify(regions: [book], in: window), .book)
    }

    // MARK: DuoFold.laptopSplit (shared by the terminal and the Monitor)

    func testOnlyTheLaptopPoseWithTheSettingOnSplits() throws {
        let laptop = DuoFold.reading(regions: [horizontal], localOrigin: .zero, window: window, contentTop: 116)
        let split = try XCTUnwrap(laptop.laptopSplit(enabled: true))
        XCTAssertEqual(split, DuoLaptopSplit.split(band: horizontal, in: laptop.splitArea))
        XCTAssertNil(laptop.laptopSplit(enabled: false), "the setting off: the normal layout")
        let book = DuoFold.reading(regions: [vertical], localOrigin: .zero, window: window, contentTop: 116)
        XCTAssertNil(book.laptopSplit(enabled: true))
        XCTAssertNil(DuoFold.reading(regions: [], localOrigin: .zero, window: window, contentTop: 116)
            .laptopSplit(enabled: true), "flat")
        XCTAssertNil(DuoFold.flat.laptopSplit(enabled: true), "closed, or any other phone")
    }
}

/// The Monitor's laptop layout: remote screen above the fold, nothing on the
/// band, the deck below it, from part 1's split.
final class VNCMonitorLaptopLayoutTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 669, height: 951)
    /// The iPhone Duo simulator's band in the laptop pose (iOS 27.2).
    private let duoBand = CGRect(x: 0, y: 455.5, width: 669, height: 40)

    private func fold(band: CGRect?, contentTop: CGFloat = 102) -> DuoFold {
        DuoFold.reading(regions: band.map { [$0] } ?? [], localOrigin: .zero, window: window, contentTop: contentTop)
    }

    private func assertNothingOverlaps(_ layout: VNCMonitorLaptopLayout, _ message: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        let split = layout.split
        XCTAssertFalse(layout.screen.intersects(split.band), "screen on the band: \(message)", file: file, line: line)
        XCTAssertFalse(layout.surface.intersects(split.band), "deck on the band: \(message)", file: file, line: line)
        XCTAssertFalse(layout.screen.intersects(layout.surface), "screen on the deck: \(message)", file: file, line: line)
        XCTAssertTrue(split.input.contains(layout.surface), "deck outside the lower half: \(message)", file: file, line: line)
        XCTAssertEqual(layout.screen.maxY, split.band.minY, "the screen ends at the fold: \(message)", file: file, line: line)
        XCTAssertGreaterThan(layout.surface.height, 0, message, file: file, line: line)
        XCTAssertGreaterThan(layout.screen.height, 0, message, file: file, line: line)
    }

    func testTheDuoLaptopPoseSplitsTheMonitorAtTheFold() throws {
        let layout = try XCTUnwrap(VNCMonitorLaptopLayout(fold: fold(band: duoBand), enabled: true))
        XCTAssertEqual(layout.screen, CGRect(x: 0, y: 102, width: 669, height: 353.5))
        XCTAssertEqual(layout.split.band, duoBand)
        XCTAssertEqual(layout.split.input, CGRect(x: 0, y: 495.5, width: 669, height: 455.5))
        XCTAssertEqual(layout.deckHeight, window.maxY - duoBand.minY, "the inset runs from the fold to the bottom")
        XCTAssertEqual(layout.surface, CGRect(x: 12, y: 507.5, width: 645, height: 419.5))
        assertNothingOverlaps(layout, "Duo")
    }

    func testNothingOverlapsWhereverTheFoldIs() {
        var laidOut = 0
        for y in stride(from: CGFloat(-40), through: 991, by: 7.5) {
            for thickness in [CGFloat(1), 20, 40, 80] {
                let band = CGRect(x: 0, y: y, width: 669, height: thickness)
                guard let layout = VNCMonitorLaptopLayout(fold: fold(band: band), enabled: true) else { continue }
                laidOut += 1
                assertNothingOverlaps(layout, "band at \(y), \(thickness) pt")
                XCTAssertGreaterThanOrEqual(layout.split.input.height, VNCMonitorLaptopLayout.minimumInputHeight)
                XCTAssertGreaterThanOrEqual(layout.screen.height, VNCMonitorLaptopLayout.minimumScreenHeight)
            }
        }
        XCTAssertGreaterThan(laidOut, 100, "the sweep exercised the layout")
    }

    func testEveryOtherCaseKeepsTodaysMonitor() {
        XCTAssertNil(VNCMonitorLaptopLayout(fold: fold(band: duoBand), enabled: false), "setting off")
        XCTAssertNil(VNCMonitorLaptopLayout(fold: fold(band: nil), enabled: true), "flat")
        XCTAssertNil(VNCMonitorLaptopLayout(fold: fold(band: CGRect(x: 314.5, y: 0, width: 40, height: 951)), enabled: true),
                     "book")
        XCTAssertNil(VNCMonitorLaptopLayout(fold: .flat, enabled: true), "closed, or any other phone")
        XCTAssertNil(VNCMonitorLaptopLayout(fold: fold(band: CGRect(x: 0, y: 820, width: 669, height: 40)), enabled: true),
                     "too little room for a trackpad below the fold")
        XCTAssertNil(VNCMonitorLaptopLayout(fold: fold(band: CGRect(x: 0, y: 150, width: 669, height: 40)), enabled: true),
                     "too little room for the remote screen above it")
    }
}
