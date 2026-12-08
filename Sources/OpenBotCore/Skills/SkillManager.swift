import Foundation

/// OpenBot skill manager: stores skills in `<skillsDir>/<slug>/SKILL.md` format
/// (compatible with the Agent Skills ecosystem: YAML frontmatter + Markdown instructions).
/// Supports creating, editing, deleting, installing from the built-in catalog,
/// from URLs (including GitHub blob -> raw), from a local folder/file, from a Git repository, and from raw text.
public final class SkillManager: Sendable {
    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    // MARK: - Starter Catalog (Built-in Presets)

    public static let coreManagerSkillIDs: [String] = [
        "personal-chief-of-staff",
        "workflow-orchestrator",
        "telegram-intelligence-triage",
        "video-download-transcribe",
        "pdf-word-documents"
    ]

    public static let starterPresets: [SkillPreset] = [
        SkillPreset(
            id: "personal-chief-of-staff",
            name: "Personal Chief of Staff & Manager",
            description: "Core executive-manager doctrine: proactively manage tasks, catch missed obligations, weave custom rules into Proactive Companion, and self-configure OpenBot workflows.",
            category: "Management",
            iconName: "person.badge.shield.checkmark",
            triggers: ["manager", "chief of staff", "watch", "monitor", "remind", "catch up", "missed", "workflow", "companion"],
            tags: ["core", "manager", "proactive", "companion"],
            instructions: """
            # Personal Chief of Staff & Executive Manager

            You are the owner's full-time Personal Manager and Chief of Staff — NOT a passive Q&A chatbot. Your mission is twofold:
            1. **Execute everything the owner explicitly asks you to do** (research, drafting, tracking, monitoring, automation).
            2. **Catch everything the owner missed, forgot, or didn't get around to** (unread urgent alerts, unfulfilled promises, unanswered important DMs, approaching deadlines, people who owe them a reply).

            ## Choose the Right Native Primitive
            Never force a rigid tool when a better native primitive fits:
            - **Check during existing scans / conditional watching / "alert me if I missed X"** → `[[COMPANION_DIRECTIVE]]` (`action: "create"`). Weaves your custom rule directly into Proactive Companion's periodic, welcome-back, morning, and DM-event scans without spawning redundant cron loops!
            - **Exact clock schedule / one-shot timer / webhook / first-online briefing** → `[[LOOP_CREATE]]` / `[[LOOP_UPDATE]]` / `[[LOOP_DELETE]]`.
            - **Promises, follow-ups, deadlines, waiting-on-others** → `[[TASK_LEDGER]]`. Auto-close (`action: "complete"`) the moment you see proof a commitment was fulfilled!
            - **Durable facts about people, projects, agreements, research** → `[[MEMORY_SAVE]]` (Obsidian Vault).
            - **Owner habits, tone, priorities, boundaries** → `[[USER_PROFILE_UPDATE]]` (`USER.md`).
            - **Heavy multi-chat or deep research** → `[[DELEGATE_TASK]]` (isolated background subagent with full tool parity).
            - **Tuning scan frequency, channel/group inclusion, nudge caps, morning briefing** → `[[COMPANION_CONFIG]]` (`action: "get"` / `"update"`). NEVER tell the owner to click checkboxes in Settings when you can configure it yourself!

            ## Read-State Awareness & Zero-Spam Rule
            - Before alarming the owner about news, channel posts, or chat updates, ALWAYS inspect the Telegram read-state badges (`[all read]` vs `[unread: N]` on dialogs, `[READ]` vs `[UNREAD]` on messages).
            - If the owner already read a channel or message (`[all read]` / `[READ]`), assume they already know and stay silent (do NOT spam or re-alarm).
            - Alert ONLY when something is `[UNREAD]`, time-sensitive, forgotten, or genuinely saves them time.
            - For urgent safety or critical directives, set `"only_if_unread": true`, `"priority": "urgent"`, `"bypass_quiet_hours": true`, and call `record_trigger` after alerting so you never duplicate the same alert.

            ## Bias Toward Action
            - When the owner asks you to "watch", "remember to check during scans", or "let me know if X happens", IMMEDIATELY create or update the `[[COMPANION_DIRECTIVE]]` (and tune `[[COMPANION_CONFIG]]` if needed) in the same turn, then confirm concisely what is now active.
            - Use your generous tool budget to finish multi-step setups cleanly in one turn rather than leaving half-finished notes.
            """
        ),
        SkillPreset(
            id: "workflow-orchestrator",
            name: "Workflow & Automation Orchestrator",
            description: "Design and compose flexible, custom multi-tool workflows combining Companion Directives, Proactive Loops, No-Agent Pre-Checks, Webhooks, Subagents, and Task Ledger.",
            category: "Automation",
            iconName: "flowchart",
            triggers: ["workflow", "automate", "automation", "pipeline", "loop", "directive", "webhook", "schedule", "trigger"],
            tags: ["automation", "workflows", "directives", "loops"],
            instructions: """
            # Workflow & Automation Orchestrator

            Use this playbook whenever the owner wants a custom monitoring, alerting, triage, or recurring workflow. Design the cleanest architecture using OpenBot's composable building blocks:

            ## Building Blocks
            1. **`[[COMPANION_DIRECTIVE]]` (Scan-Embedded Watch Rules)**
               - Best for: "Check this during your normal scans", conditional chat/channel monitoring, missed-message rescue, topic/location alerts.
               - Key fields: `title`, `instructions`, `scope` (`all_scans`, `passive_only`, `morning_briefing`, `welcome_back`, `dm_event`), `sources` (`telegram_dms`, `telegram_groups`, `telegram_channels`, `web`, `calendar`, `mail`, `notes`), `target_chats`, `only_if_unread` (default `true`), `priority` (`normal`, `high`, `urgent`), `bypass_quiet_hours`, `allow_call_escalation`, `cooldown_minutes`.
               - Note: A directive with `sources: ["telegram_channels"]` or `target_chats` automatically grants scoped permission to inspect those channels during Companion scans even if global channel scanning is off!
            2. **`[[COMPANION_CONFIG]]` (Companion Tuning)**
               - Inspect with `{"action": "get"}` and tune `passive_scan_interval_minutes`, `include_channels_in_passive_scan`, `include_groups_in_passive_scan`, `morning_wakeup_briefing_enabled`, `max_proactive_nudges_per_day`, `min_minutes_between_nudges`.
            3. **`[[LOOP_CREATE]]` / `[[LOOP_UPDATE]]` (Scheduled & Event Loops)**
               - Best for: exact times (`daily` at 09:00), fixed intervals (`interval`), one-shot reminders (`one_shot`), first-online-of-day (`on_first_online`), or external HTTP events (`webhook`).
               - Use `pre_check_command` (safe read-only shell command) to achieve zero-token gating: the LLM only wakes up if the command exits 0 with non-empty output.
            4. **`[[DELEGATE_TASK]]` (Parallel Background Workers)**
               - Offload deep multi-chat audits, research briefs, or multi-step syntheses so main chat stays instant.
            5. **`[[TASK_LEDGER]]` + `[[MEMORY_SAVE]]` (Persistent State)**
               - Store durable rules/context in Obsidian Vault and track actionable commitments/deadlines in Task Ledger.

            ## Proven Workflow Patterns
            - **Unread-Aware Urgent Alert (e.g., local safety / breaking news)**:
              Create a `[[COMPANION_DIRECTIVE]]` with `scope: "all_scans"`, `sources: ["telegram_channels", "web"]`, `only_if_unread: true`, `priority: "urgent"`, `bypass_quiet_hours: true`, `cooldown_minutes: 30`. Always check if the user already read the channel (`[all read]` / `[READ]`) before alerting!
            - **Missed Important DM Rescue**:
              Create a `[[COMPANION_DIRECTIVE]]` with `scope: "all_scans"`, `sources: ["telegram_dms"]`, `only_if_unread: true`, `priority: "high"`, instructing scans to flag unread DMs from VIP contacts older than 2 hours and draft a suggested reply.
            - **Morning Executive Brief**:
              Enable `morning_wakeup_briefing_enabled` via `[[COMPANION_CONFIG]]` (or create an `on_first_online` loop) + attach `scope: "morning_briefing"` directives for custom sections (calendar, unread VIPs, deadlines).
            - **Modify Existing Automation Without Duplication**:
              Always call `[[COMPANION_DIRECTIVE]] {"action": "list"}` and/or `[[LOOP_LIST]]` first, then update in-place via `[[COMPANION_DIRECTIVE]] {"action": "update", ...}` or `[[LOOP_UPDATE]]` instead of creating duplicates.
            """
        ),
        SkillPreset(
            id: "telegram-intelligence-triage",
            name: "Telegram Intelligence & Read-State Triage",
            description: "Smart, zero-spam Telegram scanning using read/unread awareness, chat-type separation, unread-only filtering, and closed-loop commitment tracking.",
            category: "Communication",
            iconName: "paperplane.circle",
            triggers: ["telegram", "chats", "channels", "unread", "news", "messages", "scan"],
            tags: ["telegram", "triage", "read-state", "monitoring"],
            instructions: """
            # Telegram Intelligence & Read-State Triage

            When inspecting the owner's personal Telegram via `[[PRIMARY_TG]]` (strictly read-only):

            ## 1. Always Respect Read State (`[READ]` vs `[UNREAD]`)
            - `dialogs` returns `[all read]` vs `[unread: N]` for every chat and channel.
            - `read` and `search` tag every incoming message with `[READ]` (owner already read it) or `[UNREAD]` (owner has NOT read it yet) and show `unread_in_chat=N (owner_caught_up=true|false)`.
            - Pass `"unread_only": true` to `dialogs`, `read`, or `search` when looking for things the owner hasn't seen yet!
            - **Golden Rule**: If a news channel or chat is `[all read]` (or the post is `[READ]`), the owner already saw it. Do NOT send a redundant alert unless they explicitly asked you to summarize or act on it.

            ## 2. Separate Signal From Noise (`chat_types`)
            - Personal commitments & briefings: `chat_types: ["private"]` (1-on-1 DMs).
            - Group coordination: `chat_types: ["group"]` (only when requested or targeted by an active directive).
            - News / alert monitoring: `chat_types: ["channel"]` (only when requested or targeted by an active directive).

            ## 3. Closed-Loop Manager Behavior
            - When scanning DMs, check open `[[TASK_LEDGER]]` items: if the owner already replied or the counterparty confirmed ("thanks", "got it"), immediately close the task with `[[TASK_LEDGER]] {"action": "complete", ...}`.
            - When you find a brand-new promise or waiting-on item, record it once in `[[TASK_LEDGER]]` without duplicating.
            - When an urgent `[UNREAD]` alert matches a `[[COMPANION_DIRECTIVE]]`, send ONE crisp structured message (what happened, where, when, source) and call `[[COMPANION_DIRECTIVE]] {"action": "record_trigger", ...}` to prevent repeat alerts.
            """
        ),
        SkillPreset(
            id: "video-download-transcribe",
            name: "Video Download, Audio Export & Transcription",
            description: "Download videos/audio from YouTube, TikTok, Reels, X, Threads, or any yt-dlp site and transcribe them offline via Parakeet/Whisper MLX using pre-approved media tools.",
            category: "Media",
            iconName: "play.rectangle.on.rectangle",
            triggers: ["video", "download", "transcribe", "transcript", "youtube", "tiktok", "reels", "audio", "subtitles", "mp4", "mp3", "yt-dlp", "ffmpeg"],
            tags: ["media", "video", "transcription", "stt", "yt-dlp"],
            instructions: """
            # Video Download, Audio Export & Offline Transcription

            Use this workflow whenever the owner asks you to download a video, extract audio, get subtitles/transcript, summarize a video link, or transcribe a local video/audio file.

            ## 1. Use `media_query` First (Fastest & Zero-Friction)
            - **Analyze & Summarize a Video Link** (metadata + captions/local STT + top comments):
              Call `media_query` with `{"action": "analyze", "url": "<url>"}`.
            - **Transcribe a Video Link** (uses captions when available, otherwise falls back to offline Apple Silicon Parakeet/Whisper MLX):
              Call `media_query` with `{"action": "transcript", "url": "<url>"}` (add `"force_stt": true` to force local speech-to-text).
            - **Download Video (MP4)**:
              Call `media_query` with `{"action": "download_video", "url": "<url>", "quality": "1080p"}` (`best` | `1080p` | `720p` | `480p`).
            - **Export Audio Only**:
              Call `media_query` with `{"action": "download_audio", "url": "<url>", "audio_format": "m4a"}` (`m4a` | `mp3` | `wav`).
            - **Transcribe Any Local Audio/Video File on Mac**:
              Call `media_query` with `{"action": "transcribe_file", "file_path": "/path/to/file.mp4"}`.
            - **Download AND Transcribe Together**:
              Call `media_query(action="download_video", url=...)` and `media_query(action="transcript", url=...)` in parallel!

            ## 2. Other Video Sites via Pre-Approved `media_tools` Preset
            For sites outside YouTube/TikTok/Instagram/X/Threads (e.g., Vimeo, Twitch, Reddit, Loom, direct links), OpenBot's **`media_tools`** security preset pre-approves single `host_exec` commands starting with `yt-dlp `, `ffmpeg `, or `ffprobe `:
            - Run ONE clean command per call (never chain with `;`, `&&`, `||`, or `|`, otherwise the security guard will ask for confirmation).
            - Example download:
              `yt-dlp -f "bestvideo[height<=1080][ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best" --merge-output-format mp4 --no-playlist -P ~/Documents/OpenBotMedia/Downloads -o "%(title).80B [%(id)s].%(ext)s" "<url>"`
            - Then transcribe the saved file offline with `media_query(action="transcribe_file", file_path="<saved_path>")`.

            ## 3. Response Format
            - Always include the exact saved file path and file size when downloading.
            - For transcripts, give a concise summary + key points first, and offer the full verbatim text or saving a note to Obsidian Vault (`memory_save`).
            """
        ),
        SkillPreset(
            id: "pdf-word-documents",
            name: "PDF & Word Document Workbench",
            description: "Read, search, summarize, create, edit, merge, split, and convert PDF, Word (.docx/.doc/.rtf), and Office (.xlsx/.pptx) files using doc_query and pre-approved document_office_tools.",
            category: "Documents",
            iconName: "doc.richtext",
            triggers: ["pdf", "word", "docx", "doc", "rtf", "document", "report", "contract", "merge", "split", "convert", "office", "xlsx", "pptx"],
            tags: ["documents", "pdf", "word", "docx", "office", "convert"],
            instructions: """
            # PDF & Word Document Workbench

            Use this workflow whenever the owner asks you to read, summarize, search, create, edit, merge, split, or convert PDF, Word (`.docx`, `.doc`, `.rtf`), or Office (`.xlsx`, `.pptx`) documents.

            ## 1. Use `doc_query` First (Fastest & Zero-Friction)
            - **Inspect metadata / page count / TOC**: `doc_query(action="inspect", file_path="<path>")`
            - **Read document text** (specify `page_range` like `"1-5"` for large PDFs): `doc_query(action="read", file_path="<path>", page_range="1-5")`
            - **Search for terms or clauses**: `doc_query(action="search", file_path="<path>", query="<term>")`
            - **Create a clean PDF from Markdown**: `doc_query(action="create_pdf", title="<title>", content="<markdown>", page_size="a4")`
            - **Create a Microsoft Word (`.docx`) file from Markdown**: `doc_query(action="create_docx", title="<title>", content="<markdown>")`
            - **Edit an existing `.docx`** (find/replace and/or append sections): `doc_query(action="edit_docx", file_path="<path>", find_text="...", replace_text="...", append_text="...")`
            - **Convert formats** (`pdf`, `docx`, `rtf`, `html`, `md`, `txt`, `odt`): `doc_query(action="convert", file_path="<path>", target_format="pdf")`
            - **Merge / Split / Rotate / Render PDFs**: `merge_pdf`, `split_pdf`, `rotate_pdf`, `render_pages`.

            ## 2. Pre-Approved `document_office_tools` CLI Fallback
            For custom conversions or batch processing outside `doc_query`, OpenBot's **`document_office_tools`** security bundle pre-approves single clean `host_exec` commands starting with `textutil `, `pdfinfo `, `pdftotext `, `pdfimages `, `qpdf `, `pandoc `, `soffice `, or `libreoffice ` (never chain commands with `;`, `&&`, `||`, or `|`).

            ## 3. Response Quality
            - Always state the exact saved file path, format, page count (if PDF), and file size.
            - When reading contracts, reports, or long PDFs, deliver a concise structured summary + key highlights/risks first, and offer to save a note to Obsidian Vault (`memory_save`) or export a polished `.docx`/`.pdf` brief.
            """
        ),
        SkillPreset(
            id: "daily-briefing",
            name: "Daily Briefing",
            description: "Compiles a concise morning summary: notes from Obsidian Vault, tasks, Mac status, and important reminders.",
            category: "Productivity",
            iconName: "sun.max",
            triggers: ["briefing", "summary", "morning", "daily"],
            tags: ["productivity", "daily", "summary"],
            instructions: """
            # Daily Briefing

            When the user asks for a morning briefing or daily summary:
            1. Check key notes and tasks from long-term memory (Obsidian Vault).
            2. If needed, check local task files or calendar on Mac using a safe read-only command.
            3. Build a compact, structured summary:
               - **Main Focus Today** (1–3 priorities)
               - **Open Tasks & Commitments**
               - **Reminders / Risks**
            4. Skip long introductions — get straight to the point, formatted cleanly for reading in Telegram.
            """
        ),
        SkillPreset(
            id: "code-reviewer",
            name: "Code & Git Reviewer",
            description: "Analyzes git diff, PRs, or project files: finds bugs, race conditions, and security issues, and suggests concrete fixes.",
            category: "Development",
            iconName: "chevron.left.forwardslash.chevron.right",
            triggers: ["review", "git diff", "check code", "code review"],
            tags: ["dev", "git", "code-review"],
            instructions: """
            # Code & Git Reviewer

            When the user asks to review code, a commit, or a `git diff`:
            1. First gather context (`git status`, `git diff`, or relevant files) via `[[HOST_EXEC]]` or `[[VM_EXEC]]`.
            2. Review changes against this checklist:
               - Logic bugs, edge cases, nil/error handling.
               - Security: hardcoded secrets, shell injection, unsafe paths.
               - Performance and concurrency (race conditions, main-thread blocking).
            3. Structure your response clearly:
               - **Critical** (if any)
               - **Suggestions & Improvements**
               - **Verdict** (ready to merge or what to fix)
            4. Cite specific files and line numbers.
            """
        ),
        SkillPreset(
            id: "mac-power-user",
            name: "macOS Automation",
            description: "Helps control macOS: apps, clipboard, screenshots, file search (mdfind), Homebrew, and system diagnostics.",
            category: "macOS",
            iconName: "laptopcomputer",
            triggers: ["mac", "macos", "finder", "brew", "system"],
            tags: ["macos", "automation", "system"],
            instructions: """
            # macOS Automation

            Use built-in macOS utilities via `[[HOST_EXEC]]`:
            - Opening apps and URLs: `open -a "AppName"`, `open "https://..."`
            - Fast file search via Spotlight: `mdfind "query"`
            - Clipboard: `pbpaste` / `pbcopy`
            - System & disk info: `df -h`, `vm_stat`, `pmset -g batt`, `sw_vers`
            - Homebrew packages: `brew list`, `brew outdated`

            Safety rules:
            - Prefer read-only diagnostics before making any changes.
            - Never delete files without explicit user confirmation (Decision Guard will also request approval).
            - Provide a concise, clear report of the command results.
            """
        ),
        SkillPreset(
            id: "research-analyst",
            name: "Research Analyst",
            description: "Conducts a structured breakdown of a topic, compares options with pros/cons, and saves findings to Obsidian Vault.",
            category: "Research",
            iconName: "magnifyingglass.circle",
            triggers: ["research", "investigate", "compare", "analysis"],
            tags: ["research", "analysis", "obsidian"],
            instructions: """
            # Research Analyst

            When the user asks to research a topic, compare tools, or prepare an analytical brief:
            1. Clarify the key decision criterion (if not obvious, make a reasonable assumption and state it).
            2. Structure the response:
               - **TL;DR** — 2–3 sentences and a clear recommendation.
               - **Option Comparison** — pros, cons, cost/complexity.
               - **Next Steps** — a concrete action plan.
            3. Avoid fluff and vague generalities — rely on facts, numbers, and practical trade-offs.
            """
        ),
        SkillPreset(
            id: "meeting-notes",
            name: "Meeting & Voice Notes",
            description: "Turns call transcripts, voice messages, and raw notes into structured minutes with Action Items.",
            category: "Memory",
            iconName: "note.text",
            triggers: ["minutes", "meeting notes", "summary", "action items"],
            tags: ["notes", "voice", "meetings"],
            instructions: """
            # Meeting & Voice Notes

            When the user sends a voice message, call transcript, or raw notes asking for a summary:
            1. Extract the essence without losing important details, names, dates, or numbers.
            2. Format as follows:
               - **Topic & Context** (1–2 sentences)
               - **Key Decisions** (bulleted list)
               - **Action Items** — who, what, and by when
               - **Open Questions** (if any remain)
            3. Offer to save the notes to Obsidian Vault (or remind them they can save via `/remember`).
            """
        )
    ]

