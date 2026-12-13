/// The messages the client sends once ServerInit has arrived, as pure
/// functions from values to bytes (rfb.md 5).
///
/// Each function returns one whole message. Whoever sends it writes it in
/// one piece, so that messages from different parts of the client never
/// interleave (rfb.md 5.7). Every field has the width of its place on the
/// wire, so nothing here can be out of range or trap; clamping a position to
/// the framebuffer, and refusing a text that is too long, is the caller's
/// (rfb.md 5.5, 19 row 30).
///
/// The messages of the extensions (SetDesktopSize, the fence,
/// EnableContinuousUpdates) arrive with the code that may send them.
enum ClientMessage {
    /// SetPixelFormat (rfb.md 5.1): 20 bytes. Sent exactly once, before the
    /// first request.
    static func setPixelFormat(_ format: RFBPixelFormat) -> [UInt8] {
        [RFBNumbers.ClientMessageType.setPixelFormat, 0, 0, 0] + format.wireBytes
    }

    /// SetEncodings (rfb.md 5.2): 4 bytes and 4 more for each number, most
    /// preferred first. Nil for a list longer than the 16-bit count can say.
    static func setEncodings(_ encodings: [Int32]) -> [UInt8]? {
        guard let count = UInt16(exactly: encodings.count) else { return nil }
        var bytes: [UInt8] = [RFBNumbers.ClientMessageType.setEncodings, 0]
        bytes.reserveCapacity(RFBNumbers.MessageLength.setEncodingsHeader + 4 * encodings.count)
        append(count, to: &bytes)
        for encoding in encodings {
            // S32 is two's complement: -239 travels as ff ff ff 11.
            append(UInt32(bitPattern: encoding), to: &bytes)
        }
        return bytes
    }

    /// FramebufferUpdateRequest (rfb.md 5.3): 10 bytes. Not incremental: the
    /// client has lost the area and wants all of it. Incremental: it wants
    /// what changes, whenever that is.
    static func framebufferUpdateRequest(incremental: Bool, x: UInt16, y: UInt16,
                                         width: UInt16, height: UInt16) -> [UInt8] {
        var bytes: [UInt8] = [RFBNumbers.ClientMessageType.framebufferUpdateRequest, incremental ? 1 : 0]
        bytes.reserveCapacity(RFBNumbers.MessageLength.framebufferUpdateRequest)
        append(x, to: &bytes)
        append(y, to: &bytes)
        append(width, to: &bytes)
        append(height, to: &bytes)
        return bytes
    }

    /// KeyEvent (rfb.md 5.4): 8 bytes. One message per change of one key.
    static func keyEvent(keysym: UInt32, down: Bool) -> [UInt8] {
        var bytes: [UInt8] = [RFBNumbers.ClientMessageType.keyEvent, down ? 1 : 0, 0, 0]
        bytes.reserveCapacity(RFBNumbers.MessageLength.keyEvent)
        append(keysym, to: &bytes)
        return bytes
    }

    /// PointerEvent (rfb.md 5.5): 6 bytes. The mask is the whole button
    /// state after the event (`RFBNumbers.PointerMask`); the position is in
    /// framebuffer pixels.
    static func pointerEvent(mask: UInt8, x: UInt16, y: UInt16) -> [UInt8] {
        var bytes: [UInt8] = [RFBNumbers.ClientMessageType.pointerEvent, mask]
        bytes.reserveCapacity(RFBNumbers.MessageLength.pointerEvent)
        append(x, to: &bytes)
        append(y, to: &bytes)
        return bytes
    }

    /// ClientCutText (rfb.md 5.6): 8 bytes and the text. The text is already
    /// Latin-1, one byte a character, with a line feed alone at the end of
    /// each line. Nil for a text longer than the 32-bit length can say.
    static func clientCutText(latin1 text: [UInt8]) -> [UInt8]? {
        guard let length = UInt32(exactly: text.count) else { return nil }
        var bytes: [UInt8] = [RFBNumbers.ClientMessageType.clientCutText, 0, 0, 0]
        bytes.reserveCapacity(RFBNumbers.MessageLength.cutTextHeader + text.count)
        append(length, to: &bytes)
        bytes.append(contentsOf: text)
        return bytes
    }

    /// U16, most significant byte first (rfb.md 2.2).
    private static func append(_ value: UInt16, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }

    /// U32, most significant byte first (rfb.md 2.2).
    private static func append(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }
}
