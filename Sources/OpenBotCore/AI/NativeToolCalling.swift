import Foundation
import CryptoKit

// MARK: - Native JSON Schema Tool Definitions (OpenAI / OpenRouter / Anthropic)

/// Represents a JSON Schema value for tool parameter definitions.
public indirect enum JSONSchemaValue: Codable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONSchemaValue])
    case object([String: JSONSchemaValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONSchemaValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONSchemaValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .bool(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }

    public static func prop(_ type: String, description: String, enumValues: [String]? = nil) -> JSONSchemaValue {
        var dict: [String: JSONSchemaValue] = [
            "type": .string(type),
            "description": .string(description)
        ]
        if let enumValues, !enumValues.isEmpty {
            dict["enum"] = .array(enumValues.map { .string($0) })
        }
        return .object(dict)
    }

    public static func stringArrayProp(description: String) -> JSONSchemaValue {
        .object([
            "type": .string("array"),
            "description": .string(description),
            "items": .object(["type": .string("string")])
        ])
    }

    public static func objectSchema(
        properties: [String: JSONSchemaValue],
        required: [String] = []
    ) -> JSONSchemaValue {
        var dict: [String: JSONSchemaValue] = [
            "type": .string("object"),
            "properties": .object(properties)
        ]
        if !required.isEmpty {
            dict["required"] = .array(required.map { .string($0) })
        }
        return .object(dict)
    }
}

/// Provider-agnostic native tool definition (maps cleanly to OpenAI/OpenRouter `tools` and Anthropic `tools`).
public struct NativeToolDefinition: Codable, Equatable, Sendable {
    public let name: String
    public let description: String
    public let parameters: JSONSchemaValue

    public init(name: String, description: String, parameters: JSONSchemaValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

/// A native tool call emitted by an LLM (OpenAI/OpenRouter `tool_calls` or Anthropic `tool_use`).
public struct NativeToolCall: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let argumentsJSON: String

    public init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }

    /// Maps a native function name (e.g. `primary_tg` or `PRIMARY_TG`) to the canonical OpenBot tool tag.
    public var canonicalTagName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Extracts a single plain-text parameter for tools that expect a bare string (e.g. `HOST_EXEC`, `VM_EXEC`, `SKILL_READ`, `CALL_OWNER`).
    public func extractPlainTextPayload(preferredKeys: [String]) -> String {
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return trimmed
        }
        for key in preferredKeys {
            if let value = obj[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if obj.count == 1, let onlyString = obj.values.first as? String {
            return onlyString.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Detects when a shell command payload is actually raw/truncated JSON tool arguments
    /// (e.g. `{"command": "python3 ...` cut off mid-generation) so it is never sent to Security Check or executed.
    public static func looksLikeMalformedJSONWrapper(_ payload: String) -> Bool {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return false }
        let lower = trimmed.lowercased()
        return lower.contains("\"command\"") || lower.contains("\"cmd\"") || lower.contains("\"script\"")
    }
}

// MARK: - OpenBot Native Tool Registry

public enum OpenBotToolRegistry {
    /// Returns the complete JSON Schema tool catalog for native provider tool calling.
    public static func buildTools(
        vmAvailable: Bool,
        allowOutgoingCall: Bool,
        skillsEnabled: Bool,
        allowSelfCreateSkills: Bool = true,
        manageAgents: Bool = false
    ) -> [NativeToolDefinition] {
        var tools: [NativeToolDefinition] = []
        if manageAgents {
            tools.append(NativeToolDefinition(
                name: "manage_agents",
                description: "Manage saved specialists in Chief chat. List first. Deletion requires owner confirmation.",
                parameters: .objectSchema(properties: [
                    "action": .prop("string", description: "list, create, assign, cancel or delete"),
                    "id": .prop("string", description: "Run ID to cancel"),
                    "task_id": .prop("string", description: "Required for continuation. Copy from the last assignment result."),
                    "mode": .prop("string", description: "keep for follow-up, compact for long threads, fresh for independent briefs without task_id", enumValues: ["keep", "compact", "fresh"]),
                    "name": .prop("string", description: "Exact specialist name"),
                    "preset": .prop("string", description: "Scout, Orbit, Verifier or Keeper. Tool access requires owner review."),
                    "instructions": .prop("string", description: "Custom role instructions for creation"),
                    "task": .prop("string", description: "Assignment with expected result"),
                    "context": .prop("string", description: "Relevant handoff from another specialist")
                ], required: ["action"])
            ))
        }

        if vmAvailable {
            tools.append(NativeToolDefinition(
                name: "vm_exec",
                description: "DEFAULT autonomous bash terminal inside the isolated Ubuntu Linux VM (/workspace, with /vault mounted read-only). Runs directly WITHOUT asking the owner for confirmation (auto-starts/wakes the VM on demand). ALWAYS prefer vm_exec over host_exec for Python/bash scripts, text/data processing (grep, sed, awk, jq), curl/wget, yt-dlp, ffmpeg, scraping, installing packages, building/testing code, and scratch work.",
                parameters: .objectSchema(
                    properties: [
                        "command": .prop("string", description: "Bash command to run directly inside the isolated Linux VM.")
                    ],
                    required: ["command"]
                )
            ))
        }

        tools.append(contentsOf: [
            NativeToolDefinition(
                name: "host_exec",
                description: "Execute a zsh command on the owner's macOS host. Subject to strict security checks that may interrupt the owner for confirmation. Use ONLY when the task is specifically tied to the owner's Mac (opening macOS apps/URLs, Spotlight, clipboard, local Mac files outside /workspace, Homebrew, macOS diagnostics). For general scripts, downloads, media/text processing, and experiments, use vm_exec instead.",
                parameters: .objectSchema(
                    properties: [
                        "command": .prop("string", description: "The macOS-specific zsh command to run.")
                    ],
                    required: ["command"]
                )
            ),
            NativeToolDefinition(
                name: "primary_tg",
                description: "Strictly read-only access to the owner's personal Telegram account. Supports dialogs, read, read_batch (multiple chats in one call), search, calls (call history with direction/status/duration), and transcribe_voice (transcribe voice messages or video notes locally via Parakeet/MLX STT). Messages include [READ]/[UNREAD] badges, inline phone call entries, and [reactions: ...] summaries.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Action to perform.", enumValues: ["status", "dialogs", "read", "read_batch", "search", "calls", "transcribe_voice"]),
                        "chat": .prop("string", description: "Chat ID, @username, or title (for 'read', 'transcribe_voice', or scoped 'search'/'calls')."),
                        "chats": .stringArrayProp(description: "List of chat IDs, @usernames, or titles for 'read_batch'."),
                        "query": .prop("string", description: "Search query or dialog title filter."),
                        "limit": .prop("integer", description: "Max dialogs, messages, calls, or voice notes to return. Omit (or pass 0) on read/read_batch/search to pull up to the owner's configured context depth or full period when unlimited mode is enabled."),
                        "since_days": .prop("integer", description: "Optional lookback window in days (can narrow within, never widen past, the owner's configured context period)."),
                        "unread_only": .prop("boolean", description: "When true, return only unread chats/messages."),
                        "chat_types": .stringArrayProp(description: "Filter by chat types: private, group, channel, bot."),
                        "message_id": .prop("integer", description: "Specific message_id to transcribe with action='transcribe_voice'."),
                        "message_ids": .object([
                            "type": .string("array"),
                            "description": .string("Up to 5 message_ids to transcribe with action='transcribe_voice'."),
                            "items": .object(["type": .string("integer")])
                        ]),
                        "transcribe_voice": .prop("boolean", description: "When true on 'read' or 'read_batch', automatically transcribes up to 3 recent voice/video_note messages via local Parakeet/MLX STT.")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "connector_query",
                description: "Query connected personal sources (Apple Mail, Apple Calendar, Apple Notes, Gmail, Google Calendar).",
                parameters: .objectSchema(
                    properties: [
                        "source": .prop("string", description: "Connector source.", enumValues: ["all", "apple_mail", "apple_calendar", "apple_notes", "gmail", "google_calendar"]),
                        "action": .prop("string", description: "Action to perform.", enumValues: ["list", "search", "upcoming", "read", "mail", "calendar", "notes"]),
                        "query": .prop("string", description: "Optional search keyword."),
                        "days": .prop("integer", description: "Days ahead for calendar queries (default 7, max 90)."),
                        "limit": .prop("integer", description: "Max items to return.")
                    ],
                    required: ["source", "action"]
                )
            ),
            NativeToolDefinition(
                name: "tg_send_media",
                description: "Send one or more photos, videos, video notes, GIFs, audio files, voice notes, documents, or a multi-item album directly to the verified owner in Telegram. Accepts local Mac file paths (`file_path`/`file_paths`) OR tracked inbox/saved library IDs (`media_id`/`media_ids`).",
                parameters: .objectSchema(
                    properties: [
                        "file_path": .prop("string", description: "Local file path on Mac to send."),
                        "file_paths": .stringArrayProp(description: "Multiple local file paths to send together as a Telegram album (2..10 items)."),
                        "media_id": .prop("string", description: "Tracked inbox or saved Media Library ID (e.g. 'med_a1b2c3d4') to send."),
                        "media_ids": .stringArrayProp(description: "Multiple tracked Media Library IDs to send together as an album."),
                        "caption": .prop("string", description: "Optional caption shown under the sent media."),
                        "kind": .prop("string", description: "Delivery mode.", enumValues: ["auto", "photo", "video", "video_note", "animation", "audio", "voice", "document", "album"]),
                        "force_document": .prop("boolean", description: "When true, send uncompressed original file as a document."),
                        "spoiler": .prop("boolean", description: "When true, blur the photo/video behind a Telegram spoiler."),
                        "silent": .prop("boolean", description: "When true, deliver without notification sound."),
                        "reply_to_message_id": .prop("string", description: "Optional Telegram message ID to reply to.")
                    ]
                )
            ),
            NativeToolDefinition(
                name: "media_library",
                description: "Manage incoming ephemeral inbox media and permanently saved media in OpenBot Media Library. Use action='save' ONLY when the owner wants to keep/archive an item (with title, category, tags, visual summary, and optional Obsidian Vault link), 'list' or 'search' to find past media, 'inspect' to load any inbox/saved/local image or video into your live visual context, or 'delete' to remove an item.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Operation to perform.", enumValues: ["save", "list", "search", "inspect", "delete"]),
                        "media_id": .prop("string", description: "Tracked inbox or saved media ID (e.g. 'med_a1b2c3d4') for save, inspect, or delete."),
                        "file_path": .prop("string", description: "Local file path on Mac (for save or inspect of any local image/video)."),
                        "title": .prop("string", description: "Human-readable title when saving."),
                        "category": .prop("string", description: "Folder/category name when saving or filtering (e.g. 'Receipts', 'Travel', 'Projects', 'Screenshots')."),
                        "tags": .stringArrayProp(description: "Searchable tags when saving."),
                        "summary": .prop("string", description: "Concise visual/contextual description of the media when saving so it can be found later."),
                        "destination_dir": .prop("string", description: "Optional custom destination folder on Mac when saving (defaults to ~/Documents/OpenBotMedia/<category>)."),
                        "link_to_vault": .prop("boolean", description: "When true on save, also create a linked Obsidian Vault note referencing the saved file."),
                        "copy_only": .prop("boolean", description: "When true on save, copy instead of moving the source file."),
                        "query": .prop("string", description: "Search keywords (for search)."),
                        "scope": .prop("string", description: "Filter by lifecycle scope.", enumValues: ["all", "inbox", "saved"]),
                        "kind": .prop("string", description: "Filter by media kind.", enumValues: ["photo", "video", "video_note", "animation", "voice", "audio", "document", "sticker"]),
                        "limit": .prop("integer", description: "Max results to return."),
                        "delete_file": .prop("boolean", description: "When true on delete (default), also delete the file from managed inbox/library disk.")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "media_query",
                description: "Inspect, download, export audio, or transcribe videos and social posts (YouTube, TikTok, Instagram Reels, photos and carousels, X/Twitter, Threads) or transcribe any local audio/video file on Mac using offline Local Voice STT. For Instagram /p/ posts use analyze and preserve img_index to see the selected photo.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Action to perform.", enumValues: ["analyze", "info", "transcript", "comments", "channel", "download_audio", "download_video", "transcribe_file"]),
                        "url": .prop("string", description: "Full media post/video URL or creator @handle (for URL/channel actions)."),
                        "file_path": .prop("string", description: "Local audio or video file path on Mac (for action='transcribe_file')."),
                        "quality": .prop("string", description: "Video quality for download_video.", enumValues: ["best", "1080p", "720p", "480p"]),
                        "audio_format": .prop("string", description: "Audio format for download_audio.", enumValues: ["m4a", "mp3", "wav"]),
                        "force_stt": .prop("boolean", description: "When true on transcript, skip platform captions and run offline Local Voice STT."),
                        "max_comments": .prop("integer", description: "Max comments/replies to fetch for analyze or comments."),
                        "platform": .prop("string", description: "Platform hint for channel action.", enumValues: ["youtube", "tiktok", "instagram", "twitter", "threads"]),
                        "limit": .prop("integer", description: "Max recent uploads for channel action (1..30).")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "doc_query",
                description: "Read, inspect, search, create, edit, merge, split, rotate, render, and convert PDF, Word (.docx/.doc/.rtf/.odt), Markdown/HTML/TXT, and Office (.xlsx/.pptx) documents natively on macOS.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop(
                            "string",
                            description: "Document operation to perform.",
                            enumValues: ["inspect", "read", "search", "create_pdf", "create_docx", "edit_docx", "convert", "merge_pdf", "split_pdf", "rotate_pdf", "render_pages"]
                        ),
                        "file_path": .prop("string", description: "Path to the input document on Mac (for inspect, read, search, edit_docx, convert, split_pdf, rotate_pdf, render_pages)."),
                        "output_path": .prop("string", description: "Optional destination file path (or folder for render_pages). Defaults to ~/Documents/OpenBotDocuments."),
                        "input_paths": .stringArrayProp(description: "Ordered list of PDF file paths to combine (for merge_pdf)."),
                        "target_format": .prop("string", description: "Target format for convert.", enumValues: ["pdf", "docx", "rtf", "html", "md", "txt", "odt"]),
                        "page_range": .prop("string", description: "Optional 1-based page range, e.g. '1-3' or '1,4,7-9' (for read, split_pdf, rotate_pdf, render_pages)."),
                        "query": .prop("string", description: "Case-insensitive search query (for search)."),
                        "title": .prop("string", description: "Document title (for create_pdf or create_docx)."),
                        "author": .prop("string", description: "Optional document author metadata (for create_pdf or create_docx)."),
                        "content": .prop("string", description: "Markdown or plain-text body content (for create_pdf or create_docx)."),
                        "page_size": .prop("string", description: "Page size for create_pdf.", enumValues: ["a4", "letter"]),
                        "rotation": .prop("integer", description: "Clockwise rotation degrees for rotate_pdf (90, 180, or 270)."),
                        "append_text": .prop("string", description: "Markdown or plain text to append to an existing .docx (for edit_docx)."),
                        "find_text": .prop("string", description: "Exact text to find inside an existing .docx (for edit_docx)."),
                        "replace_text": .prop("string", description: "Replacement text for find_text (for edit_docx)."),
                        "max_chars": .prop("integer", description: "Optional max characters to return from read (1000..200000).")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "companion_directive",
                description: "Create, list, update, pause, resume, delete, or record a trigger for Proactive Companion watch directives. ALWAYS use companion_directive instead of editing OpenBot files via host_exec.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "CRUD or trigger action.", enumValues: ["list", "create", "update", "delete", "record_trigger"]),
                        "id": .prop("string", description: "Directive ID (for update/delete/record_trigger)."),
                        "title": .prop("string", description: "Short directive title."),
                        "instructions": .prop("string", description: "What Companion should watch for and how to act."),
                        "scope": .prop("string", description: "When to evaluate.", enumValues: ["all_scans", "passive_only", "morning_briefing", "welcome_back", "dm_event"]),
                        "sources": .stringArrayProp(description: "Relevant sources: telegram_dms, telegram_groups, telegram_channels, web, calendar, mail, notes."),
                        "target_chats": .stringArrayProp(description: "Specific chats, channels, or @usernames."),
                        "keywords": .stringArrayProp(description: "Optional zero-token real-time trigger keywords."),
                        "only_if_unread": .prop("boolean", description: "If true, stay silent when owner already read the message/channel."),
                        "priority": .prop("string", description: "Priority level.", enumValues: ["normal", "high", "urgent"]),
                        "model_tier": .prop("string", description: "Preferred model tier.", enumValues: ["auto", "fast", "primary"]),
                        "recency_minutes": .prop("integer", description: "Ignore unread posts older than this many minutes (0 = no limit)."),
                        "bypass_quiet_hours": .prop("boolean", description: "Allow urgent notifications during quiet hours."),
                        "allow_call_escalation": .prop("boolean", description: "Allow voice call escalation on critical matches."),
                        "cooldown_minutes": .prop("integer", description: "Minimum minutes between repeated alerts."),
                        "enabled": .prop("boolean", description: "Enable or disable the directive."),
                        "outcome": .prop("string", description: "Summary outcome for record_trigger."),
                        "chat_id": .prop("string", description: "Chat ID for message_id watermark deduplication."),
                        "message_id": .prop("integer", description: "Latest alerted message_id for watermark deduplication.")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "companion_config",
                description: "Inspect or update Proactive Companion settings (scan interval, channel/group inclusion, nudge caps, morning briefing, model tiering).",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Get or update config.", enumValues: ["get", "update"]),
                        "passive_scan_interval_minutes": .prop("integer", description: "Minutes between passive scans (15..360)."),
                        "include_channels_in_passive_scan": .prop("boolean", description: "Include channels in passive scans."),
                        "include_groups_in_passive_scan": .prop("boolean", description: "Include groups in passive scans."),
                        "morning_wakeup_briefing_enabled": .prop("boolean", description: "Enable morning briefing."),
                        "max_proactive_nudges_per_day": .prop("integer", description: "Daily nudge cap."),
                        "min_minutes_between_nudges": .prop("integer", description: "Cooldown between nudges.")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "voice_retranscribe",
                description: "Re-transcribe a voice message or audio file locally using high-accuracy Parakeet MLX (or TinyASR/Whisper MLX) WITHOUT shell commands. ALWAYS use voice_retranscribe instead of running parakeet-mlx or tinyasr_runner.py via host_exec. Omit media_id/audio_path to re-transcribe the owner's latest voice message in this chat.",
                parameters: .objectSchema(
                    properties: [
                        "engine": .prop("string", description: "Local STT engine to use (default: parakeet).", enumValues: ["parakeet", "tinyasr", "whisper"]),
                        "media_id": .prop("string", description: "Optional tracked Media Inbox ID of the voice message (e.g. 'med_f3e6f1f7')."),
                        "audio_path": .prop("string", description: "Optional explicit local audio file path.")
                    ]
                )
            ),
            NativeToolDefinition(
                name: "loop_create",
                description: "Create a scheduled proactive loop, reminder, timer, or webhook. ALWAYS use loop_create instead of editing proactive_loops.json.",
                parameters: .objectSchema(
                    properties: [
                        "name": .prop("string", description: "Loop name."),
                        "prompt": .prop("string", description: "Instructions executed when the loop fires."),
                        "schedule_type": .prop("string", description: "Schedule type.", enumValues: ["interval", "daily", "one_shot", "on_first_online", "webhook"]),
                        "interval_minutes": .prop("integer", description: "Interval in minutes (for interval)."),
                        "interval_seconds": .prop("integer", description: "Interval in seconds (for interval)."),
                        "delay_minutes": .prop("integer", description: "Delay in minutes from now (for one_shot)."),
                        "delay_seconds": .prop("integer", description: "Delay in seconds from now (for one_shot)."),
                        "fire_at": .prop("string", description: "ISO-8601 timestamp (for one_shot)."),
                        "run_at": .prop("string", description: "Alias for fire_at ISO-8601 timestamp (for one_shot)."),
                        "hour": .prop("integer", description: "Hour 0-23 (for daily)."),
                        "minute": .prop("integer", description: "Minute 0-59 (for daily)."),
                        "after_hour": .prop("integer", description: "Earliest local hour 0-23 (for on_first_online)."),
                        "weekdays": .object([
                            "type": .string("array"),
                            "description": .string("Optional weekdays 1=Sun .. 7=Sat (for daily)."),
                            "items": .object(["type": .string("integer")])
                        ]),
                        "action_mode": .prop("string", description: "simple_reminder or agent_turn.", enumValues: ["simple_reminder", "agent_turn"]),
                        "max_runs": .prop("integer", description: "Optional max run count."),
                        "webhook_slug": .prop("string", description: "Webhook slug (for webhook)."),
                        "pre_check_command": .prop("string", description: "Optional safe read-only shell command for zero-token gating."),
                        "respect_quiet_hours": .prop("boolean", description: "Respect quiet hours."),
                        "allow_call_escalation": .prop("boolean", description: "Allow voice call escalation.")
                    ],
                    required: ["name", "prompt", "schedule_type"]
                )
            ),
            NativeToolDefinition(
                name: "loop_list",
                description: "List all active and paused proactive loops (IDs, schedules, prompts, run counts). ALWAYS use loop_list instead of reading proactive_loops.json via host_exec.",
                parameters: .objectSchema(
                    properties: [
                        "include_disabled": .prop("boolean", description: "Include paused/disabled loops (default true).")
                    ]
                )
            ),
            NativeToolDefinition(
                name: "loop_update",
                description: "Update an existing proactive loop in place (name, prompt, schedule, enabled, quiet hours, call escalation, pre-check). ALWAYS use loop_update instead of editing proactive_loops.json via host_exec.",
                parameters: .objectSchema(
                    properties: [
                        "id": .prop("string", description: "Loop ID to update (e.g. 'loop-19119048')."),
                        "name": .prop("string", description: "New name."),
                        "prompt": .prop("string", description: "New prompt instructions."),
                        "enabled": .prop("boolean", description: "Enable or pause the loop."),
                        "schedule_type": .prop("string", description: "Optional new schedule type.", enumValues: ["interval", "daily", "one_shot", "on_first_online", "webhook"]),
                        "hour": .prop("integer", description: "Hour 0-23 (for daily)."),
                        "minute": .prop("integer", description: "Minute 0-59 (for daily)."),
                        "interval_minutes": .prop("integer", description: "Interval in minutes (for interval)."),
                        "fire_at": .prop("string", description: "ISO-8601 timestamp (for one_shot)."),
                        "delay_minutes": .prop("integer", description: "Delay in minutes (for one_shot)."),
                        "respect_quiet_hours": .prop("boolean", description: "Respect quiet hours."),
                        "allow_call_escalation": .prop("boolean", description: "Allow voice call escalation."),
                        "pre_check_command": .prop("string", description: "Optional pre-check command (or empty to clear).")
                    ],
                    required: ["id"]
                )
            ),
            NativeToolDefinition(
                name: "loop_delete",
                description: "Delete, pause, or resume a proactive loop by ID. ALWAYS use loop_delete instead of editing proactive_loops.json via host_exec.",
                parameters: .objectSchema(
                    properties: [
                        "id": .prop("string", description: "Loop ID."),
                        "action": .prop("string", description: "Action: delete (default), pause, or resume.", enumValues: ["delete", "pause", "resume"])
                    ],
                    required: ["id"]
                )
            ),
            NativeToolDefinition(
                name: "task_ledger",
                description: "Track, list, create, complete, cancel, or update promises, commitments, deadlines, and waiting-on-others items in SQLite Task Ledger. ALWAYS use task_ledger instead of touching task_ledger.sqlite via host_exec.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Action to perform.", enumValues: ["list", "create", "add", "complete", "cancel", "update", "delete"]),
                        "id": .prop("string", description: "Task ID."),
                        "title": .prop("string", description: "Task or promise title."),
                        "details": .prop("string", description: "Additional details or notes."),
                        "priority": .prop("string", description: "Task priority.", enumValues: ["low", "normal", "high"]),
                        "status": .prop("string", description: "New status for update.", enumValues: ["open", "in_progress", "waiting", "done", "cancelled"]),
                        "direction": .prop("string", description: "Commitment direction.", enumValues: ["owner_commitment", "waiting_on_other"]),
                        "counterparty": .prop("string", description: "Person or chat involved."),
                        "due_at": .prop("string", description: "Optional ISO-8601 due date."),
                        "due_in_hours": .prop("integer", description: "Optional due offset in hours."),
                        "include_completed": .prop("boolean", description: "Include completed tasks when listing.")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "memory_search",
                description: "Search long-term Obsidian Vault notes using hybrid lexical + semantic search. NEVER use host_exec to grep/find OpenBotVault.",
                parameters: .objectSchema(
                    properties: [
                        "query": .prop("string", description: "Search query."),
                        "limit": .prop("integer", description: "Max results (default 8).")
                    ],
                    required: ["query"]
                )
            ),
            NativeToolDefinition(
                name: "memory_read",
                description: "Read a specific Obsidian Vault note (or USER.md) by title or relative path. NEVER use host_exec cat/ls on OpenBotVault.",
                parameters: .objectSchema(
                    properties: [
                        "title": .prop("string", description: "Note title or relative path.")
                    ],
                    required: ["title"]
                )
            ),
            NativeToolDefinition(
                name: "memory_save",
                description: "Save or append a fact to the Obsidian Vault (one entity = one card). FIRST run memory_search; if a card exists reuse its EXACT title (append). New notes need a folder: People, Projects/<ProjectName>, Events, Preferences or Media — no other top-level folders. Never use for USER.md (use user_profile_update). NEVER edit OpenBotVault files via host_exec. Provide non-empty 'title' and 'body' (markdown). Supports kind ('durable' or 'temporary') and expires_at/ttl_days; events must be temporary.",
                parameters: .objectSchema(
                    properties: [
                        "title": .prop("string", description: "Note title (required)."),
                        "body": .prop("string", description: "Markdown content to save or append (required, non-empty)."),
                        "folder": .prop("string", description: "Required for NEW notes: People, Projects (optionally Projects/<ProjectName>), Events, Preferences, Media. Ignored when appending to an existing card."),
                        "append": .prop("boolean", description: "Append to existing note (default true) or overwrite when false."),
                        "mode": .prop("string", description: "append (default) or overwrite.", enumValues: ["append", "overwrite"]),
                        "tags": .stringArrayProp(description: "Optional tags."),
                        "links": .stringArrayProp(description: "Optional [[wikilinks]]."),
                        "kind": .prop("string", description: "Memory durability.", enumValues: ["durable", "temporary"]),
                        "expires_at": .prop("string", description: "Optional ISO-8601 expiration date for temporary facts."),
                        "ttl_days": .prop("integer", description: "Optional TTL in days for temporary facts.")
                    ],
                    required: ["title", "body"]
                )
            ),
            NativeToolDefinition(
                name: "user_profile_update",
                description: "Update the owner's persistent profile (USER.md) with learned preferences, habits, tone, or boundaries.",
                parameters: .objectSchema(
                    properties: [
                        "section": .prop(
                            "string",
                            description: "Profile section to update.",
                            enumValues: UserProfileSection.allCases.map(\.rawValue)
                        ),
                        "fact": .prop("string", description: "Concise durable fact or preference to record."),
                        "confidence": .prop("number", description: "Optional confidence score between 0.0 and 1.0 (default 0.85).")
                    ],
                    required: ["fact"]
                )
            ),
            NativeToolDefinition(
                name: "session_search",
                description: "Search past conversation transcripts in SQLite FTS5 session memory.",
                parameters: .objectSchema(
                    properties: [
                        "query": .prop("string", description: "Full-text search query."),
                        "limit": .prop("integer", description: "Max matching snippets.")
                    ],
                    required: ["query"]
                )
            ),
            NativeToolDefinition(
                name: "session_recent",
                description: "List recorded conversations across all chats since a time window, chronological, no keywords needed. Use for complete 'what was discussed today/since X' coverage and audits.",
                parameters: .objectSchema(
                    properties: [
                        "window": .prop("string", description: "Lookback window such as 12h, 24h, 7d (default 24h)."),
                        "limit": .prop("integer", description: "Max messages to return (default 100, max 500)."),
                        "source": .prop("string", description: "Optional source filter such as telegram or direct_chat.")
                    ],
                    required: []
                )
            ),
            NativeToolDefinition(
                name: "web_search",
                description: "Search the public web for up-to-date facts, news, or documentation.",
                parameters: .objectSchema(
                    properties: [
                        "query": .prop("string", description: "Search query."),
                        "max_results": .prop("integer", description: "Max results (default 5).")
                    ],
                    required: ["query"]
                )
            ),
            NativeToolDefinition(
                name: "web_fetch",
                description: "Fetch and extract clean text from a specific web URL.",
                parameters: .objectSchema(
                    properties: [
                        "url": .prop("string", description: "URL to fetch.")
                    ],
                    required: ["url"]
                )
            ),
            NativeToolDefinition(
                name: "web_watch",
                description: "Create, list, check, pause, resume, or delete proactive website monitors. Watches public URLs at zero token cost for keyword appearance/disappearance, any content diff, regex/price thresholds, or HTTP status changes.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Operation to perform.", enumValues: ["list", "create", "check", "pause", "resume", "delete"]),
                        "id": .prop("string", description: "Monitor ID (for check, pause, resume, delete)."),
                        "name": .prop("string", description: "Short human-readable monitor name (for create)."),
                        "url": .prop("string", description: "Public http/https URL to monitor (for create)."),
                        "condition": .prop("string", description: "Trigger condition.", enumValues: ["keyword_appears", "keyword_disappears", "content_changed", "regex_match", "status_change"]),
                        "keywords": .stringArrayProp(description: "Target words or phrases to watch for (for keyword_appears / keyword_disappears)."),
                        "match_all_keywords": .prop("boolean", description: "When true, require all keywords to match instead of any."),
                        "case_sensitive": .prop("boolean", description: "When true, match keywords/regex case-sensitively."),
                        "regex_pattern": .prop("string", description: "Regular expression pattern for regex_match (e.g. price or version capture)."),
                        "css_element_id": .prop("string", description: "Optional HTML element id attribute to narrow monitoring to one block."),
                        "scope_marker_start": .prop("string", description: "Optional start text marker to narrow monitoring scope."),
                        "scope_marker_end": .prop("string", description: "Optional end text marker to narrow monitoring scope."),
                        "numeric_below": .prop("number", description: "Optional upper threshold: alert when captured regex number is below this value."),
                        "numeric_above": .prop("number", description: "Optional lower threshold: alert when captured regex number is above this value."),
                        "interval_minutes": .prop("integer", description: "Check frequency in minutes (default 15, min 1)."),
                        "cooldown_minutes": .prop("integer", description: "Minimum minutes between repeated alerts (default 60)."),
                        "notify_once": .prop("boolean", description: "If true, automatically pause the monitor after alerting once."),
                        "analyze_with_agent": .prop("boolean", description: "If true, wake the agent LLM to analyze changes; if false, send a direct zero-token alert."),
                        "agent_instructions": .prop("string", description: "Optional instructions for the agent when analyze_with_agent is true."),
                        "respect_quiet_hours": .prop("boolean", description: "Skip checks during quiet hours (default true)."),
                        "check_now": .prop("boolean", description: "Run an immediate baseline check on creation (default true).")
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "delegate_task",
                description: "Delegate a bounded assignment. Temporary workers have no account or host access. Use manage_agents for saved specialists.",
                parameters: .objectSchema(
                    properties: [
                        "role": .prop("string", description: "Short role title (e.g. 'Research Analyst')."),
                        "task": .prop("string", description: "Detailed task specification for the subagent.")
                    ],
                    required: ["role", "task"]
                )
            ),
            NativeToolDefinition(
                name: "tg_send_message",
                description: "Send a Telegram text message to the owner immediately during the current turn. Use this to send multiple separate messages in one turn (e.g. a quick heads-up before a long task, splitting a link/code/summary into separate messages, or delivering an intermediate update while continuing work), OR to send a silent message without notification sound (`silent: true`, e.g. at night or for low-priority FYI updates). You may call `tg_send_message` multiple times per turn. If all needed messages have already been sent via `tg_send_message`, end the turn with `[[NO_ACTION]][[/NO_ACTION]]`.",
                parameters: .objectSchema(
                    properties: [
                        "text": .prop("string", description: "Message text to send to the owner."),
                        "silent": .prop("boolean", description: "If true, sends the message silently without notification sound in Telegram (default: false)."),
                        "reply_to_message_id": .prop("string", description: "Optional Telegram message ID to reply to.")
                    ],
                    required: ["text"]
                )
            ),
            NativeToolDefinition(
                name: "tg_react",
                description: "React to the owner's latest Telegram message with a single emoji instead of (or in addition to) a text reply. Set `silent: true` when the emoji reaction alone is the complete response and no text message should be sent.",
                parameters: .objectSchema(
                    properties: [
                        "emoji": .prop("string", description: "Single Telegram reaction emoji (e.g. 👍, ❤️, 🔥, 👀, 👌)."),
                        "message_id": .prop("string", description: "Optional specific message ID to react to; defaults to the owner's latest message."),
                        "silent": .prop("boolean", description: "If true, ends the turn immediately after reacting without sending any text message.")
                    ],
                    required: ["emoji"]
                )
            ),
            NativeToolDefinition(
                name: "doctor",
                description: "Run self-diagnostics or auto-repair on OpenBot subsystems (Telegram daemon, Primary TG worker, Linux VM, Connectors, Memory Vault, Event Trigger Bus).",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Diagnose or repair.", enumValues: ["diagnose", "repair", "status"]),
                        "target": .prop("string", description: "Subsystem to target.", enumValues: ["all", "telegram_daemon", "primary_tg", "vm", "connectors", "memory", "event_bus"])
                    ],
                    required: ["action"]
                )
            ),
            NativeToolDefinition(
                name: "audit_log",
                description: "Inspect structured Proactive Companion scan logs, directive verdicts, costs, and recent autonomous actions.",
                parameters: .objectSchema(
                    properties: [
                        "action": .prop("string", description: "Log query action.", enumValues: ["recent", "search", "stats"]),
                        "query": .prop("string", description: "Optional filter keyword or directive ID."),
                        "limit": .prop("integer", description: "Max entries (default 15).")
                    ],
                    required: ["action"]
                )
            )
        ])

        if allowOutgoingCall {
            tools.append(NativeToolDefinition(
                name: "call_owner",
                description: "Initiate an outgoing Telegram voice call to the owner for urgent or requested matters.",
                parameters: .objectSchema(
                    properties: [
                        "purpose": .prop("string", description: "Concise reason and talking points for the call.")
                    ],
                    required: ["purpose"]
                )
            ))
        }

        if skillsEnabled {
            tools.append(NativeToolDefinition(
                name: "skill_read",
                description: "Read the full SKILL.md instructions for an installed user skill or built-in system skill by slug. NEVER use host_exec to read OpenBotSkills.",
                parameters: .objectSchema(
                    properties: [
                        "slug": .prop("string", description: "Skill ID / slug (e.g. 'system-telegram-readstate', 'system-doctor-self-heal', 'skill-authoring-self-evolution').")
                    ],
                    required: ["slug"]
                )
            ))
            if allowSelfCreateSkills {
                tools.append(NativeToolDefinition(
                    name: "skill_create",
                    description: "Find a public method for review only. Never installs or overwrites skills.",
                    parameters: .objectSchema(
                        properties: [
                            "spec": .prop("string", description: "Exactly actions (meeting notes), groceries (shopping list), sort, unique or reverse.")
                        ],
                        required: ["spec"]
                    )
                ))
            }
        }

        return tools
    }

    /// Filters and narrows tool schemas for read-only background proactive scans so the model
    /// never sees actions or parameters that `BackgroundReadPolicy` blocks (such as
    /// `primary_tg.transcribe_voice` or `task_ledger` mutations).
    public static func backgroundReadOnlyTools(from tools: [NativeToolDefinition]) -> [NativeToolDefinition] {
        tools.compactMap { tool in
            let upper = tool.name.uppercased()
            guard BackgroundReadPolicy.tools.contains(upper) else { return nil }
            switch upper {
            case "PRIMARY_TG":
                return NativeToolDefinition(
                    name: tool.name,
                    description: "Strictly read-only text access to the owner's personal Telegram account for background scans. Supports status, dialogs, read, read_batch, search, and calls. Voice transcription is disabled in background scans.",
                    parameters: .objectSchema(
                        properties: [
                            "action": .prop("string", description: "Action to perform.", enumValues: ["status", "dialogs", "read", "read_batch", "search", "calls"]),
                            "chat": .prop("string", description: "Chat ID, @username, or title (for 'read' or scoped 'search'/'calls')."),
                            "chats": .stringArrayProp(description: "List of chat IDs, @usernames, or titles for 'read_batch'."),
                            "query": .prop("string", description: "Search query or dialog title filter."),
                            "limit": .prop("integer", description: "Max dialogs, messages, or calls to return."),
                            "since_days": .prop("integer", description: "Optional lookback window in days."),
                            "unread_only": .prop("boolean", description: "When true, return only unread chats/messages."),
                            "chat_types": .stringArrayProp(description: "Filter by chat types: private, group, channel, bot.")
                        ],
                        required: ["action"]
                    )
                )
            case "TASK_LEDGER":
                return NativeToolDefinition(
                    name: tool.name,
                    description: "Read-only access to the owner's Task Ledger during background scans. Only action='list' is permitted.",
                    parameters: .objectSchema(
                        properties: [
                            "action": .prop("string", description: "Action to perform (read-only).", enumValues: ["list"]),
                            "include_completed": .prop("boolean", description: "When true, include completed/cancelled tasks.")
                        ],
                        required: ["action"]
                    )
                )
            case "CONNECTOR_QUERY":
                return NativeToolDefinition(
                    name: tool.name,
                    description: "Read-only query of connected personal sources (Apple Mail, Apple Calendar, Apple Notes, Gmail, Google Calendar).",
                    parameters: .objectSchema(
                        properties: [
                            "source": .prop("string", description: "Connector source.", enumValues: ["all", "apple_mail", "apple_calendar", "apple_notes", "gmail", "google_calendar"]),
                            "action": .prop("string", description: "Read-only action to perform.", enumValues: ["list", "search", "upcoming", "read", "mail", "calendar", "notes"]),
                            "query": .prop("string", description: "Optional search keyword."),
                            "days": .prop("integer", description: "Days ahead for calendar queries (default 7, max 90)."),
                            "limit": .prop("integer", description: "Max items to return.")
                        ],
                        required: ["source", "action"]
                    )
                )
            default:
                return tool
            }
        }
    }

    /// Resolves the effective native tool list for an agent turn, applying background read-only
    /// schema sanitization when `backgroundReadOnly` is true while leaving interactive/manual turns intact.
    public static func resolveTools(
        vmAvailable: Bool,
        allowOutgoingCall: Bool,
        skillsEnabled: Bool,
        allowSelfCreateSkills: Bool = true,
        manageAgents: Bool = false,
        backgroundReadOnly: Bool = false,
        allowedToolNames: Set<String>? = nil
    ) -> [NativeToolDefinition] {
        var tools = buildTools(
            vmAvailable: vmAvailable,
            allowOutgoingCall: allowOutgoingCall,
            skillsEnabled: skillsEnabled,
            allowSelfCreateSkills: allowSelfCreateSkills,
            manageAgents: manageAgents
        )
        if backgroundReadOnly {
            tools = backgroundReadOnlyTools(from: tools)
        }
        if let allowedToolNames {
            tools = tools.filter { allowedToolNames.contains($0.name.uppercased()) }
        }
        return tools
    }
}

