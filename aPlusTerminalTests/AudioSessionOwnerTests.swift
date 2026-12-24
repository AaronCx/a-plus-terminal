import AVFoundation
import AVKit
import XCTest
@testable import aPlusTerminal

/// Stands in for the system's audio session: writes every call down and
/// touches no audio.
@MainActor
final class FakeAudioSession: AudioSessionCalls {
    struct Refused: Error {}

    /// The calls since the last `take()`, one word each: `playback+mix`,
    /// `playback/default+mix` (with a mode), `on`, `off+notify`.
    private(set) var calls: [String] = []
    /// Calls that throw. They are written down all the same.
    var refused: Set<String> = []

    /// What was called since the last time, which is then forgotten.
    func take() -> [String] {
        defer { calls.removeAll() }
        return calls
    }

    func setCategory(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws {
        try note(Self.name(category) + Self.name(options))
    }

    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                     options: AVAudioSession.CategoryOptions) throws {
        try note(Self.name(category) + "/" + Self.name(mode) + Self.name(options))
    }

    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
        try note((active ? "on" : "off") + (options == .notifyOthersOnDeactivation ? "+notify" : ""))
    }

    func note(_ call: String) throws {
        calls.append(call)
        if refused.contains(call) { throw Refused() }
    }

    private static func name(_ category: AVAudioSession.Category) -> String {
        switch category {
        case .playback: "playback"
        case .record: "record"
        default: category.rawValue
        }
    }

    private static func name(_ mode: AVAudioSession.Mode) -> String {
        switch mode {
        case .default: "default"
        case .measurement: "measurement"
        default: mode.rawValue
        }
    }

    private static func name(_ options: AVAudioSession.CategoryOptions) -> String {
        switch options {
        case .mixWithOthers: "+mix"
        case .duckOthers: "+duck"
        default: "+\(options.rawValue)"
        }
    }
}

/// One audio session, several users. Alone, each gets the calls it made
/// itself before there was an owner (builds up to 83), one for one.
@MainActor
final class AudioSessionOwnerTests: XCTestCase {
    private lazy var session = FakeAudioSession()
    private lazy var owner = AudioSessionOwner(session: session)

    // MARK: Alone, as before

    func testThePopOutAloneMakesTheCallsItAlwaysMade() throws {
        // Armed: the category and nothing else, at every arming.
        try owner.armPopOut()
        try owner.armPopOut()
        XCTAssertEqual(session.take(), ["playback+mix", "playback+mix"])
        // willStart to didStop.
        try owner.activate(for: .popOut)
        XCTAssertEqual(session.take(), ["playback+mix", "on"])
        try owner.armPopOut()
        XCTAssertEqual(session.take(), ["playback+mix"], "armed anew while it is up")
        try owner.deactivate(for: .popOut)
        XCTAssertEqual(session.take(), ["off+notify"])
        // The master toggle: stopped by hand, and once more when AVKit says so.
        try owner.deactivate(for: .popOut)
        XCTAssertEqual(session.take(), ["off+notify"])
        owner.disarmPopOut()
        XCTAssertEqual(session.take(), [], "disarming never touched the session")
    }

