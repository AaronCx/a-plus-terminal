// swift-tools-version: 6.0

// VENDORED for a+Terminal — RoyalVNCKit 1.1.0, upstream commit
// 92d4427c73817d8f849bb289ff190aa4b40c44ea of
// https://github.com/royalapplications/royalvnc (MIT). Source targets are
// verbatim; this manifest is patched for a deterministic, minimal iOS build:
//   * CryptoSwift fork pinned by revision (upstream uses a floating branch,
//     which SPM also forbids in version-pinned dependencies — the reason
//     this package is vendored instead of referenced by tag).
//   * swift-jpeg / swift-png dropped: upstream only uses them on
//     Linux/Windows/Android, and 4.5.x pulled unvetted transitives.
//   * Windows-only vendored zlib removed (Apple platforms link system libz).
//   * Library product made STATIC (upstream ships `type: .dynamic` for its
//     C-bindings distribution): the XcodeGen-generated project embeds no
//     Frameworks/ for dynamic SPM products, so the archived app referenced
//     @rpath/RoyalVNCKit.framework that wasn't in the bundle — dyld abort at
//     launch on device (the simulator masks it by resolving @rpath into the
//     build products dir). Static links the code into the app binary; the
//     test bundle compiles against it with `link: false`, the Citadel
//     pattern.
// Source patches (each marked "a+Terminal VENDOR PATCH" in place):
//   * PointerPos pseudo-encoding (-232, UltraVNC extension) implemented and
//     advertised alongside Cursor: new PointerPosEncoding.swift, plumbed
//     through VNCFramebuffer(+Delegate) and VNCConnection(+Framebuffer,
//     +Delegate, Delegate protocol + conformer stubs) as
//     connection(_:didMovePointerToX:y:). Rationale: macOS Screen Sharing
//     composites no cursor into the framebuffer regardless of what the
//     client advertises (field-verified on build 33), so a visible remote
//     cursor requires client-side rendering — Cursor gives the shape,
//     PointerPos (when the server supports it) or locally injected input
//     gives the position.
//   * Unicode keysyms in VNCKeyCode.withCharacter (SDK/Input/VNCKeyCode.swift):
//     a non-ASCII character's scalars at or above U+0100 are sent as
//     0x01000000 | code point (RFC 6143 §7.5.4); below that the keysym is the
//     code point. Upstream sent the bare code point for all of them, which
//     outside Latin-1 is an undefined or different keysym, so such text
//     mistyped on the host.
//   * Per-message framebuffer update hook: VNCConnection.framebufferUpdateHandler
//     with VNCConnection.FramebufferUpdateInfo (the frame rectangles' encoding
//     types and the message's total wall time: socket wait, decoding and the
//     delegate callbacks made during it) and the opt-in
//     VNCConnection.measuresFramebufferUpdateReads, which measures the
//     message's socket reads and so fills in the info's other two fields: the
//     time spent waiting on the socket (readWaitDuration) and the byte count.
//     The handler is called on the receive task after a whole
//     FramebufferUpdate message is decoded and before the next
//     FramebufferUpdateRequest is sent. Upstream's delegate fires once per
//     rectangle with no message boundary, so this is the SDK's only
//     end-of-message signal, and the only place the encodings a server
//     actually uses, the time a message takes, how much of that was socket
//     wait and the bytes received are exposed. New
//     VNCConnection+FramebufferUpdateHook.swift (the info type, the receive
//     wrapper, the measuring reader); two properties in VNCConnection.swift;
//     the call site in VNCConnection+Receive.swift. With no handler set the
//     receive path is upstream's plus one nil check; with a handler and
//     measuring off it adds two clock reads per message and no reader wrapper.
//   * VNCFramebuffer.ioSurface made public (upstream: internal;
//     Framebuffer/VNCFramebuffer.swift). The app's iOS Metal renderer wraps
//     the surface as an MTLTexture to copy each decoded message into its own
//     texture on the GPU, mirroring upstream's macOS-only
//     VNCCAFramebufferView. Access-level change only, no behavior change.
//   * Per-connection JPEG quality and compression level:
//     VNCConnection.Settings.jpegQualityLevel and .compressionLevel (RFB
//     levels 0...9, clamped), appended to the designated init with defaults
//     6 and 5, the levels upstream hard-coded ("TODO: Make configurable"), so
//     every existing call site compiles unchanged and sends the same bytes.
//     VNCConnection sends them as the JPEGQualityLevel (-32 + level) and
//     CompressionLevel (-256 + level) pseudo-encodings, in the SetEncodings
//     list and in the encodings table, where upstream used the fixed
//     jpegQualityLevel6 and compressionLevel6 (which is RFB level 5:
//     upstream's compressionLevelN case is RFB level N - 1). The app's
//     per-monitor Quality setting picks them (SDK/Connection/Settings.swift,
//     SDK/Connection/VNCConnection.swift).
//   * A lock on the send queue: Queue (Extensions/Queue.swift) is a class
//     with a lock, where upstream has a struct around an array with none,
//     and VNCConnection.clientToServerMessageQueue is a `let`
//     (SDK/Connection/VNCConnection.swift). The app adds key and pointer
//     events on the main thread (keyDown, keyUp and the mouse calls) while
//     the send task removes them (VNCConnection+Send.swift), and the
//     handshake empties the queue once from its own task
//     (VNCConnection+Handshake.swift): unsynchronised access to one array,
//     which the thread sanitizer reports as a Swift access race. With live
//     key and pointer input that overlap lasts for as long as a finger
//     moves, a key repeats or text is typed. The queue's five members keep
//     their names and meanings, so its four call sites are unchanged. The
//     lock is NSLock on Apple platforms and the kit's own Spinlock
//     elsewhere, as in VNCFramebufferMallocAllocator. The app's
//     RoyalVNCSendQueueTests pin it.
// Non-manifest trims: Design/, Bindings/, android scripts (no code targets).

import PackageDescription

let swiftLanguageMode = SwiftLanguageMode.v5

let zTarget = Target.target(name: "Z", linkerSettings: [
    .linkedLibrary("z")
])

let d3desTarget = Target.target(name: "d3des")

let package = Package(
    name: "RoyalVNCKit",

    platforms: [
        .macOS(.v11),
        .iOS(.v15),
        .macCatalyst(.v15),
        .tvOS(.v15),
        .visionOS(.v1)
    ],

    products: [
        .library(
            name: "RoyalVNCKit",
            targets: [ "RoyalVNCKit" ]
        ),

        .executable(name: "RoyalVNCKitDemo",
                    targets: [ "RoyalVNCKitDemo" ])
    ],

    dependencies: [
        .package(url: "https://github.com/royalapplications/CryptoSwift.git", revision: "a59b4d91ebb22011656c830f874fe7152e183a57"),
    ],

    targets: [
        .target(
            name: "RoyalVNCKitC"
        ),

        .target(
            name: "RoyalVNCKit",

            dependencies: [
                "RoyalVNCKitC",
                .byName(name: d3desTarget.name),
                .byName(name: zTarget.name),
                .byName(name: "CryptoSwift"),
            ],

            swiftSettings: [
                .swiftLanguageMode(swiftLanguageMode),

                .unsafeFlags([
                    "-enable-library-evolution"
                ])
            ]
        ),

        d3desTarget,
        zTarget,

        .executableTarget(
            name: "RoyalVNCKitDemo",
            dependencies: [ "RoyalVNCKit" ]
        ),

        .executableTarget(
            name: "RoyalVNCKitCDemo",
            dependencies: [ "RoyalVNCKit" ]
        )
    ]
)
