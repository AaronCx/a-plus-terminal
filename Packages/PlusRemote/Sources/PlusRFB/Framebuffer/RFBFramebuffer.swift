import Foundation
import IOSurface
import RemoteCore

/// The remote screen as PlusRFB decodes it: one IOSurface, 32-bit BGRA, rows
/// top-down, a row stride of exactly `pixelWidth * 4` bytes, and the fourth
/// byte of every pixel stored as 255.
///
/// One object for one framebuffer; a resize is a new object. It is created,
/// written and released by whoever decodes, on one thread, and reaches a
/// frame sink only as the argument of a call. Not `Sendable`.
///
/// Why the fourth byte is always 255. The surface's contract says alpha is
/// ignored, and the wire does not make that byte anything (docs/protocol/rfb.md,
/// section 4.4). But a consumer that reads a surface through Core Image
/// takes the byte for alpha: stored as zero, a pixel is see-through. So a
/// new surface is filled with opaque black before anyone sees it, and every
/// store of every decoder writes 255 there.
///
/// Writing. A decoder never gets the surface's memory, only a `PixelCanvas`
/// for one rectangle, from `canvas(for:)`. The first canvas of an update
/// locks the surface for writing, and `endWriting()` unlocks it before the
/// sink is told that the update has ended. The lock is the system's
/// book-keeping for access from the CPU. It keeps nobody out: that the sink
/// never reads while a decoder writes follows from who calls whom, and is
/// `RemoteFrameSink`'s contract.
final class RFBFramebuffer: RemoteFrameSurface {
    private enum Storage {
        case surface(IOSurface)
        /// Plain memory, for tests. `mapping` is what to give back to the
        /// system: the mapped pages when the pixels lie between guard
        /// pages, nothing when they were allocated the ordinary way.
        case plain(pixels: UnsafeMutableRawPointer, mapping: UnsafeMutableRawBufferPointer?)
    }

    let pixelWidth: Int
    let pixelHeight: Int
    private let storage: Storage
    /// The surface is locked for writing: a canvas was made since the last
    /// `endWriting()`.
    private var isWriting = false
    private var counted: CountedMemory?

    var size: RemotePixelSize { RemotePixelSize(width: pixelWidth, height: pixelHeight) }

    /// The same object every time, or nil for plain memory.
    var ioSurface: IOSurface? {
        if case .surface(let surface) = storage { return surface }
        return nil
    }

    // MARK: Making one

    /// A framebuffer of a size that has passed the limits (rfb.md 19, row
    /// 5), or the failure to report: `.framebufferSize` for a size outside
    /// them, before anything is allocated, and `.outOfMemory` when the
    /// system gives no surface for a size inside them.
    static func make(size: RemotePixelSize, limits: RFBLimits) throws(RFBFailure) -> RFBFramebuffer {
        try limits.checkFramebuffer(width: size.width, height: size.height)
        guard let framebuffer = RFBFramebuffer(size: size), let bytes = byteCounts(size) else {
            throw .outOfMemory(width: size.width, height: size.height)
        }
        framebuffer.counted = limits.counted(bytes.all)
        return framebuffer
    }

    /// An IOSurface of this size, filled with opaque black. Nil when the
    /// size has no pixels or its bytes cannot be counted, when the system
    /// gives no surface, or when the surface it gives does not have the row
    /// stride that was asked for.
    init?(size: RemotePixelSize) {
        guard let bytes = Self.byteCounts(size) else { return nil }
        // The row length is given, not left to the system, which pads rows
        // by itself, and the contract is exactly `pixelWidth * 4`. The
        // format code is the four characters BGRA.
        guard let surface = IOSurface(properties: [
            .width: size.width,
            .height: size.height,
            .bytesPerElement: 4,
            .bytesPerRow: bytes.row,
            .allocSize: bytes.all,
            .pixelFormat: UInt32(0x4247_5241),
        ]) else { return nil }
        guard surface.width == size.width, surface.height == size.height, surface.bytesPerRow == bytes.row,
              surface.allocationSize >= bytes.all else { return nil }
        pixelWidth = size.width
        pixelHeight = size.height
        storage = .surface(surface)
        guard fillBlack() else { return nil }
    }

