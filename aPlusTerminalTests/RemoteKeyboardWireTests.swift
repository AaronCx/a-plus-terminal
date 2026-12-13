import CoreGraphics
import RemoteCore
import XCTest
// @testable RoyalVNCKit: the SDK's internal send queue and the messages in
// it, its stored server version and its internal framebuffer set-up.
@testable import RoyalVNCKit
@testable import aPlusTerminal

/// The live keyboard down to the messages RoyalVNC queues: a session, the
/// remote keyboard, the real adapter and an SDK connection that never
/// connects, read the way `VNCScrollRoutingTests` reads pointer events. What
/// the session sends is pinned against a scripted backend elsewhere
/// (`RemoteKeyboardSessionTests`); this is the last step, where the SDK
/// rewrites four keysyms for a host that greets with Apple's protocol
/// version and where keys and pointer events share one queue.
@MainActor
final class RemoteKeyboardWireTests: XCTestCase {
    /// The real adapter behind a backend whose `connect()` does nothing, so
    /// the session can be told it is connected without a socket being
    /// opened. Input goes to the adapter untouched.
    @MainActor
    private final class UnconnectedAdapter: RemoteDesktopBackend {
        let adapter: RoyalVNCConnectionAdapter
        weak var delegate: (any RemoteDesktopBackendDelegate)?
        var capabilities: RemoteBackendCapabilities { adapter.capabilities }
        var frameSink: (any RemoteFrameSink)?
        var statsSink: (any RemoteStatsSink)?

        init(server: Server) {
            adapter = RoyalVNCConnectionAdapter(server: server)
        }

        func connect() {}
        func disconnect() {}

        func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {
            adapter.pointer(x: x, y: y, buttons: buttons)
        }

        func scroll(x: Int, y: Int, dx: Int, dy: Int) {
            adapter.scroll(x: x, y: y, dx: dx, dy: dy)
        }

        func key(_ keysym: RemoteKeysym, down: Bool) {
            adapter.key(keysym, down: down)
        }
    }

    private static let framebufferSize = VNCSize(width: 64, height: 48)

    /// A session with Control on whose backend is the real adapter, as far
    /// as the session can tell connected, on a monitor that signs in the way
    /// a Mac does (⌘ is Command).
    private func makeSession() -> (session: VNCMonitorSession, adapter: RoyalVNCConnectionAdapter) {
        let server = Server(name: "studio", host: "example.invalid", port: 5900, username: "u",
                            kind: .vncMonitor, vncAuthMethod: .ard)
        var made: UnconnectedAdapter?
        let session = VNCMonitorSession(
            server: server, passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { server in
                let backend = UnconnectedAdapter(server: server)
                made = backend
                return backend
            }
        )
        session.connect()
        let backend = made!
        // The SDK clamps a pointer position to its framebuffer, and has none
        // before a handshake: give it one, so positions reach the queue as
        // sent.
        backend.adapter.connection.recreateFramebuffer(size: Self.framebufferSize, screens: [],
                                                       pixelFormat: .init(depth: 24))
        XCTAssertEqual(backend.adapter.connection.framebuffer?.size.width, Self.framebufferSize.width,
                       "the SDK made no framebuffer")
        backend.delegate?.backend(backend, didChangeState: .connected)
        backend.delegate?.backend(backend, didChangeFramebufferSize: CGSize(
            width: CGFloat(Self.framebufferSize.width), height: CGFloat(Self.framebufferSize.height)))
        session.setControlEnabled(true)
        XCTAssertEqual(session.state, .connected)
        XCTAssertTrue(queued(backend.adapter).isEmpty)
        return (session, backend.adapter)
    }

    /// Everything queued so far, in order.
    private func queued(_ adapter: RoyalVNCConnectionAdapter) -> [VNCSendableMessage] {
        var messages: [VNCSendableMessage] = []
        while let message = adapter.connection.clientToServerMessageQueue.dequeue() {
            messages.append(message)
        }
        return messages
    }

    private typealias Key = (key: UInt32, down: Bool)

    private func tap(_ key: UInt32) -> [Key] {
        [(key, true), (key, false)]
    }

    private func assertKeys(_ messages: [VNCSendableMessage], _ expected: [Key], _ message: String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
        let keys = messages.compactMap { $0 as? VNCProtocol.KeyEvent }
        XCTAssertEqual(keys.count, messages.count, "something other than a key event was queued. \(message)",
                       file: file, line: line)
        XCTAssertEqual(keys.map { String($0.key, radix: 16) }, expected.map { String($0.key, radix: 16) }, message,
                       file: file, line: line)
        XCTAssertEqual(keys.map(\.isDown), expected.map(\.down), message, file: file, line: line)
    }

