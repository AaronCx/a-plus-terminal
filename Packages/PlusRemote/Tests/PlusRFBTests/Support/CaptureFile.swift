import Foundation

/// A recorded connection to a real server, as `scripts/rfbcap.swift` writes
/// one: the eight bytes `RFBCAP01`, then records of a kind, the microseconds
/// since the record before, a length (four bytes each, the most significant
/// first) and the bytes. What was recorded, and how, is in the note beside
/// the file.
///
/// The recordings are in this target's `Captures` folder and are copied
/// beside the tests as they are. Each was made once and is left alone.
struct CaptureFile {
    enum Kind: UInt8 {
        case client = 1
        case server = 2
        case clientClosed = 3
        case serverClosed = 4
    }

    struct Record {
        var kind: Kind
        var microseconds: Int
        var bytes: [UInt8]
    }

    /// What is wrong with a file that cannot be read.
    struct Damage: Error, Equatable {
        var reason: String
    }

    static let magic = Array("RFBCAP01".utf8)

    let name: String
    let records: [Record]

    /// One of the recordings of this target.
    static func named(_ name: String) throws -> CaptureFile {
        guard let url = Bundle.module.url(forResource: name, withExtension: "rfbcap", subdirectory: "Captures") else {
            throw Damage(reason: "there is no recording \(name)")
        }
        return try CaptureFile(name: name, bytes: [UInt8](Data(contentsOf: url)))
    }

    /// The names of all of them.
    static func all() throws -> [String] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "rfbcap", subdirectory: "Captures") ?? []
        return urls.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    init(name: String, bytes: [UInt8]) throws(Damage) {
        self.name = name
        guard bytes.count >= 8, Array(bytes[..<8]) == Self.magic else { throw Damage(reason: "it does not begin as a recording") }
        var records: [Record] = []
        var at = 8
        while at < bytes.count {
            guard bytes.count - at >= 9 else { throw Damage(reason: "a record's head is cut at \(at)") }
            guard let kind = Kind(rawValue: bytes[at]) else { throw Damage(reason: "kind \(bytes[at]) at \(at)") }
            let delta = bytes[at + 1..<at + 5].reduce(0) { $0 * 256 + Int($1) }
            let length = bytes[at + 5..<at + 9].reduce(0) { $0 * 256 + Int($1) }
            at += 9
            guard length <= bytes.count - at else { throw Damage(reason: "a record is cut at \(at)") }
            records.append(Record(kind: kind, microseconds: delta, bytes: Array(bytes[at..<at + length])))
            at += length
        }
        self.records = records
    }

    /// Everything the client wrote.
    var client: [UInt8] { records.filter { $0.kind == .client }.flatMap(\.bytes) }
    /// Everything the server wrote.
    var server: [UInt8] { records.filter { $0.kind == .server }.flatMap(\.bytes) }
    /// The pieces the server's bytes arrived in at the recorder.
    var serverPieces: [Int] { records.filter { $0.kind == .server }.map(\.bytes.count) }
}