    func testDictationAloneMakesTheCallsItAlwaysMade() throws {
        try owner.activate(for: .dictation)
        XCTAssertEqual(session.take(), ["record/measurement+duck", "on+notify"])
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["off+notify"])
        // The sheet stops the engine when it goes, after Insert has, and
        // also when it never started (no permission).
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["off+notify"])
    }

    func testARefusedCategoryIsNotActivatedAndTheUserIsTold() throws {
        session.refused = ["record/measurement+duck", "playback+mix"]
        XCTAssertThrowsError(try owner.activate(for: .dictation))
        XCTAssertEqual(session.take(), ["record/measurement+duck"])
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["off+notify"])
        XCTAssertThrowsError(try owner.armPopOut())
        XCTAssertThrowsError(try owner.activate(for: .popOut))
        XCTAssertEqual(session.take(), ["playback+mix", "playback+mix"])
    }

    /// One after the other is alone, too.
    func testAPopOutAfterDictationFindsNothingLeftOver() throws {
        try owner.activate(for: .dictation)
        try owner.deactivate(for: .dictation)
        _ = session.take()
        try owner.armPopOut()
        owner.disarmPopOut()
        try owner.activate(for: .dictation)
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["playback+mix", "record/measurement+duck", "on+notify", "off+notify"],
                       "a pop-out that is not armed any more gets nothing back")
    }

    /// The engine itself, at the moments AVKit tells it of: every place that
    /// touched the session before asks the owner now. Nothing is started.
    func testThePopOutEngineAsksWhereItTouchedTheSessionBefore() throws {
        try XCTSkipUnless(PiPEngine.isSupported, "arming does nothing without Picture in Picture")
        let engine = PiPEngine(audioSession: owner)
        let controller = AVPictureInPictureController(contentSource: .init(
            sampleBufferDisplayLayer: AVSampleBufferDisplayLayer(), playbackDelegate: engine))
        engine.arm(source: StillFrameSource(), autoStartOnAppSwitch: false)
        XCTAssertEqual(session.take(), ["playback+mix"])

        engine.pictureInPictureControllerWillStartPictureInPicture(controller)
        XCTAssertEqual(session.take(), ["playback+mix", "on"])
        engine.pictureInPictureControllerDidStartPictureInPicture(controller)
        engine.pictureInPictureControllerDidStopPictureInPicture(controller)
        XCTAssertEqual(session.take(), ["off+notify"])

        engine.pictureInPictureControllerWillStartPictureInPicture(controller)
        engine.pictureInPictureController(controller, failedToStartPictureInPictureWithError: FakeAudioSession.Refused())
        XCTAssertEqual(session.take(), ["playback+mix", "on", "off+notify"])

        // Turned off in Settings while it is up.
        engine.pictureInPictureControllerWillStartPictureInPicture(controller)
        engine.pictureInPictureControllerDidStartPictureInPicture(controller)
        _ = session.take()
        engine.invalidate()
        XCTAssertEqual(session.take(), ["off+notify"])

        // Neither a disarmed engine nor an invalidated one is owed its
        // category when dictation ends.
        engine.arm(source: StillFrameSource(), autoStartOnAppSwitch: false)
        engine.disarm()
        _ = session.take()
        try owner.activate(for: .dictation)
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["record/measurement+duck", "on+notify", "off+notify"])
        engine.invalidate()
    }

    // MARK: Two at a time

    func testDictationGivesALivePopOutItsSessionBack() throws {
        try owner.armPopOut()
        try owner.activate(for: .popOut)
        _ = session.take()
        try owner.activate(for: .dictation)
        XCTAssertEqual(session.take(), ["record/measurement+duck", "on+notify"])
        try owner.deactivate(for: .dictation)
        // Inactive once, or other apps' music stays ducked.
        XCTAssertEqual(session.take(), ["off+notify", "playback/default+mix", "on"])
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), [], "stopped twice: the pop-out keeps its session")
        try owner.deactivate(for: .popOut)
        XCTAssertEqual(session.take(), ["off+notify"])
    }

    func testDictationGivesAnArmedPopOutItsCategoryBack() throws {
        try owner.armPopOut()
        _ = session.take()
        try owner.activate(for: .dictation)
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["record/measurement+duck", "on+notify", "off+notify", "playback/default+mix"],
                       "a pop-out needs its category to be possible at all")
    }

    func testNothingAPopOutDoesReachesTheSessionWhileDictationRuns() throws {
        try owner.activate(for: .dictation)
        _ = session.take()
        try owner.armPopOut()
        try owner.activate(for: .popOut)
        try owner.deactivate(for: .popOut)
        try owner.activate(for: .popOut)
        XCTAssertEqual(session.take(), [], "dictation wins")
        try owner.deactivate(for: .dictation)
        XCTAssertEqual(session.take(), ["off+notify", "playback/default+mix", "on"], "and the pop-out gets it then")
    }

    func testAPopOutGetsItsSessionBackAlsoWhenDictationsEndIsRefused() throws {
        try owner.armPopOut()
        try owner.activate(for: .popOut)
        try owner.activate(for: .dictation)
        _ = session.take()
        session.refused = ["off+notify"]
        XCTAssertThrowsError(try owner.deactivate(for: .dictation))
        XCTAssertEqual(session.take(), ["off+notify", "playback/default+mix", "on"])
    }
}

/// A pop-out source with nothing to draw.
@MainActor
private final class StillFrameSource: PiPFrameSource {
    let preferredBufferSize = CGSize(width: 16, height: 16)
    var onInvalidate: (() -> Void)?
    var followSuspended = false
    let restoreSessionID: UUID? = nil
    func renderFrame(into pool: CVPixelBufferPool) -> CVPixelBuffer? { nil }
    func detach() {}
}
