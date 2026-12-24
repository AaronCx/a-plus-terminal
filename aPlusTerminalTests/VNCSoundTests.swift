import AVFoundation
import AVKit
import CoreAudio
import RemoteCore
import XCTest
@testable import aPlusTerminal

// The host's sound, from the switch to the buffer the audio thread reads.
// Nothing here makes a sound: the output is a stand-in that starts no engine,
// and the audio session is one that writes its calls down.

/// Stands in for the engine: writes its starts and stops into the same list
/// as the audio session's calls, because their order is what matters.
@MainActor
private final class FakeSoundOutput: VNCSoundOutput {
    var onDeviceChange: (() -> Void)?
    private let session: FakeAudioSession
    private(set) var buffer: RemoteSoundBuffer?

    init(session: FakeAudioSession) {
        self.session = session
    }

    func start(_ buffer: RemoteSoundBuffer) throws {
        self.buffer = buffer
        try session.note("start")
    }

    func stop() {
        buffer = nil
        try? session.note("stop")
    }
}

/// A switch with nothing behind it.
@MainActor
private final class FakeSoundSource: VNCSoundSource {
    var isOn = true
    func playerLetGoOfSound() { isOn = false }
}

/// A player on stand-ins, and the notifications the system would post.
@MainActor
private final class SoundRig {
    let session = FakeAudioSession()
    let owner: AudioSessionOwner
    let output: FakeSoundOutput
    let center = NotificationCenter()
    let clock = TestInputClock()
    let player: VNCSoundPlayer
    /// What starting anew asks of the session, and the start.
    static let starts = ["playback/default+mix", "on", "start"]
    static let ends = ["stop", "off+notify"]

    init() {
        owner = AudioSessionOwner(session: session)
        output = FakeSoundOutput(session: session)
        player = VNCSoundPlayer(output: output, audioSession: owner, center: center, sleep: clock.clock.sleep)
    }

