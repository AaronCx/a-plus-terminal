import Foundation

/// An unsigned integer of a fixed number of 64-bit limbs, least significant
/// first: the arithmetic of the account login of a Mac (docs/protocol/rfb.md,
/// section 15), and no more than it needs.
///
/// What a login needs is to read a number from bytes, write one back,
/// compare, and raise a number to a power modulo an odd number. The power is
/// Montgomery's method with a fixed window of 4 bits (`Montgomery`). There is
/// no division anywhere: the one constant that would need it is reached by
/// doubling.
///
/// The number of limbs is the one the bytes were given in, leading zero
/// bytes included, so the work done with a value depends on its length and
/// not on its digits. Comparisons and `==` look at the value only.
///
/// A value can be secret. `wipe()` overwrites its limbs where they lie. A
/// copy of a value shares those limbs until one of the two is changed, and
/// a change makes a new copy and leaves the old limbs as they were. So
/// whoever holds a secret keeps exactly one copy, never assigns it to
/// another variable, and wipes it when done. A value never shows its digits:
/// not as a description, not to reflection.
///
/// It lives in PlusRFB and not in RemoteCore, which an app links into every
/// build, until the question of export compliance is answered. The later
/// Apple login extends it in place.
package struct BigUInt: Sendable {
    /// The longest value, in bytes, that `init?(bigEndian:)` takes: the
    /// largest key size of rfb.md 19, row 3.
    package static let maximumByteCount = 512

    /// Least significant first. Never empty.
    private(set) var limbs: [UInt64]

    init(limbs: [UInt64]) {
        self.limbs = limbs.isEmpty ? [0] : limbs
    }

    /// A value of one limb.
    init(_ value: UInt64) {
        limbs = [value]
    }

    /// The number the bytes spell, most significant byte first, in as many
    /// limbs as the bytes need, leading zero bytes counted. Nil above
    /// `maximumByteCount` bytes. No bytes is zero.
    package init?(bigEndian bytes: some Collection<UInt8>) {
        let count = bytes.count
        guard count <= Self.maximumByteCount else { return nil }
        var limbs = [UInt64](repeating: 0, count: max(1, (count + 7) / 8))
        // The weight of the next byte: its place counted from the right.
        var place = count - 1
        for byte in bytes {
            let shift = UInt64((place & 7) * 8)
            let value = UInt64(byte)
            limbs[place / 8] |= value << shift
            place -= 1
        }
        self.limbs = limbs
    }

    /// The value in exactly `count` bytes, most significant first, with zero
    /// bytes in front. Nil when it needs more.
    package func bigEndianBytes(count: Int) -> [UInt8]? {
        guard count >= 0, (bitWidth + 7) / 8 <= count else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        var place = 0
        let filled = min(count, limbs.count * 8)
        while place < filled {
            let shift = UInt64((place & 7) * 8)
            bytes[count - 1 - place] = UInt8(truncatingIfNeeded: limbs[place / 8] >> shift)
            place += 1
        }
        return bytes
    }

    package var isZero: Bool { limbs.allSatisfy { $0 == 0 } }

    package var isOdd: Bool { limbs[0] & 1 == 1 }

    /// The position of the highest bit that is set, plus one; 0 for zero.
    package var bitWidth: Int {
        var index = limbs.count - 1
        while index >= 0 {
            if limbs[index] != 0 { return index * 64 + (64 - limbs[index].leadingZeroBitCount) }
            index -= 1
        }
        return 0
    }

    /// The limb at `index`, or zero above the top.
    private func limb(_ index: Int) -> UInt64 {
        index < limbs.count ? limbs[index] : 0
    }

    package static func < (a: BigUInt, b: BigUInt) -> Bool {
        var index = max(a.limbs.count, b.limbs.count) - 1
        while index >= 0 {
            let left = a.limb(index)
            let right = b.limb(index)
            if left != right { return left < right }
            index -= 1
        }
        return false
    }

    /// This value less `small`, in as many limbs. Nil when it would go
    /// below zero.
    package func subtracting(_ small: UInt64) -> BigUInt? {
        var result = limbs
        var borrow = small
        var index = 0
        while index < result.count, borrow != 0 {
            let difference = result[index].subtractingReportingOverflow(borrow)
            result[index] = difference.partialValue
            borrow = difference.overflow ? 1 : 0
            index += 1
        }
        guard borrow == 0 else { return nil }
        return BigUInt(limbs: result)
    }

    /// Overwrites the limbs with zeros where they lie, with a call the
    /// compiler may not remove as a store nobody reads. The value is zero
    /// afterwards, in as many limbs as before.
    package mutating func wipe() {
        limbs.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress, raw.count > 0 { _ = memset_s(base, raw.count, 0, raw.count) }
        }
    }

    /// `base` to the power `exponent`, modulo `modulus`, in as many limbs as
    /// the modulus. Nil unless the modulus is odd and above 1 and the base is
    /// below it, and nil when `shouldStop` says so: it is asked once for
    /// every 4 bits of the exponent.
    ///
    /// The exponent is used at its full length, its leading zero limbs
    /// included, and every 4 bits of it cost the same work whatever they
    /// are: four squarings, one entry of the table read by reading all
    /// sixteen under a mask, one multiplication. The memory that held the
    /// table, the running power and the exponent is zeroed before it is
    /// given back, on every path. The code is written so that the same steps
    /// run whatever the exponent is; it is not claimed to run in constant
    /// time, because the language promises no such thing (rfb.md 15.4).
    package static func modPow(base: BigUInt, exponent: BigUInt, modulus: BigUInt,
                               shouldStop: () -> Bool) -> BigUInt? {
        guard modulus.isOdd, BigUInt(1) < modulus, base < modulus else { return nil }
        let n = modulus.limbs.count
        let k = exponent.limbs.count
        // One block for everything that is worked on: the table of sixteen
        // powers, the square of the radix, the running power, the number 1,
        // the entry picked from the table, the modulus, the scratch of a
        // multiplication and the exponent.
        let table = 0
        let radixSquared = 16 * n
        let power = radixSquared + n
        let one = power + n
        let picked = one + n
        let mod = picked + n
        let scratch = mod + n
        let exp = scratch + n + 2
        let total = exp + k
        let block = UnsafeMutablePointer<UInt64>.allocate(capacity: total)
        block.initialize(repeating: 0, count: total)
        defer {
            _ = memset_s(block, total * MemoryLayout<UInt64>.stride, 0, total * MemoryLayout<UInt64>.stride)
            block.deallocate()
        }

        modulus.limbs.withUnsafeBufferPointer { limbs in
            var index = 0
            while index < n { block[mod + index] = limbs[index]; index &+= 1 }
        }
        exponent.limbs.withUnsafeBufferPointer { limbs in
            var index = 0
            while index < k { block[exp + index] = limbs[index]; index &+= 1 }
        }
        // The base, in n limbs, waits in the place of the picked entry.
        base.limbs.withUnsafeBufferPointer { limbs in
            var index = 0
            while index < min(n, limbs.count) { block[picked + index] = limbs[index]; index &+= 1 }
        }
        block[one] = 1

        let m = UnsafePointer(block + mod)
        let m0inv = Montgomery.negativeInverse(of: block[mod])
        let t = block + scratch
        Montgomery.radixSquared(into: block + radixSquared, modulus: m, n: n, scratch: t)
        // Table entry 0 is 1 in Montgomery form, entry 1 the base, entry i
        // the base to the power i.
        Montgomery.multiply(block + table, UnsafePointer(block + radixSquared), UnsafePointer(block + one),
                            m, m0inv, n, t)
        Montgomery.multiply(block + table + n, UnsafePointer(block + picked), UnsafePointer(block + radixSquared),
                            m, m0inv, n, t)
        var entry = 2
        while entry < 16 {
            Montgomery.multiply(block + table + entry * n, UnsafePointer(block + table + (entry - 1) * n),
                                UnsafePointer(block + table + n), m, m0inv, n, t)
            entry &+= 1
        }

        // The running power starts at 1; each digit of the exponent, from
        // the top, raises it to the sixteenth and multiplies by the entry.
        let running = block + power
        var index = 0
        while index < n { running[index] = block[table + index]; index &+= 1 }
        var limbIndex = k - 1
        while limbIndex >= 0 {
            let word = block[exp + limbIndex]
            var shift: UInt64 = 60
            while true {
                if shouldStop() { return nil }
                var square = 0
                while square < 4 {
                    Montgomery.multiply(running, UnsafePointer(running), UnsafePointer(running), m, m0inv, n, t)
                    square &+= 1
                }
                let digit = (word >> shift) & 15
                Montgomery.pick(into: block + picked, from: UnsafePointer(block + table), digit: digit, n: n)
                Montgomery.multiply(running, UnsafePointer(running), UnsafePointer(block + picked), m, m0inv, n, t)
                if shift == 0 { break }
                shift &-= 4
            }
            limbIndex &-= 1
        }
        // Out of Montgomery form: one more multiplication, by 1.
        Montgomery.multiply(block + picked, UnsafePointer(running), UnsafePointer(block + one), m, m0inv, n, t)
        let result = [UInt64](unsafeUninitializedCapacity: n) { buffer, count in
            var index = 0
            while index < n { buffer[index] = block[picked + index]; index &+= 1 }
            count = n
        }
        return BigUInt(limbs: result)
    }
}

