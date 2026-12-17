import CommonCrypto
import CryptoKit
import Foundation
import XCTest
@testable import PlusRFB

/// Security type 30, the account login (docs/protocol/rfb.md 15.2, 15.3):
/// the worked example of the notes byte for byte,
/// both ends of the exchange in the test, the checks made before anything
/// is sent, the redraw, stopping, and what is wiped.
///
/// The "host" of these tests is written here, with `BigUInt` for its key
/// pair and CommonCrypto to open the block. That proves that our two halves
/// agree with each other and with the notes; it proves nothing about a Mac.
/// Names and passwords are made up and short (the notes' `ann` and `xyz`).
final class AppleDHLoginTests: XCTestCase {
    // MARK: The worked example of rfb.md 15.3

    private let examplePrime = hex("e0 e5 f6 95 49 39 c2 d2 5a c3 ef e3 48 a2 be 19")
    private let exampleServerPublic = hex("9d a9 10 36 38 1e 5b 28 8a 70 eb ec e9 24 c5 2f")
    private let examplePrivate = hex("01 23 45 67 89 ab cd ef 0f ed cb a9 87 65 43 21")
    private let exampleClientPublic = hex("5d 5d 96 74 17 b9 60 db ba a1 0e 23 75 09 be 00")
    private let exampleEncrypted = hex("""
        cb aa 75 9c bf 68 21 27 00 08 19 31 c3 4c b1 06
        5f 71 9f 10 2e 00 36 a0 34 cf 9a 87 d9 df 98 df
        c3 27 fc 60 c1 4e d8 28 8f 31 41 8c d7 6c af bb
        53 50 1d 0f 30 19 2b d4 c0 53 f7 f8 2c 3d 49 96
        b5 5b 80 8c 68 72 b5 37 62 09 59 2f a2 b0 24 d7
        6e b7 79 b8 a1 03 9e c0 20 1a c7 df ca 0e 46 cd
        47 f9 23 aa ea c7 cb c7 e6 ff ff 51 15 99 eb 3f
        99 0d 99 d7 71 1f 93 8a 20 d2 9a 42 87 91 22 89
        """)
    /// The filler of the example: byte i of the block holds the value i.
    private let exampleFiller = (0..<128).map { UInt8($0) }

    private func exampleParameters() throws -> AppleDHLogin.Parameters {
        try AppleDHLogin.Parameters(generator: hex("00 05"), keySize: 16, body: examplePrime + exampleServerPublic)
    }

    private func job(_ parameters: AppleDHLogin.Parameters, name: String = "ann", password: String = "xyz")
        -> AppleDHLogin.Job {
        AppleDHLogin.Job(parameters: parameters, name: SecretBytes(utf8: name), password: SecretBytes(utf8: password))
    }

    private func reply(_ job: AppleDHLogin.Job, _ random: TestRandom,
                       file: StaticString = #filePath, line: UInt = #line) -> AppleDHLogin.Reply? {
        do {
            return try AppleDHLogin.reply(job, random: random.source, shouldStop: { false })
        } catch {
            XCTFail("threw \(error)", file: file, line: line)
            return nil
        }
    }

    func testTheWorkedExampleOfTheNotes() throws {
        let job = job(try exampleParameters())
        let random = TestRandom(script: [examplePrivate, exampleFiller])
        let answer = try XCTUnwrap(reply(job, random))
        XCTAssertEqual(hexString(answer.clientPublic), hexString(exampleClientPublic))
        XCTAssertEqual(hexString(answer.encrypted), hexString(exampleEncrypted))
        // One private value and one block of filler, in that order: no
        // redraw, because neither value begins with a zero byte.
        XCTAssertEqual(random.asked, [16, 128])
        // The name and the password are gone from the buffers it was given.
        XCTAssertTrue(job.name.withBytes { $0.allSatisfy { $0 == 0 } })
        XCTAssertTrue(job.password.withBytes { $0.allSatisfy { $0 == 0 } })
    }

