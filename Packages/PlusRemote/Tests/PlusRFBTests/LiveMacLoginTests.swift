import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// The account login of a Mac against a real Mac, by hand, through a
/// forward to this machine's loopback address; and the same probe against a
/// Mac played by the test, in every run.
///
/// The live test is skipped, and reported as skipped, unless both of these
/// are set:
///
/// - `PLUSRFB_LIVE_MAC`: the loopback address and port of the forward, such
///   as `127.0.0.1:5999`. Any other host is refused before anything is
///   connected.
/// - `PLUSRFB_LIVE_MAC_LOGIN`: the path of a file that holds the account's
///   name on its first line and its password on its second, belongs to the
///   user who runs the test, and is readable by nobody else (`MacLoginFile`).
///   Neither the name nor the password is ever printed.
///
/// It connects with the balanced quality, waits for a whole picture, asks
/// once whether the host announces Fence, and closes. It sends no key, no
/// pointer event and no clipboard text. It prints, in lines that begin
/// `live-mac:`, the greeting, the security types offered, the generator and
/// key size of the account login, the security result, the size and pixel
/// format of ServerInit (the desktop's name is counted, not shown), the
/// sizes the owner heard, whether a whole picture came, the encodings of the
/// rectangles, and the answer about Fence.
final class LiveMacLoginTests: XCTestCase {
    /// Names the forward. Without it the live test is skipped.
    static let variable = "PLUSRFB_LIVE_MAC"

    @MainActor
    func testAMacThroughALoopbackForward() throws {
        guard let server = try LiveServer.named(Self.variable) else {
            throw XCTSkip("\(Self.variable) is not set: no forward to a Mac.")
        }
        guard let path = ProcessInfo.processInfo.environment[MacLoginFile.variable], !path.isEmpty else {
            throw XCTSkip("\(MacLoginFile.variable) is not set: no account to sign in with.")
        }
        let credential = try MacLoginFile.read(path: path)
        let report = MacLoginProbe.run(server, credential: credential)
        for line in report.lines { print("live-mac: \(line)") }
        XCTAssertTrue(report.connected, report.end ?? "not connected")
        XCTAssertTrue(report.wholePicture, "no whole picture came")
    }

    // MARK: The probe against a Mac played by the test

