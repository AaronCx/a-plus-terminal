import Foundation
import RemoteCore
import XCTest
@testable import PlusRFB

/// Every parser of the client, given inputs no host should send: valid
/// streams with a count, a length or a byte changed, cut short, repeated or
/// joined with another, streams whose every number is drawn from the values
/// it breaks at, and bytes with no shape at all. How the cases are numbered
/// and run again is `FuzzTestCase`'s.
///
/// What every case has to show:
///
/// 1. No crash. Pixels lie against pages that cannot be touched, so a store
///    outside them is a fault, and a file names the case.
/// 2. No hang. The work a call did is counted and held against the bytes it
///    was given, and a watchdog ends a case that does not end itself.
/// 3. No memory on a host's word. What the client asked for stays under
///    `RFBLimits.worstCase(for:)`, and what it holds of the received bytes
///    under its marks (docs/protocol/rfb.md, section 19, rows 24 and 27).
/// 4. A clean result: the input is taken, or refused with a failure that
///    blames the host. `.internalError` would mean that two parts of the
///    client disagreed.
/// 5. Containment: no pixel changed outside the rectangles the framer
///    accepted.
/// 6. The same bytes in other pieces give the same result: items, pixels,
///    and the failure, if it is one.
/// 7. Nothing partial is shown: as many updates end as the input has whole.
/// 8. Agreement: the client takes what the plain decoder of the tests takes
///    and refuses what that refuses, and where they take it the pixels are
///    the same.
final class FuzzTests: FuzzTestCase {
    private static let limits = FuzzSession.limits
    /// The three formats the client asks for, and any of those a test can
    /// set (docs/protocol/rfb.md, sections 4.4 and 4.5).
    private static let formats: [(name: String, all: [DecoderTestCase.NamedFormat])] = [
        ("32", [DecoderTestCase.clientFormats[0]]), ("16", [DecoderTestCase.clientFormats[1]]),
        ("8", [DecoderTestCase.clientFormats[2]]), ("other", DecoderTestCase.otherFormats),
    ]

    private static func targets(_ name: String) -> [String] { formats.map { "\(name)-\($0.name)" } }

    private static let all: [String] = ["handshake", "handshake-bytes", "login-values", "framer", "framer-edges",
                                        "framer-bytes", "framer-standard"]
        + targets("raw") + targets("copyrect") + targets("hextile") + targets("zrle") + targets("cursor") + targets("mixed")
        + ["recording", "zrle-tile", "hextile-length", "inflate", "cut-text", "client"]

    func testTheNamedTargetExists() {
        // A name with a slip in it would otherwise run nothing and pass.
        if let only = FuzzPlan.fromEnvironment.only {
            XCTAssertTrue(Self.all.contains(only.target), "no target \(only.target); there are \(Self.all.joined(separator: " "))")
        }
    }

    // MARK: The handshake

    private struct HandshakeBase {
        var stream = FuzzStream()
        var order: [UInt8] = [1, 2]
        var highest = 8
        var answer = ReferenceHandshake.Answer.password
    }

    /// The transcripts of docs/protocol/rfb.md 3.13, and the account login
    /// of 15.3, with the sizes, the names, the reasons and the login's
    /// values drawn anew.
    private static func handshake(using generator: inout SplitMix64) -> HandshakeBase {
        var base = HandshakeBase()
        base.order = [[1, 2], [2, 1], [2], [1], [1, 30, 2], [30, 2], [30], [2, 30]][generator.below(8)]
        base.highest = [8, 8, 7, 3][generator.below(4)]
        base.answer = [.none, .password, .account, .account, .account, .longAccount][generator.below(6)]
        func digit(_ value: Int) -> UInt8 { UInt8(48 + value) }
        // 3.3, 3.5, 3.7, 3.8, 3.889, 4.1.
        let minor = [[0, 0, 3], [0, 0, 5], [0, 0, 7], [0, 0, 8], [0, 0, 8], [8, 8, 9], [0, 0, 1]][generator.below(7)]
        let major = minor == [0, 0, 1] ? 4 : 3
        base.stream.append(Array("RFB 00".utf8))
        base.stream.control(digit(major))
        base.stream.append([0x2e])
        for value in minor { base.stream.control(digit(value)) }
        base.stream.append([0x0a])
        let number = minor[0] * 100 + minor[2]
        let agreed = min(major == 4 || number > 7 ? 8 : number == 7 ? 7 : 3, base.highest)
        func reason(_ stream: inout FuzzStream) {
            let length = generator.below(2 * limits.reasonKeptBytes)
            stream.number(length, size: 4, bound: limits.reasonLengthMaximum)
            stream.append(generator.below(3) == 0 ? FuzzStream.anyBytes(length, using: &generator)
                : [UInt8](repeating: 0x61, count: length))
        }
        let refusesAtOnce = generator.below(8) == 0
        // In 3.3 the host chooses, and only 1 or 2.
        let choices = agreed == 3 ? base.order.filter { $0 != 30 } : base.order
        let type = choices.isEmpty ? 1 : choices[generator.below(choices.count)]
        if refusesAtOnce {
            base.stream.number(0, size: agreed == 3 ? 4 : 1, bound: 2)
            reason(&base.stream)
            return base
        }
        if agreed == 3 {
            base.stream.number(Int(type), size: 4, bound: 2)
        } else {
            // With numbers the client does not know around it, and now and
            // then one that keeps it from answering at all.
            var list: [UInt8] = [type] + FuzzStream.anyBytes(generator.below(5), using: &generator)
            if type != 30, generator.below(8) > 0 { list.removeAll { $0 == 30 } }
            base.stream.number(list.count, size: 1, bound: list.count)
            for one in list.shuffled(using: &generator) { base.stream.control(one) }
        }
        if type == 2 { base.stream.append(FuzzStream.anyBytes(16, using: &generator)) }
        if type == 30 { login(&base.stream, using: &generator) }
        if type == 2 || type == 30 || agreed == 8 {
            let status = generator.below(6) == 0 ? 1 + generator.below(2) : 0
            base.stream.number(status, size: 4, bound: 2)
            if status > 0 {
                if agreed == 8 { reason(&base.stream) }
                return base
            }
        }
        base.stream.number(1 + generator.below(limits.framebufferSide), size: 2, bound: limits.framebufferSide)
        base.stream.number(1 + generator.below(200), size: 2, bound: limits.framebufferSide)
        for byte in RFBPixelFormat.bits32.wireBytes { base.stream.control(byte) }
        let length = generator.below(limits.nameLengthMaximum + 1)
        base.stream.number(length, size: 4, bound: limits.nameLengthMaximum)
        base.stream.append([UInt8](repeating: 0x6e, count: length))
        // What follows ServerInit in the same piece is nobody's here.
        base.stream.append(FuzzStream.anyBytes(generator.below(9), using: &generator))
        return base
    }

    /// The four fields of the account login (rfb.md 15.2), valid: a key
    /// size the fuzz limits take, an odd prime with its top bit set or, now
    /// and then, a zero byte in front, a generator and a host's value inside
    /// their ranges.
    private static func login(_ stream: inout FuzzStream, using generator: inout SplitMix64) {
        let sizes = limits.loginKeyBytes
        let keySize = sizes.lowerBound + generator.below(sizes.count)
        var prime = FuzzStream.anyBytes(keySize, using: &generator)
        prime[0] = generator.below(6) == 0 ? 0 : prime[0] | 0x80
        prime[1] |= 0x80
        prime[keySize - 1] |= 1
        var server = FuzzStream.anyBytes(keySize, using: &generator)
        server[0] = prime[0] == 0 ? 0 : server[0] & 0x7f
        server[keySize - 1] |= 2
        stream.number(2 + generator.below(250), size: 2, bound: 0xffff)
        stream.number(keySize, size: 2, bound: sizes.upperBound)
        stream.append(prime)
        stream.append(server)
    }

