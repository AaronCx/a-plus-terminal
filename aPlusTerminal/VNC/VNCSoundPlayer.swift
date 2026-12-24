#if MESHYY
// Beta only, like PlusARD, the one client that brings a host's sound: the App
// Store target compiles none of this file. 6f takes the condition away.
import AVFoundation
import CoreAudio
import os
import RemoteCore

/// Whose sound is played: a monitor's session.
@MainActor
protocol VNCSoundSource: AnyObject {
    /// The player let go of this sound by itself: another monitor's was
    /// turned on, the headphones came out, or it cannot play. The person's
    /// switch is off from here on.
    func playerLetGoOfSound()
}

/// What makes a buffer heard. A seam for tests: theirs starts nothing.
@MainActor
protocol VNCSoundOutput: AnyObject {
    /// It stopped by itself, because what it plays on has changed.
    var onDeviceChange: (() -> Void)? { get set }
    /// Plays `buffer` from now on, whatever was played before.
    func start(_ buffer: RemoteSoundBuffer) throws
    func stop()
}

/// Plays the sound of one monitor, and knows when it must not: during a call,
/// while dictation has the microphone, while the pop-out that shows the
/// monitor is paused, and while the app is in the background with no pop-out.
/// Then it pauses and comes back by itself. The sound is played and nothing
/// else: it is never recorded, stored or sent.
///
/// It turns the person's switch off only where coming back by itself would
/// surprise them: when the headphones are gone, when the system does not say
/// after an interruption that the app may go on, or never says that it is
/// over, and when it cannot play.
@MainActor
final class VNCSoundPlayer {
    /// How long it waits after the output has changed before it starts again.
    /// Unplugged headphones arrive as two reports, in no order one can rely
    /// on: the engine's, that its device changed, and the session's, that the
    /// old device is gone. Without the wait the first could put the host's
    /// sound on the loudspeaker until the second turns it off. A choice, not
    /// a measurement.
    static let settling: TimeInterval = 0.25
    /// How long it waits for the end of an interruption once the app is back
    /// from the background. The system does not promise to report one, and
    /// without it the switch would be on and nothing heard, for good. After a
    /// call the report can come a moment behind the app, so not at once. A
    /// choice, not a measurement.
    static let overdue: TimeInterval = 3

    private let output: any VNCSoundOutput
    private let audioSession: AudioSessionOwner
    private let center: NotificationCenter
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let log = Logger(subsystem: "com.aaroncx.aplusterminal", category: "vncsound")

    /// Whose switch is on, and what it plays from.
    private weak var source: (any VNCSoundSource)?
    private var buffer: RemoteSoundBuffer?
    /// The host's sound reaches the buffer now.
    private var arrives = false
    /// The system has said that an interruption began, and not that it ended.
    private var isInterrupted = false {
        didSet { if !isInterrupted { waitForEnd?.cancel() } }
    }
    private var appIsAway = false
    private var popOutIsPaused = false
    private(set) var isPlaying = false
    private var restart: Task<Void, Never>?
    private var waitForEnd: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []

    init(output: (any VNCSoundOutput)? = nil,
         audioSession: AudioSessionOwner? = nil,
         center: NotificationCenter = .default,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.output = output ?? VNCSoundEngine()
        self.audioSession = audioSession ?? .shared
        self.center = center
        self.sleep = sleep
        self.output.onDeviceChange = { [weak self] in self?.startAgainSoon() }
    }

    // MARK: The switch

    /// The person turned this one's sound on, which turns another's off.
    func turnOn(_ source: any VNCSoundSource, buffer: RemoteSoundBuffer) {
        let before = self.source
        pause()
        self.source = source
        self.buffer = buffer
        arrives = true
        // They want it now, whatever the system last said, and whatever they
        // did to a pop-out before.
        isInterrupted = false
        popOutIsPaused = false
        listen()
        if let before, before !== source {
            before.playerLetGoOfSound()
        }
        update()
    }

    func turnOff(_ source: any VNCSoundSource) {
        guard self.source === source else { return }
        forget()
    }

    /// The host's sound came or went, with the kind of session. The switch
    /// stays as it is.
    func setArrives(_ arrives: Bool, for source: any VNCSoundSource) {
        guard self.source === source else { return }
        self.arrives = arrives
        update()
    }

    /// The pause button of the pop-out that shows this one. In the background
    /// it is the only control the person has.
    func setPopOutPaused(_ paused: Bool, for source: any VNCSoundSource) {
        guard self.source === source else { return }
        popOutIsPaused = paused
        update()
    }

