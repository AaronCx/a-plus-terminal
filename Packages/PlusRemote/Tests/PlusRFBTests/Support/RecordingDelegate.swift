import CoreGraphics
import Foundation
import RemoteCore
@testable import PlusRFB

/// An owner that records every event of a connection, in order, and answers
/// a credential request as the test says.
@MainActor
final class RecordingDelegate: RemoteDesktopBackendDelegate {
    enum Event: Equatable, Sendable {
        case state(RemoteConnectionState)
        case request(RemoteCredentialRequest.Form)
        case size(width: Int, height: Int)
        /// The shape as words of the surface's layout; nil is the empty
        /// shape.
        case cursor(width: Int, height: Int, hotspotX: Int, hotspotY: Int, words: [UInt32])
        case noCursor
        case pointer(x: Double, y: Double)
        case clipboard(String)
    }

    enum Answer {
        case give(RemoteCredential?)
        /// Keeps the completion until `complete` is called.
        case later
    }

    private(set) var events: [Event] = []
    /// Events that came after the final state. The contract allows none.
    private(set) var eventsAfterTheEnd = 0
    private var isOver = false
    private let answer: Answer
    private(set) var openRequest: (@MainActor (RemoteCredential?) -> Void)?
    /// Runs after each event has been recorded.
    var react: ((Event, any RemoteDesktopBackend) -> Void)?
    /// What `capabilities` was when each state arrived.
    private(set) var capabilitiesAtState: [RemoteBackendCapabilities] = []

    init(answer: Answer = .give(nil)) {
        self.answer = answer
    }

    var states: [RemoteConnectionState] {
        events.compactMap { event in
            if case .state(let state) = event { return state }
            return nil
        }
    }

    /// The final state's error: nil inside is a close with no error, nil
    /// outside is no final state yet.
    var end: RemoteBackendError?? {
        for state in states {
            if case .disconnected(let error) = state { return .some(error) }
        }
        return nil
    }

    var hasEnded: Bool { isOver }

    func complete(with credential: RemoteCredential?) {
        openRequest?(credential)
    }

    private func note(_ event: Event, _ backend: any RemoteDesktopBackend) {
        if isOver { eventsAfterTheEnd += 1 }
        events.append(event)
        if case .state(.disconnected) = event { isOver = true }
        react?(event, backend)
    }

    func backend(_ backend: any RemoteDesktopBackend, didChangeState state: RemoteConnectionState) {
        capabilitiesAtState.append(backend.capabilities)
        note(.state(state), backend)
    }

    func backend(_ backend: any RemoteDesktopBackend, didRequest request: RemoteCredentialRequest,
                 completion: @escaping @MainActor (RemoteCredential?) -> Void) {
        note(.request(request.form), backend)
        switch answer {
        case .give(let credential): completion(credential)
        case .later: openRequest = completion
        }
    }

    func backend(_ backend: any RemoteDesktopBackend, didChangeFramebufferSize size: CGSize) {
        note(.size(width: Int(size.width), height: Int(size.height)), backend)
    }

    func backend(_ backend: any RemoteDesktopBackend, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint) {
        guard let shape else { return note(.noCursor, backend) }
        note(.cursor(width: shape.width, height: shape.height, hotspotX: Int(hotspot.x), hotspotY: Int(hotspot.y),
                     words: Self.words(of: shape)), backend)
    }

    func backend(_ backend: any RemoteDesktopBackend, didMovePointerTo position: CGPoint) {
        note(.pointer(x: position.x, y: position.y), backend)
    }

    func backend(_ backend: any RemoteDesktopBackend, didReceiveClipboard text: String) {
        note(.clipboard(text), backend)
    }

    private static func words(of image: CGImage) -> [UInt32] {
        guard let data = image.dataProvider?.data as Data? else { return [] }
        // Byte by byte, last byte first. Swift 6.3 gives up on type-checking
        // the same thing written as one expression of four shifts.
        return stride(from: 0, to: data.count - 3, by: 4).map { (at: Int) -> UInt32 in
            var word: UInt32 = 0
            for place in (0..<4).reversed() {
                word = word << 8 | UInt32(data[at + place])
            }
            return word
        }
    }
}
