// Beta-only (`MESHYY`), like PlusARD: no other backend sends video.
#if MESHYY
import Foundation
import RemoteCore

/// What the pacer's rule does now, for the telemetry. In seconds more than the
/// quickest picture of the last two took.
struct VNCVideoPace: Equatable {
    /// How long the way is made for every picture.
    var delay = 0.0
    /// How late they come, but for what counts as chance. The delay is to cover
    /// this, and where its bound does not let it, pictures are lost.
    var lateness = 0.0
    /// How late the latest of the last five seconds came, or of up to ten where
    /// little moves.
    var latest = 0.0
}

/// Decides which video picture goes on the glass at each refresh.
///
/// The host takes its pictures evenly. A weak Wi-Fi lets nothing through for
/// some 90 ms, again and again, and then everything at once. Two waiting
/// places, as many as there were up to build 83, then lost one picture in
/// five and showed the others unevenly. So each picture has a place in time:
/// its host time plus one `offset`. While that stands still, the steps on the
/// glass are the host's, however the pictures came. When it may move:
///
/// 1. Lateness is arrival minus host time. For each quarter of a second of the
///    last five, the least and the greatest are kept. Where little moves these
///    slices are longer, a second at most, and none counts after ten seconds.
/// 2. The offset is to cover the third greatest: two bad moments in five
///    seconds are chance, three are the way. In the first second one is
///    enough, in the next two.
/// 3. It grows when a picture came after its refresh. The glass stood still
///    anyway, so nothing more is seen of it.
/// 4. It shrinks by one refresh at a time, when even the second greatest left
///    a refresh to spare for half a second: a picture goes for it. Where the
///    host left a refresh out none goes, and a quarter of a second is enough.
///    After a silence of the host it is right at once.
/// 5. It is never more than 120 ms, to the nearest refresh, behind the
///    quickest way of the last two seconds, nor more than what `room` holds.
/// 6. Of the pictures that are due the newest goes out and the older ones are
///    let go. One that came late is due at once.
/// 7. A picture on its own, such as a letter that was typed, does not wait for
///    its place longer than it takes to know that no other follows.
/// 8. A jump of the host's time, or a new stream, is joined on where the old
///    time would have been. With a new stream the network is learned anew,
///    unless pictures of the old one wait.
///
/// A refresh is known by when it began (`now`). What is drawn for it comes on
/// the glass some time later, which is the same for every refresh and so
/// changes no step. The refresh, and not the moment of the drawing: the main
/// thread is late now and then, and the glass is not.
struct VNCVideoPacer<Picture> {
    struct Waiting {
        let picture: Picture
        let arrivedAt: TimeInterval
        /// The host's, its jumps joined. A picture whose host tells none goes
        /// by its arrival.
        let time: TimeInterval
        let byteCount: Int
    }

    struct Choice {
        /// Nil: nothing new for this refresh.
        var next: Waiting?
        /// Pictures let go without having been shown.
        var dropped = 0
        /// Refreshes that showed the picture before `next` once more.
        var doubled = 0
    }

    /// A quarter of a second of pictures. One pause of the network counts once.
    private struct Slice {
        let begin: TimeInterval
        var least: TimeInterval
        var greatest: TimeInterval
        var count = 1
    }

    // How late pictures come.
    private static var sliceLasts: TimeInterval { 0.25 }
    /// A slice with fewer pictures goes on: a few letters must not push out
    /// what is known of the network.
    private static var sliceNeeds: Int { 4 }
    /// But no longer than this. Pictures that come rarely would be one slice
    /// for seconds, and the one that was late among them would not be chance.
    private static var sliceLastsAtMost: TimeInterval { 1 }
    /// Pictures closer than this came at once, and stay in one slice, unless
    /// it is twice as long.
    private static var burst: TimeInterval { 0.008 }
    private static var sliceCount: Int { 20 }
    /// The slices the quickest way is taken from: how soon one that got longer
    /// for good is believed.
    private static var quickestCount: Int { 8 }
    /// How soon the delay is gone after the network got good and hardly
    /// anything moves. With a minute it took up to 36 seconds. That saved one
    /// picture in a hundred where work and stillness take turns on a bad one.
    private static var longestMemory: TimeInterval { 10 }
    /// The first picture of a stream is large and late, and brings along what
    /// was behind it. Only what comes after that counts.
    private static var startLasts: TimeInterval { 0.05 }
    /// An arrival is no better than this as the time of a picture whose host
    /// tells none.
    private static var unsure: TimeInterval { 0.004 }

    // The offset.
    static var longestDelay: TimeInterval { 0.12 }
    /// How much more than a refresh there has to be to spare. With less the
    /// offset goes up and down.
    private static var spare: TimeInterval { 0.003 }
    private static var calmLasts: TimeInterval { 0.5 }
    /// How fast the offset follows where in the refresh its pictures fall: the
    /// two clocks drift, and 50 pictures a second never fit 60 refreshes.
    private static var follows: Double { 1.0 / 16 }

