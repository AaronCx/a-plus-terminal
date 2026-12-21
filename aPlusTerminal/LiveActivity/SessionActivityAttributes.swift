import ActivityKit
import Foundation

/// Shared between the app and the widget extension. Local-only Activity —
/// no push tokens, no remote updates (zero-data posture, §4.5).
struct SessionActivityAttributes: ActivityAttributes {
    struct SessionSummary: Codable, Hashable, Identifiable {
        var id: UUID
        var name: String
        /// "connected" / "suspended" / "reconnecting" / "connecting"
        var state: String
        var startedAt: Date
        /// "working" / "waiting" when an agent is detected in the session's
        /// output, nil otherwise. Optional so payloads from older builds decode.
        var agentStatus: String?
        /// Detected agent's display name (e.g. "Claude Code"); nil → "Agent".
        /// Optional (default nil) so older payloads and call sites still work.
        var agentName: String? = nil
        /// Asset name of the agent's mascot mark ("agent-claude-code"), nil
        /// when the setting is off or no agent is detected — the renderer
        /// falls back to the terminal glyph. Additive for older payloads.
        var agentIconName: String? = nil

        var isConnected: Bool { state == "connected" }
        /// Paused-but-open: the socket was suspended (backgrounded past the
        /// iOS allowance, or a failed connect), but the app session is still
        /// open and reattachable — it renders as "Paused", never disappears.
        var isPaused: Bool { state == "suspended" }
        var agentLabel: String? {
            guard let agentStatus else { return nil }
            let who = agentName ?? "Agent"
            switch agentStatus {
            case "working": return "\(who): working…"
            case "waiting": return "\(who): waiting for input"
            default: return nil
            }
        }
        var agentIsWaiting: Bool { agentStatus == "waiting" }
    }

    struct ContentState: Codable, Hashable {
        /// OPEN order — first-opened at the top — capped at 3 for the
        /// expanded Island view.
        ///
        /// This was newest-first, and with several sessions up it put the
        /// LATEST one where the user's first session belongs. Rows in a list
        /// of otherwise-identical server names are identified by position —
        /// "my first session is the top one" — so a tap on the top row landed
        /// in whichever session happened to be youngest. The user counts
        /// sessions in the order they opened them; the Activity now does too.
        var sessions: [SessionSummary]
        /// Count of *open* sessions (connected, connecting, reconnecting, or
        /// paused) — everything except closed. Named "active" for payload
        /// compatibility with older builds.
        var activeCount: Int
        /// How many of the `activeCount` open sessions are paused, counted
        /// over ALL of them (not just the capped top 3). Optional so payloads
        /// from older builds decode.
        var pausedCount: Int? = nil

        /// The app can opt in to a generic warning. Its expiry is the only
        /// usage value shared with ActivityKit.
        var usageWarningUntil: Date? = nil

        var hasWaitingAgent: Bool { sessions.contains(where: \.agentIsWaiting) }

        /// The compact Island opens the first session. Its trailing slot
        /// belongs to a waiting agent before it can show a usage warning.
        var usageWarningTarget: UUID? {
            guard activeCount > 0, let primary = sessions.first, primary.isConnected,
                  !hasWaitingAgent else { return nil }
            return primary.id
        }

        func showsUsageWarning(isStale: Bool, at date: Date) -> Bool {
            guard !isStale, let usageWarningUntil, usageWarningTarget != nil else { return false }
            let remaining = usageWarningUntil.timeIntervalSince(date)
            return remaining > 0 && remaining <= 5 * 60
        }

        mutating func updateUsageWarning(at date: Date, using warningForSession: (UUID) -> Date?) {
            guard let target = usageWarningTarget else {
                usageWarningUntil = nil
                return
            }
            usageWarningUntil = warningForSession(target)
            if !showsUsageWarning(isStale: false, at: date) { usageWarningUntil = nil }
        }

        /// Open order (oldest first), top 3, with the totals preserved in
        /// `activeCount` and `pausedCount`. `startedAt` is set once at session
        /// init and never on reconnect, so this order cannot shuffle while
        /// sessions live — the tie-break by id only pins two sessions opened
        /// in the same instant (tests do this; fingers cannot).
        static func make(from summaries: [SessionSummary]) -> ContentState {
            let sorted = summaries.sorted {
                ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString)
            }
            return ContentState(
                sessions: Array(sorted.prefix(3)),
                activeCount: summaries.count,
                pausedCount: summaries.filter(\.isPaused).count
            )
        }

        /// Every open session is paused — the shape the background suspend
        /// leaves behind. Drives the hours-long stale horizon on the final
        /// pre-suspension push (no process is left alive to refresh it) and
        /// the "paused" phrasing in the lock-screen header. False at zero
        /// sessions: that is the end path, not the paused path.
        var allPaused: Bool {
            activeCount > 0 && (pausedCount ?? 0) == activeCount
        }

        /// Where a single-target tap (compact / minimal Island) lands: the
        /// top row — the user's FIRST session, same as the list order, so
        /// every presentation of the Activity agrees on what "the top
        /// session" means.
        var primarySessionID: UUID? {
            sessions.first?.id
        }
    }

    /// Agent status to surface in the Live Activity. Only a *connected*
    /// session can show a live agent — a reconnecting / suspended / closed
    /// session must not keep displaying "Claude: working…" or "waiting for
    /// input", since the stream that produced that reading is gone.
    static func resolvedAgentStatus(sessionState: String, monitorStatus: String?) -> String? {
        sessionState == "connected" ? monitorStatus : nil
    }
}

extension SessionActivityAttributes.ContentState {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try values.decode([SessionActivityAttributes.SessionSummary].self, forKey: .sessions)
        activeCount = try values.decode(Int.self, forKey: .activeCount)
        pausedCount = try values.decodeIfPresent(Int.self, forKey: .pausedCount)
        usageWarningUntil = try? values.decode(Date.self, forKey: .usageWarningUntil)
    }
}

extension URL {
    /// aplusterminal://session/<uuid> deep link for a session (§4.5 tap targets).
    static func sessionDeepLink(id: UUID) -> URL {
        URL(string: "aplusterminal://session/\(id.uuidString)")!
    }
}
