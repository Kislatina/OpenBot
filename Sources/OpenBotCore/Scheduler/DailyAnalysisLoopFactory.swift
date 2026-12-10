import Foundation

/// Builds the two built-in Daily Analysis system loops (morning and evening sweeps).
///
/// Each sweep is a normal `agent_turn` proactive loop at a user-configurable local time.
/// The loops run at the exact configured times even inside global quiet hours
/// (`respectQuietHours == false`): the owner picked these times in Settings, and a sweep is
/// silent unless it finds something that needs attention — it must not be deferred to the
/// end of quiet hours. Call escalation is always off; a sweep never rings the owner.
/// If the Mac is asleep/off at sweep time, the scheduler's missed-run handling fires the
/// loop once at the next opportunity (catch-up), and the injected sweep window
/// (`[SWEEP WINDOW]` in `AppState.executeProactiveLoop`) expands to cover the whole gap
/// since the previous successful sweep.
public enum DailyAnalysisLoopFactory {

    public enum SweepKind: String, Equatable, Sendable, CaseIterable {
        case morning
        case evening

        /// Stable marker embedded at the end of the seeded loop prompt. Used to recognise
        /// Daily Analysis loops among user-created loops and to inject the sweep snapshot.
        public var promptMarker: String {
            "[system:daily-analysis-\(rawValue)]"
        }

        public var loopName: String {
            switch self {
            case .morning: "Daily Analysis — Morning"
            case .evening: "Daily Analysis — Evening"
            }
        }
    }

    public static func systemKind(of loop: ProactiveLoop) -> SweepKind? {
        for kind in SweepKind.allCases where loop.prompt.contains(kind.promptMarker) {
            return kind
        }
        return nil
    }

    public static func isDailyAnalysisLoop(_ loop: ProactiveLoop) -> Bool {
        systemKind(of: loop) != nil
    }

    /// Expected daily schedule for a sweep kind under the given config.
    public static func expectedSchedule(for kind: SweepKind, config: DailyAnalysisConfig) -> ProactiveLoopSchedule {
        switch kind {
        case .morning:
            let time = config.resolvedMorningTime
            return .daily(hour: time.hour, minute: time.minute, weekdays: nil)
        case .evening:
            let time = config.resolvedEveningTime
            return .daily(hour: time.hour, minute: time.minute, weekdays: nil)
        }
    }

    /// Create requests for both sweeps, in morning → evening order.
    public static func makeRequests(config: DailyAnalysisConfig) -> [(kind: SweepKind, request: ProactiveLoopCreateRequest)] {
        SweepKind.allCases.map { kind in
            (
                kind: kind,
                request: ProactiveLoopCreateRequest(
                    name: kind.loopName,
                    prompt: prompt(for: kind),
                    schedule: expectedSchedule(for: kind, config: config),
                    actionMode: .agentTurn,
                    respectQuietHours: false,
                    allowCallEscalation: false
                )
            )
        }
    }

    public static func prompt(for kind: SweepKind) -> String {
        let windowHint: String
        switch kind {
        case .morning:
            windowHint = "This morning sweep normally covers the overnight period since the previous evening sweep."
        case .evening:
            windowHint = "This evening sweep normally covers today since this morning's sweep."
        }
        let body = """
        You are running the built-in Daily Analysis capture audit (\(kind.rawValue) sweep). \(windowHint) If the Mac was asleep or off, the injected [SWEEP WINDOW] below covers the full gap since the previous successful sweep — audit that whole window once.

        MISSION: Make sure nothing important the owner said or received since the last sweep is lost. Casual future-tense statements are commitments: "I'll send it tonight", "let me check those prices", "I'll call tomorrow" MUST be captured and followed through, not treated as chat filler.

        SOURCES — check every enabled one, skip disabled ones silently (never report that a disabled source was skipped):
        1. Owner conversations in the window: use the injected [RECENT OWNER CONVERSATIONS IN WINDOW] snapshot when present; otherwise run [[SESSION_RECENT]] {"window": "16h", "limit": 200}. Use [[SESSION_SEARCH]] only for targeted lookups.
        2. Personal Telegram (primary account), ONLY when your system prompt says it is connected: verify with [[PRIMARY_TG]] {"action": "status"}, then dialogs with unread_only=true (private chats first), read chats with new/unread messages, and search for commitments/deadlines. If disabled or not connected, skip silently.
        3. Mail & calendar, ONLY when the Personal Connectors prompt section is present: [[CONNECTOR_QUERY]] mail for recent inbox items (bills, invoices, deadlines, promises from others), calendar for today's events and upcoming deadlines the owner committed to.
        4. Baseline already in your prompt: open Task Ledger summary and USER.md. Before writing anything, list the Task Ledger and search memory so you never duplicate.

        RECORD NOW — you have the same write authority as in a normal chat; do not merely propose:
        - Owner promises (including casual ones) -> [[TASK_LEDGER]] create with direction "owner_commitment", counterparty when a person is waiting, priority "high" when someone waits on it. Infer due_at from the wording ("tonight" -> today 21:00 local, "tomorrow" -> tomorrow morning); if vague, due_in_hours 24.
        - Promises others made to the owner -> [[TASK_LEDGER]] create with direction "waiting_on_other" and counterparty.
        - Promises the window shows fulfilled -> [[TASK_LEDGER]] complete (find the id via list first).
        - Durable facts about people/projects/events -> [[MEMORY_SEARCH]] first, then [[MEMORY_SAVE]] onto the exact existing card (canonical folders), kind "temporary" with ttl for short-lived plans.
        - Owner habits, preferences, rhythms, boundaries -> [[USER_PROFILE_UPDATE]].
        - Bills/deadlines found in mail or calendar -> [[TASK_LEDGER]] with explicit due_at.

        FOLLOW THROUGH on forgotten commitments: for every owner commitment that is due now, overdue, or was promised "today/tonight" and is still unfinished, do the preparatory work YOURSELF right now with available tools (e.g. web-search the product prices/availability in the owner's country, gather links and numbers, draft the exact message text the owner can forward). Store the prepared result in the task via [[TASK_LEDGER]] update. NEVER send anything on the owner's personal Telegram (it is read-only) and never claim you sent it — the owner forwards the prepared draft.

        VERIFY before finishing: run [[TASK_LEDGER]] list and confirm every promise found in the window now has exactly one ledger entry, fulfilled ones are closed, and no duplicate tasks/notes were created.

        REPORTING — do not disturb the owner without a reason:
        - If nothing new was recorded and nothing needs the owner's attention, reply with ONLY [[NO_ACTION]][[/NO_ACTION]].
        - Notify ONLY when: a forgotten/overdue commitment needs the owner to act, a prepared result is ready to forward, a bill/deadline is due within 48 hours or overdue, or you found something you could not record or resolve yourself.
        - That notification is ONE concise message leading with the needed action and including the prepared draft/result. Never send "all checked, nothing found" filler. Never use [[CALL_OWNER]] in a sweep.
        """
        return body + "\n" + kind.promptMarker
    }
}