    /// The host's shortest step. A longer refresh is Low Power Mode's: every
    /// second picture is one too many, and with the steps counted in this one
    /// it is always the same one of two that goes.
    private static var tick: TimeInterval { 1.0 / 60 }
    /// A longer step of the host's than this: it had nothing to send. A pause,
    /// and no stutter.
    private static var silence: TimeInterval { 0.1 }
    /// Something that moves brings the next picture within two refreshes.
    private static var aloneAfter: TimeInterval { 0.05 }
    private static var jump: TimeInterval { 0.1 }

    /// The most that waits, in bytes. The nine places need 56 million at 1920
    /// by 1080. At 3840 by 2160 there is room for four, and the delay is so
    /// much shorter.
    static var room: Int { 100_000_000 }
    static var fewestPlaces: Int { 2 }
    /// The longest delay at 60 a second, and one for the refresh to come.
    static var mostPlaces: Int { 9 }

    /// By their time. The last is the newest.
    private(set) var waiting: [Waiting] = []
    /// The beginning of a refresh minus the time of its picture. Nil until
    /// there was one.
    private var offset: TimeInterval?
    private var slices: [Slice] = []
    private var least = 0.0
    private var latest = 0.0
    /// The lateness the offset grows to, and the one that holds it.
    private var up = 0.0
    private var keep = 0.0
    /// What joins the host's time on after a jump.
    private var shift = 0.0
    private var stream: Int?
    private var newest: (time: TimeInterval, arrivedAt: TimeInterval)?
    /// The time of the picture on the glass, and of the one before it.
    private var shown: TimeInterval?
    private var shownBefore: TimeInterval?
    private var places = Self.mostPlaces
    /// Since when there is a refresh to spare.
    private var calmSince: TimeInterval?
    /// Refreshes that have begun since a new picture was last taken.
    private var refreshesSinceNew = 0

    /// Nil until a picture went out.
    var pace: VNCVideoPace? {
        offset.map { VNCVideoPace(delay: $0 - least, lateness: up - least, latest: latest - least) }
    }

    // MARK: A picture has come

    /// Returns how many pictures were let go for it, itself included: one that
    /// is older than what is on the glass is not shown any more.
    mutating func add(_ picture: Picture, hostTime: RemoteVideoPicture.HostTime?, byteCount: Int,
                      at now: TimeInterval) -> Int {
        let host = hostTime?.seconds ?? now
        var time = host + shift
        // The first picture of any stream is late. Joined on as if it were in
        // time, it would make all the others look quick.
        if hostTime?.stream != stream, waiting.isEmpty { slices = [] }
        if let newest, hostTime?.stream != stream || time < newest.time - Self.jump || now - time < least - Self.jump {
            shift += newest.time + max(now - newest.arrivedAt, 0.001) - time
            time = host + shift
        }
        stream = hostTime?.stream
        measure(now - time + (hostTime == nil ? Self.unsure : 0), at: now)
        if time > newest?.time ?? -.infinity { newest = (time, now) }
        if let shown, time <= shown { return 1 }
        places = max(Self.fewestPlaces, min(Self.mostPlaces, Self.room / max(1, byteCount)))
        let index = waiting.lastIndex { $0.time <= time }.map { $0 + 1 } ?? 0
        waiting.insert(Waiting(picture: picture, arrivedAt: now, time: time, byteCount: byteCount), at: index)
        return dropBeyondRoom()
    }

    private mutating func measure(_ late: TimeInterval, at now: TimeInterval) {
        while let first = slices.first, now - first.begin > Self.longestMemory { slices.removeFirst() }
        if slices.count == 1, now - slices[0].begin < Self.startLasts { slices[0].greatest = late }
        let last = slices.count - 1
        if last >= 0, belongs(to: slices[last], at: now) {
            slices[last].least = min(slices[last].least, late)
            slices[last].greatest = max(slices[last].greatest, late)
            slices[last].count += 1
        } else {
            slices.append(Slice(begin: now, least: late, greatest: late))
            if slices.count > Self.sliceCount { slices.removeFirst() }
        }

        least = slices.suffix(Self.quickestCount).reduce(.infinity) { min($0, $1.least) }
        var second = -TimeInterval.infinity, third = second
        latest = second
        for slice in slices {
            if slice.greatest > latest {
                (latest, second, third) = (slice.greatest, latest, second)
            } else if slice.greatest > second {
                (second, third) = (slice.greatest, second)
            } else {
                third = max(third, slice.greatest)
            }
        }
        // So many of the greatest may be chance: one more with each second, and
        // never all there are.
        let chance = min(slices.count - 1, Int(now - slices[0].begin))
        up = chance == 0 ? latest : chance == 1 ? second : third
        keep = chance == 0 ? latest : second
    }