    /// For tests: plain memory in place of a surface, filled with opaque
    /// black. With `guarded`, the pixels lie between two pages that cannot
    /// be touched, so that a store outside them ends the process at once
    /// instead of passing unseen. Pixels seldom fill whole pages, so only
    /// one end can touch its guard: the last pixel does unless
    /// `atStart` is set, and then the first does.
    init?(plainSize size: RemotePixelSize, guarded: Bool, atStart: Bool = false) {
        guard let bytes = Self.byteCounts(size) else { return nil }
        if guarded {
            let page = Int(getpagesize())
            guard page > 0 else { return nil }
            let (padded, overflowA) = bytes.all.addingReportingOverflow(page - 1)
            guard !overflowA else { return nil }
            let body = padded / page * page
            let (length, overflowB) = body.addingReportingOverflow(2 * page)
            guard !overflowB else { return nil }
            guard let mapped = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
                  mapped != MAP_FAILED else { return nil }
            let mapping = UnsafeMutableRawBufferPointer(start: mapped, count: length)
            guard mprotect(mapped, page, PROT_NONE) == 0,
                  mprotect(mapped + page + body, page, PROT_NONE) == 0 else {
                munmap(mapped, length)
                return nil
            }
            let pixels = atStart ? mapped + page : mapped + page + (body - bytes.all)
            storage = .plain(pixels: pixels, mapping: mapping)
        } else {
            let pixels = UnsafeMutableRawPointer.allocate(byteCount: bytes.all, alignment: 16)
            storage = .plain(pixels: pixels, mapping: nil)
        }
        pixelWidth = size.width
        pixelHeight = size.height
        guard fillBlack() else { return nil }
    }

    deinit {
        switch storage {
        case .surface(let surface):
            if isWriting { surface.unlock(options: [], seed: nil) }
        case .plain(let pixels, let mapping):
            if let mapping {
                munmap(mapping.baseAddress, mapping.count)
            } else {
                pixels.deallocate()
            }
        }
    }

    /// The bytes of one row and of all rows, or nil for a size with no
    /// pixels or with more bytes than can be counted.
    private static func byteCounts(_ size: RemotePixelSize) -> (row: Int, all: Int)? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let (row, overflowA) = size.width.multipliedReportingOverflow(by: 4)
        let (all, overflowB) = row.multipliedReportingOverflow(by: size.height)
        return overflowA || overflowB ? nil : (row, all)
    }

    /// Opaque black everywhere: new surface memory is all zero, which read
    /// as alpha is see-through.
    private func fillBlack() -> Bool {
        do {
            let whole = try canvas(for: PixelRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            do {
                try whole.fill(x: 0, y: 0, width: pixelWidth, height: pixelHeight, 0xff00_0000)
            } catch {
                endWriting()
                return false
            }
            endWriting()
            return true
        } catch {
            return false
        }
    }

    // MARK: Reading

    func withReadAccess<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R {
        switch storage {
        case .surface(let surface):
            surface.lock(options: .readOnly, seed: nil)
            defer { surface.unlock(options: .readOnly, seed: nil) }
            return try body(UnsafeRawPointer(surface.baseAddress))
        case .plain(let pixels, _):
            return try body(UnsafeRawPointer(pixels))
        }
    }

    // MARK: Writing

    /// The canvas for one rectangle, checked against the surface. The
    /// framer has checked every rectangle against the framebuffer's size
    /// already (rfb.md 19, row 7), so one that lies outside here is a fault
    /// of the client. Locks the surface for writing on the first call of
    /// an update.
    func canvas(for rect: PixelRect) throws(RFBFailure) -> PixelCanvas {
        guard rect.isInside(width: pixelWidth, height: pixelHeight) else { throw .internalError }
        let base: UnsafeMutableRawPointer
        switch storage {
        case .surface(let surface):
            if !isWriting {
                guard surface.lock(options: [], seed: nil) == KERN_SUCCESS else { throw .internalError }
                isWriting = true
            }
            base = surface.baseAddress
        case .plain(let pixels, _):
            isWriting = true
            base = pixels
        }
        guard let canvas = PixelCanvas(surface: base, width: pixelWidth, height: pixelHeight, rect: rect) else {
            throw .internalError
        }
        return canvas
    }

    /// The update's writing is over: the surface is unlocked, if this
    /// update locked it. No canvas made before this call may be used after
    /// it.
    func endWriting() {
        guard isWriting else { return }
        isWriting = false
        if case .surface(let surface) = storage {
            surface.unlock(options: [], seed: nil)
        }
    }

    /// For a resize (rfb.md 8.2): copies the top-left part that this
    /// framebuffer and `old` share, row by row, and no more of it than
    /// `kept`, when given: after several changes of size in a row only what
    /// every size between had is still a picture. The rest stays black.
    func copySharedTopLeft(from old: RFBFramebuffer, within kept: RemotePixelSize? = nil) throws(RFBFailure) {
        let width = min(pixelWidth, old.pixelWidth, max(0, kept?.width ?? pixelWidth))
        let height = min(pixelHeight, old.pixelHeight, max(0, kept?.height ?? pixelHeight))
        let shared = try canvas(for: PixelRect(x: 0, y: 0, width: width, height: height))
        // Each side passed the limits when its framebuffer was made.
        let oldRow = old.pixelWidth * 4
        let fault = old.withReadAccess { source -> PixelFault? in
            do throws(PixelFault) {
                for row in 0..<height {
                    try shared.copyRow(row, x: 0, fromWire32: source + row * oldRow, pixels: width)
                }
                return nil
            } catch {
                return error
            }
        }
        endWriting()
        if let fault { throw fault.failure("resize") }
    }
}
