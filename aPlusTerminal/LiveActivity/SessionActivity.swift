import ActivityKit
import WidgetKit
import Foundation
import UIKit

/// Live Activity lifecycle (§4.5): starts when the first session connects,
/// updates on add/remove/state change, and represents **open app sessions**,
/// not live sockets — a suspended session renders as "Paused" and keeps the
/// Activity alive. It ends only when the last session is *closed* (zero-state
/// grace wind-down), on foreground termination (willTerminate), or when a
/// fresh launch adopts an orphan whose sessions no longer exist (the
/// force-quit-while-suspended cleanup, via the launch-time zero push).
///
/// Two lifecycle traps this must survive:
/// - The app gets suspended: an in-process grace timer never fires, so
///   dismissal is delegated to ActivityKit via `dismissalPolicy: .after`,
///   and the final paused push must carry an hours-long staleDate — no
///   process is left alive to refresh it.
/// - The app relaunches (update, crash): the previous process's Activity
///   outlives it — adopt one survivor and end any extras, or the on-screen
///   Activity is an orphan nobody updates.
@MainActor
final class SessionActivityController {
    typealias Update = @MainActor (
        Activity<SessionActivityAttributes>, ActivityContent<SessionActivityAttributes.ContentState>
    ) async -> Void

    /// The manager resolves both consent and the connected session at the
    /// point of use. A controller without a source never shows a warning.
    var usageWarningForSession: (UUID) -> Date? = { _ in nil }
    private let submitUpdate: Update

    static let graceWindow: TimeInterval = 300
    /// Force-killing the app leaves the Activity orphaned with no way to end
    /// it (iOS gives no on-kill hook). Content older than this renders as
    /// stale in the widget instead of pretending sessions are still live.
    /// Applies while at least one session is live — the heartbeat below keeps
    /// bumping the horizon for as long as the process runs.
    static let staleWindow: TimeInterval = 600
    /// Stale horizon for content whose open sessions are ALL paused. The
    /// final push before iOS suspends the process carries this: nothing runs
    /// afterwards to heartbeat the Activity, yet the paused sessions are
    /// genuinely open and reattachable for as long as the suspended app stays
    /// alive — a minutes-scale horizon would falsely mark them stale. Four
    /// hours balances that against the one case nothing can catch in the
    /// moment: a force-quit while suspended (iOS delivers no willTerminate to
    /// a suspended app), whose orphan renders stale after this window and is
    /// ended for real by the next launch's reconcile.
    static let pausedStaleWindow: TimeInterval = 4 * 60 * 60

    private var activity: Activity<SessionActivityAttributes>?
    /// Watches the tracked Activity's state stream for an end the app did not
    /// initiate — a user swipe-dismiss or a system cap ends the Activity
    /// behind our back, and without noticing it the stale non-nil handle
    /// blocks `needsStart` forever: every later refresh happily enqueues
    /// updates onto a dead Activity and the card can never come back until a
    /// full app restart. Stored alongside the handle and swapped with it in
    /// `track(_:)` only, so an observer can never outlive its Activity swap
    /// and clear a successor's handle.
    private var activityStateObserver: Task<Void, Never>?
    /// Test seam: the id of the Activity the controller believes it owns
    /// (nil once an external end has been noticed and the handle dropped).
    var trackedActivityID: String? { activity?.id }
    /// Last content pushed to ActivityKit — also the regression-test seam.
    private(set) var lastPushedState: SessionActivityAttributes.ContentState?
    /// staleDate of the last content built for ActivityKit — test seam for
    /// the live-vs-paused stale-horizon choice (mirrors `lastPushedState`).
    private(set) var lastPushedStaleDate: Date?
    /// Count of mutations actually dispatched to ActivityKit. Test seam for the
    /// de-duplication below — identical content must not burn the update budget.
    private(set) var pushCount = 0

    /// Serializes async ActivityKit mutations. `refreshActivity` fires from many
    /// sites in quick succession (state changes, agent transitions, open/close),
    /// and unstructured `Task`s do **not** preserve submission order — two rapid
    /// updates could otherwise apply out of order and strand the Live Activity on
    /// stale content (the same reorder hazard the terminal byte outbox fixes).
    /// Chaining each mutation behind the previous one guarantees FIFO ordering.
    private var applyTask: Task<Void, Never>?

