import XCTest
import RemoteCore
@testable import aPlusTerminal

/// What a session shows of a backend with more than one kind of session
/// (PlusARD): the mode and its notice, the host's displays, the end card's
/// offer of a session that is not encrypted, and whose pointer reports
/// count. A backend of the test's own, driven by hand.
@MainActor
final class MonitorSessionModeTests: XCTestCase {
    private final class ModalBackend: RemoteDesktopBackend {
        weak var delegate: (any RemoteDesktopBackendDelegate)?
        var capabilities: RemoteBackendCapabilities = []
        var frameSink: (any RemoteFrameSink)?
        var statsSink: (any RemoteStatsSink)?
        private(set) var chosen: [UInt32?] = []
        func connect() {}
        func disconnect() {}
        func key(_ keysym: RemoteKeysym, down: Bool) {}
        func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {}
        func scroll(x: Int, y: Int, dx: Int, dy: Int) {}
        func chooseDisplay(_ id: UInt32?) -> Bool {
            chosen.append(id)
            return true
        }
    }

    private var built: [ModalBackend] = []

    private func session(_ server: Server? = nil) -> VNCMonitorSession {
        let entry = server ?? Server(name: "Mini", host: "127.0.0.1", port: 1, username: "me", kind: .vncMonitor,
                                     vncAuthMethod: .ard)
        let session = VNCMonitorSession(server: entry, passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: { [unowned self] _ in
                                            let backend = ModalBackend()
                                            self.built.append(backend)
                                            return backend
                                        })
        session.connect()
        return session
    }

    private var latest: ModalBackend { built.last! }

    // MARK: Mode

