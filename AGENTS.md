# OpenBot Agent & Contributor Guidelines

These rules apply to all AI agents and contributors working in this repository.

## 1. Granular Commits (Always Commit Every Subtask)

- **Commit every completed action.** Do not leave completed work uncommitted at the end of a task.
- **One logical unit per commit.** When a task contains multiple subtasks (for example: model/config changes, core implementation, SwiftUI views, tests, documentation), split the work into **multiple focused, atomic commits** rather than one monolithic commit.
- Use clear [Conventional Commits](https://www.conventionalcommits.org/) messages: `feat(scope): ...`, `fix(scope): ...`, `refactor(scope): ...`, `test(scope): ...`, `docs(scope): ...`, `build(scope): ...`, `chore(scope): ...`.

## 2. Parallel Sessions Safety

Multiple agent or human sessions may be editing this repository at the same time. Always operate safely around concurrent work:

- Run `git status` before staging to see what else may be modified in the working tree.
- **NEVER** run `git add -A`, `git add .`, or `git commit -a`.
- Always stage **only the exact file paths** (or specific hunks) that you intentionally created or edited for the current subtask: `git add path/to/file1 path/to/file2`.
- Never overwrite, reset, or discard uncommitted changes in files outside your current subtask — they may belong to a parallel session.
- If a file you need to edit already has unrelated uncommitted changes, preserve them carefully and avoid destructive git operations (`git checkout --`, `git reset --hard`, `git clean`).

## 3. Language Standard

- All project documentation (`README.md`, `OPENBOT_PLAN.nn`, `AGENTS.md`), user-facing UI strings, system prompts, status messages, code comments, and commit messages MUST be written in **English**.

## 4. Verification Before Pushing

- Run `swift test` after code changes and confirm all tests pass before pushing.
- Never commit secrets, API keys, Telegram session files, or local memory vaults (keep them in macOS Keychain or `~/Library/Application Support/OpenBot/`).
