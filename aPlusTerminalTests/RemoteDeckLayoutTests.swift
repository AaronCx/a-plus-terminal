import CoreGraphics
import XCTest
@testable import aPlusTerminal

/// Where the laptop pose's keyboard and trackpad go in the pane below the
/// fold (`RemoteDeckLayout`). Pure geometry: the numbers are injected, no
/// device and no fold API. Group Y.
final class RemoteDeckLayoutTests: XCTestCase {
    /// The iPhone Duo simulator's pane below the band (iOS 27.2), and the
    /// bottom inset of its window, inferred.
    private let duoPane = CGSize(width: 669, height: 455.5)
    private let duoInsets = RemoteDeckInsets(bottom: 34)
    private let macRows = RemoteDeckKeys.rows(pc: false, topRow: .shortcuts)

    private func layout(_ width: CGFloat, _ height: CGFloat,
                        _ insets: RemoteDeckInsets? = nil) -> RemoteDeckLayout? {
        RemoteDeckLayout(pane: CGSize(width: width, height: height), insets: insets ?? duoInsets)
    }

    private func place(_ name: String, in layout: RemoteDeckLayout) -> RemoteDeckLayout.Place {
        let keys = Array(macRows.joined())
        let index = keys.firstIndex { $0.id == "monitor.deck.key.\(name)" }!
        return layout.places(for: macRows)[index]
    }

