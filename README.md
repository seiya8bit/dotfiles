# dotfiles

Windows 11 x64 dotfiles, applied with chezmoi. Agents: start at [AGENTS.md](AGENTS.md).
In the Claude desktop app, run `chezmoi apply`, installs and upgrades in the Terminal panel (other shells redirect AppData writes).

## Setup

1. **Person:** finish Windows Update, enable CPU virtualization, and run [AMD Auto-Detect](https://www.amd.com/en/resources/support-articles/faqs/GPU-131.html) (no Factory Reset).
2. **Person (admin PowerShell, restart if asked):**
   ```powershell
   wsl --install --no-distribution --web-download
   winget install Git.Git twpayne.chezmoi Microsoft.PowerShell --exact --source winget
   ```
3. **PowerShell 7 (not admin; accept UAC prompts):**
   ```powershell
   chezmoi init --apply --promptString "Git name=<name>,Git email=<email>" https://github.com/seiya8bit/dotfiles
   ```
4. Restart terminals and agent apps. `chezmoi verify` must exit 0 and `mise ls --missing` must print nothing.
5. **Person:** set PowerShell 7 + `JetBrainsMono NFM` in Windows Terminal; install XPPenTablet; enable Bitwarden SSH agent and run `ssh -o StrictHostKeyChecking=accept-new -T git@github.com`; sign in (`gh auth login --web --git-protocol ssh --skip-ssh-key`, `claude`, `bw login`, desktop apps).

## Tasks & Failures

- **Tools:** edit [20-install-winget.ps1](home/.chezmoiscripts/run_onchange_after_20-install-winget.ps1) or [mise/config.toml](home/dot_config/mise/config.toml). To remove one, also search `home/` for its name: startup entries and profile lines are separate. The package stays installed.
- **Windows settings:** edit [40-settings](home/.chezmoiscripts/run_onchange_after_40-settings.ps1.tmpl) (user) or [45-system](home/.chezmoiscripts/run_onchange_after_45-system.ps1.tmpl) (elevated).
- **Upgrade:** `chezmoi update --apply=false`, read `chezmoi diff`, `chezmoi apply`, then `update` from [profile.ps1.tmpl](home/Documents/PowerShell/profile.ps1.tmpl) (add `--disable-interactivity` to WinGet for agents).
- **Failures:** `Reboot to finish installing <id>.` continues apply (tell the user); `No version is set for shim: <tool>` needs the tool or `mise reshim`; any other error stops apply.

## Verification

```powershell
git diff --check
./tests/verify-windows.ps1
```
Renaming the required `windows` CI job requires updating the branch ruleset.
