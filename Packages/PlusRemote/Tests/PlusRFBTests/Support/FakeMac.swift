import CommonCrypto
import CryptoKit
import Foundation
import Network
import Synchronization
@testable import PlusRFB

/// A Mac played by the test, on this machine's loopback address, on a port
/// the system picks: what the live login of a Mac is tried against when no
/// Mac is there. It accepts one connection at a time and plays the host's
/// side as docs/protocol/rfb.md has it: a Mac's greeting and list, the four
/// fields of the account login with a key pair of its own, the result after
/// it has opened the block, ServerInit, a whole picture in Raw for the first
/// request, and a fence when a later SetEncodings lists Fence. It writes
/// down what the client sent: the name and the password it read from the
/// block, and the type of every message after ClientInit.
///
/// It is written apart from the client: its arithmetic is `BigUInt`'s, but
/// its reading of the exchange is its own.
///
/// `@unchecked Sendable`: everything it holds is touched on its own queue
/// only, or under its lock. A test double may.
final class FakeMac: @unchecked Sendable {
    struct Seen: Equatable {
        var name: [UInt8]?
        var password: [UInt8]?
        var messageTypes: [UInt8] = []
        var encodingLists: [[Int32]] = []
        var fenceSent = false
        var connections = 0
    }

    /// Where it listens, on 127.0.0.1.
    private(set) var port = 0
    let width: Int
    let height: Int
    let keySize: Int
    let announcesFence: Bool
    /// The account the fake takes; any other gets a refusal.
    let expected: (name: [UInt8], password: [UInt8])
    /// The pixel format it announces: 32 bits a pixel, little-endian.
    static let format = RFBPixelFormat.bits32

    private let listener: NWListener
    private let queue = DispatchQueue(label: "plusrfb.test.fake-mac")
    private let lock = NSLock()
    private var record = Seen()
    private var connections: [NWConnection] = []

    // The host's key pair.
    private let prime: [UInt8]
    private let privateValue: BigUInt
    private let publicValue: [UInt8]

    var seen: Seen {
        lock.lock()
        defer { lock.unlock() }
        return record
    }

    init?(name: String, password: String, keySize: Int = 128, width: Int = 64, height: Int = 48,
          announcesFence: Bool = true) {
        self.width = width
        self.height = height
        self.keySize = keySize
        self.announcesFence = announcesFence
        expected = (Array(name.utf8), Array(password.utf8))
        var source = SplitMix64(seed: 0x3ac)
        var prime = (0..<keySize).map { _ in UInt8(truncatingIfNeeded: source.next()) }
        prime[0] |= 0x80
        prime[keySize - 1] |= 1
        self.prime = prime
        var secret = (0..<keySize).map { _ in UInt8(truncatingIfNeeded: source.next()) }
        secret[0] &= 0x7f
        guard let p = BigUInt(bigEndian: prime), let y = BigUInt(bigEndian: secret),
              let ours = BigUInt.modPow(base: BigUInt(2), exponent: y, modulus: p, shouldStop: { false }),
              let bytes = ours.bigEndianBytes(count: keySize) else { return nil }
        privateValue = y
        publicValue = bytes

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.listener = listener
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let bound = listener.port?.rawValue else {
            listener.cancel()
            return nil
        }
        port = Int(bound)
    }

    func stop() {
        listener.cancel()
        queue.sync { for connection in connections { connection.cancel() } }
    }

    // MARK: One connection

    private enum Step {
        case version, securityType, login, clientInit, messages, done
    }

    /// One connection's state, touched on the fake's queue only.
    private final class Session: @unchecked Sendable {
        let connection: NWConnection
        var buffer: [UInt8] = []
        var step = Step.version
        var bitsPerPixel = 32
        var pictures = 0

        init(_ connection: NWConnection) {
            self.connection = connection
        }
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        locked { $0.connections += 1 }
        let session = Session(connection)
        connection.start(queue: queue)
        // A Mac's greeting (rfb.md 15.1).
        send(Array("RFB 003.889\n".utf8), on: session)
        read(session)
    }