    private func enqueue(_ op: @escaping @MainActor () async -> Void) {
        let previous = applyTask
        applyTask = Task { @MainActor in
            await previous?.value
            await op()
        }
    }

    private func enqueueUpdate(
        _ content: ActivityContent<SessionActivityAttributes.ContentState>,
        to activity: Activity<SessionActivityAttributes>
    ) {
        let submit = submitUpdate
        enqueue { [weak self] in
            // Consent may have changed while an earlier ActivityKit update
            // was in flight. Never add or extend a warning on a queued write.
            guard let deadline = content.state.usageWarningUntil else {
                await submit(activity, content)
                return
            }
            var state = content.state
            state.updateUsageWarning(at: .now) { id in
                guard let self, self.activity?.id == activity.id,
                      self.lastPushedState?.usageWarningTarget == id,
                      let current = self.usageWarningForSession(id) else { return nil }
                return min(deadline, current)
            }
            await submit(activity, ActivityContent(state: state, staleDate: content.staleDate,
                                                    relevanceScore: content.relevanceScore))
        }
    }

    /// While the app is alive with active sessions, the current content is
    /// re-pushed on this cadence so a live-but-idle session never reaches
    /// `staleWindow` and renders as "stale". Must be < staleWindow. A force-quit
    /// app stops firing this (its tasks die with it), so the staleDate still
    /// elapses for genuine death — force-quit detection is preserved.
    private let heartbeatInterval: TimeInterval
    private var heartbeatTask: Task<Void, Never>?
    private var nextHeartbeatAt: Date?
    /// Retained so it can be deregistered; otherwise the block-based observer
    /// outlives the controller with no way to remove it.
    private var terminateObserver: NSObjectProtocol?

