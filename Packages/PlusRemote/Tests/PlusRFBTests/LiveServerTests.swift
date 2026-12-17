import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The whole client against a real server, through the system's TCP: the
/// test container of docs/protocol/rfb.md ("How to read these notes"),
/// TigerVNC 1.13.1 with no password, on this machine's loopback address.
///
/// Skipped, and reported as skipped, unless `PLUSRFB_LIVE_SERVER` names the
/// server as a loopback address and a port, such as `127.0.0.1:5975`. Any
/// other host is refused before anything is connected. With
/// `PLUSRFB_LIVE_SERVER_LINK` naming a second instance whose link is slowed
/// down, the frame test also measures there. Nothing here runs without a
/// server, so a continuous integration run skips all of it.
///
/// What it shows that a script cannot: that the client reads a real
/// server's bytes, as they arrive over a real socket, at each pixel format
/// with each encoding; and how many of the server's frames reach the screen,
/// read from the frame marker the container draws into its picture (see
/// `FrameMarker`). What it cannot show: anything about a Mac, Windows or a
/// device.
final class LiveServerTests: XCTestCase {
    /// A part of the test container's screen that stands still for seconds
    /// at a time at 800 by 600, the size its live runs use: the same as the
    /// recordings' (docs/protocol/rfb.md 18.2). Its animation has two
    /// scenes of about ten seconds each; in the one where a window circles
    /// the screen, the window crosses this region now and then.
    private static let stillRegion = PixelRect(x: 400, y: 0, width: 128, height: 64)

    private static let formats: [(name: String, choice: RFBPixelFormatChoice)] = [
        ("32-bit", .bits32), ("16-bit", .bits16), ("8-bit", .bits8),
    ]

    private static var isOptimised: Bool {
        var checked = false
        assert({ checked = true; return true }())
        return !checked
    }

    private func liveServer() throws -> LiveServer {
        guard let server = try LiveServer.named(LiveServer.variable) else {
            throw XCTSkip("\(LiveServer.variable) is not set: no live server to connect to.")
        }
        return server
    }

    private static func say(_ line: String) {
        print("live: \(line)")
    }

    // MARK: The address

    func testOnlyALoopbackAddressWithAPortIsTaken() throws {
        XCTAssertEqual(LiveServer.parse("127.0.0.1:5975"), LiveServer(host: "127.0.0.1", port: 5975))
        XCTAssertEqual(LiveServer.parse("127.1.2.3:1"), LiveServer(host: "127.1.2.3", port: 1))
        XCTAssertEqual(LiveServer.parse("[::1]:65535"), LiveServer(host: "::1", port: 65_535))
        for refused in ["192.0.2.1:5900", "example.invalid:5900", "localhost:5900", "127.0.0.1", "127.0.0.1:0",
                        "127.0.0.1:65536", "127.0.0.1:59x0", "127.0.0.1:+5975", "[::2]:5900", "::1:5900", "[::1]5900",
                        "128.0.0.1:5900", ":5900", ""] {
            XCTAssertNil(LiveServer.parse(refused), refused)
        }
        XCTAssertNil(try LiveServer.named("X", in: [:]))
        XCTAssertNil(try LiveServer.named("X", in: ["X": ""]))
        XCTAssertThrowsError(try LiveServer.named("X", in: ["X": "192.0.2.1:5900"]))
    }

    // MARK: 1. Each pixel format with each list