    func testTheHandshake() throws {
        try skipUnlessNamed(["handshake", "handshake-bytes"])
        let bases = FuzzBases<HandshakeBase>()
        fuzz("handshake", cases: 12_000) { one in
            var base = bases.base(for: one, Self.handshake)
            var other = one.baseGenerator()
            _ = other.next()
            one.about = base.stream.mutate(splicing: Self.handshake(using: &other).stream.bytes, using: &one.generator)
            checkHandshake(base, one)
        }
        fuzz("handshake-bytes", cases: 4_000, bothOutcomes: false) { one in
            // Half of them after a greeting, so that they get past it.
            var base = HandshakeBase()
            base.stream.append(one.generator.below(2) == 0 ? ServerBytes.version38 : [])
            base.stream.append(FuzzStream.anyBytes(one.generator.below(90), using: &one.generator))
            base.highest = [8, 7, 3][one.generator.below(3)]
            base.order = [[1, 2], [1, 30, 2], [30]][one.generator.below(3)]
            base.answer = [.none, .password, .account][one.generator.below(3)]
            one.about = "any bytes"
            checkHandshake(base, one)
        }
    }

    /// The account login's four fields and the numbers in them, read by
    /// `AppleDHLogin.Parameters` and `BigUInt`, against a reading of their
    /// own that compares the bytes and needs no arithmetic: each value at
    /// the edges of its range (0, 1, 2, the prime less 2, less 1, the prime,
    /// one more, all ones), primes odd and even, with zero bytes in front,
    /// and key sizes at and past the standard limits.
    func testTheLoginsValues() throws {
        try skipUnlessNamed(["login-values"])
        fuzz("login-values", cases: 6_000) { one in
            let sizes = RFBLimits.standard.loginKeyBytes
            let keySize = FuzzStream.edge(bound: sizes.upperBound, largest: 0xffff, using: &one.generator)
            let header = [UInt8(one.generator.below(256)), UInt8(one.generator.below(256))]
                + FuzzStream.bigEndian(keySize, size: 2)
            one.input = header
            let read = thrownFailure { _ = try AppleDHLogin.Parameters.header(header, limits: .standard) }
            guard sizes.contains(keySize) else {
                one.wasAccepted = false
                return one.check(read == .loginParameters(keySize: keySize), "key size \(keySize) taken")
            }
            one.check(read == nil, "key size \(keySize) refused")
            var prime = FuzzStream.anyBytes(keySize, using: &one.generator)
            let zeros = [0, 0, 1, keySize / 2, keySize - 1][one.generator.below(5)]
            for index in 0..<zeros { prime[index] = 0 }
            if one.generator.below(6) > 0 { prime[keySize - 1] |= 1 }
            func edge() -> [UInt8] {
                let last = keySize - 1
                var value = [UInt8](repeating: 0, count: keySize)
                switch one.generator.below(9) {
                case 0: break
                case 1: value[last] = 1
                case 2: value[last] = 2
                case 3: value = prime; value[last] &-= 2
                case 4: value = prime; value[last] &-= 1
                case 5: value = prime
                case 6: value = prime; value[last] &+= 1
                case 7: value = [UInt8](repeating: 0xff, count: keySize)
                default: value = FuzzStream.anyBytes(keySize, using: &one.generator)
                }
                return value
            }
            let generatorValue = one.generator.below(3) == 0 ? Array(edge().suffix(2)) : Array(header[0..<2])
            let server = edge()
            one.input = header + prime + server
            one.about = "key size \(keySize), \(zeros) zero bytes in front"
            // The reference: by the bytes alone. A value written with a
            // carry or a borrow that left its byte is not one of the edges
            // above, and the comparison still holds for what was written.
            func below(_ a: [UInt8], _ b: [UInt8]) -> Bool {
                let a = Array(a.drop { $0 == 0 })
                let b = Array(b.drop { $0 == 0 })
                if a.count != b.count { return a.count < b.count }
                return a.lexicographicallyPrecedes(b)
            }
            var lessOne = prime
            if let last = lessOne.lastIndex(where: { $0 != 0 }) {
                lessOne[last] -= 1
                for index in (last + 1)..<keySize { lessOne[index] = 0xff }
            }
            let odd = prime[keySize - 1] & 1 == 1
            let expected = odd && below([1], generatorValue) && below(generatorValue, prime)
                && below([1], server) && below(server, lessOne)
            let got = thrownFailure {
                _ = try AppleDHLogin.Parameters(generator: generatorValue, keySize: keySize, body: prime + server)
            }
            one.wasAccepted = got == nil
            one.check(expected ? got == nil : got == .loginParameters(keySize: keySize),
                      "expected \(expected ? "taken" : "refused"), got \(String(describing: got))")
            // BigUInt reads each number back to its bytes, and orders the
            // numbers as the bytes do.
            for value in [prime, server, generatorValue] {
                one.check(BigUInt(bigEndian: value)?.bigEndianBytes(count: value.count) == value, "a value read back")
            }
            if let p = BigUInt(bigEndian: prime), let y = BigUInt(bigEndian: server) {
                one.check((y < p) == below(server, prime) && (p < y) == below(prime, server), "the order of two values")
                one.check((p == y) == (!below(prime, server) && !below(server, prime)), "two equal values")
            }
        }
    }

    private func checkHandshake(_ base: HandshakeBase, _ one: FuzzCase) {
        let bytes = base.stream.bytes
        one.input = bytes
        let memory = ChunkLedger()
        var options = RFBOptions.standard
        options.limits = Self.limits
        options.limits.memory = memory
        options.securityOrder = base.order
        options.highestVersion = base.highest
        let credential: RemoteCredential?
        switch base.answer {
        case .none: credential = nil
        case .password: credential = .password("plusrfb")
        case .account: credential = .usernamePassword(username: "ann", password: "xyz")
        case .longAccount: credential = .usernamePassword(username: String(repeating: "n", count: 64), password: "xyz")
        }
        let ends = one.generator.below(2) == 0
        // The same random bytes for both runs, so that a login is the same
        // in both.
        let seed = one.generator.next()
        let whole = HandshakeRun.play(bytes, options: options, credential: credential, thenEnds: ends,
                                      random: TestRandom(seed: seed))
        let other = HandshakeRun.play(bytes, chunking: Self.chunking(for: bytes, one), options: options,
                                      credential: credential, thenEnds: ends, random: TestRandom(seed: seed))
        // 2: no more writes, requests or fields than a handshake has steps.
        one.check(whole.sends.count <= 4 && whole.asked.count <= 1, "\(whole.sends.count) writes, \(whole.asked.count) requests")
        // 3.
        let most = max(Self.limits.reasonKeptBytes, Self.limits.nameKeptBytes, 255, 2 * Self.limits.loginKeyBytes.upperBound)
        one.check(memory.peak <= most, "\(memory.peak) bytes were asked for, \(most) are the most")
        one.check(memory.retained == 0, "\(memory.retained) bytes are still held")
        // 4.
        one.check(whole.failure != .internalError, "an internal error")
        // 6. A call that fails drops the writes it had gathered, so a
        // refusal that came in one piece with what is before it can have
        // kept a write back: both have to be beginnings of what is expected.
        one.check(whole.failure != nil || other.sends == whole.sends, "another chunking, other writes")
        one.check(other.asked == whole.asked && other.serverInit == whole.serverInit && other.leftover == whole.leftover,
                  "another chunking, another end")
        one.check(other.failure == whole.failure, "another chunking, another failure: \(String(describing: other.failure)), "
            + "\(String(describing: whole.failure))")
        // 8: what the client wrote and how it ended.
        let expected = ReferenceHandshake(bytes, order: base.order, highest: base.highest, answer: base.answer,
                                          limits: Self.limits)
        one.check(whole.asked.count == expected.asked, "\(whole.asked.count) requests, expected \(expected.asked)")
        for run in [whole, other] {
            let written = run.failure == nil ? expected.sends : Array(expected.sends.prefix(run.sends.count))
            one.check(run.sends.count == written.count && zip(run.sends, written).allSatisfy { got, want in
                got == want || (ReferenceHandshake.isPlaceholder(want) && got.count == want.count)
            }, "wrote \(run.sends.map(hexString)), expected \(written.map(hexString))")
        }
        switch expected.end {
        case .finished(let width, let height, let name, let rest):
            one.wasAccepted = true
            one.check(whole.serverInit?.width == width && whole.serverInit?.height == height, "another size")
            one.check(whole.leftover.count == rest, "\(whole.leftover.count) bytes left, expected \(rest)")
            one.check((whole.serverInit?.name.count ?? 0) <= name.count + HostText.fallbackMark.count,
                      "a name longer than what is kept")
        case .waiting:
            one.check(whole.serverInit == nil, "finished where more is needed")
            one.check(ends ? whole.failure != nil : whole.failure == nil, "\(String(describing: whole.failure)) while waiting")
        case .refused:
            one.wasAccepted = false
            one.check(whole.serverInit == nil && whole.failure != nil, "taken, and must be refused")
        }
    }

