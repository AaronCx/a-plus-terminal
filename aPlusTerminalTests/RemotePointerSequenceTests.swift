import CoreGraphics
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// The app sends a full button mask on every move and both edges of a
/// click. Use the public backend contract to verify coordinates, ordering
/// and held state. The package checks the corresponding bytes.
@MainActor
final class RemotePointerSequenceTests: XCTestCase {
    private typealias Step = (VNCPointerAction, UInt16, UInt16)

    /// A deterministic generator, so a failure names a gesture anyone can
    /// run again.
    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let framebufferWidth: UInt16 = 64
    private static let framebufferHeight: UInt16 = 48

    private func assertEvents(_ steps: [Step], _ description: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let backend = RecordingBackend()
        var held: RemotePointerButtons = []
        var dragging = false
        var expected: [RecordingBackend.Event] = []
        for (action, column, row) in steps {
            let x = Int(column)
            let y = Int(row)
            action.send(to: backend, x: x, y: y, held: &held)
            if action == .leftDown { dragging = true }
            if action == .leftUp { dragging = false }
            let buttons: RemotePointerButtons = dragging ? .left : []
            switch action {
            case .scroll(.up): expected.append(.scroll(x: x, y: y, dx: 0, dy: -1))
            case .scroll(.down): expected.append(.scroll(x: x, y: y, dx: 0, dy: 1))
            case .scroll(.left): expected.append(.scroll(x: x, y: y, dx: -1, dy: 0))
            case .scroll(.right): expected.append(.scroll(x: x, y: y, dx: 1, dy: 0))
            case .rightClick:
                expected.append(.pointer(x: x, y: y, buttons: dragging ? [.left, .right] : .right))
                expected.append(.pointer(x: x, y: y, buttons: buttons))
            case .move, .leftDown, .leftUp:
                expected.append(.pointer(x: x, y: y, buttons: buttons))
            }
            XCTAssertEqual(held, buttons, description, file: file, line: line)
        }
        XCTAssertEqual(backend.events, expected, description, file: file, line: line)
    }

    func testPositionsAndAllButtonsDuringAGesture() {
        assertEvents([(.move, 10, 20), (.leftDown, 63, 47), (.leftUp, 63, 47), (.scroll(.down), 10, 20)],
                     "independent coordinates at the last pixel and the wheel")
        assertEvents([(.move, 10, 20), (.leftDown, 10, 20), (.leftUp, 10, 20)], "a tap")
        assertEvents([(.move, 10, 20), (.leftDown, 10, 20), (.move, 30, 40), (.move, 31, 41), (.leftUp, 31, 41)],
                     "a drag")
        assertEvents([(.move, 5, 5), (.rightClick, 5, 5)], "a right click")
        assertEvents([(.leftDown, 5, 5), (.rightClick, 6, 6), (.move, 7, 7), (.leftUp, 7, 7)],
                     "a right click during a drag")
        assertEvents([(.scroll(.up), 1, 2), (.scroll(.down), 1, 2), (.scroll(.left), 1, 2), (.scroll(.right), 1, 2)],
                     "one wheel step each way")
        assertEvents([(.leftDown, 9, 9), (.scroll(.down), 9, 9), (.move, 10, 10), (.leftUp, 10, 10)],
                     "a scroll during a drag")
        assertEvents([(.leftUp, 1, 1), (.leftDown, 1, 1), (.leftDown, 2, 2), (.leftUp, 2, 2), (.leftUp, 3, 3)],
                     "presses and releases that repeat")

        // And 200 gestures nobody wrote by hand: 24 actions each.
        let actions = Self.everyAction
        var generator = SplitMix64(state: 0x5EED)
        for index in 0..<200 {
            let gesture: [Step] = (0..<24).map { _ in
                (actions.randomElement(using: &generator)!,
                 UInt16.random(in: 0..<Self.framebufferWidth, using: &generator),
                 UInt16.random(in: 0..<Self.framebufferHeight, using: &generator))
            }
            assertEvents(gesture, "generated gesture \(index): \(gesture)")
        }
    }

    private static let everyAction: [VNCPointerAction] = [
        .move, .leftDown, .leftUp, .rightClick, .scroll(.up), .scroll(.down), .scroll(.left), .scroll(.right),
    ]

    /// Every sequence of one, two or three of the eight actions: 584 short
    /// gestures. Three actions can set either held state, apply any
    /// action and observe the effect on the next one.
    func testEveryShortPointerSequencePreservesCoordinatesAndHeldState() {
        var sequences: [[VNCPointerAction]] = []
        var longest: [[VNCPointerAction]] = [[]]
        for _ in 1...3 {
            longest = longest.flatMap { sequence in Self.everyAction.map { sequence + [$0] } }
            sequences += longest
        }
        XCTAssertEqual(sequences.count, 8 + 64 + 512)
        for sequence in sequences {
            // A different point for each action, so a wrong position shows.
            let gesture: [Step] = sequence.enumerated().map { index, action in
                (action, UInt16(3 + index), UInt16(5 + 2 * index))
            }
            assertEvents(gesture, "\(sequence)")
        }
    }
}
