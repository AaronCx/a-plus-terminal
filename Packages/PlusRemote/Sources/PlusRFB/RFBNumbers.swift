/// Every number of the RFB protocol that PlusRFB uses, by name.
///
/// Each one is written in docs/protocol/rfb.md first, with its source; the
/// comment beside it names the section ("rfb.md 5.5"). Section 16 of those
/// notes is the same list in prose. A number that is not in the notes does
/// not go here.
///
/// Having a name here does not mean the client uses a number yet. What it
/// lists in SetEncodings, and which message types it accepts, is decided
/// where the list is built, and a number goes into that list only in the
/// commit that brings its decoder or its handler (rfb.md 2.4, 16.1).
///
/// Limits of our own choosing are not protocol numbers: they are in
/// `RFBLimits` (rfb.md 19).
enum RFBNumbers {
    /// The port registered for RFB. rfb.md 2.1, 16.2.
    static let registeredPort = 5900

    /// The version message and the versions it can name. rfb.md 3.2, 3.3.
    enum Version {
        /// Each side sends exactly this many bytes. rfb.md 3.2.
        static let messageLength = 12
        /// The only major version ever published. rfb.md 3.3.
        static let major = 3
        /// The three published minor versions. rfb.md 3.2, 3.3.
        static let minor3 = 3
        static let minor7 = 7
        static let minor8 = 8
        /// The minor version a Mac's Screen Sharing greets with; it marks an
        /// Apple host. rfb.md 3.3, 15.1, 16.2.
        static let appleMinor = 889
    }

    /// Security types. rfb.md 3.4.
    enum SecurityType {
        /// Never a choice; ignored in a list. rfb.md 3.4.
        static let invalid: UInt8 = 0
        /// rfb.md 3.6.
        static let none: UInt8 = 1
        /// rfb.md 3.7.
        static let vncAuthentication: UInt8 = 2
        /// Diffie-Hellman authentication, the login with a name and a
        /// password that a Mac offers. rfb.md 3.4, 15.2.
        static let diffieHellman: UInt8 = 30
    }

    /// Security type 30, the login with an account's name and password.
    /// rfb.md 15.2.
    enum AppleLogin {
        /// The generator and the key size, two bytes each, before the prime.
        static let headerLength = 4
        /// The block that carries the name and the password, plain and
        /// encrypted.
        static let blockLength = 128
        /// Where the password begins in the block; the name begins at 0.
        static let passwordOffset = 64
        /// The AES key: the MD5 digest of the shared secret.
        static let keyLength = 16
    }

    /// VNC authentication. rfb.md 3.7.
    enum VNCAuthentication {
        /// The challenge, and the response, in bytes.
        static let challengeLength = 16
        /// The password bytes that take part; the rest is ignored.
        static let keyLength = 8
    }

    /// The status word of SecurityResult. rfb.md 3.8.
    enum SecurityResult {
        static let accepted: UInt32 = 0
        static let failed: UInt32 = 1
        /// Only the community specification has it; we word it as "too many
        /// attempts" and treat every value but 0 as a refusal.
        static let tooManyAttempts: UInt32 = 2
    }

    /// Sizes of the fixed parts of the handshake's last two messages.
    enum Init {
        /// What we send as ClientInit: shared, always. rfb.md 3.9.
        static let sharedFlag: UInt8 = 1
        /// ServerInit up to and including the name's length. rfb.md 3.10.
        static let serverInitFixedLength = 24
        /// The pixel format, wherever it appears. rfb.md 4.1.
        static let pixelFormatLength = 16
    }

    /// The type byte of each message the client sends. rfb.md 2.5, 16.2.
    enum ClientMessageType {
        /// rfb.md 5.1.
        static let setPixelFormat: UInt8 = 0
        /// rfb.md 5.2.
        static let setEncodings: UInt8 = 2
        /// rfb.md 5.3.
        static let framebufferUpdateRequest: UInt8 = 3
        /// rfb.md 5.4.
        static let keyEvent: UInt8 = 4
        /// rfb.md 5.5.
        static let pointerEvent: UInt8 = 5
        /// rfb.md 5.6.
        static let clientCutText: UInt8 = 6
        /// rfb.md 12.4.
        static let enableContinuousUpdates: UInt8 = 150
        /// rfb.md 12.2.
        static let fence: UInt8 = 248
        /// rfb.md 11.2.
        static let setDesktopSize: UInt8 = 251
    }

