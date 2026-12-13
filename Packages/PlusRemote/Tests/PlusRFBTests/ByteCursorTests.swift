import Foundation
import XCTest
@testable import PlusRFB

/// The reader of the protocol's basic types (docs/protocol/rfb.md, section
/// 2.2): big-endian, and never past the end of what it was given.
final class ByteCursorTests: XCTestCase {
    func testTheBasicTypesAreBigEndian() throws {
        var cursor = ByteCursor(Data(hex("7f  01 02  0a 0b 0c 0d  ff ff ff 11")))
        XCTAssertEqual(cursor.remaining, 11)
        XCTAssertEqual(try cursor.u8(), 0x7f)
        XCTAssertEqual(try cursor.u16(), 0x0102)
        XCTAssertEqual(try cursor.u32(), 0x0a0b_0c0d)
        // rfb.md 2.2: -239 travels as ff ff ff 11.
        XCTAssertEqual(try cursor.s32(), -239)
        XCTAssertTrue(cursor.isAtEnd)
        XCTAssertEqual(cursor.consumed, 11)
        XCTAssertEqual(cursor.remaining, 0)
    }

    func testTheSignedNumbersOfTheNotes() throws {
        // The pseudo-encodings as sections 7 and 8 print them.
        let numbers: [(String, Int32)] = [
            ("00 00 00 00", 0), ("00 00 00 01", 1), ("00 00 00 05", 5), ("00 00 00 10", 16),
            ("ff ff ff 11", -239), ("ff ff ff 21", -223), ("ff ff ff 20", -224), ("ff ff ff 18", -232),
            ("80 00 00 00", Int32.min), ("7f ff ff ff", Int32.max),
        ]
        for (bytes, expected) in numbers {
            var cursor = ByteCursor(Data(hex(bytes)))
            XCTAssertEqual(try cursor.s32(), expected, bytes)
        }
    }

    func testServerInitOfTheNotesReadFieldByField() throws {
        // rfb.md 3.13: 800 by 600, the server's pixel format, a name of 12
        // bytes.
        var cursor = ByteCursor(Data(hex("""
            03 20 02 58
            20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00
            00 00 00 0c
            74 65 73 74 20 64 65 73 6b 74 6f 70
            """)))
        XCTAssertEqual(try cursor.u16(), 800)
        XCTAssertEqual(try cursor.u16(), 600)
        XCTAssertEqual(try RFBPixelFormat(reading: &cursor), .bits32)
        let length = try cursor.u32()
        XCTAssertEqual(length, 12)
        let name = try cursor.bytes(Int(length))
        XCTAssertEqual(String(decoding: name, as: UTF8.self), "test desktop")
        XCTAssertTrue(cursor.isAtEnd)
    }

    func testASliceThatDoesNotStartAtIndexZero() throws {
        let whole = Data(hex("aa bb cc  01 02  03 04 05 06  07  dd ee"))
        let slice = whole[3..<10]
        XCTAssertEqual(slice.startIndex, 3, "this test needs a slice whose first index is not zero")
        var cursor = ByteCursor(slice)
        XCTAssertEqual(cursor.remaining, 7)
        XCTAssertEqual(try cursor.u16(), 0x0102)
        XCTAssertEqual(try cursor.u32(), 0x0304_0506)
        XCTAssertEqual(try cursor.u8(), 0x07)
        XCTAssertTrue(cursor.isAtEnd)
        XCTAssertThrowsError(try cursor.u8(), "the bytes after the slice are not the cursor's")
    }

    func testBytesAreASliceOfTheSameStorageAndCanBeReadAgain() throws {
        var cursor = ByteCursor(Data(hex("00 01 02 03 04 05 06 07")))
        try cursor.skip(2)
        let middle = try cursor.bytes(4)
        XCTAssertEqual(Array(middle), [2, 3, 4, 5])
        XCTAssertEqual(cursor.remaining, 2)
        // The slice keeps the indices of the storage it came from, and a new
        // cursor reads it all the same.
        var inner = ByteCursor(middle)
        XCTAssertEqual(try inner.u32(), 0x0203_0405)
        XCTAssertTrue(inner.isAtEnd)
        XCTAssertEqual(try cursor.bytes(0).count, 0)
        XCTAssertEqual(try cursor.u16(), 0x0607)
    }

    func testAReadPastTheEndThrowsAndMovesNothing() throws {
        var cursor = ByteCursor(Data(hex("01 02 03")))
        XCTAssertThrowsError(try cursor.u32()) { error in
            XCTAssertEqual(error as? RFBFailure, .internalError)
        }
        XCTAssertEqual(cursor.consumed, 0, "a refused read consumes nothing")
        XCTAssertEqual(try cursor.u16(), 0x0102)
        XCTAssertThrowsError(try cursor.u16())
        XCTAssertThrowsError(try cursor.bytes(2))
        XCTAssertThrowsError(try cursor.skip(2))
        XCTAssertEqual(cursor.consumed, 2)
        XCTAssertEqual(try cursor.u8(), 0x03)
        XCTAssertThrowsError(try cursor.u8())
        XCTAssertThrowsError(try cursor.s32())
    }