extension BigUInt: Equatable {
    /// Equal values, whatever their numbers of limbs.
    package static func == (a: BigUInt, b: BigUInt) -> Bool {
        !(a < b) && !(b < a)
    }
}

extension BigUInt: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    package var description: String { "BigUInt(\(limbs.count) limbs, <redacted>)" }
    package var debugDescription: String { description }
    package var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Montgomery multiplication on limbs in memory that the caller owns, and
/// the two constants it needs. Every value has `n` limbs, least significant
/// first; `m` is odd and the values are below it.
///
/// Written for speed in a build that is not optimised, where the package may
/// not turn the optimiser on (it would need an unsafe flag): `while` loops
/// with wrapping counters, pointers, and in the inner loops nothing but
/// wrapping arithmetic, shifts, `multipliedFullWidth` and the
/// `ReportingOverflow` calls.
enum Montgomery {
    /// -1 / m0 modulo 2^64, for an odd m0: five Newton steps, each of which
    /// doubles the bits that are right, from the three that m0 itself gets
    /// right (an odd number squared is 1 modulo 8).
    static func negativeInverse(of m0: UInt64) -> UInt64 {
        var inverse = m0
        var step = 0
        while step < 5 {
            inverse = inverse &* (2 &- m0 &* inverse)
            step &+= 1
        }
        return 0 &- inverse
    }

