import CommonCrypto
import CryptoKit
import Foundation

/// Security type 30, the login with an account's name and password that a
/// Mac offers (docs/protocol/rfb.md, sections 15.2 to 15.4).
///
/// The host sends a generator, a key size, a prime and its public value. The
/// client draws a private value, sends its own public value, and derives a
/// shared secret; the MD5 digest of the secret is an AES-128 key, under
/// which it sends 128 bytes that carry the name and the password. Nothing
/// in the exchange proves who the host is, and the session after it is not
/// encrypted: the login keeps the password from someone who only listens,
/// as strongly as the host's prime is large, and from nobody else (rfb.md
/// 15.4).
///
/// The arithmetic is `BigUInt`'s; MD5 is CryptoKit's, AES and the random
/// bytes are CommonCrypto's.
enum AppleDHLogin {
    /// Fills a buffer with random bytes, or says that it could not.
    typealias RandomSource = @Sendable (UnsafeMutableRawBufferPointer) -> Bool

    /// The system's generator.
    static let systemRandom: RandomSource = { buffer in
        guard let base = buffer.baseAddress, buffer.count > 0 else { return true }
        return CCRandomGenerateBytes(base, buffer.count) == CCRNGStatus(kCCSuccess)
    }

    /// How many times the private value is drawn again because a public
    /// value or the shared secret began with a zero byte (rfb.md 15.3, row
    /// 7). The host chooses the prime, the generator and its own value, and
    /// can choose them so that nearly every value begins with zero, whatever
    /// the prime's first byte is. This bounds what it can make a login
    /// cost: 4 draws and 8 powers, where an ordinary login does 2.
    static let redrawsAtMost = 3
    /// How many draws of a private value may fall outside its range before
    /// the login gives up. Each falls inside with a chance of at least a
    /// quarter for any prime that passes the checks.
    static let drawsAtMost = 64

    /// What the host sent. Nothing in it is secret.
    struct Parameters: Sendable, Equatable {
        /// Two bytes, most significant first.
        let generator: [UInt8]
        let keySize: Int
        /// Key-size bytes each.
        let prime: [UInt8]
        let serverPublic: [UInt8]

        /// The generator and the key size from the first four bytes. A key
        /// size outside the limits ends the login here, before the prime is
        /// read (rfb.md 15.3, row 2; 19, row 3).
        static func header(_ bytes: [UInt8], limits: RFBLimits) throws(RFBFailure) -> (generator: [UInt8], keySize: Int) {
            guard bytes.count == RFBNumbers.AppleLogin.headerLength else { throw .internalError }
            let high = Int(bytes[2])
            let keySize = high << 8 | Int(bytes[3])
            guard limits.loginKeyBytes.contains(keySize) else { throw .loginParameters(keySize: keySize) }
            return (Array(bytes[0..<2]), keySize)
        }

        /// The prime and the host's public value, key-size bytes each, and
        /// the checks of rfb.md 15.3, rows 3 to 5: the prime is odd; the
        /// generator is above 1 and below the prime; the host's value is
        /// above 1 and below the prime less 1. A prime whose first byte is
        /// zero is taken.
        init(generator: [UInt8], keySize: Int, body: [UInt8]) throws(RFBFailure) {
            guard generator.count == 2, keySize > 0, body.count == 2 * keySize,
                  keySize <= BigUInt.maximumByteCount else { throw .internalError }
            let prime = Array(body[0..<keySize])
            let serverPublic = Array(body[keySize...])
            guard let p = BigUInt(bigEndian: prime), let g = BigUInt(bigEndian: generator),
                  let y = BigUInt(bigEndian: serverPublic) else { throw .internalError }
            let one = BigUInt(1)
            guard p.isOdd, one < g, g < p, let pLessOne = p.subtracting(1), one < y, y < pLessOne else {
                throw .loginParameters(keySize: keySize)
            }
            self.generator = generator
            self.keySize = keySize
            self.prime = prime
            self.serverPublic = serverPublic
        }
    }

