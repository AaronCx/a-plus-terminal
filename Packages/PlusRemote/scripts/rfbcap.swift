// rfbcap: records a VNC (RFB) connection, and looks after the recordings.
// Copyright (c) 2026 Aaron Character. MIT licence: see LICENSE.
//
// Run it as a script, from the package's folder:
//
//   swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file> [--max-bytes <n>]
//   swift scripts/rfbcap.swift drive --port <port> --scenario <name>
//   swift scripts/rfbcap.swift verify <file> --region <x>,<y>,<width>,<height>
//   swift scripts/rfbcap.swift strings <file>
//   swift scripts/rfbcap.swift dump <file>
//   swift scripts/rfbcap.swift scrub <file> --replace <client|server>:<offset>:<length>[:<hex>]
//   swift scripts/rfbcap.swift scrub <file> --cut-after <offset>
//   swift scripts/rfbcap.swift note <file>
//
// A recording is a witness that the client under test did not write. So this
// file shares no code with PlusRFB and decodes no pixel: the relay copies
// bytes and understands none of them, and `drive` and `verify` read lengths,
// to see which rectangles a server sent. What it knows of the protocol is
// docs/protocol/rfb.md, whose sections are named below.
//
// It never holds a credential. `drive` speaks to a server that asks for
// nothing and to no other; a server with a login is recorded with a real
// client in its place, and the login is overwritten with `scrub` before the
// file goes anywhere.
//
// The relay listens on this machine's loopback address only, takes one
// connection and ends with it. Where it connects to is written nowhere: not
// into the recording and not onto the screen.
//
// The file: the eight bytes "RFBCAP01", then records. A record is one byte
// of kind (1: the client's bytes, 2: the server's, 3: the client closed,
// 4: the server closed), the microseconds since the record before it and the
// length of what follows, each four bytes with the most significant first,
// and then the bytes themselves.

import CryptoKit
import Foundation

// MARK: - Small things

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("rfbcap: \(message)\n".utf8))
    exit(1)
}

func usage() -> Never {
    let text = """
    usage: swift scripts/rfbcap.swift <command>
      relay --listen <port> --upstream <host:port> --out <file> [--max-bytes <n>]
      drive --port <port> --scenario <name>
      verify <file> --region <x>,<y>,<width>,<height>
      strings <file>
      dump <file>
      scrub <file> --replace <client|server>:<offset>:<length>[:<hex>] | --cut-after <offset>
      note <file>
    scenarios: \(scenarios.map(\.name).joined(separator: " "))

    """
    FileHandle.standardError.write(Data(text.utf8))
    exit(2)
}

func bigEndian(_ value: Int, _ size: Int) -> [UInt8] {
    (0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
}

func hexText(_ bytes: some Sequence<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}

func microseconds() -> Int {
    Int(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000)
}

/// The options of a command, each at most once, and what is left.
struct Options {
    private var values: [String: String] = [:]
    var file: String?

    init(_ arguments: [String], known: [String], takesFile: Bool) {
        var rest = arguments[...]
        while let first = rest.popFirst() {
            if known.contains(first) {
                guard let value = rest.popFirst(), values[first] == nil else { usage() }
                values[first] = value
            } else if takesFile, file == nil, !first.hasPrefix("--") {
                file = first
            } else {
                usage()
            }
        }
        if takesFile, file == nil { usage() }
    }

    subscript(_ name: String) -> String? { values[name] }

    func required(_ name: String) -> String {
        guard let value = values[name] else { usage() }
        return value
    }

    func port(_ name: String) -> UInt16 {
        guard let port = UInt16(required(name)), port > 0 else { fail("\(name) wants a port number") }
        return port
    }
}

// MARK: - The file

enum Kind: UInt8 {
    case client = 1, server = 2, clientClosed = 3, serverClosed = 4

    var name: String {
        switch self {
        case .client: return "client"
        case .server: return "server"
        case .clientClosed: return "client closed"
        case .serverClosed: return "server closed"
        }
    }
}

struct Record {
    var kind: Kind
    var delta: Int
    var bytes: [UInt8]
}

struct Capture {
    static let magic = Array("RFBCAP01".utf8)
    var records: [Record] = []

    init(records: [Record]) {
        self.records = records
    }

    init(path: String) {
        guard let data = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)") }
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[..<8]) == Self.magic else { fail("\(path) is not a recording of this tool") }
        var at = 8
        func number() -> Int {
            defer { at += 4 }
            return bytes[at..<at + 4].reduce(0) { $0 * 256 + Int($1) }
        }
        while at < bytes.count {
            guard bytes.count - at >= 9, let kind = Kind(rawValue: bytes[at]) else { fail("\(path) is damaged at byte \(at)") }
            at += 1
            let delta = number()
            let length = number()
            guard length <= bytes.count - at else { fail("\(path) ends inside a record") }
            records.append(Record(kind: kind, delta: delta, bytes: Array(bytes[at..<at + length])))
            at += length
        }
    }

    var encoded: [UInt8] {
        records.reduce(into: Self.magic) { bytes, record in
            bytes += [record.kind.rawValue] + bigEndian(record.delta, 4) + bigEndian(record.bytes.count, 4) + record.bytes
        }
    }

    /// Everything one side sent, joined.
    func stream(_ kind: Kind) -> [UInt8] {
        records.filter { $0.kind == kind }.flatMap(\.bytes)
    }

    func write(to path: String) {
        guard FileManager.default.createFile(atPath: path, contents: Data(encoded)) else { fail("cannot write \(path)") }
    }
}