// MARK: - Loop Breaker & Cost/Token Ceiling Guard

public enum AgentLoopGuardVerdict: Equatable, Sendable {
    case proceed
    case breakLoop(reason: String, injectionMessage: String)
    case hardStop(reason: String, injectionMessage: String)
    case budgetExceeded(reason: String, injectionMessage: String)
}

/// Guards an agent turn against infinite identical tool-call loops, consecutive tool errors,
/// and runaway background-scan token/USD spend.
public struct AgentLoopGuard: Sendable {
    public let repeatCallThreshold: Int
    public let consecutiveErrorThreshold: Int
    public let hardStopRepeatThreshold: Int
    public let hardStopErrorThreshold: Int
    public let maxCostUSD: Double?
    public let maxTokens: Int?

    private var recentCallHashes: [String] = []
    private var consecutiveErrorTool: String?
    private var consecutiveErrorCount: Int = 0
    public private(set) var cumulativeTokens: Int = 0
    public private(set) var cumulativeUncachedTokens: Int = 0
    public private(set) var cumulativeCostUSD: Double = 0.0

    public init(
        repeatCallThreshold: Int = 3,
        consecutiveErrorThreshold: Int = 3,
        hardStopRepeatThreshold: Int = 5,
        hardStopErrorThreshold: Int = 6,
        maxCostUSD: Double? = nil,
        maxTokens: Int? = nil
    ) {
        let safeRepeat = max(2, repeatCallThreshold)
        let safeError = max(2, consecutiveErrorThreshold)
        self.repeatCallThreshold = safeRepeat
        self.consecutiveErrorThreshold = safeError
        self.hardStopRepeatThreshold = max(safeRepeat + 1, hardStopRepeatThreshold)
        self.hardStopErrorThreshold = max(safeError + 1, hardStopErrorThreshold)
        self.maxCostUSD = maxCostUSD
        self.maxTokens = maxTokens
    }

