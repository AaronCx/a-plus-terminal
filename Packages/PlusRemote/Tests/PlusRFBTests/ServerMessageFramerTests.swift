import RemoteCore
import XCTest
@testable import PlusRFB

/// The framer, against the layouts and worked examples of
/// docs/protocol/rfb.md, sections 6 to 8, and every bound of section 19
/// that it enforces, at the bound and one past it. It is where a hostile
/// server is met: nothing it is sent may do more than end the connection
/// with a failure that names what was wrong.
final class ServerMessageFramerTests: XCTestCase {
    private let raw = RFBNumbers.Encoding.raw
    private let copyRect = RFBNumbers.Encoding.copyRect
    private let hextile = RFBNumbers.Encoding.hextile
    private let zrle = RFBNumbers.Encoding.zrle
    private let cursor = RFBNumbers.PseudoEncoding.cursor
    private let desktopSize = RFBNumbers.PseudoEncoding.desktopSize
    private let lastRect = RFBNumbers.PseudoEncoding.lastRect

    private var chunkings: [StreamChunking] {
        [.whole, .byteByByte] + (1...10).map { .seeded($0) }
    }

    private func header(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ encoding: Int32) -> RectHeader {
        RectHeader(x: x, y: y, width: width, height: height, encoding: encoding)
    }

    private func limits(_ change: (inout RFBLimits) -> Void) -> RFBLimits {
        var limits = RFBLimits.standard
        change(&limits)
        return limits
    }

    /// The stream frames to exactly `expected` in every chunking, with no
    /// failure, and ends between two messages.
    private func assertFrames(_ stream: [UInt8], to expected: [Seen], format: RFBPixelFormat = .bits32,
                              size: RemotePixelSize = RemotePixelSize(width: 800, height: 600),
                              listed: [Int32] = [1, 5, 16, -239, -223, -224], limits: RFBLimits = .standard,
                              file: StaticString = #filePath, line: UInt = #line) {
        for chunking in chunkings {
            let run = FramerRun.play(stream, chunking: chunking, format: format, size: size, listed: listed, limits: limits)
            XCTAssertNil(run.failure, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.items, expected, "\(chunking)", file: file, line: line)
            XCTAssertTrue(run.isBetweenMessages, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.offered, stream.count, "\(chunking)", file: file, line: line)
            // Every received chunk is let go once its items are.
            XCTAssertEqual(run.retainedAfterwards, 0, "\(chunking)", file: file, line: line)
        }
    }

    /// The stream fails with `expected` in every chunking, after exactly
    /// `items`: nothing of the field that was wrong is passed on, and
    /// everything before it is.
    private func assertFails(_ stream: [UInt8], with expected: RFBFailure, after items: [Seen],
                             format: RFBPixelFormat = .bits32,
                             size: RemotePixelSize = RemotePixelSize(width: 800, height: 600),
                             listed: [Int32] = [1, 5, 16, -239, -223, -224], limits: RFBLimits = .standard,
                             file: StaticString = #filePath, line: UInt = #line) {
        for chunking in chunkings {
            let run = FramerRun.play(stream, chunking: chunking, format: format, size: size, listed: listed, limits: limits)
            XCTAssertEqual(run.failure, expected, "\(chunking)", file: file, line: line)
            XCTAssertEqual(run.items, items, "\(chunking)", file: file, line: line)
        }
    }

    // MARK: Every message and encoding, from the notes' own examples

    func testRawInTheThreeFormats() {
        // rfb.md 7.2: one rectangle at 2,1, 2 by 2.
        let place = header(2, 1, 2, 2, raw)
        let thirtyTwo = hex("00 00 ff 00  00 ff 00 00  ff 00 00 00  ff ff ff 00")
        assertFrames(hex("00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00") + thirtyTwo,
                     to: [.updateBegin, .rectBegin(place, .raw(bytes: 16)), .payload(thirtyTwo), .rectEnd,
                          .updateEnd(byteCount: 32)])
        let sixteen = hex("00 f8  e0 07  1f 00  ff ff")
        assertFrames(hex("00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00") + sixteen,
                     to: [.updateBegin, .rectBegin(place, .raw(bytes: 8)), .payload(sixteen), .rectEnd,
                          .updateEnd(byteCount: 24)], format: .bits16)
        let eight = hex("e0 1c 03 ff")
        assertFrames(hex("00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00") + eight,
                     to: [.updateBegin, .rectBegin(place, .raw(bytes: 4)), .payload(eight), .rectEnd,
                          .updateEnd(byteCount: 20)], format: .bits8)
    }

    func testCopyRect() {
        // rfb.md 7.3: destination 1,0, 3 by 1; source 0,0; a 4 by 2
        // framebuffer.
        assertFrames(hex("00 00 00 01  00 01 00 00 00 03 00 01  00 00 00 01  00 00 00 00"),
                     to: [.updateBegin, .rectBegin(header(1, 0, 3, 1, copyRect), .copy(sourceX: 0, sourceY: 0)),
                          .rectEnd, .updateEnd(byteCount: 20)],
                     format: .bits8, size: RemotePixelSize(width: 4, height: 2))
    }

    func testHextileInTheThreeFormats() {
        // rfb.md 7.4: 70 by 2, five tiles. The tiles travel as they are,
        // masks and counts included.
        let head = hex("00 00 00 01  00 00 00 00 00 46 00 02 00 00 00 05")
        let place = header(0, 0, 70, 2, hextile)

        let eight = hex("""
            0e ff 00 01 10 10
            08 01 01 f0
            00
            18 02 e0 30 01 1c f1 00
            01 03 03 03 03 03 03 e0 e0 e0 1c 1c 1c
            """)
        XCTAssertEqual(head.count + eight.count, 48)
        assertFrames(head + eight, to: [.updateBegin, .rectBegin(place, .hextile), .payload(eight), .rectEnd,
                                        .updateEnd(byteCount: 48)], format: .bits8)

        let thirtyTwo = hex("""
            0e ff ff ff 00 00 00 00 00 01 10 10
            08 01 01 f0
            00
            18 02 00 00 ff 00 30 01 00 ff 00 00 f1 00
            01 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00
               00 00 ff 00 00 00 ff 00 00 00 ff 00 00 ff 00 00 00 ff 00 00 00 ff 00 00
            """)
        XCTAssertEqual(head.count + thirtyTwo.count, 96)
        assertFrames(head + thirtyTwo, to: [.updateBegin, .rectBegin(place, .hextile), .payload(thirtyTwo), .rectEnd,
                                            .updateEnd(byteCount: 96)])

        // The same tiles at 16 bits: 64 bytes in all.
        let sixteen = hex("""
            0e ff ff 00 00 01 10 10
            08 01 01 f0
            00
            18 02 00 f8 30 01 e0 07 f1 00
            01 1f 00 1f 00 1f 00 1f 00 1f 00 1f 00 00 f8 00 f8 00 f8 e0 07 e0 07 e0 07
            """)
        XCTAssertEqual(head.count + sixteen.count, 64)
        assertFrames(head + sixteen, to: [.updateBegin, .rectBegin(place, .hextile), .payload(sixteen), .rectEnd,
                                          .updateEnd(byteCount: 64)], format: .bits16)
    }

    func testZRLETwoRectanglesOnOneStream() {
        // rfb.md 7.7, updates A and B. The framer passes the compressed
        // bytes on and reads none of them.
        let dataA = hex("""
            78 01
            00 16 00 e9 ff
            80 ff ff ff ff 2c ff 00 00 13
            02 00 00 00 00 00 ff a0 50 f0 00 80
            00 00 00 ff ff
            """)
        let updateA = hex("00 00 00 01  00 00 00 00 00 44 00 05 00 00 00 10  00 00 00 22") + dataA
        XCTAssertEqual(updateA.count, 54)
        let dataB = hex("""
            00 10 00 ef ff
            83 ff ff ff 00 00 00 00 ff 00 80 06 01 82 08 01
            00 00 00 ff ff
            """)
        let updateB = hex("00 00 00 01  00 0a 00 08 00 06 00 03 00 00 00 10  00 00 00 1a") + dataB
        XCTAssertEqual(updateB.count, 46)

        assertFrames(updateA + updateB, to: [
            .updateBegin, .rectBegin(header(0, 0, 68, 5, zrle), .zrle(compressed: 34)), .payload(dataA), .rectEnd,
            .updateEnd(byteCount: 54),
            .updateBegin, .rectBegin(header(10, 8, 6, 3, zrle), .zrle(compressed: 26)), .payload(dataB), .rectEnd,
            .updateEnd(byteCount: 46),
        ])
    }

