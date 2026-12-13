import Foundation
import Synchronization
import XCTest
@testable import PlusRFB

/// One input of a fuzz target. Everything about it follows from three
/// things: the target's name, the seed and the case's number. So the three,
/// written `target:seed:case`, are all that is needed to make it again.
final class FuzzCase {
    let target: String
    let seed: UInt64
    let number: Int

    /// Where the case draws everything from that is its own.
    var generator: SplitMix64
    /// The bytes the case came down to, for the message of a case that
    /// fails.
    var input: [UInt8] = []
    /// What the case is about, in a few words, for the same message.
    var about = ""
    /// What happened: the client took the input, or refused it. Counted, so
    /// that a target whose inputs are all of one kind is noticed.
    var wasAccepted: Bool?
    fileprivate(set) var failures: [String] = []

    /// Cases of one seed that follow each other share what they start from:
    /// so many cases, one starting point, each changed in its own way.
    static let casesForEachBase = 24

    init(target: String, seed: UInt64, number: Int) {
        self.target = target
        self.seed = seed
        self.number = number
        generator = Self.generator(target, seed, UInt64(number), salt: 0)
    }

    var name: String { "\(target):\(seed):\(number)" }
    /// Which starting point this case uses.
    var baseNumber: Int { number / Self.casesForEachBase }

    /// The generator for this case's starting point.
    func baseGenerator() -> SplitMix64 {
        Self.generator(target, seed, UInt64(baseNumber), salt: 0x0ba5_e000)
    }

    /// Records a property that does not hold. The case goes on, so that one
    /// run says everything that is wrong with it.
    func check(_ holds: Bool, _ message: @autoclosure () -> String) {
        if !holds { failures.append(message()) }
    }

    private static func generator(_ target: String, _ seed: UInt64, _ number: UInt64, salt: UInt64) -> SplitMix64 {
        // The target's name folded into a number, then each of the others
        // through the generator's own mixing.
        var folded: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in target.utf8 { folded = (folded ^ UInt64(byte)) &* 0x0100_0000_01b3 }
        var first = SplitMix64(seed: folded ^ salt)
        var second = SplitMix64(seed: first.next() ^ seed)
        return SplitMix64(seed: second.next() ^ number)
    }
}

/// How the fuzz tests were asked to run.
struct FuzzPlan: Sendable, Equatable {
    struct Single: Sendable, Equatable {
        var target: String
        var seed: UInt64
        var number: Int
    }

    /// Cases for each target, in place of the number a target has by
    /// itself.
    var cases: Int?
    /// Run this one case and no other.
    var only: Single?
    /// Set when a variable holds something that cannot be read. Nothing
    /// runs then: a mistyped number must not look like a long run.
    var mistake: String?

    static let fromEnvironment = FuzzPlan(ProcessInfo.processInfo.environment)

    init(_ environment: [String: String]) {
        if let text = environment["PLUSRFB_FUZZ_CASES"] {
            if let count = Int(text), count > 0 {
                cases = count
            } else {
                mistake = "PLUSRFB_FUZZ_CASES is '\(text)' and not a number of cases"
            }
        }
        if let text = environment["PLUSRFB_FUZZ_ONLY"] {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 3, !parts[0].isEmpty, let seed = UInt64(parts[1]), let number = Int(parts[2]), number >= 0 {
                only = Single(target: String(parts[0]), seed: seed, number: number)
            } else {
                mistake = "PLUSRFB_FUZZ_ONLY is '\(text)' and not <target>:<seed>:<case>"
            }
        }
    }
}

/// The file that says which case is running: it is written before a case
/// begins, so it is right whatever the case does to the process. A fault, a
/// trap or the watchdog leaves it behind; a run that ends well removes it.
final class FuzzCaseFile: Sendable {
    let path: String
    private let descriptor: Int32
    private static let length = 128

    init?(path: String) {
        let descriptor = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o600)
        guard descriptor >= 0 else { return nil }
        self.path = path
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    /// One line, always of the same length, written over the one before:
    /// one call of the system and no growing file.
    func write(_ name: String) {
        var line = Array(name.utf8.prefix(Self.length - 1))
        line += [UInt8](repeating: 0x20, count: Self.length - 1 - line.count) + [0x0a]
        _ = pwrite(descriptor, line, line.count, 0)
    }

    func remove() {
        unlink(path)
    }
}

