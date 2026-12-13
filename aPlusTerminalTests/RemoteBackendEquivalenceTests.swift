import CoreGraphics
import RemoteCore
import XCTest
// @testable RoyalVNCKit: the SDK's internal send queue, to compare the bytes
// it would write, and its internal framebuffer set-up.
@testable import RoyalVNCKit
@testable import aPlusTerminal

/// RoyalVNC was put behind RemoteCore's `RemoteDesktopBackend` with a promise
/// of no change in behaviour. These tests are that promise for everything the
/// app sends to the host and for every decision that used to read a RoyalVNC
/// type: each one runs the code as it was (kept here as an oracle, copied
/// from commit 373d017, the last one before the change) beside the code as it
/// is, and compares the results. They go when RoyalVNC goes.
@MainActor
final class RemoteBackendEquivalenceTests: XCTestCase {
    private let server = Server(name: "studio", host: "example.invalid", username: "", kind: .vncMonitor,
                                vncAuthMethod: VNCAuthMethod.none)

    // MARK: Fixtures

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

    /// The SDK clamps a pointer position to its framebuffer, and has none
    /// before a handshake: give it one, so positions reach the queue as sent.
    private static let framebufferWidth: UInt16 = 64
    private static let framebufferHeight: UInt16 = 48

    private func prepare(_ connection: VNCConnection) {
        connection.recreateFramebuffer(
            size: VNCSize(width: Self.framebufferWidth, height: Self.framebufferHeight),
            screens: [], pixelFormat: .init(depth: 24)
        )
        // The SDK swallows a failed allocation and then clamps every position
        // to (0, 0). Both paths would then queue the same zeros, and every
        // comparison below would pass without comparing a position.
        XCTAssertEqual(connection.framebuffer?.size.width, Self.framebufferWidth, "the SDK made no framebuffer")
        XCTAssertEqual(connection.framebuffer?.size.height, Self.framebufferHeight, "the SDK made no framebuffer")
        _ = queuedBytes(connection)
    }

    /// An SDK connection as the adapter builds it, never connected: the old
    /// path's target.
    private func makeSDKConnection() -> VNCConnection {
        let connection = VNCConnection(settings: RoyalVNCConnectionAdapter.connectionSettings(for: server))
        prepare(connection)
        return connection
    }

    /// The adapter as in the app, never connected: the new path's target.
    private func makeAdapter() -> RoyalVNCConnectionAdapter {
        let adapter = RoyalVNCConnectionAdapter(server: server)
        prepare(adapter.connection)
        return adapter
    }

    /// Everything queued so far, as the bytes the SDK would write.
    private func queuedBytes(_ connection: VNCConnection) -> [Data] {
        var messages: [Data] = []
        while let message = connection.clientToServerMessageQueue.dequeue() {
            messages.append(message.data)
        }
        return messages
    }

    // MARK: Pointer and wheel

    /// The old path: `RoyalVNCConnectionAdapter.send(_:x:y:on:)`
    /// (RoyalVNCConnectionAdapter.swift:257-273) and, for a scroll, the move
    /// the session sent right after it (VNCMonitorSession.swift:249-256).
    private func legacySend(_ action: VNCPointerAction, x: UInt16, y: UInt16, on connection: VNCConnection) {
        switch action {
        case .move:
            connection.mouseMove(x: x, y: y)
        case .leftDown:
            connection.mouseButtonDown(.left, x: x, y: y)
        case .leftUp:
            connection.mouseButtonUp(.left, x: x, y: y)
        case .rightClick:
            connection.mouseButtonDown(.right, x: x, y: y)
            connection.mouseButtonUp(.right, x: x, y: y)
        case .scroll(let direction):
            let wheel: VNCMouseWheel
            switch direction {
            case .up: wheel = .up
            case .down: wheel = .down
            case .left: wheel = .left
            case .right: wheel = .right
            }
            connection.mouseWheel(wheel, x: x, y: y, steps: 1)
            connection.mouseMove(x: x, y: y)
        }
    }