    func testCursor() {
        // rfb.md 8.1: a 3 by 2 shape with hotspot 1,0: 24 bytes of image,
        // 2 bytes of mask.
        let shape = hex("""
            00 00 00 00  ff ff ff 00  00 00 00 00
            ff ff ff 00  00 00 00 00  ff ff ff 00
            a0 40
            """)
        assertFrames(hex("00 00 00 01  00 01 00 00 00 03 00 02 ff ff ff 11") + shape,
                     to: [.updateBegin, .cursor(hotspotX: 1, hotspotY: 0, width: 3, height: 2), .payload(shape),
                          .rectEnd, .updateEnd(byteCount: 42)])
        // The image is whole pixels of the format in force; the mask is a
        // bit a pixel, each row filled up to a byte: 9 by 16 has 2 a row.
        let nine = [UInt8](repeating: 0x55, count: 9 * 16 * 2 + 2 * 16)
        assertFrames(update([rectHeader(4, 8, 9, 16, cursor) + nine]),
                     to: [.updateBegin, .cursor(hotspotX: 4, hotspotY: 8, width: 9, height: 16), .payload(nine),
                          .rectEnd, .updateEnd(byteCount: 16 + nine.count)], format: .bits16)
        // The four numbers are not a place on the screen: a hotspot outside
        // the framebuffer is not the framer's to refuse.
        assertFrames(update([rectHeader(900, 700, 1, 1, cursor) + [1, 2, 3, 4, 0x80]]),
                     to: [.updateBegin, .cursor(hotspotX: 900, hotspotY: 700, width: 1, height: 1),
                          .payload([1, 2, 3, 4, 0x80]), .rectEnd, .updateEnd(byteCount: 21)])
    }

    func testACursorOfNoSizeHasNoData() {
        // What one server sent as the very first rectangle of its first
        // update (rfb.md 8.1). The next rectangle follows at once.
        let pixel = hex("00 00 ff 00")
        for (width, height) in [(0, 0), (0, 7), (7, 0)] {
            assertFrames(update([rectHeader(0, 0, width, height, cursor), rectHeader(0, 0, 1, 1, raw) + pixel]),
                         to: [.updateBegin, .cursor(hotspotX: 0, hotspotY: 0, width: width, height: height), .rectEnd,
                              .rectBegin(header(0, 0, 1, 1, raw), .raw(bytes: 4)), .payload(pixel), .rectEnd,
                              .updateEnd(byteCount: 32)])
        }
    }

    func testDesktopSize() {
        // rfb.md 8.2: a change to 1024 by 768, alone in its update.
        let stream = hex("00 00 00 01  00 00 00 00 04 00 03 00 ff ff ff 21")
        assertFrames(stream, to: [.updateBegin, .resize(width: 1_024, height: 768, .desktopSize),
                                  .updateEnd(byteCount: 16)])
        XCTAssertEqual(FramerRun.play(stream).size, RemotePixelSize(width: 1_024, height: 768))
        // The same size as now is nothing at all, so a server that repeats
        // it cannot make the client ask again and again. The header's x and
        // y are ignored.
        assertFrames(update([rectHeader(5, 6, 800, 600, desktopSize)]),
                     to: [.updateBegin, .updateEnd(byteCount: 16)])
    }

    func testLastRect() {
        // rfb.md 8.3: an update announced as 65,535 rectangles that holds
        // one Raw pixel.
        let stream = hex("""
            00 00 ff ff
            00 00 00 00 00 01 00 01 00 00 00 00
            00 00 ff 00
            00 00 00 00 00 00 00 00 ff ff ff 20
            """)
        let expected: [Seen] = [.updateBegin, .rectBegin(header(0, 0, 1, 1, raw), .raw(bytes: 4)),
                                .payload(hex("00 00 ff 00")), .rectEnd, .updateEnd(byteCount: 32)]
        assertFrames(stream, to: expected)
        // The marker's four numbers mean nothing, whatever they hold.
        let odd = Array(stream.dropLast(12)) + rectHeader(65_535, 65_535, 65_535, 65_535, lastRect)
        assertFrames(odd, to: expected)
    }

    func testLastRectBeforeTheCountAndTheCountBeforeLastRect() {
        let pixel = hex("11 22 33 00")
        let one = rectHeader(0, 0, 1, 1, raw) + pixel
        let rect: [Seen] = [.rectBegin(header(0, 0, 1, 1, raw), .raw(bytes: 4)), .payload(pixel), .rectEnd]
        let marker = rectHeader(0, 0, 0, 0, lastRect)
        let bell: [UInt8] = [2]

        // The marker comes first: the update ends there, and what follows
        // is the next message.
        var run = FramerRun.play(updateHeader(rectangles: 5) + one + marker + bell)
        XCTAssertEqual(run.items, [.updateBegin] + rect + [.updateEnd(byteCount: 32)])
        XCTAssertEqual(run.bells, 1)
        XCTAssertNil(run.failure)

        // The count comes first: the update ends with its second rectangle,
        // and no marker follows.
        run = FramerRun.play(updateHeader(rectangles: 2) + one + one + bell)
        XCTAssertEqual(run.items, [.updateBegin] + rect + rect + [.updateEnd(byteCount: 36)])
        XCTAssertEqual(run.bells, 1)

        // Both at once: the marker is the last rectangle the count
        // announced.
        assertFrames(updateHeader(rectangles: 2) + one + marker,
                     to: [.updateBegin] + rect + [.updateEnd(byteCount: 32)])
        // A marker alone, as the only rectangle.
        assertFrames(updateHeader(rectangles: 1) + marker, to: [.updateBegin, .updateEnd(byteCount: 16)])

        // The placeholder is not tested for 65,535: any count will do.
        assertFrames(updateHeader(rectangles: 65_534) + one + marker,
                     to: [.updateBegin] + rect + [.updateEnd(byteCount: 32)])
    }

    func testAnUpdateOfNoRectangles() {
        // rfb.md 6.1: a complete, empty update.
        assertFrames(hex("00 00 00 00"), to: [.updateBegin, .updateEnd(byteCount: 4)])
        assertFrames(hex("00 ff 00 00  00 00 00 00"),
                     to: [.updateBegin, .updateEnd(byteCount: 4), .updateBegin, .updateEnd(byteCount: 4)])
    }

    func testTheOtherThreeMessages() {
        // rfb.md 6.2: entries 0 and 1 set to black and white. Read and
        // dropped: no item.
        assertFrames(hex("01 00 00 00 00 02  00 00 00 00 00 00  ff ff ff ff ff ff"), to: [])
        // rfb.md 6.3: three bells, three single bytes.
        let bells = FramerRun.play([2, 2, 2], chunking: .byteByByte)
        XCTAssertEqual(bells.items, [])
        XCTAssertEqual(bells.bells, 3)
        XCTAssertTrue(bells.isBetweenMessages)
        // rfb.md 6.4: `ok`.
        assertFrames(hex("03 00 00 00 00 00 00 02 6f 6b"), to: [.cutText(hex("6f 6b"), truncated: false)])
        // An empty text is a text: the host's clipboard was emptied.
        assertFrames(hex("03 00 00 00 00 00 00 00"), to: [.cutText([], truncated: false)])
        // Padding is never examined.
        assertFrames(hex("03 aa bb cc 00 00 00 01 41  01 ee 00 07 00 00  00 dd 00 00"),
                     to: [.cutText([0x41], truncated: false), .updateBegin, .updateEnd(byteCount: 4)])
    }

    func testMessagesOneAfterAnother() {
        // Bell and ServerCutText can come at any moment between two
        // messages (rfb.md 6.6), and one chunk can hold several messages.
        let pixel = hex("00 00 ff 00")
        let stream = [2]
            + update([rectHeader(0, 0, 0, 0, cursor), rectHeader(3, 4, 1, 1, raw) + pixel])
            + hex("03 00 00 00 00 00 00 02 6f 6b")
            + hex("01 00 00 05 00 01  12 34 56 78 9a bc")
            + [2]
            + update([rectHeader(1, 0, 3, 1, copyRect) + hex("00 00 00 00")])
        let run = FramerRun.play(stream)
        XCTAssertEqual(run.bells, 2)
        assertFrames(stream, to: [
            .updateBegin, .cursor(hotspotX: 0, hotspotY: 0, width: 0, height: 0), .rectEnd,
            .rectBegin(header(3, 4, 1, 1, raw), .raw(bytes: 4)), .payload(pixel), .rectEnd,
            .updateEnd(byteCount: 32),
            .cutText(hex("6f 6b"), truncated: false),
            .updateBegin, .rectBegin(header(1, 0, 3, 1, copyRect), .copy(sourceX: 0, sourceY: 0)), .rectEnd,
            .updateEnd(byteCount: 20),
        ])
    }

