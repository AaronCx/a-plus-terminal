import Foundation
import RemoteCore
import Synchronization
import XCTest
@testable import PlusRFB

/// Pixel memory for a decoder under test, between two pages that cannot be
/// touched and filled with a pattern.
///
/// A store outside the memory ends the test run at once with a fault, which
/// names the test. A store inside the memory but outside the rectangle it
/// belonged to is found afterwards, by comparing with the pattern. And
/// because no word of the pattern has 255 in its fourth byte while every
/// store of a decoder must have, the pattern also shows which pixels a
/// decoder stored, and whether it stored each as it should.
///
/// Pixels seldom fill whole pages, so only one end of them can lie against
/// its guard page. `atStart` chooses the first pixel; otherwise it is the
/// last. A test that wants both runs twice.
final class GuardedCanvas {
    let width: Int
    let height: Int
    let framebuffer: RFBFramebuffer
    /// What every pixel held before the decoder under test ran.
    private(set) var baseline: [UInt32]

    /// - Parameter patterned: false leaves the memory as a new framebuffer
    ///   has it, opaque black.
    init?(width: Int, height: Int, atStart: Bool = false, patterned: Bool = true, seed: UInt64 = 0x0a11_0ca7) {
        guard let framebuffer = RFBFramebuffer(plainSize: RemotePixelSize(width: width, height: height),
                                               guarded: true, atStart: atStart) else { return nil }
        self.width = width
        self.height = height
        self.framebuffer = framebuffer
        baseline = []
        if patterned { write(Self.pattern(width * height, seed: seed)) }
        baseline = pixels()
    }

    /// The longest pattern made so far, with its seed. Every shorter one
    /// with that seed is its beginning, so thousands of canvases cost one
    /// pattern.
    private static let longest = Mutex<(seed: UInt64, words: [UInt32])>((0, []))

    private static func pattern(_ count: Int, seed: UInt64) -> [UInt32] {
        longest.withLock { longest in
            if longest.seed != seed || longest.words.count < count {
                var generator = SplitMix64(seed: seed)
                var words: [UInt32] = []
                words.reserveCapacity(count)
                for _ in 0..<count {
                    let drawn = UInt32(truncatingIfNeeded: generator.next())
                    // A fourth byte from 0x40 to 0x7f: never 255, never 0.
                    words.append((drawn & 0x00ff_ffff) | (0x40 + ((drawn >> 24) & 0x3f)) << 24)
                }
                longest = (seed, words)
            }
            return Array(longest.words[..<count])
        }
    }

    /// Every pixel as it is now, row by row.
    func pixels() -> [UInt32] {
        framebuffer.withReadAccess { base in
            Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt32.self), count: width * height))
        }
    }

    func pixel(_ x: Int, _ y: Int) -> UInt32 {
        pixels()[y * width + x]
    }

    /// Takes what the memory holds now for what was there before the
    /// decoder under test ran: for a test that paints a picture first.
    func rebase() {
        baseline = pixels()
    }

    /// Stores words as they are, the fourth byte too. Only a test does
    /// this.
    func write(_ words: [UInt32]) {
        guard words.count == width * height,
              let canvas = try? framebuffer.canvas(for: PixelRect(x: 0, y: 0, width: width, height: height)) else {
            XCTFail("the guarded canvas could not be written")
            return
        }
        words.withUnsafeBufferPointer { source in
            for y in 0..<height {
                guard let row = try? canvas.row(y), let from = source.baseAddress else {
                    XCTFail("row \(y) of the guarded canvas could not be written")
                    return
                }
                row.update(from: from + y * width, count: width)
            }
        }
        framebuffer.endWriting()
    }

    /// The address just before the first pixel and the address just after
    /// the last. One of the two lies in a guard page.
    func edges() -> (before: UnsafeRawPointer, after: UnsafeRawPointer) {
        framebuffer.withReadAccess { base in (base - 1, base + width * height * 4) }
    }

    // MARK: Checks

    /// docs/protocol/rfb.md, section 4.4: every pixel a decoder stored has
    /// 255 in its fourth byte. A pixel that still holds what was there
    /// before was not stored.
    func assertStoredPixelsAreOpaque(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let now = pixels()
        var wrong = 0
        var first = ""
        for index in 0..<now.count where now[index] != baseline[index] && now[index] >> 24 != 0xff {
            if wrong == 0 { first = "\(index % width),\(index / width) holds \(String(now[index], radix: 16))" }
            wrong += 1
        }
        XCTAssertEqual(wrong, 0, "pixels stored without 255 in the fourth byte; the first: \(first) \(message)",
                       file: file, line: line)
    }

    /// Whether no pixel outside every one of `rectangles` has changed. The
    /// same question as `assertUnchanged` asks, answered by comparing whole
    /// rows of memory: for a caller that asks it many thousand times.
    func isUnchanged(outside rectangles: [PixelRect]) -> Bool {
        var now = pixels()
        // With the old pixels put back inside the rectangles, nothing may
        // differ anywhere.
        for rect in rectangles where rect.width > 0 && rect.isInside(width: width, height: height) {
            now.withUnsafeMutableBufferPointer { target in
                baseline.withUnsafeBufferPointer { source in
                    guard let target = target.baseAddress, let source = source.baseAddress else { return }
                    for y in rect.y..<(rect.y + rect.height) {
                        let at = y * width + rect.x
                        (target + at).update(from: source + at, count: rect.width)
                    }
                }
            }
        }
        return Self.areSame(now, baseline)
    }

    /// Whether two pictures hold the same words, compared as memory.
    static func areSame(_ one: [UInt32], _ other: [UInt32]) -> Bool {
        guard one.count == other.count else { return false }
        return one.withUnsafeBytes { one in
            other.withUnsafeBytes { other in
                guard let first = one.baseAddress, let second = other.baseAddress else { return true }
                return memcmp(first, second, one.count) == 0
            }
        }
    }

    /// No pixel outside every one of `rectangles` has changed.
    func assertUnchanged(outside rectangles: [PixelRect], _ message: String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
        let now = pixels()
        var allowed = [Bool](repeating: false, count: now.count)
        for rect in rectangles where rect.isInside(width: width, height: height) {
            for y in rect.y..<(rect.y + rect.height) {
                for x in rect.x..<(rect.x + rect.width) { allowed[y * width + x] = true }
            }
        }
        var wrong = 0
        var first = ""
        for index in 0..<now.count where !allowed[index] && now[index] != baseline[index] {
            if wrong == 0 { first = "\(index % width),\(index / width)" }
            wrong += 1
        }
        XCTAssertEqual(wrong, 0, "pixels changed outside every rectangle; the first: \(first) \(message)",
                       file: file, line: line)
    }
}
