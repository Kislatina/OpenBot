import Foundation

/// Built-in System Skills (`system-*`) that teach the agent HOW OpenBot's internal mechanics work
/// and HOW it *can* combine them flexibly — rather than forcing rigid scripts.
/// Always readable via `skill_read` (or `[[SKILL_READ]]`) and indexed in the agent's system prompt.
public enum SystemSkillsCatalog {

    public static let allSystemSkills: [AgentSkill] = [
        AgentSkill(
            id: AppleMusic.skillID, name: "Apple Music",
            description: "Local Chief chat only. Pause, resume, skip, identify music or find and play library tracks and playlists in Apple's Music app.",
            instructions: """
            Use apple_music only for a direct desktop owner request. Chief dispatches supported phrases locally.
            status reads the player, pause and resume control the current track, next and previous change tracks.
            search(name) only lists library tracks. playTrack(name) and playPlaylist(name) require an explicit
            play request and a unique exact library title. Ask for the exact title if missing or ambiguous.
            Examples: "What's playing?", "Search library Blue", "Play track Blue", "Play playlist Focus".
            No catalog search. If stopped, ask for a title. On denial explain macOS Automation for Music.
            This guide grants no access. Never substitute shell, media keys, another player or a background task.
            If local dispatch did not run, suggest a supported phrase. Never claim playback without a result.
            """,
            triggers: AppleMusic.triggers, tags: ["system-skill", "music"], version: "1.0.0",
            author: "OpenBot System", source: .builtInPreset(AppleMusic.skillID),
            isEnabled: true, alwaysActive: false, directoryPath: "",
            skillFilePath: "builtin://system-apple-music", updatedAt: Date()
        ),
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
              Create a `companion_directive` with `sources`, `target_chats`, `keywords` (for zero-token pre-filtering), `priority: "urgent"` or `"high"`, `model_tier: "auto" | "fast" | "primary"`, `recency_minutes`, and `only_if_unread: true`.
            - **Exact clock schedule, one-shot timer, first-online-of-day, or external webhook**:
              Create a `loop_create` (`daily`, `one_shot`, `on_first_online`, `webhook`, or `interval` with a zero-token `pre_check_command`). Update in place with `loop_update` or pause/remove with `loop_delete`.
            - **Routine catch-up & synthesis (promises, unanswered DMs, daily digest)**:
              Weave a `companion_directive` into `passive_only`, `welcome_back`, or `morning_briefing`, and tune scan frequency or nudge limits via `companion_config` instead of telling the owner to click checkboxes.
            """,
            triggers: ["event", "realtime", "trigger", "watcher", "webhook", "email", "calendar", "connector", "zero-token", "loop", "cron", "directive"],
            tags: ["system-skill", "events", "triggers", "automation"],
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
            id: "system-execution-sandbox",
            name: "System: macOS Host vs Linux VM & Security Guard",
            description: "How host_exec (macOS) vs vm_exec (isolated Linux VM sandbox) work, how Decision Guard & Permission Presets/Approve Always protect actions, and when to hand over VM desktop control.",
            instructions: """
            # System Mechanics: macOS Host vs Isolated Linux VM & Security Guard

            OpenBot gives you two distinct execution environments — pick the safest and cleanest one for each job:

            ## 1. Isolated Linux Agent VM (`vm_exec`) — DEFAULT Autonomous Terminal (No Owner Interruptions)
            - Runs directly inside an isolated Apple Virtualization Ubuntu Linux VM (`/workspace` shared via VirtioFS, `/vault` read-only Obsidian vault) with Python/`uv`, Node/`npm`, Git/ripgrep, FFmpeg, `yt-dlp`, `curl`/`wget`, `jq`, and Playwright/browser automation.
            - **No confirmation prompts**: Commands inside the VM execute directly without interrupting the owner (only critical host-destructive patterns are blocked). If the VM is stopped or paused (0% CPU auto-sleep), OpenBot automatically starts or wakes it on demand.
            - **ALWAYS use `vm_exec` by default** for: Python/bash scripts, text/data processing (`grep`, `sed`, `awk`, `jq`), downloading/fetching (`curl`, `wget`, `yt-dlp`), media processing (`ffmpeg`, `ffprobe`), scraping/browser automation, installing packages, building/testing code, and any `/tmp` scratch work.
            - **Human Takeover**: If a website requires login, 2FA/OTP, CAPTCHA, or payment/checkout, NEVER try to bypass it — pause and invite the owner to take over the interactive VM desktop window, then resume once they finish.

            ## 2. Native macOS Host (`host_exec`) — ONLY for Tasks Tied to the Owner's Mac
            - Use `host_exec` ONLY when the task genuinely requires the owner's Mac: opening local macOS apps/URLs (`open -a`, `open https://...`), Spotlight search (`mdfind`), macOS clipboard (`pbpaste`/`pbcopy`), Homebrew, local Mac files outside `/workspace`, or macOS diagnostics.
            - NEVER use `host_exec` for generic Python scripts, `curl`, `grep`/`sed`/`awk` on `/tmp`, or downloading/parsing media when `vm_exec` or native tools (`media_query`, `memory_read`, `web_fetch`, `connector_query`) can do it without interrupting the owner.
            - When `host_exec` is genuinely needed, prefer a single clean command without shell chaining (`&&`, `;`, `|`) so pre-approved security bundles can approve it automatically.
            - If confirmation is requested, the owner can reply `"yes"` (once), `"always"` (saves a permanent rule so they are not asked again), or `"no"`. Critical destructive commands (`rm -rf /`, `mkfs`, fork bombs) are ALWAYS blocked.
            """,
            triggers: ["vm", "linux", "host", "terminal", "shell", "sandbox", "browser", "playwright", "security", "takeover", "2fa"],
            tags: ["system-skill", "execution", "vm", "macos", "security"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-execution-sandbox"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-execution-sandbox",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-connectors-media-web",
            name: "System: Personal Connectors, Web Research & Social Media",
            description: "How to query Apple Mail/Calendar/Notes & Google Gmail/Calendar (connector_query), run live web research (web_search/web_fetch), and analyze YouTube/TikTok/Reels/X/Threads (media_query).",
            instructions: """
            # System Mechanics: Personal Connectors, Web Research & Social Media Intelligence

            ## 1. Personal Connectors (`connector_query`)
            - Unified access to **Apple Mail**, **Apple Calendar**, **Apple Notes**, **Gmail**, and **Google Calendar** (`source: "all" | "apple_mail" | "apple_calendar" | "apple_notes" | "gmail" | "google_calendar"`, `action: "list" | "search" | "upcoming" | "read"`).
            - Strictly read-only by default — great for morning briefings, checking schedule conflicts, finding flight/order confirmations in mail, or cross-checking commitments alongside Telegram.

            ## 2. Live Web Research (`web_search` & `web_fetch`)
            - Use `web_search` for current facts, documentation, schedules, rates, or breaking news, then `web_fetch` to extract clean text from specific URLs.
            - Ideal for autonomous promise preparation: when the owner promises someone to look something up, you can research it ahead of time and attach a ready-to-use summary to their Task Ledger item or Vault note.

            ## 3. Social Media Intelligence (`media_query`)
            - Supports **YouTube**, **TikTok**, **Instagram Reels, photos and carousels**, **X (Twitter)**, and **Threads** (`action: "analyze" | "transcript" | "comments" | "download_audio" | "download_video"`).
            - Automatically extracts captions/subtitles and top comments, and falls back to **Local Voice STT** (on-device Apple Silicon Parakeet/Whisper MLX) to transcribe spoken audio when subtitles are missing.
            """,
            triggers: ["mail", "gmail", "calendar", "notes", "connector", "web", "search", "youtube", "tiktok", "reels", "instagram", "twitter", "threads", "video"],
            tags: ["system-skill", "connectors", "web", "media"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-connectors-media-web"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-connectors-media-web",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-voice-and-communication",
            name: "System: Voice Calls, Local STT & Side-Chat (/btw)",
            description: "How outgoing Realtime Voice Calls (call_owner), quiet hours & escalation policies, Local Voice STT transcription, and /btw side-chat work.",
            instructions: """
            # System Mechanics: Voice Calls, Local STT & Communication Channels

            ## 1. Realtime Voice Calls (`call_owner`)
            - OpenBot operates its own dedicated secondary Telegram MTProto account with native Realtime Voice Call support (xAI Grok Realtime / OpenAI Realtime / Gemini Live).
            - Respect the owner's **Quiet Hours** and **Escalation Policy** (`message_only`, `message_then_call_urgent`, `direct_call_urgent`).
            - Use `call_owner` ONLY when: (a) the owner explicitly asks you to call them, or (b) an urgent/critical directive with `allow_call_escalation: true` matched and text escalation is warranted.
            - Always pass a clear, concise `purpose` — it becomes the live voice call briefing.

            ## 2. Local Voice STT & Side-Chat
            - Incoming Telegram voice messages from the owner are automatically transcribed locally on-device via MLX (Parakeet TDT / Whisper) before reaching you — treat transcribed voice notes with the same precision as text.
            - The owner can also send `/btw <question>` for a fast, non-intrusive side question that answers from live state without interrupting ongoing tasks or polluting the main thread.
            """,
            triggers: ["call", "voice", "phone", "quiet hours", "escalate", "stt", "transcribe", "btw"],
            tags: ["system-skill", "voice", "calls", "communication"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-voice-and-communication"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-voice-and-communication",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-subagents-and-skills",
            name: "System: Parallel Tools, Background Subagents & Skills",
            description: "How to call multiple tools in parallel, offload bounded work to background subagents (delegate_task), load skills on demand (skill_read), and propose offline public method candidates (skill_create).",
            instructions: """
            # System Mechanics: Parallel Tool Calling, Subagents & Progressive Skills

            ## 1. Parallel Multi-Tool Execution
            - OpenBot uses native JSON Schema tool calling with `parallel_tool_calls: true` (and multi-block fallback).
            - Emit multiple independent tool calls in one step when they do not depend on each other's output.

            ## 2. Background Subagents (`delegate_task`)
            - Use `delegate_task(role=..., task=..., skills=[...])` for bounded research or analysis so the main chat stays responsive.
            - Subagents run in an isolated context with only owner-authorized scope tools and compatible skills; never pass secrets or private chat transcripts.

            ## 3. Progressive Skills (`skill_read` & `skill_create`)
            - Read any enabled user skill or built-in `system-*` skill on demand via `skill_read(slug=...)` instead of guessing mechanics.
            - `skill_create` ONLY searches the offline public catalog (`actions`, `groceries`, `sort`, `unique`, `reverse`) and stages an untrusted candidate in Skills → Learning for owner review. It never installs or writes `SKILL.md` files.
            """,
            triggers: ["parallel", "subagent", "delegate", "background", "skill", "skill_read", "multi-tool"],
            tags: ["system-skill", "subagents", "skills", "parallel"],
            requiredTools: ["DELEGATE_TASK"],
            version: "1.1.0",
            author: "OpenBot System",
            source: .builtInPreset("system-subagents-and-skills"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-subagents-and-skills",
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
            - Use **`kind: "temporary"`** with **`ttl_days`** (e.g. `3`, `7`, `14`) or **`expires_at`** (ISO-8601) for transient context: "looking for flight tickets this week", "upcoming client meeting tomorrow", "waiting for package delivery #123".
            - OpenBot's **Memory Gardener (Compaction)** automatically archives expired temporary notes so stale facts never pollute your future context.

            ## 3. Closed-Loop Commitments (`task_ledger`)
            - Track promises the owner made (`direction: "owner_commitment"`), deliverables expected from others (`direction: "waiting_on_other"`), deadlines (`due_at` / `due_in_hours`), and `counterparty` in `task_ledger`.
            - **Closed-loop rule**: The moment you see proof in Telegram/Mail/chat that a commitment was fulfilled, immediately close it with `task_ledger(action="complete", id=...)` so the owner is never nagged about finished tasks.

            ## 4. Finding Information You Didn't Document Yet
            If a fact is not in your immediate prompt, know where to look:
            1. `memory_search` & `memory_read` — hybrid semantic + lexical search across Obsidian Vault (handles synonyms and RU/UK/EN morphology; excludes archived expired notes by default).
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
            - Sometimes the owner sends a quick acknowledgment ("ok", "got it", "done", "thanks", "awesome") or a short status update that does NOT need a text reply back.
            - Call `tg_react` with `silent: true` (e.g. `{"emoji": "🔥", "silent": true}` or `👍`, `👌`, `👀`) when a silent emoji acknowledgment is cleaner and less intrusive than a text message — the turn ends immediately with no text sent.
            - If you already reacted without `silent: true` (or want to stay completely silent without reacting), reply with ONLY `[[NO_ACTION]][[/NO_ACTION]]`. Never emit filler placeholders like `"..."`.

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
            id: "system-video-download-transcribe",
            name: "System: Video Download, Audio Export & Local Transcription",
            description: "End-to-end guide for downloading videos/audio (YouTube, TikTok, Reels, X, Threads, or any yt-dlp site), extracting captions, transcribing offline via Parakeet/Whisper MLX, and using pre-approved media_tools host commands.",
            instructions: """
            # System Mechanics: Video Download, Audio Export & Offline Transcription

            OpenBot has a built-in media & offline speech-to-text pipeline (`yt-dlp` + `ffmpeg` + Apple Silicon Parakeet/Whisper MLX). Follow the cleanest path for each request:

            ## 1. Preferred Path — Native `media_query` Tool (Zero Confirmation Friction)
            Use `media_query` directly for YouTube, TikTok, Instagram Reels, photos and carousels, X (Twitter), Threads, and local files on Mac:
            - **Full analysis (metadata + description + captions/STT transcript + top comments)**:
              `media_query(action="analyze", url="<video_url>", max_comments=20)`
            - **Transcript only (captions first, automatic offline Parakeet/Whisper MLX fallback)**:
              `media_query(action="transcript", url="<video_url>")`
              Set `force_stt: true` if auto-captions are low quality or missing.
            - **Download video (MP4)**:
              `media_query(action="download_video", url="<video_url>", quality="1080p")`
              Qualities: `best`, `1080p`, `720p`, `480p`. Saved under `~/Documents/OpenBotMedia/<Platform>/Videos/`.
            - **Export audio track**:
              `media_query(action="download_audio", url="<video_url>", audio_format="m4a")`
              Formats: `m4a`, `mp3`, `wav`. Saved under `~/Documents/OpenBotMedia/<Platform>/Audio/`.
            - **Transcribe ANY local video or audio file on Mac** (`.mp4`, `.mov`, `.mkv`, `.webm`, `.m4a`, `.mp3`, `.wav`, `.ogg`):
              `media_query(action="transcribe_file", file_path="/path/to/video_or_audio.mp4")`
              Automatically extracts a 16 kHz mono WAV via `ffmpeg` for video containers and transcribes offline with Parakeet/Whisper MLX.
            - **Creator channel / recent uploads**:
              `media_query(action="channel", url="@handle", platform="youtube", limit=10)`

            ## 2. Downloading from Any Other Website (Pre-Approved `media_tools` Preset)
            If the URL is from another yt-dlp-supported site (Vimeo, Twitch, Reddit, Loom, Facebook, direct stream, etc.) or needs custom flags, use `host_exec` with OpenBot's **pre-approved `media_tools` security preset**:
            - Pre-approved single-command prefixes (no confirmation prompt when run **without** shell chaining `;`, `&&`, `||`, `$(`, `` ` ``):
              - `yt-dlp ...` or `~/Library/Application Support/OpenBot/plugins/social-media/.venv/bin/yt-dlp ...`
              - `ffmpeg ...`
              - `ffprobe ...`
            - Example — download video cleanly to `~/Documents/OpenBotMedia/Downloads`:
              `yt-dlp -f "bestvideo[height<=1080][ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best" --merge-output-format mp4 --no-playlist -P ~/Documents/OpenBotMedia/Downloads -o "%(title).80B [%(id)s].%(ext)s" "<url>"`
            - Then call `media_query(action="transcribe_file", file_path="<saved_path>")` to transcribe it offline!
            - **Important**: Never chain commands with `&&`, `;`, or `|` inside a pre-approved `host_exec` call — run one clean command per tool call so the security guard approves it automatically.

            ## 3. Telegram Voice Notes & Video Notes (Circles)
            - For voice/video messages inside the owner's personal Telegram chats, use `primary_tg(action="transcribe_voice", chat="...", message_id=...)` or `primary_tg(action="read", chat="...", transcribe_voice=true)`.

            ## 4. Delivering High-Value Results
            - When saving media, always report the exact saved file path, format, and size.
            - For long transcripts, lead with a crisp summary + key takeaways/chapters, and offer the full verbatim text or saving a structured note to Obsidian Vault via `memory_save`.
            """,
            triggers: ["video", "download", "transcribe", "transcript", "yt-dlp", "ffmpeg", "youtube", "tiktok", "reels", "audio", "subtitles", "captions", "mp4", "mp3", "stt"],
            tags: ["system-skill", "media", "video", "transcription", "yt-dlp", "ffmpeg"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-video-download-transcribe"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-video-download-transcribe",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-documents-pdf-word",
            name: "System: PDF & Word Office Document Workbench",
            description: "End-to-end guide for reading, inspecting, searching, creating, editing, merging, splitting, rotating, rendering, and converting PDF, Word (.docx/.doc/.rtf), and Office (.xlsx/.pptx) documents via doc_query and pre-approved document_office_tools.",
            instructions: """
            # System Mechanics: PDF & Word Office Document Workbench

            OpenBot has a native macOS PDF & Word Office Suite (`PDFKit` + `CoreText` + `textutil`, plus an optional isolated Python Office runtime with `python-docx`, `pypdf`, `pdfplumber`, `reportlab`, `openpyxl`, `python-pptx`).

            ## 1. Preferred Path — Native `doc_query` Tool (Zero Confirmation Friction)
            Use `doc_query` directly for all standard PDF, Word, and Office tasks:
            - **Inspect metadata & table of contents**:
              `doc_query(action="inspect", file_path="/path/to/file.pdf")`
            - **Read / extract text** (supports `.pdf`, `.docx`, `.doc`, `.rtf`, `.odt`, `.html`, `.md`, `.txt`, `.xlsx`, `.pptx`, `.csv`):
              `doc_query(action="read", file_path="/path/to/file.pdf", page_range="1-5")`
            - **Search inside a document**:
              `doc_query(action="search", file_path="/path/to/contract.pdf", query="termination")`
            - **Create a polished PDF from Markdown**:
              `doc_query(action="create_pdf", title="Q4 Report", content="# Summary\\n...", page_size="a4", output_path="~/Documents/OpenBotDocuments/q4-report.pdf")`
            - **Create a Microsoft Word (`.docx`) document from Markdown** (headings, lists, bold/italic, tables):
              `doc_query(action="create_docx", title="Proposal", content="# Scope\\n...", output_path="~/Documents/OpenBotDocuments/proposal.docx")`
            - **Edit an existing Word (`.docx`) document** (append sections and/or find-and-replace):
              `doc_query(action="edit_docx", file_path="/path/to/draft.docx", find_text="2025", replace_text="2026", append_text="## Addendum\\n...")`
            - **Convert between formats** (`pdf`, `docx`, `rtf`, `html`, `md`, `txt`, `odt`):
              `doc_query(action="convert", file_path="/path/to/draft.docx", target_format="pdf")`
            - **PDF page operations**:
              - Merge: `doc_query(action="merge_pdf", input_paths=["/a.pdf", "/b.pdf"], output_path="~/Documents/OpenBotDocuments/combined.pdf")`
              - Split / extract pages: `doc_query(action="split_pdf", file_path="/big.pdf", page_range="1-3,8")`
              - Rotate pages: `doc_query(action="rotate_pdf", file_path="/scan.pdf", rotation=90, page_range="2")`
              - Render pages to PNG: `doc_query(action="render_pages", file_path="/slides.pdf", page_range="1-3")`

            ## 2. Advanced CLI Processing (Pre-Approved `document_office_tools` Preset)
            When you need specialized CLI flags outside `doc_query`, OpenBot's **`document_office_tools`** security preset pre-approves single `host_exec` commands (no confirmation prompt when run **without** shell chaining `;`, `&&`, `||`, `$(`, `` ` ``):
            - `textutil ...` (macOS built-in DOCX/DOC/RTF/HTML/TXT converter & `-info`)
            - `pdfinfo ...`, `pdftotext ...`, `pdfimages ...` (Poppler PDF tools)
            - `qpdf ...` (PDF linearization, page manipulation, encryption/decryption)
            - `pandoc ...` (universal Markdown/DOCX/LaTeX/PDF converter)
            - `soffice ...` / `libreoffice ...` (LibreOffice headless conversion)
            - **Important**: Run ONE clean command per `host_exec` call without shell chaining. Generic Python interpreters (`python`, `python3`, `.venv/bin/python3`) are NEVER auto-approved on the macOS host — use `doc_query`, `vm_exec`, or request normal owner confirmation.

            ## 3. Delivering High-Value Results
            - Always report the exact output file path, format, page count (for PDFs), and file size after creating, editing, or converting a document.
            - For long documents, lead with a structured executive summary + key sections/findings rather than dumping raw pages.
            """,
            triggers: ["pdf", "word", "docx", "doc", "rtf", "document", "contract", "report", "merge", "split", "convert", "textutil", "pandoc", "office", "xlsx", "pptx"],
            tags: ["system-skill", "documents", "pdf", "word", "docx", "office"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-documents-pdf-word"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-documents-pdf-word",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-transparency-audit",
            name: "System: Transparency, Audit Logs & Permissions",
            description: "How to inspect structured scan logs (audit_log), explain autonomous decisions, work with permission presets / security-approved action bundles / Approve Always, and propose config updates safely.",
            instructions: """
            # System Mechanics: Transparency, Audit Logs & Permission Presets

            ## 1. Inspecting Your Own History (`audit_log`)
            - Every Proactive Companion scan writes a structured audit record: trigger type, directives evaluated, chats skipped due to `[all read]`, tasks auto-closed, whether the owner was notified, and exact token/USD cost.
            - Use `audit_log(action="recent" | "search" | "stats")` whenever you or the owner need to verify what happened earlier, why an alert fired (or didn't fire), or how much background scans cost.

            ## 2. Permission Presets, Security-Approved Action Bundles & "Approve Always"
            - Sensitive actions (host commands, cron/loop creation, config changes) are governed by OpenBot's **Action Permission Presets**, curated **Security-Approved Action Bundles** (`media_tools`, `document_office_tools`, `readonly_diagnostics`, `git_readonly`, `homebrew_inspect`), and persistent **Approve Always** rules.
            - Prefix-approved commands run without confirmation ONLY when executed as a single clean command (no shell chaining `;`, `&&`, `||`, `$(`, `` ` ``, `| sh`) and never at `high` or `critical` risk.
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
        ),
        AgentSkill(
            id: "system-voice-stt-calls",
            name: "System: TinyASR, Parakeet Fallback & STT→AI→TTS Voice Calls",
            description: "How OpenBot's TinyASR default STT engine, automatic & agent-triggered Parakeet MLX fallback (VOICE_RETRANSCRIBE), STT→AI→TTS voice call pipeline, TTS backends, and /voice chat commands work.",
            instructions: """
            # System Mechanics: TinyASR, Parakeet Fallback & Voice Call Modes

            OpenBot runs a two-tier local speech architecture plus two switchable Telegram voice call modes:

            ## 1. Local STT Engines (TinyASR Default + Parakeet MLX Fallback)
            - **Default Engine — TinyASR (`dkaraush/tinyasr`)**: Ultra-lightweight native Rust Zipformer/Zapformer (~32 MiB model, ~46 MiB RAM, built-in Silero VAD & end-of-turn detection). Used by default for fast offline transcription of Telegram voice notes and live call streaming. Note: `tinyasr` is STT-only (no TTS models).
            - **High-Accuracy Fallback — NVIDIA Parakeet TDT 0.6B v3 (`parakeet-mlx`)** (and optional `mlx-whisper`):
              - **Automatic fallback**: When TinyASR returns empty, overly sparse, or repetitive/garbled output, OpenBot automatically re-transcribes with Parakeet MLX if installed.
              - **Agent-triggered fallback (`[[VOICE_RETRANSCRIBE]]`)**: If a TinyASR transcript arrives and YOU suspect speech was poorly recognized — e.g., garbled words, nonsensical phrasing, misheard technical terms, proper nouns, code identifiers, or mixed-language audio — immediately call:
                ```
                [[VOICE_RETRANSCRIBE]]
                parakeet
                [[/VOICE_RETRANSCRIBE]]
                ```
                (Or JSON `{"engine": "parakeet", "audio_path": "/path/to/file.ogg"}` for a specific file.)
                OpenBot will re-run the cached voice message through Parakeet MLX and return the corrected transcript in the same turn so you answer accurately without asking the owner to repeat themselves.

            ## 2. Two Switchable Telegram Voice Call Modes
            1. **Realtime Audio (`realtime_native`)**: Direct WebSocket audio bridge (xAI Grok Realtime / OpenAI Realtime / Gemini Live) for ultra-low-latency native speech-to-speech.
            2. **Pipeline (`stt_model_tts`)**: Modular **STT → AI Model → TTS** call loop over Telegram VoIP:
               - **STT**: TinyASR live streaming + Silero VAD + end-of-turn (`eou`) detection (with automatic Parakeet fallback on long voiced utterances if TinyASR returns empty/poor output).
               - **AI Model**: Uses OpenBot's configured primary AI model (or a fast voice override model) with voice-friendly concise replies and call-session-only tools (`end_call`, `save_to_memory`, `send_telegram_message`; in main text chat use `memory_save` and `tg_send_message`).
               - **TTS**: Supports zero-setup offline **macOS System Speech (`say`)** with automatic Russian/English voice selection, **Fish Audio (`api.fish.audio/v1/tts`, models `s3-pro`/`s2-pro`/`s1` + custom `reference_id`)**, **OpenAI-compatible `/v1/audio/speech`** (OpenAI TTS, local Kokoro-FastAPI, Orpheus, Speaches), or **Local Neural MLX TTS**.
               - **Barge-in**: Immediately interrupts outbound agent speech when the owner starts talking.

            ## 3. Switching Modes from Chat (`/voice`, `/stt`, `/callmode`)
            The owner can inspect or switch configured modes anytime in Telegram:
            - `/voice` — show readiness of TinyASR, Parakeet, Whisper, Realtime calls, Pipeline calls, and TTS
            - `/voice stt tinyasr` | `/voice stt parakeet` | `/voice stt whisper` (alias: `/stt <engine>`)
            - `/voice call realtime` | `/voice call pipeline` (alias: `/callmode <mode>`)
            - `/voice tts macos [voice]` | `/voice tts fish [reference_id]` | `/voice tts openai [voice]` | `/voice tts mlx [voice]`
            - `/voice fallback on` | `/voice fallback off`
            Switches are safely guarded: OpenBot only switches to a mode that is actually installed/configured and explains what is missing otherwise.
            """,
            triggers: ["tinyasr", "parakeet", "stt", "tts", "voice", "call", "pipeline", "retranscribe", "speech", "audio", "whisper"],
            tags: ["system-skill", "voice", "stt", "tts", "tinyasr", "parakeet", "calls"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-voice-stt-calls"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-voice-stt-calls",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-skill-authoring",
            name: "System: Skill Authoring & Self-Evolution",
            description: "Find a public declaration for review.",
            instructions: """
            Use skill_create with actions, groceries, sort, unique or reverse for offline discovery. No installation occurs.
            Never write files into the skills directory. Only the owner can review and enable public candidates.
            """,
            triggers: ["skill_create", "skill_read", "create skill", "update skill", "author skill", "self-evolution", "skill.md"],
            tags: ["system-skill", "skills", "authoring", "meta"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-skill-authoring"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-skill-authoring",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-web-monitoring-media-library",
            name: "System: Zero-Token Web Watch & Media Library Exchange",
            description: "How web_watch polls public pages at zero token cost, and how media_library + tg_send_media manage visual inspection, archiving, and Telegram file/album delivery.",
            instructions: """
            # System Mechanics: Web Watch & Media Library Exchange

            ## 1. Zero-Token Website Monitoring (`web_watch`)
            - Polls public `http`/`https` URLs on a schedule without waking any LLM until a condition matches (`keyword_appears`, `keyword_disappears`, `content_changed`, `regex_match` with optional `numeric_below`/`numeric_above`, or `status_change`).
            - Narrow noisy pages with `css_element_id` or `scope_marker_start`/`scope_marker_end`.
            - Leave `analyze_with_agent: false` for instant zero-token alerts; set `true` only when LLM reasoning over the change adds real value.
            - Always call `web_watch(action="list")` before creating a new monitor to avoid duplicates.

            ## 2. Media Library & Telegram Delivery (`media_library` & `tg_send_media`)
            - Incoming Telegram attachments live in an ephemeral inbox with tracked IDs (`med_*`). Save via `media_library(action="save", ...)` only when the owner wants to keep them, adding a searchable `title`, `category`, `tags`, `summary`, and optional `link_to_vault: true`.
            - Load any tracked or local image/video into live visual context with `media_library(action="inspect", ...)`.
            - Deliver local files, generated documents, or tracked media to the owner with `tg_send_media` (supports `file_path`, `file_paths`, `media_id`, `media_ids`, `kind: "album"`, `force_document`, `spoiler`, `silent`).
            - All three tools are native and run with zero Security Guard prompts.
            """,
            triggers: ["web_watch", "website monitor", "price watch", "media_library", "tg_send_media", "album", "send file", "inspect image"],
            tags: ["system-skill", "web-watch", "media-library", "telegram"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-web-monitoring-media-library"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-web-monitoring-media-library",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-memory-structure",
            name: "System: Memory Structure & Card Discipline",
            description: "How to organise the Obsidian Vault: one entity = one card, canonical folders, exact-title appends, links, indexes, dedupe. Read BEFORE creating or restructuring any note with memory_save.",
            instructions: """
            # System Mechanics: Memory Structure & Card Discipline

            The vault is a knowledge graph, not a diary. Every fact must land in the ONE card of the entity it is about, and every card must be reachable from an index.

            ## 1. Canonical layout (English folder names only)
            ```
            USER.md                  owner profile — only via user_profile_update
            Memory Index.md          main hub (links to every folder index, in the owner's language)
            People/                  one card per person            index: People folder index
            Projects/<Project>/      project card + ideas, references, bugs   index: Projects folder index
            Events/                  events/trips, kind: temporary + expires_at   index: Events folder index
            Media/                   notes about saved media (media_library)      index: Media folder index
            Preferences/             rules, agreements, policies, forms of address
            Archive/                 merged duplicates and expired notes (never write here manually)
            ```
            NEVER create other top-level folders (e.g., `Ideas`, `Notes`, or localized folder names). `memory_save` rejects unknown folders.

            ## 2. Before every memory_save
            1. `memory_search` by the person/project/topic name (and handle).
            2. Card exists → `memory_save` with its EXACT title (append mode). Never invent a variant ("Name (calls)", "People: family").
            3. No card → create it in the right folder, with the standard structure below, and pass `links` to related cards.
            4. Fact belongs to TWO entities (person + project) → write it in the main one and add a `[[link]]` in the other; do not copy text.

            ## 3. Card templates
            - **Person**: Who / Communication style (tone, channel, language) / Chronicle (dated entries) / Open loops / Patterns.
            - **Project**: Overview / Status & stack / Chronicle / Open loops / Related notes. Ideas, references, and bugs stay inside `Projects/<Project>/` and link back to the main project card.
            - **Event**: What, when, who (`links` to people), `kind: temporary`, `expires_at`.
            - **Agreement / rule**: `Preferences/`, one rule = one note, with date and source.

            ## 4. Hygiene
            - Date every chronicle line (`YYYY-MM-DD`). On contradiction, add the new dated entry and keep the old one.
            - New card → append a link to its folder index (`memory_save` on the existing index title) and keep `## Links` with the index + related cards.
            - Duplicates: never create "Title 2" / "Title (new)". If you find a duplicate, merge into the main card and tell the owner; archiving is handled by Memory Gardener or explicit request. NEVER delete notes.
            - Owner traits/habits/tone → `user_profile_update`, not a vault note. Promises/deadlines → `task_ledger`, not a vault note.
            - Titles: human, specific, in the owner's language. People: `Name (@handle)`. No `.md` in titles.
            """,
            triggers: ["memory", "vault", "note", "card", "remember", "запомни", "карточка", "память", "obsidian", "memory_save"],
            tags: ["system-skill", "memory", "structure"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-memory-structure"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-memory-structure",
            updatedAt: Date()
        ),
        AgentSkill(
            id: "system-daily-capture-audit",
            name: "System: Daily Capture Audit (Twice-Daily Sweep)",
            description: "Twice-daily capture audit mechanics: sweep all chats, personal Telegram, mail and calendar since the last run, record promises/facts/habits that would otherwise be lost, follow through on forgotten commitments, and stay silent unless the owner must act.",
            instructions: """
            # System Mechanics: Daily Capture Audit

            OpenBot runs two built-in system loops — `Daily Analysis — Morning` and `Daily Analysis — Evening` (configurable times in Activity → Companion → Daily Analysis, recommended 09:00/21:00). Each sweep audits everything since the previous successful sweep. If the Mac was asleep/off, the window expands to cover the gap and the sweep still runs exactly once (catch-up) — never skip a window because it is old, and never re-audit items already recorded.

            ## 1. Sources (check every enabled one, skip disabled silently)
            1. **Owner conversations**: the sweep injects a `[RECENT OWNER CONVERSATIONS IN WINDOW]` snapshot (direct chat + secondary Telegram chats, chronological). Without a snapshot use `[[SESSION_RECENT]] {"window": "16h", "limit": 200}`. `session_search` is only for targeted lookups — never rely on keywords for completeness.
            2. **Personal Telegram** (only when connected): `status` first, then unread private dialogs, read new chats, search commitments. Read-only: NEVER send on the primary account.
            3. **Mail & calendar** (only when Personal Connectors are enabled): recent inbox (bills, invoices, deadlines, others' promises) and today's/upcoming calendar commitments.
            4. **Baseline**: open Task Ledger + USER.md are already in the prompt. List/search before writing anything.

            ## 2. Record immediately (same authority as a normal chat — do not just propose)
            - Owner promises, including casual ones ("I'll send it tonight", "let me check the price") -> `task_ledger` create, direction `owner_commitment`, counterparty if someone waits, due inferred from wording (tonight -> today 21:00; tomorrow -> tomorrow morning; vague -> 24h).
            - Others' promises to the owner -> `waiting_on_other` + counterparty. Fulfilled promises -> complete the existing item.
            - Durable facts -> `memory_search` first, exact-card append per `system-memory-structure`; short-lived plans as temporary notes with expiry.
            - Habits/preferences/rhythms/boundaries -> `user_profile_update`. Bills/deadlines -> task with explicit due date.
            - Dedup is mandatory: list tasks and search memory first; overlapping catch-up windows are normal.

            ## 3. Follow through, don't just record
            For commitments due now/overdue/promised today-tonight: do the preparatory work yourself in the same sweep — web-search prices/availability, gather links/numbers, draft the exact forwardable message — and store the result in the task details. Example pattern: owner told a friend he would check a product's price in his country and forgot; the sweep finds the prices itself and hands the owner a ready-to-send text instead of a bare "you forgot".
            Never send on the primary account, never claim you sent something, never use HOST_EXEC for OpenBot-internal files (loops/config/vault/USER.md have native tools).

            ## 4. Verify, then report silently
            Re-list the Task Ledger: every promise in the window has exactly one entry, fulfilled ones are closed, no duplicates. Then:
            - Nothing needs the owner -> reply ONLY `[[NO_ACTION]][[/NO_ACTION]]`. No "all checked" filler, no calls.
            - Notify only for: forgotten commitment needing owner action, prepared result ready to forward, bill/deadline due ≤48h or overdue, or a gap you could not fix. One concise message, lead with the action, include the prepared draft/result.

            Manual use: when the owner asks "did you catch everything from today/yesterday?", run the same sweep on demand over the requested window and report what was recorded.
            """,
            triggers: ["daily analysis", "capture audit", "sweep", "forgot", "promise", "commitment", "забыл", "обещал"],
            tags: ["system-skill", "proactive", "memory", "audit"],
            version: "1.0.0",
            author: "OpenBot System",
            source: .builtInPreset("system-daily-capture-audit"),
            isEnabled: true,
            alwaysActive: false,
            directoryPath: "",
            skillFilePath: "builtin://system-daily-capture-audit",
            updatedAt: Date()
        )
    ]

    public static func skill(withID id: String) -> AgentSkill? {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allSystemSkills.first { $0.id.lowercased() == needle }
    }

    /// Maps built-in system skill IDs to installed preset IDs that supersede them in the prompt index
    /// so Chief never receives duplicate catalog entries for the same workflow.
    public static let supersededByPreset: [String: Set<String>] = [
        "system-video-download-transcribe": ["video-download-transcribe"],
        "system-documents-pdf-word": ["pdf-word-documents"],
        "system-telegram-readstate": ["telegram-intelligence-triage"],
        "system-skill-authoring": ["skill-authoring-self-evolution"],
        "system-subagents-and-skills": ["subagents-sandbox-diagnostics"],
        "system-web-monitoring-media-library": ["media-library-voice-exchange"],
        "system-voice-and-communication": ["media-library-voice-exchange"],
        "system-memory-temporal": ["memory-knowledge-architecture"],
        "system-event-triggers": ["proactive-scans-monitoring", "workflow-orchestrator"]
    ]

    /// Formats a compact, cache-friendly index of built-in System Skills for the agent's system prompt,
    /// omitting entries already covered by an enabled installed preset skill.
    public static func buildSystemPromptIndex(excludingInstalledSkillIDs installedIDs: Set<String> = []) -> String {
        let normalizedInstalled = Set(installedIDs.map { $0.lowercased() })
        var lines: [String] = [
            "SYSTEM SKILLS (built-in mechanics & capability guides — read anytime with skill_read / [[SKILL_READ]]):"
        ]
        for skill in allSystemSkills {
            if let superseding = supersededByPreset[skill.id],
               !superseding.isDisjoint(with: normalizedInstalled) {
                continue
            }
            lines.append("- `\(skill.id)` (v\(skill.version)) — \(skill.description)")
        }
        return lines.joined(separator: "\n")
    }
}
