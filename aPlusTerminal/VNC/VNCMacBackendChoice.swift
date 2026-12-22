#if MESHYY
// Beta only, from its first line to its last: the App Store target compiles
// none of this file, so it links no part of PlusARD. The only app file that
// imports PlusARD (scripts/check-plusremote.sh holds it to that, and to these
// first and last lines). 6f makes PlusARD the Mac's default and deletes the
// switch.
import CoreGraphics
import Foundation
import PlusARD
import RemoteCore

/// Which client a Mac monitor connects with (Settings → Diagnostics → Mac
/// monitor backend): the one every other monitor uses, as before PlusARD
/// existed, unless a tester chooses PlusARD, our own Apple Screen Sharing
/// client. Read by the Monitor's factory for every connect a person starts
/// (opening the Monitor, Retry, Reconnect, a Quality save), so a change
/// applies there and never to a connection that is up, nor to the one quiet
/// retry that replaces a connection that dropped: that retry rebuilds the
/// backend that was running (`rebuilt(like:for:)`, `VNCMonitorSession`).
///
/// The labels say what each choice does and not which client does it: a
/// product name means nothing to the person who reads it.
enum VNCMacBackendChoice: String, CaseIterable, Identifiable {
    case sameAsOthers = "sameasothers"
    case plusARD = "plusard"

    /// The key `AppSettings` writes and `current` reads.
    static let defaultsKey = "vncMacBackendChoice"

    var id: String { rawValue }

    /// The picker's label.
    var label: String {
        switch self {
        case .sameAsOthers: return "Same as other monitors"
        case .plusARD: return "Encrypted (new)"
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

    /// The backend for a connect a person starts to this monitor, as
    /// Settings says now: PlusARD for a Mac when a tester chose it, otherwise
    /// the one every monitor uses. The Monitor's factory.
    @MainActor
    static func backend(for server: Server) -> any RemoteDesktopBackend {
        if server.effectiveVNCHostKind == .mac, current == .plusARD {
            return makePlusARD(for: server)
        }
        return VNCBackendFactory.makeBackend(for: server)
    }

    /// A new backend of the kind that built `dropped`, for the same monitor:
    /// the one quiet retry after a drop. PlusARD's starts from the saved
    /// entry's mode again, so a connection the end card made without
    /// encryption is not made again by itself. Nil for any other backend (a
    /// test's).
    @MainActor
    static func rebuilt(like dropped: any RemoteDesktopBackend, for server: Server) -> (any RemoteDesktopBackend)? {
        if dropped is PlusARDBackend {
            return makePlusARD(for: server)
        }
        return VNCBackendFactory.built(dropped) ? VNCBackendFactory.makeBackend(for: server) : nil
    }

    /// The name of a backend that was built, for the overlay and a perf log:
    /// which protocol it speaks, or the type's own name for any other backend
    /// (a test's). Read from the object, not from the setting, so the overlay
    /// cannot name a backend that is not the one running.
    @MainActor
    static func shortName(of backend: any RemoteDesktopBackend) -> String {
        if backend is PlusARDBackend { return "screen-sharing" }
        return VNCBackendFactory.built(backend) ? "vnc" : String(describing: type(of: backend))
    }

    /// The one place that says which session has which colours: what the
    /// numbers of its framebuffer stand for. PlusARD's session can go over to
    /// video and back, and its framebuffer is what its video says it is,
    /// Display P3, so nothing changes its colour at a turn. That was measured
    /// at one Mac, whose own screen is close to P3 (Q37 in the package's
    /// docs/protocol/ard.md): if a Mac with another screen sends something
    /// else, this line is the one to change. Every other session is plain
    /// VNC and shown as sRGB, a Mac's as well, which looks duller than it is.
    @MainActor
    static func surfaceColourSpace(of backend: any RemoteDesktopBackend) -> CGColorSpace {
        backend is PlusARDBackend ? VNCVideoPainter.colourSpace : VNCFramebufferRenderer.plainColourSpace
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
        return makePlusARD(for: once)
    }

    /// What PlusARD is told about this Mac: the monitor's Quality, never a
    /// clipboard, the mode pinned in the edit form (Automatic when none is,
    /// or one this build does not know), the host record kept with the
    /// monitor, plain VNC by itself only on a Mac that never proved itself, and
    /// video (Apple's High Performance) unless the monitor's Quality is Fast.
    static func configuration(for server: Server) -> PlusARDConfiguration {
        PlusARDConfiguration(
            host: server.host, port: server.port,
            quality: server.effectiveVNCQuality.plusARDQuality,
            clipboard: .off,
            mode: server.macSessionMode.flatMap(VNCMacSessionMode.init(rawValue:))?.plusARDMode ?? .automatic,
            hostRecord: server.macHostRecord.map(PlusARDConfiguration.HostRecord.init) ?? .init(),
            unencryptedFallback: .ifNeverProved,
            highPerformance: server.effectiveVNCQuality != .fast)
    }

    /// What a connection to this Mac may do by itself is go on with plain VNC,
    /// where the account's password goes to a computer that has not proved who
    /// it is: only in Automatic, and only as long as no computer at this
    /// address ever proved itself (`Attempts.mayFallBack` in PlusARD).
    static func mayGoOnUnencrypted(_ server: Server) -> Bool {
        let configuration = configuration(for: server)
        return configuration.mode == .automatic && !configuration.hostRecord.hasProvedAccount
            && configuration.unencryptedFallback == .ifNeverProved
    }

    /// The edit form's words about the sign-in of a Mac with PlusARD, for the
    /// entry as it would be saved. They promise only what `configuration`
    /// holds to. Nil when the person pinned plain VNC: the Session footer
    /// says what that means.
    static func signInNote(for server: Server) -> String? {
        if configuration(for: server).mode == .vnc { return nil }
        if mayGoOnUnencrypted(server) {
            return "The app asks for an encrypted session first: in it the Mac proves that it knows the account, and the password itself never leaves this phone. A computer that has never done so here may not offer it. The app may then go on with plain VNC, not encrypted, and the password goes to a computer that has not proved who it is. To rule that out, choose Standard under Session."
        }
        return "The session is encrypted, and the Mac proves that it knows the account before the session goes on; the password itself never leaves this phone."
    }

    /// The footer of the edit form's Session picker.
    static func sessionNote(for server: Server) -> String {
        if configuration(for: server).mode == .vnc {
            return "Your password then goes to this Mac without its proof of who it is, and the screen is not encrypted."
        }
        return "Automatic starts with the encrypted Standard session and steps down to the basic encrypted session when the Mac sends something this app cannot read. With a computer that has never proved who it is, it may also go on with plain VNC, not encrypted, and the password then goes to that computer; the Monitor says so when it happens. Standard and Standard (basic) never do that by themselves. Applies when Settings › Diagnostics › Mac monitor backend is Encrypted (new)."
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
#endif
