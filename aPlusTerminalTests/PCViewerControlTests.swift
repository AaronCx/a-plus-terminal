#if MESHYY
import UIKit
import XCTest
@testable import aPlusTerminal

@MainActor
final class PCViewerControlTests: XCTestCase {
    func testKeyboardTargetExposesOnlyACountAndOffersNoEditingActions() {
        let model = PCViewerModel()
        let field = PCInvitationControl()
        field.model = model
        XCTAssertTrue(field.isSecureTextEntry)
        XCTAssertEqual(field.keyboardType, .asciiCapable)
        XCTAssertEqual(field.autocorrectionType, .no)
        XCTAssertEqual(field.inlinePredictionType, .no)
        XCTAssertEqual(field.writingToolsBehavior, .none)
        XCTAssertNil(field.restorationIdentifier)
        XCTAssertFalse(field.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        XCTAssertFalse(field.canPerformAction(#selector(UIResponderStandardEditActions.cut(_:)), withSender: nil))
        XCTAssertFalse(field.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        XCTAssertFalse(field.hasText)
        field.insertText("synthetic")
        field.showCount(model.count)
        XCTAssertTrue(field.hasText)
        XCTAssertEqual(field.accessibilityLabel, "Private invitation")
        XCTAssertEqual(field.accessibilityValue, "9 characters entered")
        for label in field.subviews.compactMap({ $0 as? UILabel }) {
            XCTAssertFalse(label.text?.contains("synthetic") == true)
        }
        field.deleteBackward()
        XCTAssertEqual(model.count, 8)
        field.insertText("\n")
        XCTAssertEqual(model.phase, .entry)
        model.stop()
        XCTAssertFalse(field.hasText)
        XCTAssertFalse(field.canBecomeFirstResponder)
    }

    func testLocalZoomSurvivesNextFrameAndTeardownReleasesIt() throws {
        let canvas = PCDisplayScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 400), format: format)
        let frame = try XCTUnwrap(renderer.image { _ in }.cgImage)
        canvas.show(frame)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.minimumZoomScale, 1.0 / 3.0, accuracy: 0.001)
        canvas.accessibilityIncrement()
        XCTAssertEqual(canvas.zoomScale, 2.0 / 3.0, accuracy: 0.001)
        canvas.show(frame)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.zoomScale, 2.0 / 3.0, accuracy: 0.001)
        canvas.accessibilityDecrement()
        XCTAssertEqual(canvas.zoomScale, canvas.minimumZoomScale, accuracy: 0.001)
        let view = try XCTUnwrap(canvas.viewForZooming(in: canvas) as? UIImageView)
        XCTAssertNotNil(view.image)
        canvas.clear()
        XCTAssertNil(view.image)
    }
}
#endif