/// Ends the run when a case does not: a parser that loops for ever on some
/// input would otherwise hold a test run until somebody looked, and say
/// nothing about the input.
///
/// A thread of its own looks a few times a second at what was begun last
/// and when.
final class FuzzWatchdog: Sendable {
    private struct State {
        var name: String?
        var begun: UInt64 = 0
        var isStopped = false
    }

    private let state = Mutex(State())
    private let limit: UInt64

    /// - Parameter expired: what to do about a case that ran out of time;
    ///   its name is passed. It is called once for such a case.
    init(seconds: Double, expired: @escaping @Sendable (String) -> Void) {
        limit = UInt64(seconds * 1_000_000_000)
        let pause = min(0.25, seconds / 4)
        let thread = Thread { [weak self] in
            while true {
                Thread.sleep(forTimeInterval: pause)
                guard let self else { return }
                let (late, stopped) = self.look()
                if stopped { return }
                if let late { expired(late) }
            }
        }
        thread.name = "fuzz watchdog"
        thread.start()
    }

    /// A case begins, and the one before it has ended.
    func begin(_ name: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        state.withLock { state in
            state.name = name
            state.begun = now
        }
    }

    /// No case is running.
    func end() {
        state.withLock { $0.name = nil }
    }

    func stop() {
        state.withLock { $0.isStopped = true }
    }

    private func look() -> (late: String?, stopped: Bool) {
        let now = DispatchTime.now().uptimeNanoseconds
        return state.withLock { state in
            guard !state.isStopped, let name = state.name, now > state.begun, now - state.begun > limit else {
                return (nil, state.isStopped)
            }
            state.name = nil
            return (name, false)
        }
    }
}

/// What every fuzz test is run by. No fuzzing engine: a fixed number of
/// cases from a fixed list of seeds, in this process, so that the same
/// inputs are tried on every machine and a failure can be had again.
///
/// Three variables of the environment change a run:
///
/// - `PLUSRFB_FUZZ_CASES=500000`: so many cases for each target (the
///   target that runs the whole client takes a hundredth of it, and the one
///   that changes recordings a fiftieth);
/// - `PLUSRFB_FUZZ_ONLY=<target>:<seed>:<case>`: that one case, with its
///   input printed. The other targets are skipped and say so;
/// - both reach a test in the simulator with `TEST_RUNNER_` in front.
class FuzzTestCase: XCTestCase {
    static let seeds: [UInt64] = [1, 2, 3, 4]
    /// A case that takes this long will never end.
    static let secondsForOneCase = 10.0

    /// A tenth of the cases in the simulator: what can differ there is the
    /// system's libraries, not the parsers.
    private static var share: Double {
        #if targetEnvironment(simulator)
        return 0.1
        #else
        return 1
        #endif
    }

    private static let file = FuzzCaseFile(path: FileManager.default.temporaryDirectory
        .appendingPathComponent("plusrfb-fuzz-\(ProcessInfo.processInfo.processIdentifier).txt").path)

    private static let watchdog = FuzzWatchdog(seconds: secondsForOneCase) { name in
        say("case \(name) has not ended after \(secondsForOneCase) seconds. Run it again with PLUSRFB_FUZZ_ONLY=\(name)")
        abort()
    }

    override class func setUp() {
        super.setUp()
        // After a fault or a trap nothing in this process can say where it
        // was. The file does.
        if let file { say("the case that is running is named in \(file.path)") }
    }

    /// A line of the run's own account. To standard error, which holds
    /// nothing back: what is printed the ordinary way waits in a buffer, and
    /// a crash takes it along.
    private static func say(_ line: String) {
        FileHandle.standardError.write(Data("fuzz: \(line)\n".utf8))
    }

    override class func tearDown() {
        watchdog.end()
        file?.remove()
        super.tearDown()
    }