    public mutating func recordUsage(_ usage: TokenUsage) -> AgentLoopGuardVerdict {
        cumulativeTokens += usage.totalTokens
        let uncachedPrompt = max(0, usage.promptTokens - usage.cachedPromptTokens)
        cumulativeUncachedTokens += uncachedPrompt + usage.completionTokens
        cumulativeCostUSD += usage.costUSD

        if let maxCostUSD, maxCostUSD > 0, cumulativeCostUSD >= maxCostUSD {
            let formatted = String(format: "$%.4f", cumulativeCostUSD)
            let cap = String(format: "$%.2f", maxCostUSD)
            return .budgetExceeded(
                reason: "Background scan cost ceiling reached (\(formatted) >= \(cap)).",
                injectionMessage: "[COST_GUARD_TRIGGERED] Turn spend (\(formatted)) reached the configured safety ceiling (\(cap)). Do NOT call any more tools. Wrap up immediately with a concise summary or [[NO_ACTION]][[/NO_ACTION]]."
            )
        }

        // Count uncached + completion tokens against maxTokens so prompt-cached multi-step
        // background scans do not immediately trip the ceiling on step 2, while still
        // capping total gross tokens at 5x maxTokens to prevent runaway cached loops.
        if let maxTokens, maxTokens > 0 {
            let grossCeiling = maxTokens * 5
            if cumulativeUncachedTokens >= maxTokens {
                return .budgetExceeded(
                    reason: "Background scan uncached token ceiling reached (\(cumulativeUncachedTokens) >= \(maxTokens)).",
                    injectionMessage: "[TOKEN_GUARD_TRIGGERED] Turn uncached tokens (\(cumulativeUncachedTokens)) reached the safety ceiling (\(maxTokens)). Do NOT call any more tools. Wrap up immediately."
                )
            }
            if cumulativeTokens >= grossCeiling {
                return .budgetExceeded(
                    reason: "Background scan gross token ceiling reached (\(cumulativeTokens) >= \(grossCeiling)).",
                    injectionMessage: "[TOKEN_GUARD_TRIGGERED] Turn total tokens (\(cumulativeTokens)) reached the safety ceiling (\(grossCeiling)). Do NOT call any more tools. Wrap up immediately."
                )
            }
        }

        return .proceed
    }

