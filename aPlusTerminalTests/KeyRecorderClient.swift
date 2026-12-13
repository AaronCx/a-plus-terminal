import Foundation

/// A client of the key recorder's control port: the `keys` role of the VNC
/// test server under `scripts/vnc-perf` (its README describes the commands).
/// One command per connection, answered with one JSON object per line, the
/// last of which has "ok". A blocking socket to this machine's loopback and
/// nothing else: the recorder is our own test server in a container, and the
/// simulator shares the Mac's network.
///
/// Compiled into the unit test bundle and the UI test bundle (one source
/// path in `project.yml`), so it names nothing of the app.
struct KeyRecorderClient {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The control port on 127.0.0.1.
    let port: Int
    /// Seconds one read or one write may take.
    var timeout = 5

    /// Sends one command line and returns the objects of the reply. Throws
    /// when the recorder does not answer, or answers with "ok": false.
    @discardableResult
    func send(_ command: String) throws -> [[String: Any]] {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw failure("no socket", command) }
        defer { close(descriptor) }
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        let limitSize = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, limitSize)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, limitSize)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(clamping: port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { throw failure("the control port does not answer", command) }

        let line = Array((command + "\n").utf8)
        guard Darwin.send(descriptor, line, line.count, 0) == line.count else { throw failure("not sent", command) }

        // The recorder closes the connection when its reply is complete.
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = recv(descriptor, &buffer, buffer.count, 0)
            guard count >= 0 else { throw failure("the reply stopped", command) }
            if count == 0 { break }
            reply.append(contentsOf: buffer[0..<count])
        }
        let objects = try reply.split(separator: UInt8(ascii: "\n")).map { line -> [String: Any] in
            guard let object = try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                throw failure("a reply line is not a JSON object", command)
            }
            return object
        }
        guard let last = objects.last, last["ok"] as? Bool == true else {
            throw failure(objects.last?["error"] as? String ?? "no answer", command)
        }
        return objects
    }

    private func failure(_ what: String, _ command: String) -> Failure {
        let word = command.split(separator: " ").first.map(String.init) ?? command
        return Failure(description: "key recorder on 127.0.0.1:\(port), \(word): \(what) (errno \(errno))")
    }
}
