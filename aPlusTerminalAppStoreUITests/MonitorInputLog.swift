import XCTest

// Compiled into BOTH UI test targets (project.yml): the Monitor's input is the
// same in the beta app and in the App Store candidate, and the tests of both
// read it the same way.

/// What the Monitor's Debug probe reports while the recording backend is in
/// use (`APLUSTERMINAL_TEST_VNC_RECORDER=1`): the accessibility value of the
/// one-point element `monitor.inputLog`. It is the probe's fields
/// (`name=value`, separated by spaces), a bar, and one word for every call
/// the backend received, in order: `K+ffe1` and `K-ffe1` (a key down and up,
/// the keysym in hexadecimal), `P640,400,1` (the pointer's position and the
/// buttons that are down, as their bits) and `S640,400,0,1` (the wheel:
/// position, then the horizontal and the vertical steps).
struct MonitorInputLog: Equatable {
    static let identifier = "monitor.inputLog"

    var fields: [String: String] = [:]
    var words: [String] = []

    init(value: String) {
        let halves = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        for field in (halves.first ?? "").split(separator: " ") {
            let pair = field.split(separator: "=", maxSplits: 1)
            if pair.count == 2 {
                fields[String(pair[0])] = String(pair[1])
            }
        }
        if halves.count == 2 {
            words = halves[1].split(separator: " ").map(String.init)
        }
    }

    /// The probe as it reads now. Nil when the Monitor is not on screen, or
    /// the launch did not ask for the recording backend.
    static func read(from app: XCUIApplication) -> MonitorInputLog? {
        let probe = app.descendants(matching: .any)[identifier].firstMatch
        guard probe.exists, let value = probe.value as? String else { return nil }
        return MonitorInputLog(value: value)
    }

    /// "visible" or "resting".
    var pill: String? { fields["pill"] }

    /// How many connections the app started this launch.
    var connections: Int? { fields["connections"].flatMap { Int($0) } }

    // MARK: - Words

    struct Key: Equatable {
        var keysym: UInt32
        var down: Bool
    }

    struct Pointer: Equatable {
        var x: Int
        var y: Int
        /// Bit 1 is the left button, 2 the middle one, 4 the right one.
        var buttons: Int
    }

    var keys: [Key] {
        words.compactMap { word in
            guard word.hasPrefix("K+") || word.hasPrefix("K-"),
                  let keysym = UInt32(word.dropFirst(2), radix: 16) else { return nil }
            return Key(keysym: keysym, down: word.hasPrefix("K+"))
        }
    }

    var pointers: [Pointer] {
        words.compactMap { word in
            guard word.hasPrefix("P") else { return nil }
            let numbers = word.dropFirst().split(separator: ",").compactMap { Int($0) }
            guard numbers.count == 3 else { return nil }
            return Pointer(x: numbers[0], y: numbers[1], buttons: numbers[2])
        }
    }

    /// The keysyms that went down and have not come up, in the order they
    /// went down. Empty is what every test wants to see at its end.
    var keysLeftDown: [UInt32] {
        var down: [UInt32] = []
        for key in keys {
            if key.down {
                down.append(key.keysym)
            } else if let index = down.lastIndex(of: key.keysym) {
                down.remove(at: index)
            }
        }
        return down
    }

    // MARK: - What was typed

    /// The text the key events type on a host with a US keyboard, whatever
    /// way it was sent: every character key that goes down types its
    /// character, or the other half of its US pair while a Shift is down.
    /// Return is a line feed and Tab a tab; every other key types nothing.
    var typedText: String {
        var text = ""
        var shifts: Set<UInt32> = []
        for key in keys {
            if Self.shiftKeysyms.contains(key.keysym) {
                if key.down { shifts.insert(key.keysym) } else { shifts.remove(key.keysym) }
                continue
            }
            guard key.down, let character = Self.character(for: key.keysym) else { continue }
            if !shifts.isEmpty, let shifted = Self.shiftedByPlain[character] {
                text.append(shifted)
            } else {
                text.append(character)
            }
        }
        return text
    }

    private static let shiftKeysyms: Set<UInt32> = [0xFFE1, 0xFFE2]

    /// The character a keysym stands for: itself for printable ASCII and for
    /// U+00A0 to U+00FF, and the scalar after 0x01000000 for the rest.
    private static func character(for keysym: UInt32) -> Character? {
        switch keysym {
        case 0x20...0x7E, 0xA0...0xFF:
            return Unicode.Scalar(keysym).map(Character.init)
        case 0x0100_0000...0x0110_FFFF:
            return Unicode.Scalar(keysym - 0x0100_0000).map(Character.init)
        case 0xFF0D:
            return "\n"
        case 0xFF09:
            return "\t"
        default:
            return nil
        }
    }

    /// The US keyboard's pairs: what each key types plain and with Shift.
    private static let shiftedByPlain: [Character: Character] = {
        var pairs: [Character: Character] = [:]
        for (plain, shifted) in zip("abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ") {
            pairs[plain] = shifted
        }
        for (plain, shifted) in zip("`1234567890-=[]\\;',./", "~!@#$%^&*()_+{}|:\"<>?") {
            pairs[plain] = shifted
        }
        return pairs
    }()
}
