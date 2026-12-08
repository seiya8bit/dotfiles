# Decisions

Counts come from the user's agent transcripts and PowerShell history, 2026-11-04.

## Design

- **One file per tool:** `.chezmoidata` merges them without a custom generator.
- **One `winget install` per package:** `winget import` cannot pass Build Tools' installer arguments.
- **Human setup is opt-in:** a missed setting costs a person; a leaked alias misleads every agent run.
- **mise shims on PATH:** agent shells skip profiles, so `mise activate` would not reach them. Cost: `mise.toml` `[env]` does not load.
- **Bitwarden SSH agent:** keys stay in Bitwarden. Git uses Windows OpenSSH because Git for Windows' ssh cannot read the agent's named pipe; Windows' `ssh-agent` service stays disabled, its default, because it would take that pipe. Agents cannot answer the host key prompt, so a person accepts GitHub's key once. `gh` uses SSH because with HTTPS it writes a credential helper into the managed `~/.gitconfig`, which stops the next apply.
- **Global Git ignore:** Claude Code's own rule for `.claude/settings.local.json` was reported to use a backslash on Windows, which Git does not match ([anthropics/claude-code#45988](https://github.com/anthropics/claude-code/issues/45988)).
- **`.wslconfig`:** `sparseVhd` applies only to new disks, so it must exist before Docker Desktop's first start.
- **`~/.claude/settings.json`:** the user chose to manage it, for clean installs. It is created only when absent, because Claude Code writes to it.
- **Windows settings:** requested by the user. `run_onchange` writes them only when the script changes, so a later change in Settings stays until then. `KeyAssignmentCtrlSpace` is undocumented; its value comes from the user's PC. PowerToys starts from its `\PowerToys\Autorun for <user>` task, which it deletes at launch if `settings.json` has `"startup": false`, so the script sets both the task and that value. Other apps write their `HKCU` Run entries back after a deletion, so `startup` sets Windows' own switch for the entry. An Electron app clears that switch only when it turns its own login item on.
- **`AGENTS.md`:** Claude Code reads it from v2.1.277 by default, but only while no `CLAUDE.md` or `CLAUDE.local.md` exists in the working directory or above it.
- **mise installs npm packages with npm:** with `auto`, mise used its own installer, which left `vite-plus` without the `tsrs-lint` binary, so `vp check` failed.
- **Vite+ through its official installer:** a `vp` installed as an npm package builds with its own Vite rather than the project's `vite-plus`, so a Cloudflare Worker kept `require` calls and crashed at startup. `VP_NODE_MANAGER=no`, `VP_PM_MANAGER=no` and `vp env off` leave Node.js and package managers to mise; Vite+'s bin follows mise's shims because an install that manages them puts its own `node` and `pnpm` there. The undocumented `VP_SELF_SETUP_NO_MODIFY_PATH` stops the installer and `vp upgrade` from rewriting the user PATH, which expands its `%VARIABLE%` references; Vite+ documents no other way.
- **Script numbers:** chezmoi runs scripts in name order and reruns a renamed `run_onchange_` script, so the numbers state the order and leave gaps for new scripts.
- **Renovate:** Dependabot reads neither mise configuration nor tool files.

## Pinned versions

- **CLIP STUDIO PAINT 5.0.4:** perpetual license.
- **Node `lts`:** a moving channel, not a pin. `cf` supports only even release lines, which `latest` leaves when an odd release ships.
- **`cf` beta:** mise's `latest` skips prereleases and gives 0.15.0. Use `latest` from 1.0.0.

## Tools

- **`python`, `pnpm`:** 1,289 and 483 runs, so global through mise.
- **`cf`, Supabase CLI, Vite+ (`vp`):** requested by the user. Supabase has no WinGet package and refuses global npm.
- **Godot:** through mise rather than WinGet, so projects can pin versions in `mise.toml`.
- **`eza`:** `ls` is the most used human command, at 511 of 2,317 PowerShell history lines.
- **humanizer:** requested by the user for the English docs.
- **AMD drivers, XPPenTablet:** WinGet has only AMD's cloud edition, no chipset drivers, and nothing from XP-Pen.