    /// How the second run of a case is cut.
    private static func chunking(for bytes: [UInt8], _ one: FuzzCase) -> StreamChunking {
        switch one.generator.below(4) {
        case 0 where bytes.count <= 600: return .byteByByte
        case 1: return .pieces((0..<40).map { _ in 1 + one.generator.below(64) })
        default: return .seeded(one.generator.next())
        }
    }

    // MARK: The framer

    func testTheFramer() throws {
        try skipUnlessNamed(["framer", "framer-edges", "framer-bytes", "framer-standard"])
        let everything: [Int32] = [RFBNumbers.Encoding.raw, RFBNumbers.Encoding.copyRect, RFBNumbers.Encoding.hextile,
                                   RFBNumbers.Encoding.zrle, RFBNumbers.PseudoEncoding.cursor]
        let bases = FuzzBases<FuzzSession>()
        fuzz("framer", cases: 5_000) { one in
            let session = bases.base(for: one) { generator in
                let format = DecoderTestCase.clientFormats[generator.below(3)].reference
                return FuzzSession(format: format, encodings: everything, others: true, using: &generator)
            }
            var stream = session.stream
            one.about = stream.mutate(splicing: stream.bytes, using: &one.generator)
            checkFraming(stream.bytes, width: session.width, height: session.height, format: session.format, one)
        }
        fuzz("framer-edges", cases: 8_000) { one in
            let format = DecoderTestCase.clientFormats[one.generator.below(3)].reference
            let (width, height) = FuzzSession.size(using: &one.generator)
            one.about = "every number from its edges"
            checkFraming(Self.edges(width, height, format, using: &one.generator), width: width, height: height, format: format, one)
        }
        fuzz("framer-bytes", cases: 4_000, bothOutcomes: false) { one in
            var bytes = FuzzStream.anyBytes(1 + one.generator.below(200), using: &one.generator)
            // Two in three begin as an update, so that they get to a
            // rectangle.
            if one.generator.below(3) > 0 { bytes.replaceSubrange(0..<min(4, bytes.count), with: [0, 0, 0, 9].prefix(bytes.count)) }
            one.about = "any bytes"
            checkFraming(bytes, width: 300, height: 200, format: DecoderTestCase.clientFormats[one.generator.below(3)].reference, one)
        }
        // The other targets run under limits small enough for short inputs.
        // This one runs under the real ones, with sizes and places at their
        // edges, and messages that carry next to no data, so that it stays
        // as cheap.
        fuzz("framer-standard", cases: 3_000) { one in
            let format = DecoderTestCase.clientFormats[one.generator.below(3)].reference
            let sizes = [(16_384, 2_441), (2_441, 16_384), (16_384, 1), (1, 16_384), (6_325, 6_324), (1, 1)]
            let (width, height) = sizes[one.generator.below(sizes.count)]
            one.about = "headers at the real limits"
            checkFraming(Self.standardEdges(width, height, using: &one.generator), width: width, height: height,
                         format: format, one, limits: .standard)
        }
    }

    /// Updates whose rectangles have no area, and changes of size, with
    /// every size and place drawn from where the real limits break
    /// (rfb.md 19, rows 5, 7, 8, 11 and 19).
    private static func standardEdges(_ width: Int, _ height: Int, using generator: inout SplitMix64) -> [UInt8] {
        let limits = RFBLimits.standard
        var bytes: [UInt8] = []
        var screen = (width: width, height: height)
        func edge(_ bound: Int, _ largest: Int = 0xffff) -> Int {
            // Mostly a value that is accepted, at or next to the bound, so
            // that a stream gets to its later rectangles.
            guard generator.below(16) == 0 else {
                let accepted = [0, 1, bound - 1, bound, generator.below(max(0, bound) + 1)]
                return min(max(0, accepted[generator.below(accepted.count)]), max(0, bound), largest)
            }
            return FuzzStream.edge(bound: bound, largest: largest, using: &generator)
        }
        for _ in 0..<(1 + generator.below(3)) {
            let count = generator.below(6)
            bytes += [0, 0] + u16(generator.below(4) == 0 ? edge(count) : count)
            rectangles: for _ in 0..<count {
                let encodings: [Int32] = [0, 1, 5, 16, -239, -223, -223, -224]
                let encoding = encodings[generator.below(encodings.count)]
                switch encoding {
                case -223:
                    // A side at its bound, or the other side at the most
                    // pixels the first leaves room for.
                    let side = edge(limits.framebufferSide)
                    let room = side == 0 ? limits.framebufferSide : min(limits.framebufferSide, limits.framebufferPixels / side)
                    let other = generator.below(2) == 0 ? edge(room) : edge(limits.framebufferSide)
                    var new = generator.below(2) == 0 ? (side, other) : (other, side)
                    if generator.below(4) == 0 {
                        // Exactly the most pixels, or one row or column
                        // more.
                        let exact = [(5_000, 8_000), (8_000, 5_000), (2_500, 16_000), (16_000, 2_500), (6_400, 6_250)]
                        new = exact[generator.below(exact.count)]
                        if generator.below(3) == 0 { new.0 += 1 }
                    }
                    bytes += rectHeader(edge(9), edge(9), new.0, new.1, encoding)
                    if (1...limits.framebufferSide).contains(new.0), (1...limits.framebufferSide).contains(new.1),
                       new.0 * new.1 <= limits.framebufferPixels {
                        screen = new
                    }
                case -239:
                    // No area: no data, whatever the other side says.
                    let side = edge(limits.cursorSide)
                    let (w, h) = generator.below(2) == 0 ? (side, 0) : (0, side)
                    bytes += rectHeader(edge(9), edge(9), w, h, encoding)
                case -224:
                    // The update ends here (rfb.md 8.3).
                    bytes += rectHeader(0, 0, 0, 0, encoding)
                    break rectangles
                default:
                    let w = generator.below(2) == 0 ? 0 : edge(screen.width)
                    let h = w == 0 ? edge(screen.height) : 0
                    bytes += rectHeader(edge(max(0, screen.width - w)), edge(max(0, screen.height - h)), w, h, encoding)
                    switch encoding {
                    case 1: bytes += u16(edge(max(0, screen.width - w))) + u16(edge(max(0, screen.height - h)))
                    case 16:
                        // rfb.md 19, row 11, for a rectangle of no area.
                        let length = edge(1_024, 1_100)
                        bytes += u32(UInt32(length)) + FuzzStream.anyBytes(length, using: &generator)
                    default: break
                    }
                }
            }
        }
        return bytes
    }

