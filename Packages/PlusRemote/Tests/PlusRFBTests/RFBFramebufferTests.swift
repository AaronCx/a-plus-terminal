import Foundation
import IOSurface
import RemoteCore
import XCTest
@testable import PlusRFB

/// The framebuffer: the surface contract of `RemoteFrameSurface`, the size
/// limits of docs/protocol/rfb.md, section 19, row 5, the opaque black a
/// new one starts with, and the plain memory between guard pages that the
/// decoder tests run on.
final class RFBFramebufferTests: XCTestCase {
    private func size(_ width: Int, _ height: Int) -> RemotePixelSize {
        RemotePixelSize(width: width, height: height)
    }

    private func words(_ framebuffer: RFBFramebuffer) -> [UInt32] {
        framebuffer.withReadAccess { base in
            Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt32.self),
                                      count: framebuffer.pixelWidth * framebuffer.pixelHeight))
        }
    }

    // MARK: The surface

    func testASurfaceHasExactlyTheContractsLayout() throws {
        // A row is exactly `pixelWidth * 4` bytes, also for a width the
        // system would pad by itself.
        for (width, height) in [(1, 1), (3, 5), (1366, 7), (801, 601), (1920, 1080)] {
            let framebuffer = try XCTUnwrap(RFBFramebuffer(size: size(width, height)), "\(width)x\(height)")
            XCTAssertEqual(framebuffer.pixelWidth, width)
            XCTAssertEqual(framebuffer.pixelHeight, height)
            XCTAssertEqual(framebuffer.size, size(width, height))
            let surface = try XCTUnwrap(framebuffer.ioSurface)
            XCTAssertEqual(surface.width, width)
            XCTAssertEqual(surface.height, height)
            XCTAssertEqual(surface.bytesPerRow, width * 4, "\(width)x\(height)")
            XCTAssertEqual(surface.bytesPerElement, 4)
            XCTAssertGreaterThanOrEqual(surface.allocationSize, width * 4 * height)
            // The four characters BGRA.
            XCTAssertEqual(surface.pixelFormat, 0x4247_5241)
            // The same object every time: a sink tells framebuffers apart
            // by identity.
            XCTAssertTrue(framebuffer.ioSurface === surface)
        }
    }

    func testANewSurfaceIsOpaqueBlack() throws {
        // rfb.md 4.4: read as alpha, the zero a new surface holds would be
        // see-through.
        for (width, height) in [(1, 1), (37, 11), (640, 480)] {
            let framebuffer = try XCTUnwrap(RFBFramebuffer(size: size(width, height)))
            XCTAssertEqual(words(framebuffer), [UInt32](repeating: 0xff00_0000, count: width * height))
        }
    }

    func testWhatACanvasStoresIsWhatASinkReads() throws {
        let framebuffer = try XCTUnwrap(RFBFramebuffer(size: size(5, 3)))
        let canvas = try framebuffer.canvas(for: PixelRect(x: 1, y: 1, width: 3, height: 2))
        try canvas.fill(x: 0, y: 0, width: 3, height: 1, 0x0011_2233)
        try canvas.fill(x: 2, y: 1, width: 1, height: 1, 0xff44_5566)
        framebuffer.endWriting()
        let black: UInt32 = 0xff00_0000
        XCTAssertEqual(words(framebuffer), [
            black, black, black, black, black,
            black, 0xff11_2233, 0xff11_2233, 0xff11_2233, black,
            black, black, black, 0xff44_5566, black,
        ])
        // In memory a pixel is blue, green, red and the fourth byte.
        let bytes = framebuffer.withReadAccess { base in
            Array(UnsafeRawBufferPointer(start: base + (1 * 5 + 1) * 4, count: 4))
        }
        XCTAssertEqual(bytes, [0x33, 0x22, 0x11, 0xff])
        // The surface itself holds the same bytes.
        let surface = try XCTUnwrap(framebuffer.ioSurface)
        surface.lock(options: .readOnly, seed: nil)
        let direct = Array(UnsafeRawBufferPointer(start: surface.baseAddress + (2 * 5 + 3) * 4, count: 4))
        surface.unlock(options: .readOnly, seed: nil)
        XCTAssertEqual(direct, [0x66, 0x55, 0x44, 0xff])
    }

    func testWritingIsLockedOncePerUpdate() throws {
        // The system counts a surface's locks for writing in its seed:
        // Apple's header says the seed goes up as such a lock is given
        // back, and on macOS 27.2 it was seen to go up as the lock is
        // taken. Either way it is one more after each pair, so it shows how
        // many pairs an update made. (That the lock is given back cannot
        // be seen from outside.)
        let framebuffer = try XCTUnwrap(RFBFramebuffer(size: size(4, 4)))
        let surface = try XCTUnwrap(framebuffer.ioSurface)
        let made = surface.seed
        // The canvases of one update take the lock once between them.
        _ = try framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 2, height: 2))
        _ = try framebuffer.canvas(for: PixelRect(x: 2, y: 2, width: 2, height: 2))
        _ = try framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: 4, height: 4))
        framebuffer.endWriting()
        XCTAssertEqual(surface.seed, made &+ 1)
        // Ending twice, or with nothing written, does nothing.
        framebuffer.endWriting()
        framebuffer.endWriting()
        XCTAssertEqual(surface.seed, made &+ 1)
        // The next update locks again.
        _ = try framebuffer.canvas(for: PixelRect(x: 1, y: 1, width: 1, height: 1))
        framebuffer.endWriting()
        XCTAssertEqual(surface.seed, made &+ 2)
        // Reading is a lock of its own kind and does not count as writing.
        _ = words(framebuffer)
        XCTAssertEqual(surface.seed, made &+ 2)
    }

    func testACanvasOutsideTheFramebufferIsAFaultOfTheClient() throws {
        let framebuffer = try XCTUnwrap(RFBFramebuffer(size: size(6, 4)))
        for rect in [PixelRect(x: 5, y: 0, width: 2, height: 1), PixelRect(x: 0, y: 3, width: 1, height: 2),
                     PixelRect(x: -1, y: 0, width: 1, height: 1), PixelRect(x: 0, y: 0, width: 7, height: 1),
                     PixelRect(x: 7, y: 0, width: 0, height: 0), PixelRect(x: Int.max, y: Int.max, width: Int.max, height: Int.max)] {
            XCTAssertEqual(thrownFailure { _ = try framebuffer.canvas(for: rect) }, .internalError, "\(rect)")
        }
        // At the edges, and of no size at a corner: fine.
        for rect in [PixelRect(x: 0, y: 0, width: 6, height: 4), PixelRect(x: 5, y: 3, width: 1, height: 1),
                     PixelRect(x: 6, y: 4, width: 0, height: 0), PixelRect(x: 2, y: 2, width: 0, height: 2)] {
            XCTAssertNil(thrownFailure { _ = try framebuffer.canvas(for: rect) }, "\(rect)")
        }
        framebuffer.endWriting()
        XCTAssertEqual(words(framebuffer), [UInt32](repeating: 0xff00_0000, count: 24))
    }

    // MARK: Size limits (rfb.md 19, row 5)

    func testASizeOutsideTheLimitsIsRefusedBeforeAnythingIsAllocated() {
        let limits = RFBLimits.standard
        for (width, height) in [(0, 10), (10, 0), (0, 0), (-1, 5), (16_385, 1), (1, 16_385), (8_000, 5_001), (65_535, 65_535)] {
            XCTAssertEqual(thrownFailure { _ = try RFBFramebuffer.make(size: size(width, height), limits: limits) },
                           .framebufferSize(width: width, height: height), "\(width)x\(height)")
        }
        // Inside them.
        for (width, height) in [(1, 1), (16_384, 1), (1, 16_384)] {
            XCTAssertNil(thrownFailure {
                let framebuffer = try RFBFramebuffer.make(size: size(width, height), limits: limits)
                XCTAssertEqual(framebuffer.size, size(width, height))
            }, "\(width)x\(height)")
        }
        // A limit a test lowered is the one that counts.
        var small = RFBLimits.standard
        small.framebufferSide = 8
        small.framebufferPixels = 40
        XCTAssertNil(thrownFailure { _ = try RFBFramebuffer.make(size: size(8, 5), limits: small) })
        XCTAssertEqual(thrownFailure { _ = try RFBFramebuffer.make(size: size(9, 1), limits: small) },
                       .framebufferSize(width: 9, height: 1))
        XCTAssertEqual(thrownFailure { _ = try RFBFramebuffer.make(size: size(7, 6), limits: small) },
                       .framebufferSize(width: 7, height: 6))
    }

    func testASizeWithNoPixelsOrWithBytesBeyondCountingMakesNoFramebuffer() {
        // The initialisers never trap on a size, whatever it is: the
        // limits are checked by `make`, and these are what is left when a
        // caller forgets it.
        for (width, height) in [(0, 0), (0, 4), (4, 0), (-3, 4), (Int.max, 2), (2, Int.max), (Int.max, Int.max), (1 << 40, 1 << 40)] {
            XCTAssertNil(RFBFramebuffer(size: size(width, height)), "\(width)x\(height)")
            XCTAssertNil(RFBFramebuffer(plainSize: size(width, height), guarded: true), "\(width)x\(height)")
            XCTAssertNil(RFBFramebuffer(plainSize: size(width, height), guarded: false), "\(width)x\(height)")
        }
    }

    // MARK: Resize (rfb.md 8.2)

    func testAResizeKeepsTheSharedTopLeftPartAndTheRestIsBlack() throws {
        let old = try XCTUnwrap(RFBFramebuffer(size: size(4, 3)))
        let canvas = try old.canvas(for: PixelRect(x: 0, y: 0, width: 4, height: 3))
        for y in 0..<3 {
            for x in 0..<4 { try canvas.fill(x: x, y: y, width: 1, height: 1, UInt32(y * 16 + x + 1)) }
        }
        old.endWriting()
        let was = words(old)
        let black: UInt32 = 0xff00_0000
        for (width, height) in [(6, 5), (2, 2), (6, 2), (2, 5), (4, 3), (1, 1)] {
            let new = try XCTUnwrap(RFBFramebuffer(size: size(width, height)))
            try new.copySharedTopLeft(from: old)
            var expected: [UInt32] = []
            for y in 0..<height {
                for x in 0..<width { expected.append(x < 4 && y < 3 ? was[y * 4 + x] : black) }
            }
            XCTAssertEqual(words(new), expected, "\(width)x\(height)")
        }
        // The old one is as it was.
        XCTAssertEqual(words(old), was)
    }

    // MARK: Plain memory, for tests

    func testPlainMemoryBehavesAsASurfaceDoesAndHasNone() throws {
        for guarded in [false, true] {
            let framebuffer = try XCTUnwrap(RFBFramebuffer(plainSize: size(7, 3), guarded: guarded))
            XCTAssertNil(framebuffer.ioSurface)
            XCTAssertEqual(words(framebuffer), [UInt32](repeating: 0xff00_0000, count: 21))
            let canvas = try framebuffer.canvas(for: PixelRect(x: 6, y: 2, width: 1, height: 1))
            try canvas.fill(x: 0, y: 0, width: 1, height: 1, 0x00ab_cdef)
            framebuffer.endWriting()
            XCTAssertEqual(words(framebuffer).last, 0xffab_cdef)
        }
    }

    func testGuardedMemoryLiesAgainstAPageThatCannotBeTouched() throws {
        // A store one byte outside the pixels has to end the process, so
        // the test cannot make one. It asks the system instead: writing a
        // byte into a pipe makes the system read that byte, and the call is
        // refused with EFAULT when the byte's page cannot be read. Nothing
        // faults.
        var ends: [Int32] = [-1, -1]
        XCTAssertEqual(pipe(&ends), 0)
        defer {
            close(ends[0])
            close(ends[1])
        }
        let entrance = ends[1]
        func isReadable(_ address: UnsafeRawPointer) -> Bool {
            write(entrance, address, 1) == 1
        }
        // 5 by 3 pixels are 60 bytes: far from a whole page, so only one
        // end can touch its guard.
        for atStart in [false, true] {
            let framebuffer = try XCTUnwrap(RFBFramebuffer(plainSize: size(5, 3), guarded: true, atStart: atStart))
            framebuffer.withReadAccess { base in
                XCTAssertTrue(isReadable(base), "the first pixel")
                XCTAssertTrue(isReadable(base + 59), "the last pixel")
                if atStart {
                    XCTAssertFalse(isReadable(base - 1), "the byte before the first pixel")
                    XCTAssertEqual(errno, EFAULT)
                } else {
                    XCTAssertFalse(isReadable(base + 60), "the byte after the last pixel")
                    XCTAssertEqual(errno, EFAULT)
                }
            }
        }
        // A size that fills whole pages touches both.
        let page = Int(getpagesize())
        let framebuffer = try XCTUnwrap(RFBFramebuffer(plainSize: size(page / 4, 2), guarded: true))
        framebuffer.withReadAccess { base in
            XCTAssertTrue(isReadable(base))
            XCTAssertTrue(isReadable(base + 2 * page - 1))
            XCTAssertFalse(isReadable(base - 1))
            XCTAssertFalse(isReadable(base + 2 * page))
        }
    }
}
