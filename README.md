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
- **Daily Analysis (twice-daily capture audit)** — built-in morning/evening system loops (Activity → Companion → Daily Analysis, recommended 09:00/21:00, fully configurable) that sweep everything since the previous run across OpenBot chats plus personal Telegram, mail and calendar when enabled, record missed promises/facts/habits into the Task Ledger, vault and `USER.md`, proactively prepare forgotten commitments (e.g. research ahead so a ready-to-forward draft waits for you), stay silent unless action is needed, and catch up exactly once after sleep/off periods.
- **Skills (`SKILL.md`)** — install, create, enable and invoke modular skills from the app or from Telegram (`/skills`, `/use`, `/<skill-id>`); includes system skills and reflection-based skill improvement.
- **Saved specialists** — separate local conversations, scoped tools, model overrides, skills and named delegation.
- **Notch companion** — a shortcut to Chief with live task status, quick replies and image drops.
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
| `AI` | OpenRouter client, ChatGPT via Codex, native tool calling, reasoning policy, Decision models, realtime voice, prompt cache |
| `Agents` | Subagent runner, persistent profiles and tool scopes |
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

## Activity

**Tasks** combines commitments, reminders and recurring schedules. Search by title or ID, filter by schedule status, and expand the menu on a reminder to change its time or quiet hours. A deadline and its reminder can have different times. Completing or cancelling a task pauses its linked reminders. When reopening a task, resume any reminder you still need.

Enable **Proactive messages** in Tasks for automatic Telegram delivery. Use **History** to review runs, **Watch** for website monitors and **Companion** to configure daily analysis and automatic preparation of drafts. The DM watcher checks up to 20 recent messages per changed dialog in the private chat sample, subject to the primary account filters and limits.

## Chat and agents

OpenBot starts in the main chat. Use **Models & Calls** to set up a primary provider. The main conversation is independent of Telegram. Drop images into a draft, type `/` for commands, or open the toolbar inspector to see background work.

Chief is available at first launch. Developer is optional, like Scout and Orbit. Use **+** in the sidebar to create a specialist. Choose an avatar shape and color on the left, or expand **Custom avatar** to generate one from a description or paste avatar JSON. On the right, set the name, instructions, tools, optional model ID and enabled skills. Leave the model ID blank to follow the primary provider’s default. Select **Create Agent** to save both the appearance and settings. Profiles stay available between launches and only run when given work.

Select a specialist to chat directly or ask OpenBot to delegate by name. A delegated run gets the task and explicit context from OpenBot. Its report goes to both conversations. A direct specialist message stays in that specialist's thread. Each custom specialist handles one job at a time, with up to three background jobs across the app. Profiles and transcripts live under `~/Library/Application Support/OpenBot/Agents/`.

The built-in **Agent Coordination** skill teaches Chief to use `manage_agents` in local chat. Chief can list profiles, create a specialist, assign work by name and request deletion. Deletion requires local confirmation and clears the specialist chat. To pass work between specialists, ask Chief to relay the relevant findings after a report arrives.

The menu bar companion always shows Chief. Hover to expand, then pull the character down or use the speech bubble to compose a message. The home button returns to activity. Image drops go to the main draft and wait for you to send. The character respects Reduce Motion.

### Local development sessions

Enable Skills and sign in to the desired CLI locally. Choose **+ → Start from a role → Developer → Create Agent**. Installing this role authorizes ordinary coding runs from the desktop composer and the verified owner's private Telegram chat. Only the local editor can install the role. Renaming a normal agent or installing a text guide gives it no CLI access. Delete Developer from the sidebar to stop its active sessions.

Choose **Project edits** for automatic scoped work, **Read only** to restrict all sessions, or **Confirm each new session** for manual review. Ask Chief or Developer to work in a trusted Git checkout. A bare project name resolves under your home directory. Quote paths containing spaces.

```text
Run Codex in ~/Repo effort=high: improve the settings layout
Run Codex in ~/Repo /model gpt-5 /effort medium mode=read-only approval=on-request: review the changes
Run Claude Code in "~/My Project" model=sonnet: add layout tests
Run OpenCode in ~/Repo model=provider/model#variant: review the settings changes
```