    private typealias Step = (action: VNCPointerAction, x: UInt16, y: UInt16)

    private func assertSameBytes(_ gesture: [Step], _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let old = makeSDKConnection()
        for step in gesture {
            legacySend(step.action, x: step.x, y: step.y, on: old)
        }
        let adapter = makeAdapter()
        // As the session does: it remembers which buttons are down.
        var held: RemotePointerButtons = []
        for step in gesture {
            step.action.send(to: adapter, x: Int(step.x), y: Int(step.y), held: &held)
        }
        let before = queuedBytes(old)
        // Every action queues at least one event on the old path, so two
        // empty queues would be a broken fixture, not an equal result.
        XCTAssertGreaterThanOrEqual(before.count, gesture.count, "the old path queued too little: \(name)",
                                    file: file, line: line)
        XCTAssertEqual(queuedBytes(adapter.connection), before, name, file: file, line: line)
    }

    /// The comparisons in this file hold two paths against each other, so
    /// they would also pass if both queued the same wrong thing. This pins
    /// one move and one wheel step to the bytes of a PointerEvent as RFC 6143
    /// lays them out (section 7.5.5: message type 5, the button mask, then x
    /// and y as 16 bits each, high byte first): x and y are not swapped, and
    /// the wheel is pressed and released at the point it was sent to.
    func testAPointerPositionReachesTheQueueAsSent() {
        let adapter = makeAdapter()
        adapter.pointer(x: 10, y: 20, buttons: [])
        XCTAssertEqual(queuedBytes(adapter.connection).map { [UInt8]($0) }, [[5, 0x00, 0, 10, 0, 20]])
        adapter.pointer(x: 63, y: 47, buttons: [.left])
        XCTAssertEqual(queuedBytes(adapter.connection).map { [UInt8]($0) }, [[5, 0x01, 0, 63, 0, 47]])
        adapter.pointer(x: 63, y: 47, buttons: [])
        _ = queuedBytes(adapter.connection)
        adapter.scroll(x: 10, y: 20, dx: 0, dy: 1)
        XCTAssertEqual(queuedBytes(adapter.connection).map { [UInt8]($0) },
                       [[5, 0x10, 0, 10, 0, 20], [5, 0x00, 0, 10, 0, 20]],
                       "one step down: button 5 pressed, then released, both at (10, 20)")
    }

    func testPointerGesturesQueueTheSameBytesAsBefore() {
        assertSameBytes([(.move, 10, 20), (.leftDown, 10, 20), (.leftUp, 10, 20)], "a tap")
        assertSameBytes([(.move, 10, 20), (.leftDown, 10, 20), (.move, 30, 40), (.move, 31, 41), (.leftUp, 31, 41)],
                        "a drag")
        assertSameBytes([(.move, 5, 5), (.rightClick, 5, 5)], "a right click")
        assertSameBytes([(.leftDown, 5, 5), (.rightClick, 6, 6), (.move, 7, 7), (.leftUp, 7, 7)],
                        "a right click during a drag")
        assertSameBytes([(.scroll(.up), 1, 2), (.scroll(.down), 1, 2), (.scroll(.left), 1, 2), (.scroll(.right), 1, 2)],
                        "one wheel step each way")
        assertSameBytes([(.leftDown, 9, 9), (.scroll(.down), 9, 9), (.move, 10, 10), (.leftUp, 10, 10)],
                        "a scroll during a drag")
        assertSameBytes([(.leftUp, 1, 1), (.leftDown, 1, 1), (.leftDown, 2, 2), (.leftUp, 2, 2), (.leftUp, 3, 3)],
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
            assertSameBytes(gesture, "generated gesture \(index): \(gesture)")
        }
    }

    private static let everyAction: [VNCPointerAction] = [
        .move, .leftDown, .leftUp, .rightClick, .scroll(.up), .scroll(.down), .scroll(.left), .scroll(.right),
    ]