    // MARK: What is not accepted

    func testAnUnknownMessageType() {
        // rfb.md 6.5. 150 and 248 belong to extensions this build does not
        // list, so they are as unknown as 252.
        for type in [UInt8(4), 5, 150, 248, 252, 255] {
            assertFails([type, 0, 0, 0], with: .protocolError("unknown message type \(type)"), after: [])
        }
        // After a whole message, too.
        assertFails(hex("00 00 00 00 fc"), with: .protocolError("unknown message type 252"),
                    after: [.updateBegin, .updateEnd(byteCount: 4)])
        XCTAssertEqual(RFBFailure.protocolError("unknown message type 252").message(host: "example.invalid", port: 5900),
                       "The host sent data this app could not read (unknown message type 252).")
    }

    func testAnUnknownEncoding() {
        // Numbers nobody listed: Tight, RRE, ExtendedDesktopSize, and
        // numbers that mean nothing.
        for encoding in [Int32(7), 2, 15, -308, -312, -232, 99, Int32.max, Int32.min] {
            assertFails(update([rectHeader(1, 2, 3, 4, encoding)]),
                        with: .protocolError("unknown encoding \(encoding), rectangle 1,2 3x4"), after: [.updateBegin])
        }
        // An encoding the framer can read is refused all the same when the
        // client did not list it: the server may use only what was listed.
        for encoding in [copyRect, hextile, zrle, cursor, desktopSize, lastRect] {
            assertFails(update([rectHeader(0, 0, 1, 1, encoding)]),
                        with: .protocolError("unknown encoding \(encoding), rectangle 0,0 1x1"), after: [.updateBegin],
                        listed: [])
        }
        // Raw is allowed whether listed or not.
        assertFrames(update([rectHeader(0, 0, 1, 1, raw) + [1, 2, 3, 4]]),
                     to: [.updateBegin, .rectBegin(header(0, 0, 1, 1, raw), .raw(bytes: 4)), .payload([1, 2, 3, 4]),
                          .rectEnd, .updateEnd(byteCount: 20)], listed: [])
        // A number that was listed and that this build cannot read yet.
        assertFails(update([rectHeader(0, 0, 1, 1, 7)]),
                    with: .protocolError("unknown encoding 7, rectangle 0,0 1x1"), after: [.updateBegin],
                    listed: [7, -308])
    }

    // MARK: Row 7: a pixel rectangle lies inside the framebuffer

    func testARectangleAtTheEdgeAndOnePast() {
        // An 800 by 600 framebuffer. For each encoding: the last column and
        // the last row are inside, one further is not, and nothing of the
        // rectangle is passed on.
        struct Case { let x, y, width, height: Int; let inside: Bool }
        let cases = [
            Case(x: 799, y: 599, width: 1, height: 1, inside: true),
            Case(x: 0, y: 0, width: 800, height: 600, inside: true),
            Case(x: 800, y: 600, width: 0, height: 0, inside: true),
            Case(x: 800, y: 0, width: 1, height: 1, inside: false),
            Case(x: 799, y: 0, width: 2, height: 1, inside: false),
            Case(x: 0, y: 600, width: 1, height: 1, inside: false),
            Case(x: 0, y: 599, width: 1, height: 2, inside: false),
            Case(x: 801, y: 0, width: 0, height: 0, inside: false),
            Case(x: 0, y: 601, width: 0, height: 0, inside: false),
            Case(x: 0, y: 0, width: 801, height: 1, inside: false),
            Case(x: 0, y: 0, width: 1, height: 601, inside: false),
            Case(x: 65_535, y: 65_535, width: 65_535, height: 65_535, inside: false),
        ]
        let names: [(Int32, String)] = [(raw, "Raw"), (copyRect, "CopyRect"), (hextile, "Hextile"), (zrle, "ZRLE")]
        for (encoding, name) in names {
            for item in cases {
                let stream = updateHeader(rectangles: 1) + rectHeader(item.x, item.y, item.width, item.height, encoding)
                let run = FramerRun.play(stream)
                if item.inside {
                    XCTAssertNil(run.failure, "\(name) \(item)")
                } else {
                    let detail = "\(name), rectangle \(item.x),\(item.y) \(item.width)x\(item.height): outside the 800x600 framebuffer"
                    XCTAssertEqual(run.failure, .protocolError(detail), "\(name) \(item)")
                    XCTAssertEqual(run.items, [.updateBegin], "\(name) \(item)")
                }
            }
        }
        assertFails(update([rectHeader(799, 0, 2, 1, raw) + [UInt8](repeating: 0, count: 8)]),
                    with: .protocolError("Raw, rectangle 799,0 2x1: outside the 800x600 framebuffer"), after: [.updateBegin])
    }

    // MARK: Row 8: a CopyRect's source lies inside the framebuffer

    func testACopyRectSourceAtTheEdgeAndOnePast() {
        func copy(_ sourceX: Int, _ sourceY: Int, width: Int = 10, height: Int = 10) -> [UInt8] {
            update([rectHeader(0, 0, width, height, copyRect) + u16(sourceX) + u16(sourceY)])
        }
        let place = header(0, 0, 10, 10, copyRect)
        // The last position at which a 10 by 10 source fits.
        assertFrames(copy(790, 590), to: [.updateBegin, .rectBegin(place, .copy(sourceX: 790, sourceY: 590)), .rectEnd,
                                          .updateEnd(byteCount: 20)])
        // One past it on either axis, and as far out as the field can say.
        for (x, y) in [(791, 0), (0, 591), (800, 600), (65_535, 65_535)] {
            assertFails(copy(x, y),
                        with: .protocolError("CopyRect, rectangle 0,0 10x10: source \(x),\(y) outside the 800x600 framebuffer"),
                        after: [.updateBegin])
        }
        // A copy of no size: its source's corner still has to be inside.
        assertFrames(copy(800, 600, width: 0, height: 0),
                     to: [.updateBegin, .rectBegin(header(0, 0, 0, 0, copyRect), .copy(sourceX: 800, sourceY: 600)),
                          .rectEnd, .updateEnd(byteCount: 20)])
        assertFails(copy(801, 0, width: 0, height: 0),
                    with: .protocolError("CopyRect, rectangle 0,0 0x0: source 801,0 outside the 800x600 framebuffer"),
                    after: [.updateBegin])
    }

    // MARK: A rectangle of no size

    func testAZeroSizeRectangleOfEveryEncodingStillConsumesItsData() {
        // rfb.md 7.1, rule 2. After each one a bell and an empty update
        // show that the stream is still in step.
        let tail: [UInt8] = [2, 0, 0, 0, 0]
        func assertInStep(_ rectangle: [UInt8], _ expected: [Seen], count: Int,
                          file: StaticString = #filePath, line: UInt = #line) {
            for chunking in chunkings {
                let run = FramerRun.play(update([rectangle]) + tail, chunking: chunking)
                XCTAssertNil(run.failure, "\(chunking)", file: file, line: line)
                XCTAssertEqual(run.items, [.updateBegin] + expected
                               + [.updateEnd(byteCount: count), .updateBegin, .updateEnd(byteCount: 4)],
                               "\(chunking)", file: file, line: line)
                XCTAssertEqual(run.bells, 1, "\(chunking)", file: file, line: line)
            }
        }
        for (width, height) in [(0, 0), (0, 9), (9, 0)] {
            // Raw: no bytes.
            assertInStep(rectHeader(3, 3, width, height, raw),
                         [.rectBegin(header(3, 3, width, height, raw), .raw(bytes: 0)), .rectEnd], count: 16)
            // CopyRect: its 4 bytes.
            assertInStep(rectHeader(3, 3, width, height, copyRect) + hex("00 05 00 06"),
                         [.rectBegin(header(3, 3, width, height, copyRect), .copy(sourceX: 5, sourceY: 6)), .rectEnd],
                         count: 20)
            // Hextile: no tiles.
            assertInStep(rectHeader(3, 3, width, height, hextile),
                         [.rectBegin(header(3, 3, width, height, hextile), .hextile), .rectEnd], count: 16)
            // ZRLE: the length and that many bytes, which still go through
            // the decompressor.
            let flush = hex("00 00 00 ff ff")
            assertInStep(rectHeader(3, 3, width, height, zrle) + u32(5) + flush,
                         [.rectBegin(header(3, 3, width, height, zrle), .zrle(compressed: 5)), .payload(flush), .rectEnd],
                         count: 25)
            // ZRLE with a length of zero.
            assertInStep(rectHeader(3, 3, width, height, zrle) + u32(0),
                         [.rectBegin(header(3, 3, width, height, zrle), .zrle(compressed: 0)), .rectEnd], count: 20)
        }
    }

