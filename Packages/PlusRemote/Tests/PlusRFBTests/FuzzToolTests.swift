import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// The fuzz tests' own tools. A watchdog that never barks, a case that is
/// not the same the second time or a comparison that compares nothing would
/// not be noticed by the tests that use them.
final class FuzzToolTests: XCTestCase {
    // MARK: Cases

    func testACaseFollowsFromItsNameAlone() {
        func draw(_ one: FuzzCase) -> [UInt64] {
            var own = one.generator, base = one.baseGenerator()
            return [own.next(), own.next(), base.next(), base.next()]
        }
        let first = draw(FuzzCase(target: "raw-32", seed: 2, number: 77))
        XCTAssertEqual(draw(FuzzCase(target: "raw-32", seed: 2, number: 77)), first)
        for other in [FuzzCase(target: "raw-16", seed: 2, number: 77), FuzzCase(target: "raw-32", seed: 3, number: 77),
                      FuzzCase(target: "raw-32", seed: 2, number: 78)] {
            XCTAssertNotEqual(draw(other)[0], first[0], other.name)
        }
        // Neighbours share their starting point.
        let each = FuzzCase.casesForEachBase
        XCTAssertEqual(draw(FuzzCase(target: "raw-32", seed: 2, number: 3 * each))[2],
                       draw(FuzzCase(target: "raw-32", seed: 2, number: 4 * each - 1))[2])
        XCTAssertNotEqual(draw(FuzzCase(target: "raw-32", seed: 2, number: 3 * each))[2],
                          draw(FuzzCase(target: "raw-32", seed: 2, number: 4 * each))[2])
        XCTAssertEqual(FuzzCase(target: "raw-32", seed: 2, number: 77).name, "raw-32:2:77")
    }

    func testTheVariablesThatChangeARun() {
        XCTAssertEqual(FuzzPlan([:]), FuzzPlan(["PATH": "x"]))
        XCTAssertNil(FuzzPlan([:]).cases)
        XCTAssertEqual(FuzzPlan(["PLUSRFB_FUZZ_CASES": "500000"]).cases, 500_000)
        XCTAssertEqual(FuzzPlan(["PLUSRFB_FUZZ_ONLY": "zrle-16:3:1204"]).only, .init(target: "zrle-16", seed: 3, number: 1_204))
        // A slip runs nothing and says so.
        for text in ["", "0", "-5", "many"] {
            XCTAssertNotNil(FuzzPlan(["PLUSRFB_FUZZ_CASES": text]).mistake, text)
        }
        for text in ["", "raw", "raw:1", "raw:x:1", "raw:1:-1", ":1:1", "raw:1:1:1"] {
            XCTAssertNotNil(FuzzPlan(["PLUSRFB_FUZZ_ONLY": text]).mistake, text)
            XCTAssertNil(FuzzPlan(["PLUSRFB_FUZZ_ONLY": text]).only, text)
        }
    }

