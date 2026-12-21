#if MESHYY
import CoreGraphics
import Foundation
import XCTest
@testable import aPlusTerminal

@MainActor
final class PCViewerModelTests: XCTestCase {
    private final class Stub: PCViewing {
        var cancellations = 0
        var onCancel: (() -> Void)?
        func cancel() {
            cancellations += 1
            onCancel?()
        }
    }

    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                             bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testNoAutomaticRequestAndInvalidEntryClearsEvenWithDefaultFactory() {
        let model = PCViewerModel()
        model.requestAccess()
        XCTAssertEqual(model.phase, .entry)
        XCTAssertFalse(model.reducedColour)
        model.insert("incomplete")
        XCTAssertEqual(model.phase, .entry)
        XCTAssertTrue(Mirror(reflecting: model).children.isEmpty)
        var dumpText = ""
        dump(model, to: &dumpText)
        XCTAssertFalse(dumpText.contains("incomplete"))
        model.requestAccess()
        XCTAssertEqual(model.phase, .invalid)
        XCTAssertEqual(model.count, 0)
        XCTAssertNil(model.image)
        model.insert("a")
        XCTAssertEqual(model.phase, .entry)
        model.stop()
        XCTAssertEqual(model.count, 0)
        model.insert("b")
        XCTAssertEqual(model.count, 0)
    }

    func testOversizeOrNonASCIIEditCannotSubmitATruncatedLine() {
        var calls = 0
        let model = PCViewerModel { _, _, _ in
            calls += 1
            return nil
        }
        for addition in ["x", "\r\n", "\u{200b}", "\u{0}", "é"] {
            model.insert(String(repeating: "a", count: 124))
            XCTAssertEqual(model.count, 124)
            model.insert(addition)
            XCTAssertEqual(model.count, 0)
            XCTAssertEqual(model.phase, .invalid)
            model.requestAccess()
        }
        model.insert("abcd")
        model.backspace()
        XCTAssertEqual(model.count, 3)
        model.insert("\n")
        model.requestAccess()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.count, 0)
    }

    func testExplicitChoiceAndFrameLifetimeWithoutMonitorSettings() throws {
        let stub = Stub()
        var calls = 0
        var callback: PCViewerModel.Receive?
        let model = PCViewerModel { line, reduced, receive in
            calls += 1
            XCTAssertTrue(line.elementsEqual("synthetic".utf8))
            XCTAssertTrue(reduced)
            callback = receive
            return stub
        }
        model.insert("synthetic")
        model.reducedColour = true
        XCTAssertEqual(calls, 0)
        model.requestAccess()
        XCTAssertEqual(model.phase, .connecting)
        XCTAssertEqual(model.count, 0)
        model.insert("again")
        model.requestAccess()
        XCTAssertEqual(model.count, 0)
        XCTAssertEqual(calls, 1)

        let event = try XCTUnwrap(callback)
        event(.waitingForApproval)
        XCTAssertEqual(model.phase, .approval)
        event(.receiving)
        XCTAssertEqual(model.phase, .receiving)
        XCTAssertNil(model.image)
        let frame = try picture()
        event(.frame(frame))
        XCTAssertEqual(model.phase, .viewing)
        XCTAssertTrue(model.image === frame)

        stub.onCancel = { event(.frame(frame)) }
        model.stop()
        model.stop()
        event(.ended(.unavailable))
        event(.frame(frame))
        XCTAssertEqual(model.phase, .interrupted)
        XCTAssertNil(model.image)
        XCTAssertEqual(stub.cancellations, 1)
        XCTAssertEqual(calls, 1)
    }

    func testCancelDuringSetupAndApprovalDropsLateFrames() throws {
        for awaiting in [false, true] {
            let stub = Stub()
            var send: PCViewerModel.Receive?
            let model = PCViewerModel { _, _, receive in
                send = receive
                return stub
            }
            model.insert("synthetic")
            model.requestAccess()
            let event = try XCTUnwrap(send)
            if awaiting { event(.waitingForApproval) }
            model.stop()
            event(.receiving)
            event(.frame(try picture()))
            XCTAssertEqual(model.phase, .interrupted)
            XCTAssertEqual(stub.cancellations, 1)
            XCTAssertNil(model.image)
            XCTAssertEqual(model.count, 0)
        }
    }

    func testErrorsAreTerminalAndNeverRetry() throws {
        let cases: [(PCInvitationViewer.Failure, PCViewerModel.Phase)] = [
            (.wrongCertificate, .wrongCertificate), (.timedOut, .timedOut),
            (.unavailable, .unavailable), (.incompatible, .incompatible)
        ]
        for (reason, phase) in cases {
            var calls = 0
            let stub = Stub()
            var callback: PCViewerModel.Receive?
            let model = PCViewerModel { _, reduced, receive in
                XCTAssertFalse(reduced)
                calls += 1
                callback = receive
                return stub
            }
            model.insert("synthetic")
            model.requestAccess()
            let event = try XCTUnwrap(callback)
            event(.ended(reason))
            model.requestAccess()
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(stub.cancellations, 1)
            XCTAssertEqual(model.phase, phase)
            XCTAssertEqual(model.count, 0)
            XCTAssertNil(model.image)
        }
    }
}
#endif