    func testCountsThatNoBufferHasAreRefused() {
        var cursor = ByteCursor(Data(hex("01 02 03 04")))
        for count in [-1, Int.min, 5, Int.max] {
            XCTAssertThrowsError(try cursor.bytes(count), "\(count)")
            XCTAssertThrowsError(try cursor.skip(count), "\(count)")
        }
        XCTAssertEqual(cursor.consumed, 0)
    }

    func testAnEmptyBuffer() throws {
        var cursor = ByteCursor(Data())
        XCTAssertTrue(cursor.isAtEnd)
        XCTAssertEqual(cursor.remaining, 0)
        XCTAssertEqual(try cursor.bytes(0).count, 0)
        try cursor.skip(0)
        XCTAssertThrowsError(try cursor.u8())
    }

    func testRandomFieldsReadBackAsTheyWereWritten() throws {
        // Fields of random kinds and values are written big-endian by this
        // test, placed somewhere inside a larger buffer, and read back.
        enum Field: Equatable { case u8(UInt8), u16(UInt16), u32(UInt32), s32(Int32), bytes([UInt8]) }
        for seed: UInt64 in 1...200 {
            var generator = SplitMix64(seed: seed)
            var fields: [Field] = []
            var written: [UInt8] = []
            for _ in 0..<(1 + generator.below(24)) {
                switch generator.below(5) {
                case 0:
                    let value = UInt8(truncatingIfNeeded: generator.next())
                    fields.append(.u8(value)); written.append(value)
                case 1:
                    let value = UInt16(truncatingIfNeeded: generator.next())
                    fields.append(.u16(value)); written += [UInt8(value >> 8), UInt8(value & 0xff)]
                case 2:
                    let value = UInt32(truncatingIfNeeded: generator.next())
                    fields.append(.u32(value))
                    written += [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
                case 3:
                    let value = Int32(truncatingIfNeeded: generator.next())
                    fields.append(.s32(value))
                    let pattern = UInt32(bitPattern: value)
                    written += [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: pattern >> UInt32($0)) }
                default:
                    let bytes = (0..<generator.below(9)).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
                    fields.append(.bytes(bytes)); written += bytes
                }
            }
            let before = generator.below(7), after = generator.below(7)
            let padded = Data([UInt8](repeating: 0xee, count: before) + written + [UInt8](repeating: 0xee, count: after))
            var cursor = ByteCursor(padded[before..<(before + written.count)])
            for field in fields {
                switch field {
                case .u8(let value): XCTAssertEqual(try cursor.u8(), value, "seed \(seed)")
                case .u16(let value): XCTAssertEqual(try cursor.u16(), value, "seed \(seed)")
                case .u32(let value): XCTAssertEqual(try cursor.u32(), value, "seed \(seed)")
                case .s32(let value): XCTAssertEqual(try cursor.s32(), value, "seed \(seed)")
                case .bytes(let value): XCTAssertEqual(try Array(cursor.bytes(value.count)), value, "seed \(seed)")
                }
            }
            XCTAssertTrue(cursor.isAtEnd, "seed \(seed)")
            XCTAssertEqual(cursor.consumed, written.count, "seed \(seed)")
            XCTAssertThrowsError(try cursor.u8(), "seed \(seed)")
        }
    }

    func testTheGeneratorIsTheOneItSaysItIs() {
        // The first values for two seeds, computed apart from this code.
        var zero = SplitMix64(seed: 0)
        XCTAssertEqual(zero.next(), 0xe220_a839_7b1d_cdaf)
        XCTAssertEqual(zero.next(), 0x6e78_9e6a_a1b9_65f4)
        XCTAssertEqual(zero.next(), 0x06c4_5d18_8009_454f)
        var other = SplitMix64(seed: 0x1234_5678_9abc_def0)
        XCTAssertEqual(other.next(), 0x1619_22c6_45ce_50e8)
        XCTAssertEqual(other.next(), 0xad76_0caf_a169_7b60)
        var bounded = SplitMix64(seed: 7)
        for bound in [1, 2, 3, 10, 1_000] {
            for _ in 0..<50 {
                XCTAssertTrue((0..<bound).contains(bounded.below(bound)))
            }
        }
        XCTAssertEqual(bounded.below(0), 0)
        XCTAssertEqual(bounded.below(-3), 0)
    }
}
