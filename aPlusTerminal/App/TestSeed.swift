#if DEBUG
import Foundation
import SwiftUI

/// DEBUG-only launch seeding for live UI tests: lets the test harness inject
/// a server entry and SSH key via launch environment, so XCUITests can drive
/// a real SSH session without scripting the onboarding UI. Compiled out of
/// release builds entirely.
enum TestSeed {
    /// The process has the unit tests in it. The one that a UI test drives
    /// has not: there the tests are in a program of their own.
    static let isHostOfUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    struct SeedServer: Decodable {
        let name: String
        let host: String
        let port: Int
        let username: String
        /// VNC seeds only: the monitor's Quality ("sharp", "balanced" or
        /// "fast"), so a perf run can pick a preset. Omitted = Balanced, also
        /// for a monitor an earlier run seeded with another one.
        let quality: VNCQuality?
        /// VNC seeds only: how the monitor signs in ("ard", "vncPassword" or
        /// "none"), which is also what its input defaults follow, so a test
        /// can seed a PC-style monitor. Omitted = the Mac login, also for a
        /// monitor an earlier run seeded with another one. A host with a VNC
        /// password needs "vncPassword": the Mac login's password is never
        /// sent for one.
        let auth: VNCAuthMethod?
        /// VNC seeds only: the monitor's pointer mode ("trackpad" or
        /// "touch"). Omitted = the default for how the monitor signs in
        /// (Trackpad for the Mac login, Touch otherwise), also for a monitor
        /// an earlier run left in another one.
        let pointer: VNCPointerMode?
        #if MESHYY
        /// VNC seeds only, beta builds: true only against our test server
        /// (`scripts/vnc-perf`), whose picture carries a frame marker. The
        /// monitor's telemetry then counts the distinct frames of the
        /// server's animation that reach the screen (`serverFramesPerSec`).
        /// Omitted = off.
        let frameMarker: Bool?
        #endif
    }