Replace model placeholders with a model your account supports or omit the option for the CLI default. For an explicit Codex model, OpenBot uses locally cached effort options when available. Without a matching entry, it accepts minimal, low, medium, high or xhigh. “Run Developer in ~/Repo: …” picks the first installed CLI in the order shown. Use `mode=read-only` or `mode=review` to narrow one launch. Codex accepts `approval=never` (default) or `approval=on-request` as a CLI policy. Both use a restricted sandbox. The noninteractive adapter cannot accept a provider escalation. The provider may charge for work and receives the brief and project context it reads. OpenBot uses the current checkout including uncommitted changes. Use separate checkouts for parallel writes.

| Message | Effect |
| --- | --- |
| `dev <key> approve` | Confirm a pending review after checking the exact task, project and provider. |
| `dev status` | Show session keys and provider IDs. Live progress appears in Developer. |
| `dev <key> tell it Leave chat unchanged` | Interrupt an active turn and continue by the same provider ID once available. |
| `dev <key> answer Use compact spacing` | Return an owner decision to a waiting session. |
| `dev <key> stop` / `dev <key> resume` | Stop or explicitly continue. Check the checkout after interruption. |
| `dev <key> deny` / `dev <key> revoke` | Close access to the session. Changes already made remain on disk. |
| `dev <key> desktop` | Send an idle Codex thread to its registered desktop handler. |

Chief shows the task sent to Developer. The corresponding incoming bubble in Developer is labeled Chief. The dispatcher selects `system-development-delegation` and `system-development-session` automatically. Forwarded messages, group messages, CLI output and other agents cannot authorize a launch. With one matching session in focus, try “tell it Leave chat unchanged”, “stop” or “resume”.

Local Security checks run before launch. A configured Decision model with command checks enabled receives the provider, argument list, directory, brief and instruction. A suspicious or inconclusive result requires review. An explicit block prevents execution. With Decision disabled or no usable key configured, local checks still apply. The generic shell cannot stand in for these dedicated CLI actions. A text skill cannot grant arbitrary shell execution.

Routine questions use the same session's owner instructions and project conventions. Unclear choices go back to the owner. Elevated access is blocked. Codex uses a restricted command profile and supports effort through `exec`. Goal requires a different interface. Claude Code and OpenCode use project file tools with shell commands disabled. Review the CLI report for checks it could actually run.

Session records live in `Agents/<agent UUID>/development.json`. Restarting OpenBot never replays work automatically. Use the key to resume a known session. If the CLI failed before returning an ID, check the project and provider history before creating a new task. Run `swift test` followed by `bash scripts/check-developer.sh` to exercise local fixture processes and restart recovery without provider calls.

### Optional ChatGPT sign-in

Install the official [Codex CLI](https://developers.openai.com/codex/cli/) in `/opt/homebrew/bin` or `/usr/local/bin`. Choose **Models & Calls → ChatGPT for main chat → Sign In** and finish in the browser. The [Codex app server](https://developers.openai.com/codex/app-server/) manages login with a separate OpenBot Codex home and macOS Keychain. Sign out from the same section.

The composer switches between the primary provider and ChatGPT. ChatGPT uses the default model available through Codex. The usage bars show the Codex windows and reset times reported by your account. The main chat sends its working context, including instructions, relevant memory, images and tool results, to the selected provider. Each ChatGPT request uses an ephemeral thread. OpenBot handles tool requests through its existing dispatcher. If ChatGPT fails, the chat reports the error without switching providers.

Decision, specialists, Telegram and background jobs keep their existing providers and may require separate API keys. Configure those under **Models & Calls**.

## Contributing

See [AGENTS.md](./AGENTS.md): granular Conventional Commits, stage only your own files (never `git add -A`), English-only docs/UI/comments, and `swift test` green before pushing.

## Repository Security

No secrets, API keys, Telegram session files or local memory vaults are stored in the repository; sensitive paths are excluded via `.gitignore`. Secrets live in macOS Keychain, and local configs/sessions in `~/Library/Application Support/OpenBot/`.

## License

See [LICENSE](./LICENSE).