    /// Runs `body` for every case of one target.
    ///
    /// - Parameters:
    ///   - cases: how many in an ordinary run on a Mac, over all seeds.
    ///   - weight: how many of the cases asked for by the environment this
    ///     target takes.
    ///   - bothOutcomes: whether the client must have taken some of the
    ///     inputs and refused others. A target that has only one outcome no
    ///     longer tests what it was written for.
    func fuzz(_ target: String, cases: Int, weight: Double = 1, bothOutcomes: Bool = true,
              file: StaticString = #filePath, line: UInt = #line, _ body: (FuzzCase) throws -> Void) rethrows {
        let plan = FuzzPlan.fromEnvironment
        if let mistake = plan.mistake {
            XCTFail(mistake, file: file, line: line)
            return
        }
        guard let caseFile = Self.file else {
            XCTFail("the file that names the running case could not be made", file: file, line: line)
            return
        }
        if let only = plan.only {
            guard only.target == target else { return }
            let one = FuzzCase(target: target, seed: only.seed, number: only.number)
            try run(one, caseFile, body)
            Self.say("case \(one.name): \(one.about), \(Self.outcome(one)); \(one.input.count) bytes: \(hexString(one.input))")
            report(one, file: file, line: line)
            return
        }
        let wanted = plan.cases.map { Double($0) * weight } ?? Double(cases) * Self.share
        let forEachSeed = max(1, Int((wanted / Double(Self.seeds.count)).rounded(.up)))
        let begun = DispatchTime.now().uptimeNanoseconds
        var accepted = 0
        var refused = 0
        var failed = 0
        var slowest: (name: String, nanoseconds: UInt64) = ("none", 0)
        for seed in Self.seeds {
            for number in 0..<forEachSeed {
                let one = FuzzCase(target: target, seed: seed, number: number)
                let started = DispatchTime.now().uptimeNanoseconds
                try autoreleasepool { try run(one, caseFile, body) }
                let took = DispatchTime.now().uptimeNanoseconds - started
                if took > slowest.nanoseconds { slowest = (one.name, took) }
                switch one.wasAccepted {
                case true?: accepted += 1
                case false?: refused += 1
                case nil: break
                }
                if !one.failures.isEmpty {
                    failed += 1
                    report(one, file: file, line: line)
                    // The same fault shows in many cases. A few say enough.
                    if failed == 3 {
                        Self.say("\(target): stopped after \(failed) failed cases")
                        return
                    }
                }
            }
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - begun) / 1_000_000_000
        let total = forEachSeed * Self.seeds.count
        Self.say("\(target): \(total) cases, seeds \(Self.seeds.map(String.init).joined(separator: " ")), "
            + "\(accepted) accepted, \(refused) refused, \(failed) failed, \(String(format: "%.2f", seconds)) s, "
            + "the slowest \(slowest.name) with \(slowest.nanoseconds / 1_000_000) ms")
        if bothOutcomes, total >= 200 {
            XCTAssertGreaterThan(accepted, total / 50, "\(target): hardly any input was accepted", file: file, line: line)
            XCTAssertGreaterThan(refused, total / 50, "\(target): hardly any input was refused", file: file, line: line)
        }
    }

    /// A test whose targets are not the one the environment names is
    /// skipped, and says so.
    func skipUnlessNamed(_ targets: [String]) throws {
        guard let only = FuzzPlan.fromEnvironment.only, !targets.contains(only.target) else { return }
        throw XCTSkip("PLUSRFB_FUZZ_ONLY names the target \(only.target)")
    }

    private func run(_ one: FuzzCase, _ caseFile: FuzzCaseFile, _ body: (FuzzCase) throws -> Void) rethrows {
        caseFile.write(one.name)
        Self.watchdog.begin(one.name)
        defer { Self.watchdog.end() }
        try body(one)
    }

    private func report(_ one: FuzzCase, file: StaticString, line: UInt) {
        for failure in one.failures {
            XCTFail("\(one.name) (\(one.about)): \(failure). PLUSRFB_FUZZ_ONLY=\(one.name) runs it again and prints its "
                + "\(one.input.count) bytes", file: file, line: line)
        }
    }

    private static func outcome(_ one: FuzzCase) -> String {
        guard let accepted = one.wasAccepted else { return "no outcome" }
        return accepted ? "accepted" : "refused"
    }
}

/// Keeps the starting point of the cases that share one, so that it is made
/// once for all of them.
final class FuzzBases<Base> {
    private var key: (seed: UInt64, number: Int)?
    private var kept: Base?

    func base(for one: FuzzCase, _ make: (inout SplitMix64) -> Base) -> Base {
        if let kept, let key, key == (one.seed, one.baseNumber) { return kept }
        var generator = one.baseGenerator()
        let made = make(&generator)
        kept = made
        key = (one.seed, one.baseNumber)
        return made
    }
}
