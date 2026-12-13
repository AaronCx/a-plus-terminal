import Foundation

/// Reads the protocol's basic types from bytes that are already here, one
/// after another, and never past their end (rfb.md 2.2).
///
/// Every integer of the protocol that is not a pixel is big-endian. A read
/// that would pass the end throws and moves nothing. The caller decides how
/// many bytes a field needs and waits for them before it reads, so a throw
/// here means two parts of the client disagreed about a length: it is
/// `RFBFailure.internalError`, never a crash.
///
/// The bytes may be a slice of a larger `Data`: nothing here assumes that a
/// slice starts at index zero.
struct ByteCursor {
    private let data: Data
    private var position: Data.Index

    init(_ data: Data) {
        self.data = data
        self.position = data.startIndex
    }

    /// Bytes not yet read.
    var remaining: Int { data.endIndex - position }

    /// Bytes read so far.
    var consumed: Int { position - data.startIndex }

    var isAtEnd: Bool { position == data.endIndex }

    /// U8.
    mutating func u8() throws(RFBFailure) -> UInt8 {
        try need(1)
        let value = data[position]
        position += 1
        return value
    }

    /// U16, most significant byte first.
    mutating func u16() throws(RFBFailure) -> UInt16 {
        try need(2)
        let value = UInt16(data[position]) << 8 | UInt16(data[position + 1])
        position += 2
        return value
    }

    /// U32, most significant byte first.
    mutating func u32() throws(RFBFailure) -> UInt32 {
        try need(4)
        var value: UInt32 = 0
        for offset in 0..<4 {
            value = value << 8 | UInt32(data[position + offset])
        }
        position += 4
        return value
    }

    /// S32, most significant byte first, two's complement: -239 travels as
    /// `ff ff ff 11`.
    mutating func s32() throws(RFBFailure) -> Int32 {
        Int32(bitPattern: try u32())
    }

    /// The next `count` bytes, as a slice of the same storage: nothing is
    /// copied.
    mutating func bytes(_ count: Int) throws(RFBFailure) -> Data {
        try need(count)
        let end = position + count
        let slice = data[position..<end]
        position = end
        return slice
    }

    /// Passes over `count` bytes: padding, which is never examined.
    mutating func skip(_ count: Int) throws(RFBFailure) {
        try need(count)
        position += count
    }

    /// `count` is compared with what is left before anything is added to an
    /// index, so no sum here can overflow.
    private func need(_ count: Int) throws(RFBFailure) {
        guard count >= 0, count <= remaining else { throw .internalError }
    }
}