    /// Every sequence of one, two or three of the eight actions: 584 short
    /// gestures. The only thing either path remembers between actions is
    /// whether the left button is down, so three actions are enough to put
    /// each path in either state, apply any action, and see the result in
    /// the button mask of the action after it.
    func testEveryShortPointerSequenceQueuesTheSameBytesAsBefore() {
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
            assertSameBytes(gesture, "\(sequence)")
        }
    }

    // MARK: Keys

    /// The old path: `sendText` and `sendSpecialKey`
    /// (RoyalVNCConnectionAdapter.swift:275-292).
    private func legacyType(_ text: String, on connection: VNCConnection) {
        for key in VNCKeyCode.keyCodesFrom(characters: text) {
            connection.keyDown(key)
            connection.keyUp(key)
        }
    }

    private func legacyPress(_ key: VNCSpecialKey, on connection: VNCConnection) {
        let code: VNCKeyCode
        switch key {
        case .return: code = .return
        case .escape: code = .escape
        case .tab: code = .tab
        case .delete: code = .delete
        }
        connection.keyDown(code)
        connection.keyUp(code)
    }

    func testTextAndTheFourKeysQueueTheSameBytesAsBefore() {
        let texts = [
            "hello", "Hello, World!", "a\tb", "one\ntwo\r\nthree", "\u{7F}\u{1B}\u{0}", "na\u{EF}ve caf\u{E9}",
            "\u{17C}\u{F3}\u{142}\u{107}", "\u{65E5}\u{672C}\u{8A9E}", "\u{1F642}",
            "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "e\u{301}", "\u{20AC}5 \u{B1} 2 \u{D7} 3", "\u{FF}\u{100}",
            "\u{2028}", "",
        ]
        for text in texts {
            let old = makeSDKConnection()
            legacyType(text, on: old)
            let adapter = makeAdapter()
            VNCComposeText.typeText(text, on: adapter)
            XCTAssertEqual(queuedBytes(adapter.connection), queuedBytes(old), text.debugDescription)
        }
        for key in [VNCSpecialKey.return, .escape, .tab, .delete] {
            let old = makeSDKConnection()
            legacyPress(key, on: old)
            let adapter = makeAdapter()
            VNCComposeText.pressKey(key, on: adapter)
            XCTAssertEqual(queuedBytes(adapter.connection), queuedBytes(old), "\(key)")
        }
    }

    // MARK: Errors

    /// The old `VNCErrorMapper` (VNCMonitorSession.swift:113-128).
    private func legacyIsAuthenticationFailure(_ error: Error?) -> Bool {
        (error as? VNCError)?.isAuthenticationError ?? false
    }

    private func legacyMessage(for error: Error?) -> String {
        guard let error else { return "Connection closed." }
        if let vncError = error as? VNCError {
            if vncError.isAuthenticationError {
                return "Authentication failed — check the username and password. \(vncError.localizedDescription)"
            }
            return vncError.localizedDescription
        }
        return error.localizedDescription
    }

    /// What the failure card says, and whether the session may retry, for
    /// every kind of error the SDK hands over: its own three, the connection
    /// errors its handshake throws unwrapped, and one that is not its own.
    func testDisconnectErrorsKeepTheirTextAndTheirRetryRule() {
        let errors: [Error?] = [
            nil,
            VNCError.authentication(.ardAuthenticationFailed),
            VNCError.authentication(.noAuthenticationDataProvided),
            VNCError.authentication(.securityHandshakingFailed(reason: "Too many attempts.")),
            VNCError.connection(.failed(nil)),
            VNCError.connection(.failed(NSError(domain: NSPOSIXErrorDomain, code: 54))),
            VNCError.connection(.closed),
            VNCError.protocol(.invalidData),
            VNCError.ConnectionError.closed,
            VNCError.ConnectionError.closedDuringHandshake(handshakingPhase: "security", underlyingError: nil),
            NSError(domain: NSPOSIXErrorDomain, code: 61),
        ]
        for error in errors {
            let reported = error.map(RoyalVNCConnectionAdapter.backendError(for:))
            let name = error.map { String(describing: $0) } ?? "no error"
            XCTAssertEqual(VNCErrorMapper.message(for: reported), legacyMessage(for: error), name)
            XCTAssertEqual(VNCErrorMapper.isAuthenticationFailure(reported), legacyIsAuthenticationFailure(error), name)
        }
    }

    // MARK: Credentials

    /// Stands in for the session: records what the adapter asks for and
    /// answers with made-up values (short ones, so no line here looks like a
    /// secret to a scanner).
    @MainActor
    private final class CredentialDelegate: RemoteDesktopBackendDelegate {
        private(set) var requests: [RemoteCredentialRequest] = []

        func backend(_ backend: any RemoteDesktopBackend, didChangeState state: RemoteConnectionState) {}

        func backend(
            _ backend: any RemoteDesktopBackend,
            didRequest request: RemoteCredentialRequest,
            completion: @escaping @MainActor (RemoteCredential?) -> Void
        ) {
            requests.append(request)
            switch request.form {
            case .password:
                completion(.password("p"))
            case .usernameAndPassword:
                completion(.usernamePassword(username: "u", password: "p"))
            }
        }

        func backend(_ backend: any RemoteDesktopBackend, didChangeFramebufferSize size: CGSize) {}
        func backend(_ backend: any RemoteDesktopBackend, didUpdateCursorShape shape: CGImage?, hotspot: CGPoint) {}
        func backend(_ backend: any RemoteDesktopBackend, didMovePointerTo position: CGPoint) {}
    }

    /// Before, the session read RoyalVNC's authentication type itself
    /// (VNCMonitorSession.swift:423-435): classic VNC got a password, Apple
    /// Remote Desktop and UltraVNC's MS-Logon II got a username and a
    /// password. The adapter now makes the same split and hands the SDK the
    /// same credential class.
    func testEachAuthenticationTypeGetsTheSameCredentialAsBefore() async {
        let expected: [(type: VNCAuthenticationType, form: RemoteCredentialRequest.Form)] = [
            (.vnc, .password),
            (.appleRemoteDesktop, .usernameAndPassword),
            (.ultraVNCMSLogonII, .usernameAndPassword),
        ]
        for (type, form) in expected {
            let adapter = RoyalVNCConnectionAdapter(server: server)
            let delegate = CredentialDelegate()
            adapter.delegate = delegate
            let credential: VNCCredential? = await withCheckedContinuation { continuation in
                adapter.connection(adapter.connection, credentialFor: type) { continuation.resume(returning: $0) }
            }
            XCTAssertEqual(delegate.requests, [RemoteCredentialRequest(form: form)], "\(type)")
            switch form {
            case .password:
                XCTAssertEqual((credential as? VNCPasswordCredential)?.password, "p", "\(type)")
            case .usernameAndPassword:
                let account = credential as? VNCUsernamePasswordCredential
                XCTAssertEqual(account?.username, "u", "\(type)")
                XCTAssertEqual(account?.password, "p", "\(type)")
            }
        }
    }

    // MARK: What this backend cannot do

    /// RoyalVNC can neither send clipboard text nor ask for a display size.
    /// The adapter says so twice, where a caller and a test can see it: the
    /// capability is absent and the call returns false. Nothing is queued.
    func testRoyalVNCSaysWhatItCannotDo() {
        let adapter = makeAdapter()
        XCTAssertEqual(adapter.capabilities, [.updateStatistics],
                       "unit tests run inside the beta app, where updates are measured")
        XCTAssertFalse(adapter.sendClipboard("text"))
        XCTAssertFalse(adapter.requestDisplay(size: RemotePixelSize(width: 800, height: 600)))
        XCTAssertTrue(queuedBytes(adapter.connection).isEmpty)
    }
}