func digest(_ bytes: [UInt8]) -> String {
    SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
}

// MARK: - Sockets

/// One end of a TCP connection, read and written with the system's own
/// calls and nothing between.
struct Socket {
    let descriptor: Int32

    private init(_ descriptor: Int32) {
        self.descriptor = descriptor
        var on: Int32 = 1
        // Each piece leaves as it came: no waiting for more.
        setsockopt(descriptor, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func loopback(_ port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        return address
    }

    private static func withAddress<R>(_ address: sockaddr_in, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R {
        withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    /// Waits for one connection on the loopback address, ten minutes at
    /// most.
    static func acceptOne(on port: UInt16) -> Socket {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        guard listener >= 0, withAddress(loopback(port), { bind(listener, $0, $1) }) == 0, listen(listener, 1) == 0 else {
            fail("cannot listen on port \(port): \(String(cString: strerror(errno)))")
        }
        print("listening on the loopback address, port \(port)")
        fflush(stdout)
        var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&waiting, 1, 600_000) == 1 else { fail("nobody connected") }
        let taken = accept(listener, nil, nil)
        close(listener)
        guard taken >= 0 else { fail("the connection could not be taken") }
        return Socket(taken)
    }

    static func connect(loopback port: UInt16) -> Socket {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0, withAddress(loopback(port), { Darwin.connect(descriptor, $0, $1) }) == 0 else {
            fail("cannot connect to port \(port) on the loopback address")
        }
        return Socket(descriptor)
    }

    /// For the relay's far side. A failure does not repeat the address.
    static func connect(host: String, port: UInt16) -> Socket {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &found) == 0 else { fail("the upstream's name does not resolve") }
        defer { freeaddrinfo(found) }
        var next = found
        while let one = next?.pointee {
            let descriptor = socket(one.ai_family, one.ai_socktype, one.ai_protocol)
            if descriptor >= 0 {
                if Darwin.connect(descriptor, one.ai_addr, one.ai_addrlen) == 0 { return Socket(descriptor) }
                close(descriptor)
            }
            next = one.ai_next
        }
        fail("cannot connect to the upstream")
    }

    /// What has arrived, at most 64 KiB. Empty when the other side closed.
    func read() -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = recv(descriptor, &buffer, buffer.count, 0)
        return count > 0 ? Array(buffer[..<count]) : []
    }

    /// All of it, or false when the other side is gone.
    func write(_ bytes: [UInt8]) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes { send(descriptor, $0.baseAddress! + sent, bytes.count - sent, 0) }
            if count <= 0 { return false }
            sent += count
        }
        return true
    }

    func end() {
        close(descriptor)
    }
}

// MARK: - relay

