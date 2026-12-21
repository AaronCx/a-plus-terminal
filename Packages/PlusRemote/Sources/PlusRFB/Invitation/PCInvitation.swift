import Foundation
import Synchronization

/// A short-lived destination and one claim. Nothing here is a saved
/// configuration, a user credential or a value for diagnostics (rfb.md 21.1).
final class PCInvitation: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    static let maximumLength = 124

    let address: [UInt8]
    let port: UInt16
    let pin: [UInt8]
    private let claim: Mutex<Data?>

    var description: String { "PCInvitation" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    /// The caller gives up the line even when it is malformed.
    init?(consuming line: inout [UInt8], allowLoopback: Bool) {
        defer { Self.clear(&line) }
        guard line.count <= Self.maximumLength else { return nil }
        let fields = line.split(separator: 32, omittingEmptySubsequences: false)
        guard fields.count == 5, fields[0].elementsEqual("APV1".utf8),
              let address = Self.address(fields[1], allowLoopback: allowLoopback),
              let port = Self.decimal(fields[2]), port >= 1024,
              fields[3].count == 64, fields[4].count == 32,
              fields[4].allSatisfy({ Self.nibble($0) != nil }) else { return nil }

        var digest: [UInt8] = []
        var hex = fields[3].makeIterator()
        while let first = hex.next() {
            guard let second = hex.next(), let high = Self.nibble(first),
                  let low = Self.nibble(second) else { return nil }
            digest.append(high << 4 | low)
        }
        self.address = address
        self.port = port
        pin = digest
        var message = Data("APV1 ".utf8)
        message.append(contentsOf: fields[4])
        message.append(10)
        claim = Mutex(message)
    }

    /// Called once, after TLS authentication. No copy is kept for retries.
    func takeClaim() -> Data? {
        claim.withLock { bytes in
            defer { bytes = nil }
            return bytes
        }
    }

    func discard() {
        claim.withLock { bytes in
            if let count = bytes?.count { bytes?.resetBytes(in: 0..<count) }
            bytes = nil
        }
    }

    deinit { discard() }

    private static func clear(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { buffer in
            if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
        }
        bytes.removeAll()
    }

    private static func address(_ text: ArraySlice<UInt8>, allowLoopback: Bool) -> [UInt8]? {
        let parts = text.split(separator: 46, omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { decimal($0).flatMap(UInt8.init(exactly:)) }
        guard octets.count == 4 else { return nil }
        switch (octets[0], octets[1]) {
        case (10, _), (172, 16...31), (192, 168), (100, 64...127):
            return octets
        case (127, 0) where allowLoopback && octets[2] == 0 && octets[3] == 1:
            return octets
        default:
            return nil
        }
    }

    private static func decimal(_ bytes: ArraySlice<UInt8>) -> UInt16? {
        guard !bytes.isEmpty, bytes.count <= 5,
              bytes.count == 1 || bytes.first != 48 else { return nil }
        var value = 0
        for byte in bytes {
            guard (48...57).contains(byte) else { return nil }
            value = value * 10 + Int(byte - 48)
        }
        return UInt16(exactly: value)
    }

    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 97...102: byte - 87
        default: nil
        }
    }
}
