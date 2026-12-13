/// Where a PlusRFB connection goes and what it asks the host for. The
/// credential and the frame sink are not part of it: they go through
/// `RemoteDesktopBackend`.
public struct PlusRFBConfiguration: Sendable, Equatable {
    /// What the host is asked for, sent once, at the handshake. Each is a
    /// wish: a host is free to send what it likes among the encodings the
    /// client can read. Another quality is another connection.
    public enum Quality: String, Sendable, Equatable, CaseIterable {
        /// Full colour, with the host asked to spend little on compression.
        case sharp
        /// Full colour, with more compression.
        case balanced
        /// 16 bits a pixel and the most compression, for a slow link.
        case fast
    }

    /// The host's name or address.
    public var host: String
    /// The host's TCP port. A number that is not a port ends the connection
    /// with an error that says so.
    public var port: Int
    public var quality: Quality

    public init(host: String, port: Int = 5900, quality: Quality = .balanced) {
        self.host = host
        self.port = port
        self.quality = quality
    }
}

// MARK: The presets

/// What a quality means on the wire (docs/protocol/rfb.md, sections 4.4,
/// 10.2 and 16.1).
struct QualityPreset: Sendable, Equatable {
    var pixelFormat: RFBPixelFormatChoice
    /// 0 to 9: the trade between the host's work and the link's.
    var compressionLevel: Int32
    // The JPEG quality level joins this table with the encoding that
    // carries JPEG.

    /// The numbers of SetEncodings, most preferred first: the list of
    /// rfb.md 16.1 as far as it is built. A number is added in the commit
    /// that brings the code which reads what it lets a host send, because a
    /// rectangle the client cannot read cannot be stepped over (rfb.md 2.4).
    /// Not built yet: Tight and its JPEG quality level, ExtendedDesktopSize,
    /// ContinuousUpdates and Fence.
    var encodings: [Int32] {
        [
            RFBNumbers.Encoding.copyRect,
            RFBNumbers.Encoding.zrle,
            RFBNumbers.Encoding.hextile,
            RFBNumbers.Encoding.raw,
            RFBNumbers.PseudoEncoding.cursor,
            RFBNumbers.PseudoEncoding.desktopSize,
            RFBNumbers.PseudoEncoding.lastRect,
            // A hint that brings no rectangle of its own.
            RFBNumbers.PseudoEncoding.compressionLevel0
                + min(max(0, compressionLevel), RFBNumbers.PseudoEncoding.highestLevel),
        ]
    }
}

extension PlusRFBConfiguration.Quality {
    /// The levels are those of rfb.md 10.2.
    var preset: QualityPreset {
        switch self {
        case .sharp: return QualityPreset(pixelFormat: .bits32, compressionLevel: 2)
        case .balanced: return QualityPreset(pixelFormat: .bits32, compressionLevel: 6)
        case .fast: return QualityPreset(pixelFormat: .bits16, compressionLevel: 9)
        }
    }
}