    /// The type byte of each message the client accepts. rfb.md 2.5, 6.5,
    /// 16.2. Any other value ends the connection: its length is unknown.
    enum ServerMessageType {
        /// rfb.md 6.1.
        static let framebufferUpdate: UInt8 = 0
        /// rfb.md 6.2.
        static let setColourMapEntries: UInt8 = 1
        /// rfb.md 6.3.
        static let bell: UInt8 = 2
        /// rfb.md 6.4.
        static let serverCutText: UInt8 = 3
        /// Accepted only when ContinuousUpdates was listed. rfb.md 12.4.
        static let endOfContinuousUpdates: UInt8 = 150
        /// Accepted only when Fence was listed. rfb.md 12.2.
        static let fence: UInt8 = 248
    }

    /// Sizes of messages and of their fixed parts, in bytes. rfb.md 2.5.
    enum MessageLength {
        /// rfb.md 5.1.
        static let setPixelFormat = 20
        /// Before the list; each entry is 4 more. rfb.md 5.2.
        static let setEncodingsHeader = 4
        /// rfb.md 5.3.
        static let framebufferUpdateRequest = 10
        /// rfb.md 5.4.
        static let keyEvent = 8
        /// rfb.md 5.5.
        static let pointerEvent = 6
        /// Type, padding and length, in both directions. rfb.md 5.6, 6.4.
        static let cutTextHeader = 8
        /// Type, padding and the number of rectangles. rfb.md 6.1.
        static let framebufferUpdateHeader = 4
        /// Position, size and encoding of one rectangle. rfb.md 6.1.
        static let rectangleHeader = 12
        /// Type, padding, first colour and count. rfb.md 6.2.
        static let setColourMapEntriesHeader = 6
        /// One colour of SetColourMapEntries. rfb.md 6.2.
        static let colourMapEntry = 6
        /// The source position of a CopyRect. rfb.md 7.3.
        static let copyRectSource = 4
        /// The length that opens a ZRLE rectangle's data. rfb.md 7.7.
        static let zrleLength = 4
    }

    /// Encodings: what a rectangle's data is. Sent as S32. rfb.md 7, 9.1,
    /// 16.1.
    enum Encoding {
        /// rfb.md 7.2.
        static let raw: Int32 = 0
        /// rfb.md 7.3.
        static let copyRect: Int32 = 1
        /// rfb.md 7.4.
        static let hextile: Int32 = 5
        /// rfb.md 9.1.
        static let tight: Int32 = 7
        /// rfb.md 7.7.
        static let zrle: Int32 = 16
    }

    /// Pseudo-encodings: rectangles that carry no pixels of the framebuffer,
    /// and numbers that only announce something. Sent as S32. rfb.md 8,
    /// 16.1. The two pointer-position numbers are absent on purpose: no
    /// layout has a source we may rely on (rfb.md 8.5).
    enum PseudoEncoding {
        /// rfb.md 8.1.
        static let cursor: Int32 = -239
        /// rfb.md 8.2.
        static let desktopSize: Int32 = -223
        /// rfb.md 8.3.
        static let lastRect: Int32 = -224
        /// rfb.md 11.1.
        static let extendedDesktopSize: Int32 = -308
        /// rfb.md 12.1.
        static let fence: Int32 = -312
        /// rfb.md 12.1.
        static let continuousUpdates: Int32 = -313
        /// JPEG quality level 0; level n, from 0 to 9, is this plus n.
        /// rfb.md 10.1.
        static let jpegQualityLevel0: Int32 = -32
        /// Compression level 0; level n, from 0 to 9, is this plus n.
        /// rfb.md 10.2.
        static let compressionLevel0: Int32 = -256
        /// The highest level of either kind. rfb.md 10.1, 10.2.
        static let highestLevel: Int32 = 9
    }

    /// Bits of the button mask of a PointerEvent. rfb.md 5.5. Bit 7 is never
    /// set.
    enum PointerMask {
        static let left: UInt8 = 0x01
        static let middle: UInt8 = 0x02
        static let right: UInt8 = 0x04
        static let wheelUp: UInt8 = 0x08
        static let wheelDown: UInt8 = 0x10
        /// The two horizontal bits are the community specification's alone.
        static let wheelLeft: UInt8 = 0x20
        static let wheelRight: UInt8 = 0x40
    }

    /// Hextile. rfb.md 7.4.
    enum Hextile {
        /// A tile is at most this many pixels wide and high.
        static let tileSide = 16
        /// The five bits of a tile's mask.
        static let raw: UInt8 = 1
        static let backgroundSpecified: UInt8 = 2
        static let foregroundSpecified: UInt8 = 4
        static let anySubrects: UInt8 = 8
        static let subrectsColoured: UInt8 = 16
        /// Every bit that has a meaning. A mask with another bit set and the
        /// raw bit clear is a protocol error. rfb.md 7.4, 19 row 9.
        static let definedBits: UInt8 = 0x1f
    }

