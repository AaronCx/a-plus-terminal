@testable import PlusRFB

/// What the client wrote, message by message, from its first message after
/// ClientInit (docs/protocol/rfb.md, section 5): the update requests with
/// their fields, and the types of every other message.
struct ClientWrites {
    struct Request: Equatable, CustomStringConvertible {
        var incremental: Bool
        var x: Int
        var y: Int
        var width: Int
        var height: Int

        var description: String { "\(incremental ? "incremental" : "full") \(x),\(y) \(width)x\(height)" }
    }

    private(set) var requests: [Request] = []
    /// The type of each message, requests included, in order.
    private(set) var types: [UInt8] = []
    /// False when the bytes did not end at the end of a message, or held a
    /// type the client never sends.
    private(set) var isWhole = true

    /// - Parameter skip: the bytes of the handshake before the first
    ///   message.
    init(_ written: [UInt8], after skip: Int) {
        var at = skip
        func number(_ offset: Int, _ size: Int) -> Int {
            (0..<size).reduce(0) { $0 << 8 | Int(written[at + offset + $1]) }
        }
        while at < written.count {
            let type = written[at]
            let length: Int
            switch type {
            case RFBNumbers.ClientMessageType.setPixelFormat: length = RFBNumbers.MessageLength.setPixelFormat
            case RFBNumbers.ClientMessageType.setEncodings:
                let header = RFBNumbers.MessageLength.setEncodingsHeader
                guard at + header <= written.count else { isWhole = false; return }
                length = header + 4 * number(2, 2)
            case RFBNumbers.ClientMessageType.framebufferUpdateRequest:
                length = RFBNumbers.MessageLength.framebufferUpdateRequest
            case RFBNumbers.ClientMessageType.keyEvent: length = RFBNumbers.MessageLength.keyEvent
            case RFBNumbers.ClientMessageType.pointerEvent: length = RFBNumbers.MessageLength.pointerEvent
            case RFBNumbers.ClientMessageType.clientCutText:
                let header = RFBNumbers.MessageLength.cutTextHeader
                guard at + header <= written.count else { isWhole = false; return }
                length = header + number(4, 4)
            default:
                isWhole = false
                return
            }
            guard at + length <= written.count else { isWhole = false; return }
            if type == RFBNumbers.ClientMessageType.framebufferUpdateRequest {
                requests.append(Request(incremental: written[at + 1] != 0, x: number(2, 2), y: number(4, 2),
                                        width: number(6, 2), height: number(8, 2)))
            }
            types.append(type)
            at += length
        }
    }
}
