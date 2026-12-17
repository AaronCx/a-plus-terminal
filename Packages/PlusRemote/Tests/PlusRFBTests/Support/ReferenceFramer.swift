@testable import PlusRFB

/// A second reading of where the host's messages end, written from
/// docs/protocol/rfb.md alone and as plainly as it can be: the whole stream
/// in one array, nothing that comes in pieces. The framer is the only code
/// of the client that reads a length, so it gets an oracle of its own.
///
/// It writes down the items the framer should make. Those are the client's
/// own types, because they are what is compared; which of them belong in
/// the list, and with which numbers, is worked out here and nowhere else.
struct ReferenceFramer {
    enum End: Equatable {
        /// The stream ends between two messages, or inside one.
        case between
        case inside
        /// A value the notes say a client refuses.
        case refused
    }

    private struct Refused: Error {}
    private struct Ended: Error {}

    private(set) var items: [Seen] = []
    private(set) var end = End.between
    private(set) var width: Int
    private(set) var height: Int
    private(set) var bells = 0

    private let bytes: [UInt8]
    private let format: ReferenceDecoder.Format
    private let listed: Set<Int>
    private let limits: RFBLimits
    private var at = 0

    init(_ bytes: [UInt8], width: Int, height: Int, format: ReferenceDecoder.Format, listed: [Int32], limits: RFBLimits) {
        self.bytes = bytes
        self.width = width
        self.height = height
        self.format = format
        self.listed = Set(listed.map { Int($0) })
        self.limits = limits
        do {
            while at < bytes.count {
                end = .inside
                try message()
                end = .between
            }
        } catch is Refused {
            end = .refused
        } catch {
            end = .inside
        }
    }

    private mutating func number(_ size: Int) throws -> Int {
        guard bytes.count - at >= size else {
            at = bytes.count
            throw Ended()
        }
        var value = 0
        for _ in 0..<size {
            value = value * 256 + Int(bytes[at])
            at += 1
        }
        return value
    }

    /// Passes on the next `count` bytes as payload, or those there are.
    private mutating func payload(_ count: Int) throws {
        let there = min(count, bytes.count - at)
        if there > 0 {
            let part = Array(bytes[at..<at + there])
            if case .payload(let before)? = items.last {
                items[items.count - 1] = .payload(before + part)
            } else {
                items.append(.payload(part))
            }
            at += there
        }
        if there < count { throw Ended() }
    }

    private mutating func message() throws {
        let start = at
        switch try number(1) {
        case 0:
            _ = try number(1)
            var left = try number(2)
            items.append(.updateBegin)
            // rfb.md 8.3: at a LastRect or at the announced number.
            while left > 0 {
                left -= 1
                if try rectangle() { break }
            }
            items.append(.updateEnd(byteCount: at - start))
        case 1:
            // rfb.md 6.2.
            _ = try number(3)
            let colours = try number(2)
            at += 6 * colours
            if at > bytes.count { throw Ended() }
        case 2:
            bells += 1
        case 3:
            // rfb.md 6.4, and 19, row 21.
            _ = try number(3)
            let length = try number(4)
            if length > 0x7fff_ffff { throw Refused() }
            let kept = min(length, limits.cutTextKeptBytes)
            guard bytes.count - at >= kept else { throw Ended() }
            items.append(.cutText(Array(bytes[at..<at + kept]), truncated: length > kept))
            at += length
            if at > bytes.count { throw Ended() }
        default:
            throw Refused()
        }
    }

