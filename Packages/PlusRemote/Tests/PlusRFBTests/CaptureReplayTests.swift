import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The whole client against what a real server once sent: the server's side
/// of each recording in `Captures`, played through a `ScriptedStream`.
///
/// A recording answers two questions no test of our own making can. Whether
/// the client reads a real server's bytes as they are meant: the recordings
/// hold the same pixels as Raw and in other encodings, and Raw is the known
/// answer. And whether it says what the recorder said, which was written
/// apart from it: what the client writes up to its pixel format has to be
/// what the recorded client wrote.
final class CaptureReplayTests: XCTestCase {
    /// What the scenarios of `scripts/rfbcap.swift` ask for.
    private static let region = PixelRect(x: 400, y: 0, width: 128, height: 64)
    private static let black: UInt32 = 0xff00_0000
    private static let formats: [(bits: Int, choice: RFBPixelFormatChoice, format: ReferenceDecoder.Format)] = [
        (32, .bits32, .bits32), (16, .bits16, .bits16), (8, .bits8, .bits8),
    ]

    /// How each recording is cut: at once, a byte at a time, in seeded
    /// pieces, and as it was when it was recorded.
    private static func chunkings(_ capture: CaptureFile) -> [StreamChunking] {
        [.whole, .byteByByte, .seeded(0xca97), .pieces(capture.serverPieces)]
    }

    func testEveryRecordingIsReplayed() throws {
        // One that no test reads would only take up room.
        XCTAssertEqual(try CaptureFile.all(), (Self.formats.map { "tigervnc-raw-hextile-zrle-\($0.bits)" }
            + ["tigervnc-handshake-3.3", "tigervnc-handshake-3.7"]).sorted())
    }

    // MARK: The same pixels as Raw, Hextile, ZRLE and Raw

    /// What a recording's server sent after ServerInit, read by the plain
    /// readers of these tests.
    private struct Session {
        var width = 0
        var height = 0
        /// The offset of the first byte after ServerInit.
        var start = 0
        /// For each update the encodings of its rectangles with pixels, and
        /// where its bytes lie.
        var encodings: [[Int32]] = []
        var updates: [Range<Int>] = []
        /// The region as words, for each Raw answer.
        var raw: [[UInt32]] = []
    }

    private func session(of capture: CaptureFile, format: ReferenceDecoder.Format) throws -> Session {
        var session = Session()
        let server = capture.server
        let handshake = ReferenceHandshake(server, order: [1], highest: 8, hasCredential: false, limits: .standard)
        guard case .finished(let width, let height, _, let rest) = handshake.end else {
            throw CaptureFile.Damage(reason: "no whole handshake")
        }
        (session.width, session.height, session.start) = (width, height, server.count - rest)
        let framed = ReferenceFramer(Array(server[session.start...]), width: width, height: height, format: format,
                                     listed: DecodeHarness.listed, limits: .standard)
        XCTAssertEqual(framed.end, .between, capture.name)
        var isRaw = false
        for item in framed.items {
            switch item {
            case .updateBegin:
                session.encodings.append([])
            case .rectBegin(let header, _):
                session.encodings[session.encodings.count - 1].append(header.encoding)
                // The recorded server sent the region as one rectangle.
                XCTAssertEqual(header.rect, Self.region, capture.name)
                isRaw = header.encoding == RFBNumbers.Encoding.raw
            case .updateEnd(let count):
                let begins = session.updates.last?.upperBound ?? session.start
                session.updates.append(begins..<begins + count)
            case .payload(let bytes) where isRaw:
                let size = format.bytesPerPixel
                session.raw.append(stride(from: 0, to: bytes.count, by: size).map {
                    format.word(ofValue: format.value(ofPixel: Array(bytes[$0..<$0 + size])))
                })
            default:
                break
            }
        }
        // The server sent nothing but updates.
        XCTAssertEqual(session.updates.last?.upperBound, server.count, capture.name)
        return session
    }

    private func region(of picture: [UInt32], width: Int) -> [UInt32] {
        let region = Self.region
        return (region.y..<region.y + region.height).flatMap { y in
            picture[(y * width + region.x)..<(y * width + region.x + region.width)]
        }
    }

