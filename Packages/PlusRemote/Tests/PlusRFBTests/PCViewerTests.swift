import CoreGraphics
import CryptoKit
import Foundation
import Synchronization
import XCTest
@testable import PlusRFB

private typealias Viewer = PlusRFBBackend.InvitedViewer

/// A deterministic peer at the authenticated-stream boundary. It cannot
/// open a socket. Its "certificate" and all its pixels are arbitrary bytes.
private final class ScriptedPC: PCChannel {
    enum Stall { case opening, reading }
    private struct State {
        var input: Data
        var writes: [Data] = []
        var opens = 0
        var closed = false
    }

    private let state: Mutex<State>
    private let stall: Stall?
    private let chunk: Int
    private let correctPin: Bool
    private let stopped = AsyncStream<Void>.makeStream()
    private let blocked = AsyncStream<Void>.makeStream()
    var writes: [Data] { state.withLock { $0.writes } }
    var opens: Int { state.withLock { $0.opens } }
    var closed: Bool { state.withLock { $0.closed } }

    init(_ input: Data, chunk: Int = 256, stall: Stall? = nil, correctPin: Bool = true) {
        state = Mutex(State(input: input))
        self.chunk = chunk
        self.stall = stall
        self.correctPin = correctPin
    }

    func open() async throws {
        state.withLock { $0.opens += 1 }
        if stall == .opening { try await suspend() }
        guard correctPin else { throw Viewer.Failure.wrongCertificate }
    }

    func write(_ bytes: Data) async throws {
        try Task.checkCancellation()
        try state.withLock {
            guard !$0.closed else { throw Viewer.Failure.unavailable }
            $0.writes.append(bytes)
        }
    }

    func read(upTo maximum: Int) async throws -> Data {
        if stall == .reading { try await suspend() }
        return try state.withLock { peer in
            guard !peer.closed, !peer.input.isEmpty else { throw Viewer.Failure.unavailable }
            let data = peer.input.prefix(min(chunk, maximum))
            peer.input.removeFirst(data.count)
            return data
        }
    }

    private func suspend() async throws {
        blocked.continuation.yield()
        for await _ in stopped.stream {}
        throw Viewer.Failure.unavailable
    }

    func waitForStall() async {
        var events = blocked.stream.makeAsyncIterator()
        _ = await events.next()
    }

    func cancel() {
        state.withLock { $0.closed = true }
        blocked.continuation.finish()
        stopped.continuation.finish()
    }
}

@MainActor
private final class PCEvents {
    enum Kind: Equatable {
        case waiting, receiving, frame, ended(Viewer.Failure)
    }

    var kinds: [Kind] = []
    var frames: [CGImage] = []

    func receive(_ event: Viewer.Event) {
        switch event {
        case .waitingForApproval: kinds.append(.waiting)
        case .receiving: kinds.append(.receiving)
        case .frame(let image):
            kinds.append(.frame)
            frames.append(image)
        case .ended(let failure): kinds.append(.ended(failure))
        }
    }
}

final class PCViewerTests: XCTestCase {
    private var token: String { String(repeating: "17", count: 16) }
    private var claim: Data { Data("APV1 \(token)\n".utf8) }
    private var banner: Data { Data("RFB 003.008\n".utf8) }
    private var accepted: Data { banner + Data([1, 1, 0, 0, 0, 0]) }
    private var format32: Data { Data([32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]) }
    private var format16: Data { Data([16, 16, 0, 1, 0, 31, 0, 63, 0, 31, 11, 5, 0, 0, 0, 0]) }
    private var size: Data { Data([0, 2, 0, 1]) }
    private var initialized: Data { accepted + size + format32 + Data([0, 0, 0, 2, 255, 0]) }
    private var rectangle: Data { Data([0, 0, 0, 1, 0, 0, 0, 0, 0, 2, 0, 1, 0, 0, 0, 0]) }
    private var heartbeat: Data { Data([0, 0, 0, 0]) }

    private func invitation() throws -> PCInvitation {
        let pin = String(repeating: "a7", count: 32)
        var line = Array("APV1 127.0.0.1 1024 \(pin) \(token)".utf8)
        return try XCTUnwrap(PCInvitation(consuming: &line, allowLoopback: true))
    }

    @MainActor
    private func run(_ peer: ScriptedPC, reduced: Bool = false,
                     deadlines: PCSession.Deadlines = .init()) async throws -> PCEvents {
        let invite = try invitation()
        let events = PCEvents()
        let session = PCSession(invite: invite, channel: peer, reducedColour: reduced,
                                limits: deadlines, receive: events.receive)
        await session.run()
        XCTAssertTrue(peer.closed)
        XCTAssertEqual(peer.opens, 1)
        XCTAssertNil(invite.takeClaim())
        return events
    }

