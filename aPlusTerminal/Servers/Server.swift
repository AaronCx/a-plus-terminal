import Foundation

/// What a saved entry connects to: an SSH shell (the default, and the only
/// kind before VNC monitors existed) or a view-only VNC screen monitor.
enum ServerKind: String, Codable {
    case ssh
    case vncMonitor
}

/// Auth flavor for a VNC monitor. ARD (username + password) is the primary
/// path for macOS Screen Sharing — classic VNC auth on modern macOS lands on
/// a login screen, ARD goes straight to the desktop.
enum VNCAuthMethod: String, Codable {
    case ard
    case vncPassword
    case none
}

/// What kind of computer a VNC monitor shows: a Mac, or any other computer
/// that speaks VNC. Saved beside `vncAuthMethod`, which stays: a build that
/// predates the kind reads the monitor by its method, as it always did.
enum VNCHostKind: String, Codable, CaseIterable {
    case mac
    case vnc
}

/// What the app has learnt about one Mac at one address, kept with its
/// monitor: whether a sign-in there proved, with the Mac's own proof, that
/// the Mac knows the account, and a digest of the Mac's key from that
/// sign-in. No secret. Mapped to the client's own record in the beta-only
/// switch (`VNCMacBackendChoice`).
struct MacHostRecord: Codable, Equatable, Hashable {
    var hasProvedAccount: Bool
    /// SHA-256 of the Mac's public key, saved after such a proof.
    var publicKeyDigest: Data?
}

/// How a VNC monitor trades picture quality against data: the per-monitor
/// Quality setting. Lives here, not with the VNC code, because the widget
/// compiles this file; `VNCBackendFactory`, which only the app has, hands the
/// preset to the client.
enum VNCQuality: String, Codable, CaseIterable {
    case sharp
    case balanced
    case fast

    /// The Quality picker's label.
    var title: String {
        switch self {
        case .sharp: return "Sharp"
        case .balanced: return "Balanced"
        case .fast: return "Fast"
        }
    }
}

/// How touches on a VNC monitor's canvas drive the host's pointer: like a
/// laptop's trackpad, or directly, where the finger is. Here, like
/// `VNCQuality`, because the widget compiles this file.
enum VNCPointerMode: String, Codable, CaseIterable {
    case trackpad
    case touch
}

