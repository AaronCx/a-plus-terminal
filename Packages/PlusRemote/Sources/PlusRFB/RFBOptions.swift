import Foundation

/// What a test, a benchmark or another target of this package may turn on a
/// PlusRFB connection. An app cannot see any of it: an app chooses a host, a
/// port and a quality, and the rest follows from those.
///
/// An option exists here from the commit that first reads it. Options for
/// what is not built yet (the JPEG pool, Fence and continuous updates)
/// arrive with that code.
package struct RFBOptions: Sendable {
    /// The pixel format to set. Nil: the quality's own. A test sets
    /// `.bits8` here, a format no quality asks for.
    package var pixelFormat: RFBPixelFormatChoice?

    /// The numbers to list in SetEncodings, most preferred first. Nil: the
    /// list of docs/protocol/rfb.md, section 16.1, as far as it is built. A
    /// test names one encoding. Raw may arrive whatever the list says.
    package var encodings: [Int32]?

    /// The security types the client takes, most preferred first: the first
    /// of them that a host offers is chosen (rfb.md 15.3, row 1). A list
    /// without type 30, the login with an account's name, takes nothing from
    /// a host that offers 30, type 2 included, so that an account's password
    /// is never sent as a type 2 response.
    package var securityOrder: [UInt8]

    /// The highest minor version the client answers with: 8, or 7 or 3 for a
    /// test of the older handshakes (rfb.md 3.3).
    package var highestVersion: Int

    /// The area update requests name. Nil: the whole framebuffer. A live
    /// test asks for a region that stands still.
    package var requestRegion: PixelRect?

    /// Every bound of rfb.md 19. A test lowers one to reach it with a small
    /// input.
    package var limits: RFBLimits

    /// The time in nanoseconds on a clock that never runs backwards. A test
    /// supplies its own.
    package var clock: @Sendable () -> UInt64

    /// Where the account login's random bytes come from: the system's
    /// generator. A test supplies bytes it knows, to compare a login with a
    /// worked example byte for byte.
    package var random: @Sendable (UnsafeMutableRawBufferPointer) -> Bool

    /// What a connection uses unless a test says otherwise.
    package static let standard = RFBOptions(
        pixelFormat: nil,
        encodings: nil,
        securityOrder: [RFBNumbers.SecurityType.none, RFBNumbers.SecurityType.diffieHellman,
                        RFBNumbers.SecurityType.vncAuthentication],
        highestVersion: RFBNumbers.Version.minor8,
        requestRegion: nil,
        limits: .standard,
        clock: { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) },
        random: AppleDHLogin.systemRandom)
}

/// The three pixel formats the client can ask a host for
/// (docs/protocol/rfb.md, section 4.4).
package enum RFBPixelFormatChoice: Sendable, Equatable, CaseIterable {
    /// 32 bits a pixel, 8 bits a colour: the primary format.
    case bits32
    /// 16 bits a pixel: 5, 6 and 5 bits.
    case bits16
    /// 8 bits a pixel: 3, 3 and 2 bits.
    case bits8
}

/// A rectangle in framebuffer pixels, from the top-left corner. A plain
/// value: nothing about it is checked until `isInside(width:height:)` is
/// asked.
package struct PixelRect: Sendable, Equatable {
    package var x: Int
    package var y: Int
    package var width: Int
    package var height: Int

    package init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Whether the whole rectangle lies inside a framebuffer of this size
    /// (rfb.md 7.1, rule 1; 19, rows 7 and 8). A rectangle of no width or no
    /// height is inside when its corner is. Written so that no sum can
    /// overflow, whatever the four numbers are.
    package func isInside(width bound: Int, height boundHeight: Int) -> Bool {
        guard x >= 0, y >= 0, width >= 0, height >= 0 else { return false }
        guard width <= bound, height <= boundHeight else { return false }
        return x <= bound - width && y <= boundHeight - height
    }
}