    /// Raw alone, Hextile alone, ZRLE alone and the quality's own list, at
    /// each pixel format: three seconds each, connected, at least ten
    /// updates with pixels, a marker that reads and is whole, no error.
    @MainActor
    func testEachPixelFormatWithEachEncodingList() throws {
        let server = try liveServer()
        let lists: [(name: String, encodings: [Int32]?)] = [
            ("Raw alone", [RFBNumbers.Encoding.raw]), ("Hextile alone", [RFBNumbers.Encoding.hextile]),
            ("ZRLE alone", [RFBNumbers.Encoding.zrle]), ("the balanced list", nil),
        ]
        for format in Self.formats {
            for list in lists {
                let what = "\(format.name), \(list.name)"
                let sink = LiveSink()
                let connection = LiveConnection(server, options: .live(format: format.choice, encodings: list.encodings),
                                                sink: sink)
                connection.connect()
                connection.run(seconds: 3)
                XCTAssertTrue(connection.isConnected, "\(what): \(connection.delegate.events)")
                let seen = sink.seen
                let sums = connection.stats.sums
                XCTAssertTrue(connection.close(), what)
                XCTAssertEqual(connection.delegate.end, .some(nil), what)
                XCTAssertEqual(connection.delegate.eventsAfterTheEnd, 0, what)
                XCTAssertGreaterThanOrEqual(seen.ends, 10, what)
                XCTAssertGreaterThan(seen.rectangles, 0, what)
                XCTAssertGreaterThan(seen.frames, 0, what)
                XCTAssertEqual(seen.torn, 0, what)
                XCTAssertEqual(seen.unreadable, 0, what)
                XCTAssertEqual(seen.seeThrough, 0, what)
                if let wanted = list.encodings?.first {
                    XCTAssertEqual(Set(sums.encodings.keys).subtracting([wanted, RFBNumbers.Encoding.raw]), [],
                                   "\(what): \(sums.encodingList)")
                }
                Self.say(String(format: "%@: %d updates in 3 s, %d rectangles, %.1f MB/s, %d frames, torn %d; encodings %@",
                                what, seen.ends, seen.rectangles, Double(sums.bytes) / 3e6, seen.frames, seen.torn,
                                sums.encodingList))
            }
        }
    }

    // MARK: 2. Lossless encodings give the same pixels

    /// The still region as Raw, Hextile, ZRLE and Raw again, a connection
    /// each, at each pixel format. When the two Raw pictures agree, nothing
    /// moved in between, and each other encoding has to give exactly that
    /// picture. When they do not, the round is played again, five times at
    /// most.
    @MainActor
    func testLosslessEncodingsGiveTheSamePixelsAsRaw() throws {
        let server = try liveServer()
        let region = Self.stillRegion
        let order: [(name: String, encoding: Int32)] = [
            ("Raw", RFBNumbers.Encoding.raw), ("Hextile", RFBNumbers.Encoding.hextile),
            ("ZRLE", RFBNumbers.Encoding.zrle), ("Raw again", RFBNumbers.Encoding.raw),
        ]
        for format in Self.formats {
            var settled = false
            for round in 1...5 where !settled {
                var pictures: [[UInt32]] = []
                for step in order {
                    let sink = LiveSink(readsMarker: false, region: region)
                    let connection = LiveConnection(server, options: .live(format: format.choice, encodings: [step.encoding],
                                                                           region: region), sink: sink)
                    connection.connect()
                    let arrived = connection.wait(seconds: 10) { sink.regionPicture != nil || connection.delegate.hasEnded }
                    XCTAssertTrue(connection.close(), "\(format.name) \(step.name)")
                    XCTAssertEqual(connection.delegate.end, .some(nil), "\(format.name) \(step.name)")
                    XCTAssertEqual(sink.seen.seeThrough, 0, "\(format.name) \(step.name)")
                    guard arrived, let picture = sink.regionPicture else {
                        return XCTFail("\(format.name) \(step.name): the region did not arrive in 10 s")
                    }
                    pictures.append(picture)
                }
                guard pictures[0] == pictures[3] else {
                    Self.say("\(format.name) lossless round \(round): the region moved between the two Raw pictures")
                    // The container's picture moves for ten seconds and
                    // then holds this region still for ten. Rounds three
                    // seconds apart cover more than one such stretch.
                    let pause = Date().addingTimeInterval(3)
                    while Date() < pause { RunLoop.main.run(mode: .default, before: pause) }
                    continue
                }
                settled = true
                XCTAssertEqual(pictures[1], pictures[0], "\(format.name): Hextile is not Raw's picture")
                XCTAssertEqual(pictures[2], pictures[0], "\(format.name): ZRLE is not Raw's picture")
                XCTAssertGreaterThan(Set(pictures[0]).count, 1, "\(format.name): a region of one colour shows little")
                Self.say("\(format.name) lossless, round \(round): Hextile and ZRLE gave Raw's \(region.width) by "
                    + "\(region.height) pixels, \(Set(pictures[0]).count) colours")
            }
            XCTAssertTrue(settled, "\(format.name): the region never stood still for four connections")
        }
    }