    /// Messages in which every count, length, size and place is drawn from
    /// the values it breaks at, each followed by as much as it asks for, up
    /// to a few thousand bytes.
    private static func edges(_ width: Int, _ height: Int, _ format: ReferenceDecoder.Format,
                              using generator: inout SplitMix64) -> [UInt8] {
        var bytes: [UInt8] = []
        var screen = (width: width, height: height)
        func edge(_ bound: Int, _ largest: Int = 0xffff) -> Int {
            // Mostly what is accepted, so that a stream has a second
            // message.
            generator.below(3) > 0 ? generator.below(min(bound, largest) + 1)
                : FuzzStream.edge(bound: bound, largest: largest, using: &generator)
        }
        func some(_ count: Int) -> [UInt8] { FuzzStream.anyBytes(min(count, 3_000), using: &generator) }
        for _ in 0..<(1 + generator.below(4)) {
            switch generator.below(12) {
            case 0: bytes.append(2)
            case 1:
                let colours = edge(40)
                bytes += [1, 0, 0, 0] + u16(colours) + some(6 * colours)
            case 2:
                let length = edge(limits.cutTextKeptBytes, 0xffff_ffff)
                bytes += [3, 0, 0, 0] + u32(UInt32(length)) + (length > 0x7fff_ffff ? [] : some(length))
            case 3 where generator.below(4) == 0:
                bytes += some(1 + generator.below(5))
            default:
                let count = generator.below(5)
                bytes += [0, 0] + u16(generator.below(3) == 0 ? edge(count) : count)
                for _ in 0..<count {
                    let encodings: [Int32] = [0, 0, 1, 5, 5, 16, 16, -239, -223, -224, 7]
                    let encoding = encodings[generator.below(encodings.count)]
                    if encoding == -223 {
                        let new = (width: edge(limits.framebufferSide), height: edge(200))
                        bytes += rectHeader(edge(9), edge(9), new.width, new.height, encoding)
                        screen = new
                        continue
                    }
                    let bound = encoding == -239 ? (width: limits.cursorSide, height: limits.cursorSide) : screen
                    // Mostly small, so that their data is there whole; now
                    // and then up to the screen's own size.
                    let isLarge = generator.below(5) == 0
                    let w = edge(isLarge ? bound.width : min(bound.width, 40))
                    let h = edge(isLarge ? bound.height : min(bound.height, 40))
                    bytes += rectHeader(edge(max(0, bound.width - w)), edge(max(0, bound.height - h)), w, h, encoding)
                    switch encoding {
                    case 0: bytes += some(w * h * format.bytesPerPixel)
                    case 1: bytes += u16(edge(max(0, bound.width - w))) + u16(edge(max(0, bound.height - h)))
                    case 5:
                        // Tiles by the layout of docs/protocol/rfb.md 7.4.
                        var left = 60
                        for tileY in stride(from: 0, to: min(h, 200), by: 16) {
                            for tileX in stride(from: 0, to: min(w, 320), by: 16) where left > 0 {
                                left -= 1
                                let mask = UInt8(generator.below(generator.below(30) == 0 ? 256 : 32))
                                bytes.append(mask)
                                if mask & 1 != 0 {
                                    bytes += some(min(16, w - tileX) * min(16, h - tileY) * format.bytesPerPixel)
                                    continue
                                }
                                if mask & 2 != 0 { bytes += some(format.bytesPerPixel) }
                                if mask & 4 != 0 { bytes += some(format.bytesPerPixel) }
                                if mask & 8 != 0 {
                                    let subrects = edge(12, 255)
                                    bytes += [UInt8(subrects)] + some(subrects * (mask & 16 != 0 ? format.bytesPerPixel + 2 : 2))
                                }
                            }
                        }
                    case 16:
                        let tiles = ((w + 63) / 64) * ((h + 63) / 64)
                        let most = 2 * (tiles + w * h * (format.bytesPerCPixel + 1)) + 1_024
                        let length = generator.below(2) == 0 ? generator.below(200) : edge(most, 0xffff_ffff)
                        bytes += u32(UInt32(length)) + some(length)
                    case -239: bytes += w == 0 || h == 0 ? [] : some(w * h * format.bytesPerPixel + (w + 7) / 8 * h)
                    default: break
                    }
                }
            }
        }
        return bytes
    }

    private func checkFraming(_ bytes: [UInt8], width: Int, height: Int, format: ReferenceDecoder.Format, _ one: FuzzCase,
                              limits: RFBLimits = FuzzTests.limits) {
        one.input = bytes
        let client = RFBPixelFormat(Self.choice(format))
        let size = RemotePixelSize(width: width, height: height)
        let chunking = Self.chunking(for: bytes, one)
        let whole = FramerRun.play(bytes, format: client, size: size, limits: limits)
        let other = FramerRun.play(bytes, chunking: chunking, format: client, size: size, limits: limits)
        for run in [whole, other] {
            // 2: the whole piece was used, or the stream was refused, and no
            // piece made more items than its bytes allow (rfb.md 19, row
            // 25).
            one.check(run.failure != nil || run.offered == bytes.count, "\(run.offered) of \(bytes.count) bytes were taken")
            one.check(run.mostItemsAheadOfBytes <= 6, "\(run.mostItemsAheadOfBytes) items too many for their bytes")
            // 3.
            one.check(run.mostAssembling <= limits.cutTextKeptBytes, "\(run.mostAssembling) bytes put together")
            one.check(run.ledgerPeak <= run.largestPiece + limits.cutTextKeptBytes, "\(run.ledgerPeak) received bytes held")
            one.check(run.retainedAfterwards == 0, "\(run.retainedAfterwards) received bytes still held")
        }
        // 4.
        switch whole.failure {
        case nil, .protocolError, .framebufferSize: break
        case let failure?: one.check(false, "ended in \(failure)")
        }
        // 6.
        one.check(other.failure == whole.failure, "\(chunking): another failure, \(String(describing: other.failure)) and not "
            + "\(String(describing: whole.failure))")
        one.check(other.items == whole.items, "\(chunking): other items")
        one.check(other.isBetweenMessages == whole.isBetweenMessages && other.size == whole.size && other.bells == whole.bells,
                  "\(chunking): another state")
        // 7 and 8: the items are those of the plain reading, the ends of
        // updates among them.
        let expected = ReferenceFramer(bytes, width: width, height: height, format: format, listed: DecodeHarness.listed,
                                       limits: limits)
        one.wasAccepted = expected.end != .refused
        one.check((whole.failure != nil) == (expected.end == .refused), "\(String(describing: whole.failure)), expected \(expected.end)")
        if whole.failure == nil { one.check(whole.isBetweenMessages == (expected.end == .between), "ends elsewhere") }
        if whole.items != expected.items {
            let same = zip(whole.items, expected.items).prefix { $0 == $1 }.count
            one.check(false, "item \(same) is \(whole.items.dropFirst(same).first.map { "\($0)".prefix(200) } ?? "missing"), expected "
                + "\(expected.items.dropFirst(same).first.map { "\($0)".prefix(200) } ?? "none")")
        }
        one.check(whole.bells == expected.bells, "\(whole.bells) bells, expected \(expected.bells)")
        one.check(whole.size == RemotePixelSize(width: expected.width, height: expected.height), "another size")
    }

    private static func choice(_ format: ReferenceDecoder.Format) -> RFBPixelFormatChoice {
        format.bitsPerPixel == 8 ? .bits8 : format.bitsPerPixel == 16 ? .bits16 : .bits32
    }

    // MARK: The decoders

    func testRaw() throws { try decoder("raw", cases: 2_200, [RFBNumbers.Encoding.raw]) }

    func testCopyRect() throws { try decoder("copyrect", cases: 2_200, [RFBNumbers.Encoding.copyRect]) }

    func testHextile() throws { try decoder("hextile", cases: 2_800, [RFBNumbers.Encoding.hextile]) }

    func testZRLE() throws { try decoder("zrle", cases: 2_800, [RFBNumbers.Encoding.zrle]) }

    func testTheCursor() throws { try decoder("cursor", cases: 1_600, [RFBNumbers.PseudoEncoding.cursor]) }

    func testEverythingTogether() throws {
        try decoder("mixed", cases: 2_800, [
            RFBNumbers.Encoding.raw, RFBNumbers.Encoding.copyRect, RFBNumbers.Encoding.hextile, RFBNumbers.Encoding.zrle,
            RFBNumbers.PseudoEncoding.cursor,
        ], others: true)
    }