    func interruptionBegan() {
        center.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
        ])
    }

    func interruptionEnded(_ options: AVAudioSession.InterruptionOptions) {
        center.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey: options.rawValue,
        ])
    }

    func routeChanged(_ reason: AVAudioSession.RouteChangeReason) {
        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [
            AVAudioSessionRouteChangeReasonKey: reason.rawValue,
        ])
    }

    /// Lets what a notification or a report started arrive on the main actor,
    /// and a sleep it starts begin: those are off the main actor, so turns of
    /// it alone do not wait for them.
    func deliver() async {
        for _ in 0..<5 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

@MainActor
final class VNCSoundPlayerTests: XCTestCase {
    private lazy var rig = SoundRig()
    private var player: VNCSoundPlayer { rig.player }

    /// One switch turned on and playing.
    private func playing() -> (FakeSoundSource, RemoteSoundBuffer) {
        let source = FakeSoundSource(), buffer = RemoteSoundBuffer()
        player.turnOn(source, buffer: buffer)
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        XCTAssertTrue(player.isPlaying)
        return (source, buffer)
    }

    func testTheSwitchStartsAndStopsTheOutputAndTheSession() {
        XCTAssertEqual(rig.session.take(), [], "a player nobody asked for sound touches nothing")
        let (source, buffer) = playing()
        XCTAssertTrue(rig.output.buffer === buffer)
        player.turnOff(source)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(source.isOn, "the person's own hand: the player has nothing to report")
        player.turnOff(source)
        XCTAssertEqual(rig.session.take(), [])
    }

    func testOnlyOnePlaysAtATime() {
        let (first, _) = playing()
        let second = FakeSoundSource(), buffer = RemoteSoundBuffer()
        player.turnOn(second, buffer: buffer)
        XCTAssertFalse(first.isOn)
        XCTAssertTrue(second.isOn)
        XCTAssertTrue(rig.output.buffer === buffer)
        XCTAssertEqual(rig.session.take(), SoundRig.ends + SoundRig.starts)
        // What the first one says from now on is nobody's business.
        player.setArrives(false, for: first)
        player.turnOff(first)
        XCTAssertEqual(rig.session.take(), [])
    }

    /// Also when the first is waiting for its host's sound to come back.
    func testAWaitingSwitchGoesOffTooWhenAnotherIsTurnedOn() {
        let (first, _) = playing()
        player.setArrives(false, for: first)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        XCTAssertTrue(first.isOn)
        let second = FakeSoundSource()
        player.turnOn(second, buffer: RemoteSoundBuffer())
        XCTAssertFalse(first.isOn)
        _ = rig.session.take()
        player.setArrives(true, for: first)
        XCTAssertEqual(rig.session.take(), [], "its sound is back, its switch is not")
    }

    func testTheOutputRunsOnlyWhileTheHostsSoundArrives() {
        let (source, buffer) = playing()
        player.setArrives(false, for: source)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        player.setArrives(true, for: source)
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        XCTAssertTrue(rig.output.buffer === buffer)
        XCTAssertTrue(source.isOn)
    }

    // MARK: Interruptions

    func testACallPausesAndTheSoundComesBackWhenTheSystemSaysSo() async {
        let (source, _) = playing()
        rig.interruptionBegan()
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), ["stop"], "the system has taken the session already")
        // Nothing else brings it back meanwhile.
        player.appDidEnterBackground()
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), [])
        rig.interruptionEnded(.shouldResume)
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        XCTAssertTrue(source.isOn)
        player.turnOff(source)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
    }

    /// The system does not promise to report an end.
    func testAnInterruptionWithoutAnEndTurnsTheSwitchOffSomeTimeAfterTheAppIsBack() async {
        let (source, _) = playing()
        player.appDidEnterBackground()
        player.appWillEnterForeground()
        await rig.deliver()
        XCTAssertEqual(rig.clock.sleeping, [], "without an interruption there is no end to wait for")
        _ = rig.session.take()
        rig.interruptionBegan()
        await rig.deliver()
        // A banner that was declined: active again, and never away.
        player.appWillEnterForeground()
        await rig.deliver()
        XCTAssertEqual(rig.clock.sleeping, [])
        for _ in 0..<2 {
            player.appDidEnterBackground()
            await rig.deliver()
            XCTAssertEqual(rig.clock.sleeping, [], "nothing is decided while the app is away")
            player.appWillEnterForeground()
            await settle { !self.rig.clock.sleeping.isEmpty }
            XCTAssertEqual(rig.clock.sleeping, [VNCSoundPlayer.overdue])
            XCTAssertTrue(source.isOn, "the end may still be on its way")
        }
        XCTAssertEqual(rig.session.take(), ["stop"])
        rig.clock.releaseSleeps()
        await settle { !source.isOn }
        XCTAssertFalse(source.isOn)
        XCTAssertEqual(rig.session.take(), [], "nothing plays by itself: a call may still be going on")
    }

    func testAnEndThatComesBehindTheAppIsInTime() async {
        let (source, _) = playing()
        rig.interruptionBegan()
        await rig.deliver()
        player.appDidEnterBackground()
        player.appWillEnterForeground()
        await settle { !self.rig.clock.sleeping.isEmpty }
        rig.interruptionEnded(.shouldResume)
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), ["stop"] + SoundRig.starts)
        XCTAssertEqual(rig.clock.sleeping, [], "nobody waits for it any more")
        XCTAssertTrue(source.isOn)
    }

    func testATapWhileTheEndIsOverdueCounts() async {
        let (first, _) = playing()
        rig.interruptionBegan()
        await rig.deliver()
        player.appDidEnterBackground()
        player.appWillEnterForeground()
        await settle { !self.rig.clock.sleeping.isEmpty }
        _ = rig.session.take()
        // Another monitor's switch, so that nothing was turned off before.
        let second = FakeSoundSource()
        player.turnOn(second, buffer: RemoteSoundBuffer())
        XCTAssertFalse(first.isOn)
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        await rig.deliver()
        XCTAssertEqual(rig.clock.sleeping, [])
        // And the switch itself, off and on.
        rig.interruptionBegan()
        await rig.deliver()
        player.appDidEnterBackground()
        player.appWillEnterForeground()
        await settle { !self.rig.clock.sleeping.isEmpty }
        player.turnOff(second)
        await rig.deliver()
        XCTAssertEqual(rig.clock.sleeping, [])
    }

    func testAnInterruptionThatDoesNotSayResumeTurnsTheSwitchOff() async {
        let (source, _) = playing()
        rig.interruptionBegan()
        rig.interruptionEnded([])
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), ["stop"])
        XCTAssertFalse(source.isOn)
    }

    func testATapDuringAnInterruptionPlaysAndItsEndIsOldNews() async {
        let (source, _) = playing()
        rig.interruptionBegan()
        await rig.deliver()
        player.turnOff(source)
        XCTAssertEqual(rig.session.take(), ["stop"])
        player.turnOn(source, buffer: RemoteSoundBuffer())
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        rig.interruptionEnded([])
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), [])
        XCTAssertTrue(source.isOn)
    }

    /// What the sound had set is gone with the interruption.
    func testAPopOutDuringAnInterruptionAsksForItsOwnSession() async throws {
        _ = playing()
        rig.interruptionBegan()
        await rig.deliver()
        _ = rig.session.take()
        try rig.owner.armPopOut()
        try rig.owner.activate(for: .popOut)
        XCTAssertEqual(rig.session.take(), ["playback+mix", "playback+mix", "on"])
        try rig.owner.deactivate(for: .popOut)
        XCTAssertEqual(rig.session.take(), ["off+notify"])
    }

    // MARK: The device

    func testHeadphonesOutTurnTheSwitchOff() async {
        let (source, _) = playing()
        for reason in [AVAudioSession.RouteChangeReason.newDeviceAvailable, .categoryChange, .override,
                       .routeConfigurationChange, .wakeFromSleep, .unknown] {
            rig.routeChanged(reason)
        }
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), [])
        XCTAssertTrue(source.isOn)
        rig.routeChanged(.oldDeviceUnavailable)
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        XCTAssertFalse(source.isOn)
    }

    func testHeadphonesOutWhilePausedLeaveNothingToComeBack() async {
        let (source, _) = playing()
        player.appDidEnterBackground()
        _ = rig.session.take()
        rig.routeChanged(.oldDeviceUnavailable)
        await rig.deliver()
        XCTAssertFalse(source.isOn)
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), [], "not on the loudspeaker either")
    }

    func testAnOutputThatStoppedByItselfStartsAgainOnceThingsHaveSettled() async {
        let (source, buffer) = playing()
        rig.output.onDeviceChange?()
        await settle { !self.rig.clock.sleeping.isEmpty }
        rig.output.onDeviceChange?()
        await rig.deliver()
        XCTAssertEqual(rig.clock.sleeping, [VNCSoundPlayer.settling], "the second report takes the place of the first")
        XCTAssertEqual(rig.session.take(), [], "not before")
        rig.clock.releaseSleeps()
        await settle { !self.rig.session.calls.isEmpty }
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), ["start"], "once, and the session is as it was")
        XCTAssertTrue(rig.output.buffer === buffer)
        XCTAssertTrue(source.isOn)
    }

    func testASwitchTurnedOffAndOnAgainMeanwhileStartsOnce() async {
        let (source, _) = playing()
        rig.output.onDeviceChange?()
        await settle { !self.rig.clock.sleeping.isEmpty }
        player.turnOff(source)
        player.turnOn(source, buffer: RemoteSoundBuffer())
        XCTAssertEqual(rig.session.take(), SoundRig.ends + SoundRig.starts)
        rig.clock.releaseSleeps()
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), [], "the start that was planned is off")
    }

    /// The two reports of unplugged headphones, in the order that would put
    /// the sound on the loudspeaker.
    func testHeadphonesOutNeverReachTheLoudspeaker() async {
        let (source, _) = playing()
        rig.output.onDeviceChange?()
        await settle { !self.rig.clock.sleeping.isEmpty }
        rig.routeChanged(.oldDeviceUnavailable)
        await rig.deliver()
        rig.clock.releaseSleeps()
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        XCTAssertFalse(source.isOn)
        XCTAssertEqual(rig.clock.sleeping, [])
    }

    func testResetServicesAreSetUpAnew() async {
        let (source, _) = playing()
        rig.center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), ["stop"] + SoundRig.starts, "the session has forgotten everything")
        XCTAssertTrue(source.isOn)
        player.setArrives(false, for: source)
        _ = rig.session.take()
        rig.center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        await rig.deliver()
        XCTAssertEqual(rig.session.take(), [])
    }

    // MARK: The app, the pop-out and dictation

    func testTheBackgroundPausesAndTheAppsReturnBringsItBack() {
        let (source, _) = playing()
        player.appDidEnterBackground()
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        player.setArrives(false, for: source)
        player.setArrives(true, for: source)
        XCTAssertEqual(rig.session.take(), [], "a new connection does not play in the background")
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        player.appDidEnterBackground()
        player.turnOff(source)
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), SoundRig.ends, "turned off meanwhile")
    }

    func testALivePopOutKeepsItPlayingInTheBackgroundOnTheSameSession() throws {
        let (source, _) = playing()
        try rig.owner.armPopOut()
        try rig.owner.activate(for: .popOut)
        XCTAssertEqual(rig.session.take(), [], "what the pop-out needs is there, and playing goes on over it")
        player.appDidEnterBackground()
        XCTAssertEqual(rig.session.take(), [])
        XCTAssertTrue(player.isPlaying)
        try rig.owner.deactivate(for: .popOut)
        XCTAssertEqual(rig.session.take(), SoundRig.ends, "closed in the background: nothing plays without it")
        XCTAssertTrue(source.isOn)
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        // In front, the pop-out's end is not the sound's.
        try rig.owner.activate(for: .popOut)
        try rig.owner.deactivate(for: .popOut)
        XCTAssertEqual(rig.session.take(), [])
        XCTAssertTrue(player.isPlaying)
    }

    /// The system starts a pop-out by itself a moment after the app has gone.
    func testAPopOutThatComesUpInTheBackgroundBringsItBack() throws {
        _ = playing()
        try rig.owner.armPopOut()
        player.appDidEnterBackground()
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        try rig.owner.activate(for: .popOut)
        XCTAssertEqual(rig.session.take(), ["playback+mix", "on"] + SoundRig.starts)
    }

    func testTheSwitchOffLeavesALivePopOutItsSession() throws {
        try rig.owner.activate(for: .popOut)
        _ = rig.session.take()
        let (source, _) = playing()
        player.turnOff(source)
        XCTAssertEqual(rig.session.take(), ["stop"])
        try rig.owner.deactivate(for: .popOut)
        XCTAssertEqual(rig.session.take(), ["off+notify"])
    }

    /// In front and in the background alike.
    func testAPausedPopOutPausesItUntilItGoesOn() throws {
        let (source, _) = playing()
        player.setPopOutPaused(true, for: FakeSoundSource())
        XCTAssertEqual(rig.session.take(), [], "a pop-out that shows another monitor")
        player.setPopOutPaused(true, for: source)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        XCTAssertTrue(source.isOn)
        player.setArrives(false, for: source)
        player.setArrives(true, for: source)
        XCTAssertEqual(rig.session.take(), [], "a new connection does not end the pause")
        player.setPopOutPaused(false, for: source)
        XCTAssertEqual(rig.session.take(), SoundRig.starts)

        try rig.owner.activate(for: .popOut)
        player.appDidEnterBackground()
        player.setPopOutPaused(true, for: source)
        XCTAssertEqual(rig.session.take(), ["stop"], "the pop-out keeps its session")
        player.setPopOutPaused(false, for: source)
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
    }

    func testASwitchTurnedOnOverAPausedPopOutPlays() {
        let (source, _) = playing()
        player.setPopOutPaused(true, for: source)
        player.turnOff(source)
        _ = rig.session.take()
        player.turnOn(source, buffer: RemoteSoundBuffer())
        XCTAssertEqual(rig.session.take(), SoundRig.starts, "what they did last counts")
    }

    func testDictationPausesItFirstAndItComesBackWhenDictationEnds() throws {
        let (source, _) = playing()
        try rig.owner.activate(for: .dictation)
        XCTAssertEqual(rig.session.take(), ["stop", "record/measurement+duck", "on+notify"],
                       "stopped before the session changes under it")
        player.setArrives(false, for: source)
        player.setArrives(true, for: source)
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), [], "dictation wins")
        try rig.owner.deactivate(for: .dictation)
        XCTAssertEqual(rig.session.take(), ["off+notify"] + SoundRig.starts)
        try rig.owner.deactivate(for: .dictation)
        XCTAssertEqual(rig.session.take(), [], "dictation stopped twice: the sound goes on")
        XCTAssertTrue(source.isOn)
    }

    func testDictationWithThePopOutUpGivesBothTheirSession() throws {
        try rig.owner.armPopOut()
        try rig.owner.activate(for: .popOut)
        _ = rig.session.take()
        _ = playing()
        try rig.owner.activate(for: .dictation)
        try rig.owner.deactivate(for: .dictation)
        XCTAssertEqual(rig.session.take(), ["stop", "record/measurement+duck", "on+notify",
                                            "off+notify", "playback/default+mix", "on"] + SoundRig.starts)
    }

    // MARK: When it cannot play

    func testWhatCannotPlayTurnsTheSwitchOff() {
        for refused in SoundRig.starts {
            let source = FakeSoundSource()
            rig.session.refused = [refused]
            player.turnOn(source, buffer: RemoteSoundBuffer())
            XCTAssertFalse(source.isOn, refused)
            XCTAssertFalse(player.isPlaying, refused)
            XCTAssertEqual(rig.session.take().suffix(2), SoundRig.ends[...], "\(refused): nothing is left behind")
        }
    }

    func testARefusalInTheBackgroundIsTriedAgainInFront() throws {
        let (source, _) = playing()
        player.appDidEnterBackground()
        rig.session.refused = ["start"]
        try rig.owner.activate(for: .popOut)
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(source.isOn)
        rig.session.refused = []
        _ = rig.session.take()
        player.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
    }

    func testAnOutputThatCannotStartAgainTurnsTheSwitchOff() async {
        let (source, _) = playing()
        rig.session.refused = ["start"]
        rig.output.onDeviceChange?()
        await settle { !self.rig.clock.sleeping.isEmpty }
        rig.clock.releaseSleeps()
        await settle { !source.isOn }
        XCTAssertFalse(source.isOn)
        XCTAssertEqual(rig.session.take(), ["start"] + SoundRig.ends)
    }

    // MARK: The audio thread's part

    /// The render block by hand, into memory: both channels filled, each with
    /// its own side, and silence named as such.
    func testTheRenderBlockFillsBothChannelsAndNamesSilence() {
        let buffer = RemoteSoundBuffer()
        let render = VNCSoundRender.block(reading: buffer)
        let frames = 480
        let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { left.deallocate(); right.deallocate(); free(list.unsafeMutablePointer) }
        for (index, side) in [left, right].enumerated() {
            side.initialize(repeating: 9, count: frames)
            list[index] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: side)
        }
        var silent = ObjCBool(false), time = AudioTimeStamp()
        XCTAssertEqual(render(&silent, &time, UInt32(frames), list.unsafeMutablePointer), noErr)
        XCTAssertTrue(silent.boolValue, "nothing was written yet")
        XCTAssertEqual(left[frames - 1], 0)
        XCTAssertEqual(right[frames - 1], 0)

        var sound = [Float]()
        for _ in 0..<buffer.target + frames { sound += [0.25, -0.5] }
        sound.withUnsafeBufferPointer { buffer.write($0) }
        XCTAssertEqual(render(&silent, &time, UInt32(frames), list.unsafeMutablePointer), noErr)
        XCTAssertFalse(silent.boolValue)
        XCTAssertEqual(left[frames - 1], 0.25)
        XCTAssertEqual(right[frames - 1], -0.5)

        // Not the two buffers it was promised: an error, and no read.
        list.unsafeMutablePointer.pointee.mNumberBuffers = 1
        let waiting = buffer.waiting
        XCTAssertNotEqual(render(&silent, &time, UInt32(frames), list.unsafeMutablePointer), noErr)
        XCTAssertEqual(buffer.waiting, waiting)
        list.unsafeMutablePointer.pointee.mNumberBuffers = 2
    }

    /// Each pause ends in a new output on the same buffer, which still holds
    /// the last frame from before. The device was silent meanwhile, so the
    /// new output begins at silence, whatever waits and however few frames
    /// the device asks for.
    func testANewOutputBeginsAtSilenceOnAUsedBuffer() {
        /// What becomes of the buffer meanwhile, and whether anything of
        /// before is left to be heard.
        let pauses: [(String, (RemoteSoundBuffer) -> Void, goesOn: Bool)] = [
            ("a short one", { Self.write(4_800, to: $0) }, true),
            ("one longer than may wait", { Self.write(12_000, to: $0) }, true),
            ("one until there is no more room", { for _ in 0..<40 { Self.write(480, to: $0) } }, true),
            ("a new connection", { $0.clear() }, false),
        ]
        for (name, pause, goesOn) in pauses {
            let buffer = RemoteSoundBuffer()
            Self.write(4_000, to: buffer)
            let before = Self.render(VNCSoundRender.block(reading: buffer), calls: 30)
            XCTAssertEqual(before.last, 0.5, name)
            pause(buffer)
            let after = Self.render(VNCSoundRender.block(reading: buffer), calls: 30)
            XCTAssertEqual(after[0], 0, name)
            let steps = zip([0] + after, after).map { abs($1 - $0) }
            XCTAssertLessThan(steps.max()!, 0.01, "\(name): a jump clicks")
            XCTAssertEqual(after.last, goesOn ? 0.5 : 0, name)
            if !goesOn {
                XCTAssertLessThan(after.max()!, 0.02, "\(name): nothing of the held frame is heard")
            }
        }
    }

    /// A tone without a wave: every jump in what comes out is the output's.
    private static func write(_ frames: Int, to buffer: RemoteSoundBuffer) {
        [Float](repeating: 0.5, count: frames * 2).withUnsafeBufferPointer { buffer.write($0) }
    }

    /// What `block` gives in so many calls of 64 frames each, into memory:
    /// the left side, after a look that the right one is the same.
    private static func render(_ block: AVAudioSourceNodeRenderBlock, calls: Int) -> [Float] {
        let frames = 64
        let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { left.deallocate(); right.deallocate(); free(list.unsafeMutablePointer) }
        for (index, side) in [left, right].enumerated() {
            side.initialize(repeating: 9, count: frames)
            list[index] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: side)
        }
        var silent = ObjCBool(false), time = AudioTimeStamp(), given = [Float]()
        for _ in 0..<calls {
            XCTAssertEqual(block(&silent, &time, UInt32(frames), list.unsafeMutablePointer), noErr)
            let onTheLeft = [Float](UnsafeMutableBufferPointer(start: left, count: frames))
            let onTheRight = [Float](UnsafeMutableBufferPointer(start: right, count: frames))
            XCTAssertEqual(onTheLeft, onTheRight)
            given += onTheLeft
        }
        return given
    }
}