    func testTheModeAndItsNoticeAreShownAndANewConnectionStartsWithout() {
        let session = session()
        let backend = latest
        XCTAssertNil(session.mode)
        let standard = RemoteSessionMode(name: "Standard", isEncrypted: true, notice: nil)
        session.backend(backend, didChangeMode: standard)
        XCTAssertEqual(session.mode, standard)
        XCTAssertNil(session.modeNotice, "no notice: nothing was given up")

        let basic = RemoteSessionMode(name: "Standard (basic)", isEncrypted: true,
                                      notice: "Standard (basic): this Mac sent something this app could not read")
        session.backend(backend, didChangeMode: basic)
        let first = session.modeNotice
        XCTAssertEqual(first?.text, basic.notice)
        session.backend(backend, didChangeMode: basic)
        XCTAssertNotEqual(session.modeNotice, first, "the same words again are a new notice")

        // The mode without a notice takes the line away: a host that was
        // tried again has answered.
        session.backend(backend, didChangeMode: standard)
        XCTAssertNil(session.modeNotice)
        session.backend(backend, didChangeMode: basic)

        // Another backend's report is not this connection's.
        session.backend(ModalBackend(), didChangeMode: RemoteSessionMode(name: "VNC", isEncrypted: false, notice: "x"))
        XCTAssertEqual(session.mode, basic)

        backend.delegate?.backend(backend, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Gone.")))
        session.retry()
        XCTAssertNil(session.mode)
        XCTAssertNil(session.modeNotice)
    }

    func testTheQualityMenuNamesTheModeAndKeepsItsNotice() {
        let size = CGSize(width: 2560, height: 1440)
        XCTAssertEqual(VNCPillMenu.quality(current: .balanced, framebufferSize: size).title, "VNC · 2560 × 1440")
        let basic = RemoteSessionMode(name: "Standard (basic)", isEncrypted: true, notice: "The Mac sent something odd.")
        XCTAssertEqual(VNCPillMenu.quality(current: .balanced, framebufferSize: size, mode: basic).title,
                       "Standard (basic), encrypted · 2560 × 1440\nThe Mac sent something odd.")
        let stepped = RemoteSessionMode(name: "VNC", isEncrypted: false, notice: "This Mac offered no better sign-in.")
        XCTAssertEqual(VNCPillMenu.quality(current: .fast, framebufferSize: .zero, mode: stepped).title,
                       "VNC, not encrypted\nThis Mac offered no better sign-in.")
    }

    /// Our VNC client reports no mode, except when it had to try a host
    /// again: then it says so, and names plain VNC once the host answered.
    /// The menu reads the same after either way in.
    func testAPlainVNCSessionReadsTheSameWithAndWithoutARetriedGreeting() {
        let size = CGSize(width: 1920, height: 1080)
        func title(after modes: [RemoteSessionMode]) -> String {
            let session = session()
            for mode in modes { session.backend(latest, didChangeMode: mode) }
            latest.delegate?.backend(latest, didChangeState: .connected)
            defer { session.close() }
            return VNCPillMenu.quality(current: .balanced, framebufferSize: size, mode: session.mode).title
        }
        let trying = RemoteSessionMode(name: "VNC", isEncrypted: false,
                                       notice: "VNC: the host closed the connection before it answered; trying again")
        let answered = RemoteSessionMode(name: "VNC", isEncrypted: false, notice: nil)
        XCTAssertEqual(title(after: []), "VNC · 1920 × 1080")
        XCTAssertEqual(title(after: [trying, answered]), "VNC · 1920 × 1080")
    }

    // MARK: Displays

    func testTheDisplaysAreOfferedWithTheCapabilityAndTwoOrMore() {
        let session = session()
        let backend = latest
        backend.delegate?.backend(backend, didChangeState: .connected)
        let main = RemoteDisplay(id: 5, isMain: true, pixelSize: RemotePixelSize(width: 2560, height: 1440))
        let side = RemoteDisplay(id: 9, isMain: false, pixelSize: RemotePixelSize(width: 1920, height: 1080))

        session.backend(backend, didUpdateDisplays: [main, side], current: nil)
        XCTAssertFalse(session.canChooseDisplay, "no .displayChoice")

        backend.capabilities = [.displayChoice]
        session.backend(backend, didUpdateDisplays: [main], current: nil)
        XCTAssertFalse(session.canChooseDisplay, "one display")

        // As PlusARD does it: the displays first, the grant after, then
        // .connected again.
        backend.capabilities = []
        session.backend(backend, didUpdateDisplays: [main, side], current: 5)
        XCTAssertFalse(session.canChooseDisplay)
        backend.capabilities = [.displayChoice]
        backend.delegate?.backend(backend, didChangeState: .connected)
        XCTAssertTrue(session.canChooseDisplay, "read again at .connected")
        XCTAssertEqual(session.currentDisplay, 5)
        session.chooseDisplay(nil)
        session.chooseDisplay(9)
        XCTAssertEqual(backend.chosen, [nil, 9])

        let menu = VNCPillMenu.displays(session.displays, current: session.currentDisplay)
        XCTAssertEqual(menu.entries.map(\.title),
                       ["All Displays", "Display 1 (main) · 2560 × 1440", "Display 2 · 1920 × 1080"])
        XCTAssertEqual(menu.entries.map(\.isOn), [false, true, false])
        XCTAssertEqual(menu.entries.map(\.choice), [.display(nil), .display(5), .display(9)])

        XCTAssertEqual(VNCPillItems.visible(state: .connected, controlEnabled: false, pipAvailable: false,
                                            displayChoice: true), [.close, .pointer, .quality, .displays])
        XCTAssertEqual(VNCPillItems.visible(state: .reconnecting, controlEnabled: false, pipAvailable: false,
                                            displayChoice: true), [.close])

        // Not connected: nothing is sent.
        backend.delegate?.backend(backend, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Gone.")))
        session.chooseDisplay(5)
        XCTAssertEqual(backend.chosen, [nil, 9])
    }

    // MARK: The end card's offer

    func testTheCardOffersASessionWithoutEncryptionOnlyWhenTheBackendDoes() {
        let session = session()
        var backend = latest
        backend.delegate?.backend(backend, didChangeState: .disconnected(
            RemoteBackendError(.connection, message: "This Mac offers no encrypted sign-in.", offersUnencryptedRetry: true)))
        XCTAssertEqual(session.state, .failed("This Mac offers no encrypted sign-in."))
        XCTAssertTrue(session.failureOffersUnencryptedRetry)

        session.retry()
        XCTAssertFalse(session.failureOffersUnencryptedRetry, "a new connection: the card is gone")
        backend = latest
        backend.delegate?.backend(backend, didChangeState: .disconnected(
            RemoteBackendError(.connection, message: "The network connection was lost.")))
        XCTAssertFalse(session.failureOffersUnencryptedRetry)

        session.retry()
        backend = latest
        // An authentication failure never offers it, whatever the error says.
        backend.delegate?.backend(backend, didChangeState: .disconnected(
            RemoteBackendError(.authentication, message: "Refused.", offersUnencryptedRetry: true)))
        XCTAssertFalse(session.failureOffersUnencryptedRetry)
        let count = built.count
        session.retryWithoutEncryption()
        XCTAssertEqual(built.count, count)
        XCTAssertTrue(session.state != .connecting, "nothing to retry without the offer")
    }

    #if MESHYY
    /// The offer makes one connection with PlusARD in plain VNC, not through
    /// the factory, and saves nothing. The backend is built for a closed
    /// port on loopback and never reaches anything.
    func testTheOfferMakesOnePlainConnectionAndSavesNothing() {
        var mac = Server(name: "Mini", host: "127.0.0.1", port: 1, username: "me", kind: .vncMonitor, vncAuthMethod: .ard)
        mac.vncHostKind = .mac
        let session = session(mac)
        latest.delegate?.backend(latest, didChangeState: .disconnected(
            RemoteBackendError(.connection, message: "No encrypted sign-in.", offersUnencryptedRetry: true)))
        let count = built.count
        session.retryWithoutEncryption()
        XCTAssertEqual(built.count, count, "not the factory: Settings may name another backend")
        XCTAssertEqual(session.state, .connecting)
        XCTAssertEqual(session.frameTelemetry.report().backend, "screen-sharing")
        XCTAssertNil(session.server.macSessionMode, "nothing saved")
        XCTAssertFalse(session.failureOffersUnencryptedRetry)
        session.close()
    }

    func testTheOverlayNamesTheModeAndTheLastNote() {
        let session = session()
        session.backend(latest, didChangeMode: RemoteSessionMode(name: "Standard", isEncrypted: true, notice: nil))
        session.frameTelemetry.backendDidNote(RemoteDiagnostic(code: "record.skipped", detail: "1011 skipped"))
        let report = session.frameTelemetry.report()
        XCTAssertEqual(report.mode, "Standard, encrypted")
        XCTAssertEqual(Array(report.lines.suffix(2)), ["Standard, encrypted", "record.skipped: 1011 skipped"])
        XCTAssertTrue(report.json.contains("\"mode\":\"Standard, encrypted\""))
        // A new connection starts without either.
        latest.delegate?.backend(latest, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Gone.")))
        session.retry()
        XCTAssertEqual(session.frameTelemetry.report().mode, "")
        XCTAssertEqual(session.frameTelemetry.report().lastNote, "")
    }
    #endif

    // MARK: The pointer's place

    func testTheCursorBridgeOutranksTheBackendsPointerReportsOnceItReports() async throws {
        let session = session()
        let backend = latest
        backend.delegate?.backend(backend, didChangeState: .connected)
        backend.delegate?.backend(backend, didChangeFramebufferSize: CGSize(width: 1000, height: 500))
        session.backend(backend, didMovePointerTo: CGPoint(x: 10, y: 20))
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 10, y: 20), "without a bridge, the backend's")

        // A bridge that never reports (another computer) changes nothing.
        session.cursorBridge = VNCCursorBridge { AsyncThrowingStream { _ in } }
        session.backend(backend, didMovePointerTo: CGPoint(x: 30, y: 40))
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 30, y: 40))