    /// VNC live QA: seed a monitor server (credentials via env, Keychain-
    /// backed like production), auto-open it, and optionally auto-enable
    /// Control and inject one tap — the headless end-to-end loop that lets
    /// the harness SEE the cursor overlay and verify input against a real
    /// host before anything ships.
    @MainActor
    static func applyVNCIfRequested(servers: ServerStore, passwords: PasswordStore, vncManager: VNCMonitorManager,
                                    settings: AppSettings) {
        let env = ProcessInfo.processInfo.environment
        guard let json = env["APLUSTERMINAL_TEST_VNC_SERVER"] else { return }
        let seed: SeedServer
        switch decodeVNCSeed(json) {
        case .success(let decoded):
            seed = decoded
        case .failure(let error):
            print("TESTSEED: vnc seed not used, it does not decode: \(error)")
            return
        }
        var server = servers.servers.first(where: { $0.name == seed.name && $0.kind == .vncMonitor })
            ?? Server(name: seed.name, host: seed.host, port: seed.port, username: seed.username,
                      kind: .vncMonitor)
        server.vncAuthMethod = seed.auth ?? .ard
        // The kind follows the seeded method, also for a monitor an earlier
        // run or the form saved as another kind.
        server.vncHostKind = nil
        server.vncQuality = seed.quality
        server.vncPointerMode = seed.pointer
        // The credential is read from a file inside this app's own container,
        // not from the environment. `xcodebuild` echoes every build setting it
        // is given into the build log — command-line AND xcconfig alike
        // (verified with a canary, 2026-07-28) — and the scheme forwards those
        // settings as environment variables, so a real Screen Sharing password
        // handed over that way ends up in logs and transcripts. Only the file
        // NAME crosses that boundary; the host writes the file straight into
        // the container with `simctl get_app_container`.
        if let password = vncPasswordFromContainer(env: env) ?? env["APLUSTERMINAL_TEST_VNC_PASSWORD"],
           !password.isEmpty {
            let ref = server.passwordRef ?? UUID()
            try? passwords.setPassword(password, for: ref)
            server.passwordRef = ref
        }
        // Link the seeded SSH server as the cursor bridge (harness verifies
        // the physical-pointer overlay end to end).
        if env["APLUSTERMINAL_TEST_VNC_LINK_SSH"] == "1",
           let sshSeed = servers.servers.first(where: { $0.kind == .ssh }) {
            server.cursorBridgeSSHServerID = sshSeed.id
        }
        if servers.server(for: server.id) == nil {
            servers.add(server)
        } else {
            servers.update(server)
        }
        print("TESTSEED: vnc monitor seeded, quality \(server.effectiveVNCQuality.rawValue)")
        #if MESHYY
        // A seeded monitor always runs the client every monitor has, also
        // when an earlier run left another one chosen for a Mac.
        settings.vncMacBackend = .sameAsOthers
        let readsFrameMarker = seed.frameMarker == true
        #endif
        guard let openMS = env["APLUSTERMINAL_TEST_VNC_AUTOOPEN_MS"].flatMap(UInt64.init) else { return }
        let seededServer = server
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: openMS * 1_000_000)
            let session = vncManager.open(server: seededServer)
            #if MESHYY
            // Before the first frame: the connection has only just started.
            session.frameTelemetry.readsFrameMarker = readsFrameMarker
            #endif
            print("TESTSEED: vnc monitor opened")
            // "x,y,delayMs" — enable Control and tap once.
            if let tap = env["APLUSTERMINAL_TEST_VNC_AUTOTAP"] {
                let parts = tap.split(separator: ",").compactMap { Double($0) }
                guard parts.count == 3 else { return }
                try? await Task.sleep(nanoseconds: UInt64(parts[2]) * 1_000_000)
                session.setControlEnabled(true)
                session.sendTap(at: CGPoint(x: parts[0], y: parts[1]))
                print("TESTSEED: vnc autotap sent at \(parts[0]),\(parts[1])")
            }
        }
    }

    /// The VNC seed from its launch variable's JSON. One that does not decode
    /// (a field of the wrong type) fails with the decoder's reason, which
    /// names the field; the caller prints it, so a run that then finds no
    /// monitor has the cause in its log. A `backend` field fails too: there is
    /// one VNC client now, and a run that asks for another one must not print
    /// numbers under that name.
    static func decodeVNCSeed(_ json: String) -> Result<SeedServer, any Error> {
        Result {
            let data = Data(json.utf8)
            if let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any], fields["backend"] != nil {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: [], debugDescription: "backend: there is no choice of VNC client any more"))
            }
            return try JSONDecoder().decode(SeedServer.self, from: data)
        }
    }

    /// Reads the seeded VNC password out of a file in the app's Documents
    /// directory. Returns nil when the harness did not ask for one, which is
    /// every normal run.
    private static func vncPasswordFromContainer(env: [String: String]) -> String? {
        guard let name = env["APLUSTERMINAL_TEST_VNC_PASSWORD_FILE"], !name.isEmpty else { return nil }
        // A bare file name only — never a caller-supplied absolute path.
        guard !name.contains("/") else { return nil }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let contents = try? String(contentsOf: documents.appendingPathComponent(name), encoding: .utf8)
        else { return nil }
        return contents.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Custom agents

    /// Agents UI tests: reset and/or seed the user profiles file and an icon.
    /// Runs in `APlusTerminalApp.init` BEFORE `ProfileStore()` loads, so the
    /// store reads the seeded state like any normal launch would.
    ///
    /// - `APLUSTERMINAL_TEST_RESET_AGENTS=1`: delete the user profiles file
    ///   and every user icon (built-in overrides included).
    /// - `APLUSTERMINAL_TEST_AGENT_PROFILES`: bundle JSON written verbatim as
    ///   the user profiles file.
    /// - `APLUSTERMINAL_TEST_AGENT_ICON_ID` plus either
    ///   `APLUSTERMINAL_TEST_AGENT_ICON_FILE` (a bare file name in this app's
    ///   Documents, placed with `simctl get_app_container`, like the VNC
    ///   password) or `APLUSTERMINAL_TEST_AGENT_ICON_BASE64`: stored through
    ///   `CustomAgentIconStore.save`, the same crop path a picked image takes.
    ///
    /// Empty values count as unset: the scheme forwards these as
    /// `$(SETTING)`, which expands to "" when the runner didn't pass one.
    ///
    /// `APLUSTERMINAL_TEST_SEED_NONCE`: echoed back through `TestSeedMarker`
    /// once every requested step above succeeded, so a UI test can PROVE this
    /// launch applied its seed. Without that proof a launch that arrived
    /// without its environment (seen on the simulator: the app came up with
    /// none of the test's variables) ran on whatever an earlier run left on
    /// disk, and a test could pass or fail for the wrong reason.
    static func prepareAgentsIfRequested() {
        let env = ProcessInfo.processInfo.environment
        let fileURL = ProfileStore.defaultUserFileURL()
        var succeeded = true
        defer {
            if let nonce = env["APLUSTERMINAL_TEST_SEED_NONCE"], !nonce.isEmpty {
                agentSeedProof = succeeded ? nonce : "failed-\(nonce)"
            }
        }
        if env["APLUSTERMINAL_TEST_RESET_AGENTS"] == "1" {
            try? FileManager.default.removeItem(at: fileURL)
            CustomAgentIconStore.removeAllForTesting()
            print("TESTSEED: agents reset")
        }
        if let json = env["APLUSTERMINAL_TEST_AGENT_PROFILES"], !json.isEmpty {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(json.utf8).write(to: fileURL, options: .atomic)
                print("TESTSEED: agent profiles seeded")
            } catch {
                succeeded = false
                print("TESTSEED: agent profiles seed failed \(error)")
            }
        }
        if let id = env["APLUSTERMINAL_TEST_AGENT_ICON_ID"], !id.isEmpty {
            let data = fileFromContainer(named: env["APLUSTERMINAL_TEST_AGENT_ICON_FILE"])
                ?? env["APLUSTERMINAL_TEST_AGENT_ICON_BASE64"].flatMap { Data(base64Encoded: $0) }
            if let data, CustomAgentIconStore.save(data, for: id) {
                print("TESTSEED: agent icon seeded for \(id)")
            } else {
                succeeded = false
                print("TESTSEED: agent icon seed failed for \(id)")
            }
        }
    }

    /// The nonce `prepareAgentsIfRequested` applied this launch ("failed-"
    /// prefixed when a step failed); nil when none was requested.
    private(set) static var agentSeedProof: String?

    /// True when the Agents screen should offer its "Import Test File" row.
    static var agentImportTestFileRequested: Bool {
        !(ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_IMPORT_AGENTS_JSON"] ?? "").isEmpty
    }

    /// Writes `APLUSTERMINAL_TEST_IMPORT_AGENTS_JSON` to a file and hands back
    /// its URL, shaped like a fileImporter result — so a UI test drives the
    /// exact import completion path (malformed JSON included) without the
    /// system document picker, which XCUITest can't reliably drive.
    static func agentImportTestFile() -> Result<URL, Error> {
        let json = ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_IMPORT_AGENTS_JSON"] ?? ""
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-import-test.json")
        do {
            try Data(json.utf8).write(to: url, options: .atomic)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    /// A bare file name in this app's Documents directory, read as data.
    private static func fileFromContainer(named name: String?) -> Data? {
        guard let name, !name.isEmpty, !name.contains("/"),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return nil }
        return try? Data(contentsOf: documents.appendingPathComponent(name))
    }

    // MARK: - iPhone Duo laptop mode

    /// `APLUSTERMINAL_TEST_DUO_FOLD=laptop|book|flat`: the fold observer
    /// reports that posture, with a fabricated 40 pt band across the middle
    /// of the window (horizontal for laptop, vertical for book), so the
    /// laptop layout can be driven and screenshotted on any simulator: iOS 26,
    /// a non-Duo iPhone, a build without DUO_SDK. nil (no override) when the
    /// variable is unset, empty or unknown.
    static func duoFold(in window: CGRect, contentTop: CGFloat) -> DuoFold? {
        guard let posture = duoFoldOverride else { return nil }
        // Through the same classification a real reading takes.
        return DuoFold.reading(regions: fabricatedBand(for: posture, in: window).map { [$0] } ?? [],
                               localOrigin: .zero, window: window, contentTop: contentTop)
    }

    /// The seam's division for `posture`, in the window's coordinates.
    static func fabricatedBand(for posture: DuoPosture, in window: CGRect) -> CGRect? {
        let thickness = fabricatedBandThickness
        switch posture {
        case .flat:
            return nil
        case .laptop:
            return CGRect(x: window.minX, y: window.midY - thickness / 2, width: window.width, height: thickness)
        case .book:
            return CGRect(x: window.midX - thickness / 2, y: window.minY, width: thickness, height: window.height)
        }
    }

    /// The band the seam fabricates. Apple documents no division thickness;
    /// the iPhone Duo simulator (iOS 27.2) reports 40 pt across the middle
    /// of the inner panel in the laptop pose, 20 pt of margin each side.
    static let fabricatedBandThickness: CGFloat = 40

    private static let duoFoldOverride: DuoPosture? =
        ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_DUO_FOLD"].flatMap(DuoPosture.init(rawValue:))

    /// `APLUSTERMINAL_TEST_HARDWARE_KEYBOARD=1`: report a hardware keyboard
    /// as connected, so laptop mode's key palette shows on a simulator.
    static let forcesHardwareKeyboard =
        ProcessInfo.processInfo.environment["APLUSTERMINAL_TEST_HARDWARE_KEYBOARD"] == "1"

    @MainActor
    static func applyIfRequested(servers: ServerStore, keys: KeyStore, router: DeepLinkRouter, settings: AppSettings? = nil) {
        let env = ProcessInfo.processInfo.environment
        // Pop-out live QA: enable the beta toggles from the environment so a
        // headless harness (devicectl launch, no UI driving) can exercise
        // the system auto-pop-out path end to end.
        if env["APLUSTERMINAL_TEST_ENABLE_POPOUT"] == "1", let settings {
            settings.popOutSessions = true
            settings.autoPopOutOnAppSwitch = true
            print("TESTSEED: pop-out toggles enabled")
        }
        // Preview console capture is opt-in in Settings; a headless harness
        // needs to be able to turn it on without driving the UI.
        if env["APLUSTERMINAL_TEST_ENABLE_PREVIEW_CONSOLE"] == "1", let settings {
            settings.previewConsoleCapture = true
            print("TESTSEED: preview console capture enabled")
        }
        #if MESHYY
        // VNC perf live QA (VNCPerfLiveUITests): the Monitor telemetry
        // overlay is a beta-only Diagnostics toggle; the harness reads its
        // numbers from the overlay, so it has to be on from launch.
        //
        // Two-way on purpose: the setting persists, and the simulator's app
        // container outlives a test run. "1" switches the overlay on, any
        // other value switches it off, so a launch that must not show it
        // (VNCScreenshotUITests, the App Store capture of the Monitor) passes
        // "0" and is not at the mercy of an earlier perf run. A launch that
        // does not set the variable leaves the user's setting alone.
        if let flag = env["APLUSTERMINAL_TEST_VNC_TELEMETRY"], let settings {
            settings.vncTelemetryOverlay = (flag == "1")
            print("TESTSEED: monitor telemetry overlay \(flag == "1" ? "enabled" : "disabled")")
        }
        #endif
        guard let json = env["APLUSTERMINAL_TEST_SERVER"],
              let pemBase64 = env["APLUSTERMINAL_TEST_PRIVATE_KEY"],
              let pemData = Data(base64Encoded: pemBase64),
              let pem = String(data: pemData, encoding: .utf8),
              let seed = try? JSONDecoder().decode(SeedServer.self, from: Data(json.utf8)) else {
            print("TESTSEED: guard 1 failed")
            return
        }
        // Seed only when the server is absent — but fall through either way so
        // the connect trigger below schedules whether the server was inserted
        // this launch or survived from a previous run.
        if servers.servers.contains(where: { $0.name == seed.name }) {
            print("TESTSEED: already seeded")
        } else {
            // Reuse an existing seeded key rather than importing a duplicate: the
            // server could have been deleted while the "uitest" key persisted, and
            // re-importing every launch would accumulate orphaned keys.
            let keyID: UUID
            if let existing = keys.keys.first(where: { $0.name == "uitest" }) {
                keyID = existing.id
            } else {
                do {
                    keyID = try keys.importKey(named: "uitest", openSSHPrivateKey: pem).id
                } catch {
                    print("TESTSEED: import failed \(error)")
                    return
                }
            }
            servers.add(Server(name: seed.name, host: seed.host, port: seed.port, username: seed.username, keyID: keyID))
            print("TESTSEED: seeded ok")
        }

        // UI-test hook: after a delay, fire the same router request an App
        // Intent or aplusterminal://connect deep link produces — the exact
        // production path (connectServerID → onChange → consume), so tests
        // can reproduce deep-link-while-on-Settings without Shortcuts/APNs.
        if let msString = env["APLUSTERMINAL_TEST_CONNECT_AFTER_MS"], let ms = UInt64(msString),
           let seeded = servers.servers.first(where: { $0.name == seed.name }) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: ms * 1_000_000)
                print("TESTSEED: firing connect request for \(seeded.name)")
                router.requestConnect(toServer: seeded.id)
            }
        }
    }
}

/// Invisible, untappable proof for UI tests that this launch applied its
/// agents seed: a 1pt, nearly transparent label carrying the nonce, present
/// only when a test asked for one. Overlaid on the root view, so it is in the
/// accessibility tree whatever screen the app opens on.
struct TestSeedMarker: View {
    var body: some View {
        if let proof = TestSeed.agentSeedProof {
            Text(proof)
                .font(.system(size: 1))
                .opacity(0.02)
                .allowsHitTesting(false)
                .accessibilityIdentifier("testSeed.agents")
        }
    }
}
#endif