    /// The host's values with the owner's name and password: what the link
    /// computes the login from. Whoever is given one calls `reply`, which
    /// wipes both buffers, or `wipe`.
    struct Job: Sendable, Equatable {
        let parameters: Parameters
        let name: SecretBytes
        let password: SecretBytes

        func wipe() {
            name.wipe()
            password.wipe()
        }

        /// The same values and the very same buffers.
        static func == (a: Job, b: Job) -> Bool {
            a.parameters == b.parameters && a.name === b.name && a.password === b.password
        }
    }

    /// What the client sends: the encrypted block, then its public value.
    struct Reply: Sendable, Equatable {
        /// 128 bytes.
        let encrypted: [UInt8]
        /// Exactly key-size bytes.
        let clientPublic: [UInt8]
    }

    /// A name and a password this login can carry: at most `limit` UTF-8
    /// bytes each, and never more than its half of the block leaves room
    /// for, and no zero byte, which would end it early (rfb.md 15.3, row 8;
    /// 19, row 4). Never cut: a cut password is a wrong password.
    static func checkCredential(name: SecretBytes, password: SecretBytes, limit: Int) throws(RFBFailure) {
        let most = min(limit, RFBNumbers.AppleLogin.passwordOffset - 1)
        for secret in [name, password] {
            let usable = secret.withBytes { bytes in bytes.count <= most && !bytes.contains(0) }
            guard usable else { throw .credentialUnusable }
        }
    }