/// The switch of a monitor's session, what it hands its backend, and what
/// becomes of it when connections and monitors come and go.
@MainActor
final class VNCSoundSessionTests: XCTestCase {
    private final class SoundBackend: RemoteDesktopBackend {
        weak var delegate: (any RemoteDesktopBackendDelegate)?
        var capabilities: RemoteBackendCapabilities = []
        var frameSink: (any RemoteFrameSink)?
        var statsSink: (any RemoteStatsSink)?
        /// What `sound` was at connect().
        private(set) var soundAtConnect: RemoteSoundBuffer?
        var sound: RemoteSoundBuffer?
        func connect() { soundAtConnect = sound }
        func disconnect() {}
        func key(_ keysym: RemoteKeysym, down: Bool) {}
        func pointer(x: Int, y: Int, buttons: RemotePointerButtons) {}
        func scroll(x: Int, y: Int, dx: Int, dy: Int) {}

        func comeUp(sound: Bool = true) {
            delegate?.backend(self, didChangeState: .connected)
            change(sound: sound)
        }

        /// The session goes over to High Performance, or back to Standard.
        func change(sound: Bool) {
            capabilities = sound ? [.sound] : []
            delegate?.backend(self, didChangeMode: RemoteSessionMode(
                name: sound ? "High Performance" : "Standard", isEncrypted: true, notice: nil))
        }

