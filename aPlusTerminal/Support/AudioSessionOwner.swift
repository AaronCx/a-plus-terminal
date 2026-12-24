import AVFoundation
import os

/// What `AudioSessionOwner` asks of the system's audio session. A seam for
/// tests: a stand-in writes the calls down and touches no audio.
@MainActor
protocol AudioSessionCalls: AnyObject {
    func setCategory(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                     options: AVAudioSession.CategoryOptions) throws
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws
}

extension AVAudioSession: AudioSessionCalls {}

/// The only code that touches the app's audio session. The app has one
/// session, whoever uses it: when each user set it and deactivated it alone,
/// the end of one was the end of the others. So each says here what it needs,
/// and what reaches the session is worked out in one place:
///
/// 1. A user that is alone gets the calls it needs, each time it asks.
/// 2. Dictation wins, because it cannot record in another category. What
///    others ask for while it runs is done when it ends.
/// 3. The session is deactivated when nobody needs it active any more.
/// 4. A host's sound (beta builds) and the Pop-Out go together: they need
///    the same category. Its player hears of every change here and pauses by
///    itself.
@MainActor
final class AudioSessionOwner {
    enum User {
        /// `.playback`, mixing with others: what a Pop-Out needs to stay
        /// alive in the background without stopping the person's music.
        case popOut
        /// `.record`, measuring, with others ducked.
        case dictation
        #if MESHYY
        /// The Pop-Out's category: a monitor plays its host's sound.
        case sound
        #endif
    }

    static let shared = AudioSessionOwner(session: AVAudioSession.sharedInstance())

    private let session: any AudioSessionCalls
    private let log = Logger(subsystem: "com.aaroncx.aplusterminal", category: "audio")
    /// Who needs the session active now.
    private var active: Set<User> = []
    /// The Pop-Out is armed: it needs its category, active or not.
    private var popOutIsArmed = false
    #if MESHYY
    /// The Pop-Out or dictation has come or is gone. For dictation it is
    /// called before the session changes: whatever plays has to stop first.
    var onChangeForSound: (() -> Void)?
    #endif

    init(session: any AudioSessionCalls) {
        self.session = session
    }

    /// The Pop-Out needs its category from here on, and no activation
    /// (`PiPEngine.arm` says why).
    func armPopOut() throws {
        popOutIsArmed = true
        guard !active.contains(.dictation), !hasPlaybackForSound else { return }
        try session.setCategory(.playback, options: [.mixWithOthers])
    }

    /// The category stays as it is: nothing is active, so nobody notices.
    func disarmPopOut() {
        popOutIsArmed = false
    }

    /// `user` needs the session active until `deactivate(for:)`, also when
    /// this throws.
    func activate(for user: User) throws {
        active.insert(user)
        switch user {
        case .popOut:
            defer { tellSound(of: user) }
            guard !active.contains(.dictation), !hasPlaybackForSound else { return }
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true, options: [])
        case .dictation:
            tellSound(of: user)
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        #if MESHYY
        case .sound:
            // Always both, also beside a Pop-Out: after an interruption the
            // session is no longer active, whoever had it.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
        #endif
        }
    }

    /// `user` is done. May be called by one that never had the session, or
    /// has let go of it already: with nobody else there the session is told
    /// again, and with somebody else there it is left alone.
    func deactivate(for user: User) throws {
        let hadIt = active.remove(user) != nil
        let dictationEnds = user == .dictation && hadIt
        defer { if hadIt { tellSound(of: user) } }
        guard active.isEmpty || dictationEnds else { return }
        defer {
            if dictationEnds { giveBackToPopOut() }
        }
        // Dictation's end deactivates also when a Pop-Out goes on: other
        // apps' music stays ducked until the session has been inactive once.
        try session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Dictation has left its own category behind. With the mode, or
    /// dictation's would stay.
    private func giveBackToPopOut() {
        guard popOutIsArmed || active.contains(.popOut) else { return }
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            if active.contains(.popOut) {
                try session.setActive(true, options: [])
            }
        } catch {
            log.error("audio: back to the pop-out failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: A host's sound

    /// The sound has set and activated what a Pop-Out needs. Setting it once
    /// more could be heard.
    private var hasPlaybackForSound: Bool {
        #if MESHYY
        active.contains(.sound)
        #else
        false
        #endif
    }

    private func tellSound(of user: User) {
        #if MESHYY
        // Not of what it does itself.
        if user != .sound { onChangeForSound?() }
        #endif
    }

    #if MESHYY
    func isActive(for user: User) -> Bool {
        active.contains(user)
    }

    /// The system has taken the session from the sound: an interruption,
    /// such as a call. It is inactive already, and nothing is asked of it.
    func soundWasInterrupted() {
        active.remove(.sound)
    }
    #endif
}