    private func assertRect(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                            _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, x, accuracy: 0.01, "x of \(message)", file: file, line: line)
        XCTAssertEqual(rect.minY, y, accuracy: 0.01, "y of \(message)", file: file, line: line)
        XCTAssertEqual(rect.width, width, accuracy: 0.01, "width of \(message)", file: file, line: line)
        XCTAssertEqual(rect.height, height, accuracy: 0.01, "height of \(message)", file: file, line: line)
    }

    /// Y1. The Duo by name: the trackpad under the keys, with the numbers of
    /// the design's section 3.2.
    func testTheIPhoneDuosOwnPaneHasTheTrackpadUnderTheKeys() throws {
        let duo = try XCTUnwrap(RemoteDeckLayout(pane: duoPane, insets: duoInsets))
        XCTAssertEqual(duo.arrangement, .trackpadUnder)
        XCTAssertEqual(duo.unit, 657 / 14.5, accuracy: 0.0001)
        XCTAssertEqual(duo.keys, CGRect(x: 6, y: 8, width: 657, height: 272))
        XCTAssertEqual(duo.trackpad, CGRect(x: 6, y: 288, width: 657, height: 133.5))
        XCTAssertEqual(duo.rowHeights, [40, 44, 44, 44, 44, 56], "natural rows")
        XCTAssertEqual(duo.touchArea, CGRect(x: 0, y: 0, width: 669, height: 284))

        let letter = place("a", in: duo)
        XCTAssertEqual(letter.cell.width, 45.31, accuracy: 0.01)
        XCTAssertEqual(letter.cell.height, 44)
        XCTAssertEqual(letter.cap.width, 39.31, accuracy: 0.01)
        XCTAssertEqual(letter.cap.height, 38)
        for name in ["up", "down"] {
            let arrow = place(name, in: duo)
            XCTAssertEqual(arrow.cell.height, 28, name)
            XCTAssertEqual(arrow.cap.height, 23.5, name)
            XCTAssertEqual(arrow.cap.width, 39.31, accuracy: 0.01, name)
        }
        assertRect(place("space", in: duo).cell, 6 + 4.25 * duo.unit, 224, 5 * duo.unit, 56, "the space bar")
        XCTAssertEqual(place("space", in: duo).cell.width, 226.55, accuracy: 0.01)
    }

    /// Y2. THE THRESHOLD, recorded. The trackpad goes under the keys from a
    /// pane height of 8 + 224 + 8 + 120 = 360 points plus the bottom inset
    /// (or plus 8 where there is none); below that it goes beside them. With
    /// the Duo's inset of 34 that is 394.
    func testTheTrackpadGoesUnderTheKeysFrom360PointsAndTheBottomInset() {
        XCTAssertEqual(RemoteDeckLayout.minimumPaneHeightForTrackpadUnder(bottomInset: 34), 394)
        XCTAssertEqual(RemoteDeckLayout.minimumPaneHeightForTrackpadUnder(bottomInset: 0), 368, "the margin of 8")
        XCTAssertEqual(RemoteDeckLayout.minimumPaneHeightForTrackpadUnder(bottomInset: 8), 368)
        for inset in [CGFloat(9), 21, 60] {
            XCTAssertEqual(RemoteDeckLayout.minimumPaneHeightForTrackpadUnder(bottomInset: inset), 360 + inset)
        }
        XCTAssertEqual(layout(669, 394)?.arrangement, .trackpadUnder, "669 by 394")
        XCTAssertEqual(layout(669, 393.9)?.arrangement, .trackpadBeside, "669 by 393.9")
        XCTAssertEqual(layout(669, 394)?.keys.height ?? 0, 224, accuracy: 0.0001, "at the threshold the rows are at their smallest")
        XCTAssertEqual(layout(669, 394)?.rowHeights[1] ?? 0, 44 * 224 / 272, accuracy: 0.0001, "a letter row of 36.2")
        // Every bottom inset up to 95.5 leaves the Duo's pane under.
        for inset in [CGFloat(0), 8, 21, 34, 60, 95.5] {
            XCTAssertEqual(layout(669, 455.5, RemoteDeckInsets(bottom: inset))?.arrangement, .trackpadUnder, "inset \(inset)")
        }
        XCTAssertEqual(layout(669, 455.5, RemoteDeckInsets(bottom: 96))?.arrangement, .trackpadBeside, "inset 96")
        // Over a sweep: under exactly from the threshold on, whatever the
        // width and the insets, where the pane holds a keyboard at all.
        var checked = 0
        for width in stride(from: CGFloat(389), through: 1000, by: 37) {
            for height in stride(from: CGFloat(260), through: 700, by: 3.5) {
                for insets in [duoInsets, RemoteDeckInsets(), RemoteDeckInsets(bottom: 21, left: 62, right: 62)] {
                    guard let layout = layout(width, height, insets) else { continue }
                    let threshold = RemoteDeckLayout.minimumPaneHeightForTrackpadUnder(bottomInset: insets.bottom)
                    XCTAssertEqual(layout.arrangement == .trackpadUnder, height >= threshold,
                                   "\(width) by \(height), \(insets)")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    /// Y3. "Beside", in numbers: a pane of 669 by 311, and the shortest pane
    /// that still has a keyboard, 669 by 266.
    func testBesideTheKeysInNumbers() throws {
        let low = try XCTUnwrap(layout(669, 311))
        XCTAssertEqual(low.arrangement, .trackpadBeside)
        XCTAssertEqual(low.unit, 509 / 14.5, accuracy: 0.0001, "35.1 points")
        assertRect(low.keys, 6, 8, 509, 269, "the keys")
        assertRect(low.trackpad, 523, 8, 140, 269, "the trackpad")
        XCTAssertEqual(low.rowHeights[1], 44 * 269 / 272, accuracy: 0.0001)
        assertRect(low.touchArea, 0, 0, 519, 281, "the touch area")

        let shortest = try XCTUnwrap(layout(669, 266))
        XCTAssertEqual(shortest.arrangement, .trackpadBeside)
        XCTAssertEqual(shortest.keys.height, 224)
        XCTAssertEqual(shortest.rowHeights[1], 44 * 224 / 272, accuracy: 0.0001)
        XCTAssertNil(layout(669, 265.9), "a point less: no keyboard")
    }

    /// Y4. The fold seam's middle band on CI's iPhones: every one from 389
    /// points wide has the keyboard with the trackpad under it. 375 points
    /// wide, and any phone turned on its side, has no pose.
    func testTheSeamsPanesAndThePanesWithNoPose() {
        let seam: [(width: CGFloat, height: CGFloat, unit: ClosedRange<CGFloat>)] = [
            (390, 402, 26.0...26.2), (393, 406, 26.2...26.4), (402, 417, 26.8...27.0),
            (420, 436, 28.0...28.2), (440, 458, 29.4...29.6),
        ]
        for pane in seam {
            let layout = self.layout(pane.width, pane.height)
            XCTAssertEqual(layout?.arrangement, .trackpadUnder, "\(pane.width) wide, upright")
            XCTAssertTrue(pane.unit.contains(layout?.unit ?? 0), "unit \(layout?.unit ?? 0) at \(pane.width)")
        }
        XCTAssertEqual(layout(440, 458)?.rowHeights, [40, 44, 44, 44, 44, 56], "the largest phone has natural rows")
        XCTAssertEqual(layout(389, 455.5)?.arrangement, .trackpadUnder, "389 wide, the narrowest")
        XCTAssertNil(layout(388.9, 455.5), "388.9 wide")
        XCTAssertNil(layout(375, 386), "a 375 point iPhone")
        let turned = RemoteDeckInsets(bottom: 21, left: 62, right: 62)
        XCTAssertNil(layout(874, 181, turned), "a 402 by 874 iPhone turned")
        XCTAssertNil(layout(956, 200, turned), "a 440 by 956 iPhone turned")
    }

    /// Y5. What holds for every pane (the design's section 3.4), over a
    /// sweep: inside the safe area and eight points off the band; eight
    /// points between keys and trackpad; nothing under its smallest; the
    /// cells tile the block; every cap in its cell, and the middle of every
    /// cap is its key; the touch area starts at the band and ends before the
    /// trackpad.
    func testWhatHoldsForEveryPane() {
        var under = 0, beside = 0, none = 0
        let insetsToTry = [duoInsets, RemoteDeckInsets(), RemoteDeckInsets(bottom: 21, left: 62, right: 62),
                           RemoteDeckInsets(bottom: 60, left: 10, right: 0)]
        for width in stride(from: CGFloat(300), through: 1000, by: 26) {
            for height in stride(from: CGFloat(150), through: 700, by: 22) {
                for insets in insetsToTry {
                    guard let l = layout(width, height, insets) else { none += 1; continue }
                    if l.arrangement == .trackpadUnder { under += 1 } else { beside += 1 }
                    let what = "\(width) by \(height), \(insets)"
                    let safe = CGRect(x: insets.left, y: 8, width: width - insets.left - insets.right,
                                      height: height - 8 - insets.bottom).insetBy(dx: -0.001, dy: -0.001)
                    XCTAssertTrue(safe.contains(l.keys) && safe.contains(l.trackpad), "inside the safe pane: \(what)")
                    XCTAssertFalse(l.keys.insetBy(dx: -7.99, dy: -7.99).intersects(l.trackpad), "eight points apart: \(what)")
                    XCTAssertGreaterThanOrEqual(l.unit, 26, what)
                    XCTAssertGreaterThanOrEqual(l.rowHeights[1], 36 - 0.001, what)
                    if l.arrangement == .trackpadUnder {
                        XCTAssertGreaterThanOrEqual(l.trackpad.height, 120 - 0.001, what)
                    } else {
                        XCTAssertEqual(l.trackpad.width, 140, what)
                    }
                    XCTAssertEqual(l.touchArea.minY, 0, "touches start at the band: \(what)")
                    XCTAssertFalse(l.touchArea.intersects(l.trackpad), "and end before the trackpad: \(what)")
                    let places = l.places(for: macRows)
                    let area = places.reduce(CGFloat(0)) { $0 + $1.cell.width * $1.cell.height }
                    XCTAssertEqual(area, l.keys.width * l.keys.height, accuracy: 0.01, "the cells tile the block: \(what)")
                    for (index, place) in places.enumerated() {
                        XCTAssertTrue(place.cell.insetBy(dx: -0.001, dy: -0.001).contains(place.cap), "a cap in its cell: \(what)")
                        XCTAssertEqual(l.key(at: CGPoint(x: place.cap.midX, y: place.cap.midY), in: places), index,
                                       "a cap's middle is its key: \(what)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(under, 300)
        XCTAssertGreaterThan(beside, 100)
        XCTAssertGreaterThan(none, 100)
    }

    /// Y6. The arrows of the inverted T, the corners, and the gap: the
    /// margins belong to keys, the near half of the gap to the space bar,
    /// the far half to nobody.
    func testTheArrowsTheCornersAndTheGap() throws {
        let duo = try XCTUnwrap(RemoteDeckLayout(pane: duoPane, insets: duoInsets))
        let places = duo.places(for: macRows)
        let keys = Array(macRows.joined())
        func hit(_ x: CGFloat, _ y: CGFloat) -> String? {
            duo.key(at: CGPoint(x: x, y: y), in: places).map { String(keys[$0].id.split(separator: ".").last!) }
        }
        let left = place("left", in: duo), up = place("up", in: duo), down = place("down", in: duo)
        let right = place("right", in: duo)
        XCTAssertEqual(up.cell.minX, down.cell.minX, "Up and Down share a column")
        XCTAssertEqual(up.cell.maxY, down.cell.minY)
        XCTAssertEqual(left.cell.height, 56, "Left takes touches in all of its column")
        XCTAssertEqual(left.cap.minY, left.cell.midY + 1.5, "and is drawn in the lower half")
        XCTAssertEqual(right.cap.maxY, down.cap.maxY, "Left, Down and Right end together")
        XCTAssertEqual(right.cell.maxX, duo.keys.maxX, accuracy: 0.001, "Right ends the row")

        XCTAssertEqual(hit(0, 0), "esc", "the corner under the band is esc")
        XCTAssertEqual(hit(668, 1), "rowSwitch", "the other corner")
        XCTAssertEqual(hit(1, 150), "capsLock", "the margin left of Caps Lock")
        XCTAssertEqual(hit(668, 270), "right", "the margin right of Right")
        XCTAssertEqual(hit(400, 283.9), "space", "the near half of the gap is the space bar")
        XCTAssertNil(hit(400, 284), "the far half is nobody's")
        XCTAssertNil(hit(400, 300), "the trackpad is no key")
        XCTAssertEqual(hit(left.cell.midX, left.cell.minY + 2), "left", "above the Left cap is Left")
        XCTAssertEqual(hit(up.cell.midX, up.cell.maxY - 0.1), "up", "just above the line between Up and Down")
        XCTAssertEqual(hit(up.cell.midX, up.cell.maxY + 0.1), "down", "just below it")
    }
}