        func drop() {
            delegate?.backend(self, didChangeState: .disconnected(RemoteBackendError(.connection, message: "Gone.")))
        }
    }

    private lazy var rig = SoundRig()
    private var built: [SoundBackend] = []
    private lazy var manager: VNCMonitorManager = {
        let manager = VNCMonitorManager(
            passwords: PasswordStore(secrets: InMemorySecretStore()),
            makeConnection: { [unowned self] _ in
                let backend = SoundBackend()
                built.append(backend)
                return backend
            })
        manager.soundPlayer = rig.player
        return manager
    }()

    private func mac(_ name: String = "mini") -> Server {
        Server(name: name, host: "\(name).local", port: 5900, username: "me", kind: .vncMonitor, vncAuthMethod: .ard)
    }

    /// A monitor that is up and has sound.
    private func open(_ server: Server? = nil) -> (VNCMonitorSession, SoundBackend) {
        let session = manager.open(server: server ?? mac())
        built.last!.comeUp()
        return (session, built.last!)
    }

    func testTheHostsSoundIsKnownFromTheCapabilitiesOfTheMomentTheModeChanges() {
        let session = manager.open(server: mac())
        let backend = built[0]
        XCTAssertFalse(session.hasSound)
        backend.capabilities = [.sound]
        XCTAssertFalse(session.hasSound, "nobody has said anything yet")
        backend.delegate?.backend(backend, didChangeState: .connected)
        XCTAssertTrue(session.hasSound, "read at .connected")
        backend.change(sound: false)
        XCTAssertFalse(session.hasSound)
        backend.change(sound: true)
        XCTAssertTrue(session.hasSound, "and at every change of mode")
        XCTAssertFalse(session.soundOn, "off until the person turns it on")
        XCTAssertNil(backend.sound, "off: nothing is decoded")
        XCTAssertEqual(rig.session.take(), [])

        // Another session inside the same connection has said nothing yet.
        backend.delegate?.backend(backend, didChangeState: .connecting)
        XCTAssertFalse(session.hasSound)
        backend.delegate?.backend(backend, didChangeState: .connected)
        XCTAssertTrue(session.hasSound)
        backend.capabilities = []
        manager.close(session)
        XCTAssertFalse(session.hasSound)
    }