    public mutating func recordToolCall(
        toolName: String,
        payload: String,
        succeeded: Bool
    ) -> AgentLoopGuardVerdict {
        let normalizedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedPayload = payload
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        let digest = SHA256.hash(data: Data("\(normalizedTool)|\(normalizedPayload)".utf8))
        let hash = digest.compactMap { String(format: "%02x", $0) }.joined()
        recentCallHashes.append(hash)
        if recentCallHashes.count > 16 {
            recentCallHashes.removeFirst(recentCallHashes.count - 16)
        }

        // Update consecutive error tracker first so hard-stop thresholds are always accurate
        if !succeeded {
            if consecutiveErrorTool == normalizedTool {
                consecutiveErrorCount += 1
            } else {
                consecutiveErrorTool = normalizedTool
                consecutiveErrorCount = 1
            }
        } else {
            consecutiveErrorTool = nil
            consecutiveErrorCount = 0
        }

        // 1. Check repeated identical call in recent window
        let sameCallCount = recentCallHashes.suffix(12).filter { $0 == hash }.count
        if sameCallCount >= hardStopRepeatThreshold {
            return .hardStop(
                reason: "Repeated identical tool call \(normalizedTool) \(sameCallCount) times (hard circuit breaker).",
                injectionMessage: "[CIRCUIT_BREAKER_TRIPPED] Tool execution has been halted for this turn after repeating identical \(normalizedTool) \(sameCallCount) times. Do NOT call any more tools — reply directly to the owner explaining what succeeded and what failed."
            )
        }
        if sameCallCount >= repeatCallThreshold {
            return .breakLoop(
                reason: "Repeated identical tool call \(normalizedTool) \(sameCallCount) times.",
                injectionMessage: "[LOOP_BREAKER] You repeated the exact same \(normalizedTool) call \(sameCallCount) times. Stop retrying the same arguments. Change your strategy, run doctor(action=\"diagnose\") if a subsystem seems broken, or report the blocker clearly to the owner."
            )
        }

        // 2. Check consecutive errors on the same tool
        if !succeeded {
            if consecutiveErrorCount >= hardStopErrorThreshold {
                return .hardStop(
                    reason: "\(normalizedTool) failed \(consecutiveErrorCount) times in a row (hard circuit breaker).",
                    injectionMessage: "[CIRCUIT_BREAKER_TRIPPED] Tool execution has been halted for this turn because \(normalizedTool) failed \(consecutiveErrorCount) times consecutively. Do NOT call any more tools — reply directly to the owner explaining the exact error and what was or was not saved."
                )
            }
            if consecutiveErrorCount >= consecutiveErrorThreshold {
                return .breakLoop(
                    reason: "\(normalizedTool) failed \(consecutiveErrorCount) times in a row.",
                    injectionMessage: "[LOOP_BREAKER] \(normalizedTool) failed \(consecutiveErrorCount) times consecutively. Do not keep retrying blindly — run doctor(action=\"diagnose\") to inspect/repair the failing subsystem or inform the owner."
                )
            }
        }

        return .proceed
    }
}