    func testTheSecondCaseOfTheNotesIsNeverSent() throws {
        // rfb.md 15.3: with the private value 25 the shared secret begins
        // with a zero byte, and its digest depends on whether that byte is
        // hashed. The client draws again and never sends that case.
        let parameters = try exampleParameters()
        let prime = try XCTUnwrap(BigUInt(bigEndian: examplePrime))
        let secret = BigUInt.modPow(base: try XCTUnwrap(BigUInt(bigEndian: exampleServerPublic)),
                                    exponent: BigUInt(25), modulus: prime, shouldStop: { false })
        XCTAssertEqual(secret?.bigEndianBytes(count: 16), hex("00 2c 0c 9f 52 36 78 6b 53 62 21 79 2c 3e 95 ba"))
        let twentyFive = [UInt8](repeating: 0, count: 15) + [25]
        let random = TestRandom(script: [twentyFive, examplePrivate, exampleFiller])
        let answer = try XCTUnwrap(reply(job(parameters), random))
        XCTAssertEqual(random.asked, [16, 16, 128])
        // The second draw is the example's, and so is everything sent.
        XCTAssertEqual(answer.clientPublic, exampleClientPublic)
        XCTAssertEqual(answer.encrypted, exampleEncrypted)
    }

    // MARK: Both ends

    /// The host's side of the exchange, written apart from the client's:
    /// its own private value, the secret from the client's public value,
    /// MD5 and AES through the system, and the name and the password read
    /// back from the block.
    private struct TestHost {
        let keySize: Int
        let generator: [UInt8]
        let prime: [UInt8]
        let privateValue: BigUInt
        let publicValue: [UInt8]

        init(prime: [UInt8], generator: UInt16 = 2, using source: inout SplitMix64) throws {
            keySize = prime.count
            self.generator = [UInt8(generator >> 8), UInt8(generator & 0xff)]
            self.prime = prime
            let p = try XCTUnwrap(BigUInt(bigEndian: prime))
            // Any value above 1 and below the prime less 1 will do here: below
            // the prime by its first byte that is not zero.
            let first = try XCTUnwrap(prime.firstIndex { $0 != 0 })
            var value = BigUInt(0)
            repeat {
                var bytes = (0..<prime.count).map { _ in UInt8(truncatingIfNeeded: source.next()) }
                for index in 0..<first { bytes[index] = 0 }
                bytes[first] %= prime[first]
                value = try XCTUnwrap(BigUInt(bigEndian: bytes))
            } while !(BigUInt(1) < value && value < (p.subtracting(1) ?? p))
            privateValue = value
            let g = try XCTUnwrap(BigUInt(bigEndian: self.generator))
            let y = try XCTUnwrap(BigUInt.modPow(base: g, exponent: value, modulus: p, shouldStop: { false }))
            publicValue = try XCTUnwrap(y.bigEndianBytes(count: keySize))
        }

        var parameters: AppleDHLogin.Parameters {
            get throws { try AppleDHLogin.Parameters(generator: generator, keySize: keySize, body: prime + publicValue) }
        }