    // MARK: The app

    func appDidEnterBackground() {
        appIsAway = true
        waitForEnd?.cancel()
        update()
    }

    /// Called each time the app is active again, also when only a banner or
    /// Control Centre lay over it.
    func appWillEnterForeground() {
        let wasAway = appIsAway
        appIsAway = false
        update()
        if wasAway, isInterrupted { expectTheEnd() }
    }

    /// The end of an interruption may never be reported. Then the switch goes
    /// off, and one tap brings the sound back. It does not play by itself: a
    /// call may still be going on, and the system would let it play over one.
    private func expectTheEnd() {
        let sleep = sleep
        waitForEnd = Task { @MainActor [weak self] in
            guard (try? await sleep(Self.overdue)) != nil, !Task.isCancelled else { return }
            self?.letGo()
        }
    }

    // MARK: Playing

    /// Starts or pauses, from what is known now.
    private func update() {
        let plays = buffer != nil && arrives && !isInterrupted && !popOutIsPaused
            && !audioSession.isActive(for: .dictation)
            && (!appIsAway || audioSession.isActive(for: .popOut))
        guard plays != isPlaying else { return }
        if plays { play() } else { pause() }
    }

    private func play() {
        guard let buffer else { return }
        isPlaying = true
        do {
            try audioSession.activate(for: .sound)
            try output.start(buffer)
        } catch {
            failed(error)
        }
    }

    private func pause() {
        guard isPlaying else { return }
        stopOutput()
        try? audioSession.deactivate(for: .sound)
    }

    private func stopOutput() {
        restart?.cancel()
        restart = nil
        output.stop()
        isPlaying = false
    }

    private func failed(_ error: any Error) {
        log.error("sound: cannot play: \(error.localizedDescription, privacy: .public)")
        pause()
        // In the background the system may refuse what it allows in front:
        // the switch stays on, and the app's return tries again.
        if !appIsAway { letGo() }
    }

    /// The switch goes off, and not by the person's hand.
    private func letGo() {
        let source = source
        forget()
        source?.playerLetGoOfSound()
    }

    private func forget() {
        pause()
        // Nobody listens for its end from here on.
        isInterrupted = false
        source = nil
        buffer = nil
        for observer in observers { center.removeObserver(observer) }
        observers = []
        audioSession.onChangeForSound = nil
    }

    private func startAgainSoon() {
        guard isPlaying else { return }
        restart?.cancel()
        let sleep = sleep
        restart = Task { @MainActor [weak self] in
            guard (try? await sleep(Self.settling)) != nil, !Task.isCancelled else { return }
            self?.startAgain()
        }
    }

    /// The session is as it was, so only the output starts: setting the
    /// category again could be the next change of the device.
    private func startAgain() {
        restart = nil
        guard isPlaying, let buffer else { return }
        do {
            try output.start(buffer)
        } catch {
            failed(error)
        }
    }

    // MARK: What the system says

    /// What a notification of the audio session means here. Read where it is
    /// posted, which can be any thread.
    enum Event: Equatable, Sendable {
        case interrupted
        case interruptionEnded(mayResume: Bool)
        /// What it played on is gone.
        case deviceGone
        /// The system's audio was started anew: every engine is dead.
        case servicesReset

        init?(_ note: Notification) {
            func value(_ key: String) -> UInt? { note.userInfo?[key] as? UInt }
            switch note.name {
            case AVAudioSession.interruptionNotification:
                switch value(AVAudioSessionInterruptionTypeKey).flatMap(AVAudioSession.InterruptionType.init) {
                case .began: self = .interrupted
                case .ended:
                    let options = AVAudioSession.InterruptionOptions(rawValue: value(AVAudioSessionInterruptionOptionKey) ?? 0)
                    self = .interruptionEnded(mayResume: options.contains(.shouldResume))
                default: return nil
                }
            case AVAudioSession.routeChangeNotification:
                let reason = value(AVAudioSessionRouteChangeReasonKey).flatMap(AVAudioSession.RouteChangeReason.init)
                guard reason == .oldDeviceUnavailable else { return nil }
                self = .deviceGone
            case AVAudioSession.mediaServicesWereResetNotification: self = .servicesReset
            default: return nil
            }
        }
    }