    /// One rectangle. True when it was the LastRect.
    private mutating func rectangle() throws -> Bool {
        let x = try number(2)
        let y = try number(2)
        let w = try number(2)
        let h = try number(2)
        var encoding = try number(4)
        if encoding > 0x7fff_ffff { encoding -= 0x1_0000_0000 }
        if encoding != 0, !listed.contains(encoding) { throw Refused() }
        let header = RectHeader(x: x, y: y, width: w, height: h, encoding: Int32(encoding))
        let size = format.bytesPerPixel
        // rfb.md 7.1, rule 1: for rectangles of pixels.
        if [0, 1, 5, 16].contains(encoding), x + w > width || y + h > height { throw Refused() }
        switch encoding {
        case 0:
            items.append(.rectBegin(header, .raw(bytes: w * h * size)))
            try payload(w * h * size)
        case 1:
            let sourceX = try number(2)
            let sourceY = try number(2)
            if sourceX + w > width || sourceY + h > height { throw Refused() }
            items.append(.rectBegin(header, .copy(sourceX: sourceX, sourceY: sourceY)))
        case 5:
            items.append(.rectBegin(header, .hextile))
            try hextile(w, h)
        case 16:
            let length = try number(4)
            // rfb.md 19, row 11.
            let tiles = ((w + 63) / 64) * ((h + 63) / 64)
            if length > 2 * (tiles + w * h * (format.bytesPerCPixel + 1)) + 1_024 { throw Refused() }
            items.append(.rectBegin(header, .zrle(compressed: length)))
            try payload(length)
        case -239:
            if w > limits.cursorSide || h > limits.cursorSide { throw Refused() }
            items.append(.cursor(hotspotX: x, hotspotY: y, width: w, height: h))
            if w > 0, h > 0 { try payload(w * h * size + (w + 7) / 8 * h) }
        case -223:
            // rfb.md 8.2: the same size is nothing at all.
            if w != width || h != height {
                if w < 1 || h < 1 || w > limits.framebufferSide || h > limits.framebufferSide || w * h > limits.framebufferPixels {
                    throw Refused()
                }
                width = w
                height = h
                items.append(.resize(width: w, height: h, .desktopSize))
            }
            return false
        case -224:
            return true
        default:
            throw Refused()
        }
        items.append(.rectEnd)
        return false
    }

    /// rfb.md 7.4: the only way to the end of the rectangle is through
    /// every tile.
    private mutating func hextile(_ w: Int, _ h: Int) throws {
        let size = format.bytesPerPixel
        for tileY in stride(from: 0, to: w > 0 ? h : 0, by: 16) {
            for tileX in stride(from: 0, to: w, by: 16) {
                guard at < bytes.count else { throw Ended() }
                let mask = Int(bytes[at])
                if mask % 2 == 1 {
                    try payload(1 + min(16, w - tileX) * min(16, h - tileY) * size)
                    continue
                }
                if mask > 31 { throw Refused() }
                try payload(1)
                if mask & 2 != 0 { try payload(size) }
                if mask & 4 != 0 { try payload(size) }
                if mask & 8 != 0 {
                    guard at < bytes.count else { throw Ended() }
                    let count = Int(bytes[at])
                    try payload(1 + count * (mask & 16 != 0 ? size + 2 : 2))
                }
            }
        }
    }
}

/// The same for the handshake (docs/protocol/rfb.md, sections 3.1 to 3.10):
/// what the client writes in answer to these bytes of a host, and how it
/// ends.
struct ReferenceHandshake {
    enum End: Equatable {
        case finished(width: Int, height: Int, name: [UInt8], rest: Int)
        /// More bytes are needed.
        case waiting
        case refused
    }

    private struct Refused: Error {}
    private struct Waiting: Error {}

    /// What the owner answers with.
    enum Answer {
        /// Nothing saved.
        case none
        /// A password alone.
        case password
        /// A name and a password that the account login can carry.
        case account
        /// A name and a password, the name too long for the account login.
        case longAccount
    }

    /// Each write. The answer to a challenge is given as 16 zero bytes, and
    /// the account login's as 128 + key-size zero bytes: what is in them is
    /// other tests' subject.
    private(set) var sends: [[UInt8]] = []
    private(set) var asked = 0
    private(set) var end = End.waiting

    private let bytes: [UInt8]
    private var at = 0

    static let response = [UInt8](repeating: 0, count: 16)

    /// Whether a write stands for bytes whose content is not this
    /// reference's to say: a response or a login, given as zero bytes.
    static func isPlaceholder(_ bytes: [UInt8]) -> Bool {
        bytes.count >= 16 && bytes.allSatisfy { $0 == 0 }
    }

    init(_ bytes: [UInt8], order: [UInt8], highest: Int, hasCredential: Bool, limits: RFBLimits) {
        self.init(bytes, order: order, highest: highest, answer: hasCredential ? .password : .none, limits: limits)
    }

    init(_ bytes: [UInt8], order: [UInt8], highest: Int, answer: Answer, limits: RFBLimits) {
        self.bytes = bytes
        do {
            try run(order, highest, answer, limits)
        } catch is Refused {
            end = .refused
        } catch {
            end = .waiting
        }
    }

    private mutating func take(_ count: Int) throws -> [UInt8] {
        guard bytes.count - at >= count else { throw Waiting() }
        at += count
        return Array(bytes[at - count..<at])
    }