func relay(_ arguments: [String]) {
    let options = Options(arguments, known: ["--listen", "--upstream", "--out", "--max-bytes"], takesFile: false)
    let port = options.port("--listen")
    let path = options.required("--out")
    let parts = options.required("--upstream").split(separator: ":")
    guard parts.count == 2, let upstreamPort = UInt16(parts[1]) else { fail("--upstream wants <host:port>") }
    guard let most = Int(options["--max-bytes"] ?? "131072"), most > 8 else { fail("--max-bytes wants a number of bytes") }
    guard !FileManager.default.fileExists(atPath: path) else { fail("\(path) exists: a recording is made once and left alone") }

    let client = Socket.acceptOne(on: port)
    let server = Socket.connect(host: String(parts[0]), port: upstreamPort)
    var capture = Capture(records: [])
    var size = Capture.magic.count
    let begun = microseconds()
    var last = begun
    var isFull = false

    /// False when the recording has reached its limit: nothing more is
    /// recorded, and the connection ends, so that the file is one
    /// connection from its first byte on and not parts of one.
    func note(_ kind: Kind, _ bytes: [UInt8]) -> Bool {
        guard size + 9 + bytes.count <= most else { return false }
        let now = microseconds()
        capture.records.append(Record(kind: kind, delta: min(now - last, 0xffff_ffff), bytes: bytes))
        if capture.records.count == 1 { capture.records[0].delta = 0 }
        last = now
        size += 9 + bytes.count
        return true
    }

    running: while true {
        var both = [pollfd(fd: client.descriptor, events: Int16(POLLIN), revents: 0),
                    pollfd(fd: server.descriptor, events: Int16(POLLIN), revents: 0)]
        guard poll(&both, 2, 600_000) > 0 else { print("ten minutes without a byte"); break }
        for (index, kind) in [Kind.client, Kind.server].enumerated() where both[index].revents != 0 {
            let (from, to) = kind == .client ? (client, server) : (server, client)
            let bytes = from.read()
            if bytes.isEmpty {
                _ = note(kind == .client ? .clientClosed : .serverClosed, [])
                break running
            }
            guard note(kind, bytes) else {
                isFull = true
                break running
            }
            // A side that is gone shows as closed at the next look.
            _ = to.write(bytes)
        }
    }
    client.end()
    server.end()
    capture.write(to: path)
    print("client sent \(capture.stream(.client).count) bytes, server sent \(capture.stream(.server).count), "
        + "\(capture.records.count) records, \(String(format: "%.2f", Double(last - begun) / 1_000_000)) s")
    print("size: \(size)")
    print("sha256: \(digest(capture.encoded))")
    if isFull { print("stopped at the limit of \(most) bytes") }
}

// MARK: - Stepping over a server's messages

/// Steps over the server's messages by their lengths (rfb.md 6 to 8), to
/// see which rectangles there are and where their bytes lie. No pixel is
/// decoded and nothing is decompressed.
struct Walk {
    struct Rectangle {
        var x: Int, y: Int, width: Int, height: Int
        var encoding: Int
        /// Where its data lies, the header not included.
        var data: Range<Int>

        /// Whether it brings pixels: no pseudo-encoding does.
        var hasPixels: Bool { encoding >= 0 }
    }

    let bytes: [UInt8]
    let pixelBytes: Int
    var at: Int

    mutating func skip(_ count: Int) {
        guard bytes.count - at >= count else { fail("the server's bytes end inside a message, at byte \(at)") }
        at += count
    }

    mutating func number(_ size: Int) -> Int {
        skip(size)
        return bytes[at - size..<at].reduce(0) { $0 * 256 + Int($1) }
    }

    /// The next message: the rectangles of an update, or nil for any other.
    mutating func message() -> [Rectangle]? {
        switch number(1) {
        case 0:
            skip(1)
            return update()
        case 1:
            skip(3)
            skip(6 * number(2))
        case 2:
            break
        case 3:
            skip(3)
            skip(number(4))
        case let type:
            fail("message type \(type) is one this tool cannot step over")
        }
        return nil
    }

