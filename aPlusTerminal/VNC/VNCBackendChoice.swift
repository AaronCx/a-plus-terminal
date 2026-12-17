#if MESHYY
// Beta only, from its first line to its last: the App Store target compiles
// none of this file, so it links no part of PlusRFB or PlusARD. The only app
// file that imports either (scripts/check-plusremote.sh holds it to that,
// and to these first and last lines). Step 5 makes PlusRFB the default and
// 6f PlusARD the Mac's; each deletes its switch.
import Foundation
import PlusARD
import PlusRFB
import RemoteCore

/// Which client a Monitor connects with (Settings → Diagnostics → Monitor
/// VNC backend): RoyalVNC unless a tester chooses PlusRFB. Read by the
/// Monitor's factory for every connect a person starts (opening the Monitor,
/// Retry, Reconnect, a Quality save), so a change applies there and never to
/// a connection that is up, nor to the one quiet retry that replaces a
/// connection that dropped: that retry rebuilds the backend that was running
/// (`init(builtAs:)`, `VNCMonitorSession`).
enum VNCBackendChoice: String, CaseIterable, Identifiable, Decodable {
    case royalVNC = "royalvnc"
    case plusRFB = "plusrfb"

    /// The key `AppSettings` writes and `current` reads.
    static let defaultsKey = "vncBackendChoice"

    var id: String { rawValue }

    /// The picker's label.
    var label: String {
        switch self {
        case .royalVNC: return "RoyalVNC (shipping)"
        case .plusRFB: return "PlusRFB (ours, new)"
        }
    }

    /// The stored choice. Nothing stored, or a value this build does not
    /// know: RoyalVNC.
    static func stored(in defaults: UserDefaults) -> VNCBackendChoice {
        defaults.string(forKey: defaultsKey).flatMap(VNCBackendChoice.init(rawValue:)) ?? .royalVNC
    }

    /// The choice in the standard defaults, which `AppSettings` writes.
    static var current: VNCBackendChoice {
        stored(in: .standard)
    }

    /// The backend for a connect a person starts to this monitor, as
    /// Settings says now: PlusARD for a Mac when a tester chose it under
    /// Mac monitor backend, otherwise this switch's choice. The Monitor's
    /// factory.
    @MainActor
    static func backend(for server: Server) -> any RemoteDesktopBackend {
        if server.effectiveVNCHostKind == .mac, VNCMacBackendChoice.current == .plusARD {
            return VNCMacBackendChoice.makePlusARD(for: server)
        }
        return current.makeBackend(for: server)
    }

    /// A new backend of the kind that built `dropped`, for the same monitor:
    /// the one quiet retry after a drop. PlusARD's starts from the saved
    /// entry's mode again, so a connection the end card made without
    /// encryption is not made again by itself. Nil for any other backend (a
    /// test's).
    @MainActor
    static func rebuilt(like dropped: any RemoteDesktopBackend, for server: Server) -> (any RemoteDesktopBackend)? {
        if dropped is PlusARDBackend {
            return VNCMacBackendChoice.makePlusARD(for: server)
        }
        return VNCBackendChoice(builtAs: dropped)?.makeBackend(for: server)
    }

    /// The choice that built `backend`, read from the object; nil for any
    /// other backend (PlusARD's, or a test's).
    @MainActor
    init?(builtAs backend: any RemoteDesktopBackend) {
        if backend is PlusRFBBackend {
            self = .plusRFB
        } else if backend is RoyalVNCConnectionAdapter {
            self = .royalVNC
        } else {
            return nil
        }
    }

    /// The name of a backend that was built, for the overlay and a perf log:
    /// the choice's raw value, or the type's own name for any other backend
    /// (a test's). Read from the object, not from the setting, so the
    /// overlay cannot name a backend that is not the one running.
    @MainActor
    static func shortName(of backend: any RemoteDesktopBackend) -> String {
        if backend is PlusARDBackend {
            return VNCMacBackendChoice.plusARD.rawValue
        }
        return VNCBackendChoice(builtAs: backend)?.rawValue ?? String(describing: type(of: backend))
    }

    /// Hands what PlusARD learns about a Mac to `learnt` the moment it is
    /// learnt, mapped to the app's record. Nothing for any other backend.
    /// Call it before `connect()`.
    @MainActor
    static func observeHostRecord(of backend: any RemoteDesktopBackend,
                                  _ learnt: @escaping @MainActor (MacHostRecord) -> Void) {
        guard let plusARD = backend as? PlusARDBackend else { return }
        plusARD.onHostRecordChange = { record in
            learnt(MacHostRecord(record))
        }
    }

    /// For the end card's "Try VNC without encryption": one PlusARD
    /// connection to this Mac in plain VNC, the person's choice. Nothing of
    /// it is saved: the mode is set on a copy of the entry.
    @MainActor
    static func unencryptedRetry(for server: Server) -> any RemoteDesktopBackend {
        var once = server
        once.macSessionMode = PlusARDConfiguration.Mode.vnc.rawValue
        return VNCMacBackendChoice.makePlusARD(for: once)
    }

