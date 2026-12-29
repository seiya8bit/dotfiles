# Decisions

Counts come from the user's agent transcripts and PowerShell history, 2026-11-04.

## Design

- **One file per tool:** `.chezmoidata` merges them without a custom generator.
- **One `winget install` per package:** `winget import` cannot pass Build Tools' installer arguments.
- **Human setup is opt-in:** a missed setting costs a person; a leaked alias misleads every agent run.
- **mise shims on PATH:** agent shells skip profiles, so `mise activate` would not reach them. Cost: `mise.toml` `[env]` does not load.
- **Bitwarden SSH agent:** keys stay in Bitwarden. Git uses Windows OpenSSH because Git for Windows' ssh cannot read the agent's named pipe; Windows' `ssh-agent` service stays disabled, its default, because it would take that pipe. Agents cannot answer the host key prompt, so a person accepts GitHub's key once. `gh` uses SSH because with HTTPS it writes a credential helper into the managed `~/.gitconfig`, which stops the next apply.
- **Global Git ignore:** Claude Code's own rule for `.claude/settings.local.json` was reported to use a backslash on Windows, which Git does not match ([anthropics/claude-code#45988](https://github.com/anthropics/claude-code/issues/45988)).
- **`.wslconfig`:** `sparseVhd` applies only to new disks, so it must exist before Docker Desktop's first start. `memory=6GB` is the user's own setting from their PC.
- **`~/.claude/settings.json`:** the user chose to manage it, for clean installs. It is created only when absent, because Claude Code writes to it.
- **Windows settings:** requested by the user. `run_onchange` writes them only when a script changes, so a later change in Settings stays until then. `40-settings` runs unelevated (`HKCU` and timeouts), while `45-system` self-elevates through UAC only when its rendered script changes so normal tool updates add no prompt. `KeyAssignmentCtrlSpace` is undocumented; its value comes from the user's PC. Accessibility flags clear or set only bit `0x4` (`*_HOTKEYACTIVE`) so other accessibility preferences stay intact. Taskbar Widgets are removed through `remove_bloat_apps` (`MicrosoftWindows.Client.WebExperience`) instead of toggling `TaskbarDa`, because Windows' UCPD driver blocks `pwsh.exe` from writing `TaskbarDa`. AC power tuning uses `/setacvalueindex` on the active scheme so laptops keep battery power saving and desktops keep the active Balanced CPU power plan. Realtek power-saving tweaks run only on up physical Realtek adapters and restart an adapter only after a change, so other machines do not fail and repeat applies do not drop the link. Delivery Optimization calls `MSFT_DeliveryOptimizationConfig.SetDownloadMode` rather than writing `Policies`, so Windows 11 Home applies it without a managed-organization banner. Pagefile size (32–64 GB) prevents out-of-memory failures when running parallel AI agents and Docker test suites on 32 GB RAM; it writes `Memory Management\PagingFiles` directly so apply does not allocate the file before reboot or fail on small CI disks. Built-in app removal imports `Dism` through Windows PowerShell (suppressing its compatibility warning) because DISM cmdlets fail with "Class not registered" in the MSIX build of PowerShell 7, deprovisions before querying installed packages so a stale snapshot does not fail mid-apply, and targets only `remove_bloat_apps`, keeping `Microsoft.GetHelp` (Windows 11 troubleshooters) and `Microsoft.BingSearch` (Search provider). PowerToys starts from its `\PowerToys\Autorun for <user>` task, which it deletes at launch if `settings.json` has `"startup": false`, so the script sets both the task and that value. Other apps write their `HKCU` Run entries back after a deletion, so `startup` sets Windows' own switch for the entry. An Electron app clears that switch only when it turns its own login item on.
- **`AGENTS.md`:** Claude Code reads it from v2.1.277 by default, but only while no `CLAUDE.md` or `CLAUDE.local.md` exists in the working directory or above it.
- **Vite+ through its official installer:** a `vp` installed as an npm package builds with its own Vite rather than the project's `vite-plus`, so a Cloudflare Worker kept `require` calls and crashed at startup. Vite+ manages Node.js and package managers, so a project's `.node-version` and `packageManager` pick them without a `mise.toml`. Vite+'s bin precedes mise's shims, whose leftover `node` and `pnpm` fail without a version. The undocumented `VP_SELF_SETUP_NO_MODIFY_PATH` stops the installer and `vp upgrade` from rewriting the user PATH, which expands its `%VARIABLE%` references; Vite+ documents no other way. Human shells load only its completion, because the `env.ps1` its installer suggests also reorders PATH.
- **Script numbers:** chezmoi runs scripts in name order and reruns a renamed `run_onchange_` script, so the numbers state the order and leave gaps for new scripts.

## Pinned versions

- **CLIP STUDIO PAINT 5.0.4:** perpetual license.

## Tools

- **`python`:** 1,289 runs, so global through mise.
- **Vite+ (`vp`):** requested by the user.
- **Godot:** through mise rather than WinGet, so projects can pin versions in `mise.toml`.
- **ibisOffice:** requested by the user. A desktop app through mise, because its only Windows release is a zip on GitHub.
- **`eza`:** `ls` is the most used human command, at 511 of 2,317 PowerShell history lines.
- **humanizer:** requested by the user for the English docs.
- **AMD drivers, XPPenTablet:** WinGet has only AMD's cloud edition, no chipset drivers, and nothing from XP-Pen.