    func testTheSwitchHandsTheBackendABufferAndTakesItBack() throws {
        let (session, backend) = open()
        session.setSoundOn(true)
        XCTAssertTrue(session.soundOn)
        let buffer = try XCTUnwrap(backend.sound)
        XCTAssertTrue(rig.output.buffer === buffer, "the backend writes what the output reads")
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        session.setSoundOn(true)
        XCTAssertTrue(backend.sound === buffer)
        XCTAssertEqual(rig.session.take(), [])
        session.setSoundOn(false)
        XCTAssertFalse(session.soundOn)
        XCTAssertNil(backend.sound)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        // Turned on again it does not begin with what was left of before.
        session.setSoundOn(true)
        XCTAssertFalse(backend.sound === buffer)
    }

    func testThereIsNothingToTurnOnWithoutSound() {
        let session = manager.open(server: mac())
        built[0].comeUp(sound: false)
        session.setSoundOn(true)
        XCTAssertFalse(session.soundOn)
        XCTAssertNil(built[0].sound)
        XCTAssertEqual(rig.session.take(), [])
    }

    func testWhenTheMacFallsBackTheOutputStopsAndTheWishStays() {
        let (session, backend) = open()
        session.setSoundOn(true)
        let buffer = backend.sound
        _ = rig.session.take()
        backend.change(sound: false)
        XCTAssertTrue(session.soundOn)
        XCTAssertTrue(backend.sound === buffer, "the backend fills it as soon as it can again")
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        backend.change(sound: true)
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        XCTAssertTrue(rig.output.buffer === buffer)
    }