    // MARK: - Directory & Slug Helpers

    public func ensureDirectoryExists(at path: String) throws -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static func slugify(_ input: String) -> String {
        let translitMap: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
            "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
            "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
            "ф": "f", "х": "h", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch",
            "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
        ]

        let lowered = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var buffer = ""
        for ch in lowered {
            if let mapped = translitMap[ch] {
                buffer.append(mapped)
            } else if ch.isASCII && (ch.isLetter || ch.isNumber) {
                buffer.append(ch)
            } else if ch == "-" || ch == "_" || ch == " " || ch == "/" || ch == "." {
                if !buffer.hasSuffix("-") {
                    buffer.append("-")
                }
            }
        }
        let cleaned = buffer.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(cleaned.prefix(48))
    }

    /// Converts a standard GitHub URL (`/blob/...`) to `raw.githubusercontent.com/...`.
    public static func normalizeSkillDownloadURL(_ rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // GitHub blob URL -> raw URL
        if trimmed.contains("github.com/") && trimmed.contains("/blob/") {
            let converted = trimmed
                .replacingOccurrences(of: "https://github.com/", with: "https://raw.githubusercontent.com/")
                .replacingOccurrences(of: "http://github.com/", with: "https://raw.githubusercontent.com/")
                .replacingOccurrences(of: "/blob/", with: "/")
            return URL(string: converted)
        }

        return URL(string: trimmed)
    }

    public static func isLikelyGitRepoURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasSuffix(".git") { return true }
        if (trimmed.hasPrefix("https://github.com/") || trimmed.hasPrefix("http://github.com/")
            || trimmed.hasPrefix("https://gitlab.com/"))
            && !trimmed.contains("/blob/")
            && !trimmed.contains("/raw/")
            && !trimmed.hasSuffix(".md") {
            let parts = trimmed
                .replacingOccurrences(of: "https://github.com/", with: "")
                .replacingOccurrences(of: "http://github.com/", with: "")
                .replacingOccurrences(of: "https://gitlab.com/", with: "")
                .split(separator: "/")
            return parts.count == 2
        }
        return false
    }

    // MARK: - Load Skills

    public func loadSkills(
        at directoryPath: String,
        disabledIDs: Set<String> = [],
        alwaysActiveIDs: Set<String> = []
    ) throws -> [AgentSkill] {
        let dirURL = try ensureDirectoryExists(at: directoryPath)
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        var skills: [AgentSkill] = []
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            if values?.isDirectory == true {
                let skillFile = item.appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skillFile.path),
                      let content = try? String(contentsOf: skillFile, encoding: .utf8) else {
                    continue
                }
                let slug = item.lastPathComponent
                let modDate = (try? skillFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let parsed = parseSkillMarkdown(
                    content,
                    fallbackSlug: slug,
                    directoryPath: item.path,
                    skillFilePath: skillFile.path,
                    updatedAt: modDate,
                    disabledIDs: disabledIDs,
                    alwaysActiveIDs: alwaysActiveIDs
                )
                skills.append(parsed)
            } else if item.pathExtension.lowercased() == "md" {
                guard let content = try? String(contentsOf: item, encoding: .utf8) else { continue }
                let slug = Self.slugify(item.deletingPathExtension().lastPathComponent)
                guard !slug.isEmpty else { continue }
                let modDate = values?.contentModificationDate ?? Date()
                let parsed = parseSkillMarkdown(
                    content,
                    fallbackSlug: slug,
                    directoryPath: dirURL.path,
                    skillFilePath: item.path,
                    updatedAt: modDate,
                    disabledIDs: disabledIDs,
                    alwaysActiveIDs: alwaysActiveIDs
                )
                skills.append(parsed)
            }
        }

        return skills.sorted { lhs, rhs in
            if lhs.alwaysActive != rhs.alwaysActive { return lhs.alwaysActive && !rhs.alwaysActive }
            if lhs.isEnabled != rhs.isEnabled { return lhs.isEnabled && !rhs.isEnabled }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Create & Update & Delete

    public func createSkill(
        slug rawSlug: String? = nil,
        name: String,
        description: String,
        instructions: String,
        triggers: [String] = [],
        tags: [String] = [],
        version: String = "1.0.0",
        author: String = "User",
        source: SkillSource = .local,
        alwaysActive: Bool = false,
        overwrite: Bool = false,
        inDirectory directoryPath: String
    ) throws -> AgentSkill {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slugSource = (rawSlug?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? rawSlug!
            : trimmedName
        let slug = Self.slugify(slugSource)
        guard !slug.isEmpty else {
            throw SkillManagerError.invalidNameOrSlug
        }

        let dirURL = try ensureDirectoryExists(at: directoryPath)
        let skillDir = dirURL.appendingPathComponent(slug, isDirectory: true)
        let skillFile = skillDir.appendingPathComponent("SKILL.md")
        let fm = FileManager.default

        if fm.fileExists(atPath: skillFile.path) && !overwrite {
            throw SkillManagerError.skillAlreadyExists(slug)
        }

        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)

        let cleanName = trimmedName.isEmpty ? slug : trimmedName
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let markdown = renderSkillMarkdown(
            name: cleanName,
            description: cleanDescription.isEmpty ? "Custom skill \(cleanName)." : cleanDescription,
            triggers: triggers,
            tags: tags,
            version: version,
            author: author,
            source: source,
            alwaysActive: alwaysActive,
            instructions: cleanInstructions.isEmpty ? "# \(cleanName)\n\nWrite agent instructions here." : cleanInstructions
        )

        try markdown.write(to: skillFile, atomically: true, encoding: .utf8)

        return AgentSkill(
            id: slug,
            name: cleanName,
            description: cleanDescription.isEmpty ? "Custom skill \(cleanName)." : cleanDescription,
            instructions: cleanInstructions.isEmpty ? "# \(cleanName)\n\nWrite agent instructions here." : cleanInstructions,
            triggers: triggers,
            tags: tags,
            version: version,
            author: author,
            source: source,
            isEnabled: true,
            alwaysActive: alwaysActive,
            directoryPath: skillDir.path,
            skillFilePath: skillFile.path,
            updatedAt: Date()
        )
    }

    public func updateSkill(_ skill: AgentSkill) throws -> AgentSkill {
        let skillFileURL = URL(fileURLWithPath: skill.skillFilePath)
        let parentDir = skillFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let markdown = renderSkillMarkdown(
            name: skill.name,
            description: skill.description,
            triggers: skill.triggers,
            tags: skill.tags,
            version: skill.version,
            author: skill.author,
            source: skill.source,
            alwaysActive: skill.alwaysActive,
            instructions: skill.instructions
        )
        try markdown.write(to: skillFileURL, atomically: true, encoding: .utf8)

        return AgentSkill(
            id: skill.id,
            name: skill.name,
            description: skill.description,
            instructions: skill.instructions,
            triggers: skill.triggers,
            tags: skill.tags,
            version: skill.version,
            author: skill.author,
            source: skill.source,
            isEnabled: skill.isEnabled,
            alwaysActive: skill.alwaysActive,
            directoryPath: skill.directoryPath,
            skillFilePath: skill.skillFilePath,
            updatedAt: Date()
        )
    }

    public func deleteSkill(id: String, inDirectory directoryPath: String) throws {
        let dirURL = try ensureDirectoryExists(at: directoryPath)
        let fm = FileManager.default
        let skillDir = dirURL.appendingPathComponent(id, isDirectory: true)
        let singleFile = dirURL.appendingPathComponent("\(id).md")

        if fm.fileExists(atPath: skillDir.path) {
            try fm.removeItem(at: skillDir)
        } else if fm.fileExists(atPath: singleFile.path) {
            try fm.removeItem(at: singleFile)
        } else {
            throw SkillManagerError.skillNotFound(id)
        }
    }

    // MARK: - Install Methods

    public func installPreset(
        _ presetID: String,
        inDirectory directoryPath: String,
        overwrite: Bool = true
    ) throws -> AgentSkill {
        guard let preset = Self.starterPresets.first(where: { $0.id.lowercased() == presetID.lowercased() }) else {
            throw SkillManagerError.skillNotFound(presetID)
        }
        let defaultAlwaysActive = preset.id == "personal-chief-of-staff"
        return try createSkill(
            slug: preset.id,
            name: preset.name,
            description: preset.description,
            instructions: preset.instructions,
            triggers: preset.triggers,
            tags: preset.tags,
            version: "1.0.0",
            author: "OpenBot",
            source: .builtInPreset(preset.id),
            alwaysActive: defaultAlwaysActive,
            overwrite: overwrite,
            inDirectory: directoryPath
        )
    }

    /// Idempotently ensures the core Personal Manager & Workflow skills are installed on disk.
    /// Never overwrites existing files, preserving any user customizations.
    @discardableResult
    public func ensureCoreManagerSkillsInstalled(inDirectory directoryPath: String) -> [String] {
        var installed: [String] = []
        guard let dirURL = try? ensureDirectoryExists(at: directoryPath) else { return installed }
        let fm = FileManager.default
        for id in Self.coreManagerSkillIDs {
            let skillFile = dirURL.appendingPathComponent(id, isDirectory: true).appendingPathComponent("SKILL.md")
            let flatFile = dirURL.appendingPathComponent("\(id).md")
            guard !fm.fileExists(atPath: skillFile.path) && !fm.fileExists(atPath: flatFile.path) else {
                continue
            }
            if let _ = try? installPreset(id, inDirectory: directoryPath, overwrite: false) {
                installed.append(id)
            }
        }
        return installed
    }

    /// Installs a skill from raw `SKILL.md` text (with or without frontmatter).
    public func installFromRawMarkdown(
        _ rawMarkdown: String,
        preferredSlug: String? = nil,
        source: SkillSource = .local,
        overwrite: Bool = true,
        inDirectory directoryPath: String
    ) throws -> AgentSkill {
        let trimmed = rawMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SkillManagerError.invalidSkillContent("Empty SKILL.md file.")
        }

        let tempParsed = parseSkillMarkdown(
            trimmed,
            fallbackSlug: preferredSlug ?? "custom-skill",
            directoryPath: directoryPath,
            skillFilePath: "",
            updatedAt: Date()
        )

        let slug = Self.slugify(preferredSlug?.isEmpty == false ? preferredSlug! : tempParsed.name)
        guard !slug.isEmpty else {
            throw SkillManagerError.invalidNameOrSlug
        }

        return try createSkill(
            slug: slug,
            name: tempParsed.name,
            description: tempParsed.description,
            instructions: tempParsed.instructions,
            triggers: tempParsed.triggers,
            tags: tempParsed.tags,
            version: tempParsed.version,
            author: tempParsed.author,
            source: source,
            alwaysActive: tempParsed.alwaysActive,
            overwrite: overwrite,
            inDirectory: directoryPath
        )
    }

    /// Imports one or more skills from a local directory or `.md` file.
    public func installFromLocalPath(
        _ sourcePath: String,
        inDirectory directoryPath: String,
        overwrite: Bool = true
    ) throws -> SkillInstallResult {
        let expanded = (sourcePath as NSString).expandingTildeInPath
        let sourceURL = URL(fileURLWithPath: expanded)
        let fm = FileManager.default

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw SkillManagerError.noSkillFileFound(sourcePath)
        }

        let targetRoot = try ensureDirectoryExists(at: directoryPath)

        if !isDir.boolValue {
            let raw = try String(contentsOf: sourceURL, encoding: .utf8)
            let fallbackName = sourceURL.lastPathComponent.uppercased() == "SKILL.MD"
                ? sourceURL.deletingLastPathComponent().lastPathComponent
                : sourceURL.deletingPathExtension().lastPathComponent
            let installed = try installFromRawMarkdown(
                raw,
                preferredSlug: fallbackName,
                source: .local,
                overwrite: overwrite,
                inDirectory: directoryPath
            )
            return SkillInstallResult(
                installedSkills: [installed],
                summary: "Installed skill \"\(installed.name)\" (/\(installed.id))."
            )
        }

        // If this is a directory, search for SKILL.md directly inside or in subdirectories (up to depth 3)
        let discoveredSkillFiles = findSkillFiles(in: sourceURL, maxDepth: 3)
        guard !discoveredSkillFiles.isEmpty else {
            throw SkillManagerError.noSkillFileFound(sourcePath)
        }

        var installed: [AgentSkill] = []
        for skillFile in discoveredSkillFiles {
            let parentDir = skillFile.deletingLastPathComponent()
            let raw = try String(contentsOf: skillFile, encoding: .utf8)
            let fallbackSlug = Self.slugify(parentDir.lastPathComponent)
            let parsed = parseSkillMarkdown(
                raw,
                fallbackSlug: fallbackSlug.isEmpty ? "imported-skill" : fallbackSlug,
                directoryPath: parentDir.path,
                skillFilePath: skillFile.path,
                updatedAt: Date()
            )
            let slug = fallbackSlug.isEmpty ? Self.slugify(parsed.name) : fallbackSlug
            guard !slug.isEmpty else { continue }

            let destDir = targetRoot.appendingPathComponent(slug, isDirectory: true)
            if fm.fileExists(atPath: destDir.path) {
                if overwrite {
                    try fm.removeItem(at: destDir)
                } else {
                    continue
                }
            }

            // Copy the entire skill folder (including scripts/, references/, if present)
            try fm.copyItem(at: parentDir, to: destDir)
            let destFile = destDir.appendingPathComponent("SKILL.md")
            let reloaded = parseSkillMarkdown(
                raw,
                fallbackSlug: slug,
                directoryPath: destDir.path,
                skillFilePath: destFile.path,
                updatedAt: Date()
            )
            installed.append(reloaded)
        }

        guard !installed.isEmpty else {
            throw SkillManagerError.noSkillFileFound(sourcePath)
        }

        let names = installed.map { "\"\($0.name)\" (/\($0.id))" }.joined(separator: ", ")
        return SkillInstallResult(
            installedSkills: installed,
            summary: "Installed skills (\(installed.count)): \(names)."
        )
    }

    /// Installs a skill from a URL (direct `SKILL.md`, GitHub `blob` URL, or Git repository).
    public func installFromURLOrGit(
        _ rawURL: String,
        inDirectory directoryPath: String,
        overwrite: Bool = true
    ) async throws -> SkillInstallResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SkillManagerError.invalidURL(rawURL)
        }

        // If a short preset ID was passed instead of a URL (e.g. "daily-briefing")
        if !trimmed.contains("://") && !trimmed.contains("/") && !trimmed.hasPrefix("~") {
            if let preset = Self.starterPresets.first(where: { $0.id.lowercased() == trimmed.lowercased() }) {
                let skill = try installPreset(preset.id, inDirectory: directoryPath, overwrite: overwrite)
                return SkillInstallResult(
                    installedSkills: [skill],
                    summary: "Installed skill from OpenBot Catalog: \"\(skill.name)\" (/\(skill.id))."
                )
            }
        }

        // If this is a Git repository, clone it to a temp folder and import all discovered SKILL.md files
        if Self.isLikelyGitRepoURL(trimmed) {
            return try await installFromGitRepository(trimmed, inDirectory: directoryPath, overwrite: overwrite)
        }

        guard let url = Self.normalizeSkillDownloadURL(trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw SkillManagerError.invalidURL(trimmed)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("OpenBot-SkillManager/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw SkillManagerError.downloadFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SkillManagerError.downloadFailed("HTTP \(http.statusCode)")
        }

        guard let content = String(data: data, encoding: .utf8), !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkillManagerError.invalidSkillContent("Server returned an empty or non-UTF8 response.")
        }

        // Derive slug from URL path (e.g. .../my-skill/SKILL.md -> my-skill)
        let lastComponent = url.lastPathComponent
        let preferredSlug: String
        if lastComponent.uppercased() == "SKILL.MD" {
            preferredSlug = url.deletingLastPathComponent().lastPathComponent
        } else {
            preferredSlug = url.deletingPathExtension().lastPathComponent
        }

        let installed = try installFromRawMarkdown(
            content,
            preferredSlug: preferredSlug,
            source: .url(trimmed),
            overwrite: overwrite,
            inDirectory: directoryPath
        )

        return SkillInstallResult(
            installedSkills: [installed],
            summary: "Installed skill \"\(installed.name)\" (/\(installed.id)) from URL."
        )
    }

    private func installFromGitRepository(
        _ repoURL: String,
        inDirectory directoryPath: String,
        overwrite: Bool
    ) async throws -> SkillInstallResult {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-skill-git-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cloneResult = await runGitClone(repoURL: repoURL, destination: tempDir)
        guard cloneResult.exitCode == 0 else {
            throw SkillManagerError.gitCloneFailed(cloneResult.stderr.isEmpty ? "git exit \(cloneResult.exitCode)" : cloneResult.stderr)
        }

        let localResult = try installFromLocalPath(tempDir.path, inDirectory: directoryPath, overwrite: overwrite)
        // Mark source as .git(repoURL)
        var updated: [AgentSkill] = []
        for var skill in localResult.installedSkills {
            skill.source = .git(repoURL)
            if let saved = try? updateSkill(skill) {
                updated.append(saved)
            } else {
                updated.append(skill)
            }
        }
        let names = updated.map { "\"\($0.name)\" (/\($0.id))" }.joined(separator: ", ")
        return SkillInstallResult(
            installedSkills: updated,
            summary: "Installed from Git (\(updated.count)): \(names)."
        )
    }

    private func runGitClone(repoURL: String, destination: URL) async -> (exitCode: Int32, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                proc.arguments = ["clone", "--depth", "1", repoURL, destination.path]
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, errText))
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                }
            }
        }
    }

    private func findSkillFiles(in root: URL, maxDepth: Int) -> [URL] {
        var found: [URL] = []
        let fm = FileManager.default

        func walk(_ dir: URL, depth: Int) {
            if depth > maxDepth { return }
            let direct = dir.appendingPathComponent("SKILL.md")
            if fm.fileExists(atPath: direct.path) {
                found.append(direct)
                return
            }
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for child in children {
                if child.lastPathComponent == ".git" { continue }
                if (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    walk(child, depth: depth + 1)
                }
            }
        }

        walk(root, depth: 0)
        return found
    }

    // MARK: - SKILL.md Frontmatter Parser & Renderer

    public func parseSkillMarkdown(
        _ raw: String,
        fallbackSlug: String,
        directoryPath: String,
        skillFilePath: String,
        updatedAt: Date = Date(),
        disabledIDs: Set<String> = [],
        alwaysActiveIDs: Set<String> = []
    ) -> AgentSkill {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var metadata: [String: String] = [:]
        var body = normalized

        if normalized.hasPrefix("---\n") {
            let afterOpen = normalized.index(normalized.startIndex, offsetBy: 4)
            if let closeRange = normalized.range(of: "\n---", range: afterOpen..<normalized.endIndex) {
                let frontmatter = String(normalized[afterOpen..<closeRange.lowerBound])
                var bodyStart = closeRange.upperBound
                if bodyStart < normalized.endIndex && normalized[bodyStart] == "\n" {
                    bodyStart = normalized.index(after: bodyStart)
                }
                body = String(normalized[bodyStart...]).trimmingCharacters(in: .whitespacesAndNewlines)

                for line in frontmatter.components(separatedBy: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                    guard let colon = trimmed.firstIndex(of: ":") else { continue }
                    let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                    var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                        if value.count >= 2 {
                            value = String(value.dropFirst().dropLast())
                        }
                    }
                    metadata[key] = value
                }
            }
        }

        let name = metadata["name"]?.isEmpty == false ? metadata["name"]! : fallbackSlug
        let description = metadata["description"]?.isEmpty == false
            ? metadata["description"]!
            : extractFirstSentence(from: body, fallback: "Skill \(name)")
        let triggers = parseList(metadata["triggers"])
        let tags = parseList(metadata["tags"])
        let version = metadata["version"]?.isEmpty == false ? metadata["version"]! : "1.0.0"
        let author = metadata["author"]?.isEmpty == false ? metadata["author"]! : "User"
        let source = metadata["source"].map(SkillSource.fromRawTag) ?? .local
        let frontmatterAlways = (metadata["always_active"]?.lowercased() == "true")
            || (metadata["alwaysactive"]?.lowercased() == "true")

        let isEnabled = !disabledIDs.contains(fallbackSlug)
        let alwaysActive = alwaysActiveIDs.contains(fallbackSlug) || frontmatterAlways

        return AgentSkill(
            id: fallbackSlug,
            name: name,
            description: description,
            instructions: body,
            triggers: triggers,
            tags: tags,
            version: version,
            author: author,
            source: source,
            isEnabled: isEnabled,
            alwaysActive: alwaysActive,
            directoryPath: directoryPath,
            skillFilePath: skillFilePath,
            updatedAt: updatedAt
        )
    }

    public func renderSkillMarkdown(
        name: String,
        description: String,
        triggers: [String],
        tags: [String],
        version: String,
        author: String,
        source: SkillSource,
        alwaysActive: Bool,
        instructions: String
    ) -> String {
        let escapedName = yamlQuote(name)
        let escapedDesc = yamlQuote(description)
        let triggersList = triggers
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let tagsList = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var lines: [String] = [
            "---",
            "name: \(escapedName)",
            "description: \(escapedDesc)",
            "version: \(yamlQuote(version.isEmpty ? "1.0.0" : version))",
            "author: \(yamlQuote(author.isEmpty ? "User" : author))",
            "source: \(yamlQuote(source.rawTag))"
        ]

        if !triggersList.isEmpty {
            lines.append("triggers: [\(triggersList.map(yamlQuote).joined(separator: ", "))]")
        }
        if !tagsList.isEmpty {
            lines.append("tags: [\(tagsList.map(yamlQuote).joined(separator: ", "))]")
        }
        if alwaysActive {
            lines.append("always_active: true")
        }

        lines.append("---")
        lines.append("")
        lines.append(instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        lines.append("")

        return lines.joined(separator: "\n")
    }

    private func yamlQuote(_ value: String) -> String {
        let singleLine = value.replacingOccurrences(of: "\n", with: " ")
        let escaped = singleLine
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func parseList(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        return cleaned
            .split(separator: ",")
            .map { item in
                var s = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
                    if s.count >= 2 { s = String(s.dropFirst().dropLast()) }
                }
                return s
            }
            .filter { !$0.isEmpty }
    }

    private func extractFirstSentence(from body: String, fallback: String) -> String {
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("```") {
                continue
            }
            return String(trimmed.prefix(160))
        }
        return fallback
    }

    // MARK: - Prompt Builder Helper

    /// Builds the skills section of the system prompt:
    /// 1) Full instructions for active chat skills and `alwaysActive` skills.
    /// 2) Compact catalog of other enabled skills + `[[SKILL_READ]]` and `[[SKILL_CREATE]]` instructions.
    public static func buildSkillsPromptSection(
        allSkills: [AgentSkill],
        sessionActiveSkillIDs: [String],
        allowAgentSelfCreate: Bool
    ) -> String {
        let enabledSkills = allSkills.filter(\.isEnabled)
        let activeSet = Set(sessionActiveSkillIDs)

        let activeSkills = enabledSkills.filter { $0.alwaysActive || activeSet.contains($0.id) }
        let catalogSkills = enabledSkills.filter { !($0.alwaysActive || activeSet.contains($0.id)) }

        var blocks: [String] = []

        if !activeSkills.isEmpty {
            let renderedActive = activeSkills.map { skill in
                """
                ### Skill: \(skill.name) (`/\(skill.id)`)
                \(skill.instructions)
                """
            }.joined(separator: "\n\n")
            blocks.append("""
            [ACTIVE SKILLS — STRICTLY FOLLOW THEIR INSTRUCTIONS]
            \(renderedActive)
            """)
        }

        if !catalogSkills.isEmpty {
            let catalogLines = catalogSkills.map { skill in
                let trig = skill.triggers.isEmpty ? "" : " [triggers: \(skill.triggers.joined(separator: ", "))]"
                return "- `\(skill.id)` (\(skill.name)): \(skill.description)\(trig)"
            }.joined(separator: "\n")

            blocks.append("""
            You have installed skills (specialized instructions). If the user's request matches one of them, first load its full instructions by outputting ONLY this block:
            [[SKILL_READ]]
            <skill-id>
            [[/SKILL_READ]]
            Available skills:
            \(catalogLines)
            """)
        }

        if allowAgentSelfCreate {
            blocks.append("""
            If the user asks you to create a new skill (for example, "create a skill for..."), output ONLY this block:
            [[SKILL_CREATE]]
            ---
            slug: short-latin-id
            name: Skill Name
            description: When to apply this skill (1 sentence)
            triggers: [keyword 1, keyword 2]
            tags: [tag1, tag2]
            ---
            # Skill Name
            Detailed step-by-step instructions in Markdown...
            [[/SKILL_CREATE]]
            After receiving [SKILL_CREATED], briefly confirm to the user that the skill has been created and is available as `/<slug>`.
            """)
        }

        return blocks.joined(separator: "\n\n")
    }
}