    @MainActor
    func testEveryEncodingGivesTheRawPicture() throws {
        for (bits, choice, format) in Self.formats {
            let name = "tigervnc-raw-hextile-zrle-\(bits)"
            let capture = try CaptureFile.named(name)
            let session = try session(of: capture, format: format)
            // Raw, Hextile, ZRLE, Raw, with answers between that held the
            // pointer's shape and no pixel (docs/protocol/rfb.md 5.3).
            XCTAssertEqual(session.encodings.flatMap { $0 }, [
                RFBNumbers.Encoding.raw, RFBNumbers.Encoding.hextile, RFBNumbers.Encoding.zrle, RFBNumbers.Encoding.raw,
            ], name)
            let known = try XCTUnwrap(session.raw.first, name)
            XCTAssertEqual(session.raw, [known, known], "\(name): the picture moved while it was recorded")
            XCTAssertGreaterThan(Set(known).count, 20, "\(name): hardly a picture")

            var options = RFBOptions.standard
            options.pixelFormat = choice
            options.encodings = DecodeHarness.listed
            var records: [[RecordingSink.Call]] = []
            for chunking in Self.chunkings(capture) {
                let run = EngineRun([.send(capture.server)], chunking: chunking, options: options).connected()
                XCTAssertTrue(run.wait(seconds: 60) { run.sink.endCount == session.encodings.count || run.delegate.hasEnded },
                              "\(name), \(chunking)")
                run.settle()
                run.turn(seconds: 0.002)
                XCTAssertFalse(run.delegate.hasEnded, "\(name), \(chunking)")
                XCTAssertEqual(run.sink.endCount, session.encodings.count, "\(name), \(chunking)")

                // Version, the type None, ClientInit, SetPixelFormat: the
                // recorder wrote the same 34 bytes.
                XCTAssertEqual(hexString(Array(run.stream.written.prefix(34))), hexString(Array(capture.client.prefix(34))),
                               "\(name), \(chunking)")

                // After the first update with pixels the region holds the
                // known answer, whatever encoding wrote it last; nothing
                // else was ever drawn.
                var isDrawn = false
                for (index, picture) in run.sink.picturesAtEnd.enumerated() {
                    isDrawn = isDrawn || !session.encodings[index].isEmpty
                    let now = region(of: picture, width: session.width)
                    XCTAssertTrue(now == (isDrawn ? known : [UInt32](repeating: Self.black, count: known.count)),
                                  "\(name), \(chunking): update \(index + 1), encodings \(session.encodings[index])")
                    let drawn = picture.reduce(0) { $1 == Self.black ? $0 : $0 + 1 }
                    XCTAssertEqual(drawn, now.reduce(0) { $1 == Self.black ? $0 : $0 + 1 },
                                   "\(name), \(chunking): something was drawn outside the region")
                }
                XCTAssertEqual(run.delegate.events.prefix(3), [
                    .state(.connecting), .size(width: session.width, height: session.height), .state(.connected),
                ], "\(name), \(chunking)")
                XCTAssertTrue(run.delegate.events.contains(.noCursor), "\(name), \(chunking): the server sent an empty shape")
                records.append(run.sink.recorded)
                run.backend?.disconnect()
                XCTAssertTrue(run.waitForEnd(), "\(name), \(chunking)")
            }
            for record in records.dropFirst() { XCTAssertEqual(record, records[0], "\(name): another chunking, other calls") }
        }
    }

    /// The same answers, each alone on a screen that is still black. In the
    /// recording Hextile and ZRLE are drawn over the Raw picture, which is the
    /// one they hold themselves, so a decoder that left pixels out, or drew
    /// none, would pass the test above.
    @MainActor
    func testEachAnswerGivesTheWholePictureByItself() throws {
        for (bits, choice, format) in Self.formats {
            let name = "tigervnc-raw-hextile-zrle-\(bits)"
            let capture = try CaptureFile.named(name)
            let session = try session(of: capture, format: format)
            let known = try XCTUnwrap(session.raw.first, name)
            var options = RFBOptions.standard
            options.pixelFormat = choice
            options.encodings = DecodeHarness.listed
            var seen: [Int32] = []
            for (update, encodings) in zip(session.updates, session.encodings) where !encodings.isEmpty {
                // Nothing before it is missing: it is the first of its
                // encoding, so ZRLE's zlib stream begins in it.
                XCTAssertTrue(encodings == [RFBNumbers.Encoding.raw] || !seen.contains(encodings[0]), name)
                seen += encodings
                let stream = Array(capture.server[..<session.start]) + Array(capture.server[update])
                for chunking in [StreamChunking.whole, .byteByByte, .seeded(0xa10e)] {
                    let run = EngineRun([.send(stream)], chunking: chunking, options: options).connected()
                    XCTAssertTrue(run.wait(seconds: 60) { run.sink.endCount == 1 || run.delegate.hasEnded },
                                  "\(name), \(encodings), \(chunking)")
                    run.settle()
                    let picture = try XCTUnwrap(run.sink.picturesAtEnd.first, "\(name), \(encodings), \(chunking)")
                    XCTAssertTrue(region(of: picture, width: session.width) == known, "\(name), \(encodings), \(chunking)")
                }
            }
            XCTAssertEqual(seen.count, 4, name)
        }
    }

