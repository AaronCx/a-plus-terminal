import PlusRFB
import RemoteCore

/// Both app targets use the same first-party client for every Monitor
/// connection. A saved server carries the quality, never a client choice.
enum VNCBackendFactory {
    static func configuration(for server: Server) -> PlusRFBConfiguration {
        let quality: PlusRFBConfiguration.Quality
        switch server.effectiveVNCQuality {
        case .sharp: quality = .sharp
        case .balanced: quality = .balanced
        case .fast: quality = .fast
        }
        return PlusRFBConfiguration(host: server.host, port: server.port, quality: quality)
    }

    @MainActor
    static func makeBackend(for server: Server) -> PlusRFBBackend {
        PlusRFBBackend(configuration: configuration(for: server))
    }

    #if MESHYY
    /// Record the concrete instance, so test backends cannot be mistaken
    /// for the client used by a real Monitor.
    @MainActor
    static func shortName(of backend: any RemoteDesktopBackend) -> String {
        backend is PlusRFBBackend ? "plusrfb" : String(describing: type(of: backend))
    }
    #endif
}

#if MESHYY
// No Monitor, saved server or credential delegate in the Windows flow.
typealias PCInvitationViewer = PlusRFBBackend.InvitedViewer
#endif
