import Foundation
import XCTest
@testable import PlusRFB

/// "No allocation per pixel", shown the two ways a test can show it.
///
/// The proof is the compiler's: every loop of the decoders that touches
/// pixels carries an annotation under which a function that can allocate or
/// free memory does not build. The first test here shows that the compiler
/// in use still enforces that annotation, by giving it a loop that makes an
/// array for each row and requiring a refusal. Without it, a toolchain that
/// took the annotation and checked nothing would go unnoticed.
///
/// The second test counts what the decoders' own scratch memory asks of the
/// system while a hundred updates of each encoding are decoded. That count
/// would not see an array made in a row loop, which is what the first test
/// is for.
final class NoAllocationTests: DecoderTestCase {
    #if os(macOS)
    /// A pointer loop of the decoders' kind: this must build.
    private let allowed = """
        @_noAllocation
        @inline(never)
        public func storeRows(_ rows: Int, table: UnsafePointer<UInt32>, source: UnsafePointer<UInt16>,
                       into destination: UnsafeMutablePointer<UInt32>, width: Int) {
            var y = 0
            while y < rows {
                var x = 0
                while x < width {
                    destination[y &* width &+ x] = table[Int(source[y &* width &+ x])] | 0xff00_0000
                    x &+= 1
                }
                y &+= 1
            }
        }
        """

    /// The same annotation on a loop that makes an array for each row:
    /// this must not build.
    private let refused = """
        @_noAllocation
        @inline(never)
        public func storeRows(_ rows: Int, into destination: UnsafeMutablePointer<UInt32>, width: Int) {
            var y = 0
            while y < rows {
                let row = [UInt32](repeating: UInt32(truncatingIfNeeded: y), count: width)
                var x = 0
                while x < width {
                    destination[y &* width &+ x] = row[x]
                    x &+= 1
                }
                y &+= 1
            }
        }
        """

    /// Compiles one file to an object file, as a debug build does, and
    /// returns the compiler's exit status and what it printed. It has to
    /// compile and not only type-check: the refusal comes after
    /// type-checking.
    private func compile(_ source: String, named name: String, in folder: URL) throws -> (status: Int32, output: String) {
        let file = folder.appendingPathComponent(name + ".swift")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc", "-Onone", "-parse-as-library", "-module-name", "Probe", "-emit-object",
                             "-o", folder.appendingPathComponent(name + ".o").path, file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let printed = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: printed, as: UTF8.self))
    }
    #endif

    func testTheCompilerRefusesAnAnnotatedLoopThatAllocates() throws {
        #if os(macOS)
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") else {
            throw XCTSkip("no compiler can be run here")
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("plusrfb-annotation-" + ProcessInfo.processInfo.globallyUniqueString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // The loop the decoders are made of is accepted. If this fails, the
        // refusal below would prove nothing: the compiler may not know the
        // annotation at all, or may not be there.
        let good = try compile(allowed, named: "allowed", in: folder)
        XCTAssertEqual(good.status, 0, "the compiler refused a plain pointer loop:\n\(good.output)")
        guard good.status == 0 else { return }

        // The loop that makes an array for each row is refused, and for
        // that reason.
        let bad = try compile(refused, named: "refused", in: folder)
        XCTAssertNotEqual(bad.status, 0, "the compiler accepted an annotated loop that allocates: it does not enforce the annotation")
        XCTAssertTrue(bad.output.contains("error:"), bad.output)
        XCTAssertTrue(bad.output.contains("alloc"), "refused for another reason:\n\(bad.output)")
        #else
        throw XCTSkip("no compiler can be run on this system; the macOS run of this test is the one that counts")
        #endif
    }

    func testAHundredUpdatesOfEachEncodingAskTheScratchMemoryForNothing() throws {
        var generator = SplitMix64(seed: 7_120)
        for named in Self.clientFormats {
            // One update each: Raw, Hextile, CopyRect, a pointer shape and
            // ZRLE, whose stream goes on from update to update.
            let image = TestImage.desktop(width: 64, height: 48, format: named.reference, colours: 5, using: &generator)
            var shape = TestEncoders.raw(image.cropped(x: 0, y: 0, width: 9, height: 7), format: named.reference).bytes
            shape += [UInt8](repeating: 0xa5, count: 2 * 7)
            let hextile = TestEncoders.hextile(image, format: named.reference, style: .mixed, using: &generator)
            let updates = [
                TestEncoders.update([TestEncoders.rectangle(x: 0, y: 0, width: 64, height: 48, encoding: 0,
                                                            TestEncoders.raw(image, format: named.reference))]).bytes,
                TestEncoders.update([TestEncoders.rectangle(x: 0, y: 0, width: 64, height: 48, encoding: 5, hextile)]).bytes,
                TestEncoders.update([TestEncoders.rectangle(x: 3, y: 5, width: 50, height: 40, encoding: 1,
                                                            TestEncoders.copyRect(sourceX: 0, sourceY: 0))]).bytes,
                update([rectHeader(1, 1, 9, 7, RFBNumbers.PseudoEncoding.cursor) + shape]),
            ]
            let stream = updates.flatMap { $0 }
            let server = ZRLEStream(.deflate(level: 6))
            let tiles = TestEncoders.zrleTiles(image, format: named.reference, using: &generator)
            func zrleUpdate() -> [UInt8] {
                TestEncoders.update([TestEncoders.rectangle(x: 0, y: 0, width: 64, height: 48, encoding: RFBNumbers.Encoding.zrle,
                                                            TestEncoders.zrle(tiles: tiles, on: server))]).bytes
            }
            let harness = try makeHarness(width: 64, height: 48, format: named.format, patterned: false)
            // The warm-up, in pieces so that cut tiles and pixels are put
            // together in the scratch buffer too.
            XCTAssertNil(harness.play(stream + zrleUpdate(), chunking: .seeded(3)), named.name)
            let before = harness.scratchAllocations
            for round in 0..<100 {
                XCTAssertNil(harness.play(stream + zrleUpdate(), chunking: round % 2 == 0 ? .whole : .seeded(UInt64(round))),
                             named.name)
            }
            XCTAssertEqual(harness.scratchAllocations, before, named.name)
            XCTAssertEqual(harness.updatesEnded, 101 * (updates.count + 1), named.name)
            XCTAssertEqual(harness.cursors.count, 101, named.name)
        }
    }
}
