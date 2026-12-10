# OpenBot

**OpenBot** is an open-source, personal, *proactive* AI agent for macOS. It is a native Swift / SwiftUI app (Liquid Glass design) that lives on your Mac, remembers what matters to you, talks to you through Telegram or voice, and can act on your behalf — safely, with every risky command evaluated before it runs.

Unlike a plain chat client, OpenBot does not wait for prompts only: it keeps long-term memory, watches events and schedules, and reaches out when something needs your attention.

## Highlights

- **Native macOS app** — SwiftUI with Liquid Glass, built to Apple Human Interface Guidelines (macOS 26+).
- **Flexible AI routing** — main model via **OpenRouter** (or Anthropic / OpenAI / Ollama), a separate **Realtime Voice** provider (xAI Grok Realtime, OpenAI Realtime, Gemini Live), and optional cheap **Decision Models** (Gemini Decisions API / GPT-6 Luna / custom) for fast action gating.
- **Reasoning control** — per-model reasoning levels, an *Auto* optimization goal chosen by the Decision Model, and automatic **fallback model** failover on provider errors.
- **Telegram integration** — a dedicated *agent account* (private chat, live task progress, proactive messages, voice calls) and an optional read-only *primary account* context plugin with allowlist/blocklist filtering.
- **Direct in-app chat** — independent context, visible thinking, tool trace, attachments, subagent inspector, and a mid-session steering queue to redirect the agent while it works.
- **Long-term memory (Obsidian vault)** — Markdown notes with YAML frontmatter, `#tags`, `[[wikilinks]]`, backlinks, semantic search, an interactive knowledge graph, and a structure guard (one entity = one card).
- **Proactive companion** — scheduler, event trigger bus, webhooks, cron inbox, web monitors, and a task ledger so the agent can follow up on its own.
- **Daily Analysis (twice-daily capture audit)** — built-in morning/evening system loops (Settings → Telegram → Daily Analysis, recommended 09:00/21:00, fully configurable) that sweep everything since the previous run across OpenBot chats plus personal Telegram, mail and calendar when enabled, record missed promises/facts/habits into the Task Ledger, vault and `USER.md`, proactively prepare forgotten commitments (e.g. research ahead so a ready-to-forward draft waits for you), stay silent unless action is needed, and catch up exactly once after sleep/off periods.
- **Skills (`SKILL.md`)** — install, create, enable and invoke modular skills from the app or from Telegram (`/skills`, `/use`, `/<skill-id>`); includes system skills and reflection-based skill improvement.
- **Subagents** — delegated parallel tasks with native tool calls, loop recovery and circuit breakers.
- **Linux VM sandbox** — isolated VM via Apple `Virtualization.framework` with VirtioFS `/workspace`, NAT, a vsock guest agent and preinstalled dev tools.
- **Local voice STT** — fully offline transcription of voice messages (`.ogg`/`.opus`, `.m4a`, `.wav`) on Apple Silicon using NVIDIA Parakeet TDT 0.6B v3 (MLX), with auto-install.
- **Personal connectors** — Apple Mail, Calendar (EventKit), Notes, Gmail and Google Calendar (OAuth 2.0 PKCE, tokens in Keychain), read-only by default.
- **Documents, media & web** — Office document handling, media library and processing, social post extraction, web research and monitoring.
- **Built-in security (core, non-removable)** — every terminal/host command passes risk evaluation (instant heuristics + LLM/Decision auditor), permission storage, and guest-access guards.
- **Secure secrets** — API keys and Telegram API hashes live only in macOS Keychain.
- **Diagnostics** — rotating, secret-redacting runtime logs and a System Doctor.

## Architecture

The project is a Swift Package with three targets:

| Target | Role |
| --- | --- |
| `OpenBotCore` | Library with all agent logic, plugins and storage |
| `OpenBotApp` | SwiftUI macOS app (views, design system, app state) |
| `OpenBotCoreTests` | Unit tests for the core |

Main modules in `Sources/OpenBotCore`:

| Module | Responsibility |
| --- | --- |
| `AI` | OpenRouter client, native tool calling, reasoning policy, Decision models, realtime voice, prompt cache |
| `Agents` | Subagent runner |
| `Chat` | Command router, direct chat models, steering queue |
| `Memory` | Obsidian vault, semantic search, session memory, task ledger, user profile |
| `Proactive` / `Scheduler` | Companion engine, event bus, loop scheduler, webhooks, audit and backup |
| `Telegram` | Account manager, agent daemon, live progress, primary-account context |
| `Connectors` | Apple and Google mail/calendar/notes |
| `Skills` | Skill model, manager, catalog, reflection |
| `Security` | Command risk evaluator, host executor, permissions, guest guard |
| `VM` / `Voice` | Linux sandbox, local speech-to-text |
| `Documents` / `Media` / `Web` | Office docs, media pipeline, web research and monitors |
| `Storage` / `Diagnostics` / `Plugins` / `Models` | Config and Keychain, logging and doctor, plugin registry, shared models |

## Quick Start

Requirements: macOS 26+, Swift 6.2+ / Xcode 26+.

```bash
swift test              # run the test suite
swift run OpenBotApp    # launch the app from sources
```

Build and sign the standalone `OpenBot.app` bundle:

```bash
./scripts/build-app.sh
```

On first launch, open the app and configure an AI provider key (stored in Keychain), then optionally connect Telegram, the memory vault, the VM sandbox and connectors from the **Plugins** screen.

## Contributing

See [AGENTS.md](./AGENTS.md): granular Conventional Commits, stage only your own files (never `git add -A`), English-only docs/UI/comments, and `swift test` green before pushing.

## Repository Security

No secrets, API keys, Telegram session files or local memory vaults are stored in the repository; sensitive paths are excluded via `.gitignore`. Secrets live in macOS Keychain, and local configs/sessions in `~/Library/Application Support/OpenBot/`.

## License

See [LICENSE](./LICENSE).