    private mutating func update() -> [Rectangle] {
        var found: [Rectangle] = []
        var left = number(2)
        while left > 0 {
            left -= 1
            let x = number(2), y = number(2), width = number(2), height = number(2)
            var encoding = number(4)
            if encoding >= 0x8000_0000 { encoding -= 0x1_0000_0000 }
            let start = at
            switch encoding {
            case 0: skip(width * height * pixelBytes)
            case 1: skip(4)
            case 5: hextile(width, height)
            case 16: skip(number(4))
            case -239: skip(width * height * pixelBytes + (width + 7) / 8 * height)
            case -223: break
            case -224: return found
            default: fail("encoding \(encoding) is one this tool cannot step over")
            }
            found.append(Rectangle(x: x, y: y, width: width, height: height, encoding: encoding, data: start..<at))
        }
        return found
    }

    /// rfb.md 7.4: the length is in the tiles.
    private mutating func hextile(_ width: Int, _ height: Int) {
        for tileY in stride(from: 0, to: height, by: 16) {
            for tileX in stride(from: 0, to: width, by: 16) {
                let mask = number(1)
                if mask & 1 != 0 {
                    skip(min(16, width - tileX) * min(16, height - tileY) * pixelBytes)
                    continue
                }
                if mask & 2 != 0 { skip(pixelBytes) }
                if mask & 4 != 0 { skip(pixelBytes) }
                if mask & 8 != 0 { skip(number(1) * (mask & 16 != 0 ? pixelBytes + 2 : 2)) }
            }
        }
    }
}

/// A part of the screen.
struct Region {
    var x: Int, y: Int, width: Int, height: Int

    func holds(_ one: Walk.Rectangle) -> Bool {
        one.x >= x && one.y >= y && one.x + one.width <= x + width && one.y + one.height <= y + height
    }

    /// Whether the rectangles with pixels cover all of it. A server's
    /// rectangles of one update do not overlap, so their areas are enough.
    func isCovered(by rectangles: [Walk.Rectangle]) -> Bool {
        rectangles.filter { $0.hasPixels && holds($0) }.reduce(0) { $0 + $1.width * $1.height } == width * height
    }
}

// MARK: - drive

/// The pixel formats of rfb.md 4.4, as their 16 bytes.
let formats: [Int: [UInt8]] = [
    32: [0x20, 0x18, 0, 1, 0, 0xff, 0, 0xff, 0, 0xff, 0x10, 0x08, 0, 0, 0, 0],
    16: [0x10, 0x10, 0, 1, 0, 0x1f, 0, 0x3f, 0, 0x1f, 0x0b, 0x05, 0, 0, 0, 0],
    8: [0x08, 0x08, 0, 1, 0, 0x07, 0, 0x07, 0, 0x03, 0x05, 0x02, 0, 0, 0, 0],
]

struct Scenario {
    var name: String
    /// The version the client answers with: 3, 7 or 8.
    var minor: Int
    /// Nil: the client closes once ServerInit has arrived.
    var bits: Int?
    var region = Region(x: 0, y: 0, width: 0, height: 0)
    /// For each step one SetEncodings with this list, and then requests for
    /// the region, not incremental, until it has been sent: a server can
    /// answer the first with a pointer shape and not one pixel (rfb.md 5.3).
    var steps: [[Int]] = []
}

/// Cursor (-239) and LastRect (-224) are in every list, so that the pointer
/// is never drawn into the picture and the updates end the way they do for a
/// client that lists LastRect.
let scenarios: [Scenario] = [32, 16, 8].map { (bits: Int) in
    Scenario(name: "raw-hextile-zrle-\(bits)", minor: 8, bits: bits, region: Region(x: 400, y: 0, width: 128, height: 64),
             steps: [[0, -239, -224], [5, -239, -224], [16, -239, -224], [0, -239, -224]])
} + [Scenario(name: "handshake-3.3", minor: 3), Scenario(name: "handshake-3.7", minor: 7)]