    // MARK: The two older handshakes

    @MainActor
    func testTheOlderHandshakes() throws {
        for (minor, writes) in [(3, 13), (7, 14)] {
            let name = "tigervnc-handshake-3.\(minor)"
            let capture = try CaptureFile.named(name)
            // The recorder closed once ServerInit had come.
            XCTAssertEqual(capture.records.last?.kind, .clientClosed, name)
            XCTAssertEqual(capture.client.count, writes, name)
            var options = RFBOptions.standard
            options.highestVersion = minor
            for chunking in Self.chunkings(capture) {
                let run = EngineRun([.send(capture.server)], chunking: chunking, options: options).connected()
                XCTAssertTrue(run.wait { run.delegate.states.contains(.connected) || run.delegate.hasEnded }, "\(name), \(chunking)")
                XCTAssertEqual(run.delegate.events, [.state(.connecting), .size(width: 800, height: 600), .state(.connected)],
                               "\(name), \(chunking)")
                // All that the recorder wrote, and behind it the pixel
                // format, which the recorder never sent.
                XCTAssertEqual(hexString(Array(run.stream.written.prefix(writes + 4))), hexString(capture.client + [0, 0, 0, 0]),
                               "\(name), \(chunking)")
            }
            // What else ServerInit says (docs/protocol/rfb.md 3.10).
            let alone = HandshakeRun.play(capture.server, options: options)
            XCTAssertEqual(alone.serverInit?.announcedMinor, 8, name)
            XCTAssertEqual(alone.serverInit?.agreedMinor, minor, name)
            XCTAssertEqual(alone.serverInit?.pixelFormat, .bits32, name)
            XCTAssertEqual(alone.serverInit?.name.isEmpty, false, name)
            XCTAssertEqual(alone.leftover, [], name)
        }
    }

    // MARK: The reader of recordings

    func testARecordingIsReadRecordByRecord() throws {
        let bytes = CaptureFile.magic + hex("02 00 00 00 00 00 00 00 03 61 62 63")
            + hex("01 00 00 01 02 00 00 00 01 7a") + hex("02 00 01 00 00 00 00 00 02 64 65") + hex("03 00 00 00 09 00 00 00 00")
        let capture = try CaptureFile(name: "made here", bytes: bytes)
        XCTAssertEqual(capture.records.map(\.kind), [.server, .client, .server, .clientClosed])
        XCTAssertEqual(capture.records.map(\.microseconds), [0, 258, 65_536, 9])
        XCTAssertEqual(capture.server, Array("abcde".utf8))
        XCTAssertEqual(capture.client, Array("z".utf8))
        XCTAssertEqual(capture.serverPieces, [3, 2])
    }

    func testADamagedRecordingIsRefused() {
        let good = CaptureFile.magic + hex("02 00 00 00 00 00 00 00 03 61 62 63")
        XCTAssertNoThrow(try CaptureFile(name: "", bytes: good))
        XCTAssertNoThrow(try CaptureFile(name: "", bytes: CaptureFile.magic))
        for bytes in [[], Array("RFBCAP02".utf8), Array(good.dropLast()), CaptureFile.magic + [2, 0, 0],
                      CaptureFile.magic + hex("05 00 00 00 00 00 00 00 00"), CaptureFile.magic + hex("00 00 00 00 00 00 00 00 00")] {
            XCTAssertThrowsError(try CaptureFile(name: "", bytes: bytes), hexString(bytes))
        }
        XCTAssertThrowsError(try CaptureFile.named("no-such-recording"))
    }
}