    // MARK: 3. Frames, not updates

    /// Twenty seconds at the balanced list, reading the frame marker at
    /// every end call: how many of the server's frames reached the screen,
    /// and none of them torn. On a second instance behind a slow link, when
    /// there is one: Fast at 16 bits against Fast at 32 bits, and a limit of
    /// one request outstanding against the standard two. Since the whole
    /// picture comes first (docs/protocol/rfb.md 13.3) both keep one
    /// request outstanding in ordinary running, and should measure alike.
    @MainActor
    func testFramesNotUpdates() throws {
        let server = try liveServer()
        let build = Self.isOptimised ? "optimised build" : "debug build"
        func measure(_ server: LiveServer, _ what: String, quality: PlusRFBConfiguration.Quality,
                     options: RFBOptions, seconds: Double = 20) {
            let sink = LiveSink()
            let connection = LiveConnection(server, quality: quality, options: options, sink: sink)
            connection.connect()
            connection.run(seconds: seconds)
            XCTAssertTrue(connection.isConnected, "\(what): \(connection.delegate.events)")
            let seen = sink.seen
            let sums = connection.stats.sums
            XCTAssertTrue(connection.close(), what)
            XCTAssertEqual(connection.delegate.end, .some(nil), what)
            XCTAssertGreaterThan(seen.frames, 0, what)
            XCTAssertEqual(seen.torn, 0, what)
            XCTAssertEqual(seen.unreadable, 0, what)
            XCTAssertEqual(seen.seeThrough, 0, what)
            let span = max(seen.span, 0.001)
            Self.say(String(format: "%@ (%@): %.1f server frames/s, %.1f updates/s, %.2f MB/s; per update: decoding %.2f ms, "
                            + "waiting for bytes %.2f ms, JPEG pool none (no Tight yet); torn %d of %d end calls; encodings %@",
                            what, build, Double(seen.frames) / span, Double(seen.ends) / span,
                            Double(sums.bytes) / span / 1e6, sums.decodeMilliseconds, sums.readWaitMilliseconds,
                            seen.torn, seen.ends, sums.encodingList))
        }
        measure(server, "loopback, balanced", quality: .balanced, options: .live())
        guard let link = try LiveServer.named(LiveServer.linkVariable) else {
            Self.say("\(LiveServer.linkVariable) is not set: no figures for a slow link")
            return
        }
        measure(link, "slow link, fast at 16 bits", quality: .fast, options: .live())
        measure(link, "slow link, fast at 32 bits", quality: .fast, options: .live(format: .bits32))
        measure(link, "slow link, balanced, at most one request outstanding", quality: .balanced,
                options: .live(requestsOutstanding: 1))
        measure(link, "slow link, balanced, at most two requests outstanding", quality: .balanced,
                options: .live(requestsOutstanding: 2))
    }

    // MARK: 4. The older handshakes

