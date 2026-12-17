#if MESHYY
import XCTest
import RemoteCore
@testable import aPlusTerminal

/// The beta-only switch between RoyalVNC and PlusRFB (Settings → Diagnostics
/// → Monitor VNC backend). Nothing here opens a connection: a backend is
/// built and looked at, never connected.
@MainActor
final class VNCBackendChoiceTests: XCTestCase {
    private let suiteName = "VNCBackendChoiceTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testRoyalVNCUnlessPlusRFBIsStored() {
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC, "nothing stored: the shipping backend")
        defaults.set("plusrfb", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .plusRFB)
        defaults.set("royalvnc", forKey: VNCBackendChoice.defaultsKey)
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC)
        // A value this build does not know, from a later build or a typo.
        for unknown in ["PlusRFB", "plusard", "", "tigervnc"] {
            defaults.set(unknown, forKey: VNCBackendChoice.defaultsKey)
            XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC, "\"\(unknown)\" is not a backend")
        }
    }

    /// The setting writes the key the Monitor's factory reads.
    func testTheSettingWritesWhatTheFactoryReads() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.vncBackend, .royalVNC, "the default")
        settings.vncBackend = .plusRFB
        XCTAssertEqual(defaults.string(forKey: VNCBackendChoice.defaultsKey), "plusrfb")
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .plusRFB)
        XCTAssertEqual(AppSettings(defaults: defaults).vncBackend, .plusRFB, "the next launch reads it back")
        settings.vncBackend = .royalVNC
        XCTAssertEqual(VNCBackendChoice.stored(in: defaults), .royalVNC)
    }

    func testThePickersLabels() {
        XCTAssertEqual(VNCBackendChoice.allCases, [.royalVNC, .plusRFB], "RoyalVNC first: the default")
        XCTAssertEqual(VNCBackendChoice.royalVNC.label, "RoyalVNC (shipping)")
        XCTAssertEqual(VNCBackendChoice.plusRFB.label, "PlusRFB (ours, new)")
    }

    /// Each choice builds its own client, with the monitor's address and
    /// Quality. The tests do not import PlusRFB: the type is checked by name
    /// and its configuration read by reflection.
    func testEachChoiceBuildsItsOwnBackendForTheMonitor() throws {
        let server = Server(name: "studio", host: "127.0.0.1", port: 5975, username: "", kind: .vncMonitor,
                            vncAuthMethod: VNCAuthMethod.none, vncQuality: .fast)

        let ours = VNCBackendChoice.plusRFB.makeBackend(for: server)
        XCTAssertEqual(String(describing: type(of: ours)), "PlusRFBBackend")
        let configuration = try XCTUnwrap(Mirror(reflecting: ours).descendant("configuration"),
                                          "PlusRFBBackend keeps its configuration")
        XCTAssertEqual(Mirror(reflecting: configuration).descendant("host") as? String, "127.0.0.1")
        XCTAssertEqual(Mirror(reflecting: configuration).descendant("port") as? Int, 5975)
        let quality = try XCTUnwrap(Mirror(reflecting: configuration).descendant("quality"))
        XCTAssertEqual(String(describing: quality), "fast")

        let shipping = VNCBackendChoice.royalVNC.makeBackend(for: server)
        XCTAssertTrue(shipping is RoyalVNCConnectionAdapter)
    }

    func testEveryQualityKeepsItsNameInPlusRFB() {
        for quality in VNCQuality.allCases {
            XCTAssertEqual(String(describing: quality.plusRFBQuality), quality.rawValue)
        }
    }
}
#endif