    /// r = a * b / R mod m, where R = 2^(64 n). `t` is scratch of n + 2
    /// limbs. `r` may be `a` or `b`: it is written only at the end.
    @inline(__always)
    static func multiply(_ r: UnsafeMutablePointer<UInt64>, _ a: UnsafePointer<UInt64>, _ b: UnsafePointer<UInt64>,
                         _ m: UnsafePointer<UInt64>, _ m0inv: UInt64, _ n: Int, _ t: UnsafeMutablePointer<UInt64>) {
        var j = 0
        while j < n &+ 2 { t[j] = 0; j &+= 1 }
        var i = 0
        while i < n {
            let bi = b[i]
            var carry: UInt64 = 0
            j = 0
            while j < n {
                // t += a * b[i]. Cannot overflow two limbs: a[j] * bi + t[j]
                // + carry is below 2^128.
                let p = a[j].multipliedFullWidth(by: bi)
                let s1 = p.low.addingReportingOverflow(t[j])
                let s2 = s1.partialValue.addingReportingOverflow(carry)
                t[j] = s2.partialValue
                carry = p.high &+ (s1.overflow ? 1 : 0) &+ (s2.overflow ? 1 : 0)
                j &+= 1
            }
            let top = t[n].addingReportingOverflow(carry)
            t[n] = top.partialValue
            t[n &+ 1] = top.overflow ? 1 : 0
            // q makes the lowest limb of t + q * m zero; then t moves down
            // by one limb.
            let q = t[0] &* m0inv
            let p0 = m[0].multipliedFullWidth(by: q)
            carry = p0.high &+ (p0.low.addingReportingOverflow(t[0]).overflow ? 1 : 0)
            j = 1
            while j < n {
                let p = m[j].multipliedFullWidth(by: q)
                let s1 = p.low.addingReportingOverflow(t[j])
                let s2 = s1.partialValue.addingReportingOverflow(carry)
                t[j &- 1] = s2.partialValue
                carry = p.high &+ (s1.overflow ? 1 : 0) &+ (s2.overflow ? 1 : 0)
                j &+= 1
            }
            let s3 = t[n].addingReportingOverflow(carry)
            t[n &- 1] = s3.partialValue
            t[n] = t[n &+ 1] &+ (s3.overflow ? 1 : 0)
            i &+= 1
        }
        // t is below 2 m. Subtract m once when t is not below it, by a mask
        // and not a branch.
        var borrow: UInt64 = 0
        j = 0
        while j < n {
            let d1 = t[j].subtractingReportingOverflow(m[j])
            let d2 = d1.partialValue.subtractingReportingOverflow(borrow)
            r[j] = d2.partialValue
            borrow = (d1.overflow ? 1 : 0) | (d2.overflow ? 1 : 0)
            j &+= 1
        }
        // All ones when t was below m: keep t.
        let keep = 0 &- ((t[n] ^ 1) & borrow)
        j = 0
        while j < n {
            r[j] = (r[j] & ~keep) | (t[j] & keep)
            j &+= 1
        }
    }