    /// The same server answered as 3.3 and as 3.7 (docs/protocol/rfb.md
    /// 3.3): connected, the server's size, and pixels. Only a loopback
    /// server can be named here, which matters: a client that answers 3.3
    /// leaves the choice of the login to the host.
    @MainActor
    func testTheOlderHandshakes() throws {
        let server = try liveServer()
        var sizes: [RemotePixelSize] = []
        for version in [3, 7, 8] {
            let sink = LiveSink()
            let connection = LiveConnection(server, options: .live(highestVersion: version), sink: sink)
            connection.connect()
            let drew = connection.wait(seconds: 10) { sink.seen.rectangles > 0 || connection.delegate.hasEnded }
            XCTAssertTrue(drew, "3.\(version)")
            XCTAssertTrue(connection.isConnected, "3.\(version): \(connection.delegate.events)")
            sizes.append(sink.seen.size)
            XCTAssertTrue(connection.close(), "3.\(version)")
            XCTAssertEqual(connection.delegate.end, .some(nil), "3.\(version)")
            Self.say("answered as 3.\(version): connected, \(sink.seen.size.width) by \(sink.seen.size.height), "
                + "\(sink.seen.rectangles) rectangles before the close")
        }
        XCTAssertEqual(Set(sizes).count, 1, "\(sizes)")
        XCTAssertGreaterThan(sizes.first?.width ?? 0, 0)
    }

    // MARK: 5. A slow screen

    /// A sink that takes 50 ms in every end call, for ten seconds: the
    /// connection stays up, and what is received and not yet decoded stays
    /// inside its bound (docs/protocol/rfb.md 19, rows 24 and 25).
    @MainActor
    func testASlowScreenKeepsTheConnectionAndTheBound() throws {
        let server = try liveServer()
        let sink = LiveSink(endMilliseconds: 50)
        let connection = LiveConnection(server, options: .live(), sink: sink)
        connection.connect()
        connection.run(seconds: 10)
        XCTAssertTrue(connection.isConnected, "\(connection.delegate.events)")
        let link = try XCTUnwrap(connection.backend.link)
        let limits = RFBLimits.standard
        let held = link.bytesHeld.most
        let items = link.mostItemsWaiting
        let seen = sink.seen
        XCTAssertTrue(connection.close())
        XCTAssertEqual(connection.delegate.end, .some(nil))
        XCTAssertGreaterThanOrEqual(seen.ends, 10)
        // At 50 ms an end call, at most 20 a second, and the second ten
        // seconds would be more than this.
        XCTAssertLessThanOrEqual(seen.ends, 210)
        XCTAssertEqual(seen.torn, 0)
        XCTAssertLessThanOrEqual(held, limits.inboxHighWater + limits.receiveChunk)
        // Row 25's bound on framed items, and the link's own last item.
        XCTAssertLessThanOrEqual(items, 163_842)
        Self.say("a screen that takes 50 ms an end call: \(seen.ends) updates in 10 s, \(seen.frames) frames, "
            + "at most \(held) bytes and \(items) items waiting for the decoder")
    }

    // MARK: 6. The first whole picture