func drive(_ arguments: [String]) {
    let options = Options(arguments, known: ["--port", "--scenario"], takesFile: false)
    let name = options.required("--scenario")
    guard let scenario = scenarios.first(where: { $0.name == name }) else { usage() }
    let server = Socket.connect(loopback: options.port("--port"))
    var waiting: [UInt8] = []

    func take(_ count: Int) -> [UInt8] {
        while waiting.count < count {
            var ready = pollfd(fd: server.descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, 10_000) == 1 else { fail("the server fell silent in the handshake") }
            let bytes = server.read()
            guard !bytes.isEmpty else { fail("the server closed in the handshake") }
            waiting += bytes
        }
        defer { waiting.removeFirst(count) }
        return Array(waiting[..<count])
    }
    func number(_ size: Int) -> Int { take(size).reduce(0) { $0 * 256 + Int($1) } }
    func send(_ bytes: [UInt8]) {
        guard server.write(bytes) else { fail("the server closed") }
    }
    /// What comes until nothing has come for a third of a second.
    func untilQuiet() -> [UInt8] {
        var got = waiting
        waiting = []
        while true {
            var ready = pollfd(fd: server.descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, 333) == 1 else { return got }
            let bytes = server.read()
            guard !bytes.isEmpty else { fail("the server closed") }
            got += bytes
        }
    }

    // rfb.md 3.1: the version, the type None, ClientInit.
    let greeting = take(12)
    guard greeting.starts(with: Array("RFB 003.".utf8)) else { fail("this is no RFB server") }
    send(Array("RFB 003.00\(scenario.minor)\n".utf8))
    if scenario.minor == 3 {
        guard number(4) == 1 else { fail("the server asks for a login or refuses: this tool holds no credential") }
    } else {
        let types = take(number(1))
        guard types.contains(1) else { fail("the server asks for a login or refuses: this tool holds no credential") }
        send([1])
        if scenario.minor == 8 {
            guard number(4) == 0 else { fail("the server refused") }
        }
    }
    send([1])
    let size = (width: number(2), height: number(2))
    _ = take(16)
    _ = take(number(4))
    print("\(name): the screen is \(size.width) by \(size.height)")

    if let bits = scenario.bits, let format = formats[bits] {
        let region = scenario.region
        guard region.x + region.width <= size.width, region.y + region.height <= size.height else {
            fail("the screen is too small for the region")
        }
        send([0, 0, 0, 0] + format)
        for (index, encodings) in scenario.steps.enumerated() {
            send([2, 0] + bigEndian(encodings.count, 2) + encodings.flatMap { bigEndian($0, 4) })
            var isCovered = false
            var requests = 0
            var count = 0
            while !isCovered {
                guard requests < 10 else { fail("ten requests, and the region was never sent whole") }
                send([3, 0] + bigEndian(region.x, 2) + bigEndian(region.y, 2) + bigEndian(region.width, 2) + bigEndian(region.height, 2))
                requests += 1
                var walk = Walk(bytes: untilQuiet(), pixelBytes: bits / 8, at: 0)
                while walk.at < walk.bytes.count {
                    if let rectangles = walk.message(), region.isCovered(by: rectangles) { isCovered = true }
                }
                count += walk.bytes.count
            }
            print("step \(index + 1), encoding \(encodings[0]): \(requests) requests, \(count) bytes")
        }
    }
    server.end()
}

// MARK: - verify