    func testTheQuietRetryKeepsTheSwitchAndTheBuffer() throws {
        let (session, dropped) = open()
        session.setSoundOn(true)
        let buffer = try XCTUnwrap(dropped.sound)
        [Float](repeating: 0.5, count: 2_000).withUnsafeBufferPointer { buffer.write($0) }
        _ = rig.session.take()
        dropped.drop()
        XCTAssertEqual(session.state, .reconnecting)
        XCTAssertEqual(built.count, 2)
        XCTAssertTrue(session.soundOn)
        XCTAssertFalse(session.hasSound)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        XCTAssertNil(dropped.sound, "a buffer has one writer")
        XCTAssertTrue(built[1].soundAtConnect === buffer)
        XCTAssertEqual(buffer.waiting, 0, "nothing of the old connection is heard")
        built[1].comeUp()
        XCTAssertEqual(rig.session.take(), SoundRig.starts)

        // The person's own Retry after a failure keeps it as well.
        built[1].drop()
        XCTAssertFalse(session.hasSound)
        XCTAssertTrue(session.soundOn)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        session.retry()
        XCTAssertTrue(built[2].soundAtConnect === buffer)
    }

    func testClosingTurnsItOffAndAMonitorOpenedAnewStartsWithoutIt() {
        let (session, backend) = open()
        session.setSoundOn(true)
        _ = rig.session.take()
        manager.close(session)
        XCTAssertFalse(session.soundOn)
        XCTAssertNil(backend.sound)
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        let (next, fresh) = open(session.server)
        XCTAssertFalse(next === session)
        XCTAssertFalse(next.soundOn)
        XCTAssertNil(fresh.sound)
        XCTAssertEqual(rig.session.take(), [])
    }