    /// 120 connections at the balanced list, each held until every pixel of
    /// the screen has come: how long that takes from the first surface,
    /// which is made when the request for everything goes out, and the same
    /// for the connections whose first update held the pointer's shape and
    /// no pixel (docs/protocol/rfb.md 5.3). Every one has to bring the whole
    /// picture within 5 seconds.
    @MainActor
    func testHowSoonTheWholePictureComes() throws {
        let server = try liveServer()
        let count = 120
        var all: [Double] = []
        var pointerFirst: [Double] = []
        for index in 0..<count {
            let sink = LiveSink(readsMarker: false, timesWholePicture: true)
            let connection = LiveConnection(server, options: .live(), sink: sink)
            connection.connect()
            let came = connection.wait(seconds: 5) { sink.seen.wholeAt != nil || connection.delegate.hasEnded }
            let seen = sink.seen
            XCTAssertTrue(connection.close(), "connection \(index)")
            XCTAssertEqual(connection.delegate.end, .some(nil), "connection \(index)")
            guard came, let whole = seen.wholeAt, let start = seen.firstSurface, whole >= start else {
                XCTFail("connection \(index): no whole picture in 5 s; first update without pixels: "
                    + "\(seen.firstUpdateHadNoPixel), \(seen.ends) updates, \(seen.rectangles) rectangles")
                continue
            }
            let milliseconds = Double(whole - start) / 1e6
            all.append(milliseconds)
            if seen.firstUpdateHadNoPixel { pointerFirst.append(milliseconds) }
        }
        func figures(_ times: [Double]) -> String {
            let sorted = times.sorted()
            guard let last = sorted.last else { return "none" }
            func at(_ share: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] }
            return String(format: "%d, median %.1f ms, 90th percentile %.1f ms, longest %.1f ms",
                          sorted.count, at(0.5), at(0.9), last)
        }
        Self.say("the whole picture after the request for everything, \(count) connections: \(figures(all)); "
            + "of them with the pointer alone first: \(figures(pointerFirst))")
        XCTAssertEqual(all.count, count)
    }

    // MARK: 7. Ends

    /// A loopback port where nothing listens ends at once, in words.
    @MainActor
    func testARefusedPortEndsWithItsSentence() throws {
        let server = try liveServer()
        // Nothing listens on port 1 of loopback, as the other tests of the
        // system's TCP assume.
        let connection = LiveConnection(server.port(1), sink: LiveSink())
        let began = Date()
        connection.connect()
        XCTAssertTrue(connection.wait(seconds: 10) { connection.delegate.hasEnded })
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
        XCTAssertEqual(connection.delegate.events, [
            .state(.connecting),
            .state(.disconnected(RemoteBackendError(.connection,
                                                    message: "Nothing is listening at \(server.host), port 1."))),
        ])
    }

    /// `disconnect()` while the client waits inside the handshake for the
    /// server's list of security types, which is held back on purpose.
    @MainActor
    func testADisconnectInsideTheHandshakeEndsCleanly() throws {
        let server = try liveServer()
        let stream = try XCTUnwrap(HeldStream(server))
        let sink = RecordingSink(keepsPictures: false)
        let connection = LiveConnection(server, sink: sink, stream: stream)
        connection.connect()
        XCTAssertTrue(connection.wait(seconds: 10) { stream.heldPieces > 0 }, "the server's second piece never came")
        let began = Date()
        connection.backend.disconnect()
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.5, "disconnect() waited")
        XCTAssertTrue(connection.wait(seconds: 5) { connection.delegate.hasEnded })
        XCTAssertEqual(connection.delegate.events, [.state(.connecting), .state(.disconnecting), .state(.disconnected(nil))])
        XCTAssertNil(connection.backend.link)
        XCTAssertEqual(sink.recorded, [.attach, .detach])
    }

    /// `disconnect()` with updates arriving: once while the screen is inside
    /// an end call, and once while it is not.
    @MainActor
    func testADisconnectDuringUpdatesEndsCleanly() throws {
        let server = try liveServer()
        for heldInEnd in [true, false] {
            let what = heldInEnd ? "inside an end call" : "between end calls"
            let sink = RecordingSink(keepsPictures: false)
            let gate = heldInEnd ? sink.holdEnd(5) : nil
            let connection = LiveConnection(server, options: .live(), sink: sink)
            connection.connect()
            if let gate {
                XCTAssertTrue(gate.waitUntilHeld(seconds: 10), what)
            } else {
                XCTAssertTrue(connection.wait(seconds: 10) { sink.endCount >= 5 }, what)
            }
            let began = Date()
            connection.backend.disconnect()
            XCTAssertLessThan(Date().timeIntervalSince(began), 0.5, "\(what): disconnect() waited")
            gate?.open()
            XCTAssertTrue(connection.wait(seconds: 5) { connection.delegate.hasEnded }, what)
            XCTAssertEqual(connection.delegate.states.suffix(2), [.disconnecting, .disconnected(nil)], what)
            XCTAssertEqual(connection.delegate.eventsAfterTheEnd, 0, what)
            XCTAssertLessThanOrEqual(sink.callsAfterDetach, 1, what)
            XCTAssertEqual(sink.foreignCalls, 0, what)
            XCTAssertEqual(sink.callsOnTheMainThread, 0, what)
            XCTAssertNil(connection.backend.link, what)
            Self.say("disconnect \(what): ended after \(sink.endCount) end calls, "
                + "\(sink.callsAfterDetach) frame call after the detach")
        }
    }
}