/// One saved host. Compiled into both the app and the widget extension —
/// the widget reads the shared server list to render status. Contains no
/// secrets: keys and passwords stay in the Keychain, referenced by UUID.
struct Server: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var host: String
    var port: Int = 22
    var username: String
    /// SSH shell or VNC monitor. Older saved lists decode as `.ssh`.
    var kind: ServerKind = .ssh
    /// VNC monitors only: how to authenticate. Nil on SSH servers. For
    /// `.ard` and `.vncPassword` the password lives in the Keychain behind
    /// `passwordRef` (a VNC-kind server never uses SSH password auth, so the
    /// field is unambiguous per kind).
    var vncAuthMethod: VNCAuthMethod?
    /// VNC monitors only: a saved SSH server (same machine) whose connection
    /// streams the host's REAL pointer position for the cursor overlay —
    /// macOS screen sharing itself reports nothing about the cursor. Nil =
    /// no bridge (overlay shows injected positions only).
    var cursorBridgeSSHServerID: UUID?
    /// VNC monitors only: the Quality setting. Nil = Balanced, which is what
    /// a monitor saved before the setting existed gets; read it through
    /// `effectiveVNCQuality`.
    var vncQuality: VNCQuality?
    /// VNC monitors only: the pointer mode. Nil = the default for this kind
    /// of host; read it through `effectiveVNCPointerMode`.
    var vncPointerMode: VNCPointerMode?
    /// VNC monitors only: the Command key and Command shortcuts send Control,
    /// and the key bar shows Ctrl, Alt and a Windows key. Nil = the default
    /// for this kind of host; read it through
    /// `effectiveVNCCommandSendsControl`.
    var vncCommandSendsControl: Bool?
    /// VNC monitors only: a Mac or another computer. Nil for a monitor saved
    /// before the kind existed; read it through `effectiveVNCHostKind`.
    var vncHostKind: VNCHostKind?
    /// Mac monitors only: what was learnt about the Mac at this address
    /// (`MacHostRecord`). Written only by `ServerStore.saveMacHostRecord`,
    /// which the Monitor calls the moment the client learns it, and kept by
    /// every other save unless the monitor's kind, host or port changes.
    var macHostRecord: MacHostRecord?
    /// Mac monitors only, beta builds: the session mode the person pinned in
    /// the edit form, the raw value of the client's own mode. Nil is
    /// Automatic.
    var macSessionMode: String?
    /// Optional list grouping (e.g. "Home", "Work"). Nil = ungrouped.
    var group: String?
    /// Reference into KeyStore. Contains no secret material.
    var keyID: UUID?
    /// Reference into PasswordStore (Keychain) for password auth. The JSON
    /// stores only this UUID, never the password.
    var passwordRef: UUID?
    /// Last multiplexer session attached on this server (for auto-reattach,
    /// §4.1). Migrated from the older `lastTmuxTarget` key.
    var lastMultiplexerTarget: String?
    #if MESHYY
    /// The meshyy session this server's terminal was last using, so a relaunch
    /// can return to it instead of asking. Cleared when the daemon no longer has
    /// it: a name that no longer exists is worse than none, because resuming it
    /// would silently create a new shell under an old name.
    var lastMeshyySession: String?
    #endif
    /// Per-server agent profile id (nil → global default, typically "auto").
    var agentProfileID: String?
    /// Per-server multiplexer profile id (nil → global default, "tmux").
    var multiplexerProfileID: String?
    /// TOFU-pinned host public key (OpenSSH line), recorded on first connect.
    /// Public information — display via `HostKeyFingerprint.fingerprint`.
    var knownHostKey: String?
    /// MAC address for Wake-on-LAN (e.g. "aa:bb:cc:dd:ee:ff"). Optional —
    /// older saved lists decode with nil.
    var macAddress: String?
    /// Concrete address (e.g. "192.168.1.20") observed when this server was
    /// discovered over Bonjour — the last-resort connect candidate once mDNS
    /// can't resolve the ".local" name (off the home network). Optional —
    /// older saved lists and manually-entered servers decode with nil.
    var lastKnownAddress: String?

    /// The monitor's Quality, Balanced when none was saved. The edit form's
    /// Quality picker is bound to it: a choice is stored, Balanced included.
    var effectiveVNCQuality: VNCQuality {
        get { vncQuality ?? .balanced }
        set { vncQuality = newValue }
    }

    /// The monitor's kind. A monitor saved before the kind existed reads as
    /// what its sign-in method says: a Mac for the Mac's sign-in or no saved
    /// method (as the edit form reads it), another computer otherwise. That
    /// is the whole migration: nothing is rewritten.
    var effectiveVNCHostKind: VNCHostKind {
        vncHostKind ?? ((vncAuthMethod ?? .ard) == .ard ? .mac : .vnc)
    }

    /// The saved password belongs to an account, not to VNC: the monitor
    /// signs in with a name and a password. That is the saved method, never
    /// a guess from what the host asks for. An entry with a name and no
    /// method (none that 1.0.4's form saved, but its list can hold one) counts
    /// as the same: a name was only ever kept for that method.
    var vncPasswordIsAnAccounts: Bool {
        switch vncAuthMethod {
        case .ard: return true
        case .vncPassword, VNCAuthMethod.none?: return false
        case nil: return !username.isEmpty
        }
    }

    /// The monitor shows a Mac (`effectiveVNCHostKind`).
    var vncLooksLikeMac: Bool { effectiveVNCHostKind == .mac }

    /// Whether a host record learnt for `other` still belongs to this entry:
    /// the same entry, kind and address. A record belongs to the Mac that
    /// proved itself at that address.
    func sharesMacAddress(with other: Server) -> Bool {
        id == other.id && kind == other.kind && effectiveVNCHostKind == other.effectiveVNCHostKind
            && host == other.host && port == other.port
    }

    /// The monitor's pointer mode: Trackpad for a Mac and Touch for any
    /// other host when none was saved. The edit form's picker is bound to
    /// it: a choice is stored, the default included.
    var effectiveVNCPointerMode: VNCPointerMode {
        get { vncPointerMode ?? (vncLooksLikeMac ? .trackpad : .touch) }
        set { vncPointerMode = newValue }
    }

    /// Whether Command sends Control on this monitor: off for a Mac and on
    /// for any other host when nothing was saved. The edit form's switch is
    /// bound to it: a choice is stored, the default included.
    var effectiveVNCCommandSendsControl: Bool {
        get { vncCommandSendsControl ?? !vncLooksLikeMac }
        set { vncCommandSendsControl = newValue }
    }

    /// True when the two entries differ at most in the two input settings
    /// (the pointer mode, "Command sends Control"), which an open monitor
    /// takes without reconnecting.
    func equalsIgnoringInputSettings(_ other: Server) -> Bool {
        var mine = self
        var theirs = other
        mine.vncPointerMode = nil
        mine.vncCommandSendsControl = nil
        theirs.vncPointerMode = nil
        theirs.vncCommandSendsControl = nil
        return mine == theirs
    }

    var displayAddress: String {
        let defaultPort = kind == .vncMonitor ? 5900 : 22
        return port == defaultPort ? host : "\(host):\(port)"
    }

    /// Ordered, de-duplicated hosts to try when connecting, best-first:
    /// 1. the stored host exactly as saved;
    /// 2. for ".local" (mDNS) hosts, the bare name — off the local network the
    ///    multicast name is dead, but a VPN with search domains (e.g.
    ///    Tailscale MagicDNS) resolves the bare name through the OS resolver,
    ///    with zero VPN-specific code here;
    /// 3. the concrete address recorded at discovery time, if any.
    /// A manually-entered non-".local" host has no bare-name variant and no
    /// recorded address, so it keeps single-candidate behavior exactly.
    /// Fallback candidates are only trusted under the pinned host key — see
    /// `TerminalSession.connectBestCandidate`.
    var connectionCandidates: [String] {
        var candidates = [host]
        if host.lowercased().hasSuffix(".local") {
            let bare = String(host.dropLast(".local".count))
            if !bare.isEmpty { candidates.append(bare) }
        }
        if let lastKnownAddress, !lastKnownAddress.isEmpty {
            candidates.append(lastKnownAddress)
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.lowercased()).inserted }
    }

    // Only current keys — the synthesized `encode(to:)` uses these, so legacy
    // fields are never re-written.
    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, username, group, keyID, passwordRef
        case lastMultiplexerTarget, agentProfileID, multiplexerProfileID
        #if MESHYY
        case lastMeshyySession
        #endif
        case knownHostKey, macAddress, lastKnownAddress
        case kind, vncAuthMethod, cursorBridgeSSHServerID, vncQuality
        case vncPointerMode, vncCommandSendsControl
        case vncHostKind, macHostRecord, macSessionMode
    }

    /// Read-only key from pre-refactor saved lists, consulted during migration.
    private enum LegacyKeys: String, CodingKey {
        case lastTmuxTarget
    }

    init(id: UUID = UUID(), name: String, host: String, port: Int = 22, username: String,
         kind: ServerKind = .ssh, vncAuthMethod: VNCAuthMethod? = nil,
         cursorBridgeSSHServerID: UUID? = nil, vncQuality: VNCQuality? = nil,
         vncPointerMode: VNCPointerMode? = nil, vncCommandSendsControl: Bool? = nil,
         group: String? = nil, keyID: UUID? = nil, passwordRef: UUID? = nil,
         lastMultiplexerTarget: String? = nil,
         agentProfileID: String? = nil,
         multiplexerProfileID: String? = nil, knownHostKey: String? = nil, macAddress: String? = nil,
         lastKnownAddress: String? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.kind = kind
        self.vncAuthMethod = vncAuthMethod
        self.cursorBridgeSSHServerID = cursorBridgeSSHServerID
        self.vncQuality = vncQuality
        self.vncPointerMode = vncPointerMode
        self.vncCommandSendsControl = vncCommandSendsControl
        self.group = group
        self.keyID = keyID
        self.passwordRef = passwordRef
        self.lastMultiplexerTarget = lastMultiplexerTarget
        self.agentProfileID = agentProfileID
        self.multiplexerProfileID = multiplexerProfileID
        self.knownHostKey = knownHostKey
        self.macAddress = macAddress
        self.lastKnownAddress = lastKnownAddress
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        host = try c.decode(String.self, forKey: .host)
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
        username = try c.decode(String.self, forKey: .username)
        kind = try c.decodeIfPresent(ServerKind.self, forKey: .kind) ?? .ssh
        vncAuthMethod = try c.decodeIfPresent(VNCAuthMethod.self, forKey: .vncAuthMethod)
        cursorBridgeSSHServerID = try c.decodeIfPresent(UUID.self, forKey: .cursorBridgeSSHServerID)
        // Optional like vncAuthMethod: an entry saved before Quality existed
        // has no key and reads as Balanced. Unlike it, a value this build does
        // not know (saved by a newer version) also reads as Balanced instead
        // of throwing, because one entry that fails to decode empties the
        // whole list (ServerStore decodes it all or nothing).
        vncQuality = try? c.decodeIfPresent(VNCQuality.self, forKey: .vncQuality)
        // The same for the two input settings: absent, or a value this build
        // does not know, reads as nil, which is the default for the host.
        vncPointerMode = try? c.decodeIfPresent(VNCPointerMode.self, forKey: .vncPointerMode)
        vncCommandSendsControl = try? c.decodeIfPresent(Bool.self, forKey: .vncCommandSendsControl)
        // The same for the kind and what is kept per Mac: absent, or saved by
        // a newer build in a form this one does not know, reads as nil (the
        // kind then follows the method), and never empties the list.
        vncHostKind = try? c.decodeIfPresent(VNCHostKind.self, forKey: .vncHostKind)
        macHostRecord = try? c.decodeIfPresent(MacHostRecord.self, forKey: .macHostRecord)
        macSessionMode = try? c.decodeIfPresent(String.self, forKey: .macSessionMode)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        keyID = try c.decodeIfPresent(UUID.self, forKey: .keyID)
        passwordRef = try c.decodeIfPresent(UUID.self, forKey: .passwordRef)
        // Migration: prefer the new key, fall back to the legacy one.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        lastMultiplexerTarget = try c.decodeIfPresent(String.self, forKey: .lastMultiplexerTarget)
            ?? legacy.decodeIfPresent(String.self, forKey: .lastTmuxTarget)
        agentProfileID = try c.decodeIfPresent(String.self, forKey: .agentProfileID)
        multiplexerProfileID = try c.decodeIfPresent(String.self, forKey: .multiplexerProfileID)
        knownHostKey = try c.decodeIfPresent(String.self, forKey: .knownHostKey)
        macAddress = try c.decodeIfPresent(String.self, forKey: .macAddress)
        lastKnownAddress = try c.decodeIfPresent(String.self, forKey: .lastKnownAddress)
    }
}
