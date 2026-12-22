// Beta-only (`MESHYY`), like PlusARD: no other backend sends video.
#if MESHYY
import Foundation

/// Decides which video picture goes on the glass at each refresh.
///
/// Pictures come at the host's 60 a second and refreshes at the phone's, and
/// the two clocks drift. Showing whatever is newest looks simple and is
/// uneven: for as long as arrivals and refreshes fall together, a picture
/// that comes a millisecond early or late makes one refresh find two and the
/// next none. In a simulated minute with 3 ms of jitter that was some 220
/// pictures dropped and as many doubled, at any drift.
///
/// So up to two pictures wait and go out in the order they came. The second
/// place absorbs the jitter, and a drift costs one picture each time the
/// clocks have moved past each other by a whole refresh: 0 to 4 in the same
/// minute. With a third picture the oldest goes: a sink that is behind shows
/// the newest.
///
/// A picture that waits behind another costs a refresh of delay. When the
/// spare one has been there early enough for a second, it was not needed, and
/// the older one is let go.
///
/// In Low Power Mode the system holds the link at 30. Every second picture is
/// then one too many, and which ones go must not be left to the jitter (the
/// picture would move by three and then by one): two pictures share a place,
/// the newer one takes it, and the places go out as before.
struct VNCVideoPacer<Picture> {
    struct Waiting {
        let picture: Picture
        let arrivedAt: TimeInterval
        /// How many pictures have come for this place. It is the newest.
        var count = 1
    }

    struct Choice {
        /// Nil: nothing new for this refresh.
        var next: Waiting?
        /// Pictures let go without having been shown.
        var dropped = 0
        /// Refreshes that showed the picture before `next` once more.
        var doubled = 0
    }

    static var capacity: Int { 2 }
    /// How long before a refresh the spare picture has to be there to count
    /// as early: more than the decoder's and a good network's jitter.
    static var spareLead: TimeInterval { 0.004 }
    static var spareRefreshes: Int { 60 }
    /// After a longer gap than this the host had nothing to send: a pause,
    /// and no stutter.
    static var longestStutter: TimeInterval { 0.1 }
    /// Refreshes this far apart are those of a link that is held back. At 60
    /// a second every picture has its own.
    static var slowRefresh: TimeInterval { 1.0 / 40 }
    /// The arrivals the stream's rate is worked out from: enough to even out
    /// the jitter, few enough to notice a change within half a second.
    static var rateWindow: Int { 32 }

    private(set) var waiting: [Waiting] = []
    private var picturesPerPlace = 1
    private var arrivals: [TimeInterval] = []
    private var refreshesWithSpare = 0
    /// Refreshes that have begun since a new picture was last taken.
    private var refreshesSinceNew = 0
    private var lastTakenAt: TimeInterval?

    /// Returns how many pictures were let go for it (0 or 1).
    mutating func add(_ picture: Picture, at now: TimeInterval) -> Int {
        if let last = arrivals.last, now - last > Self.longestStutter { arrivals.removeAll() }
        arrivals.append(now)
        if arrivals.count > Self.rateWindow { arrivals.removeFirst() }

        if let last = waiting.last, last.count < picturesPerPlace {
            waiting[waiting.count - 1] = Waiting(picture: picture, arrivedAt: now, count: last.count + 1)
            return 1
        }
        waiting.append(Waiting(picture: picture, arrivedAt: now))
        return dropBeyondCapacity()
    }

    /// A refresh of the display begins. Until a picture is taken for it, it
    /// shows the one before once more.
    mutating func refreshBegins() {
        refreshesSinceNew += 1
    }

    /// The picture for the refresh that has begun, taken out of the queue.
    /// `refresh`: how long one lasts at the link's rate now.
    mutating func take(at now: TimeInterval, refresh: TimeInterval) -> Choice {
        var choice = Choice()
        choice.dropped = setPicturesPerPlace(for: refresh)
        guard let newest = waiting.last else {
            refreshesWithSpare = 0
            return choice
        }
        let hasSpare = waiting.count == Self.capacity && newest.count >= picturesPerPlace
            && now - newest.arrivedAt >= Self.spareLead
        refreshesWithSpare = hasSpare ? refreshesWithSpare + 1 : 0
        if refreshesWithSpare >= Self.spareRefreshes {
            waiting.removeFirst()
            choice.dropped += 1
            refreshesWithSpare = 0
        }
        choice.next = waiting.removeFirst()
        if let lastTakenAt, now - lastTakenAt <= Self.longestStutter {
            choice.doubled = max(0, refreshesSinceNew - 1)
        }
        refreshesSinceNew = 0
        lastTakenAt = now
        return choice
    }

    /// The picture that was taken could not be drawn: it waits on, unless two
    /// newer ones came meanwhile. Returns how many were let go.
    mutating func putBack(_ picture: Waiting) -> Int {
        waiting.insert(picture, at: 0)
        refreshesSinceNew += 1
        return dropBeyondCapacity()
    }

    mutating func removeAll() {
        self = Self()
    }

    /// Two when the link is held back and pictures come about twice as fast
    /// as it can show them; so it is taken to be until two have come. Returns
    /// how many pictures went when two that had a place each now share one.
    private mutating func setPicturesPerPlace(for refresh: TimeInterval) -> Int {
        if refresh < Self.slowRefresh {
            picturesPerPlace = 1
        } else if let first = arrivals.first, let last = arrivals.last {
            picturesPerPlace = refresh * Double(max(1, arrivals.count - 1)) > (last - first) * 1.5 ? 2 : 1
        }
        guard waiting.count == 2, waiting[0].count + waiting[1].count <= picturesPerPlace else { return 0 }
        waiting = [Waiting(picture: waiting[1].picture, arrivedAt: waiting[1].arrivedAt, count: 2)]
        return 1
    }

    private mutating func dropBeyondCapacity() -> Int {
        guard waiting.count > Self.capacity else { return 0 }
        waiting.removeFirst()
        return 1
    }
}
#endif
