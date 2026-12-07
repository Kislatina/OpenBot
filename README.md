# OpenBot

An open-source personal proactive AI agent for macOS (native Swift / SwiftUI with Liquid Glass design) featuring a modular plugin architecture, Obsidian-format long-term memory, Telegram account integration, independent LLM and Realtime Voice routing, a Linux VM sandbox, local Apple Silicon speech-to-text, modular `SKILL.md` skills, and built-in terminal command risk evaluation.

> Detailed architecture, local/server sync matrix, and roadmap are documented in [OPENBOT_PLAN.nn](./OPENBOT_PLAN.nn).

## Features (MVP)

- **Native macOS App (SwiftUI + Liquid Glass)** — minimalist interface built strictly following Apple Human Interface Guidelines.
- **Split AI Routing & Decision Models** — connect your primary model via **OpenRouter** (or Anthropic / OpenAI / Ollama), independently configure a **Realtime Voice** provider (xAI Grok Realtime, OpenAI Realtime, Gemini Live), and optionally use zero-output-token **Decision Models** (Gemini Decisions API / GPT-6 Luna / Custom) for fast action gating.
- **Telegram Integration**:
  - Dedicated **secondary agent account** (private chat, live task progress showing the last 3 commands, proactive messages, and voice calls).
  - Optional **primary account** plugin (read-only context with chat allowlist/blocklist filtering).
- **Long-Term Memory Plugin (Obsidian Vault)** — Markdown notes with YAML frontmatter, `#tags`, `[[wikilinks]]`, backlinks, and an interactive knowledge graph.
- **Linux VM Sandbox Plugin** — isolated Linux VM powered by Apple `Virtualization.framework` with VirtioFS `/workspace`, NAT networking, a vsock guest agent, and preinstalled developer tools.
- **Local Voice STT Plugin** — 100% offline transcription of voice messages (`.ogg`/`.opus`, `.m4a`, `.wav`) on Apple Silicon with auto-install for NVIDIA Parakeet TDT 0.6B v3 (MLX).
- **Modular Skills System (`SKILL.md`)** — install, create, enable, and invoke agent skills from the app or directly in Telegram (`/skills`, `/use`, `/<skill-id>`).
- **Mail, Calendar & Notes Plugin** — connect Apple Mail, Apple Calendar (native EventKit), Apple Notes, Gmail, and Google Calendar (OAuth 2.0 PKCE with Keychain token storage) with read-only defaults, live preview, Telegram commands (`/mail`, `/calendar`, `/notes`), and on-demand agent queries (`[[CONNECTOR_QUERY]]`).
- **Built-in Security (Core, non-removable)** — risk evaluation for every terminal and host command (instant heuristics + LLM/Decision auditor) before execution.
- **Secure Secret Storage** — all API keys and Telegram API Hashes are stored exclusively in macOS Keychain.

## Quick Start

Requirements: macOS 26+, Swift 6.2+ / Xcode 26+.

```bash
swift test
swift run OpenBotApp
```

To build and sign the standalone `OpenBot.app` bundle:

```bash
./scripts/build-app.sh
```

## Repository Security

No secrets, API keys, Telegram session files, or local memory vaults are stored inside the repository; all sensitive paths are excluded via `.gitignore`. All secrets live in macOS Keychain, and local configs/sessions are stored in `~/Library/Application Support/OpenBot/`.