/// Finds the first and the last update whose Raw rectangles cover a region,
/// and compares their pixels. Different pixels mean that the picture moved,
/// and then a recording has no known answer and is thrown away.
///
/// The same pixels do not prove that nothing moved between the two: a
/// picture can come back to where it was. The answers between are in other
/// encodings, which this tool does not decode, so whoever replays the
/// recording compares each of them with the Raw one before it is kept.
func verify(_ arguments: [String]) {
    let options = Options(arguments, known: ["--region"], takesFile: true)
    let numbers = options.required("--region").split(separator: ",").compactMap { Int($0) }
    guard numbers.count == 4, numbers.allSatisfy({ $0 >= 0 }) else { usage() }
    let region = Region(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    let capture = Capture(path: options.file ?? "")
    let client = capture.stream(.client)

    // The handshake, with the client's answers from its own direction (rfb.md
    // 3.1).
    var walk = Walk(bytes: capture.stream(.server), pixelBytes: 0, at: 0)
    walk.skip(12)
    guard client.count >= 14 else { fail("there is no whole handshake in it") }
    let minor = Int(client[10]) - 48
    let type: Int
    var clientAt = 12
    if minor == 3 {
        type = walk.number(4)
    } else {
        walk.skip(walk.number(1))
        type = Int(client[12])
        clientAt = 13
    }
    guard type == 1 else { fail("there is a login of type \(type) in it, which verify does not read") }
    if minor == 8 { guard walk.number(4) == 0 else { fail("the server refused") } }
    walk.skip(20)
    walk.skip(walk.number(4))
    clientAt += 1
    guard client.count >= clientAt + 20, client[clientAt] == 0 else { fail("the client set no pixel format") }
    let format = Array(client[clientAt + 4..<clientAt + 20])
    let pixelBytes = Int(format[0]) / 8
    // The bits that are colour, as the pixel's bytes carry them (rfb.md 4.1).
    // The others can hold anything (4.4).
    var colour = 0
    for (most, shift) in [(4, 10), (6, 11), (8, 12)] {
        colour |= (Int(format[most]) * 256 + Int(format[most + 1])) << Int(format[shift])
    }
    let lowestFirst = (0..<pixelBytes).map { UInt8(truncatingIfNeeded: colour >> (8 * $0)) }
    let mask = format[2] == 0 ? lowestFirst : lowestFirst.reversed()

    walk = Walk(bytes: walk.bytes, pixelBytes: pixelBytes, at: walk.at)
    var answers: [(update: Int, pixels: [UInt8])] = []
    var updates = 0
    while walk.at < walk.bytes.count {
        guard let rectangles = walk.message() else { continue }
        updates += 1
        var seen: [Int: (count: Int, bytes: Int)] = [:]
        for one in rectangles {
            let before = seen[one.encoding] ?? (0, 0)
            seen[one.encoding] = (before.count + 1, before.bytes + one.data.count)
        }
        print("update \(updates): " + seen.sorted { $0.key > $1.key }
            .map { "encoding \($0.key), \($0.value.count) rectangles, \($0.value.bytes) bytes" }.joined(separator: "; "))
        let raw = rectangles.filter { $0.encoding == 0 }
        guard region.isCovered(by: raw) else { continue }
        var pixels = [UInt8](repeating: 0, count: region.width * region.height * pixelBytes)
        for one in raw where region.holds(one) {
            for (index, byte) in walk.bytes[one.data].enumerated() {
                let pixel = index / pixelBytes
                let place = (one.y - region.y + pixel / one.width) * region.width + one.x - region.x + pixel % one.width
                pixels[place * pixelBytes + index % pixelBytes] = byte & mask[index % pixelBytes]
            }
        }
        answers.append((updates, pixels))
    }
    guard answers.count >= 2, let first = answers.first, let last = answers.last else {
        fail("there are not two Raw answers that cover the region")
    }
    guard first.pixels == last.pixels else {
        print("different: the region moved between update \(first.update) and update \(last.update). Record it again")
        exit(1)
    }
    print("identical: updates \(first.update) and \(last.update) hold the same \(region.width * region.height) pixels. "
        + "Compare the answers between them with a decoder")
}

// MARK: - strings, dump, note, scrub

func strings(_ arguments: [String]) {
    let options = Options(arguments, known: [], takesFile: true)
    let capture = Capture(path: options.file ?? "")
    var found = 0
    for kind in [Kind.client, .server] {
        let bytes = capture.stream(kind)
        var start = 0
        for index in 0...bytes.count {
            if index < bytes.count, (0x20...0x7e).contains(bytes[index]) { continue }
            if index - start >= 6 {
                print("\(kind.name) \(start): \(String(decoding: bytes[start..<index], as: UTF8.self))")
                found += 1
            }
            start = index + 1
        }
    }
    print("\(found) runs of six or more printable bytes")
}

func dump(_ arguments: [String]) {
    let options = Options(arguments, known: [], takesFile: true)
    let capture = Capture(path: options.file ?? "")
    var offsets: [Kind: Int] = [:]
    for (index, record) in capture.records.enumerated() {
        let offset = offsets[record.kind, default: 0]
        print("record \(index): \(record.kind.name), \(record.delta) us later, \(record.bytes.count) bytes from \(offset)")
        for start in stride(from: 0, to: record.bytes.count, by: 32) {
            print("  " + hexText(record.bytes[start..<min(start + 32, record.bytes.count)]))
        }
        offsets[record.kind] = offset + record.bytes.count
    }
}

func note(_ arguments: [String]) {
    let options = Options(arguments, known: [], takesFile: true)
    let path = options.file ?? ""
    let capture = Capture(path: path)
    let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
    print("""
    # \(name)

    - Recorded: \(day), with `scripts/rfbcap.swift`.
    - Host: <kind and version, as its own log states it; never a name or an address>
    - Scenario: <version and login; pixel format; what was listed; what was asked for>
    - On the screen: <what it showed, and that it was generated>
    - Login in the stream: <none, or which, and that it was overwritten>
    - Replaced or cut: <nothing, or one line of `scrub` for each>
    - Seen in it: \(capture.stream(.client).count) bytes from the client, \(capture.stream(.server).count) from the server, \(capture.records.count) records. <what verify said>

    To record it again:

    ```sh
    swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file>
    swift scripts/rfbcap.swift drive --port <port> --scenario <name>
    ```

    size: \(capture.encoded.count)
    sha256: \(digest(capture.encoded))
    """)
}

/// Overwrites a stretch of one direction with as many bytes, or cuts the end
/// off. Nothing can be taken out of the middle or the beginning: a length
/// later in the stream would be wrong, and a zlib stream lasts as long as
/// its connection.
func scrub(_ arguments: [String]) {
    let options = Options(arguments, known: ["--replace", "--cut-after"], takesFile: true)
    let path = options.file ?? ""
    var capture = Capture(path: path)
    switch (options["--replace"], options["--cut-after"]) {
    case (let text?, nil):
        let parts = text.split(separator: ":").map(String.init)
        guard parts.count == 3 || parts.count == 4, let kind = [Kind.client, .server].first(where: { $0.name == parts[0] }),
              let offset = Int(parts[1]), let length = Int(parts[2]), offset >= 0, length > 0,
              offset + length <= capture.stream(kind).count else {
            fail("--replace wants <client|server>:<offset>:<length>[:<hex>] inside that direction's bytes")
        }
        var filler = [UInt8](repeating: 0x78, count: length)
        if parts.count == 4 {
            let digits = Array(parts[3])
            let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
            guard digits.count == 2 * length, bytes.count == length else { fail("the hex has to be exactly \(length) bytes") }
            filler = bytes
        }
        var at = 0
        for index in capture.records.indices where capture.records[index].kind == kind {
            for inner in capture.records[index].bytes.indices {
                if at >= offset, at < offset + length { capture.records[index].bytes[inner] = filler[at - offset] }
                at += 1
            }
        }
        capture.write(to: path)
        print("for the note: \(kind.name) bytes \(offset) to \(offset + length - 1) replaced by \(length) bytes"
            + (parts.count == 4 ? " given by hand: <why>" : " of `78`: <why>"))
    case (nil, let text?):
        guard let offset = Int(text), offset > 0, offset <= capture.stream(.server).count else {
            fail("--cut-after wants an offset inside the server's bytes")
        }
        var kept: [Record] = []
        var left = offset
        for var record in capture.records {
            if record.kind == .server {
                record.bytes = Array(record.bytes.prefix(left))
                left -= record.bytes.count
            }
            kept.append(record)
            if left == 0 { break }
        }
        capture.records = kept
        capture.write(to: path)
        print("for the note: cut after byte \(offset) of the server's: <why>")
    default:
        usage()
    }
    print("size: \(capture.encoded.count)")
    print("sha256: \(digest(capture.encoded))")
}

// MARK: - The command

var arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else { usage() }
let command = arguments.removeFirst()
switch command {
case "relay": relay(arguments)
case "drive": drive(arguments)
case "verify": verify(arguments)
case "strings": strings(arguments)
case "dump": dump(arguments)
case "scrub": scrub(arguments)
case "note": note(arguments)
default: usage()
}
