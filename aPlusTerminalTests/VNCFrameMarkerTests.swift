#if MESHYY
import CoreGraphics
import XCTest
import RemoteCore
@testable import aPlusTerminal

/// Paints the test server's frame marker (`scripts/vnc-perf/workload.py`) on
/// a plain surface: the stripe down the left edge in the colour of the last
/// digit, the four cells of the index in octal, at the server's scale for the
/// surface's height. Channels are 230 and 25, not 255 and 0, as after a
/// lossy encoding. `tornBelow`: from that row down the stripe has the next
/// colour, as a picture made of two frames would.
func paintFrameMarker(on surface: PlainFrameSurface, index: Int, tornBelow: Int? = nil) {
    let scale = max(1, surface.pixelHeight / 1_080)
    let digits = [(index >> 9) & 7, (index >> 6) & 7, (index >> 3) & 7, index & 7]
    func colour(_ digit: Int) -> (blue: UInt8, green: UInt8, red: UInt8) {
        (digit & 1 != 0 ? 230 : 25, digit & 2 != 0 ? 230 : 25, digit & 4 != 0 ? 230 : 25)
    }
    surface.write(VNCPixelRect(x: 0, y: 0, width: surface.pixelWidth, height: surface.pixelHeight)) { _, _ in
        (90, 120, 60)
    }
    surface.write(VNCPixelRect(x: 0, y: 0, width: 8 * scale, height: surface.pixelHeight)) { _, y in
        if let tornBelow, y >= tornBelow { return colour((digits[3] + 1) & 7) }
        return colour(digits[3])
    }
    for (position, left) in [14, 44, 74, 104].enumerated() {
        let cell = VNCPixelRect(x: left * scale, y: 6 * scale, width: 24 * scale, height: 24 * scale)
        surface.write(cell) { _, _ in colour(digits[position]) }
    }
}

// MARK: - Reading the marker

final class VNCFrameMarkerTests: XCTestCase {
    func testTheIndexReadsAtTheServersScaleForEverySize() throws {
        for (width, height, index) in [(1920, 1080, 0o1234), (800, 600, 7), (800, 600, 0), (5120, 2880, 1_199),
                                       (2560, 2160, 600), (1366, 768, 777)] {
            let surface = try PlainFrameSurface(width: width, height: height)
            paintFrameMarker(on: surface, index: index)
            XCTAssertEqual(VNCFrameMarker.read(surface), VNCFrameMarker.Reading(index: index, torn: false),
                           "\(width) by \(height), frame \(index)")
        }
    }

    func testAStripeOfTwoColoursIsTorn() throws {
        for (width, height) in [(1920, 1080), (5120, 2880)] {
            let surface = try PlainFrameSurface(width: width, height: height)
            paintFrameMarker(on: surface, index: 345, tornBelow: height * 2 / 3)
            XCTAssertEqual(VNCFrameMarker.read(surface), VNCFrameMarker.Reading(index: 345, torn: true),
                           "torn below two thirds at \(width) by \(height)")
            paintFrameMarker(on: surface, index: 345, tornBelow: height / 3)
            XCTAssertEqual(VNCFrameMarker.read(surface)?.torn, true, "torn below a third")
        }
    }

    /// Cells that spell an index the server never draws are no whole marker
    /// either: all white is 4,095.
    func testAnIndexBeyondTheLoopIsTorn() throws {
        let surface = try PlainFrameSurface(width: 800, height: 600)
        paintFrameMarker(on: surface, index: 4_095)
        XCTAssertEqual(VNCFrameMarker.read(surface), VNCFrameMarker.Reading(index: 4_095, torn: true))
    }

    func testAScreenTooSmallForTheMarkerIsNotRead() throws {
        XCTAssertNil(VNCFrameMarker.read(try PlainFrameSurface(width: 120, height: 600)))
        XCTAssertNil(VNCFrameMarker.read(try PlainFrameSurface(width: 800, height: 30)))
    }
}

// MARK: - The probe in the renderer

/// The renderer reads the marker at the end of every update, before the
/// update can be presented, and only while the probe is on. The no-Metal path
/// presents a picture per update, so this needs no GPU.
@MainActor
final class VNCFrameMarkerProbeTests: XCTestCase {
    private func run(probe: Bool) throws -> VNCFrameTelemetry.Totals {
        let telemetry = VNCFrameTelemetry()
        telemetry.readsFrameMarker = probe
        let renderer = VNCFramebufferRenderer(metal: nil)
        renderer.frameTelemetry = telemetry
        let feed = try PlainSurfaceFeed(renderer: renderer, width: 800, height: 600)
        let view = VNCMetalLayerView(frame: .zero)

        // One update: the picture painted, the whole screen reported, the
        // end call, and one display-link tick.
        func show(_ paint: () -> Void) -> Bool {
            paint()
            renderer.framebufferDidUpdate(feed.surface, x: 0, y: 0, width: 800, height: 600, source: feed.source)
            feed.endUpdate()
            if case .image = renderer.present(in: view.metalLayer) { return true }
            return false
        }
        for index in [3, 3, 4, 6] {
            XCTAssertTrue(show { paintFrameMarker(on: feed.surface, index: index) }, "frame \(index) presented")
        }
        // A torn picture: counted, and no new frame.
        XCTAssertTrue(show { paintFrameMarker(on: feed.surface, index: 7, tornBelow: 400) })
        return telemetry.totals()
    }

    func testTheRendererCountsEachNewServerFrameItPresents() throws {
        let totals = try run(probe: true)
        XCTAssertEqual(totals.framesPresented, 5)
        XCTAssertEqual(totals.serverFrames, 3, "frames 3, 4 and 6; the second 3 is the same frame")
        XCTAssertEqual(totals.tornMarkers, 1)
    }

    func testWithTheProbeOffNothingIsRead() throws {
        let totals = try run(probe: false)
        XCTAssertEqual(totals.framesPresented, 5)
        XCTAssertEqual(totals.serverFrames, 0)
        XCTAssertEqual(totals.tornMarkers, 0)
    }
}

// MARK: - The Monitor's factory names what it built

/// A monitor opened through the manager's own factory connects with the
/// backend the setting names, and the overlay says which. The address is a
/// loopback port nobody listens on: each connection fails at once, which is
/// all this needs.
@MainActor
final class VNCBackendFactoryTests: XCTestCase {
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: VNCBackendChoice.defaultsKey)
    }

    override func tearDown() {
        if let saved {
            UserDefaults.standard.set(saved, forKey: VNCBackendChoice.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: VNCBackendChoice.defaultsKey)
        }
        super.tearDown()
    }

    private func backendOfANewMonitor() -> String {
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()))
        let server = Server(name: "factory", host: "127.0.0.1", port: 1, username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none)
        let session = manager.open(server: server)
        defer { manager.close(session) }
        return session.frameTelemetry.report().backend
    }

    func testTheFactoryBuildsTheBackendTheSettingNames() {
        UserDefaults.standard.removeObject(forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(backendOfANewMonitor(), "royalvnc", "nothing chosen: RoyalVNC")
        UserDefaults.standard.set("plusrfb", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(backendOfANewMonitor(), "plusrfb")
        UserDefaults.standard.set("royalvnc", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(backendOfANewMonitor(), "royalvnc")
    }
}
#endif