    /// One target for each pixel format: streams of these encodings, changed
    /// and put through the framer and the decoders.
    private func decoder(_ name: String, cases: Int, _ encodings: [Int32], others: Bool = false,
                         file: StaticString = #filePath, line: UInt = #line) throws {
        try skipUnlessNamed(Self.targets(name))
        for format in Self.formats {
            let bases = FuzzBases<(format: DecoderTestCase.NamedFormat, session: FuzzSession, other: [UInt8])>()
            // The decoders' memory, made once for each format: the 16-bit
            // table alone is 65,536 words.
            var scratches: [String: DecodeScratch] = [:]
            try fuzz("\(name)-\(format.name)", cases: cases, file: file, line: line) { one in
                let (named, session, other) = bases.base(for: one) { generator in
                    let named = format.all[generator.below(format.all.count)]
                    let session = FuzzSession(format: named.reference, encodings: encodings, others: others, using: &generator)
                    let second = FuzzSession(format: named.reference, encodings: encodings, others: others, using: &generator)
                    return (named, session, second.stream.bytes)
                }
                var stream = session.stream
                if one.generator.below(3) == 0, let changed = session.withChangedTiles(using: &one.generator) {
                    (stream, one.about) = changed
                } else {
                    one.about = stream.mutate(splicing: other, using: &one.generator)
                }
                if scratches[named.name] == nil { scratches[named.name] = DecodeScratch(format: named.format) }
                let scratch = try XCTUnwrap(scratches[named.name])
                checkDecoding(stream.bytes, width: session.width, height: session.height, format: named, scratch, one)
                if one.about == "unchanged" { one.check(one.wasAccepted == true, "a valid stream was refused") }
            }
        }
    }

    private func checkDecoding(_ bytes: [UInt8], width: Int, height: Int, format: DecoderTestCase.NamedFormat,
                               _ scratch: DecodeScratch, _ one: FuzzCase) {
        one.input = bytes
        var runs: [DecodeHarness] = []
        let chunkings = [StreamChunking.whole, Self.chunking(for: bytes, one)]
        for (index, chunking) in chunkings.enumerated() {
            let memory = ChunkLedger()
            var limits = Self.limits
            limits.memory = memory
            // Whatever an earlier case left in the decoders' memory must
            // not matter, so each run finds something else there.
            for buffer in [scratch.unit, scratch.inflated, UnsafeMutableRawBufferPointer(start: scratch.palette, count: 512)] {
                buffer.initializeMemory(as: UInt8.self, repeating: index == 0 ? 0 : 0xa5)
            }
            let asked = scratch.allocations
            guard let harness = DecodeHarness(width: width, height: height, format: format.format, limits: limits,
                                              atStart: (one.number + index) % 2 == 1, scratch: scratch) else {
                return one.check(false, "no harness")
            }
            harness.play(bytes, chunking: chunking)
            // 2.
            one.check(harness.mostItemsAheadOfBytes <= 6, "\(harness.mostItemsAheadOfBytes) items too many for their bytes")
            one.check(harness.failure != nil || harness.pieces == chunking.sizes(for: bytes.count).count, "not every piece was taken")
            // 3.
            let most = limits.worstCase(for: harness.largestSize) - DecodeScratch.largestByteCount
            one.check(memory.peak <= most, "\(memory.peak) bytes were asked for, \(most) are the most")
            one.check(scratch.allocations == asked, "the decoders asked for memory")
            one.check(harness.mostRetainedBytes <= harness.largestPiece + limits.cutTextKeptBytes,
                      "\(harness.mostRetainedBytes) received bytes held")
            one.check(harness.mostAssembling <= limits.cutTextKeptBytes, "\(harness.mostAssembling) bytes put together")
            one.check(harness.retainedBytes == 0, "\(harness.retainedBytes) received bytes still held")
            // 4.
            switch harness.failure {
            case nil, .protocolError, .framebufferSize: break
            case let failure?: one.check(false, "ended in \(failure)")
            }
            // 5.
            one.check(harness.isContained, "pixels changed outside every rectangle")
            runs.append(harness)
        }
        // 6. The two canvases began with the same picture.
        let whole = runs[0], other = runs[1]
        let note = "\(chunkings[1])"
        one.check(other.failure == whole.failure, "\(note): another failure, \(String(describing: other.failure)) and not "
            + "\(String(describing: whole.failure))")
        one.check(GuardedCanvas.areSame(other.canvas.pixels(), whole.canvas.pixels()), "\(note): other pixels")
        one.check(other.begun == whole.begun && other.completed == whole.completed && other.resizes == whole.resizes,
                  "\(note): other rectangles")
        one.check(other.cursors == whole.cursors && other.cutTexts == whole.cutTexts, "\(note): other shapes or texts")
        one.check(other.updatesEnded == whole.updatesEnded && other.isBetweenMessages == whole.isBetweenMessages,
                  "\(note): another end")

        // 7 and 8: the plain decoder, which knows nothing of pieces.
        let start = whole.earlier.first ?? whole.canvas
        var expected = ReferenceDecoder(width: width, height: height, format: format.reference, pixels: start.baseline)
        expected.cursorSideLimit = Self.limits.cursorSide
        expected.framebufferSideLimit = Self.limits.framebufferSide
        expected.framebufferPixelLimit = Self.limits.framebufferPixels
        var refusal: ReferenceDecoder.Refusal?
        do throws(ReferenceDecoder.Refusal) { try expected.decode(bytes) } catch { refusal = error }
        one.check(whole.updatesEnded == expected.updates, "\(whole.updatesEnded) updates ended, \(expected.updates) are whole")
        let taken = whole.failure == nil && whole.isBetweenMessages
        one.wasAccepted = taken
        one.check(taken == (refusal == nil), "\(whole.failure.map { "\($0)" } ?? (taken ? "taken" : "ends inside a message")), "
            + "expected \(refusal?.reason ?? "taken")")
        guard taken, refusal == nil else { return }
        one.check(whole.canvas.width == expected.width && whole.canvas.height == expected.height, "another size")
        // The pattern a run begins on has no 255 in its fourth bytes, and
        // what a change of size copies is stored with it, as every pixel is.
        let want = whole.resizes.isEmpty ? expected.pixels : expected.pixels.map { $0 | 0xff00_0000 }
        one.check(GuardedCanvas.areSame(whole.canvas.pixels(), want), "the pixels are not the reference decoder's")
        one.check(whole.cursors.map(DecoderTestCase.words) == expected.cursors.map { $0?.words }, "another shape")
        one.check(whole.cutTexts == expected.cutTexts.map { Array($0.prefix(Self.limits.cutTextKeptBytes)) }, "another text")
        one.check(whole.hextileViolations == expected.hextileViolations, "another count of colours not given")
    }

    // MARK: What a real server sent

    /// The recordings in `Captures`, changed: their tiles and their zlib
    /// stream are a real server's and not our encoders'.
    func testRecordings() throws {
        try skipUnlessNamed(["recording"])
        var recordings: [(format: DecoderTestCase.NamedFormat, stream: FuzzStream, scratch: DecodeScratch)] = []
        for (format, bits) in zip(DecoderTestCase.clientFormats, [32, 16, 8]) {
            let stream = try Self.session(of: CaptureFile.named("tigervnc-raw-hextile-zrle-\(bits)"), format: format.reference)
            recordings.append((format, stream, try XCTUnwrap(DecodeScratch(format: format.format))))
        }
        fuzz("recording", cases: 600, weight: 0.02) { one in
            let (format, recorded, scratch) = recordings[one.number % recordings.count]
            var stream = recorded
            one.about = stream.mutate(splicing: recorded.bytes, using: &one.generator)
            checkDecoding(stream.bytes, width: 128, height: 64, format: format, scratch, one)
            if one.about == "unchanged" { one.check(one.wasAccepted == true, "a server's own stream was refused") }
        }
    }

