import Foundation

/// Clipboard text in the protocol's own messages (docs/protocol/rfb.md,
/// sections 5.6, 6.4 and 14.2): Latin-1, one byte a character, with a line
/// feed alone at the end of each line.
enum CutText {
    /// What stands for a character Latin-1 does not have.
    static let replacement = UInt8(ascii: "?")

    /// The bytes to send for `text`, or nil when they would be more than
    /// `limit` (rfb.md 19, row 30): a text that is too long is refused, not
    /// cut, because a clipboard that silently lost its end is worse than one
    /// that did not change.
    ///
    /// A carriage return, alone or before a line feed, becomes one line
    /// feed. A letter Latin-1 has is sent as it, also when the text spells
    /// it as a letter and a separate accent. Any other character becomes one
    /// question mark.
    static func latin1(_ text: String, limit: Int) -> [UInt8]? {
        var bytes: [UInt8] = []
        // A character is at least one byte of UTF-8, so a text whose UTF-8
        // fits needs no more room than that. The limit bounds the rest.
        bytes.reserveCapacity(min(text.utf8.count, max(0, limit)))
        // A pair of carriage return and line feed is one character of a
        // Swift string.
        for character in text {
            if let ascii = character.asciiValue {
                // The pair's own value is the line feed.
                bytes.append(ascii == 0x0d ? 0x0a : ascii)
            } else {
                bytes.append(latin1(character) ?? replacement)
            }
            guard bytes.count <= limit else { return nil }
        }
        return bytes
    }

    /// The one byte of a character outside ASCII, if Latin-1 has it.
    private static func latin1(_ character: Character) -> UInt8? {
        let scalars = character.unicodeScalars
        guard scalars.count > 1 else { return scalars.first.flatMap { UInt8(exactly: $0.value) } }
        // Several code points: a letter and its accent are one in their
        // composed form.
        let composed = String(character).precomposedStringWithCanonicalMapping.unicodeScalars
        guard let only = composed.first, composed.count == 1 else { return nil }
        return UInt8(exactly: only.value)
    }

    /// The text of a ServerCutText: every byte is the code point of the
    /// same number, so this cannot fail (rfb.md 6.4).
    static func text(_ bytes: UnsafeRawBufferPointer) -> String {
        // A byte from 128 up is two bytes of UTF-8; no other is more than
        // one. The bytes are at most what the reader keeps of a text.
        String(unsafeUninitializedCapacity: bytes.count * 2) { utf8 in
            var written = 0
            for byte in bytes {
                if byte < 0x80 {
                    utf8[written] = byte
                    written += 1
                } else {
                    utf8[written] = 0xc0 | byte >> 6
                    utf8[written + 1] = 0x80 | byte & 0x3f
                    written += 2
                }
            }
            return written
        }
    }
}