    func testTurningOneMonitorOnTurnsTheOtherOff() {
        let (first, firstBackend) = open(mac("mini"))
        let (second, secondBackend) = open(mac("studio"))
        first.setSoundOn(true)
        second.setSoundOn(true)
        XCTAssertFalse(first.soundOn)
        XCTAssertNil(firstBackend.sound)
        XCTAssertTrue(second.soundOn)
        XCTAssertTrue(rig.output.buffer === secondBackend.sound)
        // The first one going away is not the second one's end.
        _ = rig.session.take()
        manager.close(first)
        XCTAssertEqual(rig.session.take(), [])
        XCTAssertTrue(rig.player.isPlaying)
    }

    func testWhatThePlayerTurnsOffIsOffAtTheSwitchAndTheBackend() async {
        let (session, backend) = open()
        session.setSoundOn(true)
        rig.routeChanged(.oldDeviceUnavailable)
        await rig.deliver()
        XCTAssertFalse(session.soundOn)
        XCTAssertNil(backend.sound)

        rig.session.refused = ["start"]
        session.setSoundOn(true)
        XCTAssertFalse(session.soundOn, "it cannot play: the switch does not say it does")
        XCTAssertNil(backend.sound)
    }

    func testTheManagerTellsThePlayerWhenTheAppGoesAndComes() {
        let (session, _) = open()
        session.setSoundOn(true)
        _ = rig.session.take()
        manager.appDidEnterBackground()
        XCTAssertEqual(rig.session.take(), SoundRig.ends)
        manager.appWillEnterForeground()
        XCTAssertEqual(rig.session.take(), SoundRig.starts)
        XCTAssertEqual(session.state, .connected)
        XCTAssertTrue(session.soundOn)
    }

