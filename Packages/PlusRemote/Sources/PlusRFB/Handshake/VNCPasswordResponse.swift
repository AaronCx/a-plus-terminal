import CommonCrypto
import Foundation

/// The answer to the challenge of security type 2, VNC authentication
/// (docs/protocol/rfb.md, section 3.7).
///
/// The server sends 16 random bytes. The client sends them back encrypted
/// with DES, two blocks of 8 bytes each on its own, under a key made from
/// the password:
///
/// - the first 8 bytes of the password's UTF-8 form, with zero bytes added
///   to make 8; whatever follows the eighth byte plays no part;
/// - each of those bytes with its 8 bits in the opposite order, because VNC
///   numbers the bits of a key byte from the other end than DES routines do.
///
/// The check is weak and the session is not encrypted: with a challenge and
/// its response, 8 key bytes can be searched for offline. That is why this
/// answer is never given to a host that also offers a login by account
/// (rfb.md 15.3, row 1).
///
/// Not confirmed against a live server yet (rfb.md 3.7, "What we did not
/// check").
enum VNCPasswordResponse {
    /// The 16 bytes to send, or nil when the challenge is not 16 bytes or
    /// the system's DES did not give 16 back. The key bytes live in one
    /// buffer on the stack, which is wiped before this returns.
    static func make(password: SecretBytes, challenge: [UInt8]) -> [UInt8]? {
        let keyLength = RFBNumbers.VNCAuthentication.keyLength
        let length = RFBNumbers.VNCAuthentication.challengeLength
        guard challenge.count == length else { return nil }

        return withUnsafeTemporaryAllocation(byteCount: keyLength, alignment: 1) { key -> [UInt8]? in
            guard let keyBase = key.baseAddress else { return nil }
            // Wiped on every way out, with a call the compiler may not drop.
            defer { _ = memset_s(keyBase, keyLength, 0, keyLength) }

            key.initializeMemory(as: UInt8.self, repeating: 0)
            password.withBytes { bytes in
                for index in 0..<min(keyLength, bytes.count) {
                    key[index] = mirrored(bytes[index])
                }
            }

            var response = [UInt8](repeating: 0, count: length)
            var moved = 0
            let status = CCCrypt(
                CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
                keyBase, keyLength, nil,
                challenge, length,
                &response, length, &moved)
            guard status == CCCryptorStatus(kCCSuccess), moved == length else { return nil }
            return response
        }
    }

    /// The byte with bit 0 in the place of bit 7, bit 1 in the place of bit
    /// 6, and so on.
    static func mirrored(_ byte: UInt8) -> UInt8 {
        var result: UInt8 = 0
        for bit in 0..<8 where byte & (1 << UInt8(bit)) != 0 {
            result |= 0x80 >> UInt8(bit)
        }
        return result
    }
}