    private func read(_ session: Session) {
        session.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { session.buffer += data }
            self.advance(session)
            if error == nil, !isComplete, session.step != .done { self.read(session) }
        }
    }

    private func send(_ bytes: [UInt8], on session: Session) {
        session.connection.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    private func locked(_ change: (inout Seen) -> Void) {
        lock.lock()
        change(&record)
        lock.unlock()
    }

    /// Takes `count` bytes off the front, or nil when fewer have arrived.
    private func take(_ count: Int, from session: Session) -> [UInt8]? {
        guard session.buffer.count >= count else { return nil }
        let taken = Array(session.buffer.prefix(count))
        session.buffer.removeFirst(count)
        return taken
    }

    private func advance(_ session: Session) {
        while true {
            switch session.step {
            case .version:
                guard let version = take(12, from: session) else { return }
                guard version == Array("RFB 003.008\n".utf8) else {
                    session.step = .done
                    return
                }
                // A Mac's list (rfb.md 15.1).
                send([5, 30, 33, 36, 2, 35], on: session)
                session.step = .securityType
            case .securityType:
                guard let type = take(1, from: session) else { return }
                guard type == [30] else {
                    session.step = .done
                    return
                }
                let header: [UInt8] = [0, 2, UInt8(keySize >> 8), UInt8(keySize & 0xff)]
                send(header + prime + publicValue, on: session)
                session.step = .login
            case .login:
                guard let block = take(128 + keySize, from: session) else { return }
                let opened = open(block)
                locked { seen in
                    seen.name = opened?.name
                    seen.password = opened?.password
                }
                if let opened, opened.name == expected.name, opened.password == expected.password {
                    send([0, 0, 0, 0], on: session)
                    session.step = .clientInit
                } else {
                    send([0, 0, 0, 1, 0, 0, 0, 6] + Array("denied".utf8), on: session)
                    session.step = .done
                }
            case .clientInit:
                guard take(1, from: session) != nil else { return }
                let name = Array("fake mac".utf8)
                send(u16(width) + u16(height) + Self.format.wireBytes + u32(UInt32(name.count)) + name, on: session)
                session.step = .messages
            case .messages:
                guard let type = session.buffer.first else { return }
                switch type {
                case 0:
                    guard let message = take(20, from: session) else { return }
                    session.bitsPerPixel = Int(message[4])
                case 2:
                    guard session.buffer.count >= 4 else { return }
                    let count = Int(session.buffer[2]) << 8 | Int(session.buffer[3])
                    guard let message = take(4 + 4 * count, from: session) else { return }
                    let list = (0..<count).map { index -> Int32 in
                        let at = 4 + 4 * index
                        let word = message[at..<(at + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                        return Int32(bitPattern: word)
                    }
                    let earlier = seen.encodingLists.count
                    locked { $0.encodingLists.append(list) }
                    if announcesFence, earlier > 0, list.contains(RFBNumbers.PseudoEncoding.fence) {
                        // A fence that asks for an answer, with one byte of
                        // payload (rfb.md 12.3).
                        send([248, 0, 0, 0, 0x80, 0, 0, 0, 1, 0], on: session)
                        locked { $0.fenceSent = true }
                    }
                case 3:
                    guard let message = take(10, from: session) else { return }
                    if message[1] == 0 || session.pictures == 0 {
                        session.pictures += 1
                        send(picture(bitsPerPixel: session.bitsPerPixel), on: session)
                    }
                case 4:
                    guard take(8, from: session) != nil else { return }
                case 5:
                    guard take(6, from: session) != nil else { return }
                case 6:
                    guard session.buffer.count >= 8 else { return }
                    let length = session.buffer[4..<8].reduce(0) { $0 << 8 | Int($1) }
                    guard take(8 + length, from: session) != nil else { return }
                default:
                    locked { $0.messageTypes.append(type) }
                    session.step = .done
                    return
                }
                locked { $0.messageTypes.append(type) }
            case .done:
                return
            }
        }
    }

    /// The name and the password in the client's block, as a Mac would read
    /// them; nil when it does not open.
    private func open(_ block: [UInt8]) -> (name: [UInt8], password: [UInt8])? {
        let theirs = Array(block[128...])
        guard let p = BigUInt(bigEndian: prime), let them = BigUInt(bigEndian: theirs),
              let secret = BigUInt.modPow(base: them, exponent: privateValue, modulus: p, shouldStop: { false }),
              let secretBytes = secret.bigEndianBytes(count: keySize) else { return nil }
        let key = Array(Insecure.MD5.hash(data: secretBytes))
        var plain = [UInt8](repeating: 0, count: 128)
        var moved = 0
        let encrypted = Array(block[0..<128])
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                             key, key.count, nil, encrypted, encrypted.count, &plain, plain.count, &moved)
        guard status == CCCryptorStatus(kCCSuccess), moved == 128,
              let nameEnd = plain[0..<64].firstIndex(of: 0), let passwordEnd = plain[64..<128].firstIndex(of: 0) else {
            return nil
        }
        return (Array(plain[0..<nameEnd]), Array(plain[64..<passwordEnd]))
    }

    /// One update: the whole screen as one Raw rectangle, in a pattern.
    private func picture(bitsPerPixel: Int) -> [UInt8] {
        let bytesPerPixel = max(1, bitsPerPixel / 8)
        var bytes: [UInt8] = [0, 0, 0, 1] + u16(0) + u16(0) + u16(width) + u16(height) + u32(0)
        bytes.reserveCapacity(bytes.count + width * height * bytesPerPixel)
        for index in 0..<(width * height * bytesPerPixel) { bytes.append(UInt8(truncatingIfNeeded: index &* 7)) }
        return bytes
    }
}