    private func belongs(to slice: Slice, at now: TimeInterval) -> Bool {
        let age = now - slice.begin
        if age < Self.sliceLasts || slice.count < Self.sliceNeeds && age < Self.sliceLastsAtMost { return true }
        guard let newest else { return false }
        return age < 2 * Self.sliceLasts && now - newest.arrivedAt < Self.burst
    }

    // MARK: A refresh

    /// A refresh of the display begins. Until a picture is taken for it, it
    /// shows the one before once more.
    mutating func refreshBegins() {
        refreshesSinceNew += 1
    }

    /// Whether a picture goes out with the refresh that began at `now`. One
    /// that waits for a later one is no reason to draw. `refresh`: how long
    /// one lasts at the link's rate now.
    mutating func isDue(at now: TimeInterval, refresh: TimeInterval) -> Bool {
        settle(at: now, refresh: refresh) > 0
    }

    /// The picture for that refresh, taken out of the queue.
    mutating func take(at now: TimeInterval, refresh: TimeInterval) -> Choice {
        let count = settle(at: now, refresh: refresh)
        guard count > 0, let offset else { return Choice() }
        let next = waiting[count - 1]
        var choice = Choice(next: next, dropped: count - 1)
        // One on its own that goes out before its time says nothing about it.
        let phase = now - next.time - offset
        let half = min(refresh, Self.tick) / 2
        if phase >= -half - 1e-9, phase <= half {
            self.offset = offset + (followsSilence ? phase : phase * Self.follows)
        }
        if let shown, next.time - shown <= Self.silence { choice.doubled = max(0, refreshesSinceNew - 1) }
        waiting.removeFirst(count)
        shownBefore = shown
        shown = next.time
        refreshesSinceNew = 0
        return choice
    }

    /// The picture that was taken could not be drawn: it waits on, and goes
    /// out at the next refresh, unless a newer one is due by then. Returns how
    /// many were let go.
    mutating func putBack(_ picture: Waiting) -> Int {
        waiting.insert(picture, at: 0)
        shown = shownBefore
        refreshesSinceNew += 1
        return dropBeyondRoom()
    }

    mutating func removeAll() {
        self = Self()
    }

    /// Moves the offset if this refresh is the time for it. Returns how many
    /// of the pictures that wait are due.
    private mutating func settle(at now: TimeInterval, refresh: TimeInterval) -> Int {
        guard let first = waiting.first else { return 0 }
        let step = min(refresh, Self.tick)
        // What is due before this goes out with this refresh.
        let half = now + step / 2
        let most = least + min(Self.longestDelay + step / 2, Double(places) * Self.tick)
        let up = min(self.up, most - step), keep = min(self.keep, most - step)
        var offset = self.offset ?? now - first.time
        if followsSilence, !(up <= offset && offset <= keep + step) {
            offset = up + step / 2
            calmSince = nil
        }

        // The oldest was due a refresh ago, and came after that. The newest one
        // that covers the others and is not beyond the bound sets the offset,
        // or else the oldest that is not beyond it. (After a refresh that the
        // main thread was too busy for, that changes nothing.)
        if half - first.time - offset >= refresh {
            let bound = min(up + max(refresh, Self.tick), most) + 0.001
            let next = waiting.last { now - $0.time <= bound && now - $0.time >= up }
                ?? waiting.first { now - $0.time <= bound }
            if let next, now - next.time > offset {
                offset = now - next.time
                calmSince = nil
            }
        }

        var due = 0
        for picture in waiting where picture.time + offset <= half { due += 1 }
        if offset <= keep + step + Self.spare {
            calmSince = nil
        } else {
            let since = calmSince ?? now
            calmSince = since
            let wait = offset > most + 0.02 ? 0 : due > 0 ? Self.calmLasts : Self.calmLasts / 2
            if due < waiting.count, now - since >= wait,
               now - waiting[due].time >= max(keep + Self.spare, offset - refresh - 0.001) {
                offset = now - waiting[due].time
                calmSince = now
                due += 1
            }
        }
        if due == 0, waiting.count == 1, followsSilence, now - first.arrivedAt >= Self.aloneAfter { due = 1 }
        self.offset = offset
        return due
    }

    /// The host had nothing to send before the next picture.
    private var followsSilence: Bool {
        guard let first = waiting.first, let shown else { return true }
        return first.time - shown > Self.silence
    }

    private mutating func dropBeyondRoom() -> Int {
        var bytes = waiting.reduce(0) { $0 + $1.byteCount }
        var dropped = 0
        while waiting.count > Self.mostPlaces || waiting.count > Self.fewestPlaces && bytes > Self.room {
            bytes -= waiting.removeFirst().byteCount
            dropped += 1
        }
        return dropped
    }
}
#endif