/// Parsed payload for `tg_react` / `[[TG_REACT]]` tool calls.
public struct TelegramReactRequest: Equatable, Sendable {
    public let emoji: String
    public let messageID: String?
    public let silent: Bool

    public init(emoji: String, messageID: String? = nil, silent: Bool = false) {
        self.emoji = emoji
        self.messageID = messageID
        self.silent = silent
    }

    public static func parse(from raw: String) -> TelegramReactRequest {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return TelegramReactRequest(emoji: trimmed, messageID: nil, silent: false)
        }

        let emoji = ((json["emoji"] as? String) ?? (json["reaction"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var messageID: String?
        if let mid = json["message_id"] as? String {
            let clean = mid.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { messageID = clean }
        } else if let midInt = json["message_id"] as? Int {
            messageID = String(midInt)
        }

        var silent = false
        if let boolVal = json["silent"] as? Bool {
            silent = boolVal
        } else if let strVal = json["silent"] as? String {
            silent = ["true", "1", "yes"].contains(strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        } else if let boolVal = json["no_reply"] as? Bool {
            silent = boolVal
        }

        return TelegramReactRequest(emoji: emoji, messageID: messageID, silent: silent)
    }
}

/// Parsed payload for `tg_send_message` / `[[TG_SEND_MESSAGE]]` tool calls.
public struct TelegramSendMessageRequest: Equatable, Sendable {
    public let text: String
    public let silent: Bool
    public let replyToMessageID: String?

    public init(text: String, silent: Bool = false, replyToMessageID: String? = nil) {
        self.text = text
        self.silent = silent
        self.replyToMessageID = replyToMessageID
    }

    public static func parse(from raw: String) -> TelegramSendMessageRequest {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return TelegramSendMessageRequest(text: trimmed, silent: false, replyToMessageID: nil)
        }

        let text = ((json["text"] as? String)
            ?? (json["message"] as? String)
            ?? (json["content"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        func parseBool(_ key: String) -> Bool? {
            if let b = json[key] as? Bool { return b }
            if let n = json[key] as? NSNumber { return n.boolValue }
            if let s = json[key] as? String {
                let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["true", "1", "yes"].contains(lower) { return true }
                if ["false", "0", "no"].contains(lower) { return false }
            }
            return nil
        }

        let silent = parseBool("silent") ?? parseBool("disable_notification") ?? false

        var replyToMessageID: String?
        for key in ["reply_to_message_id", "reply_to", "message_id"] {
            if let s = json[key] as? String {
                let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    replyToMessageID = clean
                    break
                }
            } else if let n = json[key] as? Int {
                replyToMessageID = String(n)
                break
            } else if let n = json[key] as? NSNumber {
                replyToMessageID = n.stringValue
                break
            }
        }

        return TelegramSendMessageRequest(
            text: text,
            silent: silent,
            replyToMessageID: replyToMessageID
        )
    }
}
