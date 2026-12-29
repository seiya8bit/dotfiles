# Agent instructions

Windows 11 x64 dotfiles, applied with chezmoi. See [README](README.md) for setup, tasks and verification.

## Policy & Rules

- Lead changes from evidence and report each decision; ask only for personal data or person-only actions. Change policy only on the user's decision or new evidence.
- Preserve data and settings, limit disruption, and keep this repo minimal and readable. Stop on errors; never auto-uninstall managed tools or reboot.
- Same PATH and unmodified commands in every process; interactive conveniences stay behind the guard in [profile.ps1.tmpl](home/Documents/PowerShell/profile.ps1.tmpl).
- Install only through WinGet, mise (runtimes/pinned/non-WinGet CLIs), rustup, or Vite+'s official installer. Track latest unless pinned for a reason (CLIP STUDIO PAINT `5.0.4` perpetual license).
- Edit `home/`; change Windows settings and remove built-in apps only as asked, in [40-settings](home/.chezmoiscripts/run_onchange_after_40-settings.ps1.tmpl) and [45-system](home/.chezmoiscripts/run_onchange_after_45-system.ps1.tmpl). Keep credentials and personal agent settings out except created-once `~/.claude/settings.json`.
- Apply to a real home only when asked, after reading `chezmoi diff`. Second apply changes nothing; new behavior gets a test; run [Verification](README.md#verification) and report implementation, checks and hardware acceptance separately.
- Work in a `git worktree`. Conventional Commits, one squash-merged PR per change; review and merge once CI passes. English code/docs; reply in the user's language.

## Key constraints

- **Bitwarden SSH:** Git uses Windows OpenSSH (`ssh-agent` stays disabled so Bitwarden owns the pipe); `gh` uses SSH so HTTPS does not write a credential helper into `~/.gitconfig`.
- **PATH & Vite+:** mise shims go on User PATH (agent shells skip profiles); Vite+ precedes mise and sets `VP_SELF_SETUP_NO_MODIFY_PATH=1` so `vp upgrade` does not expand `%VARIABLE%` PATH entries.
- **WSL & Pagefile:** `.wslconfig` (`sparseVhd=true`, `memory=6GB`) precedes Docker Desktop; `45-system` sets `PagingFiles` to 32–64 GB for parallel AI agents and Docker test runs without pre-allocating before reboot.
- **Windows quirks:** `45-system` self-elevates via UAC only when changed; UCPD blocks `pwsh.exe` from writing `TaskbarDa` (so Widgets are removed via `MicrosoftWindows.Client.WebExperience`); MSIX PowerShell 7 needs `Import-Module Dism -UseWindowsPowerShell` for Appx deprovisioning.