    /// A call is answered, the app goes away, its monitors are let go, and
    /// nobody ever says that the interruption is over.
    func testAnInterruptionWithoutAnEndDoesNotLeaveTheSwitchOnInSilence() async {
        let (session, _) = open()
        session.setSoundOn(true)
        rig.interruptionBegan()
        await rig.deliver()
        manager.appDidEnterBackground()
        session.suspend()
        manager.appWillEnterForeground()
        session.retry()
        built.last!.comeUp()
        XCTAssertTrue(session.hasSound)
        await rig.deliver()
        rig.clock.releaseSleeps()
        await rig.deliver()
        XCTAssertEqual(session.soundOn, rig.player.isPlaying, "the speaker says On and nothing is heard")
        XCTAssertFalse(session.soundOn)
        XCTAssertNil(built.last!.sound)
        session.setSoundOn(true)
        XCTAssertTrue(rig.player.isPlaying, "one tap brings it back")
    }

    /// What the engine does to the source of a pop-out, without a pop-out.
    func testAPopOutsPauseReachesTheMonitorItShows() {
        let (shown, _) = open(mac("mini"))
        let (other, _) = open(mac("studio"))
        let popOut = VNCFrameSource(session: shown)
        other.setSoundOn(true)
        popOut.followSuspended = true
        XCTAssertTrue(rig.player.isPlaying, "the sound of a monitor it does not show")
        popOut.followSuspended = false
        shown.setSoundOn(true)
        popOut.followSuspended = true
        XCTAssertFalse(rig.player.isPlaying)
        XCTAssertTrue(shown.soundOn)
        // The window shows something else from here on.
        popOut.detach()
        XCTAssertTrue(rig.player.isPlaying)
    }

    /// The pause button of the pop-out's window, from AVKit's call on: it is
    /// the only control there is while the app is in the background.
    func testThePopOutsPauseButtonPausesTheSoundWithThePicture() throws {
        try XCTSkipUnless(PiPEngine.isSupported, "arming does nothing without Picture in Picture")
        let (session, _) = open()
        session.setSoundOn(true)
        let engine = PiPEngine(audioSession: rig.owner)
        let controller = AVPictureInPictureController(contentSource: .init(
            sampleBufferDisplayLayer: AVSampleBufferDisplayLayer(), playbackDelegate: engine))
        manager.pipKeepsProcessAlive = { engine.isActive }
        engine.arm(source: VNCFrameSource(session: session), autoStartOnAppSwitch: false)
        engine.pictureInPictureControllerWillStartPictureInPicture(controller)
        engine.pictureInPictureControllerDidStartPictureInPicture(controller)
        manager.appDidEnterBackground()
        XCTAssertTrue(rig.player.isPlaying)

        engine.pictureInPictureController(controller, setPlaying: false)
        XCTAssertTrue(engine.pictureInPictureControllerIsPlaybackPaused(controller))
        XCTAssertFalse(rig.player.isPlaying, "the picture stands still and the sound goes on")
        XCTAssertTrue(session.soundOn)
        engine.pictureInPictureController(controller, setPlaying: true)
        XCTAssertTrue(rig.player.isPlaying)

        // Closed while it is paused: in front the monitor is heard again.
        engine.pictureInPictureController(controller, setPlaying: false)
        engine.pictureInPictureControllerDidStopPictureInPicture(controller)
        XCTAssertFalse(rig.player.isPlaying)
        manager.appWillEnterForeground()
        XCTAssertTrue(rig.player.isPlaying)
        engine.invalidate()
    }
}