    /// Only while a switch is on: before the first tap the app listens to
    /// nothing.
    private func listen() {
        audioSession.onChangeForSound = { [weak self] in self?.update() }
        guard observers.isEmpty else { return }
        observers = [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification,
                     AVAudioSession.mediaServicesWereResetNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                guard let event = Event(note) else { return }
                Task { @MainActor [weak self] in self?.handle(event) }
            }
        }
    }

    private func handle(_ event: Event) {
        switch event {
        case .interrupted:
            isInterrupted = true
            guard isPlaying else { return }
            stopOutput()
            audioSession.soundWasInterrupted()
        case .interruptionEnded(let mayResume):
            // Not one the person has already overruled.
            guard isInterrupted else { return }
            isInterrupted = false
            if mayResume { update() } else { letGo() }
        case .deviceGone:
            letGo()
        case .servicesReset:
            guard isPlaying else { return }
            stopOutput()
            update()
        }
    }
}

/// The app's own output: an `AVAudioEngine` with one source that reads the
/// buffer. A new engine for each start, because one that has stopped can
/// belong to a device, or to system audio, that is no longer there.
@MainActor
final class VNCSoundEngine: VNCSoundOutput {
    struct NoDevice: Error {}

    var onDeviceChange: (() -> Void)?
    private var engine: AVAudioEngine?
    private var observer: (any NSObjectProtocol)?

    func start(_ buffer: RemoteSoundBuffer) throws {
        stop()
        let engine = AVAudioEngine()
        let device = engine.outputNode.outputFormat(forBus: 0)
        // With no device the format is empty, and connecting to it would be
        // an exception that nothing here can catch.
        guard device.sampleRate > 0, device.channelCount > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: RemoteSoundBuffer.sampleRate,
                                         channels: AVAudioChannelCount(RemoteSoundBuffer.channelCount)) else {
            throw NoDevice()
        }
        let node = AVAudioSourceNode(format: format, renderBlock: VNCSoundRender.block(reading: buffer))
        engine.attach(node)
        // The mixer turns 48,000 a second into whatever the device wants.
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.engine = engine
        let started = ObjectIdentifier(engine)
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // On a queue of the engine's, which must not be torn down there.
            Task { @MainActor [weak self] in
                guard let self, self.engine.map(ObjectIdentifier.init) == started else { return }
                self.onDeviceChange?()
            }
        }
        try engine.start()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine = nil
    }
}

/// What runs on the audio thread. On its own, outside every class: a closure
/// made in a main-actor type would belong to the main actor.
enum VNCSoundRender {
    /// Fills one buffer for each channel. It holds the sound buffer and its
    /// own beginning and nothing else, and must stay without locks,
    /// allocations and arrays: `RemoteSoundBuffer.read` is made for that.
    static func block(reading buffer: RemoteSoundBuffer) -> AVAudioSourceNodeRenderBlock {
        let beginning = VNCSoundBeginning()
        return { isSilence, _, frames, output in
            let channels = UnsafeMutableAudioBufferListPointer(output)
            // Left and right. The number itself, and not the package's name
            // for it: the first look at a global can take a lock.
            guard channels.count == 2,
                  let left = channels[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = channels[1].mData?.assumingMemoryBound(to: Float.self) else {
                return kAudioUnitErr_FormatNotSupported
            }
            isSilence.pointee = ObjCBool(!buffer.read(left: left, right: right, frames: Int(frames)))
            beginning.fadeIn(left: left, right: right, frames: Int(frames))
            return noErr
        }
    }
}

/// The first 10 ms of one output, which fade in from silence. After a pause
/// the output is new and the buffer is not: that one goes on from the last
/// frame it gave before, while the device has been silent, and the jump would
/// be a click. The buffer lets go of that frame within 2 ms, so next to
/// nothing of it is left when no sound follows.
private final class VNCSoundBeginning {
    /// The frames given so far. Behind a pointer, because Swift checks each
    /// access to a variable of a class while the program runs, and the audio
    /// thread needs none of that.
    private let given: UnsafeMutablePointer<Int>

    init() {
        given = .allocate(capacity: 1)
        given.initialize(to: 0)
    }

    deinit {
        given.deallocate()
    }

    /// The audio thread's, for each piece it is about to give.
    func fadeIn(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let length = 480
        var frame = 0
        while frame < frames, given.pointee < length {
            let time = Float(given.pointee) / Float(length)
            // Begins and ends level, like the buffer's own seams.
            let share = time * time * (3 - 2 * time)
            left[frame] *= share
            right[frame] *= share
            given.pointee += 1
            frame += 1
        }
    }
}
#endif