    /// A new, unconnected backend for this monitor.
    @MainActor
    func makeBackend(for server: Server) -> any RemoteDesktopBackend {
        switch self {
        case .royalVNC:
            return RoyalVNCConnectionAdapter(server: server)
        case .plusRFB:
            return PlusRFBBackend(configuration: PlusRFBConfiguration(
                host: server.host, port: server.port, quality: server.effectiveVNCQuality.plusRFBQuality))
        }
    }
}

/// Which client a Mac monitor connects with (Settings → Diagnostics → Mac
/// monitor backend): the Monitor VNC backend's choice, as before PlusARD
/// existed, unless a tester chooses PlusARD, our own Apple Screen Sharing
/// client. Read for every connect a person starts, like that switch.
enum VNCMacBackendChoice: String, CaseIterable, Identifiable {
    case sameAsOthers = "sameasothers"
    case plusARD = "plusard"

    /// The key `AppSettings` writes and `current` reads.
    static let defaultsKey = "vncMacBackendChoice"

    var id: String { rawValue }

    /// The picker's label.
    var label: String {
        switch self {
        case .sameAsOthers: return "Same as Monitor VNC backend"
        case .plusARD: return "PlusARD (ours, new)"
        }
    }

    /// The stored choice. Nothing stored, or a value this build does not
    /// know: the other monitors' backend.
    static func stored(in defaults: UserDefaults) -> VNCMacBackendChoice {
        defaults.string(forKey: defaultsKey).flatMap(VNCMacBackendChoice.init(rawValue:)) ?? .sameAsOthers
    }

    /// The choice in the standard defaults, which `AppSettings` writes.
    static var current: VNCMacBackendChoice {
        stored(in: .standard)
    }

    /// What PlusARD is told about this Mac: the monitor's Quality, never a
    /// clipboard, the mode pinned in the edit form (Automatic when none is,
    /// or one this build does not know), the host record kept with the
    /// monitor, and plain VNC by itself only on a Mac that never proved
    /// itself.
    static func configuration(for server: Server) -> PlusARDConfiguration {
        PlusARDConfiguration(
            host: server.host, port: server.port,
            quality: server.effectiveVNCQuality.plusARDQuality,
            clipboard: .off,
            mode: server.macSessionMode.flatMap(VNCMacSessionMode.init(rawValue:))?.plusARDMode ?? .automatic,
            hostRecord: server.macHostRecord.map(PlusARDConfiguration.HostRecord.init) ?? .init(),
            unencryptedFallback: .ifNeverProved)
    }

    /// A new, unconnected PlusARD backend for this Mac monitor.
    @MainActor
    static func makePlusARD(for server: Server) -> any RemoteDesktopBackend {
        PlusARDBackend(configuration: configuration(for: server))
    }
}

/// The edit form's Session picker for a Mac (beta builds): each mode PlusARD
/// can be pinned to, saved as its raw value in `Server.macSessionMode`.
enum VNCMacSessionMode: String, CaseIterable, Identifiable {
    case automatic
    case standard
    case standardBasic
    case vnc

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .standard: return "Standard"
        case .standardBasic: return "Standard (basic)"
        case .vnc: return "VNC, not encrypted"
        }
    }

    /// The same mode in PlusARD's terms.
    var plusARDMode: PlusARDConfiguration.Mode {
        switch self {
        case .automatic: return .automatic
        case .standard: return .standard
        case .standardBasic: return .standardBasic
        case .vnc: return .vnc
        }
    }
}

extension MacHostRecord {
    init(_ record: PlusARDConfiguration.HostRecord) {
        self.init(hasProvedAccount: record.hasProvedAccount, publicKeyDigest: record.publicKeyDigest.map { Data($0) })
    }
}

extension PlusARDConfiguration.HostRecord {
    init(_ record: MacHostRecord) {
        self.init(hasProvedAccount: record.hasProvedAccount, publicKeyDigest: record.publicKeyDigest.map { [UInt8]($0) })
    }
}

extension VNCQuality {
    /// The same preset name in PlusARD's terms.
    var plusARDQuality: PlusARDConfiguration.Quality {
        switch self {
        case .sharp: return .sharp
        case .balanced: return .balanced
        case .fast: return .fast
        }
    }
}

extension VNCQuality {
    /// The same preset name in PlusRFB's terms. What each asks a host for is
    /// the client's own (its presets differ from `VNCQualityPreset`'s).
    var plusRFBQuality: PlusRFBConfiguration.Quality {
        switch self {
        case .sharp: return .sharp
        case .balanced: return .balanced
        case .fast: return .fast
        }
    }
}
#endif