    func testPinRequiresSuccessfulCheckOfWholeLeafAndRefusalIsFinal() {
        let leaf = Data((0...255).map(UInt8.init))
        let digest = Array(SHA256.hash(data: leaf))
        let good = PCServerPin(digest)
        XCTAssertFalse(good.matched)
        XCTAssertTrue(good.verify(leafDER: leaf))
        XCTAssertTrue(good.matched)
        for altered in [nil, Data(), leaf.dropFirst(), leaf.dropLast(), leaf + Data([0])] {
            let check = PCServerPin(digest)
            XCTAssertFalse(check.verify(leafDER: altered))
            XCTAssertTrue(check.refused)
            XCTAssertFalse(check.verify(leafDER: leaf))
            XCTAssertFalse(check.matched)
        }
        XCTAssertFalse(good.verify(leafDER: nil))
        XCTAssertFalse(good.matched)
    }

    func testFinalDataIsNotAUsableResponse() throws {
        XCTAssertThrowsError(try PCTLSChannel.content(banner, final: true, error: nil))
        XCTAssertThrowsError(try PCTLSChannel.content(nil, final: false, error: nil))
        XCTAssertThrowsError(try PCTLSChannel.content(Data(), final: false, error: nil))
        XCTAssertEqual(try PCTLSChannel.content(banner, final: false, error: nil), banner)
    }

    @MainActor
    func testWrongPinSendsNothingAndRefusalHasNoFallback() async throws {
        let wrong = ScriptedPC(initialized, correctPin: false)
        let events = try await run(wrong)
        XCTAssertEqual(events.kinds, [.ended(.wrongCertificate)])
        XCTAssertTrue(wrong.writes.isEmpty)

        let closed = ScriptedPC(Data())
        let denied = try await run(closed)
        XCTAssertEqual(denied.kinds, [.waiting, .ended(.unavailable)])
        XCTAssertTrue(closed.writes == [claim])
    }

    @MainActor
    func testOnlyVersion38AndSingleInnerOfferCanProceed() async throws {
        for input in [Data("RFB 003.003\n".utf8), Data("RFB 003.007\n".utf8), Data(repeating: 0, count: 12)] {
            let peer = ScriptedPC(input)
            let events = try await run(peer)
            XCTAssertEqual(events.kinds, [.waiting, .ended(.incompatible)])
            XCTAssertTrue(peer.writes == [claim])
        }
        for offer: [UInt8] in [[0, 0], [1, 2], [1, 30], [2, 1, 2], [2, 2, 1], [2, 1, 1]] {
            let peer = ScriptedPC(banner + Data(offer))
            let events = try await run(peer)
            XCTAssertEqual(events.kinds, [.waiting, .receiving, .ended(.incompatible)])
            XCTAssertTrue(peer.writes == [claim, banner])
        }
        let refused = ScriptedPC(banner + Data([1, 1, 0, 0, 0, 1]))
        let events = try await run(refused)
        XCTAssertEqual(events.kinds.last, .ended(.incompatible))
        XCTAssertTrue(refused.writes == [claim, banner, Data([1])])
    }

    @MainActor
    func testInvalidSetupStopsBeforeFirstRequest() async throws {
        var unsupported = format32
        unsupported[3] = 0
        var headers = [Data([0, 0, 0, 1]), Data([16, 1, 0, 1]), Data([16, 0, 16, 0])]
            .map { $0 + format32 }
        headers.append(size + unsupported)
        headers.append(size + format16)
        headers.append(size + format32 + Data([0, 0, 16, 1]))
        for header in headers {
            let peer = ScriptedPC(accepted + header + Data(repeating: 0, count: 4))
            let events = try await run(peer)
            XCTAssertEqual(events.kinds.last, .ended(.incompatible))
            XCTAssertTrue(peer.writes == [claim, banner, Data([1]), Data([1])])
        }
    }