    /// Writes a login file in a folder of its own, with the given mode, and
    /// removes both afterwards.
    private func loginFile(_ text: String, mode: mode_t = 0o600) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plusrfb-login-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("login")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data(text.utf8)))
        XCTAssertEqual(chmod(file.path, mode), 0)
        return file
    }

    @MainActor
    func testTheProbeAgainstAFakeMacThatAnnouncesFence() throws {
        let fake = try XCTUnwrap(FakeMac(name: "ann", password: "xyz"))
        defer { fake.stop() }
        let file = try loginFile("ann\nxyz\n")
        let server = try XCTUnwrap(LiveServer.parse("127.0.0.1:\(fake.port)"))
        let report = MacLoginProbe.run(server, credential: try MacLoginFile.read(path: file.path))
        for line in report.lines { print("fake-mac: \(line)") }

        XCTAssertEqual(report.greeting, "RFB 003.889")
        XCTAssertEqual(report.securityTypes, [30, 33, 36, 2, 35])
        XCTAssertEqual(report.chosenType, 30)
        XCTAssertEqual(report.generator, 2)
        XCTAssertEqual(report.keySize, 128)
        XCTAssertEqual(report.primeBeginsWithZero, false)
        XCTAssertEqual(report.securityResult, 0)
        XCTAssertEqual(report.serverInitWidth, 64)
        XCTAssertEqual(report.serverInitHeight, 48)
        XCTAssertEqual(report.pixelFormat, FakeMac.format)
        XCTAssertEqual(report.nameLength, 8)
        XCTAssertEqual(report.sizes, ["64 by 48"])
        XCTAssertTrue(report.connected)
        XCTAssertNotNil(report.loginSeconds)
        XCTAssertTrue(report.wholePicture)
        XCTAssertEqual(report.encodings[RFBNumbers.Encoding.raw], 1)
        XCTAssertEqual(report.fence, .announced)
        XCTAssertEqual(report.end, "connection: The host sent data this app could not read (unknown message type 248).")
        XCTAssertFalse(report.lines.joined().contains("fake mac"), "the desktop's name is not shown")
        XCTAssertFalse(report.lines.joined().contains("xyz"), "the password is not shown")

        // The fake read the account from the block, and the client sent
        // nothing but its pixel format, two lists of encodings and update
        // requests: no key, no pointer event, no clipboard text.
        let seen = fake.seen
        XCTAssertEqual(seen.name, Array("ann".utf8))
        XCTAssertEqual(seen.password, Array("xyz".utf8))
        XCTAssertEqual(seen.connections, 1)
        XCTAssertTrue(seen.fenceSent)
        XCTAssertEqual(seen.messageTypes.first, 0)
        XCTAssertEqual(Set(seen.messageTypes), [0, 2, 3])
        XCTAssertEqual(seen.encodingLists.count, 2)
        XCTAssertEqual(seen.encodingLists.last?.suffix(2), [RFBNumbers.PseudoEncoding.fence,
                                                            RFBNumbers.PseudoEncoding.continuousUpdates])
    }

    @MainActor
    func testTheProbeAgainstAFakeMacThatAnnouncesNothing() throws {
        let fake = try XCTUnwrap(FakeMac(name: "ann", password: "xyz", keySize: 64, width: 33, height: 17,
                                         announcesFence: false))
        defer { fake.stop() }
        let file = try loginFile("ann\r\nxyz", mode: 0o400)
        let server = try XCTUnwrap(LiveServer.parse("127.0.0.1:\(fake.port)"))
        let report = MacLoginProbe.run(server, credential: try MacLoginFile.read(path: file.path), fenceSeconds: 0.5)
        XCTAssertEqual(report.keySize, 64)
        XCTAssertEqual(report.sizes, ["33 by 17"])
        XCTAssertTrue(report.wholePicture)
        guard case .notAnnounced = report.fence else { return XCTFail("\(report.fence)") }
        XCTAssertNil(report.end, "closed by the test")
        XCTAssertEqual(Set(fake.seen.messageTypes), [0, 2, 3])
    }

    @MainActor
    func testAWrongPasswordIsReportedAndNothingElseIsAsked() throws {
        let fake = try XCTUnwrap(FakeMac(name: "ann", password: "xyz", keySize: 32))
        defer { fake.stop() }
        let file = try loginFile("ann\nxyw\n")
        let server = try XCTUnwrap(LiveServer.parse("127.0.0.1:\(fake.port)"))
        let report = MacLoginProbe.run(server, credential: try MacLoginFile.read(path: file.path))
        XCTAssertFalse(report.connected)
        XCTAssertEqual(report.securityResult, 1)
        XCTAssertEqual(report.end, "authentication: denied.")
        XCTAssertEqual(report.fence, .notAsked("not connected"))
        XCTAssertEqual(fake.seen.password, Array("xyw".utf8))
        XCTAssertEqual(fake.seen.connections, 1, "never tried again")
    }

    // MARK: The login file

    func testTheLoginFileMustBeTheOwnersAlone() throws {
        // Readable by the group or by others: refused, and the refusal does
        // not show what is in the file.
        for mode: mode_t in [0o640, 0o604, 0o660, 0o644, 0o666] {
            let file = try loginFile("ann\nmarked-word-5e\n", mode: mode)
            XCTAssertThrowsError(try MacLoginFile.read(path: file.path)) { error in
                let text = String(describing: error)
                XCTAssertTrue(text.contains("make it 600"), text)
                XCTAssertFalse(text.contains("marked"), text)
                XCTAssertFalse(text.contains("ann"), text)
            }
        }
        // The owner's alone: taken, with a final line break or without.
        for (text, mode) in [("ann\nxyz\n", mode_t(0o600)), ("ann\nxyz", 0o400), ("ann\r\nxyz\r\n", 0o600)] {
            let file = try loginFile(text, mode: mode)
            XCTAssertEqual(try MacLoginFile.read(path: file.path), .usernamePassword(username: "ann", password: "xyz"))
        }
        // Not two lines, or no name: refused.
        for text in ["ann\n", "ann\nxyz\nmore\n", "\nxyz\n", ""] {
            let file = try loginFile(text)
            XCTAssertThrowsError(try MacLoginFile.read(path: file.path), text)
        }
        // A link to such a file, and a file that is not there: refused.
        let real = try loginFile("ann\nxyz\n")
        let link = real.deletingLastPathComponent().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertThrowsError(try MacLoginFile.read(path: link.path))
        XCTAssertThrowsError(try MacLoginFile.read(path: real.deletingLastPathComponent().appendingPathComponent("none").path))
    }

    func testTheReportReadsAHostsOpening() {
        // A Mac's opening as a host sends it, with a key of 16 bytes whose
        // prime begins with a zero byte, a result of 0 and ServerInit.
        let opening = ServerBytes.version889 + [5, 30, 33, 36, 2, 35] + [0, 5, 0, 16]
            + [0] + [UInt8](repeating: 0xab, count: 15) + [UInt8](repeating: 0x11, count: 16)
            + [0, 0, 0, 0] + ServerBytes.serverInit(width: 1_470, height: 956, name: "a-host-name")
        var report = MacLoginReport()
        report.read(opening: opening)
        XCTAssertEqual(report.greeting, "RFB 003.889")
        XCTAssertEqual(report.securityTypes, [30, 33, 36, 2, 35])
        XCTAssertEqual(report.chosenType, 30)
        XCTAssertEqual(report.generator, 5)
        XCTAssertEqual(report.keySize, 16)
        XCTAssertEqual(report.primeBeginsWithZero, true)
        XCTAssertEqual(report.securityResult, 0)
        XCTAssertEqual(report.serverInitWidth, 1_470)
        XCTAssertEqual(report.serverInitHeight, 956)
        XCTAssertEqual(report.pixelFormat, .bits32)
        XCTAssertEqual(report.nameLength, 11)
        XCTAssertFalse(report.lines.joined(separator: "\n").contains("a-host-name"))
        // Cut anywhere, it says what it could read and no more.
        for cut in 0..<opening.count {
            var partial = MacLoginReport()
            partial.read(opening: Array(opening.prefix(cut)))
            XCTAssertEqual(partial.serverInitWidth != nil, cut >= opening.count - 11, "\(cut)")
        }
    }
}
