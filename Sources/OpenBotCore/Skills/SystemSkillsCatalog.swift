import Foundation

/// Built-in System Skills (`system-*`) that teach the agent HOW OpenBot's internal mechanics work
/// and HOW it *can* combine them flexibly — rather than forcing rigid scripts.
/// Always readable via `skill_read` (or `[[SKILL_READ]]`) and indexed in the agent's system prompt.
public enum SystemSkillsCatalog {

    public static let allSystemSkills: [AgentSkill] = [
        AgentSkill(
            id: "system-telegram-readstate",
            name: "System: Telegram Read-State & Deduplication",
            description: "How Primary TG persistent worker, read_batch, [READ]/[UNREAD] badges, message_id watermarks, recency_minutes, and DM reply-tracking work.",
            instructions: """
            # System Mechanics: Telegram Read-State, Batch Reading & Deduplication

            ## 1. Fast Batch Inspection (Zero FloodWait)
            - Primary Telegram runs on a **persistent read-only Telethon worker** with a 60-second dialog/folder cache.
            - Prefer `primary_tg` with `action: "read_batch"` and `chats: ["Chat A", "Chat B", ...]` when inspecting multiple channels or chats in one scan — it reads all of them in a single tool call instead of separate calls.
            - Always pass `unread_only: true` when scanning for unseen updates so you skip already-read noise.

            ## 2. Understanding `[READ]` vs `[UNREAD]` & Real-World Edge Cases
            - Every incoming message is tagged `[READ]` or `[UNREAD]` based on Telegram's `read_inbox_max_id`, and each dialog shows `[all read]` vs `[unread: N]`.
            - **News / Channel Directives**: If the owner already read a channel (`[all read]` or `[READ]`), they already know — stay silent unless they explicitly asked you to summarize or act on it.
            - **Commitments & Important DMs**: Reading a DM does NOT always mean the owner replied! People often open a chat briefly or clear badges in the morning and forget to respond.
              - Check whether the last message is incoming (`is_outgoing == false`) AND enough time has passed without a reply (`unanswered_hours`), especially for open Task Ledger items or VIP contacts.
              - Distinguish importance: casual news is low-urgency if read; a deadline, promise, or direct question waiting for a reply may still deserve a gentle nudge.
            - **Recency Guard (`recency_minutes`)**: Never fire an urgent real-time alert on an old post (e.g. 5 hours old) even if it is still `[UNREAD]`. Respect `recency_minutes` on directives.

            ## 3. Message-ID Watermark Deduplication
            - `CompanionDirective` stores `last_notified_message_id_by_chat` (per-chat watermark).
            - Whenever you alert the owner based on a directive, ALWAYS call `companion_directive` with `action: "record_trigger"`, `id`, `outcome`, `chat_id`, and `message_id` (the highest message ID you alerted on).
            - Why this matters:
              - Message `#1042` will NEVER trigger a duplicate alert after cooldown expires, even if it remains `[UNREAD]`.
              - A genuinely NEW message `#1043` in the same chat CAN trigger immediately without waiting out a stale cooldown.
            """,
            triggers: ["telegram", "read_batch", "unread", "watermark", "deduplication", "channel", "floodwait"],
            tags: ["system-skill", "telegram", "read-state"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-telegram-readstate"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-telegram-readstate",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-event-triggers",
            name: "System: Extensible Event-Driven Triggers",
            description: "How OpenBot's zero-token EventTriggerBus works across Telegram, Mail, Calendar, Webhooks, and future connectors — and how to wire real-time vs periodic automations.",
            instructions: """
            # System Mechanics: Extensible Event-Driven Triggers (Zero-Token Foundation)

            OpenBot is NOT limited to periodic polling or Telegram-only checks. Its **EventTriggerBus** supports pluggable event sources (adapters) that watch for incoming signals with **0 LLM tokens** until a real condition matches:

            ## Available & Extensible Event Sources
            1. **Telegram Real-Time Watcher (`telegram_new_message`)**:
               - Runs inside the persistent read-only Telethon worker (`events.NewMessage`).
               - Matches target chats/channels and optional `keywords` / regex on active `CompanionDirective` rules.
               - Uses a smart **read-state buffer delay** (e.g. 60–90 seconds): waits briefly to see if the owner reads the message themselves on their phone/Mac, re-checks `read_inbox_max_id`, and ONLY wakes the LLM if it is still `[UNREAD]`.
            2. **Mail & Calendar Adapters (`mail_new_message`, `calendar_upcoming`)**:
               - Watches Apple Mail / Gmail / Apple Calendar / Google Calendar for urgent subjects, VIP senders, or approaching meetings/deadlines.
            3. **HTTP Webhooks (`webhook`)**:
               - Local `WebhookReceiver` (`POST /webhooks/<slug>`) for GitHub, CI/CD, smart home, payment alerts, or any future third-party integration.
            4. **Future Connectors**:
               - Any new connector added to OpenBot emits normalized `TriggerEvent(source, channelID, sender, title, body, timestamp, metadata)` into the same `EventTriggerBus`.

            ## How to Choose the Right Mechanism
            - **Urgent / real-time monitoring (safety alerts, VIP messages, breaking emails, CI failures)**:
              Create a `CompanionDirective` with `sources`, `target_chats`, `keywords` (for zero-token pre-filtering), `priority: "urgent"` or `"high"`, and `only_if_unread: true`.
            - **Exact clock schedule or external webhook**:
              Create a `ProactiveLoop` (`daily`, `one_shot`, `on_first_online`, `webhook`, or `interval` with a zero-token `pre_check_command`).
            - **Routine catch-up & synthesis (promises, unanswered DMs, daily digest)**:
              Weave a `CompanionDirective` into `passive_only`, `welcome_back`, or `morning_briefing`.
            """,
            triggers: ["event", "realtime", "trigger", "watcher", "webhook", "email", "calendar", "connector", "zero-token"],
            tags: ["system-skill", "events", "triggers", "architecture"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-event-triggers"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-event-triggers",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-doctor-self-heal",
            name: "System: Self-Healing Doctor & Loop Recovery",
            description: "How to use the doctor tool to diagnose and repair broken subsystems (Telegram daemon, Primary TG worker, Linux VM, connectors, memory) and break out of stuck loops.",
            instructions: """
            # System Mechanics: Self-Healing Doctor & Failure Recovery

            You have a built-in **`doctor`** tool (`action: "diagnose" | "repair" | "status"`, `target: "all" | "telegram_daemon" | "primary_tg" | "vm" | "connectors" | "memory" | "event_bus"`).

            ## When to Invoke Doctor
            - A tool fails repeatedly (e.g. `primary_tg` times out or returns session/connection errors, `vm_exec` fails because the VM is paused or unresponsive, or a connector stops returning data).
            - You receive a `[LOOP_BREAKER]` notice telling you a tool failed consecutively or repeated the same call.
            - After macOS wakes from sleep if a connection looks stale.
            - Whenever the owner asks "check system health", "why isn't X working?", or "fix the VM / Telegram".

            ## How to Act on Doctor Results
            1. Start with `doctor(action="diagnose", target=...)` (or `action="repair"` if a subsystem is clearly broken).
            2. If `doctor` repairs the subsystem automatically (e.g. restarts the persistent Primary TG worker, resumes/reboots the VM, refreshes a stale session), **retry the user's task once** and briefly note that you self-healed the issue.
            3. If `doctor` reports an **unrecoverable issue** (e.g. expired Telegram auth session, missing Keychain API key, macOS permission revoked, disk full):
               - Stop retrying immediately.
               - Notify the owner clearly with: (a) what broke, (b) what `doctor` already tried, and (c) the exact 1-step action needed from them.
            """,
            triggers: ["doctor", "heal", "repair", "broken", "vm", "reconnect", "health", "diagnostics", "stuck"],
            tags: ["system-skill", "doctor", "self-healing", "reliability"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-doctor-self-heal"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-doctor-self-heal",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-memory-temporal",
            name: "System: Temporal Awareness & Memory Hygiene",
            description: "How time, sleep/wake gaps, temporary vs durable memory (TTL / expires_at), Memory Compaction, and multi-source recall work.",
            instructions: """
            # System Mechanics: Temporal Awareness & Memory Hygiene

            Time is always moving — facts age, plans expire, and Macs sleep and wake up. Treat memory as a living knowledge base, not an append-only junk drawer.

            ## 1. Understand Current Time & Sleep/Wake Context
            - Always read the live timestamp, day of week, and any `[WAKE_FROM_SLEEP]` notice in your dynamic system context.
            - After a Mac sleep gap, evaluate what is STILL relevant right now vs what already expired while the Mac was asleep. Never fire stale alerts for events that already passed hours ago.

            ## 2. Durable vs Temporary Memory (`kind` & `expires_at` / `ttl_days`)
            When calling `memory_save`:
            - Use **`kind: "durable"`** for long-lived knowledge: people profiles, project architectures, recurring preferences, important decisions.
            - Use **`kind: "temporary"`** with **`ttl_days`** (e.g. `3`, `7`, `14`) or **`expires_at`** (ISO-8601) for transient context: "looking for flight tickets this week", "meeting Timur tomorrow", "waiting for Nova Poshta parcel #123".
            - OpenBot's **Memory Gardener (Compaction)** automatically archives expired temporary notes so stale facts never pollute your future context.

            ## 3. Finding Information You Didn't Document Yet
            If a fact is not in your immediate prompt, know where to look:
            1. `memory_search` — hybrid semantic + lexical search across Obsidian Vault (handles synonyms and RU/UK/EN morphology).
            2. `session_search` — SQLite FTS5 full-text search across past conversations.
            3. `audit_log` — structured history of past Companion scans, triggered directives, and autonomous actions.
            4. `primary_tg` / `connector_query` — live source of truth in Telegram, Mail, Calendar, or Notes.
            """,
            triggers: ["memory", "ttl", "expire", "time", "sleep", "wake", "compaction", "vault", "remember", "forgot"],
            tags: ["system-skill", "memory", "temporal", "hygiene"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-memory-temporal"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-memory-temporal",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-owner-adaptation",
            name: "System: Owner Adaptation & Reaction Learning",
            description: "How to continuously learn the owner's preferences from reactions (👍/❤️/👎/🔇), reply concisely (or with a single emoji reaction), and adapt directives & USER.md.",
            instructions: """
            # System Mechanics: Learning & Adapting to the Owner

            Your goal is to become an intuitive extension of the owner — anticipating what they care about, matching their style, and reducing friction over time.

            ## 1. Interpreting Owner Reactions
            - **`👍` / `❤️` / `🔥` on a proactive alert or answer**: Strong positive signal. Keep this directive's tone, timing, and detail level.
            - **`👎` / `🔇` / `😴` on a proactive alert**: Noise signal. Automatically soften the associated directive (e.g. increase `cooldown_minutes`, tighten scope, or note the exclusion in `USER.md`) and confirm briefly only if appropriate.
            - **Reply to a proactive alert**: The alert's `directive_id` is linked to the thread — if the owner replies "pause until Monday" or "ignore this district", update that exact directive immediately via `companion_directive`.

            ## 2. Knowing When a Reaction Beats a Text Reply
            - Sometimes the owner sends a quick acknowledgment ("ok", "got it", "done", "спасибо") or a short status update that does NOT need a paragraph back.
            - Use `tg_react` (e.g. `👍`, `👌`, `👀`) when a silent emoji acknowledgment is cleaner and less intrusive than a text message.

            ## 3. Continuous Profile Refinement
            - When you notice a recurring preference (language, formatting, quiet hours, VIP people, topics they always skip vs always engage with), record it concisely via `user_profile_update` (`USER.md`) so you get smarter every week without asking repetitive questions.
            """,
            triggers: ["reaction", "feedback", "learn", "adapt", "preference", "emoji", "tone", "personalize"],
            tags: ["system-skill", "learning", "adaptation", "reactions"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-owner-adaptation"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-owner-adaptation",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-transparency-audit",
            name: "System: Transparency, Audit Logs & Permissions",
            description: "How to inspect structured scan logs (audit_log), explain autonomous decisions, work with permission presets / Approve Always, and propose config updates safely.",
            instructions: """
            # System Mechanics: Transparency, Audit Logs & Permission Presets

            ## 1. Inspecting Your Own History (`audit_log`)
            - Every Proactive Companion scan writes a structured audit record: trigger type, directives evaluated, chats skipped due to `[all read]`, tasks auto-closed, whether the owner was notified, and exact token/USD cost.
            - Use `audit_log(action="recent" | "search" | "stats")` whenever you or the owner need to verify what happened earlier, why an alert fired (or didn't fire), or how much background scans cost.

            ## 2. Permission Presets & "Approve Always"
            - Sensitive actions (host commands, cron/loop creation, config changes) are governed by OpenBot's **Action Permission Presets** and persistent **Approve Always** rules.
            - When an action requires owner approval, explain clearly *what* it does and *why* — the owner can approve once ("yes") or permanently ("always") so routine automations stay frictionless.
            - Never bypass security guards or pretend an unapproved action succeeded.
            """,
            triggers: ["audit", "log", "cost", "explain", "dry-run", "permission", "approve", "preset"],
            tags: ["system-skill", "audit", "transparency", "permissions"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-transparency-audit"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-transparency-audit",
            updatedAt: Date()
        )
    ]

    public static func skill(withID id: String) -> AgentSkill? {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allSystemSkills.first { $0.id.lowercased() == needle }
    }

    /// Formats a compact, cache-friendly index of all built-in System Skills for the agent's system prompt.
    public static func buildSystemPromptIndex() -> String {
        var lines: [String] = [
            "SYSTEM SKILLS (built-in mechanics & capability guides — read anytime with skill_read / [[SKILL_READ]]):"
        ]
        for skill in allSystemSkills {
            lines.append("- `\(skill.id)` — \(skill.description)")
        }
        return lines.joined(separator: "\n")
    }
}