    // MARK: Row 5: the framebuffer's size at a resize

    func testAResizeAtTheBoundsOfTheFramebuffer() {
        func resize(_ width: Int, _ height: Int) -> [UInt8] {
            update([rectHeader(0, 0, width, height, desktopSize)])
        }
        for (width, height) in [(1, 1), (16_384, 1), (1, 16_384), (8_000, 5_000), (5_120, 2_880)] {
            assertFrames(resize(width, height),
                         to: [.updateBegin, .resize(width: width, height: height, .desktopSize), .updateEnd(byteCount: 16)])
        }
        for (width, height) in [(0, 0), (0, 600), (800, 0), (16_385, 1), (1, 16_385), (8_001, 5_000), (65_535, 65_535)] {
            assertFails(resize(width, height), with: .framebufferSize(width: width, height: height), after: [.updateBegin])
        }
        // A refused size is not taken: the framer's size is as it was.
        XCTAssertEqual(FramerRun.play(resize(16_385, 1)).size, RemotePixelSize(width: 800, height: 600))
        // Lowered limits.
        let small = limits { $0.framebufferSide = 100; $0.framebufferPixels = 5_000 }
        assertFrames(resize(100, 50), to: [.updateBegin, .resize(width: 100, height: 50, .desktopSize),
                                           .updateEnd(byteCount: 16)], limits: small)
        assertFails(resize(101, 1), with: .framebufferSize(width: 101, height: 1), after: [.updateBegin], limits: small)
        assertFails(resize(100, 51), with: .framebufferSize(width: 100, height: 51), after: [.updateBegin], limits: small)
    }

    func testADesktopSizeInTheMiddleOfAnUpdate() {
        // rfb.md 8.2, step 3: the new size holds from that rectangle on,
        // also for a rectangle that follows in the same update.
        let pixel = hex("00 00 ff 00")
        let far = rectHeader(1_000, 700, 1, 1, raw) + pixel
        let grow = rectHeader(0, 0, 1_024, 768, desktopSize)
        let farBegin = Seen.rectBegin(header(1_000, 700, 1, 1, raw), .raw(bytes: 4))

        // It fits only the new size, and comes after the change.
        assertFrames(update([grow, far]),
                     to: [.updateBegin, .resize(width: 1_024, height: 768, .desktopSize), farBegin, .payload(pixel),
                          .rectEnd, .updateEnd(byteCount: 32)])
        // The same rectangle before the change is outside.
        assertFails(update([far, grow]),
                    with: .protocolError("Raw, rectangle 1000,700 1x1: outside the 800x600 framebuffer"), after: [.updateBegin])
        // After a change to a smaller size, a rectangle that fitted the old
        // one is outside.
        let shrink = rectHeader(0, 0, 640, 480, desktopSize)
        let old = rectHeader(700, 500, 1, 1, raw) + pixel
        assertFails(update([shrink, old]),
                    with: .protocolError("Raw, rectangle 700,500 1x1: outside the 640x480 framebuffer"),
                    after: [.updateBegin, .resize(width: 640, height: 480, .desktopSize)])
        // The size lasts into the next update.
        assertFrames(update([grow]) + update([far]),
                     to: [.updateBegin, .resize(width: 1_024, height: 768, .desktopSize), .updateEnd(byteCount: 16),
                          .updateBegin, farBegin, .payload(pixel), .rectEnd, .updateEnd(byteCount: 20)])
        // A CopyRect's source is checked against the size in force too.
        let copy = rectHeader(0, 0, 1, 1, copyRect) + u16(900) + u16(0)
        assertFails(update([copy]),
                    with: .protocolError("CopyRect, rectangle 0,0 1x1: source 900,0 outside the 800x600 framebuffer"),
                    after: [.updateBegin])
        assertFrames(update([grow, copy]),
                     to: [.updateBegin, .resize(width: 1_024, height: 768, .desktopSize),
                          .rectBegin(header(0, 0, 1, 1, copyRect), .copy(sourceX: 900, sourceY: 0)), .rectEnd,
                          .updateEnd(byteCount: 32)])
    }

    // MARK: Row 6: the number of rectangles

