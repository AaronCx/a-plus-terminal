import CoreGraphics
import RemoteCore
import XCTest
@testable import aPlusTerminal

/// LIVE: the Monitor session's input half against a real VNC server. Keys,
/// clicks and wheel steps go through `VNCMonitorSession`, the remote
/// keyboard, a real backend (RoyalVNC's adapter, or PlusRFB when the seed
/// says `"backend":"plusrfb"`) and a TCP connection to the key
/// recorder (`scripts/vnc-perf`, role `keys`), and the test then asks the
/// recorder what an X program on the host received and what is still down.
/// The host is our own container on this machine's loopback; nothing here
/// says anything about a Mac, about Windows or about a device.
///
/// Skipped unless `APLUSTERMINAL_LIVE_QA=1` and a seed with the recorder's
/// control port are given; CI never runs it. Once opted in, a server that
/// does not answer is a failure, not a skip. App-hosted, so the scheme
/// forwards the settings into the host app (pass them unprefixed):
///
///     scripts/vnc-perf/serve.sh start --role keys --name aplus-vnc-keys --port 5902 --geometry 1280x800
///     xcodebuild test ... -only-testing:aPlusTerminalTests/RemoteKeysLiveTests \
///       APLUSTERMINAL_LIVE_QA=1 \
///       APLUSTERMINAL_TEST_VNC_SERVER='{"name":"keys-5902","host":"127.0.0.1","port":5902,"username":"","keysControlPort":6902}'
///     scripts/vnc-perf/serve.sh stop --name aplus-vnc-keys
///
/// Start a fresh instance for each run: the server keeps the keys it adds to
/// its key map for characters its layout lacks, and has room for about
/// twenty. Two more keys of the seed are optional. `netemPort` and
/// `netemControlPort` name a second instance started with
/// `--netem 'delay 50ms'`, for scenario L15, which is skipped without them.
/// `recordsFolder` is a folder on this Mac into which each scenario writes
/// the recorder's record (`<scenario>.jsonl`).
///
/// Each test is one scenario, L1 to L20 by its name; L18 to L20, the laptop
/// pose's drawn keyboard, are at the end of the file. `sync` says how a test
/// knows that the server has everything it sent.
@MainActor
final class RemoteKeysLiveTests: XCTestCase {
    // MARK: The seed and the instances

    private struct Seed: Decodable {
        let host: String
        let port: Int
        let keysControlPort: Int?
        let netemPort: Int?
        let netemControlPort: Int?
        let recordsFolder: String?
        /// "royalvnc" (the default) or "plusrfb": the backend every monitor
        /// of the run connects with.
        let backend: String?
    }

    /// One instance of the test server: where its VNC port is, and its
    /// recorder.
    private struct Instance {
        let host: String
        let port: Int
        let recorder: KeyRecorderClient
    }

    /// One monitor open on an instance.
    private struct Host {
        let instance: Instance
        let manager: VNCMonitorManager
        let session: VNCMonitorSession
    }

    private struct Timeout: Error, CustomStringConvertible {
        let description: String
    }

    private var seed: Seed!
    private var opened: [Host] = []
    private var handClock: TestInputClock?
    private var sentinels = 0

    private var main: Instance {
        Instance(host: seed.host, port: seed.port, recorder: KeyRecorderClient(port: seed.keysControlPort ?? 0))
    }