    init(heartbeatInterval: TimeInterval = 240,
         submitUpdate: @escaping Update = { activity, content in await activity.update(content) }) {
        self.heartbeatInterval = heartbeatInterval
        self.submitUpdate = submitUpdate
        let survivors = Activity<SessionActivityAttributes>.activities
        track(survivors.first)
        for orphan in survivors.dropFirst() {
            Task { await orphan.end(nil, dismissalPolicy: .immediate) }
        }

        // Force-quit from the app switcher: a *suspended* app dies silently
        // (the stale treatment covers that), but an app that's foreground or
        // still inside the background grace task receives willTerminate —
        // end the Activity before the process goes away. The work runs on a
        // detached task (main is the thread being torn down) with a short
        // blocking wait, which is acceptable in a dying process.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { _ in
            // The widget's snapshot dies with the sessions. Ending the
            // Activity below already tells the LOCK screen the truth; without
            // this line the HOME screen kept lying — the App Group file still
            // said "connected", so the widget showed green LIVE rows for a
            // process that no longer existed, for up to the full stale window.
            // A local file write, so it goes first: it cannot be cut short by
            // the terminate deadline the Activity IPC below races.
            SessionSnapshotStore.write([])
            WidgetCenter.shared.reloadTimelines(ofKind: LiveSessionsWidgetKind)
            // Best-effort: the system gives ~5s on terminate. The 3s wait may
            // not always flush under IPC pressure, but a force-quit orphan is
            // also covered by the staleDate mechanism above.
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                for activity in Activity<SessionActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 3)
        }
    }

    deinit {
        activityStateObserver?.cancel()
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    /// Single write path for the Activity handle. Swapping the external-end
    /// observer atomically with the handle it watches makes it impossible to
    /// leak an observer across an Activity swap: a new request/adopt always
    /// cancels the previous observer, and the identity guard below covers a
    /// terminal state the stream had already buffered for a replaced task.
    private func track(_ newActivity: Activity<SessionActivityAttributes>?) {
        activityStateObserver?.cancel()
        activityStateObserver = nil
        activity = newActivity
        guard let newActivity else { return }
        activityStateObserver = Task { @MainActor [weak self] in
            for await state in newActivity.activityStateUpdates {
                // `.stale` is a rendering hint, not a lifecycle end.
                guard state == .ended || state == .dismissed else { continue }
                // Never clear a successor's handle: by the time this
                // delivers, a newer Activity may already be tracked.
                guard !Task.isCancelled, let self,
                      self.activity?.id == newActivity.id else { return }
                self.dropDeadHandle()
                return
            }
        }
    }

    /// The tracked Activity was ended behind the app's back. Drop the dead
    /// handle (and its observer) so the next refresh sees `activity == nil`,
    /// takes the `needsStart` path, and re-requests the card while sessions
    /// are live — previously this required a full app restart.
    private func dropDeadHandle() {
        track(nil)
        stopHeartbeat()
    }

    /// Ground-truth reconcile against ActivityKit, called on foreground. The
    /// state-stream observer cannot run while the process is suspended (the
    /// stream only delivers on resume), so an end that happened in the
    /// background — user swipe-dismiss, system cap — is reconciled here
    /// deterministically instead of racing the stream: if the tracked
    /// Activity is gone from `Activity.activities` or sits in a terminal
    /// state, the handle is dropped BEFORE the foreground refresh runs, so
    /// that refresh re-requests for the still-open sessions.
    func reconcileExternalEnd() {
        guard let activity else { return }
        let stillListed = Activity<SessionActivityAttributes>.activities
            .contains { $0.id == activity.id }
        if !stillListed || activity.activityState == .ended || activity.activityState == .dismissed {
            dropDeadHandle()
        }
    }

    func update(with summaries: [SessionActivityAttributes.SessionSummary]) {
        var state = SessionActivityAttributes.ContentState.make(from: summaries)
        state.updateUsageWarning(at: .now, using: usageWarningForSession)
        apply(state)
    }

    func refreshUsageWarning() {
        guard var state = lastPushedState else { return }
        state.updateUsageWarning(at: .now, using: usageWarningForSession)
        // Consent and expiry update an existing Activity. They must not
        // resurrect one the user dismissed while the terminal stayed open.
        guard activity != nil else {
            lastPushedState = state
            return
        }
        apply(state)
    }

    private func apply(_ state: SessionActivityAttributes.ContentState) {
        // Coalesce no-ops: refreshActivity fires on every session/agent event,
        // many of which produce byte-identical content. Re-pushing the same
        // state wastes ActivityKit's update budget and can throttle later real
        // updates. Always fall through, though, when an Activity still needs to
        // be (re)started — otherwise a failed first request would never retry.
        let needsStart = state.activeCount > 0 && activity == nil
        if state == lastPushedState && !needsStart { return }

        // A steady stream of identical readings slides the warning's expiry.
        // Carry just the latest extension on the existing heartbeat if the
        // published warning lasts that long. All other changes push now.
        if let nextHeartbeatAt, nextHeartbeatAt > .now,
           var previous = lastPushedState, let published = previous.usageWarningUntil,
           published > nextHeartbeatAt, let extended = state.usageWarningUntil, extended > published {
            previous.usageWarningUntil = extended
            if previous == state { return }
        }
        let content = makeContent(for: state)
        lastPushedState = content.state

        if state.activeCount > 0 {
            if let activity {
                pushCount += 1
                enqueueUpdate(content, to: activity)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                // Sweep anything still on screen (an ended-but-undismissed
                // zero state, an orphan from a previous launch) so exactly one
                // Activity exists. The sweep enumerates only the *pre-existing*
                // activities, so the new request below is never in that set; the
                // request stays synchronous (not enqueued) so `activity` is set
                // immediately and a rapid second update can't double-request.
                for stale in Activity<SessionActivityAttributes>.activities {
                    let stale = stale
                    enqueue { await stale.end(nil, dismissalPolicy: .immediate) }
                }
                track(try? Activity.request(
                    attributes: SessionActivityAttributes(),
                    content: content
                    // No pushType: local-only, zero-data posture.
                ))
                // Only count a push that actually started an Activity — a failed
                // request (activities disabled, per-app limit) leaves activity nil.
                if activity != nil { pushCount += 1 }
            }
        } else if let activity {
            // Zero open sessions: only the user closing the last session (or
            // the launch-time reconcile of an adopted orphan whose sessions
            // no longer exist) reaches here — suspended sessions still count
            // above. Show the truthful zero state during the grace window,
            // then let the system dismiss it — works even while suspended.
            // track(nil) also cancels the observer BEFORE the end below
            // runs, so our own wind-down never reads as an external end.
            track(nil)
            pushCount += 1
            enqueue {
                await activity.end(
                    content,
                    dismissalPolicy: .after(Date(timeIntervalSinceNow: Self.graceWindow))
                )
            }
        }

        // Keep an idle-but-live Activity fresh; stop once there's nothing live.
        if self.activity != nil {
            startHeartbeat()
        } else {
            stopHeartbeat()
        }
    }

    /// Builds the content to push: live content gets the short `staleWindow`
    /// (the heartbeat keeps bumping it), all-paused content gets
    /// `pausedStaleWindow` — the process is about to be suspended and this
    /// push is the last one until foreground, so a short horizon would mark a
    /// genuinely open, reattachable session as stale within minutes.
    private func makeContent(
        for state: SessionActivityAttributes.ContentState
    ) -> ActivityContent<SessionActivityAttributes.ContentState> {
        var state = state
        if !state.showsUsageWarning(isStale: false, at: .now) { state.usageWarningUntil = nil }
        let window = state.allPaused ? Self.pausedStaleWindow : Self.staleWindow
        let staleDate = Date(timeIntervalSinceNow: window)
        lastPushedStaleDate = staleDate
        return ActivityContent(state: state, staleDate: staleDate)
    }

    /// Re-push the current content on a cadence so a connected-but-idle session
    /// (no state/agent events) doesn't slide past `staleWindow` and render as
    /// stale. Bypasses the `update(with:)` coalescing on purpose — the intent is
    /// to bump the stale window, not to change state. Reset on every real push.
    private func startHeartbeat() {
        heartbeatTask?.cancel()
        let interval = heartbeatInterval
        nextHeartbeatAt = Date(timeIntervalSinceNow: interval)
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self, self.activity != nil else { return }
                self.nextHeartbeatAt = Date(timeIntervalSinceNow: interval)
                self.refreshStaleHorizon()
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        nextHeartbeatAt = nil
    }

    /// Publish the latest content, including any deferred warning extension,
    /// with a fresh staleDate. Also called on foreground after a freeze (where the
    /// heartbeat couldn't fire): `update(with:)` would coalesce away an
    /// unchanged session list and leave the stale horizon where it was.
    func refreshStaleHorizon() {
        guard let activity, var state = lastPushedState, state.activeCount > 0 else { return }
        state.updateUsageWarning(at: .now, using: usageWarningForSession)
        let content = makeContent(for: state)
        lastPushedState = content.state
        pushCount += 1
        enqueueUpdate(content, to: activity)
    }

    /// Awaits every queued ActivityKit mutation. Called at the tail of the
    /// background grace window, after sessions are suspended: the final
    /// *paused* update enqueued by that suspend (paused summaries + the long
    /// `pausedStaleWindow` horizon) must be submitted while the process still
    /// has background time — once iOS suspends us nothing runs until
    /// foreground, and the Activity would keep claiming connected sessions
    /// whose sockets are gone. Safe to call with an empty queue.
    func flushActivityUpdates() async {
        await applyTask?.value
    }

    /// Test-only: immediate teardown for deterministic assertions. Runtime
    /// teardown goes through `update(with:)`'s graceful zero-state + system
    /// dismissal instead, so this is intentionally not wired to `closeAll()`.
    func endNow() async {
        // Drop any queued mutations so a late update can't resurrect the
        // Activity after we've torn it down.
        stopHeartbeat()
        applyTask?.cancel()
        applyTask = nil
        track(nil)
        for current in Activity<SessionActivityAttributes>.activities {
            await current.end(nil, dismissalPolicy: .immediate)
        }
    }
}
