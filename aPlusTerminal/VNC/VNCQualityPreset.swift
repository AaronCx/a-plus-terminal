import RoyalVNCKit

/// What a monitor's Quality setting asks the server for. Sent once, at the
/// handshake (pixel format, then the encoding list), which is why a Quality
/// change reconnects the monitor: the SDK's `updateColorDepth(_:)` changes
/// the pixel format without re-sending the encodings that depend on it.
///
/// Levels are RFB levels, passed straight to the SDK (vendor patch, see the
/// header of Vendor/royalvnc/Package.swift):
///   - JPEG quality, 0 (smallest) to 9 (best). The server only uses it for
///     Tight rectangles, so it matters only while Tight is negotiated, which
///     needs 24-bit colour: the SDK drops Tight (and ZRLE) at 16-bit.
///   - Compression, 0 (fastest) to 9 (smallest): zlib effort for Tight's and
///     ZRLE's lossless rectangles.
struct VNCQualityPreset: Equatable {
    let colorDepth: VNCConnection.Settings.ColorDepth
    let jpegQualityLevel: UInt8
    let compressionLevel: UInt8
    let frameEncodings: [VNCFrameEncodingType]

    /// The SDK's default list without CoRRE, for every preset. CoRRE is left
    /// out because the SDK decodes it with its RRE decoder (16-bit subrect
    /// fields where CoRRE sends 8-bit), so a server that picked it would
    /// desync the stream. The SDK adds CopyRect (first) and Raw (last) itself.
    static let frameEncodings: [VNCFrameEncodingType] = [.tight, .zlib, .zrle, .hextile, .rre]

    static func preset(for quality: VNCQuality) -> VNCQualityPreset {
        switch quality {
        case .sharp:
            return VNCQualityPreset(colorDepth: .depth24Bit, jpegQualityLevel: 8, compressionLevel: 2,
                                    frameEncodings: frameEncodings)
        case .balanced:
            // Compression 6, one above the SDK's old fixed level (5).
            return VNCQualityPreset(colorDepth: .depth24Bit, jpegQualityLevel: 6, compressionLevel: 6,
                                    frameEncodings: frameEncodings)
        case .fast:
            // 24-bit, not the 16-bit first planned: at 16-bit the SDK drops
            // Tight, so no JPEG, and TigerVNC falls back to Hextile, which the
            // SDK reads a few bytes per socket read. Measured at 1920x1080
            // against scripts/vnc-perf (simulator, debug build, 40 s runs):
            // on an emulated 20 Mbit/s, 40 ms round-trip link, 16-bit drew 0
            // to 1 frame in 40 s (its first full frame took 39 s), 24-bit
            // with JPEG 4 drew 8.5 fps at 1.1 to 1.2 MB/s; on loopback,
            // 16-bit drew 1 to 2 frames in 40 s, 24-bit 11 to 42 fps.
            return VNCQualityPreset(colorDepth: .depth24Bit, jpegQualityLevel: 4, compressionLevel: 9,
                                    frameEncodings: frameEncodings)
        }
    }
}

extension VNCQuality {
    var preset: VNCQualityPreset {
        VNCQualityPreset.preset(for: self)
    }
}