    private mutating func number(_ size: Int) throws -> Int {
        try take(size).reduce(0) { $0 * 256 + Int($1) }
    }

    private mutating func run(_ order: [UInt8], _ highest: Int, _ answer: Answer, _ limits: RFBLimits) throws {
        // 3.2: "RFB ", three digits, a full stop, three digits, a line feed.
        let version = try take(12).map { Int($0) }
        let digits = [4, 5, 6, 8, 9, 10].map { version[$0] - 48 }
        guard Array(version[0..<4]) == [82, 70, 66, 32], version[7] == 46, version[11] == 10,
              digits.allSatisfy({ $0 >= 0 && $0 <= 9 }) else { throw Refused() }
        let major = digits[0] * 100 + digits[1] * 10 + digits[2]
        let minor = digits[3] * 100 + digits[4] * 10 + digits[5]
        // 3.3, the table.
        if major < 3 || (major == 3 && minor < 3) { throw Refused() }
        var agreed = 8
        if major == 3 && minor < 7 { agreed = 3 }
        if major == 3 && minor == 7 { agreed = 7 }
        agreed = min(agreed, highest)
        sends.append(Array("RFB 003.00\(agreed)\n".utf8))

        var type: UInt8
        if agreed == 3 {
            // 3.5: the choice is the server's.
            let word = try number(4)
            if word == 0 { try reason(limits) }
            guard word == 1 || word == 2, order.contains(UInt8(word)) else { throw Refused() }
            type = UInt8(word)
        } else {
            // 3.4; 15.3, row 1: from a list with 30 in it nothing is taken
            // by an order without 30.
            let count = try number(1)
            if count == 0 { try reason(limits) }
            let offered = try take(count)
            if offered.contains(30), !order.contains(30) { throw Refused() }
            guard let choice = order.first(where: { [1, 2, 30].contains($0) && offered.contains($0) }) else {
                throw Refused()
            }
            type = choice
            sends.append([type])
        }
        if type == 2 {
            _ = try take(16)
            asked += 1
            if answer == .none { throw Refused() }
            sends.append(Self.response)
        }
        if type == 30 {
            // 15.2 and 15.3: the key size before the prime, then the checks
            // of rows 3 to 5, then the owner.
            let generator = try take(2)
            let keySize = try number(2)
            if !limits.loginKeyBytes.contains(keySize) { throw Refused() }
            let prime = try take(keySize)
            let server = try take(keySize)
            guard prime[keySize - 1] & 1 == 1, Self.below([0, 1], generator), Self.below(generator, prime),
                  Self.below([1], server), Self.below(server, Self.lessOne(prime)) else { throw Refused() }
            asked += 1
            guard answer == .account else { throw Refused() }
            sends.append([UInt8](repeating: 0, count: 128 + keySize))
        }
        // 3.8: after types 2 and 30 always, after None in 3.8 only.
        if type == 2 || type == 30 || agreed == 8 {
            if try number(4) != 0 {
                if agreed == 8 { try reason(limits) }
                throw Refused()
            }
        }
        sends.append([1])
        // 3.10.
        let width = try number(2)
        let height = try number(2)
        _ = try take(16)
        let length = try number(4)
        if width < 1 || height < 1 || width > limits.framebufferSide || height > limits.framebufferSide
            || width * height > limits.framebufferPixels { throw Refused() }
        if length > limits.nameLengthMaximum { throw Refused() }
        let name = try take(length)
        end = .finished(width: width, height: height, name: Array(name.prefix(limits.nameKeptBytes)), rest: bytes.count - at)
    }

    /// Whether the number `a` is below the number `b`, both written most
    /// significant byte first, of any lengths.
    private static func below(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        let a = Array(a.drop { $0 == 0 })
        let b = Array(b.drop { $0 == 0 })
        if a.count != b.count { return a.count < b.count }
        return a.lexicographicallyPrecedes(b)
    }

    /// The number less one, written the same way; for an odd number.
    private static func lessOne(_ odd: [UInt8]) -> [UInt8] {
        var less = odd
        less[less.count - 1] -= 1
        return less
    }

    /// A refusal with a reason (3.8; 19, row 1): reported as soon as the
    /// part of it that is kept is there.
    private mutating func reason(_ limits: RFBLimits) throws {
        let length = try number(4)
        if length > 0, length <= limits.reasonLengthMaximum { _ = try take(min(length, limits.reasonKeptBytes)) }
        throw Refused()
    }
}
