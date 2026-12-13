import XCTest

/// Bytes written the way docs/protocol/rfb.md writes them: pairs of
/// hexadecimal digits in the order they travel, with any white space
/// between them. A test's vectors are copied from the notes in that form,
/// so that they can be compared with the notes by eye.
func hex(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> [UInt8] {
    let digits = text.filter { !$0.isWhitespace }
    guard digits.count.isMultiple(of: 2) else {
        XCTFail("an odd number of hexadecimal digits: \(text)", file: file, line: line)
        return []
    }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(digits.count / 2)
    var index = digits.startIndex
    while index < digits.endIndex {
        let next = digits.index(index, offsetBy: 2)
        guard let byte = UInt8(digits[index..<next], radix: 16) else {
            XCTFail("not hexadecimal: \(digits[index..<next]) in \(text)", file: file, line: line)
            return []
        }
        bytes.append(byte)
        index = next
    }
    return bytes
}

/// The same bytes, written back as the notes write them.
func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { byte in
        let text = String(byte, radix: 16)
        return byte < 16 ? "0" + text : text
    }.joined(separator: " ")
}
