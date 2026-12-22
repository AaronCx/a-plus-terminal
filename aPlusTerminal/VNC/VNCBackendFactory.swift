import PlusRFB
import RemoteCore

/// The VNC client behind every monitor, in both app targets, and the only
/// file that imports it (scripts/check-plusremote.sh). A Mac monitor of a beta
/// build can have another client: `VNCMacBackendChoice`.
enum VNCBackendFactory {
    /// What the client is told about this monitor: its address and its
    /// Quality. The app never sends a clipboard.
    static func configuration(for server: Server) -> PlusRFBConfiguration {
        let quality: PlusRFBConfiguration.Quality
        switch server.effectiveVNCQuality {
        case .sharp: quality = .sharp
        case .balanced: quality = .balanced
        case .fast: quality = .fast
        }
        return PlusRFBConfiguration(host: server.host, port: server.port, quality: quality)
    }

    /// A new, unconnected backend for this monitor.
    @MainActor
    static func makeBackend(for server: Server) -> any RemoteDesktopBackend {
        PlusRFBBackend(configuration: configuration(for: server))
    }

    #if MESHYY
    /// Whether `makeBackend(for:)` built `backend`: read from the object, not
    /// from a setting.
    @MainActor
    static func built(_ backend: any RemoteDesktopBackend) -> Bool {
        backend is PlusRFBBackend
    }
    #endif
}