    override func setUp() async throws {
        try await super.setUp()
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["APLUSTERMINAL_LIVE_QA"] == "1", "live QA disabled (set APLUSTERMINAL_LIVE_QA=1)")
        let json = env["APLUSTERMINAL_TEST_VNC_SERVER"] ?? ""
        try XCTSkipUnless(!json.isEmpty, "no VNC host seeded")
        let seed = try JSONDecoder().decode(Seed.self, from: Data(json.utf8))
        try XCTSkipUnless(seed.keysControlPort != nil,
                          "the seeded VNC host has no key recorder (no keysControlPort in the seed)")
        self.seed = seed
    }

    override func tearDown() async throws {
        // Whatever a failed scenario left down is let go while the
        // connection can still carry it, then every monitor is closed.
        var released = false
        for host in opened where host.session.state == .connected {
            released = host.session.releaseAllInput() || released
        }
        if released {
            try? await Task.sleep(for: .milliseconds(200))
        }
        for host in opened where host.session.state != .closed {
            host.manager.close(host.session)
        }
        opened = []
        handClock?.cancelSleeps()
        handClock = nil
        try await super.tearDown()
    }

    // MARK: What the recorder says

    /// One entry of the recorder's record.
    private struct Entry {
        let kind: String
        let name: String?
        let keysym: UInt32?
        let text: String
        let button: Int?
        let state: Int
        let raw: [String: Any]

        init(_ object: [String: Any]) {
            kind = object["ev"] as? String ?? ""
            name = object["name"] as? String
            keysym = (object["keysym"] as? String).flatMap { UInt32($0.dropFirst(2), radix: 16) }
            text = object["text"] as? String ?? ""
            button = object["button"] as? Int
            state = object["state"] as? Int ?? 0
            raw = object
        }

        var isKey: Bool { kind == "KeyPress" || kind == "KeyRelease" }
        var isButton: Bool { kind == "ButtonPress" || kind == "ButtonRelease" }
        var isDown: Bool { kind == "KeyPress" || kind == "ButtonPress" }

        /// `Shift_L↓`, `H↑`, `B1↓`: a key by the name the host's X library
        /// gives it (its number when it has none), a button by its number.
        var label: String {
            let arrow = isDown ? "↓" : "↑"
            if let button { return "B\(button)\(arrow)" }
            return (name ?? keysym.map { "0x" + String($0, radix: 16) } ?? "?") + arrow
        }
    }

    /// What is down on the host now, as the X server reports it.
    private struct Down {
        let keys: [String]
        let buttons: [Int]
        let lock: Bool
        let pointer: CGPoint
        let events: Int
        let raw: [String: Any]

        var isClean: Bool { keys.isEmpty && buttons.isEmpty && !lock }
    }

    private func down(_ instance: Instance) throws -> Down {
        let object = try XCTUnwrap(try instance.recorder.send("STATE").last)
        let pointer = object["pointer"] as? [String: Any] ?? [:]
        let codes = object["keys_down"] as? [Int] ?? []
        let names = object["key_names"] as? [Any] ?? []
        return Down(
            keys: codes.indices.map { index in
                (index < names.count ? names[index] as? String : nil) ?? "keycode \(codes[index])"
            },
            buttons: pointer["buttons"] as? [Int] ?? [],
            lock: object["lock"] as? Bool ?? false,
            pointer: CGPoint(x: pointer["x"] as? Int ?? -1, y: pointer["y"] as? Int ?? -1),
            events: object["events"] as? Int ?? 0,
            raw: object
        )
    }

    private func line(_ events: [Entry]) -> String {
        events.map(\.label).joined(separator: " ")
    }

    /// What an X program typed: the texts of the key presses, joined.
    private func typed(_ events: [Entry]) -> String {
        events.filter { $0.kind == "KeyPress" }.map(\.text).joined()
    }

    // MARK: Driving a scenario

    private func wait(
        _ what: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line,
        until condition: () throws -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while try !condition() {
            guard Date() < deadline else {
                XCTFail("timed out after \(timeout) s waiting for \(what)", file: file, line: line)
                throw Timeout(description: "timed out waiting for \(what)")
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Opens a monitor on the instance with the real adapter, waits until it
    /// is connected and has a screen, and switches Control on. `prime` taps
    /// the left Shift once: the very first key a freshly started server
    /// gets arrives with no keysym when its layout lacks it, and any key
    /// event before it cures that (the recorder's README).
    private func open(
        _ instance: Instance, commandSendsControl: Bool = false, clock: VNCInputClock = .system, prime: Bool = true
    ) async throws -> Host {
        let choice = try XCTUnwrap(VNCBackendChoice(rawValue: seed.backend ?? "royalvnc"),
                                   "the seed's backend is \(seed.backend ?? "") and not royalvnc or plusrfb")
        let manager = VNCMonitorManager(passwords: PasswordStore(secrets: InMemorySecretStore()),
                                        makeConnection: { choice.makeBackend(for: $0) }, inputClock: clock)
        let server = Server(name: "keys-live", host: instance.host, port: instance.port, username: "",
                            kind: .vncMonitor, vncAuthMethod: VNCAuthMethod.none,
                            vncCommandSendsControl: commandSendsControl)
        let session = manager.open(server: server)
        let host = Host(instance: instance, manager: manager, session: session)
        opened.append(host)
        try await wait("the monitor to connect to \(instance.host):\(instance.port)") {
            session.state == .connected && session.framebufferSize.width > 0
        }
        session.setControlEnabled(true)
        if prime {
            let shift = RemoteKeyPress(source: .hardware, usage: 0xE1, modifiers: [.shift])
            session.keyDown(shift)
            session.keyUp(shift.id)
            try await sync(host)
        }
        return host
    }

    /// Starts a scenario: an empty record, a host with nothing down, and a
    /// monitor open on it.
    private func begin(
        _ id: String, on instance: Instance, commandSendsControl: Bool = false, clock: VNCInputClock = .system
    ) async throws -> Host {
        try instance.recorder.send("RESET")
        let before = try down(instance)
        XCTAssertTrue(before.isClean, """
            \(id): the host does not start clean (keys \(before.keys), buttons \(before.buttons), \
            lock \(before.lock)): an earlier scenario left it so. Start a fresh instance.
            """)
        try instance.recorder.send("MARK \(id) begins")
        return try await open(instance, commandSendsControl: commandSendsControl, clock: clock)
    }

    /// Waits until the server has handled everything the session has sent.
    ///
    /// The server handles one client's messages in order. So after the text
    /// is typed out, one more pointer move goes to a position nothing else
    /// uses, and the wait is for the server's pointer to be there. When the
    /// session cannot send (Control is off, the monitor is closed), the wait
    /// is for the record to stop growing.
    private func sync(_ host: Host, timeout: TimeInterval = 30) async throws {
        let session = host.session
        try await wait("the text to be typed out", timeout: timeout) { session.pendingTextCount == 0 }
        guard session.controlEnabled, session.state == .connected else {
            var last = -1
            var quiet = 0
            try await wait("the record to settle", timeout: timeout) {
                let count = try self.down(host.instance).events
                quiet = count == last ? quiet + 1 : 0
                last = count
                return quiet >= 12
            }
            return
        }
        var point = CGPoint.zero
        let now = try down(host.instance).pointer
        repeat {
            sentinels += 1
            point = CGPoint(x: 2 + sentinels % 1000, y: 2)
        } while point == now
        session.sendPointer(.move, at: point)
        try await wait("the server to handle what was sent", timeout: timeout) {
            try self.down(host.instance).pointer == point
        }
    }

    /// One step: marks the record, runs `body`, waits for the server, and
    /// returns the key and button events that arrived since the mark, in
    /// order. Pointer motion is left out.
    private func record(_ step: String, on host: Host, _ body: () async throws -> Void) async throws -> [Entry] {
        try host.instance.recorder.send("MARK \(step)")
        try await body()
        try await sync(host)
        let all = try host.instance.recorder.send("DUMP").dropLast().map(Entry.init)
        let mark = try XCTUnwrap(all.lastIndex { $0.kind == "Mark" && $0.text == step }, "the mark is gone")
        return all[(mark + 1)...].filter { $0.isKey || $0.isButton }
    }

    /// Ends a scenario: nothing is down on the host and the lock bit is
    /// clear, and the whole record goes to the records folder when the seed
    /// names one.
    private func finish(_ id: String, _ host: Host, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await sync(host)
        let after = try down(host.instance)
        XCTAssertEqual(after.keys, [], "\(id): keys are still down on the host", file: file, line: line)
        XCTAssertEqual(after.buttons, [], "\(id): buttons are still down on the host", file: file, line: line)
        XCTAssertFalse(after.lock, "\(id): the host's lock bit is set", file: file, line: line)
        try save(id, host.instance, after)
    }

    private func save(_ id: String, _ instance: Instance, _ state: Down) throws {
        guard let folder = seed.recordsFolder, !folder.isEmpty else { return }
        var lines = try instance.recorder.send("DUMP").map { object in
            String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        }
        lines.append(String(decoding: try JSONSerialization.data(withJSONObject: ["state_at_end": state.raw],
                                                                 options: [.sortedKeys]), as: UTF8.self))
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(id).jsonl")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }

    private func lock(_ modifier: RemoteModifier, on session: VNCMonitorSession) {
        // Two taps at once: inside the double-tap window on any clock.
        session.tapModifier(modifier)
        session.tapModifier(modifier)
        XCTAssertEqual(session.modifierStates[modifier], .locked)
    }

    // MARK: L1, text

    func testL01HelloWorldArrivesAsItsThirtyTwoEvents() async throws {
        try await helloWorld("L1", on: main)
    }

    private func helloWorld(_ id: String, on instance: Instance) async throws {
        let host = try await begin(id, on: instance)
        let events = try await record("Hello, World!", on: host) {
            host.session.typeText("Hello, World!")
        }
        XCTAssertEqual(line(events), """
            Shift_L↓ H↓ H↑ Shift_L↑ e↓ e↑ l↓ l↑ l↓ l↑ o↓ o↑ comma↓ comma↑ space↓ space↑ \
            Shift_L↓ W↓ W↑ Shift_L↑ o↓ o↑ r↓ r↑ l↓ l↑ d↓ d↑ Shift_L↓ exclam↓ exclam↑ Shift_L↑
            """, "exactly what was sent: no key of the server's own, no Caps Lock")
        XCTAssertEqual(events.count, 32)
        XCTAssertEqual(typed(events), "Hello, World!")
        try await finish(id, host)
    }

    // MARK: L2, every named key

    func testL02EveryNamedKeyArrivesUnderItsOwnNumber() async throws {
        let host = try await begin("L2", on: main)
        let named: [(key: RemoteNamedKey, keysym: UInt32)] = [
            (.escape, 0xFF1B), (.tab, 0xFF09), (.return, 0xFF0D), (.backspace, 0xFF08), (.forwardDelete, 0xFFFF),
            (.insert, 0xFF63), (.home, 0xFF50), (.end, 0xFF57), (.pageUp, 0xFF55), (.pageDown, 0xFF56),
            (.leftArrow, 0xFF51), (.upArrow, 0xFF52), (.rightArrow, 0xFF53), (.downArrow, 0xFF54),
            (.f1, 0xFFBE), (.f2, 0xFFBF), (.f3, 0xFFC0), (.f4, 0xFFC1), (.f5, 0xFFC2), (.f6, 0xFFC3),
            (.f7, 0xFFC4), (.f8, 0xFFC5), (.f9, 0xFFC6), (.f10, 0xFFC7), (.f11, 0xFFC8), (.f12, 0xFFC9),
        ]
        XCTAssertEqual(Set(named.map(\.key)), Set(RemoteNamedKey.allCases), "a named key is missing from this list")

        func assertOnePressAndRelease(_ events: [Entry], of keysym: UInt32, _ what: String) {
            XCTAssertEqual(events.map(\.kind), ["KeyPress", "KeyRelease"], what)
            XCTAssertEqual(events.map(\.keysym), [keysym, keysym], "\(what): not the number that was sent")
            print("L2 \(what): sent 0x\(String(keysym, radix: 16)), the host calls it \(events.first?.name ?? "nothing")")
        }

        for (key, keysym) in named {
            let events = try await record(key.rawValue, on: host) {
                host.session.tapKey(.named(key))
            }
            assertOnePressAndRelease(events, of: keysym, key.rawValue)
        }

        // The modifier keys, each as a hardware key pressed alone. The last
        // two are the two Super values, the left and the right Command key.
        let modifiers: [(usage: Int, flag: RemoteModifierFlags, keysym: UInt32)] = [
            (0xE1, .shift, 0xFFE1), (0xE5, .shift, 0xFFE2), (0xE0, .control, 0xFFE3), (0xE4, .control, 0xFFE4),
            (0xE2, .option, 0xFFE9), (0xE6, .option, 0xFFEA), (0xE3, .command, 0xFFEB), (0xE7, .command, 0xFFEC),
        ]
        for (usage, flag, keysym) in modifiers {
            let press = RemoteKeyPress(source: .hardware, usage: usage, modifiers: flag)
            let events = try await record("modifier key \(usage)", on: host) {
                host.session.keyDown(press)
                host.session.keyUp(press.id)
            }
            assertOnePressAndRelease(events, of: keysym, "modifier key \(usage)")
        }

        // Tab under Shift: the one key the host names by a rule of its own.
        let shift = RemoteKeyPress(source: .hardware, usage: 0xE1, modifiers: [.shift])
        let backTab = try await record("Tab under Shift", on: host) {
            host.session.keyDown(shift)
            host.session.tapKey(.named(.tab))
            host.session.keyUp(shift.id)
        }
        XCTAssertEqual(line(backTab), "Shift_L↓ ISO_Left_Tab↓ ISO_Left_Tab↑ Shift_L↑")
        try await finish("L2", host)
    }

    // MARK: L3 to L5, modifiers of the key bar

    func testL03AnArmedCommandWrapsOneCharacter() async throws {
        let host = try await begin("L3", on: main)
        let events = try await record("armed Command, then c", on: host) {
            host.session.tapModifier(.command)
            host.session.typeText("c")
        }
        XCTAssertEqual(line(events), "Super_L↓ c↓ c↑ Super_L↑")
        XCTAssertEqual(events.first { $0.name == "c" }?.keysym, 0x63, "a small c, never the capital")
        XCTAssertEqual(host.session.modifierStates, [:], "used up")
        try await finish("L3", host)
    }

    func testL04AClickCarriesALockedCommand() async throws {
        try await lockedCommandAndAClick("L4", on: main, commandSendsControl: false)
    }

    private func lockedCommandAndAClick(_ id: String, on instance: Instance, commandSendsControl: Bool) async throws {
        let host = try await begin(id, on: instance, commandSendsControl: commandSendsControl)
        let modifier = commandSendsControl ? "Control_L" : "Super_L"
        // Which bit of an event's state the modifier is, is learned and not
        // assumed: pressed alone, its own release carries it.
        let alone = try await record("the modifier alone", on: host) {
            host.session.perform(RemoteShortcut([.command], nil))
        }
        XCTAssertEqual(line(alone), "\(modifier)↓ \(modifier)↑")
        let bit = try XCTUnwrap(alone.last?.state)
        XCTAssertNotEqual(bit, 0, "the modifier's release carries no modifier bit")

        let events = try await record("locked, a click, unlocked", on: host) {
            lock(.command, on: host.session)
            host.session.sendTap(at: CGPoint(x: 640, y: 400))
            host.session.tapModifier(.command)
        }
        XCTAssertEqual(line(events), "\(modifier)↓ B1↓ B1↑ \(modifier)↑")
        for click in events where click.isButton {
            XCTAssertEqual(click.state & bit, bit, "\(click.label) does not carry the modifier")
        }
        try await finish(id, host)
    }

    func testL05CommandSendsControlInPlaceOfSuper() async throws {
        // L4 again, on a monitor saved with "⌘ sends Ctrl".
        try await lockedCommandAndAClick("L5-click", on: main, commandSendsControl: true)

        // L3 again and a hardware Command key, on a monitor that takes the
        // setting while it is open, as a save in the edit form gives it.
        let host = try await begin("L5-keys", on: main)
        var saved = host.session.server
        saved.vncCommandSendsControl = true
        host.manager.monitorSaved(saved)
        XCTAssertEqual(host.session.state, .connected, "the setting needs no reconnect")

        let armed = try await record("armed Command, then c", on: host) {
            host.session.tapModifier(.command)
            host.session.typeText("c")
        }
        XCTAssertEqual(line(armed), "Control_L↓ c↓ c↑ Control_L↑")

        let command = RemoteKeyPress(source: .hardware, usage: 0xE3, modifiers: [.command])
        let letter = RemoteKeyPress(source: .hardware, usage: 0x06, characters: "c",
                                    charactersIgnoringModifiers: "c", modifiers: [.command])
        let hardware = try await record("hardware Command and c", on: host) {
            host.session.keyDown(command)
            host.session.keyDown(letter)
            host.session.keyUp(letter.id)
            host.session.keyUp(command.id)
        }
        XCTAssertEqual(line(hardware), "Control_L↓ c↓ c↑ Control_L↑")
        try await finish("L5-keys", host)
    }

    // MARK: L6, the key bar's shortcuts

    /// The shortcuts of the key bar's shortcuts page, for a Mac and for a
    /// PC, each with the events it has to arrive as: its modifiers down, the
    /// key down and up, the modifiers up.
    func testL06EveryShortcutArrivesAsItsModifiersAroundItsKey() async throws {
        let mac: [(name: String, shortcut: RemoteShortcut, events: String)] = [
            ("⌘C", RemoteShortcut([.command], .character("c")), "Super_L↓ c↓ c↑ Super_L↑"),
            ("⌘V", RemoteShortcut([.command], .character("v")), "Super_L↓ v↓ v↑ Super_L↑"),
            ("⌘X", RemoteShortcut([.command], .character("x")), "Super_L↓ x↓ x↑ Super_L↑"),
            ("⌘Z", RemoteShortcut([.command], .character("z")), "Super_L↓ z↓ z↑ Super_L↑"),
            ("⌘A", RemoteShortcut([.command], .character("a")), "Super_L↓ a↓ a↑ Super_L↑"),
            ("⌘Space", RemoteShortcut([.command], .character(" ")), "Super_L↓ space↓ space↑ Super_L↑"),
            ("⌘Tab", RemoteShortcut([.command], .named(.tab)), "Super_L↓ Tab↓ Tab↑ Super_L↑"),
            ("⌘Q", RemoteShortcut([.command], .character("q")), "Super_L↓ q↓ q↑ Super_L↑"),
            ("Mission Control", RemoteShortcut([.control], .named(.upArrow)), "Control_L↓ Up↓ Up↑ Control_L↑"),
            ("Screenshot", RemoteShortcut([.command, .shift], .character("5")),
             "Super_L↓ Shift_L↓ percent↓ percent↑ Shift_L↑ Super_L↑"),
        ]
        let pc: [(name: String, shortcut: RemoteShortcut, events: String)] = [
            ("^C", RemoteShortcut([.control], .character("c")), "Control_L↓ c↓ c↑ Control_L↑"),
            ("^V", RemoteShortcut([.control], .character("v")), "Control_L↓ v↓ v↑ Control_L↑"),
            ("^X", RemoteShortcut([.control], .character("x")), "Control_L↓ x↓ x↑ Control_L↑"),
            ("^Z", RemoteShortcut([.control], .character("z")), "Control_L↓ z↓ z↑ Control_L↑"),
            ("^A", RemoteShortcut([.control], .character("a")), "Control_L↓ a↓ a↑ Control_L↑"),
            ("alt-tab", RemoteShortcut([.option], .named(.tab)), "Alt_L↓ Tab↓ Tab↑ Alt_L↑"),
            ("alt-F4", RemoteShortcut([.option], .named(.f4)), "Alt_L↓ F4↓ F4↑ Alt_L↑"),
            ("Start", RemoteShortcut([.windows], nil), "Super_L↓ Super_L↑"),
            ("ctrl-alt-del", RemoteShortcut([.control, .option], .named(.forwardDelete)),
             "Control_L↓ Alt_L↓ Delete↓ Delete↑ Alt_L↑ Control_L↑"),
            ("Screenshot", RemoteShortcut([.windows, .shift], .character("s")),
             "Super_L↓ Shift_L↓ S↓ S↑ Shift_L↑ Super_L↑"),
        ]
        for (id, shortcuts, commandSendsControl) in [("L6-mac", mac, false), ("L6-pc", pc, true)] {
            let host = try await begin(id, on: main, commandSendsControl: commandSendsControl)
            for entry in shortcuts {
                let events = try await record(entry.name, on: host) {
                    host.session.perform(entry.shortcut)
                }
                XCTAssertEqual(line(events), entry.events, "\(id) \(entry.name)")
            }
            try await finish(id, host)
        }
    }

    // MARK: L7, keys that are not characters, and characters the layout lacks

    func testL07LineBreakTabBackSpaceAndCharactersOutsideTheLayout() async throws {
        let host = try await begin("L7", on: main)
        let lineBreak = try await record("a line break", on: host) { host.session.typeText("\n") }
        XCTAssertEqual(line(lineBreak), "Return↓ Return↑")
        let tab = try await record("a tab", on: host) { host.session.typeText("\t") }
        XCTAssertEqual(line(tab), "Tab↓ Tab↑")
        let backspace = try await record("BackSpace", on: host) { host.session.tapKey(.named(.backspace)) }
        XCTAssertEqual(line(backspace), "BackSpace↓ BackSpace↑")

        let accent = try await record("e acute", on: host) { host.session.typeText("é") }
        XCTAssertEqual(typed(accent), "é")
        XCTAssertEqual(accent.map(\.kind), ["KeyPress", "KeyRelease"], line(accent))
        let emoji = try await record("an emoji", on: host) { host.session.typeText("\u{1F600}") }
        XCTAssertEqual(typed(emoji), "\u{1F600}")
        XCTAssertEqual(emoji.map(\.kind), ["KeyPress", "KeyRelease"], line(emoji))
        try await finish("L7", host)
    }

    // MARK: L8, repeat

    func testL08AHeldKeyRepeatsAsPressesAndReleases() async throws {
        let clock = TestInputClock()
        handClock = clock
        let host = try await begin("L8", on: main, clock: clock.clock)
        let events = try await record("x held through five repeats", on: host) {
            host.session.keyDown(hardwareKey(0x1B, "x"))
            // The first repeat is due 0.4 s after the press, the others 0.1 s
            // after the one before.
            for time in [0.45, 0.56, 0.67, 0.78, 0.89] {
                clock.now = time
                host.session.advanceKeyboard()
            }
            host.session.keyUp(hardwareKeyID(0x1B))
        }
        XCTAssertEqual(line(events), Array(repeating: "x↓ x↑", count: 6).joined(separator: " "),
                       "six presses and six releases, ending up")
        try await finish("L8", host)
    }

    // MARK: L9, the wheel

    func testL09WheelStepsAndAStepDuringADrag() async throws {
        let host = try await begin("L9", on: main)
        let centre = CGPoint(x: 640, y: 400)
        let down = try await record("three steps down", on: host) {
            for _ in 0..<3 { host.session.sendPointer(.scroll(.down), at: centre) }
        }
        XCTAssertEqual(line(down), "B5↓ B5↑ B5↓ B5↑ B5↓ B5↑")
        let sideways = try await record("a step left and a step right", on: host) {
            host.session.sendPointer(.scroll(.left), at: centre)
            host.session.sendPointer(.scroll(.right), at: centre)
        }
        XCTAssertEqual(line(sideways), "B6↓ B6↑ B7↓ B7↑")

        let drag = try await record("a step during a drag", on: host) {
            host.session.sendPointer(.leftDown, at: centre)
            host.session.sendPointer(.scroll(.down), at: centre)
            host.session.sendPointer(.leftUp, at: centre)
        }
        XCTAssertEqual(line(drag), "B1↓ B5↓ B5↑ B1↑")
        // The left button's own release carries its bit: learned, not assumed.
        let leftBit = try XCTUnwrap(drag.last?.state)
        XCTAssertNotEqual(leftBit, 0)
        for wheel in drag where wheel.button == 5 {
            XCTAssertEqual(wheel.state & leftBit, leftBit, "\(wheel.label): the left button left the state")
        }
        try await finish("L9", host)
    }

    // MARK: L10 and L11, nothing stays down

    /// The connection stays up through each of these, so only the client can
    /// have released what was down.
    func testL10EveryWayOutThatKeepsTheConnectionReleasesEverything() async throws {
        let host = try await begin("L10", on: main)
        let session = host.session
        let ways: [(name: String, leave: () -> Void)] = [
            ("Control off", { session.setControlEnabled(false) }),
            ("releaseAllInput", { session.releaseAllInput() }),
            ("appWillResignActive", { host.manager.appWillResignActive() }),
        ]
        for way in ways {
            session.setControlEnabled(true)
            _ = try await record("\(way.name): Shift locked, a held, a drag", on: host) {
                lock(.shift, on: session)
                session.keyDown(hardwareKey(0x04, "a"))
                session.sendPointer(.leftDown, at: CGPoint(x: 300, y: 300))
                session.sendPointer(.move, at: CGPoint(x: 320, y: 310))
            }
            let held = try down(host.instance)
            XCTAssertEqual(held.keys.sorted(), ["Shift_L", "a"], "\(way.name): the keys are down on the host first")
            XCTAssertEqual(held.buttons, [1], "\(way.name): the button is down on the host first")

            let events = try await record(way.name, on: host) {
                way.leave()
            }
            XCTAssertEqual(line(events), "B1↑ A↑ Shift_L↑", "\(way.name): the button, then the key, then the modifier")
            XCTAssertEqual(session.state, .connected, "\(way.name): the connection is still up")
            let after = try down(host.instance)
            XCTAssertEqual(after.keys, [], way.name)
            XCTAssertEqual(after.buttons, [], way.name)
        }
        session.setControlEnabled(true)
        try await finish("L10", host)
    }

    func testL11DisconnectLetsTheReleaseLeaveFirst() async throws {
        try await buttonAcrossADisconnect("L11", on: main)
    }

    /// This server releases held keys itself when a client goes and leaves a
    /// button down, so a button is the proof: clear after the disconnect
    /// means the client's release was written before the socket closed.
    private func buttonAcrossADisconnect(_ id: String, on instance: Instance) async throws {
        // The user's Disconnect.
        let first = try await begin(id, on: instance)
        first.session.sendPointer(.leftDown, at: CGPoint(x: 200, y: 200))
        try await sync(first)
        XCTAssertEqual(try down(instance).buttons, [1], "the button is down on the host")
        first.manager.disconnect(first.session)
        try await wait("the monitor to close") { first.session.state == .closed }
        try await sync(first)
        XCTAssertEqual(try down(instance).buttons, [], "Disconnect: the release left before the connection closed")

        // The control: the same with a bare close. RoyalVNC never writes
        // what is queued in the turn of a disconnect, so the button stays
        // down. This is the failure the wait in Disconnect guards against,
        // seen by the same check. PlusRFB hands the release to the socket
        // in that turn, and when nothing it sent before is still being
        // written, the system sends it before the connection ends, as here:
        // the button comes up. What still waits behind an unfinished write
        // is dropped by a close, so Disconnect keeps its wait for both; the
        // run on RoyalVNC is the one that shows the check sees a lost release.
        let second = try await open(instance, prime: false)
        second.session.sendPointer(.leftDown, at: CGPoint(x: 210, y: 210))
        try await sync(second)
        XCTAssertEqual(try down(instance).buttons, [1])
        second.manager.close(second.session)
        try await sync(second)
        if seed.backend == VNCBackendChoice.plusRFB.rawValue {
            XCTAssertEqual(try down(instance).buttons, [], "PlusRFB, a bare close: the release left before the close")
        } else {
            XCTAssertEqual(try down(instance).buttons, [1], "a bare close: the release is lost, and the check can see it")
        }

        // A new connection's first move clears it.
        let third = try await open(instance, prime: false)
        third.session.sendPointer(.move, at: CGPoint(x: 220, y: 220))
        try await wait("the move to arrive") { try self.down(instance).pointer == CGPoint(x: 220, y: 220) }
        XCTAssertEqual(try down(instance).buttons, [], "the next connection's first pointer event says no button is down")
        try await finish(id, third)
    }

    // MARK: L12, another layout on the host, and capitals outside ASCII

    func testL12TextSurvivesAGermanHostAndCapitalsOutsideASCIILeaveTheLockAlone() async throws {
        let host = try await begin("L12", on: main)
        let recorder = host.instance.recorder
        defer { _ = try? recorder.send("LAYOUT us") }
        for layout in ["us", "de"] {
            try recorder.send("LAYOUT \(layout)")
            if layout == "de" {
                let text = "#@/{zy"
                let events = try await record("de \(text)", on: host) { host.session.typeText(text) }
                XCTAssertEqual(typed(events), text, "characters that sit elsewhere on a German keyboard")
                XCTAssertFalse(try down(host.instance).lock)
            }
            for capital in ["É", "Ä"] {
                let events = try await record("\(layout) \(capital)", on: host) { host.session.typeText(capital) }
                XCTAssertEqual(typed(events), capital, "\(layout): \(line(events))")
                XCTAssertFalse(try down(host.instance).lock, "\(layout) \(capital): the lock bit is set")
                XCTAssertFalse(events.contains { $0.name == "Caps_Lock" }, "\(layout) \(capital): \(line(events))")
                print("L12 \(layout) \(capital): \(line(events))")
            }
        }
        try recorder.send("LAYOUT us")
        try await finish("L12", host)
    }

    // MARK: L13 and L14, load

    /// Pointer moves at 120 a second, a key tap every 30 ms and a wheel step
    /// every 100 ms, all from the main actor, for 20 seconds. Also run under
    /// the thread sanitizer: the main thread adds to RoyalVNC's send queue
    /// for the whole time while its send task removes.
    func testL13MovesKeysAndWheelTogetherForTwentySeconds() async throws {
        let host = try await begin("L13", on: main)
        let session = host.session
        let keys = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let duration: TimeInterval = 20
        var tapped = ""
        var moves = 0
        var taps = 0
        var steps = 0
        let events = try await record("20 seconds", on: host) {
            let start = Date()
            while true {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed >= duration { break }
                while Double(moves) < elapsed * 120 {
                    session.sendPointer(.move, at: CGPoint(x: 100 + moves % 1000, y: 300 + (moves / 7) % 200))
                    moves += 1
                }
                while Double(taps) < elapsed / 0.03 {
                    let key = keys[taps % keys.count]
                    session.tapKey(.character(key))
                    tapped.append(key)
                    taps += 1
                }
                while Double(steps) < elapsed / 0.1 {
                    session.sendPointer(.scroll(steps % 2 == 0 ? .down : .up), at: CGPoint(x: 640, y: 400))
                    steps += 1
                }
                try await Task.sleep(for: .milliseconds(4))
            }
        }
        print("L13: \(moves) moves, \(taps) key taps and \(steps) wheel steps in \(Int(duration)) s")
        let keyEvents = events.filter(\.isKey)
        XCTAssertEqual(keyEvents.count, taps * 2, "every key event arrived")
        XCTAssertEqual(typed(keyEvents), tapped, "in order")
        var paired = true
        for index in stride(from: 0, to: keyEvents.count - 1, by: 2) {
            let press = keyEvents[index]
            let release = keyEvents[index + 1]
            if press.kind != "KeyPress" || release.kind != "KeyRelease" || press.keysym != release.keysym {
                paired = false
                XCTFail("event \(index): \(press.label) is followed by \(release.label)")
                break
            }
        }
        XCTAssertTrue(paired, "each press is followed by its own release")
        XCTAssertEqual(events.filter(\.isButton).count, steps * 2, "every wheel step arrived, pressed and released")
        try await finish("L13", host)
    }

    func testL14TwoThousandCharactersArriveInOrder() async throws {
        let host = try await begin("L14", on: main)
        let sentence = "The quick brown fox jumps over the lazy dog, 0123456789 times! "
        let text = String(String(repeating: sentence, count: 2_000 / sentence.count + 1).prefix(2_000))
        XCTAssertEqual(text.count, 2_000)
        var seconds: TimeInterval = 0
        let events = try await record("2,000 characters", on: host) {
            let start = Date()
            XCTAssertEqual(host.session.typeText(text), .typed)
            try await wait("the text to be typed out", timeout: 60) { host.session.pendingTextCount == 0 }
            seconds = Date().timeIntervalSince(start)
        }
        print("L14: 2,000 characters typed out in \(String(format: "%.2f", seconds)) s by the session's own wake-up")
        XCTAssertEqual(typed(events), text)
        try await finish("L14", host)
    }

    // MARK: L15, a slow link

    func testL15TheSameOnALinkWithAnEmulatedDelay() async throws {
        guard let port = seed.netemPort, let control = seed.netemControlPort else {
            throw XCTSkip("no second instance with an emulated delay (netemPort and netemControlPort in the seed)")
        }
        let slow = Instance(host: seed.host, port: port, recorder: KeyRecorderClient(port: control))
        try await helloWorld("L15-L1", on: slow)
        try await lockedCommandAndAClick("L15-L4", on: slow, commandSendsControl: false)
        try await buttonAcrossADisconnect("L15-L11", on: slow)
    }

    // MARK: L16 and L17, the character rule on a real server

    func testL16EveryPrintableASCIICharacterIsItsOwnKey() async throws {
        let host = try await begin("L16", on: main)
        let text = String((UInt8(0x20)...0x7E).map { Character(Unicode.Scalar($0)) })
        XCTAssertEqual(text.count, 95)
        let events = try await record("U+0020 to U+007E", on: host) { host.session.typeText(text) }
        XCTAssertEqual(typed(events), text)
        XCTAssertFalse(events.contains { $0.name == "Caps_Lock" }, "the server pressed Caps Lock by itself")
        try await finish("L16", host)
    }

    func testL17LiteralTextUnderALockedShiftKeepsItsCase() async throws {
        let host = try await begin("L17", on: main)
        let session = host.session
        let locked = try await record("Shift locked", on: host) { lock(.shift, on: session) }
        XCTAssertEqual(line(locked), "Shift_L↓")
        let first = try await record("Ab", on: host) { session.typeText("Ab") }
        XCTAssertEqual(typed(first), "Ab", line(first))
        let second = try await record("aB", on: host) { session.typeText("aB") }
        XCTAssertEqual(typed(second), "aB", line(second))
        let unlocked = try await record("Shift unlocked", on: host) { session.tapModifier(.shift) }
        XCTAssertEqual(line(unlocked), "Shift_L↑")
        for events in [locked, first, second, unlocked] {
            XCTAssertFalse(events.contains { $0.name == "Caps_Lock" }, line(events))
        }
        try await finish("L17", host)
    }
}

// MARK: - L18 to L20, the laptop pose's drawn keyboard

/// The drawn keyboard of the laptop pose, through a `RemoteDeckView`'s own
/// input on a live monitor: what the fingers of each test would do, on a
/// clock the test moves, so that a hold is a hold and a tap a tap on any
/// machine. Group L of step 3.
extension RemoteKeysLiveTests {
    /// The iPhone Duo's pane in the pose, live, on `session`'s values: what
    /// SwiftUI hands the deck.
    private func show(_ deck: RemoteDeckView, on session: VNCMonitorSession, topRow: RemoteDeckTopRow = .shortcuts) {
        deck.show(RemoteDeckInput.Model(
            layout: DeckBench.duo, pc: session.server.effectiveVNCCommandSendsControl,
            live: session.state == .connected && session.controlEnabled, topRow: topRow,
            modifierStates: session.modifierStates, capsLockOn: session.capsLockOn,
            releases: session.drawnKeyReleases), framebufferSize: session.framebufferSize)
    }

    private func deck(on host: Host) -> RemoteDeckView {
        let deck = RemoteDeckView(frame: CGRect(x: 0, y: 951 - 455.5, width: 669, height: 455.5))
        deck.attach(to: host.session)
        show(deck, on: host.session)
        return deck
    }

    private func index(_ name: String, on deck: RemoteDeckView) -> Int {
        guard let index = deck.input.keys.firstIndex(where: { DeckBench.name(of: $0) == name }) else {
            XCTFail("no key \(name) on this page")
            return 0
        }
        return index
    }

    private func land(_ name: String, _ finger: Int, on deck: RemoteDeckView) {
        let cap = deck.input.places[index(name, on: deck)].cap
        deck.input.landed([(touch: finger, point: CGPoint(x: cap.midX, y: cap.midY))])
    }

    /// Time passes as the session's own wake-up would let it.
    private func pass(_ seconds: TimeInterval, _ clock: TestInputClock, _ session: VNCMonitorSession) {
        clock.now += seconds
        session.advanceKeyboard()
    }

    /// A finger on a key for `seconds`, then half a second before the next.
    private func press(_ name: String, on deck: RemoteDeckView, for seconds: TimeInterval = 0.05,
                       _ clock: TestInputClock, _ session: VNCMonitorSession) {
        land(name, 1, on: deck)
        pass(seconds, clock, session)
        deck.input.lifted([1])
        pass(0.5, clock, session)
    }

    /// Two taps 0.1 s apart: inside the double-tap window, so a modifier
    /// locks.
    private func doubleTap(_ name: String, on deck: RemoteDeckView, _ clock: TestInputClock,
                           _ session: VNCMonitorSession) {
        for _ in 0..<2 {
            land(name, 1, on: deck)
            pass(0.05, clock, session)
            deck.input.lifted([1])
            pass(0.1, clock, session)
        }
    }

    /// Lets a hand clock's text be typed out.
    private func typeOut(_ clock: TestInputClock, _ session: VNCMonitorSession) async {
        for _ in 0..<20_000 where session.pendingTextCount > 0 {
            pass(0.01, clock, session)
            await Task.yield()
        }
    }

    // MARK: L18, every cap

    /// L18. Every cap of both pages, for a Mac and for a PC, pressed on a
    /// deck's input, modifiers held 0.35 s; Caps Lock and the Windows key
    /// are pressed a second time, which turns them off again, so that every
    /// cap starts from nothing. Then the 47 character keys under a held right
    /// Shift and with Caps Lock. The X server receives exactly the caps
    /// table's keysyms, each pressed and released, in order. Caps Lock and fn
    /// reach it nowhere, the lock bit stays clear and nothing is left down.
    func testL18EveryCapOfTheDrawnKeyboardArrivesAsTheTableSays() async throws {
        let clock = TestInputClock()
        clock.now = 100
        handClock = clock
        for pc in [false, true] {
            let id = pc ? "L18-pc" : "L18-mac"
            let host = try await begin(id, on: main, commandSendsControl: pc, clock: clock.clock)
            let session = host.session
            let deck = deck(on: host)
            var dictations = 0
            var switches = 0
            deck.input.onDictate = { dictations += 1 }
            deck.input.onSwitchRow = { switches += 1 }
            var everything: [Entry] = []
            for functionPage in [false, true] {
                show(deck, on: session, topRow: functionPage ? .function : .shortcuts)
                let table = Array(MonitorDeckCaps.rows(pc: pc, functionPage: functionPage).joined())
                XCTAssertEqual(deck.input.keys.map(\.id), table.map { "monitor.deck." + $0.id })
                for cap in table {
                    let name = String(cap.id.split(separator: ".").last ?? "")
                    let step = "\(functionPage ? "F1 to F12" : "shortcuts") \(cap.id)"
                    let events = try await record(step, on: host) {
                        press(name, on: deck, for: cap.isModifier ? 0.35 : 0.05, clock, session)
                        if cap.id == "key.windows" {
                            // Armed by the tap and used by nothing. A tap
                            // after the double-tap window turns it off.
                            XCTAssertEqual(session.modifierStates[.windows], .armed, step)
                            press(name, on: deck, clock, session)
                            XCTAssertEqual(session.modifierStates[.windows], nil, step)
                        }
                        if cap.id == "key.capsLock" {
                            // On, and off again by a second press, so that the
                            // rest of the walk is as the table says.
                            XCTAssertTrue(session.capsLockOn, step)
                            press(name, on: deck, clock, session)
                            XCTAssertFalse(session.capsLockOn, step)
                        }
                    }
                    let presses = Array(repeating: "KeyPress", count: cap.sends.count)
                    let releases = Array(repeating: "KeyRelease", count: cap.sends.count)
                    let keysyms: [UInt32] = cap.sends + cap.sends.reversed()
                    XCTAssertEqual(events.map(\.kind), presses + releases, "\(id) \(step): \(line(events))")
                    XCTAssertEqual(events.compactMap(\.keysym), keysyms, "\(id) \(step): \(line(events))")
                    everything += events
                }
            }
            XCTAssertEqual(dictations, 1, "Dictate calls its owner and sends nothing")
            XCTAssertEqual(switches, 2, "the row switch calls its owner and sends nothing")

            // The 47 character keys under a held right Shift.
            let characterKeys = deck.input.keys.filter { key in
                guard case .key(let usage) = key.action, (0x04...0x38).contains(usage) else { return false }
                return !(0x28...0x2C).contains(usage)
            }.map { DeckBench.name(of: $0) }
            XCTAssertEqual(characterKeys.count, 47)
            let shifted = try await record("47 keys under a held right Shift", on: host) {
                land("rightShift", 2, on: deck)
                pass(0.35, clock, session)
                for name in characterKeys {
                    press(name, on: deck, clock, session)
                }
                deck.input.lifted([2])
                pass(0.5, clock, session)
            }
            XCTAssertEqual(typed(shifted), MonitorDeckCaps.shifted, line(shifted))
            XCTAssertEqual(shifted.first?.label, "Shift_R↓")
            XCTAssertEqual(shifted.last?.label, "Shift_R↑")
            XCTAssertEqual(shifted.count, 2 + 2 * 47, line(shifted))

            // And with Caps Lock: each capital inside its own Shift.
            let locked = try await record("47 keys with Caps Lock", on: host) {
                press("capsLock", on: deck, clock, session)
                XCTAssertTrue(session.capsLockOn)
                for name in characterKeys {
                    press(name, on: deck, clock, session)
                }
                press("capsLock", on: deck, clock, session)
                XCTAssertFalse(session.capsLockOn)
            }
            XCTAssertEqual(typed(locked), MonitorDeckCaps.capsLock, line(locked))
            XCTAssertFalse(try down(host.instance).lock, "the lock bit")
            everything += shifted + locked
            XCTAssertFalse(everything.contains { $0.name == "Caps_Lock" }, "Caps Lock reached the host")
            XCTAssertFalse(everything.contains { $0.isKey && ($0.keysym ?? 0) == 0 }, "a key with no keysym (fn?)")
            try await finish(id, host)
        }
    }

    // MARK: L19, nothing stays down

    /// L19. A held through five repeats: six presses and six releases. Then
    /// a letter, Shift, fn with Left and a drag on the deck's trackpad, all
    /// held, and in turn each way out that keeps the connection: the
    /// session's `releaseTouchInput`, the deck taken out of its window, every
    /// finger cancelled, Control off. After each the X server has no key and
    /// no button down, and the fingers' late lift sends nothing. Then ⌘
    /// locked, once alone and once behind 400 characters, and nothing on
    /// screen shows the sticky modifiers any more: alone, its up at once;
    /// behind the text, every character and no ⌘ at all. For a Mac, and
    /// the same with "⌘ sends Ctrl".
    func testL19NoDrawnKeyStaysDownOnTheHost() async throws {
        let clock = TestInputClock()
        clock.now = 100
        handClock = clock
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        window.isHidden = false
        defer { window.isHidden = true }
        for pc in [false, true] {
            try await noDrawnKeyStaysDown(pc ? "L19-pc" : "L19-mac", commandSendsControl: pc, in: window, clock)
        }
    }

    private func noDrawnKeyStaysDown(_ id: String, commandSendsControl: Bool, in window: UIWindow,
                                     _ clock: TestInputClock) async throws {
        let host = try await begin(id, on: main, commandSendsControl: commandSendsControl, clock: clock.clock)
        let session = host.session
        let command = commandSendsControl ? "Control_L" : "Super_L"
        let deck = deck(on: host)
        window.addSubview(deck)
        defer { deck.removeFromSuperview() }

        let repeats = try await record("a held through five repeats", on: host) {
            land("a", 1, on: deck)
            let start = clock.now
            for delay in [0.45, 0.56, 0.67, 0.78, 0.89] {
                clock.now = start + delay
                session.advanceKeyboard()
            }
            deck.input.lifted([1])
            pass(0.5, clock, session)
        }
        XCTAssertEqual(line(repeats), Array(repeating: "a↓ a↑", count: 6).joined(separator: " "))

        // The trackpad's own time, in its fingers' events.
        var padTime: TimeInterval = 1_000
        let ways: [(name: String, leave: () -> Void)] = [
            ("releaseTouchInput", { session.releaseTouchInput() }),
            ("the deck taken out of its window", { deck.removeFromSuperview() }),
            ("every finger cancelled", {
                deck.input.cancelled([1, 2, 3, 4])
                deck.trackpad.touchesCancelled([], with: nil)
            }),
            ("Control off", { session.setControlEnabled(false) }),
        ]
        for way in ways {
            session.setControlEnabled(true)
            if deck.window == nil { window.addSubview(deck) }
            show(deck, on: session)
            pass(1, clock, session)
            _ = try await record("\(way.name): a letter, Shift, fn with Left and a drag, all held", on: host) {
                land("leftShift", 1, on: deck)
                pass(0.35, clock, session)
                land("a", 2, on: deck)
                pass(0.1, clock, session)
                land("fn", 3, on: deck)
                pass(0.35, clock, session)
                land("left", 4, on: deck)
                // A tap, then a drag: the left button stays down.
                let pad = deck.convert(CGPoint(x: deck.trackpad.frame.midX, y: deck.trackpad.frame.midY), to: nil)
                deck.trackpad.touchesChanged(to: [9: pad], at: padTime)
                deck.trackpad.touchesChanged(to: [:], at: padTime + 0.05)
                deck.trackpad.touchesChanged(to: [9: pad], at: padTime + 0.1)
                deck.trackpad.touchesChanged(to: [9: CGPoint(x: pad.x + 30, y: pad.y)], at: padTime + 0.2)
            }
            let held = try down(host.instance)
            XCTAssertEqual(held.keys.count, 3, "\(way.name): Shift, a and Home are down first: \(held.keys)")
            XCTAssertEqual(held.buttons, [1], "\(way.name): the button is down first")

            _ = try await record(way.name, on: host) {
                way.leave()
                // What SwiftUI then hands the deck.
                show(deck, on: session)
            }
            XCTAssertEqual(session.state, .connected, "\(way.name): the connection is still up")
            let after = try down(host.instance)
            XCTAssertEqual(after.keys, [], way.name)
            XCTAssertEqual(after.buttons, [], way.name)

            let late = try await record("\(way.name): the fingers lift late", on: host) {
                deck.input.lifted([1, 2, 3, 4])
                deck.trackpad.touchesChanged(to: [:], at: padTime + 0.3)
                pass(2, clock, session)
            }
            XCTAssertEqual(line(late), "", "\(way.name): nothing at the late lift, nothing repeats")
            padTime += 10
        }
        session.setControlEnabled(true)
        if deck.window == nil { window.addSubview(deck) }
        show(deck, on: session)
        pass(1, clock, session)

        let alone = try await record("Command locked, then nothing shows it", on: host) {
            doubleTap("leftCommand", on: deck, clock, session)
            XCTAssertEqual(session.modifierStates[.command], .locked)
            session.modifiersAreShown = false
        }
        XCTAssertEqual(line(alone), "\(command)↓ \(command)↑", id)
        XCTAssertEqual(session.modifierStates, [:])
        session.modifiersAreShown = true
        show(deck, on: session)

        let paragraph = String(repeating: "x", count: 400)
        let behind = try await record("Command locked behind 400 characters, then nothing shows it", on: host) {
            session.typeText(paragraph)
            doubleTap("leftCommand", on: deck, clock, session)
            XCTAssertEqual(session.modifierStates, [:], "the taps wait behind the text")
            session.modifiersAreShown = false
            await typeOut(clock, session)
        }
        XCTAssertEqual(typed(behind), paragraph, "every character")
        XCTAssertFalse(behind.contains { $0.name == command }, "\(id): \(line(behind))")
        XCTAssertEqual(session.modifierStates, [:])
        session.modifiersAreShown = true
        try await finish(id, host)
    }

    // MARK: L20, modifiers held, tapped and around clicks

    /// L20. Drawn Shift held over three letters; ⌘ and C; ⌘ tapped alone,
    /// which sends nothing at all; ⌘ held around a tap on the deck's
    /// trackpad, whose click carries ⌘'s bit; Shift held around a tap and a
    /// drag, whose buttons carry Shift's bit. For a Mac, and the same with
    /// "⌘ sends Ctrl".
    func testL20DrawnModifiersHeldTappedAndAroundClicks() async throws {
        let clock = TestInputClock()
        clock.now = 100
        handClock = clock
        var padTime: TimeInterval = 1_000
        for pc in [false, true] {
            let id = pc ? "L20-pc" : "L20-mac"
            let host = try await begin(id, on: main, commandSendsControl: pc, clock: clock.clock)
            let session = host.session
            let deck = deck(on: host)
            let command = pc ? "Control_L" : "Super_L"
            let pad = CGPoint(x: deck.trackpad.frame.midX, y: deck.trackpad.frame.midY)

            // Which bit of an event's state the modifier is, is learned:
            // pressed alone, its own release carries it.
            let alone = try await record("the modifier alone", on: host) {
                session.perform(RemoteShortcut([.command], nil))
            }
            XCTAssertEqual(line(alone), "\(command)↓ \(command)↑")
            let commandBit = try XCTUnwrap(alone.last?.state)
            XCTAssertNotEqual(commandBit, 0)

            let three = try await record("Shift over three letters", on: host) {
                land("leftShift", 2, on: deck)
                pass(0.1, clock, session)
                for name in ["q", "w", "e"] {
                    press(name, on: deck, for: 0.05, clock, session)
                }
                deck.input.lifted([2])
                pass(0.5, clock, session)
            }
            XCTAssertEqual(line(three), "Shift_L↓ Q↓ Q↑ W↓ W↑ E↓ E↑ Shift_L↑", id)
            let shiftBit = try XCTUnwrap(three.last?.state)
            XCTAssertNotEqual(shiftBit, 0)

            let copy = try await record("Command and C", on: host) {
                land("leftCommand", 2, on: deck)
                pass(0.08, clock, session)
                press("c", on: deck, for: 0.05, clock, session)
                deck.input.lifted([2])
                pass(0.5, clock, session)
            }
            XCTAssertEqual(line(copy), "\(command)↓ c↓ c↑ \(command)↑", id)

            pass(1, clock, session)
            let tapped = try await record("Command tapped alone", on: host) {
                press("leftCommand", on: deck, for: 0.05, clock, session)
                XCTAssertEqual(session.modifierStates[.command], .armed)
                pass(1, clock, session)
                press("leftCommand", on: deck, for: 0.05, clock, session)
                XCTAssertEqual(session.modifierStates[.command], nil)
            }
            XCTAssertEqual(tapped.count, 0, "\(id): nothing at all for a lone tap: \(line(tapped))")

            let click = try await record("Command held around a tap on the trackpad", on: host) {
                land("leftCommand", 2, on: deck)
                pass(0.1, clock, session)
                let finger = deck.convert(pad, to: nil)
                deck.trackpad.touchesChanged(to: [9: finger], at: padTime)
                deck.trackpad.touchesChanged(to: [:], at: padTime + 0.05)
                pass(0.1, clock, session)
                deck.input.lifted([2])
                pass(0.5, clock, session)
            }
            XCTAssertEqual(line(click), "\(command)↓ B1↓ B1↑ \(command)↑", id)
            for event in click where event.isButton {
                XCTAssertEqual(event.state & commandBit, commandBit, "\(id) \(event.label) does not carry the modifier")
            }

            padTime += 10
            let drag = try await record("Shift held around a tap and a drag", on: host) {
                land("leftShift", 2, on: deck)
                pass(0.1, clock, session)
                let finger = deck.convert(pad, to: nil)
                deck.trackpad.touchesChanged(to: [9: finger], at: padTime)
                deck.trackpad.touchesChanged(to: [:], at: padTime + 0.05)
                deck.trackpad.touchesChanged(to: [9: finger], at: padTime + 0.1)
                deck.trackpad.touchesChanged(to: [9: CGPoint(x: finger.x + 30, y: finger.y)], at: padTime + 0.2)
                deck.trackpad.touchesChanged(to: [:], at: padTime + 0.3)
                pass(0.1, clock, session)
                deck.input.lifted([2])
                pass(0.5, clock, session)
            }
            XCTAssertEqual(line(drag), "Shift_L↓ B1↓ B1↑ B1↓ B1↑ Shift_L↑", id)
            for event in drag where event.isButton {
                XCTAssertEqual(event.state & shiftBit, shiftBit, "\(id) \(event.label) does not carry Shift")
            }
            padTime += 10
            try await finish(id, host)
        }
    }
}