    /// The updates of a recording, without those that hold Raw pixels, which
    /// are most of its bytes, and with every rectangle moved to the corner
    /// of a framebuffer that is no larger than it.
    private static func session(of capture: CaptureFile, format: ReferenceDecoder.Format) throws -> FuzzStream {
        let server = capture.server
        let handshake = ReferenceHandshake(server, order: [1], highest: 8, hasCredential: false, limits: .standard)
        guard case .finished(let width, let height, _, let rest) = handshake.end else {
            throw CaptureFile.Damage(reason: "no whole handshake")
        }
        let framed = ReferenceFramer(Array(server.suffix(rest)), width: width, height: height, format: format,
                                     listed: DecodeHarness.listed, limits: .standard)
        var whole = FuzzStream()
        var update = FuzzStream()
        var hasRaw = false
        for item in framed.items {
            switch item {
            case .updateBegin:
                update = FuzzStream()
                hasRaw = false
                update.control(0)
                update.append([0])
                // Announced as the server did it, and ended by a LastRect.
                update.number(0xffff, size: 2, bound: 2)
            case .rectBegin(let header, let plan):
                update.number(0, size: 2, bound: 0)
                update.number(0, size: 2, bound: 0)
                update.number(header.width, size: 2, bound: 128)
                update.number(header.height, size: 2, bound: 64)
                update.encoding(header.encoding)
                if case .zrle(let length) = plan { update.number(length, size: 4, bound: length) }
                hasRaw = hasRaw || header.encoding == RFBNumbers.Encoding.raw
            case .payload(let bytes):
                update.append(bytes)
            case .cursor(_, _, let width, let height):
                for value in [0, 0, width, height] { update.number(value, size: 2, bound: limits.cursorSide) }
                update.encoding(RFBNumbers.PseudoEncoding.cursor)
            case .updateEnd:
                update.append([0, 0, 0, 0, 0, 0, 0, 0])
                update.encoding(RFBNumbers.PseudoEncoding.lastRect)
                if !hasRaw { whole.append(update) }
            case .rectEnd, .resize, .cutText, .shutdown:
                break
            }
        }
        return whole
    }

    // MARK: One ZRLE tile