    /// R^2 mod m, R = 2^(64 n), into `r`: 1 doubled modulo m 128 n times,
    /// each doubling followed by a subtraction of m kept or not by a mask.
    /// `scratch` is n limbs.
    static func radixSquared(into r: UnsafeMutablePointer<UInt64>, modulus m: UnsafePointer<UInt64>, n: Int,
                             scratch: UnsafeMutablePointer<UInt64>) {
        var j = 0
        while j < n { r[j] = 0; j &+= 1 }
        r[0] = 1
        var round = 0
        let rounds = 128 &* n
        while round < rounds {
            // r = 2 r, with the bit that falls off the top kept apart.
            var carry: UInt64 = 0
            j = 0
            while j < n {
                let word = r[j]
                r[j] = (word << 1) | carry
                carry = word >> 63
                j &+= 1
            }
            // scratch = r - m; it is the answer when 2 r was at least m: when
            // a bit fell off the top, or when the subtraction did not borrow.
            var borrow: UInt64 = 0
            j = 0
            while j < n {
                let d1 = r[j].subtractingReportingOverflow(m[j])
                let d2 = d1.partialValue.subtractingReportingOverflow(borrow)
                scratch[j] = d2.partialValue
                borrow = (d1.overflow ? 1 : 0) | (d2.overflow ? 1 : 0)
                j &+= 1
            }
            let take = 0 &- (carry | (borrow ^ 1))
            j = 0
            while j < n {
                r[j] = (r[j] & ~take) | (scratch[j] & take)
                j &+= 1
            }
            round &+= 1
        }
    }

    /// Copies entry `digit` (0 to 15) of a table of sixteen values of n
    /// limbs into `r`, reading every entry and keeping one under a mask, so
    /// that which memory is read does not depend on the digit.
    static func pick(into r: UnsafeMutablePointer<UInt64>, from table: UnsafePointer<UInt64>, digit: UInt64, n: Int) {
        var j = 0
        while j < n { r[j] = 0; j &+= 1 }
        var entry: UInt64 = 0
        var offset = 0
        while entry < 16 {
            // All ones when entry == digit, else zero.
            let difference = entry ^ digit
            let mask = ((difference | (0 &- difference)) >> 63) &- 1
            j = 0
            while j < n {
                r[j] = r[j] | (table[offset &+ j] & mask)
                j &+= 1
            }
            entry &+= 1
            offset &+= n
        }
    }
}