    func testTheFileHoldsTheCaseThatRuns() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("plusrfb-fuzz-tool-\(UUID().uuidString).txt").path
        let file = try XCTUnwrap(FuzzCaseFile(path: path))
        file.write("a-target-with-a-long-name:18446744073709551615:499999")
        file.write("raw-8:1:2")
        // The line before is gone, whole.
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), "raw-8:1:2")
        file.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testTheWatchdogNamesACaseThatDoesNotEnd() {
        let named = Mutex<[String]>([])
        let barked = expectation(description: "the watchdog spoke up")
        // Each quick case is a tenth of the limit, so that a thread that is
        // woken late on a busy machine still has room.
        let watchdog = FuzzWatchdog(seconds: 0.5) { name in
            named.withLock { $0.append(name) }
            barked.fulfill()
        }
        // Cases that end in time, for longer than the limit in all.
        for number in 0..<12 {
            watchdog.begin("quick:1:\(number)")
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(named.withLock { $0 }, [])
        // None at all, for longer than the limit.
        watchdog.end()
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertEqual(named.withLock { $0 }, [])
        // One that hangs.
        watchdog.begin("slow:1:9")
        wait(for: [barked], timeout: 20)
        XCTAssertEqual(named.withLock { $0 }, ["slow:1:9"])
        watchdog.stop()
    }

    // MARK: Inputs

    func testFieldsStayWithTheirBytes() {
        var stream = FuzzStream()
        stream.append([9, 9])
        stream.number(0x1234, size: 2, bound: 0x2000)
        stream.control(7)
        var whole = FuzzStream()
        whole.encoding(-239)
        whole.append(stream)
        XCTAssertEqual(whole.bytes, hex("ff ff ff 11  09 09 12 34 07"))
        XCTAssertEqual(whole.fields.map(\.offset), [0, 6, 8])
        XCTAssertEqual(whole.fields.map(\.size), [4, 2, 1])
        XCTAssertEqual(whole.fields.map(\.kind), [.encoding, .number(bound: 0x2000), .control])
        XCTAssertEqual(whole.fields.map(\.largest), [0xffff_ffff, 0xffff, 0xff])
    }

    func testAChangedStreamStillKnowsItsFields() {
        // Whatever is cut out, put in or overwritten, every field that is
        // left lies where its bytes are.
        var generator = SplitMix64(seed: 5)
        for seed in UInt64(0)..<3_000 {
            var stream = FuzzStream()
            for _ in 0..<6 {
                stream.append(FuzzStream.anyBytes(generator.below(4), using: &generator))
                stream.number(generator.below(70_000), size: [1, 2, 4][generator.below(3)], bound: 9)
            }
            let what = stream.mutate(splicing: [1, 2, 3], using: &generator)
            for field in stream.fields {
                XCTAssertTrue(field.offset >= 0 && field.offset + field.size <= stream.count, "\(seed): \(what)")
            }
        }
    }

    func testTheEdgesOfANumberAreAllDrawn() {
        var generator = SplitMix64(seed: 6)
        var drawn: Set<Int> = []
        for _ in 0..<2_000 {
            let value = FuzzStream.edge(bound: 120, largest: 0xffff_ffff, using: &generator)
            XCTAssertTrue((0...0xffff_ffff).contains(value))
            drawn.insert(value)
        }
        for edge in [0, 1, 119, 120, 121, 0xffff_ffff] { XCTAssertTrue(drawn.contains(edge), "\(edge)") }
        // Where the field cannot say one past the bound.
        for _ in 0..<200 { XCTAssertLessThanOrEqual(FuzzStream.edge(bound: 255, largest: 255, using: &generator), 255) }
        XCTAssertGreaterThanOrEqual(FuzzStream.edge(bound: 0, largest: 255, using: &generator), 0)
    }

    // MARK: The second readings

    func testThePlainFramerReadsTheNotesExamples() {
        // docs/protocol/rfb.md 7.2, 8.1, 8.2, 8.3 and 6.2 to 6.4.
        func read(_ text: String, width: Int = 800, height: Int = 600) -> ReferenceFramer {
            ReferenceFramer(hex(text), width: width, height: height, format: .bits32, listed: DecodeHarness.listed, limits: .standard)
        }
        let raw = read("00 00 00 01 00 02 00 01 00 02 00 02 00 00 00 00 00 00 ff 00 00 ff 00 00 ff 00 00 00 ff ff ff 00")
        let header = RectHeader(x: 2, y: 1, width: 2, height: 2, encoding: 0)
        XCTAssertEqual(raw.items, [.updateBegin, .rectBegin(header, .raw(bytes: 16)),
                                   .payload(hex("00 00 ff 00 00 ff 00 00 ff 00 00 00 ff ff ff 00")), .rectEnd, .updateEnd(byteCount: 32)])
        XCTAssertEqual(raw.end, .between)
        XCTAssertEqual(read("00 00 00 01 00 00 00 00 04 00 03 00 ff ff ff 21").items,
                       [.updateBegin, .resize(width: 1_024, height: 768, .desktopSize), .updateEnd(byteCount: 16)])
        let last = read("00 00 ff ff 00 00 00 00 00 01 00 01 00 00 00 00 00 00 ff 00 00 00 00 00 00 00 00 00 ff ff ff 20")
        XCTAssertEqual(last.items.count, 5)
        XCTAssertEqual(last.end, .between)
        XCTAssertEqual(read("03 00 00 00 00 00 00 02 6f 6b").items, [.cutText([0x6f, 0x6b], truncated: false)])
        XCTAssertEqual(read("01 00 00 00 00 02 00 00 00 00 00 00 ff ff ff ff ff ff 02").bells, 1)
        // What it refuses, and what is only not whole.
        XCTAssertEqual(read("fc").end, .refused)
        XCTAssertEqual(read("00 00 00 01 00 02 00 01 00 02 00 02 00 00 00 00 00", width: 3).end, .refused)
        XCTAssertEqual(read("00 00 00 01 00 02 00 01 00 02 00 02 00 00 00 00 00").end, .inside)
    }

    func testThePlainHandshakeReadsTheNotesTranscripts() {
        // docs/protocol/rfb.md 3.13.
        func read(_ bytes: [UInt8], order: [UInt8] = [1, 2], credential: Bool = true) -> ReferenceHandshake {
            ReferenceHandshake(bytes, order: order, highest: 8, hasCredential: credential, limits: .standard)
        }
        let none = read(ServerBytes.handshake(width: 800, height: 600))
        XCTAssertEqual(none.sends, [ServerBytes.version38, [1], [1]])
        XCTAssertEqual(none.end, .finished(width: 800, height: 600, name: Array("test desktop".utf8), rest: 0))
        let password = read(ServerBytes.passwordHandshake(width: 8, height: 6) + [1, 2, 3])
        XCTAssertEqual(password.sends, [ServerBytes.version38, [2], ReferenceHandshake.response, [1]])
        XCTAssertEqual(password.asked, 1)
        XCTAssertEqual(password.end, .finished(width: 8, height: 6, name: Array("test desktop".utf8), rest: 3))
        XCTAssertEqual(read(ServerBytes.passwordHandshake(width: 8, height: 6), credential: false).end, .refused)
        // A Mac's list: not one byte after the version.
        let mac = read(ServerBytes.version889 + [5, 30, 33, 36, 2, 35])
        XCTAssertEqual(mac.sends, [ServerBytes.version38])
        XCTAssertEqual(mac.end, .refused)
        XCTAssertEqual(read(Array(ServerBytes.version38.dropLast())).end, .waiting)
        // 3.3, where the server decides, and a refusal there.
        XCTAssertEqual(read(hex("52 46 42 20 30 30 33 2e 30 30 33 0a 00 00 00 01")).sends.count, 2)
        XCTAssertEqual(read(hex("52 46 42 20 30 30 33 2e 30 30 33 0a 00 00 00 00 00 00 00 01 61")).end, .refused)
    }

    // MARK: The fast comparisons

    func testAChangedPixelIsSeenWhereverItLies() throws {
        let canvas = try XCTUnwrap(GuardedCanvas(width: 9, height: 5))
        let rect = PixelRect(x: 2, y: 1, width: 4, height: 3)
        XCTAssertTrue(canvas.isUnchanged(outside: []))
        for y in 0..<5 {
            for x in 0..<9 {
                var words = canvas.baseline
                words[y * 9 + x] ^= 1
                canvas.write(words)
                let isInside = (2..<6).contains(x) && (1..<4).contains(y)
                XCTAssertEqual(canvas.isUnchanged(outside: [rect]), isInside, "\(x),\(y)")
                XCTAssertFalse(canvas.isUnchanged(outside: []), "\(x),\(y)")
                XCTAssertFalse(GuardedCanvas.areSame(canvas.pixels(), canvas.baseline), "\(x),\(y)")
            }
        }
        XCTAssertFalse(GuardedCanvas.areSame([1], []))
        XCTAssertTrue(GuardedCanvas.areSame([], []))
        // A pattern is the beginning of any longer one.
        let larger = try XCTUnwrap(GuardedCanvas(width: 10, height: 50))
        XCTAssertEqual(Array(larger.baseline.prefix(45)), canvas.baseline)
        XCTAssertTrue(canvas.baseline.allSatisfy { (0x40...0x7f).contains($0 >> 24) })
    }

    func testAnInputLiesAgainstItsGuardPage() throws {
        let input = try XCTUnwrap(GuardedInput(capacity: 100))
        let page = Int(getpagesize())
        for count in [0, 1, 7, 100] {
            let bytes = (0..<count).map { UInt8($0) }
            let given = input.fill(bytes)
            XCTAssertEqual(Array(given), bytes)
            XCTAssertEqual((Int(bitPattern: given.baseAddress) + count) % page, 0, "\(count)")
        }
    }
}