    func testAZRLETile() throws {
        try skipUnlessNamed(["zrle-tile"])
        let formats = DecoderTestCase.allFormats
        let scratches = try formats.map { try XCTUnwrap(DecodeScratch(format: $0.format)) }
        let input = try XCTUnwrap(GuardedInput(capacity: 1 << 16))
        fuzz("zrle-tile", cases: 9_000) { one in
            let index = one.generator.below(formats.count)
            let format = formats[index].reference
            let whole = one.generator.below(12) == 0
            let width = whole ? 64 : 1 + one.generator.below(one.generator.below(3) == 0 ? 64 : 14)
            let height = whole ? 64 : 1 + one.generator.below(one.generator.below(6) == 0 ? 64 : 9)
            var tile = FuzzStream()
            if one.generator.below(3) == 0 {
                // A subencoding of any kind, and bytes: mostly short runs of
                // few colours, so that some of them fit.
                tile.control(UInt8(truncatingIfNeeded: one.generator.next()))
                let count = one.generator.below(600)
                tile.append(one.generator.below(2) == 0 ? FuzzStream.anyBytes(count, using: &one.generator)
                    : (0..<count).map { _ in UInt8(one.generator.below(6)) })
                one.about = "any bytes"
            } else {
                let image = TestImage.desktop(width: width, height: height, format: format, colours: 1 + one.generator.below(140),
                                              using: &one.generator)
                tile = FuzzSession.zrleTiles(image, format: format, using: &one.generator)
                one.about = tile.mutate(splicing: tile.bytes, using: &one.generator)
            }
            one.about = "\(width)x\(height), \(formats[index].name), \(one.about)"
            one.input = tile.bytes
            guard let canvas = GuardedCanvas(width: width, height: height, atStart: one.number % 2 == 1),
                  let target = try? canvas.framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: width, height: height)) else {
                return one.check(false, "no canvas")
            }
            // The plain decoder's answer for these bytes as the only tile of
            // a rectangle.
            func plain(_ bytes: [UInt8]) -> ReferenceDecoder? {
                let stream = update([rectHeader(0, 0, width, height, RFBNumbers.Encoding.zrle)
                    + TestEncoders.zrle(tiles: bytes, on: ZRLEStream(.stored)).bytes])
                var decoder = ReferenceDecoder(width: width, height: height, format: format, pixels: canvas.baseline)
                do { try decoder.decode(stream) } catch { return nil }
                return decoder
            }
            let bytes = Array(tile.bytes.prefix(20_000))
            // The last byte lies against a page that cannot be read.
            let given = input.fill(bytes)
            do throws(PixelFault) {
                let scratch = scratches[index]
                let used = try ZRLETile.decode(given, into: target, scratch.layout, palette: scratch.palette)
                canvas.framebuffer.endWriting()
                guard let used else {
                    one.wasAccepted = false
                    one.check(canvas.isUnchanged(outside: []), "drawn although it is not whole")
                    one.check(plain(bytes) == nil, "the reference decoder finds it whole")
                    return
                }
                one.wasAccepted = true
                one.check(used >= 1 && used <= bytes.count, "\(used) of \(bytes.count) bytes used")
                one.check(used <= ZRLETile.largestByteCount(cpixel: format.bytesPerCPixel), "\(used) bytes are more than a tile has")
                let expected = plain(Array(bytes.prefix(used)))
                one.check(expected != nil, "the reference decoder refuses the \(used) bytes it used")
                if let expected { one.check(GuardedCanvas.areSame(canvas.pixels(), expected.pixels), "other pixels") }
            } catch {
                canvas.framebuffer.endWriting()
                one.wasAccepted = false
                switch error {
                case .outsideCanvas, .outsideInput: one.check(false, "an internal error: \(error)")
                default: one.check(plain(bytes) == nil, "refused with \(error), and the reference decoder takes it")
                }
            }
        }
    }

    // MARK: Hextile's lengths

    func testTheHextileLengthFunctions() throws {
        try skipUnlessNamed(["hextile-length"])
        fuzz("hextile-length", cases: 12_000, bothOutcomes: false) { one in
            let named = DecoderTestCase.allFormats[one.generator.below(DecoderTestCase.allFormats.count)]
            let size = named.reference.bytesPerPixel
            let mask = UInt8(truncatingIfNeeded: one.generator.next())
            // Sizes a tile has, and any other number at all.
            func any(_ bound: Int) -> Int {
                let wild = [Int.min, Int.max, -1, bound + 1, 1 << 40]
                return one.generator.below(5) == 0 ? wild[one.generator.below(wild.count)] : one.generator.below(bound + 1)
            }
            let width = any(16), height = any(16), count = any(255)
            one.about = "mask \(mask), \(width)x\(height), \(count) subrectangles, \(named.name)"
            // docs/protocol/rfb.md 7.4, with a number outside its range
            // taken for the nearest inside.
            let w = min(max(width, 0), 16), h = min(max(height, 0), 16), n = min(max(count, 0), 255)
            let isRaw = mask % 2 == 1
            one.check(HextileTile.isReadable(mask: mask) == (isRaw || mask < 32), "whether the mask is read")
            let fixed = isRaw ? w * h * size
                : (mask & 2 != 0 ? size : 0) + (mask & 4 != 0 ? size : 0) + (mask & 8 != 0 ? 1 : 0)
            one.check(HextileTile.fixedLength(mask: mask, tileWidth: width, tileHeight: height, format: named.format) == fixed,
                      "the fixed part is not \(fixed)")
            let hasCount = !isRaw && mask & 8 != 0
            one.check(HextileTile.hasSubrectCount(mask: mask) == hasCount, "whether a count follows")
            let subrects = hasCount ? n * (2 + (mask & 16 != 0 ? size : 0)) : 0
            one.check(HextileTile.subrectLength(count: count, mask: mask, format: named.format) == subrects,
                      "the subrectangles are not \(subrects) bytes")
            // Every unit a decoder asks for fits the buffer it is put
            // together in.
            one.check(1 + fixed + subrects <= DecodeScratch.unitCapacity, "longer than the decoder's buffer")

            // The walk: every tile once, in order, and an end.
            let all = (width: one.generator.below(200), height: one.generator.below(90))
            var walk = HextileTile.Walk(width: all.width, height: all.height)
            var area = 0
            var steps = 0
            while !walk.isDone, steps < 200 {
                one.check(walk.tileWidth >= 1 && walk.tileWidth <= 16 && walk.tileHeight >= 1 && walk.tileHeight <= 16, "a tile's size")
                one.check(walk.x == 16 * (steps % ((all.width + 15) / 16)) && walk.y == 16 * (steps / ((all.width + 15) / 16)), "a tile's place")
                area += walk.tileWidth * walk.tileHeight
                steps += 1
                walk.advance()
            }
            one.check(walk.isDone && area == all.width * all.height, "\(area) pixels of \(all.width)x\(all.height)")
            // Any size at all ends in a walk that can be begun.
            var wild = HextileTile.Walk(width: any(65_535), height: any(65_535))
            wild.advance()
            one.check(wild.x >= 0 && wild.x < 65_536 && wild.y >= 0 && wild.y <= 65_551, "a walk that left its rectangle")
        }
    }

    // MARK: The bounded inflate

    func testInflateBlock() throws {
        try skipUnlessNamed(["inflate"])
        let input = try XCTUnwrap(GuardedInput(capacity: 1 << 16))
        fuzz("inflate", cases: 9_000) { one in
            // A block's bytes: some that compress well, some not at all.
            let count = one.generator.below(one.generator.below(20) == 0 ? 20_000 : 900)
            let data = one.generator.below(3) == 0 ? FuzzStream.anyBytes(count, using: &one.generator)
                : (0..<count).map { UInt8(truncatingIfNeeded: ($0 / 7) % (3 + one.number % 40)) }
            let final = one.generator.below(3) == 0
            var packed = FuzzStream()
            packed.append(ZRLEStream(.deflate(level: Int32(one.generator.below(10)))).compress(data, final: final))
            one.about = packed.mutate(splicing: packed.bytes, using: &one.generator)
            let expected: Int
            switch one.generator.below(6) {
            case 0: expected = FuzzStream.edge(bound: count, largest: 70_000, using: &one.generator)
            default: expected = count
            }
            let streamMayEnd = one.generator.below(2) == 0
            let roomSize = 1 + one.generator.below(one.generator.below(3) == 0 ? 5 : 700)
            one.about += "; \(expected) expected, stream may end: \(streamMayEnd), room \(roomSize)"
            one.input = packed.bytes

            func run(_ chunking: StreamChunking) -> (out: [UInt8], failure: RFBFailure?)? {
                guard let inflater = Inflater(named: "Test") else { return nil }
                let room = UnsafeMutableRawBufferPointer.allocate(byteCount: roomSize, alignment: 16)
                defer { room.deallocate() }
                var block = InflateBlock(expected: expected, streamMayEnd: streamMayEnd, room: room, named: "Test")
                var out: [UInt8] = []
                var calls = 0
                do throws(RFBFailure) {
                    for piece in chunking.split(Array(packed.bytes.prefix(1 << 16))) {
                        try block.feed(input.fill(piece), using: inflater) { (bytes: UnsafeRawBufferPointer) throws(RFBFailure) in
                            out += bytes
                            calls += 1
                        }
                        // 2 and 3: each call brings something, and no more
                        // than was asked for ever comes.
                        one.check(calls <= out.count, "\(calls) calls for \(out.count) bytes")
                        one.check(out.count <= expected, "\(out.count) bytes came out, \(expected) were asked for")
                    }
                    try block.finish()
                    return (out, nil)
                } catch {
                    one.check(out.count <= expected, "\(out.count) bytes came out, \(expected) were asked for")
                    return (out, error)
                }
            }
            guard let whole = run(.whole), let other = run(Self.chunking(for: packed.bytes, one)) else {
                return one.check(false, "zlib could not start")
            }
            one.check(whole.failure != .internalError, "an internal error")
            one.check(whole.out == other.out, "another chunking, other bytes: \(whole.out.count) and \(other.out.count)")
            // 6: the same failure, not only a failure. Which one a block ends
            // in depends on its bytes alone and never on the pieces they
            // came in (rfb.md 7.7).
            one.check(whole.failure == other.failure, "another chunking, another failure: "
                + "\(String(describing: other.failure)) and not \(String(describing: whole.failure))")
            // What the system's zlib makes of all of it at once.
            let reference = ReferenceInflater()
            let plain = try? reference.inflate(Array(packed.bytes.prefix(1 << 16)))
            var good = false
            if let plain, plain.data.count == expected {
                good = plain.ended ? streamMayEnd && reference.unread == 0 : true
            }
            one.wasAccepted = good
            one.check((whole.failure == nil) == good, "\(String(describing: whole.failure)), expected \(good ? "taken" : "refused")")
            if let plain {
                one.check(whole.out.elementsEqual(plain.data.prefix(whole.out.count)), "other bytes than zlib's")
                if good { one.check(whole.out.count == plain.data.count, "\(whole.out.count) bytes of \(plain.data.count)") }
            }
        }
    }

    // MARK: Clipboard text

    func testCutText() throws {
        try skipUnlessNamed(["cut-text"])
        fuzz("cut-text", cases: 8_000) { one in
            // In: every byte is the character of the same number.
            let bytes = FuzzStream.anyBytes(one.generator.below(150), using: &one.generator)
            one.input = bytes
            let text = bytes.withUnsafeBytes { CutText.text($0) }
            one.check(text.unicodeScalars.map(\.value) == bytes.map(UInt32.init), "the text is not the bytes")

            // Out: any text at all, also one made of pieces that join.
            var scalars = String.UnicodeScalarView()
            let pieces: [UInt32] = [0x0d, 0x0a, 0x41, 0x65, 0x301, 0xe9, 0xff, 0x100, 0x200d, 0x1f1e6, 0x1f1e7, 0x1f468, 0xfffd, 0x212b, 0x30a, 0]
            for _ in 0..<one.generator.below(60) {
                let value = one.generator.below(4) == 0 ? UInt32(one.generator.below(0x11_0000)) : pieces[one.generator.below(pieces.count)]
                if let scalar = Unicode.Scalar(value) { scalars.append(scalar) }
            }
            let outgoing = String(scalars)
            one.about = "\(bytes.count) bytes in; out \(scalars.map { String($0.value, radix: 16) }.joined(separator: " "))"
            let limit = one.generator.below(3) == 0 ? one.generator.below(40) : 1_000
            // One byte for a character, whatever it is (rfb.md 14.2).
            let characters = outgoing.count
            guard let sent = CutText.latin1(outgoing, limit: limit) else {
                one.wasAccepted = false
                return one.check(characters > limit, "\(characters) characters were refused at a limit of \(limit)")
            }
            one.wasAccepted = true
            one.check(sent.count == characters && sent.count <= limit, "\(sent.count) bytes for \(characters) characters, limit \(limit)")
            one.check(!sent.contains(0x0d), "a carriage return was sent")
            for (byte, character) in zip(sent, outgoing) where character.unicodeScalars.count == 1 {
                let value = character.unicodeScalars.first?.value ?? 0
                let want = value == 0x0d ? 0x0a : value < 256 ? UInt8(value) : CutText.replacement
                one.check(byte == want, "\(value) was sent as \(byte)")
            }
            // It can always be said in a message, whose length is right.
            let message = ClientMessage.clientCutText(latin1: sent)
            one.check(message?.count == 8 + sent.count, "the message is not \(8 + sent.count) bytes")
        }
    }

    // MARK: The whole client

    /// The same changed streams against the real client: both lanes, real
    /// surfaces, its own marks, and a frame sink that counts. What the other
    /// targets read off the harness is read off the client here.
    @MainActor
    func testTheWholeClient() throws {
        try skipUnlessNamed(["client"])
        let everything: [Int32] = [RFBNumbers.Encoding.raw, RFBNumbers.Encoding.copyRect, RFBNumbers.Encoding.hextile,
                                   RFBNumbers.Encoding.zrle, RFBNumbers.PseudoEncoding.cursor]
        let bases = FuzzBases<(index: Int, session: FuzzSession)>()
        fuzz("client", cases: 700, weight: 0.01) { one in
            let (index, session) = bases.base(for: one) { generator in
                let index = generator.below(3)
                // Changes of size are more frequent here than elsewhere: what
                // the client writes in answer to them is checked here only.
                return (index, FuzzSession(format: DecoderTestCase.clientFormats[index].reference, encodings: everything,
                                           others: true, sizeChangeOdds: 3, using: &generator))
            }
            var stream = session.stream
            one.about = stream.mutate(splicing: stream.bytes, using: &one.generator)
            one.input = stream.bytes

            // Marks these short streams reach.
            let memory = ChunkLedger()
            var options = RFBOptions.standard
            options.limits = Self.limits
            options.limits.memory = memory
            options.limits.receiveChunk = 256
            options.limits.inboxHighWater = 1_024
            options.limits.inboxLowWater = 512
            options.limits.inboxItemHighWater = 24
            options.limits.inboxItemLowWater = 8
            options.pixelFormat = [.bits32, .bits16, .bits8][index]
            options.encodings = DecodeHarness.listed
            let handshake = ServerBytes.handshake(width: session.width, height: session.height)
            // The host does not close: which of two things is reported, its
            // closing or a fault in its last bytes that the decoder is still
            // looking at, would be a matter of time.
            let run = EngineRun([.send(handshake + stream.bytes)], chunking: Self.chunking(for: stream.bytes, one),
                                options: options).connected()
            guard let link = run.backend?.link,
                  run.wait(seconds: 8, until: {
                      run.delegate.hasEnded || (run.stream.isPlayedOut && run.stream.hasOutstandingReceive)
                  }) else { return one.check(false, "the client stopped reading") }
            EngineRun.settle(link)
            run.turn(seconds: 0.000_2)

            // 3, with the client's own marks: the mark, one piece and the
            // two units the framer may hold; and fewer items than the mark
            // before a piece that brings at most half its bytes and three,
            // with one item of the link's own making (rfb.md 19, rows 24
            // and 25).
            let mostBytes = options.limits.inboxHighWater + options.limits.receiveChunk + 2 * Self.limits.cutTextKeptBytes
            one.check(link.bytesHeld.most <= mostBytes, "\(link.bytesHeld.most) received bytes held")
            let mostItems = options.limits.inboxItemHighWater - 1 + (options.limits.receiveChunk + 6) / 2 + 1
            one.check(link.mostItemsWaiting <= mostItems, "\(link.mostItemsWaiting) items waited")

            var expected = ReferenceDecoder(width: session.width, height: session.height, format: session.format,
                                            pixels: [UInt32](repeating: 0xff00_0000, count: session.width * session.height))
            expected.cursorSideLimit = Self.limits.cursorSide
            expected.framebufferSideLimit = Self.limits.framebufferSide
            expected.framebufferPixelLimit = Self.limits.framebufferPixels
            var sizes = [(session.width, session.height)]
            var refusal: ReferenceDecoder.Refusal?
            do throws(ReferenceDecoder.Refusal) { try expected.decode(stream.bytes) } catch { refusal = error }
            for case .change(let width, let height) in run.sink.recorded { sizes.append((width, height)) }
            let largest = sizes.max { $0.0 * $0.1 < $1.0 * $1.1 } ?? (session.width, session.height)
            let most = options.limits.worstCase(for: RemotePixelSize(width: largest.0, height: largest.1))
            one.check(memory.peak <= most, "\(memory.peak) bytes were asked for, \(most) are the most")
            // 4: still connected, or ended with a failure that blames the
            // host.
            let error = run.delegate.end ?? nil
            one.check(!run.delegate.hasEnded || error != nil, "ended with no reason")
            one.check(error?.message != RFBFailure.internalError.message(host: EngineRun.host, port: EngineRun.port), "an internal error")
            // 7.
            one.check(run.sink.endCount == expected.updates, "\(run.sink.endCount) end calls, \(expected.updates) updates are whole")
            // What the client wrote in answer: its two opening messages and
            // then update requests only, never more of them than two and one
            // for each update header it read (rfb.md 19, row 32: at most two
            // outstanding by its own count), however often the host changed
            // the size and however its pictures came. Nothing, when
            // the first piece already ended the connection: what waited to
            // be written is dropped then.
            let writes = ClientWrites(run.stream.written, after: ServerBytes.clientHandshake.count)
            let headers = ReferenceFramer(stream.bytes, width: session.width, height: session.height, format: session.format,
                                          listed: DecodeHarness.listed, limits: Self.limits)
                .items.filter { $0 == .updateBegin }.count
            let opening = [RFBNumbers.ClientMessageType.setPixelFormat, RFBNumbers.ClientMessageType.setEncodings]
            one.check(writes.isWhole && (writes.types.isEmpty || (writes.types.prefix(2) == opening[...]
                          && writes.types.dropFirst(2).allSatisfy { $0 == RFBNumbers.ClientMessageType.framebufferUpdateRequest })),
                      "the client wrote \(writes.types)")
            let mostRequests = options.limits.requestsOutstanding + headers
            one.check(writes.requests.count <= mostRequests,
                      "\(writes.requests.count) requests for \(headers) update headers, \(mostRequests) are the most")
            // 8. A stream that ends inside a message is refused by the plain
            // decoder and leaves the client waiting.
            one.wasAccepted = refusal == nil
            if refusal == nil {
                one.check(error == nil, "refused: \(error?.message ?? "")")
                if let last = run.sink.picturesAtEnd.last {
                    // A size changes inside an update only, so this is the
                    // framebuffer as it stands.
                    one.check(GuardedCanvas.areSame(last, expected.pixels), "the last picture is not the reference decoder's")
                }
            }
            // And nothing stays behind.
            run.backend?.disconnect()
            one.check(run.waitForEnd(seconds: 8), "the connection did not end")
            EngineRun.settle(link)
            one.check(memory.retained == 0, "\(memory.retained) bytes asked for are still held")
            one.check(link.bytesHeld.now == 0, "\(link.bytesHeld.now) received bytes are still held")
            one.check(run.sink.foreignCalls == 0 && run.delegate.eventsAfterTheEnd == 0, "a call out of turn")
        }
    }
}

/// Bytes whose last one lies against a page that cannot be read, so that a
/// read past the end of an input is a fault and not a stray value.
final class GuardedInput {
    private let mapping: UnsafeMutableRawPointer
    private let length: Int
    private let end: Int

    init?(capacity: Int) {
        let page = Int(getpagesize())
        let body = (capacity + page - 1) / page * page
        guard let mapped = mmap(nil, body + page, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
              mapped != MAP_FAILED else { return nil }
        guard mprotect(mapped + body, page, PROT_NONE) == 0 else {
            munmap(mapped, body + page)
            return nil
        }
        mapping = mapped
        length = body + page
        end = body
    }

    deinit {
        munmap(mapping, length)
    }

    /// Puts `bytes`, at most the capacity, at the end. Good until the next
    /// call.
    func fill(_ bytes: [UInt8]) -> UnsafeRawBufferPointer {
        let count = min(bytes.count, end)
        let start = mapping + (end - count)
        bytes.withUnsafeBytes { source in
            if let source = source.baseAddress, count > 0 { start.copyMemory(from: source, byteCount: count) }
        }
        return UnsafeRawBufferPointer(start: start, count: count)
    }
}