    @MainActor
    func testTwoFormatsHeartbeatAndPartialChangeUseOnlyDemandMessages() async throws {
        for reduced in [false, true] {
            let redGreen = reduced ? Data([0, 248, 224, 7]) : Data([0, 0, 255, 1, 0, 255, 0, 2])
            let blue = reduced ? Data([31, 0]) : Data([255, 0, 0, 0])
            let right = Data([0, 0, 0, 1, 0, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0])
            let peer = ScriptedPC(initialized + rectangle + redGreen + heartbeat + right + blue, chunk: 1)
            let events = try await run(peer, reduced: reduced)
            XCTAssertEqual(events.kinds, [.waiting, .receiving, .frame, .frame, .ended(.unavailable)])
            let pixels = try events.frames.map { image in
                XCTAssertEqual(image.width, 2)
                XCTAssertEqual(image.height, 1)
                return try XCTUnwrap(image.dataProvider?.data) as Data
            }
            // Reading both after the second frame also checks immutability.
            XCTAssertEqual(pixels, [Data([0, 0, 255, 255, 0, 255, 0, 255]),
                                    Data([0, 0, 255, 255, 255, 0, 0, 255])])

            let setup = Data([0, 0, 0, 0]) + (reduced ? format16 : format32) + Data([2, 0, 0, 1, 0, 0, 0, 0])
            let full = Data([3, 0, 0, 0, 0, 0]) + size
            let incremental = Data([3, 1, 0, 0, 0, 0]) + size
            XCTAssertTrue(peer.writes == [claim, banner, Data([1]), Data([1]), setup, full,
                                          incremental, incremental, incremental])
        }
    }

    @MainActor
    func testFourPixelFixtureAndRequestOrder() async throws {
        let bounds = Data([0, 2, 0, 2])
        let setup = accepted + bounds + format32 + Data(repeating: 0, count: 4)
        let fullHeader = Data([0, 0, 0, 1, 0, 0, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0])
        let changeHeader = Data([0, 0, 0, 1, 0, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0])
        let before = Data([0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 0, 0, 0, 255])
        let after = Data([0, 0, 255, 255, 255, 255, 255, 255, 255, 0, 0, 255, 0, 0, 0, 255])
        for reduced in [false, true] {
            let full = reduced ? Data([0, 248, 224, 7, 31, 0, 0, 0])
                               : Data([0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0])
            let white = reduced ? Data([255, 255]) : Data([255, 255, 255, 0])
            let peer = ScriptedPC(setup + fullHeader + full + heartbeat + changeHeader + white, chunk: 3)
            let events = try await run(peer, reduced: reduced)
            XCTAssertEqual(events.kinds, [.waiting, .receiving, .frame, .frame, .ended(.unavailable)])
            let images = try events.frames.map { image in
                XCTAssertEqual(image.width, 2)
                XCTAssertEqual(image.height, 2)
                XCTAssertEqual(image.bytesPerRow, 8)
                return try XCTUnwrap(image.dataProvider?.data) as Data
            }
            XCTAssertEqual(images, [before, after])
            let first = Data([3, 0, 0, 0, 0, 0]) + bounds
            let next = Data([3, 1, 0, 0, 0, 0]) + bounds
            XCTAssertEqual(Array(peer.writes.dropFirst(5)), [first, next, next, next])
        }
    }

    @MainActor
    func testIncompleteUnsupportedOrOutOfBoundsRepliesNeverPublish() async throws {
        for (offset, value) in [(0, 3), (3, 2), (5, 1), (7, 1), (9, 0), (9, 1), (11, 0), (15, 1), (12, 255)] {
            var bad = rectangle
            bad[offset] = UInt8(value)
            let peer = ScriptedPC(initialized + bad + Data(repeating: 0, count: 8))
            let events = try await run(peer)
            XCTAssertTrue(events.frames.isEmpty)
            XCTAssertEqual(events.kinds.last, .ended(.incompatible))
            XCTAssertEqual(peer.writes.count, 6)
        }
        for length in 0..<8 {
            let peer = ScriptedPC(initialized + rectangle + Data(repeating: 0, count: length))
            let events = try await run(peer)
            XCTAssertTrue(events.frames.isEmpty)
            XCTAssertEqual(events.kinds.last, .ended(.unavailable))
        }
    }

    @MainActor
    func testApprovalDeadlineAndExplicitCancellation() async throws {
        XCTAssertEqual(PCSession.Deadlines().approval, .seconds(120))
        let peer = ScriptedPC(Data(), stall: .reading)
        let events = try await run(peer, deadlines: .init(approval: .milliseconds(15)))
        XCTAssertEqual(events.kinds, [.waiting, .ended(.timedOut)])
        XCTAssertTrue(peer.writes == [claim])

        for stall in [ScriptedPC.Stall.opening, .reading] {
            let blocked = ScriptedPC(Data(), stall: stall)
            let seen = PCEvents()
            let invite = try invitation()
            let viewer = Viewer(invite: invite, channel: blocked,
                                limits: .init(connect: .seconds(2), approval: .seconds(2)), receive: seen.receive)
            await blocked.waitForStall()
            viewer.cancel()
            viewer.cancel()
            XCTAssertTrue(blocked.closed)
            XCTAssertEqual(blocked.writes.count, stall == .opening ? 0 : 1)
            XCTAssertEqual(seen.kinds, stall == .opening ? [] : [.waiting])
        }
    }
}
