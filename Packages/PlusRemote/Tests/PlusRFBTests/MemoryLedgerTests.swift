import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The ledger of the memory the client asks for itself (`RFBLimits.memory`),
/// which the fuzz tests hold against `RFBLimits.worstCase(for:)`: that each
/// buffer whose size a host decides is on it, at the size it has and for as
/// long as it lives, and that a number which fails its limit never gets
/// there.
final class MemoryLedgerTests: DecoderTestCase {
    private func counting() -> (limits: RFBLimits, ledger: ChunkLedger) {
        let ledger = ChunkLedger()
        var limits = RFBLimits.standard
        limits.memory = ledger
        return (limits, ledger)
    }

    func testNothingIsCountedWithoutALedger() {
        XCTAssertNil(RFBLimits.standard.memory)
        XCTAssertNil(RFBLimits.standard.counted(1))
    }

    func testAnAllocationIsOnTheLedgerForAsLongAsItsOwnerKeepsIt() {
        let (limits, ledger) = counting()
        var one = limits.counted(100)
        let other = limits.counted(20)
        XCTAssertEqual(one?.count, 100)
        XCTAssertEqual(ledger.retained, 120)
        one = nil
        XCTAssertEqual(ledger.retained, 20)
        XCTAssertEqual(ledger.peak, 120)
        withExtendedLifetime(other) {}
    }

    func testTheDecodersBuffersInEveryFormat() throws {
        for named in Self.allFormats {
            let (limits, ledger) = counting()
            do {
                let scratch = try XCTUnwrap(DecodeScratch(format: named.format, limits: limits), named.name)
                // The table, the unit, two ZRLE tiles and the palette.
                let table = named.format.bitsPerPixel == 32 ? 0 : 4 << Int(named.format.bitsPerPixel)
                let tiles = 2 * ZRLETile.largestByteCount(cpixel: named.format.cpixelBytes)
                XCTAssertEqual(ledger.retained, table + 1_540 + tiles + 512, named.name)
                XCTAssertLessThanOrEqual(ledger.retained, DecodeScratch.largestByteCount, named.name)
                withExtendedLifetime(scratch) {}
            }
            XCTAssertEqual(ledger.retained, 0, named.name)
        }
    }

    func testAFramebufferCountsItsPixels() throws {
        let (limits, ledger) = counting()
        do {
            let framebuffer = try RFBFramebuffer.make(size: RemotePixelSize(width: 30, height: 20), limits: limits)
            XCTAssertEqual(ledger.retained, 2_400)
            withExtendedLifetime(framebuffer) {}
        }
        XCTAssertEqual(ledger.retained, 0)
        // One past the limit: refused before anything is asked for.
        XCTAssertEqual(thrownFailure {
            _ = try RFBFramebuffer.make(size: RemotePixelSize(width: 16_385, height: 1), limits: limits)
        }, .framebufferSize(width: 16_385, height: 1))
        XCTAssertEqual(ledger.peak, 2_400)
    }

    func testAPointerShapeCountsItsWordsAndTheirCopy() throws {
        let (limits, ledger) = counting()
        let harness = try makeHarness(width: 8, height: 8, format: .bits8, limits: limits)
        let before = ledger.retained
        // The largest there may be, its last byte missing.
        let side = RFBLimits.standard.cursorSide
        let body = [UInt8](repeating: 0xff, count: side * side + side / 8 * side)
        let shape = update([rectHeader(0, 0, side, side, RFBNumbers.PseudoEncoding.cursor) + body])
        XCTAssertNil(harness.play(Array(shape.dropLast()), chunking: .pieces(Array(repeating: 65_536, count: 20))))
        XCTAssertEqual(ledger.retained, before + 2 * 4 * side * side)
        XCTAssertNil(harness.play(shape.suffix(1)))
        XCTAssertEqual(harness.cursors.count, 1)
        XCTAssertEqual(ledger.retained, before)
        XCTAssertLessThanOrEqual(ledger.peak, limits.worstCase(for: RemotePixelSize(width: 8, height: 8)))
        // One wider is refused at its header, and nothing is asked for.
        let peak = ledger.peak
        XCTAssertNotNil(harness.play(update([rectHeader(0, 0, side + 1, side, RFBNumbers.PseudoEncoding.cursor)])))
        XCTAssertEqual(ledger.peak, peak)
    }

    func testAResizeHoldsTwoFramebuffersAndNoMore() {
        // The whole client, whose decoder makes the surfaces.
        let (limits, ledger) = counting()
        MainActor.assumeIsolated {
            var options = RFBOptions.standard
            options.limits = limits
            let stream = ServerBytes.handshake(width: 40, height: 10)
                + update([ServerBytes.desktopSize(width: 50, height: 20)]) + update([ServerBytes.desktopSize(width: 4, height: 2)])
            let run = EngineRun([.send(stream)], options: options).connected()
            XCTAssertTrue(run.wait { run.sink.endCount == 2 })
            run.settle()
            let decoders = 1_540 + 2 * ZRLETile.largestByteCount(cpixel: 3) + 512
            XCTAssertEqual(ledger.retained, decoders + 4 * 4 * 2)
            XCTAssertEqual(ledger.peak, decoders + 4 * (40 * 10 + 50 * 20))
            XCTAssertLessThanOrEqual(ledger.peak, limits.worstCase(for: RemotePixelSize(width: 50, height: 20)))
            run.backend?.disconnect()
            XCTAssertTrue(run.waitForEnd())
            run.backend = nil
            XCTAssertTrue(run.wait { ledger.retained == 0 })
        }
    }

    func testAFieldOfTheHandshakeCountsWhatIsKeptOfIt() {
        let (limits, ledger) = counting()
        var options = RFBOptions.standard
        options.limits = limits
        // A refusal with a reason of 60,000 bytes: 4,096 are kept.
        let reason = [UInt8](repeating: 0x61, count: 60_000)
        let refused = HandshakeRun.play(ServerBytes.version38 + [0] + u32(60_000) + reason, options: options)
        XCTAssertNotNil(refused.failure)
        XCTAssertEqual(ledger.peak, 4_096)
        XCTAssertEqual(ledger.retained, 0)
        // Above the limit it is not read at all.
        let (others, second) = counting()
        options.limits = others
        XCTAssertNotNil(HandshakeRun.play(ServerBytes.version38 + [0] + u32(65_537) + reason, options: options).failure)
        XCTAssertLessThanOrEqual(second.peak, 24)
    }

    func testTheWorstCaseOfOneSize() {
        // docs/protocol/rfb.md, section 19: two framebuffers, the decoders'
        // buffers, a pointer shape of 1,024 by 1,024 with its copy, and the
        // longest field of a handshake.
        let scratch = 262_144 + 1_540 + 2 * 20_481 + 512
        XCTAssertEqual(DecodeScratch.largestByteCount, scratch)
        XCTAssertEqual(RFBLimits.standard.worstCase(for: RemotePixelSize(width: 800, height: 600)),
                       2 * 1_920_000 + scratch + 8_388_608 + 4_096)
    }
}