        /// The name and the password the client sent, read as the host
        /// reads them; nil when the block does not open.
        func open(_ reply: AppleDHLogin.Reply) throws -> (name: [UInt8], password: [UInt8])? {
            let p = try XCTUnwrap(BigUInt(bigEndian: prime))
            let theirs = try XCTUnwrap(BigUInt(bigEndian: reply.clientPublic))
            let secret = try XCTUnwrap(BigUInt.modPow(base: theirs, exponent: privateValue, modulus: p,
                                                      shouldStop: { false }))
            let key = Array(Insecure.MD5.hash(data: try XCTUnwrap(secret.bigEndianBytes(count: keySize))))
            var plain = [UInt8](repeating: 0, count: 128)
            var moved = 0
            let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                                 key, key.count, nil, reply.encrypted, reply.encrypted.count, &plain, plain.count, &moved)
            guard status == CCCryptorStatus(kCCSuccess), moved == 128 else { return nil }
            func field(_ at: Int) -> [UInt8]? {
                guard let end = plain[at..<(at + 64)].firstIndex(of: 0) else { return nil }
                return Array(plain[at..<end])
            }
            guard let name = field(0), let password = field(64) else { return nil }
            return (name, password)
        }
    }

    /// An odd number of `count` bytes whose first byte is `first`.
    private func oddNumber(bytes count: Int, first: UInt8, using source: inout SplitMix64) -> [UInt8] {
        var bytes = (0..<count).map { _ in UInt8(truncatingIfNeeded: source.next()) }
        bytes[0] = first
        bytes[count - 1] |= 1
        return bytes
    }

    func testTheHostReadsBackTheNameAndThePassword() throws {
        var source = SplitMix64(seed: 15)
        let cases: [(keySize: Int, first: UInt8, name: String, password: String)] = [
            (16, 0xe1, "ann", "xyz"),
            (64, 0xc7, String(repeating: "n", count: 63), String(repeating: "p", count: 63)),
            (128, 0x9b, "Zoë", "påss ✓"),
            (256, 0xff, "a", ""),
            // A prime whose first byte is zero: the values are sent in their
            // padded form, and nothing is drawn again for it.
            (32, 0x00, "ann", "xyz"),
        ]
        for entry in cases {
            var prime = oddNumber(bytes: entry.keySize, first: entry.first, using: &source)
            if entry.first == 0 { prime[1] |= 0x80 }
            let host = try TestHost(prime: prime, using: &source)
            // With a prime that begins with zero, a first private value that
            // is in range for certain, so that any other draw would be a
            // redraw for a zero byte.
            let inRange = [0, 1] + (2..<entry.keySize).map { UInt8(truncatingIfNeeded: $0 &* 37) }
            let random = TestRandom(script: entry.first == 0 ? [inRange] : [], seed: UInt64(entry.keySize))
            let answer = try XCTUnwrap(reply(job(try host.parameters, name: entry.name, password: entry.password), random))
            XCTAssertEqual(answer.encrypted.count, 128)
            XCTAssertEqual(answer.clientPublic.count, entry.keySize)
            let read = try XCTUnwrap(try host.open(answer), "key size \(entry.keySize)")
            XCTAssertEqual(read.name, Array(entry.name.utf8), "key size \(entry.keySize)")
            XCTAssertEqual(read.password, Array(entry.password.utf8), "key size \(entry.keySize)")
            if entry.first == 0 {
                XCTAssertEqual(answer.clientPublic.first, 0, "the padded form")
                XCTAssertEqual(random.asked, [entry.keySize, 128], "no redraw when the prime begins with zero")
            }
        }
    }

    func testAPrivateValueIsCutToThePrimesLengthAndDrawnInItsRange() throws {
        // A prime of 20 bits in 16 bytes. The private value is cut to 20
        // bits, and drawn again while it is 0, 1, or the prime less 1 or
        // more.
        var source = SplitMix64(seed: 20)
        var prime = [UInt8](repeating: 0, count: 16)
        prime[13] = 0x0f
        prime[14] = 0xff
        prime[15] = 0xfd
        let host = try TestHost(prime: prime, using: &source)
        let high = [UInt8](repeating: 0xff, count: 16)
        let one = [UInt8](repeating: 0, count: 15) + [1]
        let fine = [UInt8](repeating: 0xaa, count: 13) + [0xf0, 0x00, 0x07]
        let random = TestRandom(script: [high, one, fine])
        let answer = try XCTUnwrap(reply(job(try host.parameters), random))
        // All ones cut to 20 bits is 0x0fffff, above the prime: drawn again;
        // then 1: drawn again; then 0x000007 after the cut.
        XCTAssertEqual(random.asked, [16, 16, 16, 128])
        let p = try XCTUnwrap(BigUInt(bigEndian: prime))
        let expected = BigUInt.modPow(base: BigUInt(2), exponent: BigUInt(7), modulus: p, shouldStop: { false })
        XCTAssertEqual(answer.clientPublic, expected?.bigEndianBytes(count: 16))
        XCTAssertNotNil(try host.open(answer))
    }

    func testAValueThatBeginsWithAZeroByteIsDrawnAgain() throws {
        // A prime whose first byte is 1: a good share of the values below it
        // begin with a zero byte in 16 bytes.
        var source = SplitMix64(seed: 128)
        let prime = oddNumber(bytes: 16, first: 0x01, using: &source)
        let host = try TestHost(prime: prime, using: &source)
        let p = try XCTUnwrap(BigUInt(bigEndian: prime))
        let g = BigUInt(2)
        let y = try XCTUnwrap(BigUInt(bigEndian: host.publicValue))
        // Private values whose public value, or whose shared secret, begins
        // with a zero byte, and one where neither does.
        var publicLeads: [UInt8]?
        var secretLeads: [UInt8]?
        var neither: [UInt8]?
        var candidate: UInt64 = 2
        while publicLeads == nil || secretLeads == nil || neither == nil {
            let x = BigUInt(candidate)
            let ours = try XCTUnwrap(BigUInt.modPow(base: g, exponent: x, modulus: p, shouldStop: { false }))
            let shared = try XCTUnwrap(BigUInt.modPow(base: y, exponent: x, modulus: p, shouldStop: { false }))
            let bytes = try XCTUnwrap(x.bigEndianBytes(count: 16))
            let oursLeads = ours.bigEndianBytes(count: 16)?.first == 0
            let sharedLeads = shared.bigEndianBytes(count: 16)?.first == 0
            if oursLeads, !sharedLeads, publicLeads == nil { publicLeads = bytes }
            if sharedLeads, !oursLeads, secretLeads == nil { secretLeads = bytes }
            if !oursLeads, !sharedLeads, neither == nil { neither = bytes }
            candidate += 1
        }
        let last = try XCTUnwrap(neither)
        for first in [try XCTUnwrap(publicLeads), try XCTUnwrap(secretLeads)] {
            let random = TestRandom(script: [first, last])
            let answer = try XCTUnwrap(reply(job(try host.parameters), random))
            XCTAssertEqual(random.asked, [16, 16, 128], "drawn once more")
            let expected = BigUInt.modPow(base: g, exponent: try XCTUnwrap(BigUInt(bigEndian: last)), modulus: p,
                                          shouldStop: { false })
            XCTAssertEqual(answer.clientPublic, expected?.bigEndianBytes(count: 16))
            XCTAssertNotEqual(answer.clientPublic.first, 0)
            XCTAssertNotNil(try host.open(answer))
        }

        // Three more draws at most: the fourth value is sent, in its padded
        // form, when every one begins with a zero byte.
        let random = TestRandom(script: [[UInt8]](repeating: try XCTUnwrap(publicLeads), count: 4))
        let answer = try XCTUnwrap(reply(job(try host.parameters), random))
        XCTAssertEqual(random.asked, [16, 16, 16, 16, 128])
        XCTAssertEqual(answer.clientPublic.first, 0)
        XCTAssertNotNil(try host.open(answer))
    }

    func testAHostCannotMakeALoginCostMoreThanEightPowers() throws {
        // The host chooses the prime, the generator and its own value, and
        // can choose them so that nearly every value begins with a zero byte
        // (rfb.md 15.3, row 7). The powers are counted by the stop flag,
        // which each asks once for every 4 bits of a private value of 16
        // bytes: 32 times. An ordinary login does 2 powers; at most 4 draws
        // make 8.
        let two = [UInt8](repeating: 0, count: 15) + [2]

        // The prime 2^120 + 1: every value below it but one, the prime less
        // 1, begins with a zero byte in 16 bytes. A power of 2 is that one
        // only for a private value 120 more than a multiple of 240, which
        // this seed does not draw.
        var low = [UInt8](repeating: 0, count: 16)
        low[0] = 1
        low[15] = 1
        var asked = 0
        let first = try AppleDHLogin.reply(job(try AppleDHLogin.Parameters(generator: [0, 2], keySize: 16, body: low + two)),
                                           random: TestRandom(seed: 9).source,
                                           shouldStop: { asked += 1; return false })
        XCTAssertEqual(asked, 8 * 32)
        XCTAssertEqual(first?.clientPublic.first, 0, "the last draw is sent, padded")

        // The prime 2^127 - 1, whose first byte is 0x7f, with 2 as the
        // generator and as the host's value: every value is a power of two,
        // and most of them are small. The first byte alone does not show it.
        let high = [0x7f] + [UInt8](repeating: 0xff, count: 15)
        let small = (3...6).map { [UInt8](repeating: 0, count: 15) + [UInt8($0)] }
        let random = TestRandom(script: small)
        asked = 0
        let second = try AppleDHLogin.reply(job(try AppleDHLogin.Parameters(generator: [0, 2], keySize: 16, body: high + two)),
                                            random: random.source, shouldStop: { asked += 1; return false })
        XCTAssertEqual(asked, 8 * 32)
        XCTAssertEqual(random.asked, [16, 16, 16, 16, 128])
        XCTAssertEqual(second?.clientPublic, [UInt8](repeating: 0, count: 15) + [64], "2 to the sixth")
    }

    // MARK: What is checked before anything is sent

    func testTheKeySizeIsCheckedBeforeThePrimeIsRead() {
        func header(_ size: Int) -> [UInt8] { [0, 2, UInt8(size >> 8), UInt8(size & 0xff)] }
        for size in [0, 1, 15, 513, 65_535] {
            XCTAssertEqual(thrownFailure { _ = try AppleDHLogin.Parameters.header(header(size), limits: .standard) },
                           .loginParameters(keySize: size), "\(size)")
        }
        for size in [16, 17, 256, 512] {
            XCTAssertEqual(try? AppleDHLogin.Parameters.header(header(size), limits: .standard).keySize, size)
        }
        // A test's own limits are the ones held.
        var limits = RFBLimits.standard
        limits.loginKeyBytes = 16...48
        XCTAssertEqual(thrownFailure { _ = try AppleDHLogin.Parameters.header(header(49), limits: limits) },
                       .loginParameters(keySize: 49))
        XCTAssertEqual(RFBFailure.loginParameters(keySize: 513).message(host: "example.invalid", port: 5900),
                       "The host sent sign-in values this app refuses (key size 513 bytes).")
        XCTAssertEqual(RFBFailure.loginParameters(keySize: 513).category, .connection)
    }

    func testTheHostsValuesAreChecked() throws {
        // A prime of 16 bytes ending in ...61; its value less 1 and less 2.
        let prime = hex("c1 00 00 00 00 00 00 00 00 00 00 00 00 00 00 61")
        let lessOne = hex("c1 00 00 00 00 00 00 00 00 00 00 00 00 00 00 60")
        let lessTwo = hex("c1 00 00 00 00 00 00 00 00 00 00 00 00 00 00 5f")
        let two = [UInt8](repeating: 0, count: 15) + [2]
        func parameters(generator: [UInt8] = [0, 2], prime: [UInt8] = prime, server: [UInt8] = two) throws(RFBFailure)
            -> AppleDHLogin.Parameters {
            try AppleDHLogin.Parameters(generator: generator, keySize: 16, body: prime + server)
        }
        let refused = RFBFailure.loginParameters(keySize: 16)
        // The prime is odd.
        XCTAssertEqual(thrownFailure { _ = try parameters(prime: lessOne) }, refused)
        // The generator is above 1 and below the prime.
        for generator in [[UInt8(0), 0], [0, 1]] {
            XCTAssertEqual(thrownFailure { _ = try parameters(generator: generator) }, refused)
        }
        let small = hex("00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 05")
        XCTAssertEqual(thrownFailure { _ = try parameters(generator: [0, 5], prime: small) }, refused)
        XCTAssertEqual(thrownFailure { _ = try parameters(generator: [0, 7], prime: small) }, refused)
        XCTAssertNoThrow(try parameters(generator: [0, 4], prime: small, server: two))
        XCTAssertNoThrow(try parameters(generator: [0xff, 0xff]))
        // The host's value is above 1 and below the prime less 1.
        for server in [[UInt8](repeating: 0, count: 16), [UInt8](repeating: 0, count: 15) + [1], lessOne, prime,
                       [UInt8](repeating: 0xff, count: 16)] {
            XCTAssertEqual(thrownFailure { _ = try parameters(server: server) }, refused, hexString(server))
        }
        XCTAssertNoThrow(try parameters(server: lessTwo))
        // A prime whose first byte is zero is taken.
        let padded = hex("00 00 00 00 00 00 00 00 00 00 00 00 00 01 00 01")
        XCTAssertNoThrow(try parameters(prime: padded))
        // A prime of 3 leaves no value for the host: refused.
        let three = [UInt8](repeating: 0, count: 15) + [3]
        XCTAssertEqual(thrownFailure { _ = try parameters(prime: three, server: two) }, refused)
    }

    func testTheNameAndThePasswordAreCheckedAndNeverCut() {
        func check(_ name: [UInt8], _ password: [UInt8], limit: Int = 63) -> RFBFailure? {
            thrownFailure {
                try AppleDHLogin.checkCredential(name: SecretBytes(name), password: SecretBytes(password), limit: limit)
            }
        }
        let a: UInt8 = 0x61
        XCTAssertNil(check([UInt8](repeating: a, count: 63), [UInt8](repeating: a, count: 63)))
        XCTAssertNil(check([], []))
        XCTAssertEqual(check([UInt8](repeating: a, count: 64), [a]), .credentialUnusable)
        XCTAssertEqual(check([a], [UInt8](repeating: a, count: 64)), .credentialUnusable)
        // A zero byte would end the field early.
        XCTAssertEqual(check([a, 0, a], [a]), .credentialUnusable)
        XCTAssertEqual(check([a], [0]), .credentialUnusable)
        // Bytes, not characters: 21 letters of three bytes fit, 22 do not.
        XCTAssertNil(check(Array(String(repeating: "✓", count: 21).utf8), [a]))
        XCTAssertEqual(check(Array(String(repeating: "✓", count: 22).utf8), [a]), .credentialUnusable)
        // A lower limit is held; a higher one cannot widen the block.
        XCTAssertEqual(check([a, a, a], [a], limit: 2), .credentialUnusable)
        XCTAssertEqual(check([UInt8](repeating: a, count: 64), [a], limit: 200), .credentialUnusable)
        XCTAssertEqual(RFBFailure.credentialUnusable.category, .authentication)
    }

    // MARK: Stopping, failing, wiping

    func testAStopEndsItAndWipesWhatItWasGiven() throws {
        let job = job(try exampleParameters())
        var asked = 0
        let stopped = try AppleDHLogin.reply(job, random: TestRandom().source, shouldStop: { asked += 1; return asked > 3 })
        XCTAssertNil(stopped)
        XCTAssertEqual(asked, 4, "asked once for each 4 bits, and never after it said stop")
        XCTAssertTrue(job.name.withBytes { $0.allSatisfy { $0 == 0 } })
        XCTAssertTrue(job.password.withBytes { $0.allSatisfy { $0 == 0 } })

        // Both powers ask: 32 digits each for a private value of 16 bytes.
        asked = 0
        let whole = try AppleDHLogin.reply(self.job(try exampleParameters()),
                                           random: TestRandom(script: [examplePrivate]).source,
                                           shouldStop: { asked += 1; return false })
        XCTAssertNotNil(whole)
        XCTAssertEqual(asked, 64)
    }

    func testARandomSourceThatFailsEndsTheLogin() throws {
        for script: [[UInt8]] in [[[0]], [examplePrivate, [0]]] {
            let job = job(try exampleParameters())
            XCTAssertEqual(thrownFailure { _ = try AppleDHLogin.reply(job, random: TestRandom(script: script).source,
                                                                      shouldStop: { false }) }, .internalError)
            XCTAssertTrue(job.name.withBytes { $0.allSatisfy { $0 == 0 } })
            XCTAssertTrue(job.password.withBytes { $0.allSatisfy { $0 == 0 } })
        }
        // A source that never gives a value in range gives up.
        let job = job(try exampleParameters())
        let zeros = [[UInt8]](repeating: [UInt8](repeating: 0, count: 16), count: AppleDHLogin.drawsAtMost)
        XCTAssertEqual(thrownFailure { _ = try AppleDHLogin.reply(job, random: TestRandom(script: zeros).source,
                                                                  shouldStop: { false }) }, .internalError)
    }

    func testACredentialTheBlockCannotCarryIsRefusedAndWiped() throws {
        let long = job(try exampleParameters(), name: String(repeating: "n", count: 64))
        let random = TestRandom()
        XCTAssertEqual(thrownFailure { _ = try AppleDHLogin.reply(long, random: random.source, shouldStop: { false }) },
                       .credentialUnusable)
        XCTAssertEqual(random.asked, [], "nothing was drawn")
        XCTAssertTrue(long.name.withBytes { $0.allSatisfy { $0 == 0 } })
        XCTAssertTrue(long.password.withBytes { $0.allSatisfy { $0 == 0 } })
    }

    func testAJobNeverShowsItsCredential() throws {
        let marks = ("marked-name-51", "marked-pass-62")
        let job = job(try exampleParameters(), name: marks.0, password: marks.1)
        var said = String(describing: job) + String(reflecting: job)
        dump(job, to: &said)
        XCTAssertFalse(said.contains("marked"), said)
    }

    // MARK: Time

    /// One whole login, at a key size of 256 bytes and of 512, the largest
    /// the client takes: the draw, both powers, the digest and the cipher.
    /// Printed, so that a log carries the figure; held to no limit here,
    /// because the power's own timing test holds one.
    func testTheTimeOfOneLogin() throws {
        var source = SplitMix64(seed: 512)
        for keySize in [256, 512] {
            let host = try TestHost(prime: oddNumber(bytes: keySize, first: 0xd3, using: &source), using: &source)
            let parameters = try host.parameters
            var times: [Double] = []
            for round in 0..<3 {
                let job = job(parameters)
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                let answer = reply(job, TestRandom(seed: UInt64(round)))
                times.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9)
                XCTAssertNotNil(try answer.flatMap { try host.open($0) })
            }
            let median = times.sorted()[1]
            print("AppleDHLogin: one login at a key size of \(keySize) bytes took "
                + "\(String(format: "%.1f", median * 1_000)) ms (median of 3, \(Self.isOptimised ? "optimised" : "not optimised"))")
        }
    }

    private static var isOptimised: Bool {
        var checked = false
        assert({ checked = true; return true }())
        return !checked
    }
}