    /// Thirteen characters, three of them wrapped in Shift: 32 key messages,
    /// each with its key and its down flag, in the bytes of a KeyEvent as
    /// RFC 6143 lays them out (section 7.5.4: message type 4, the down flag,
    /// two bytes of padding, the key as 32 bits, high byte first).
    func testHelloWorldIsQueuedAsThirtyTwoKeyMessages() {
        let (session, adapter) = makeSession()
        session.typeText("Hello, World!")
        let messages = queued(adapter)
        XCTAssertEqual(messages.count, 32)

        let shift = RemoteKeysym.shiftLeft.rawValue
        func shifted(_ character: UInt32) -> [Key] {
            [(shift, true), (character, true), (character, false), (shift, false)]
        }
        func plain(_ text: String) -> [Key] {
            text.unicodeScalars.flatMap { tap($0.value) }
        }
        let expected = shifted(0x48) + plain("ello, ") + shifted(0x57) + plain("orld") + shifted(0x21)
        XCTAssertEqual(expected.count, 32)
        assertKeys(messages, expected)

        XCTAssertEqual(messages.prefix(4).map { [UInt8]($0.data) }, [
            [4, 1, 0, 0, 0, 0, 0xFF, 0xE1],
            [4, 1, 0, 0, 0, 0, 0x00, 0x48],
            [4, 0, 0, 0, 0, 0, 0x00, 0x48],
            [4, 0, 0, 0, 0, 0, 0xFF, 0xE1],
        ], "Shift down, H down, H up, Shift up")
    }

    /// Every modifier key of a hardware keyboard pressed alone, then a
    /// letter.
    private func pressEveryModifierAndALetter(on session: VNCMonitorSession) {
        let modifiers: [(usage: Int, flag: RemoteModifierFlags)] = [
            (0xE1, .shift), (0xE0, .control), (0xE2, .option), (0xE6, .option), (0xE3, .command), (0xE7, .command),
        ]
        for (usage, flag) in modifiers {
            session.keyDown(RemoteKeyPress(source: .hardware, usage: usage, modifiers: flag))
            session.keyUp(RemoteKeyPress.ID(source: .hardware, usage: usage))
        }
        session.typeText("a")
    }

    /// A host that greets with protocol version 3.889 is a Mac to the SDK,
    /// which then swaps four keysyms: Alt for Meta and Super for Hyper, left
    /// and right. The values are the SDK's own constants, on purpose: the
    /// keyboard has no name for them and must never send them itself. Shift,
    /// Control and a letter go through as they are.
    func testAnAppleHostGetsTheSDKsOwnOptionAndCommandKeys() {
        let (session, adapter) = makeSession()
        adapter.connection.state.serverProtocolVersion = VNCProtocol.ProtocolVersion(majorVersion: 3, minorVersion: 889)
        XCTAssertTrue(adapter.connection.state.isAppleRemoteDesktop)
        pressEveryModifierAndALetter(on: session)
        let expected = tap(RemoteKeysym.shiftLeft.rawValue) + tap(RemoteKeysym.controlLeft.rawValue)
            + tap(VNCKeyCode.optionForARD.rawValue) + tap(VNCKeyCode.rightOptionForARD.rawValue)
            + tap(VNCKeyCode.commandForARD.rawValue) + tap(VNCKeyCode.rightCommandForARD.rawValue)
            + tap(0x61)
        assertKeys(queued(adapter), expected)
        XCTAssertNotEqual(VNCKeyCode.commandForARD.rawValue, RemoteKeysym.superLeft.rawValue,
                          "the rewrite changes the value, or this test proves nothing")
    }

    /// Any other host gets what the keyboard sent: Alt for Option and Super
    /// for Command.
    func testAnyOtherHostGetsAltAndSuperAsSent() {
        for version in [VNCProtocol.ProtocolVersion(majorVersion: 3, minorVersion: 8), nil] {
            let (session, adapter) = makeSession()
            adapter.connection.state.serverProtocolVersion = version
            XCTAssertFalse(adapter.connection.state.isAppleRemoteDesktop)
            pressEveryModifierAndALetter(on: session)
            let expected = tap(RemoteKeysym.shiftLeft.rawValue) + tap(RemoteKeysym.controlLeft.rawValue)
                + tap(RemoteKeysym.altLeft.rawValue) + tap(RemoteKeysym.altRight.rawValue)
                + tap(RemoteKeysym.superLeft.rawValue) + tap(RemoteKeysym.superRight.rawValue)
                + tap(0x61)
            assertKeys(queued(adapter), expected, version.map { "version \($0.protocolVersion)" } ?? "no version yet")
        }
    }

    /// ⌘ armed on the key bar, then a tap on the canvas: the move, the
    /// modifier, the press, the release, the modifier. Keys and pointer
    /// events leave through the SDK's one queue, so this order is the order
    /// on the wire.
    func testAnArmedCommandAndATapShareOneQueueInOrder() {
        let (session, adapter) = makeSession()
        session.tapModifier(.command)
        XCTAssertTrue(queued(adapter).isEmpty, "armed: nothing is sent yet")

        session.sendTap(at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(queued(adapter).map { [UInt8]($0.data) }, [
            [5, 0x00, 0, 10, 0, 20],
            [4, 1, 0, 0, 0, 0, 0xFF, 0xEB],
            [5, 0x01, 0, 10, 0, 20],
            [5, 0x00, 0, 10, 0, 20],
            [4, 0, 0, 0, 0, 0, 0xFF, 0xEB],
        ], "pointer, Super down, pointer with the left button, pointer with none, Super up")
    }
}
