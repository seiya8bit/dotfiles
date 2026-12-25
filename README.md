# dotfiles

Windows 11 x64 dotfiles. Agents: start at [AGENTS.md](AGENTS.md).

In the Claude desktop app, agents run `chezmoi apply`, installs and upgrades in the Terminal panel. The app redirects some AppData writes from its other shells to a private copy that other programs cannot see.

## Setup

1. **Person:** finish Windows Update, enable CPU virtualization, and run [AMD Auto-Detect](https://www.amd.com/en/resources/support-articles/faqs/GPU-131.html) for the Ryzen chipset and Radeon graphics drivers (no Factory Reset).
2. **Person:** in administrator PowerShell, then restart if asked:

   ```powershell
   wsl --install --no-distribution --web-download
   winget install Git.Git twpayne.chezmoi Microsoft.PowerShell --exact --source winget
   ```

3. In PowerShell 7, not administrator, with the user's Git identity. A person accepts UAC prompts.

   ```powershell
   chezmoi init --apply --promptString "Git name=<name>,Git email=<email>" https://github.com/seiya8bit/dotfiles
   ```

4. Restart terminals and agent apps. `chezmoi verify` must exit 0 and `mise ls --missing` must print nothing.
5. **Person:**
   - In Windows Terminal, make PowerShell 7 the default profile and select `JetBrainsMono NFM`.
   - Install the XPPenTablet driver from XP-Pen's site.
   - Enable Bitwarden's SSH agent, then run `ssh -o StrictHostKeyChecking=accept-new -T git@github.com`.
   - Sign in: `gh auth login --web --git-protocol ssh --skip-ssh-key`, `claude`, `bw login`, desktop apps.

## Tasks

- **Add a tool:** create `home/.chezmoidata/<tool>.toml` with `[tools.<tool>]`. Check the ID with `winget show --id <id> --exact --source winget`, or `Backend` in `mise tool <name>`, since a mise name can mean another project.
- **Remove a tool:** delete its file. The package stays installed.
- **Change a Windows setting:** edit [windows.toml](home/.chezmoidata/windows.toml).
- **Upgrade:** agents run `chezmoi update --apply=false`, read `chezmoi diff`, run `chezmoi apply`, then the rest of `update` from the [profile](home/Documents/PowerShell/profile.ps1.tmpl), adding `--disable-interactivity` to WinGet.
- **Update humanizer:** `curl.exe -fsSL https://raw.githubusercontent.com/blader/humanizer/main/SKILL.md -o .claude/skills/humanizer/SKILL.md`.

## Tool settings

A tool needs `winget`, `mise`, or its own script in `home/.chezmoiscripts`.

| Setting | Effect |
|---|---|
| `winget` | WinGet package ID |
| `source` | `msstore` for Store packages (default `winget`) |
| `version` | Installs and pins this WinGet version |
| `override` | Installer arguments |
| `mise` | mise version |
| `backend` | mise backend and its options, for a tool its registry lacks |
| `shortcut` | Program to add to the Start menu, as a path in `%LOCALAPPDATA%\mise\installs` |
| `human` | PowerShell run only in human shells, in file name order |
| `upgrade` | Command `update` runs after WinGet upgrades |
| `startup` | `on` or `off` at sign-in, through the Settings > Apps > Startup switch for `startup_entry`, else a handler in the settings script |
| `startup_entry` | The tool's value name in `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` |

## Failures

- `Reboot to finish installing <id>.`: tell the user. Apply continues.
- `No version is set for shim: <tool>`: add the tool, or run `mise reshim` if it was removed.
- Any other error stops apply. Report it with its exit code and the output above it.

## Verification

```powershell
git diff --check
./tests/verify-windows.ps1
```

The test mocks WinGet and mise, so only a real apply checks installs. Renaming the required `windows` CI job means changing the ruleset.