    /// The login (rfb.md 15.3), on the caller's thread. Nil when
    /// `shouldStop` said so, which it is asked once for every 4 bits of each
    /// power. Throws `.credentialUnusable` for a credential that
    /// `checkCredential` refuses, and `.internalError` when the system's
    /// random bytes or AES fail.
    ///
    /// Wiped before it returns, on every path: the job's two buffers, the
    /// random bytes, the private value, the shared secret in both its forms,
    /// our copy of the key and the plain block. Not wiped: the digest value
    /// CryptoKit returns, which is the key itself, because its type offers
    /// no way to overwrite it and keeps its layout to itself; and the copies
    /// CryptoKit's digest and CommonCrypto's cipher make inside themselves
    /// (rfb.md 15.3, row 10). No test sees these wipes, the job's two
    /// buffers apart: they are checked by reading.
    static func reply(_ job: Job, random: RandomSource, shouldStop: () -> Bool) throws(RFBFailure) -> Reply? {
        defer { job.wipe() }
        try checkCredential(name: job.name, password: job.password, limit: RFBNumbers.AppleLogin.passwordOffset - 1)
        let parameters = job.parameters
        let keySize = parameters.keySize
        guard let prime = BigUInt(bigEndian: parameters.prime), let generator = BigUInt(bigEndian: parameters.generator),
              let serverPublic = BigUInt(bigEndian: parameters.serverPublic),
              let primeLessOne = prime.subtracting(1) else { throw .internalError }
        let one = BigUInt(1)
        let bits = prime.bitWidth
        // The first byte of the prime decides whether the redraw can help
        // (rfb.md 15.3, row 7).
        let primeLeadsWithZero = parameters.prime.first == 0

        var drawn = [UInt8](repeating: 0, count: keySize)
        var privateValue = BigUInt(0)
        var secret = BigUInt(0)
        var secretBytes: [UInt8] = []
        defer {
            wipe(&drawn)
            privateValue.wipe()
            secret.wipe()
            wipe(&secretBytes)
        }
        var publicBytes: [UInt8] = []
        var redraws = 0
        while true {
            // A private value of the prime's bit length, above 1 and below
            // the prime less 1 (rfb.md 15.3, row 6).
            var draws = 0
            repeat {
                guard draws < drawsAtMost else { throw .internalError }
                draws += 1
                guard fill(&drawn, from: random) else { throw .internalError }
                keepLowBits(&drawn, bits: bits)
                privateValue.wipe()
                guard let value = BigUInt(bigEndian: drawn) else { throw .internalError }
                privateValue = value
            } while !(one < privateValue && privateValue < primeLessOne)

            guard let ours = BigUInt.modPow(base: generator, exponent: privateValue, modulus: prime,
                                            shouldStop: shouldStop) else { return nil }
            secret.wipe()
            guard let shared = BigUInt.modPow(base: serverPublic, exponent: privateValue, modulus: prime,
                                              shouldStop: shouldStop) else { return nil }
            secret = shared
            guard let ourBytes = ours.bigEndianBytes(count: keySize),
                  let sharedBytes = secret.bigEndianBytes(count: keySize) else { throw .internalError }
            wipe(&secretBytes)
            secretBytes = sharedBytes
            publicBytes = ourBytes
            // Neither begins with a zero byte, so the padded form and the
            // shortest form are the same bytes; or the prime begins with
            // one, and no draw can help; or the draws are used up, and the
            // padded forms go, as the fields' length implies.
            let leadsWithZero = ourBytes.first == 0 || sharedBytes.first == 0
            if !leadsWithZero || primeLeadsWithZero || redraws >= redrawsAtMost { break }
            redraws += 1
        }

        // The key: the MD5 digest of the secret in key-size bytes.
        var key = [UInt8](repeating: 0, count: RFBNumbers.AppleLogin.keyLength)
        var block = [UInt8](repeating: 0, count: RFBNumbers.AppleLogin.blockLength)
        defer {
            wipe(&key)
            wipe(&block)
        }
        let digest = Insecure.MD5.hash(data: secretBytes)
        digest.withUnsafeBytes { bytes in
            for index in 0..<min(bytes.count, key.count) { key[index] = bytes[index] }
        }
        wipe(&secretBytes)

        // The block: random filler, the name and a zero byte at offset 0,
        // the password and a zero byte at offset 64 (rfb.md 15.2, row 6;
        // 15.3, row 9).
        guard fill(&block, from: random) else { throw .internalError }
        place(job.name, in: &block, at: 0)
        place(job.password, in: &block, at: RFBNumbers.AppleLogin.passwordOffset)

        // AES-128, ECB, no padding: 128 bytes in, 128 out (rfb.md 15.3).
        var encrypted = [UInt8](repeating: 0, count: RFBNumbers.AppleLogin.blockLength)
        var moved = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                             key, key.count, nil, block, block.count, &encrypted, encrypted.count, &moved)
        guard status == CCCryptorStatus(kCCSuccess), moved == encrypted.count else { throw .internalError }
        return Reply(encrypted: encrypted, clientPublic: publicBytes)
    }

    // MARK: Pieces

    private static func fill(_ bytes: inout [UInt8], from random: RandomSource) -> Bool {
        bytes.withUnsafeMutableBytes { random($0) }
    }

    /// Clears every bit at or above `bits`, counted from the least
    /// significant bit of the last byte.
    private static func keepLowBits(_ bytes: inout [UInt8], bits: Int) {
        let excess = bytes.count * 8 - bits
        guard excess > 0 else { return }
        var index = 0
        while index < excess / 8 {
            bytes[index] = 0
            index += 1
        }
        let rest = excess % 8
        if rest > 0, index < bytes.count { bytes[index] &= 0xff >> UInt8(rest) }
    }

    /// Writes a credential's bytes and a zero byte after them into the block.
    private static func place(_ secret: SecretBytes, in block: inout [UInt8], at offset: Int) {
        secret.withBytes { bytes in
            for index in 0..<bytes.count { block[offset + index] = bytes[index] }
        }
        block[offset + secret.count] = 0
    }

    /// Overwrites the bytes where they lie.
    private static func wipe(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress, raw.count > 0 { _ = memset_s(base, raw.count, 0, raw.count) }
        }
    }
}
