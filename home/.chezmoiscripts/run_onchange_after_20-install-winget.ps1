$ErrorActionPreference = 'Stop'

$packages = @(
    'Anthropic.Claude'
    'Anthropic.ClaudeCode'
    'Bambulab.Bambustudio'
    'Bitwarden.Bitwarden'
    'Bitwarden.CLI'
    'BlenderFoundation.Blender'
    'Canva.Affinity'
    'DEVCOM.JetBrainsMonoNerdFont'
    'Discord.Discord'
    'Docker.DockerDesktop'
    'EpicGames.EpicGamesLauncher'
    'EpicGames.EpicOnlineServices'
    'GitHub.cli'
    'Google.Antigravity'
    'Google.Chrome'
    'Google.GeminiDesktop'
    'LIGHTNINGUK.ImgBurn'
    'Libretro.RetroArch'
    'Microsoft.PowerShell'
    'Microsoft.PowerToys'
    'Microsoft.VisualStudioCode'
    'Notion.Notion'
    'Rufus.Rufus'
    'Rustlang.Rustup'
    'SlackTechnologies.Slack'
    'T3Tools.T3Code'
    'Valve.Steam'
    'ajeetdsouza.zoxide'
    'eza-community.eza'
    'jdx.mise'
    'tianma-if.EdgeEver'
    @{ Id = 'Celsys.ClipStudioPaint'; Version = '5.0.4' } # perpetual license
    @{ Id = '9P8JQ0JJSTLL'; Source = 'msstore' }          # Kindle (WinGet URL returns 403)
    @{ Id = 'XPFCC4CD725961'; Source = 'msstore' }        # LINE (not on WinGet)
    @{ Id = 'Microsoft.VisualStudio.BuildTools'; Override = '--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended' }
)

foreach ($entry in $packages) {
    $pkg = $entry -is [string] ? @{ Id = $entry } : $entry
    $source = $pkg['Source'] ?? 'winget'
    $wingetArgs = @('install', '--id', $pkg.Id, '--exact', '--source', $source, '--no-upgrade')
    if ($pkg['Version']) { $wingetArgs += '--version', $pkg.Version }
    if ($pkg['Override']) { $wingetArgs += '--override', $pkg.Override }
    winget.exe @wingetArgs --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -eq -1978334967) { # 0x8A150109: reboot required
        Write-Output "Reboot to finish installing $($pkg.Id)."
    } elseif ($LASTEXITCODE -notin 0, -1978335135) { # 0x8A150061: already installed
        throw "WinGet failed to install $($pkg.Id) (exit $LASTEXITCODE)."
    }
    if ($pkg['Version']) {
        winget.exe pin add --id $pkg.Id --exact --version $pkg.Version --force --accept-source-agreements --disable-interactivity
        if ($LASTEXITCODE -ne 0) { throw "WinGet failed to pin $($pkg.Id) (exit $LASTEXITCODE)." }
    }
}