        // Once it reports, it is the source.
        var feed: AsyncThrowingStream<String, Error>.Continuation!
        let stream = AsyncThrowingStream<String, Error> { feed = $0 }
        session.cursorBridge = VNCCursorBridge { stream }
        feed.yield("250,125,500,250")
        for _ in 0..<50 where session.cursorPosition != CGPoint(x: 500, y: 250) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 500, y: 250), "the bridge's sample")
        session.backend(backend, didMovePointerTo: CGPoint(x: 60, y: 70))
        XCTAssertEqual(session.cursorPosition, CGPoint(x: 500, y: 250), "the bridge is the source")
        session.close()
    }

    func testASessionRestartedInsideTheConnectionForgetsWhatWasDownAndTheDisplays() {
        let session = session()
        let backend = latest
        backend.capabilities = [.displayChoice]
        backend.delegate?.backend(backend, didChangeState: .connected)
        session.backend(backend, didUpdateDisplays: [
            RemoteDisplay(id: 1, isMain: true, pixelSize: RemotePixelSize(width: 10, height: 10)),
            RemoteDisplay(id: 2, isMain: false, pixelSize: RemotePixelSize(width: 10, height: 10)),
        ], current: nil)
        XCTAssertTrue(session.canChooseDisplay)
        session.setControlEnabled(true)
        XCTAssertTrue(session.lockModifier(.shift))
        XCTAssertEqual(session.modifierStates[.shift], .locked)

        // PlusARD's basic session after Standard: no .disconnected between.
        backend.delegate?.backend(backend, didChangeState: .connecting)
        XCTAssertEqual(session.state, .connecting)
        XCTAssertFalse(session.canChooseDisplay)
        XCTAssertTrue(session.displays.isEmpty)
        XCTAssertNil(session.modifierStates[.shift], "nothing is down in the new session")
        session.close()
    }
}