    /// ZRLE. rfb.md 7.6, 7.7.
    enum ZRLE {
        /// A tile is at most this many pixels wide and high. rfb.md 7.7.
        static let tileSide = 64
        /// Subencodings. rfb.md 7.6.
        static let raw: UInt8 = 0
        static let solid: UInt8 = 1
        /// 2 to 16: a packed palette of that many colours.
        static let packedPalette: ClosedRange<UInt8> = 2...16
        static let plainRunLength: UInt8 = 128
        /// 130 to 255: a palette of the value less 128, then runs.
        static let paletteRunLength: ClosedRange<UInt8> = 130...255
        /// The top bit of a subencoding: the tile is run-length encoded.
        static let runLengthBit: UInt8 = 0x80
        /// A byte of a run length that says another byte follows.
        static let runLengthContinues: UInt8 = 255
    }

    /// Tight. rfb.md 9.
    enum Tight {
        /// The low four bits of the compression-control byte: one reset bit
        /// per zlib stream. rfb.md 9.3.
        static let resetBits: UInt8 = 0x0f
        /// The high four bits, as they stand in the byte. rfb.md 9.3.
        static let typeBits: UInt8 = 0xf0
        static let fill: UInt8 = 0x80
        static let jpeg: UInt8 = 0x90
        /// Clear for basic compression. rfb.md 9.3.
        static let notBasicBit: UInt8 = 0x80
        /// Basic compression: a filter byte follows. rfb.md 9.3.
        static let filterByteFollows: UInt8 = 0x40
        /// Basic compression: bits 5 and 4 are the stream's number.
        /// rfb.md 9.3.
        static let streamShift: UInt8 = 4
        static let streamMask: UInt8 = 0x03
        /// The number of zlib streams. rfb.md 9.10.
        static let streamCount = 4
        /// Filter bytes. rfb.md 9.9.
        static let filterCopy: UInt8 = 0
        static let filterPalette: UInt8 = 1
        static let filterGradient: UInt8 = 2
        /// Filtered data shorter than this is sent as it is. rfb.md 9.10.
        static let uncompressedBelow = 12
        /// The largest compact length: 22 bits. rfb.md 9.8.
        static let compactLengthMaximum = 4_194_303
        /// The most colours a palette holds. rfb.md 9.9.
        static let paletteMaximum = 256
    }

    /// The fence message. rfb.md 12.2.
    enum Fence {
        static let blockBefore: UInt32 = 1 << 0
        static let blockAfter: UInt32 = 1 << 1
        static let syncNext: UInt32 = 1 << 2
        static let request: UInt32 = 1 << 31
        /// The bits an answer may keep: the three we understand.
        /// rfb.md 12.5.
        static let understoodBits: UInt32 = 0x7
        /// The largest payload the protocol allows.
        static let payloadMaximum = 64
        /// Type, padding, flags and the payload's length.
        static let headerLength = 9
    }

    /// ExtendedDesktopSize and SetDesktopSize. rfb.md 11.1, 11.2.
    enum DesktopSize {
        /// The reason, carried in the rectangle's x.
        static let reasonServer: UInt16 = 0
        static let reasonThisClient: UInt16 = 1
        static let reasonOtherClient: UInt16 = 2
        /// The status, carried in the rectangle's y: only 0 is success.
        static let statusCarriedOut: UInt16 = 0
        /// The number of screens and its padding, before the screens.
        static let screenListHeader = 4
        /// One screen: id, x, y, width, height, flags.
        static let screenEntry = 16
    }

    /// The keysyms that are replaced on the way out for a host that greeted
    /// with `Version.appleMinor`. Only the vendored kit says a Mac wants
    /// them: to be confirmed by our own observation. rfb.md 15.5 row 11,
    /// 15.6 row 9, 16.2.
    enum AppleModifier {
        static let altLeft: UInt32 = 0xffe9
        static let altRight: UInt32 = 0xffea
        static let superLeft: UInt32 = 0xffeb
        static let superRight: UInt32 = 0xffec
        /// What Alt is sent as.
        static let metaLeft: UInt32 = 0xffe7
        static let metaRight: UInt32 = 0xffe8
        /// What Super is sent as.
        static let hyperLeft: UInt32 = 0xffed
        static let hyperRight: UInt32 = 0xffee
    }
}
