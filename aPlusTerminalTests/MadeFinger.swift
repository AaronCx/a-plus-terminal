import UIKit
import XCTest

/// A finger on a window of the tests: a `UITouch` that goes the way a real
/// one goes, through `UIApplication.sendEvent`. It is for what only a touch
/// can show, such as when a key hears that the finger has lifted.
///
/// UIKit has no public way to make a touch, so this calls the methods that
/// UIKit itself fills one in with. They are looked up by name when the test
/// runs, and one that is missing fails the test and says which it is.
@MainActor
final class MadeFinger {
    private let touch = UITouch()
    private let window: UIWindow

    /// Lands on `point` of `window`.
    init(on point: CGPoint, in window: UIWindow) throws {
        self.window = window
        try Self.call(touch, "setWindow:", window)
        try setPlace(point, first: true)
        try Self.call(touch, "setView:", window.hitTest(point, with: nil))
        try setPhase(.began)
        try Self.call(touch, "_setResponder:", try responder(at: point))
        try send()
    }

    func move(to point: CGPoint) throws {
        try setPlace(point, first: false)
        try setPhase(.moved)
        try send()
    }

    func lift() throws {
        try setPhase(.ended)
        try send()
    }

    /// The system takes the touch away, as for a swipe to the Home Screen.
    func cancel() throws {
        try setPhase(.cancelled)
        try send()
    }

    // MARK: - The parts of a touch

    private func setPlace(_ point: CGPoint, first: Bool) throws {
        typealias Method = @convention(c) (NSObject, Selector, CGPoint, Bool) -> Void
        let (method, selector) = try Self.method("_setLocationInWindow:resetPrevious:", of: touch)
        unsafeBitCast(method, to: Method.self)(touch, selector, point, first)
    }

    private func setPhase(_ phase: UITouch.Phase) throws {
        typealias Phase = @convention(c) (NSObject, Selector, Int) -> Void
        let (method, selector) = try Self.method("setPhase:", of: touch)
        unsafeBitCast(method, to: Phase.self)(touch, selector, phase.rawValue)
        typealias Time = @convention(c) (NSObject, Selector, TimeInterval) -> Void
        let (setTime, time) = try Self.method("setTimestamp:", of: touch)
        unsafeBitCast(setTime, to: Time.self)(touch, time, ProcessInfo.processInfo.systemUptime)
    }

    /// Inside a SwiftUI view the touch belongs to a responder that is no
    /// view, which `hitTest` does not tell.
    private func responder(at point: CGPoint) throws -> AnyObject? {
        let view = try XCTUnwrap(window.rootViewController?.view)
        let contexts = try XCTUnwrap(NSClassFromString("_UIHitTestContext") as? NSObject.Type)
        typealias Make = @convention(c) (AnyObject, Selector, CGPoint, CGFloat, UIEvent?) -> Unmanaged<NSObject>
        let (make, selector) = try Self.method("contextWithPoint:radius:event:", of: contexts)
        let context = unsafeBitCast(make, to: Make.self)(contexts, selector, view.convert(point, from: nil), 5, try event())
        return view.perform(try Self.selector("_hitTestWithContext:", of: view), with: context.takeUnretainedValue())?
            .takeUnretainedValue()
    }

    private func event() throws -> UIEvent {
        let app = UIApplication.shared
        return try XCTUnwrap(app.perform(try Self.selector("_touchesEvent", of: app))?.takeUnretainedValue() as? UIEvent)
    }

    private func send() throws {
        let event = try event()
        event.perform(try Self.selector("_clearTouches", of: event))
        typealias Add = @convention(c) (NSObject, Selector, UITouch, Bool) -> Void
        let (add, selector) = try Self.method("_addTouch:forDelayedDelivery:", of: event)
        unsafeBitCast(add, to: Add.self)(event, selector, touch, false)
        UIApplication.shared.sendEvent(event)
    }

    private static func call(_ object: NSObject, _ name: String, _ argument: AnyObject?) throws {
        object.perform(try selector(name, of: object), with: argument)
    }

    private static func method(_ name: String, of object: AnyObject) throws -> (IMP, Selector) {
        let selector = try selector(name, of: object)
        return (try XCTUnwrap(object.method(for: selector)), selector)
    }

    private static func selector(_ name: String, of object: AnyObject) throws -> Selector {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else {
            throw NoSuchMethod(description: "\(type(of: object)) has no \(name) in this version of UIKit")
        }
        return selector
    }

    private struct NoSuchMethod: Error, CustomStringConvertible { let description: String }
}