    func testTheLargestNumberOfRectangles() {
        // 65,535 rectangles, each read, none of any size: the count is the
        // field's own range and is never a size of anything.
        let stream = updateHeader(rectangles: 65_535)
            + (0..<65_535).flatMap { _ in rectHeader(0, 0, 0, 0, raw) }
        let run = FramerRun.play(stream)
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.items.count, 2 + 2 * 65_535)
        XCTAssertEqual(run.items.last, .updateEnd(byteCount: 4 + 12 * 65_535))
        XCTAssertTrue(run.isBetweenMessages)
        // One rectangle fewer than announced: the update is not over.
        let short = FramerRun.play(Array(stream.dropLast(12)))
        XCTAssertNil(short.failure)
        XCTAssertFalse(short.isBetweenMessages)
        XCTAssertNotEqual(short.items.last, .updateEnd(byteCount: 4 + 12 * 65_534))
    }

    // MARK: Row 9: the Hextile mask

    func testAHextileMaskWithABitAbove16() {
        // The bound: every bit up to 16 set, and the raw bit clear. A mask
        // of 0x1e has a background, a foreground and a count; here of zero
        // subrectangles.
        let fine = hex("1e 11 22 00")
        assertFrames(update([rectHeader(0, 0, 16, 16, hextile) + fine]),
                     to: [.updateBegin, .rectBegin(header(0, 0, 16, 16, hextile), .hextile), .payload(fine), .rectEnd,
                          .updateEnd(byteCount: 20)], format: .bits8)
        // One past it: the bits 32, 64 and 128 mean something only in an
        // encoding the client never lists.
        for mask in [UInt8(0x20), 0x40, 0x80, 0x22, 0xfe] {
            assertFails(update([rectHeader(0, 0, 16, 16, hextile) + [mask, 0, 0, 0]]),
                        with: .protocolError("Hextile: tile mask \(mask) at 0,0 of its rectangle"),
                        after: [.updateBegin, .rectBegin(header(0, 0, 16, 16, hextile), .hextile)], format: .bits8)
        }
        // With the raw bit set every other bit is to be ignored.
        let rawTile = [UInt8(0xff)] + [UInt8](repeating: 7, count: 4)
        assertFrames(update([rectHeader(0, 0, 2, 2, hextile) + rawTile]),
                     to: [.updateBegin, .rectBegin(header(0, 0, 2, 2, hextile), .hextile), .payload(rawTile), .rectEnd,
                          .updateEnd(byteCount: 21)], format: .bits8)
        // A bad mask in a later tile: the tiles before it were valid and
        // are passed on, in every chunking, and the bad one is not.
        let first = hex("02 ff")
        assertFails(update([rectHeader(0, 0, 32, 2, hextile) + first + [0x20, 0, 0]]),
                    with: .protocolError("Hextile: tile mask 32 at 16,0 of its rectangle"),
                    after: [.updateBegin, .rectBegin(header(0, 0, 32, 2, hextile), .hextile), .payload(first)],
                    format: .bits8)
    }

    func testHextileTilesAreWalkedForTheirLengthOnly() {
        // The six inputs of rfb.md 7.4 that a decoder must survive. The
        // framer reads lengths and no colours, so the first four frame, and
        // their faults are the decoder's to find.
        let head = hex("00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05")
        let place = header(0, 0, 32, 2, hextile)
        let framed: [[UInt8]] = [
            hex("00 00"),
            [1] + [UInt8](repeating: 9, count: 32) + [0],
            hex("1a ff 01 e0 00 00") + hex("08 01 00 00"),
            hex("0e ff 00 01 00 02") + hex("00"),
        ]
        for tiles in framed {
            assertFrames(head + tiles, to: [.updateBegin, .rectBegin(place, .hextile), .payload(tiles), .rectEnd,
                                            .updateEnd(byteCount: 16 + tiles.count)], format: .bits8)
        }
        // Rectangle 18 wide: the last tile is 2 wide.
        let narrow = hex("02 ff") + hex("0e ff 00 01 20 00")
        assertFrames(update([rectHeader(0, 0, 18, 2, hextile) + narrow]),
                     to: [.updateBegin, .rectBegin(header(0, 0, 18, 2, hextile), .hextile), .payload(narrow), .rectEnd,
                          .updateEnd(byteCount: 16 + narrow.count)], format: .bits8)
        // The data stops inside a tile: no failure of the framer's, and the
        // stream is not between two messages, which is what tells the link
        // that the connection broke in the middle of one.
        let cut = hex("0e ff 00 02 00 00")
        for chunking in chunkings {
            let run = FramerRun.play(head + cut, chunking: chunking, format: .bits8)
            XCTAssertNil(run.failure, "\(chunking)")
            XCTAssertFalse(run.isBetweenMessages, "\(chunking)")
            XCTAssertEqual(run.items, [.updateBegin, .rectBegin(place, .hextile), .payload(cut)], "\(chunking)")
        }
    }

    func testTheLongestHextileTiles() {
        // 255 subrectangles, each with a colour of its own, at 32 bits:
        // 1 + 4 + 1 + 255 * 6 bytes. And a raw tile: 1 + 256 * 4.
        let coloured = [UInt8(0x1a)] + [1, 2, 3, 4] + [255] + [UInt8](repeating: 0, count: 255 * 6)
        let rawTile = [UInt8(1)] + [UInt8](repeating: 0x33, count: 1_024)
        let tiles = coloured + rawTile
        assertFrames(update([rectHeader(0, 0, 32, 16, hextile) + tiles]),
                     to: [.updateBegin, .rectBegin(header(0, 0, 32, 16, hextile), .hextile), .payload(tiles), .rectEnd,
                          .updateEnd(byteCount: 16 + tiles.count)])
    }

    // MARK: Row 11: the length of a ZRLE rectangle

    func testAZRLELengthAtItsBoundAndOnePast() {
        // 68 by 5 is two tiles and 340 pixels. The bound is
        // 2 * (tiles + pixels * (CPIXEL bytes + 1)) + 1024.
        let rows: [(RFBPixelFormat, Int)] = [(.bits32, 3_748), (.bits16, 3_068), (.bits8, 2_388)]
        let place = header(0, 0, 68, 5, zrle)
        for (format, bound) in rows {
            XCTAssertEqual(RFBLimits.standard.zrleLengthMaximum(width: 68, height: 5, cpixelBytes: format.cpixelBytes), bound)
            let data = (0..<bound).map { UInt8(truncatingIfNeeded: $0) }
            assertFrames(update([rectHeader(0, 0, 68, 5, zrle) + u32(UInt32(bound)) + data]),
                         to: [.updateBegin, .rectBegin(place, .zrle(compressed: bound)), .payload(data), .rectEnd,
                              .updateEnd(byteCount: 20 + bound)], format: format)
            // One past: refused before a byte of it is passed on, and
            // before the rectangle is begun.
            assertFails(update([rectHeader(0, 0, 68, 5, zrle) + u32(UInt32(bound + 1)) + data]),
                        with: .protocolError("ZRLE, rectangle 0,0 68x5: length \(bound + 1) above \(bound)"),
                        after: [.updateBegin], format: format)
        }
        // The largest the field can say.
        assertFails(update([rectHeader(0, 0, 68, 5, zrle) + u32(0xffff_ffff)]),
                    with: .protocolError("ZRLE, rectangle 0,0 68x5: length 4294967295 above 3748"), after: [.updateBegin])
        // A rectangle of no size may carry the slack and no more.
        assertFails(update([rectHeader(0, 0, 0, 0, zrle) + u32(1_025)]),
                    with: .protocolError("ZRLE, rectangle 0,0 0x0: length 1025 above 1024"), after: [.updateBegin])
    }

    // MARK: Row 19: the size of a cursor

    func testACursorAtItsBoundAndOnePast() {
        // 1,024 by 1,024 at 32 bits: 4 MiB of image and 128 KiB of mask.
        let most = 1_024 * 1_024 * 4 + 128 * 1_024
        let shape = [UInt8](repeating: 0x5a, count: most)
        let run = FramerRun.play(update([rectHeader(0, 0, 1_024, 1_024, cursor) + shape]))
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.items.count, 5)
        XCTAssertEqual(run.items.first, .updateBegin)
        XCTAssertEqual(run.items[1], .cursor(hotspotX: 0, hotspotY: 0, width: 1_024, height: 1_024))
        XCTAssertEqual(run.items.last, .updateEnd(byteCount: 16 + most))
        XCTAssertTrue(run.isBetweenMessages)

        // One past, on either side: refused before any byte of it is read.
        for (width, height) in [(1_025, 1), (1, 1_025), (1_025, 1_025), (65_535, 65_535), (1_025, 0), (0, 1_025)] {
            assertFails(update([rectHeader(0, 0, width, height, cursor)]),
                        with: .protocolError("Cursor \(width)x\(height): larger than 1024x1024"), after: [.updateBegin])
        }
        // A lowered limit.
        let small = limits { $0.cursorSide = 2 }
        assertFrames(update([rectHeader(0, 0, 2, 2, cursor) + [UInt8](repeating: 1, count: 18)]),
                     to: [.updateBegin, .cursor(hotspotX: 0, hotspotY: 0, width: 2, height: 2),
                          .payload([UInt8](repeating: 1, count: 18)), .rectEnd, .updateEnd(byteCount: 34)], limits: small)
        assertFails(update([rectHeader(0, 0, 3, 1, cursor)]),
                    with: .protocolError("Cursor 3x1: larger than 2x2"), after: [.updateBegin], limits: small)
    }

    // MARK: Row 21: the length of a ServerCutText

    func testACutTextAtItsBoundAndOnePast() {
        let megabyte = 1 << 20
        let text = (0..<megabyte + 1).map { UInt8(truncatingIfNeeded: $0 &* 7) }
        let bell: [UInt8] = [2]

        // Exactly what is kept.
        var run = FramerRun.play(hex("03 00 00 00") + u32(UInt32(megabyte)) + Array(text.prefix(megabyte)) + bell)
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.items.count, 1)
        XCTAssertTrue(run.items.first == .cutText(Array(text.prefix(megabyte)), truncated: false))
        XCTAssertEqual(run.bells, 1)

        // One byte more: the first megabyte is kept, the last byte is read
        // and dropped, and the next message is in step.
        run = FramerRun.play(hex("03 00 00 00") + u32(UInt32(megabyte + 1)) + text + bell)
        XCTAssertNil(run.failure)
        XCTAssertTrue(run.items == [.cutText(Array(text.prefix(megabyte)), truncated: true)])
        XCTAssertEqual(run.bells, 1)
        XCTAssertTrue(run.isBetweenMessages)

        // A length with its top bit set is a protocol error; the largest
        // without it is read (and dropped beyond what is kept).
        assertFails(hex("03 00 00 00 80 00 00 00"), with: .protocolError("cut text length 2147483648"), after: [])
        assertFails(hex("03 00 00 00 ff ff ff ff"), with: .protocolError("cut text length 4294967295"), after: [])
        let huge = FramerRun.play(hex("03 00 00 00 7f ff ff ff") + [UInt8](repeating: 0x41, count: 100),
                                  limits: limits { $0.cutTextKeptBytes = 10 })
        XCTAssertNil(huge.failure)
        XCTAssertEqual(huge.items, [.cutText([UInt8](repeating: 0x41, count: 10), truncated: true)])
        XCTAssertFalse(huge.isBetweenMessages)
    }

    func testACutTextIsOnePieceWhereverTheChunksCutIt() {
        // With a lowered limit: 16 bytes are kept of 40, and what follows
        // is in step, in every chunking.
        let small = limits { $0.cutTextKeptBytes = 16 }
        let text = (0..<40).map { UInt8(0x30 + $0) }
        let stream = hex("03 00 00 00") + u32(40) + text + hex("00 00 00 00")
        assertFrames(stream, to: [.cutText(Array(text.prefix(16)), truncated: true), .updateBegin,
                                  .updateEnd(byteCount: 4)], limits: small)
        assertFrames(hex("03 00 00 00") + u32(16) + Array(text.prefix(16)),
                     to: [.cutText(Array(text.prefix(16)), truncated: false)], limits: small)
        assertFrames(hex("03 00 00 00") + u32(17) + Array(text.prefix(17)),
                     to: [.cutText(Array(text.prefix(16)), truncated: true)], limits: small)
        // Nothing is kept at all.
        assertFrames(hex("03 00 00 00") + u32(3) + [1, 2, 3], to: [.cutText([], truncated: true)],
                     limits: limits { $0.cutTextKeptBytes = 0 })
    }

    // MARK: Rows 24 and 27: what the framer holds, and how it is counted

    func testAUnitThatAChunkBoundaryCutsIsPutTogetherAndCounted() {
        let ledger = ChunkLedger()
        var framer = ServerMessageFramer(format: .bits32, size: RemotePixelSize(width: 800, height: 600),
                                         listed: ListedExtensions(encodings: []), ledger: ledger)
        var kept: [FramedItem] = []
        func feed(_ bytes: [UInt8]) -> Chunk {
            let chunk = Chunk(Data(bytes), ledger: ledger)
            XCTAssertNil(thrownFailure { try framer.consume(chunk.whole) { kept.append($0) } })
            return chunk
        }

        // A text that lies inside one chunk travels as a slice of that
        // chunk: nothing is copied.
        /// Looks at the text that came last. The slice is the closure's
        /// alone, so that nothing of the test keeps its chunk alive
        /// afterwards.
        func withLastText(_ body: (ChunkSlice) -> Void) {
            guard case .cutText(let slice, false)? = kept.last else { return XCTFail("no text came last") }
            body(slice)
        }

        var first: Chunk? = feed(hex("03 00 00 00 00 00 00 03 61 62 63"))
        withLastText { slice in
            XCTAssertTrue(slice.chunk === first)
            XCTAssertEqual(slice.range, 8..<11)
        }
        XCTAssertEqual(framer.assemblingBytes, 0)
        // The slice keeps the whole chunk on the ledger, at its whole size.
        first = nil
        XCTAssertEqual(ledger.retained, 11)
        kept.removeAll()
        XCTAssertEqual(ledger.retained, 0)

        // A text that two chunks share is put together. While that goes on
        // its bytes are the framer's own and are not on the ledger.
        _ = feed(hex("03 00 00 00 00 00 00 05 61 62"))
        XCTAssertEqual(framer.assemblingBytes, 2)
        XCTAssertFalse(framer.isBetweenMessages)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertEqual(ledger.retained, 0)
        _ = feed(hex("63 64"))
        XCTAssertEqual(framer.assemblingBytes, 4)
        _ = feed(hex("65 02"))
        // Complete: a chunk of its own, of exactly the text's size, counted
        // from now on. The bell behind it was read.
        XCTAssertEqual(framer.assemblingBytes, 0)
        XCTAssertEqual(framer.bells, 1)
        withLastText { whole in
            XCTAssertEqual(whole.withBytes { Array($0) }, hex("61 62 63 64 65"))
            XCTAssertEqual(whole.chunk.count, 5)
        }
        XCTAssertEqual(ledger.retained, 5)
        kept.removeAll()
        XCTAssertEqual(ledger.retained, 0)
    }

    func testTheUnitBeingPutTogetherNeverPassesItsLimit() {
        // A megabyte and more of text in pieces of 64 KiB: the framer never
        // holds more than the megabyte it keeps, and the ledger never more
        // than one piece and that unit.
        let megabyte = 1 << 20
        let stream = hex("03 00 00 00") + u32(UInt32(megabyte + 70_000)) + [UInt8](repeating: 0x61, count: megabyte + 70_000)
        let run = FramerRun.play(stream, chunking: .pieces([Int](repeating: 65_536, count: 40)))
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.items.count, 1)
        XCTAssertLessThanOrEqual(run.mostAssembling, megabyte)
        XCTAssertGreaterThan(run.mostAssembling, megabyte - 65_536)
        XCTAssertLessThanOrEqual(run.ledgerPeak, megabyte + 65_536 + 3)
        XCTAssertTrue(run.isBetweenMessages)
    }

    // MARK: Row 23: SetColourMapEntries

    func testTheLargestColourMapIsReadAndDropped() {
        // 65,535 colours of 6 bytes: nothing is stored, no item is made,
        // and what follows is in step.
        let entries = [UInt8](repeating: 0xab, count: 65_535 * 6)
        let stream = hex("01 00 00 00 ff ff") + entries + hex("00 00 00 00")
        for chunking in [StreamChunking.whole, .seeded(3), .pieces([5, 1, 100_000])] {
            let run = FramerRun.play(stream, chunking: chunking)
            XCTAssertNil(run.failure, "\(chunking)")
            XCTAssertEqual(run.items, [.updateBegin, .updateEnd(byteCount: 4)], "\(chunking)")
            XCTAssertEqual(run.mostAssembling, 0, "\(chunking)")
            XCTAssertEqual(run.retainedAfterwards, 0, "\(chunking)")
        }
        // No colours at all.
        assertFrames(hex("01 00 00 00 00 00  02"), to: [])
        // Dropped bytes are not an update's: the count of the update that
        // follows starts at its own type byte.
        assertFrames(hex("01 00 00 00 00 01  00 00 00 00 00 00") + hex("00 00 00 00"),
                     to: [.updateBegin, .updateEnd(byteCount: 4)])
    }

    // MARK: Items, chunks and progress

    func testOnePayloadItemForEachRunOfARectanglesBytesInAChunk() {
        // 100 Hextile tiles in one chunk are one item, not one a tile.
        let tiles = (0..<100).flatMap { _ in hex("02 7f") }
        let stream = update([rectHeader(0, 0, 160, 160, hextile) + tiles])
        var run = FramerRun.play(stream, format: .bits8)
        XCTAssertEqual(run.payloadItems, 1)
        XCTAssertEqual(run.items, [.updateBegin, .rectBegin(header(0, 0, 160, 160, hextile), .hextile), .payload(tiles),
                                   .rectEnd, .updateEnd(byteCount: 216)])
        // Cut into two chunks inside the tiles: two items, the same bytes.
        run = FramerRun.play(stream, chunking: .pieces([100]), format: .bits8)
        XCTAssertEqual(run.payloadItems, 2)
        XCTAssertEqual(run.items[2], .payload(tiles))
        // Two rectangles in one chunk: one item each.
        let rows = [UInt8](repeating: 1, count: 40)
        run = FramerRun.play(update([rectHeader(0, 0, 10, 4, raw) + rows, rectHeader(0, 4, 10, 4, raw) + rows]),
                             format: .bits8)
        XCTAssertEqual(run.payloadItems, 2)
        // A megabyte of Raw in pieces of 64 KiB: one item a piece.
        let pixels = [UInt8](repeating: 9, count: 512 * 512 * 4)
        run = FramerRun.play(update([rectHeader(0, 0, 512, 512, raw) + pixels]),
                             chunking: .pieces([Int](repeating: 65_536, count: 17)))
        XCTAssertEqual(run.payloadItems, 17)
        XCTAssertNil(run.failure)
        XCTAssertTrue(run.isBetweenMessages)
    }

    func testTheDensestInputMakesTwoItemsForFourBytes() {
        // rfb.md 19, row 25: an update of no rectangles is 4 bytes and two
        // items, and no whole message makes more items a byte. A received
        // piece of 256 KiB that is nothing else adds 131,072.
        let chunk = RFBLimits.standard.receiveChunk
        let run = FramerRun.play([UInt8](repeating: 0, count: chunk))
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.mostItemsFromOneChunk, chunk / 2)
        XCTAssertEqual(run.mostItemsFromOneChunk, 131_072)
        XCTAssertEqual(run.mostItemsAheadOfBytes, 0)
        // Rectangles of no size are 12 bytes for two items: fewer a byte.
        let empties = updateHeader(rectangles: 1_000) + (0..<1_000).flatMap { _ in rectHeader(0, 0, 0, 0, raw) }
        XCTAssertEqual(FramerRun.play(empties).mostItemsFromOneChunk, 2 + 2 * 1_000)
    }

    func testTwoBytesOfAPieceCanMakeFourItems() {
        // Found by the fuzz tests; rfb.md 19, row 25 had said that twice the
        // items of a piece are at most its bytes and five. The last byte
        // before a rectangle's data gives its beginning. One more byte can be
        // all the data there is, and then it gives the bytes, the end of the
        // rectangle and the end of the update as well: 4 items, 2 bytes.
        for (name, rectangle) in [
            ("a Hextile tile that is only a mask", rectHeader(0, 0, 1, 1, hextile) + [0]),
            ("one pixel of 8 bits", rectHeader(0, 0, 1, 1, raw) + [0x2a]),
            ("one byte of ZRLE", rectHeader(0, 0, 1, 1, zrle) + u32(1) + [0x2a]),
        ] {
            let stream = update([rectangle])
            let run = FramerRun.play(stream, chunking: .pieces([stream.count - 2, 2]), format: .bits8)
            XCTAssertNil(run.failure, name)
            XCTAssertTrue(run.isBetweenMessages, name)
            XCTAssertEqual(run.mostItemsFromOneChunk, 4, name)
            XCTAssertEqual(run.mostItemsAheadOfBytes, 6, name)
        }
    }

    func testTheMostItemsOneReceivedPieceCanAdd() {
        // The same row: one piece can add two items more than half its
        // bytes. Its first two bytes can make four, as above. Then 65,535
        // updates of no rectangles are 131,070 items, and the 2 bytes left
        // over are a header that is not whole yet: no item.
        let chunk = RFBLimits.standard.receiveChunk
        let header = update([rectHeader(0, 0, 1, 1, hextile)])
        let piece = header.suffix(1) + [UInt8](repeating: 0, count: chunk - 1)
        let run = FramerRun.play(header.dropLast() + piece, chunking: .pieces([header.count - 1, chunk]))
        XCTAssertNil(run.failure)
        XCTAssertEqual(run.mostItemsFromOneChunk, 131_074)
        XCTAssertEqual(run.mostItemsFromOneChunk, 4 + 2 * ((chunk - 2) / 4))
        XCTAssertFalse(run.isBetweenMessages)
        // So what waits cannot pass 163,841: reading goes on only while
        // fewer than 32,768 items wait, which is 32,767 at most.
        XCTAssertEqual(RFBLimits.standard.inboxItemHighWater - 1 + run.mostItemsFromOneChunk, 163_841)
    }

    func testNoPieceMakesMoreItemsThanItsBytesAllow() {
        // And no cut does better. The smallest message of every kind, and the
        // smallest rectangles with and without data, one after another: for
        // a piece that begins and ends anywhere in it, twice its items are at
        // most its bytes and six. (A whole message makes at most half as many
        // items as it has bytes, so a longer piece gains nothing.)
        let rectangles = [
            rectHeader(0, 0, 0, 0, raw), rectHeader(0, 0, 1, 1, raw) + [1], rectHeader(0, 0, 1, 1, hextile) + [0],
            rectHeader(0, 0, 0, 0, hextile), rectHeader(0, 0, 0, 0, copyRect) + [0, 0, 0, 0],
            rectHeader(0, 0, 0, 0, zrle) + u32(0), rectHeader(0, 0, 1, 1, zrle) + u32(1) + [9],
            rectHeader(0, 0, 0, 0, cursor), rectHeader(0, 0, 1, 1, cursor) + [1, 0x80],
            rectHeader(0, 0, 801, 600, desktopSize), rectHeader(0, 0, 801, 600, desktopSize),
        ]
        var stream: [UInt8] = [2]
        for rectangle in rectangles { stream += update([rectangle]) + update([]) }
        stream += update(rectangles) + updateHeader(rectangles: 2) + rectangles[2] + rectHeader(0, 0, 0, 0, lastRect)
        stream += hex("03 00 00 00 00 00 00 00") + hex("03 00 00 00 00 00 00 01 61") + hex("01 00 00 00 00 00") + update([])
        var most = 0
        for start in 0..<stream.count {
            for length in 1...min(20, stream.count - start) {
                let run = FramerRun.play(Array(stream[..<(start + length)]),
                                         chunking: start == 0 ? .whole : .pieces([start, length]), format: .bits8)
                XCTAssertNil(run.failure)
                most = max(most, run.mostItemsAheadOfBytes)
            }
        }
        XCTAssertEqual(most, 6)
        XCTAssertTrue(FramerRun.play(stream, format: .bits8).isBetweenMessages)
    }

    func testAnItemIsSmall() {
        // Items wait in a queue by the tens of thousands (rfb.md 19, row
        // 25): each has to stay within 64 bytes. The number is pinned, so
        // that a case which makes every item larger is noticed when it is
        // added: 163,841 items of 40 bytes are 6.25 MiB.
        XCTAssertEqual(MemoryLayout<FramedItem>.stride, 40)
        XCTAssertLessThanOrEqual(MemoryLayout<FramedItem>.stride, 64)
        // The parts the cases are made of.
        XCTAssertEqual(MemoryLayout<RectHeader>.stride, 12)
        XCTAssertEqual(MemoryLayout<RectPlan>.stride, 24)
        XCTAssertEqual(MemoryLayout<ChunkSlice>.stride, 24)
    }

    func testAHeadersNumbersAreReadWide() {
        // 16 bits each on the wire and in memory, and `Int` to whoever adds
        // or multiplies them.
        let far = RectHeader(x: 65_535, y: 65_535, width: 65_535, height: 65_535, encoding: -239)
        XCTAssertEqual(far.x + far.width, 131_070)
        XCTAssertEqual(far.width * far.height * 4, 17_179_344_900)
        XCTAssertEqual(far.rect, PixelRect(x: 65_535, y: 65_535, width: 65_535, height: 65_535))
        XCTAssertEqual(far.encoding, -239)
        // A number no header can hold counts as the nearest it can.
        let odd = RectHeader(x: -1, y: 70_000, width: Int.max, height: Int.min, encoding: 0)
        XCTAssertEqual([odd.x, odd.y, odd.width, odd.height], [0, 65_535, 65_535, 0])
    }

    func testWhereTheStreamStandsBetweenTwoMessages() {
        let ledger = ChunkLedger()
        var framer = ServerMessageFramer(format: .bits32, size: RemotePixelSize(width: 800, height: 600),
                                         listed: ListedExtensions(encodings: [1]), ledger: ledger)
        XCTAssertTrue(framer.isBetweenMessages)
        // An update of one Raw pixel and a CopyRect, a byte at a time: the
        // stream is inside a message from its type byte to its last byte.
        let stream = update([rectHeader(0, 0, 1, 1, RFBNumbers.Encoding.raw) + [1, 2, 3, 4],
                             rectHeader(0, 0, 1, 1, RFBNumbers.Encoding.copyRect) + hex("00 00 00 00")])
        for (index, byte) in stream.enumerated() {
            let chunk = Chunk(Data([byte]), ledger: ledger)
            XCTAssertNil(thrownFailure { try framer.consume(chunk.whole) { _ in } })
            XCTAssertEqual(framer.isBetweenMessages, index == stream.count - 1, "after byte \(index)")
        }
        // The other messages likewise.
        for message in [hex("01 00 00 00 00 01 00 00 00 00 00 00"), hex("03 00 00 00 00 00 00 01 41"), [2]] {
            for (index, byte) in message.enumerated() {
                let chunk = Chunk(Data([byte]), ledger: ledger)
                XCTAssertNil(thrownFailure { try framer.consume(chunk.whole) { _ in } })
                XCTAssertEqual(framer.isBetweenMessages, index == message.count - 1, "\(message) after byte \(index)")
            }
        }
        // An empty slice changes nothing.
        let empty = Chunk(Data(), ledger: ledger)
        XCTAssertNil(thrownFailure { try framer.consume(empty.whole) { _ in } })
        XCTAssertTrue(framer.isBetweenMessages)
    }

    func testTheRestOfAChunkAfterServerInitIsFramed() {
        // The link hands the framer the part of a chunk that follows
        // ServerInit: a slice that does not begin where its chunk does.
        let ledger = ChunkLedger()
        var framer = ServerMessageFramer(format: .bits32, size: RemotePixelSize(width: 800, height: 600),
                                         listed: ListedExtensions(encodings: []), ledger: ledger)
        let handshake = [UInt8](repeating: 0xee, count: 40)
        let chunk = Chunk(Data(handshake + hex("02 00 00 00 00")), ledger: ledger)
        var seen: [Seen] = []
        XCTAssertNil(thrownFailure { try framer.consume(chunk.whole.sub(40..<45)) { seen.append(Seen($0)) } })
        XCTAssertEqual(seen, [.updateBegin, .updateEnd(byteCount: 4)])
        XCTAssertEqual(framer.bells, 1)
    }

    func testAFailureIsFinal() {
        let ledger = ChunkLedger()
        var framer = ServerMessageFramer(format: .bits32, size: RemotePixelSize(width: 800, height: 600),
                                         listed: ListedExtensions(encodings: []), ledger: ledger)
        let bad = Chunk(Data([252]), ledger: ledger)
        let expected = RFBFailure.protocolError("unknown message type 252")
        XCTAssertEqual(thrownFailure { try framer.consume(bad.whole) { _ in } }, expected)
        // Bytes that would be valid by themselves change nothing.
        let good = Chunk(Data(hex("00 00 00 00")), ledger: ledger)
        var items = 0
        XCTAssertEqual(thrownFailure { try framer.consume(good.whole) { _ in items += 1 } }, expected)
        XCTAssertEqual(items, 0)
    }

    func testAFailureOfWhoeverTakesTheItemsIsPassedOn() {
        let ledger = ChunkLedger()
        var framer = ServerMessageFramer(format: .bits32, size: RemotePixelSize(width: 800, height: 600),
                                         listed: ListedExtensions(encodings: []), ledger: ledger)
        let chunk = Chunk(Data(hex("00 00 00 00 00 00 00 00")), ledger: ledger)
        var taken = 0
        let failure = thrownFailure {
            try framer.consume(chunk.whole) { (_: FramedItem) throws(RFBFailure) in
                taken += 1
                if taken == 2 { throw RFBFailure.notReading }
            }
        }
        XCTAssertEqual(failure, .notReading)
        XCTAssertEqual(taken, 2)
        // And it is final as any other.
        XCTAssertEqual(thrownFailure { try framer.consume(chunk.whole) { _ in } }, .notReading)
    }

    func testAFormatWithoutAPixelSizeCannotBeFramed() {
        // The client never sets such a format. If it ever did, the framer
        // would say that two parts of the client disagree, and not divide
        // by a size of zero.
        var odd = RFBPixelFormat.bits32
        odd.bitsPerPixel = 24
        XCTAssertEqual(FramerRun.play([2], format: odd).failure, .internalError)
    }

    // MARK: Any bytes at all

    func testTheCutOfTheChunksNeverChangesWhatIsFramed() {
        // Streams put together at random from valid messages and from
        // bytes that are wrong: every chunking gives the same items and
        // the same failure.
        for seed in UInt64(1)...150 {
            var generator = SplitMix64(seed: seed)
            var stream: [UInt8] = []
            for _ in 0..<(1 + generator.below(6)) {
                stream += randomMessage(&generator)
            }
            // Now and then one byte is changed, which usually breaks it.
            if generator.below(3) == 0, !stream.isEmpty {
                stream[generator.below(stream.count)] = UInt8(truncatingIfNeeded: generator.next())
            }
            let whole = FramerRun.play(stream, format: .bits8, size: RemotePixelSize(width: 64, height: 48))
            for chunking in [StreamChunking.byteByByte, .seeded(seed), .seeded(seed &+ 1_000)] {
                let other = FramerRun.play(stream, chunking: chunking, format: .bits8,
                                           size: RemotePixelSize(width: 64, height: 48))
                XCTAssertEqual(other.failure, whole.failure, "seed \(seed), \(chunking)")
                XCTAssertEqual(other.items, whole.items, "seed \(seed), \(chunking)")
                XCTAssertEqual(other.isBetweenMessages, whole.isBetweenMessages, "seed \(seed), \(chunking)")
                XCTAssertEqual(other.size, whole.size, "seed \(seed), \(chunking)")
                XCTAssertEqual(other.bells, whole.bells, "seed \(seed), \(chunking)")
            }
        }
    }

    func testRandomBytesEndInAFailureOfTheStreamsAndNeverOfTheClients() {
        // Whatever arrives, the framer uses all of it or throws a failure
        // that blames the stream. It never says that the client disagreed
        // with itself, never holds more than its limits allow, and never
        // makes more items than half a piece's bytes and a few (twice the
        // items are at most the bytes and six).
        for seed in UInt64(1)...600 {
            var generator = SplitMix64(seed: seed &* 7_919)
            var stream: [UInt8]
            if seed.isMultiple(of: 3) {
                // Bytes with no shape at all. Half of them start as an
                // update, so that rectangle headers are met.
                let count = 1 + generator.below(600)
                stream = (0..<count).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
                if seed.isMultiple(of: 2) { stream.replaceSubrange(0..<min(4, count), with: [0, 0, 0, 3].prefix(count)) }
            } else {
                // Valid messages with several bytes overwritten, some of
                // them with the values lengths and counts break at, and
                // sometimes cut short.
                stream = []
                for _ in 0..<(1 + generator.below(8)) { stream += randomMessage(&generator) }
                let edges: [UInt8] = [0x00, 0x01, 0x7f, 0x80, 0xfe, 0xff]
                for _ in 0..<(1 + generator.below(8)) where !stream.isEmpty {
                    let value = generator.below(2) == 0 ? edges[generator.below(edges.count)]
                        : UInt8(truncatingIfNeeded: generator.next())
                    stream[generator.below(stream.count)] = value
                }
                if generator.below(4) == 0 { stream.removeLast(generator.below(stream.count)) }
            }
            let format: RFBPixelFormat = seed.isMultiple(of: 3) ? .bits32 : .bits8
            let run = FramerRun.play(stream, chunking: .seeded(seed), format: format,
                                     size: RemotePixelSize(width: 64, height: 48))
            XCTAssertNotEqual(run.failure, .internalError, "seed \(seed)")
            if let failure = run.failure {
                switch failure {
                case .protocolError, .framebufferSize: break
                default: XCTFail("seed \(seed): \(failure)")
                }
            } else {
                XCTAssertEqual(run.offered, stream.count, "seed \(seed)")
            }
            XCTAssertLessThanOrEqual(run.mostItemsAheadOfBytes, 6, "seed \(seed)")
            XCTAssertLessThanOrEqual(run.mostAssembling, RFBLimits.standard.cutTextKeptBytes, "seed \(seed)")
            XCTAssertEqual(run.retainedAfterwards, 0, "seed \(seed)")
        }
    }

    /// One valid message for a 64 by 48 framebuffer in the 8-bit format.
    private func randomMessage(_ generator: inout SplitMix64) -> [UInt8] {
        func bytes(_ count: Int) -> [UInt8] {
            (0..<count).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
        }
        switch generator.below(6) {
        case 0:
            return [2]
        case 1:
            let length = generator.below(40)
            return hex("03 00 00 00") + u32(UInt32(length)) + bytes(length)
        case 2:
            let colours = generator.below(5)
            return hex("01 00 00 00") + u16(colours) + bytes(colours * 6)
        default:
            var rectangles: [[UInt8]] = []
            for _ in 0..<generator.below(4) {
                let width = generator.below(20), height = generator.below(20)
                let x = generator.below(64 - width), y = generator.below(48 - height)
                switch generator.below(6) {
                case 0:
                    rectangles.append(rectHeader(x, y, width, height, raw) + bytes(width * height))
                case 1:
                    rectangles.append(rectHeader(x, y, width, height, copyRect) + u16(generator.below(40)) + u16(generator.below(28)))
                case 2:
                    // Hextile tiles of every kind the framer tells apart.
                    var tiles: [UInt8] = []
                    var walk = HextileTile.Walk(width: width, height: height)
                    while !walk.isDone {
                        switch generator.below(4) {
                        case 0: tiles += [1] + bytes(walk.tileWidth * walk.tileHeight)
                        case 1: tiles += [0]
                        case 2: tiles += [0x0e] + bytes(2) + [2] + bytes(4)
                        default: tiles += [0x1a] + bytes(1) + [3] + bytes(9)
                        }
                        walk.advance()
                    }
                    rectangles.append(rectHeader(x, y, width, height, hextile) + tiles)
                case 3:
                    let length = generator.below(60)
                    rectangles.append(rectHeader(x, y, width, height, zrle) + u32(UInt32(length)) + bytes(length))
                case 4:
                    rectangles.append(rectHeader(x, y, width, height, cursor)
                        + (width == 0 || height == 0 ? [] : bytes(width * height + (width + 7) / 8 * height)))
                default:
                    rectangles.append(rectHeader(0, 0, 64, 48, desktopSize))
                }
            }
            return update(rectangles)
        }
    }
}
