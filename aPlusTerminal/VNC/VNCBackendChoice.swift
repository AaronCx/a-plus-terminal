#if MESHYY
// Beta only, from its first line to its last: the App Store target compiles
// none of this file, so it links no part of PlusRFB. The only app file that
// imports PlusRFB (scripts/check-plusremote.sh holds it to that, and to
// these first and last lines). Step 5 makes PlusRFB the default and deletes
// the switch.
import Foundation
import PlusRFB
import RemoteCore

/// Which client a Monitor connects with (Settings → Diagnostics → Monitor
/// VNC backend): RoyalVNC unless a tester chooses PlusRFB. Read by the
/// Monitor's factory for every new connection, so a change applies at the
/// next connect or reconnect and never to a connection that is up.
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
