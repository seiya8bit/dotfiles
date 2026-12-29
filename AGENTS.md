# Agent instructions

Windows 11 x64 dotfiles, applied with chezmoi.

- [README](README.md): setup, tasks, settings, failures, verification.
- [Decisions](docs/decisions.md): read the matching entry before changing what it covers.
- `home/.chezmoidata/<tool>.toml`: one file per tool; the install scripts, profile and mise configuration are generated from them.

## Policy

Agents lead development and decisions here: decide from evidence, report each decision, and record in Decisions only non-obvious reasons for what exists. Ask the user only for personal data or what only a person can do. Change this section only on the user's decision or new evidence.

- Preserve data and settings, then limit disruption, then stay low-maintenance. Stop on errors; don't repair beyond [Failures](README.md#failures).
- Every process gets the same PATH and unmodified commands. Conveniences go in `human`.
- Install only through package managers, one per tool: WinGet; mise for runtimes, tools projects pin, and CLIs without a WinGet package; rustup for Rust toolchains; Vite+, through its [official installer](docs/decisions.md#design), for Node.js and package managers.
- Tool files set global defaults and track latest; pin only for a reason in [Decisions](docs/decisions.md#pinned-versions). Projects pin their own versions.
- Never uninstall managed tools or reboot automatically. Change Windows settings and remove built-in apps only as the user asked, in the [user settings](home/.chezmoiscripts/run_onchange_after_40-settings.ps1.tmpl) and [system settings](home/.chezmoiscripts/run_onchange_after_45-system.ps1.tmpl) scripts.
- Keep credentials and personal agent settings out of this repository, except the created-once `~/.claude/settings.json`.

## Rules

- Edit `home/`, the source of the home.
- Apply to a real home only when the user asks, after reading `chezmoi diff`.
- Delete before adding; add nothing without a current need.
- Installer failures stop apply, a second apply changes nothing, and new behavior gets a test.
- Run [Verification](README.md#verification). Report implementation, checks and hardware acceptance separately.
- Docs: what a reader needs to act and nothing else, prompt-free commands, each fact once, only what you verified. Check new prose with the humanizer skill.
- Work in your own `git worktree`, because other sessions may share this checkout.
- Conventional Commits, one squash-merged PR per change. Review and merge your own PR once CI passes. English code and docs; replies in the user's language.
