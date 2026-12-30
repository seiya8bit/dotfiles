#Requires -Version 7.5
using namespace Microsoft.Win32
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

function Assert([bool]$Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function Invoke-Chezmoi { & $chezmoi @options @args }

function Assert-Run {
    param([scriptblock]$Command, [string]$Text = '', [switch]$Fails, [switch]$NoCalls)
    [IO.File]::WriteAllText($log, '')
    $output = (& $Command 2>&1) -join "`n"
    $made = [IO.File]::ReadAllText($log).Trim()
    Assert (($LASTEXITCODE -ne 0) -eq $Fails -and $output.Contains($Text) -and (!$NoCalls -or !$made)) "{$Command} exited $LASTEXITCODE, called [$made], output: $output"
}

function Expand-Script([string]$Name) {
    $file = Get-ChildItem -LiteralPath "$repository/home/.chezmoiscripts" -Filter "run_onchange_after_$Name.ps1*" | Select-Object -First 1
    $text = if ($file.Extension -eq '.tmpl') {
        $json = @{ chezmoi = @{ destDir = '/'; homeDir = '/' } } | ConvertTo-Json -Compress
        $out = (Invoke-Chezmoi execute-template --override-data $json --file $file.FullName 2>&1) -join "`n"
        Assert ($LASTEXITCODE -eq 0) "The $Name script does not render: $out"
        $out
    } else { [IO.File]::ReadAllText($file.FullName) }
    $path = Join-Path $temporary "$([IO.Path]::GetRandomFileName()).ps1"
    [IO.File]::WriteAllText($path, $text)
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
    Assert ($errors.Count -eq 0) "The $Name script does not parse: $errors"
    $path
}

$chezmoi = (Get-Command chezmoi -CommandType Application -TotalCount 1).Source
$repository = Split-Path -Parent $PSScriptRoot
$temporary = [IO.Directory]::CreateTempSubdirectory('dotfiles-verify-').FullName
try {
    $checkout = "$temporary/checkout [apps] 日本語"
    $destination = "$temporary/home with spaces"
    $source = "$checkout/home"
    $log = "$temporary/install.log"
    $null = [IO.Directory]::CreateDirectory($checkout), [IO.Directory]::CreateDirectory($destination)
    Copy-Item -LiteralPath "$repository/.chezmoiroot", "$repository/home" -Destination $checkout -Recurse
    $options = '--source', $checkout, '--config', "$temporary/config.toml", '--destination', $destination,
        '--persistent-state', "$temporary/state.boltdb", '--cache', "$temporary/cache", '--no-tty', '--no-pager'

    foreach ($empty in 'Git name= ,Git email=test@example.invalid', 'Git name=Test User,Git email= ') {
        Assert-Run { Invoke-Chezmoi init --promptString $empty } -Fails -Text 'must not be empty'
    }
    $name = 'Test "User" \ 日本語'
    Assert-Run { Invoke-Chezmoi init --promptString ('"Git name=' + $name.Replace('"', '""') + '",Git email=test@example.invalid') }

    $mock = @'
function Write-Call { [IO.File]::AppendAllText($env:INSTALL_LOG, "$args`n") }
function winget.exe { Write-Call @args; cmd.exe /c "exit $($args[0] -eq 'install' ? $env:WINGET_EXIT : 0)" }
function mise { Write-Call mise @args; cmd.exe /c "exit $env:MISE_EXIT" }
function pwsh { Write-Call pwsh @args; cmd.exe /c "exit $env:VP_EXIT" }
function vp { Write-Call vp @args; cmd.exe /c "exit $env:VP_EXIT" }
$env:LOCALAPPDATA = $env:MOCK_LOCALAPPDATA; $env:APPDATA = $env:MOCK_APPDATA

'@
    foreach ($script in Get-ChildItem -LiteralPath "$source/.chezmoiscripts" -Filter '*-install-*') {
        [IO.File]::WriteAllText($script.FullName, $mock + [IO.File]::ReadAllText($script.FullName))
    }
    $env:INSTALL_LOG = $log
    $env:MOCK_LOCALAPPDATA = "$temporary/local"
    $env:MOCK_APPDATA = "$temporary/roaming"
    $programs = "$env:MOCK_APPDATA/Microsoft/Windows/Start Menu/Programs"
    $null = [IO.Directory]::CreateDirectory($programs)

    $env:WINGET_EXIT = 37; $env:MISE_EXIT = 0; $env:VP_EXIT = 0
    Assert-Run { Invoke-Chezmoi apply } -Fails -Text 'exit 37'
    $env:WINGET_EXIT = -1978334967; $env:MISE_EXIT = 38
    Assert-Run { Invoke-Chezmoi apply } -Fails -Text 'Reboot to finish installing'
    $calls = [IO.File]::ReadAllLines($log)
    $accept = '--accept-package-agreements --accept-source-agreements --disable-interactivity'
    foreach ($call in "install --id Bitwarden.Bitwarden --exact --source winget --no-upgrade $accept",
        "install --id 9P8JQ0JJSTLL --exact --source msstore --no-upgrade $accept",
        "install --id Celsys.ClipStudioPaint --exact --source winget --no-upgrade --version 5.0.4 $accept",
        'pin add --id Celsys.ClipStudioPaint --exact --version 5.0.4 --force --accept-source-agreements --disable-interactivity',
        "install --id Microsoft.VisualStudio.BuildTools --exact --source winget --no-upgrade --override --quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended $accept") {
        Assert ($calls -ccontains $call) "Missing WinGet call: $call"
    }
    $env:WINGET_EXIT = -1978335135; $env:MISE_EXIT = 0; $env:VP_EXIT = 39
    Assert-Run { Invoke-Chezmoi apply } -Fails -Text '39 (0x'
    $env:VP_EXIT = 0
    Assert-Run { Invoke-Chezmoi apply }
    $calls = [IO.File]::ReadAllText($log)
    Assert ($calls.Contains('mise install') -and $calls.Contains('vp env on')) "Missing runtime calls: $calls"
    Assert-Run { Invoke-Chezmoi apply } -NoCalls
    Assert-Run { Invoke-Chezmoi verify }

    $link = "$programs/ibisOffice.lnk"
    Assert ((Test-Path -LiteralPath $link) -and (New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath.EndsWith('\ibisOffice.exe')) 'ibisOffice shortcut wrong.'
    Assert ((git config --file "$destination/.gitconfig" --get user.name) -ceq $name) 'Git name quoting wrong.'
    [IO.File]::WriteAllText("$destination/.claude/settings.json", '{}')
    Assert-Run { Invoke-Chezmoi apply } -NoCalls
    Assert ([IO.File]::ReadAllText("$destination/.claude/settings.json") -ceq '{}') 'Claude settings replaced.'

    $profilePath = "$destination/Documents/PowerShell/profile.ps1"
    Assert-Run { pwsh -NoProfile -Command ". '$($profilePath.Replace("'", "''"))'; [bool](Get-Command update -ErrorAction Ignore)" } -Text 'False'
    $errors = $null
    $stmts = [Management.Automation.Language.Parser]::ParseFile($profilePath, [ref]$null, [ref]$errors).EndBlock.Statements
    Assert ($errors.Count -eq 0 -and $stmts[0].Extent.Text -match '^if .*\{\s*return\s*\}$') "Profile parse/guard failed: $errors"
    foreach ($userHome in $HOME, $destination) {
        $json = @{ chezmoi = @{ destDir = $userHome; homeDir = $userHome } } | ConvertTo-Json -Compress
        $redirected = $userHome -eq $destination
        Assert-Run { Invoke-Chezmoi execute-template --override-data $json --file "$source/Documents/PowerShell/profile.ps1.tmpl" } -Fails:$redirected -Text ($redirected ? 'Documents is redirected to' : '')
    }

    foreach ($doc in Get-ChildItem -LiteralPath $repository -Filter '*.md') {
        foreach ($link in [regex]::Matches([IO.File]::ReadAllText($doc), '\]\((?!https?://)([^)#]*)#?([^)]*)\)')) {
            $target = $link.Groups[1].Value ? (Join-Path $doc.DirectoryName $link.Groups[1].Value) : $doc.FullName
            Assert (Test-Path -LiteralPath $target) "$doc has a broken link: $($link.Value)."
            $anchors = [regex]::Matches((Get-Content -Raw -LiteralPath $target), '(?m)^#+ (.+)$').ForEach{ $_.Groups[1].Value.ToLowerInvariant() -replace '[^a-z0-9 -]' -replace ' ', '-' }
            Assert (!$link.Groups[2].Value -or $anchors -ccontains $link.Groups[2].Value) "$doc has a broken anchor: $($link.Value)."
        }
    }

    $envScript, $settingsScript, $systemScript = '10-environment', '40-settings', '45-system' | ForEach-Object { Expand-Script $_ }
    $null = '20-install-winget', '30-install-runtimes' | ForEach-Object { Expand-Script $_ }
    if ($env:GITHUB_ACTIONS -ne 'true') { Write-Output 'Passed; only CI runs the environment and settings scripts.'; return }

    $key = Get-Item HKCU:\Environment
    $origPath = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    [Registry]::SetValue($key.Name, 'Path', "$origPath;$env:LOCALAPPDATA\vite-plus\bin;$env:LOCALAPPDATA\mise\shims", 'ExpandString')
    foreach ($run in 1, 2) { Assert-Run { pwsh -NoProfile -File $envScript } }
    Assert ($null -eq $key.GetValue('DOTFILES_RELOAD') -and $key.GetValueKind('Path') -eq 'ExpandString' -and $key.GetValue('VP_SELF_SETUP_NO_MODIFY_PATH') -ceq '1') 'Environment state wrong.'
    Assert ($key.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq ((@('%LOCALAPPDATA%\vite-plus\bin', '%LOCALAPPDATA%\mise\shims') + ($origPath -split ';' -ne '')) -join ';')) 'User PATH wrong.'

    $ptExe = "$env:LOCALAPPDATA\PowerToys\PowerToys.exe"
    $ptJson = "$env:LOCALAPPDATA\Microsoft\PowerToys\settings.json"
    $null = New-Item -ItemType File -Force $ptExe, $ptJson
    [IO.File]::WriteAllText($ptJson, '{"startup":false,"theme":"dark"}')
    [Registry]::SetValue('HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys', 'Flags', '511', 'String')
    [Registry]::SetValue('HKEY_CURRENT_USER\Control Panel\Accessibility\Keyboard Response', 'Flags', '126', 'String')
    Remove-ItemProperty -LiteralPath 'HKCU:\Control Panel\Accessibility\ToggleKeys' -Name 'Flags' -ErrorAction Ignore
    $user32 = Add-Type -PassThru -Namespace Verify -Name User32 -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint param, IntPtr value, uint flags);
[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint param, out int value, uint flags);
"@
    Assert ($user32::SystemParametersInfo(0x1025, 0, [IntPtr]1, 3)) 'Window shadows could not be turned on.'
    foreach ($run in 1, 2) { Assert-Run { pwsh -NoProfile -File $settingsScript } }
    $shadow = 1
    Assert ($user32::SystemParametersInfo(0x1024, 0, [ref]$shadow, 0) -and $shadow -eq 0) 'Window shadows are still on.'
    Assert (([Registry]::GetValue('HKEY_CURRENT_USER\Control Panel\Desktop', 'UserPreferencesMask', $null)[2] -band 4) -eq 0) 'Window shadows return at sign-in.'

    function Get-PowerSetting([string]$Setting) { (powercfg.exe /query SCHEME_CURRENT @($Setting -split ' ')) -join "`n" }
    $acSettings = @(
        '501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5'
        '2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
        '0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e'
    )
    $dcBefore = @{}
    foreach ($setting in $acSettings) {
        $dcBefore[$setting] = [regex]::Match((Get-PowerSetting $setting), 'Current DC Power Setting Index: (0x[0-9a-fA-F]{8})').Groups[1].Value
    }
    foreach ($run in 1, 2) { Assert-Run { pwsh -NoProfile -File $systemScript } }

    foreach ($timeout in 'SUB_SLEEP STANDBYIDLE', 'SUB_VIDEO VIDEOIDLE') {
        Assert ([regex]::Matches((Get-PowerSetting $timeout), 'Index: 0x00000e10').Count -eq 2) "$timeout is not 60 minutes."
    }
    foreach ($setting in $acSettings) {
        $query = Get-PowerSetting $setting
        Assert ($query -match 'Current AC Power Setting Index: 0x00000000') "AC power setting $setting is wrong: $query"
        Assert ($query -match "Current DC Power Setting Index: $($dcBefore[$setting])") "DC power setting $setting changed: $query"
    }
    $ms = 'HKEY_CURRENT_USER\Software\Microsoft'
    $mm = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    foreach ($expected in (
        @("$ms\Windows\CurrentVersion\Themes\Personalize", 'AppsUseLightTheme', 0),
        @("$ms\Windows\CurrentVersion\Themes\Personalize", 'SystemUsesLightTheme', 0),
        @("$ms\IME\15.0\IMEJP\MSIME", 'KeyAssignmentCtrlSpace', 2),
        @('HKEY_CURRENT_USER\System\GameConfigStore', 'GameDVR_Enabled', 0),
        @("$ms\Windows\CurrentVersion\GameDVR", 'AppCaptureEnabled', 0),
        @("$ms\Windows\CurrentVersion\Explorer\Advanced", 'ShowCopilotButton', 0),
        @("$ms\Windows\CurrentVersion\Explorer\Advanced", 'Start_IrisRecommendations', 0),
        @("$ms\Windows\CurrentVersion\Explorer\Advanced", 'ShowSyncProviderNotifications', 0),
        @("$ms\Windows\CurrentVersion\SearchSettings", 'IsDynamicSearchBoxEnabled', 0),
        @("$ms\Windows\CurrentVersion\UserProfileEngagement", 'ScoobeSystemSettingEnabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-338389Enabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-338393Enabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-353694Enabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-353696Enabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'SystemPaneSuggestionsEnabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'SoftLandingEnabled', 0),
        @("$ms\Windows\CurrentVersion\ContentDeliveryManager", 'RotatingLockScreenOverlayEnabled', 0),
        @('HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys', 'Flags', '507'),
        @('HKEY_CURRENT_USER\Control Panel\Accessibility\Keyboard Response', 'Flags', '122'),
        @('HKEY_CURRENT_USER\Control Panel\Accessibility\ToggleKeys', 'Flags', '58'),
        @($mm, 'SystemResponsiveness', 10),
        @($mm, 'NetworkThrottlingIndex', -1),
        @("$mm\Tasks\Games", 'Priority', 6),
        @("$mm\Tasks\Games", 'Scheduling Category', 'High')
    )) {
        Assert ([Registry]::GetValue($expected[0], $expected[1], $null) -eq $expected[2]) "$($expected[0])\$($expected[1]) is wrong."
    }
    $startup = @{ 'electron.app.Bitwarden' = 2; 'electron.app.Notion' = 3; Discord = 3; EpicGamesLauncher = 3; Gemini = 3; Steam = 3 }
    foreach ($entry in $startup.GetEnumerator()) {
        $approved = [Registry]::GetValue("$ms\Windows\CurrentVersion\Explorer\StartupApproved\Run", $entry.Key, $null)
        Assert ("$approved" -eq "$($entry.Value)$(' 0' * 11)") "Startup of $($entry.Key) is wrong."
    }
    $task = Get-ScheduledTask -TaskPath '\PowerToys\' -TaskName "Autorun for $env:USERNAME" -ErrorAction Ignore
    Assert ($task.Actions.Execute -eq $ptExe -and [IO.File]::ReadAllText($ptJson) -ceq '{"startup":true,"theme":"dark"}') 'PowerToys startup wrong.'
    if (Get-CimClass -Namespace root\Microsoft\Windows\DeliveryOptimization -ClassName MSFT_DeliveryOptimizationConfig -ErrorAction Ignore) {
        Assert ((Get-CimInstance -Namespace root\Microsoft\Windows\DeliveryOptimization -ClassName MSFT_DeliveryOptimizationConfig).DownloadMode -eq 0) 'DO mode wrong.'
    }
    Assert (((fsutil.exe behavior query disablelastaccess) -join "`n") -match 'DisableLastAccess\s*=\s*1\b') 'DisableLastAccess wrong.'
    $pagingFiles = @([Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', 'PagingFiles', $null))
    Assert ($pagingFiles.Count -eq 1 -and $pagingFiles[0] -ceq "$env:SystemDrive\pagefile.sys 32768 65536") "PagingFiles is wrong: $pagingFiles"
    Assert (!(Get-CimInstance Win32_ComputerSystem).AutomaticManagedPagefile) 'Windows still manages the pagefile.'
    $pagefile = Get-CimInstance Win32_PageFileSetting | Where-Object Name -ieq "$env:SystemDrive\pagefile.sys"
    Assert ($pagefile.InitialSize -eq 32768 -and $pagefile.MaximumSize -eq 65536) 'Win32_PageFileSetting is wrong.'
    foreach ($service in 'MapsBroker', 'RetailDemo') {
        if (Get-Service -Name $service -ErrorAction Ignore) {
            Assert ([Registry]::GetValue("HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$service", 'Start', $null) -eq 4) "$service is not disabled."
        }
    }
    $bloatList = [regex]::Match([IO.File]::ReadAllText($systemScript), '(?s)\$bloat = @\((.*?)\r?\n\)').Groups[1].Value
    $bloat = [regex]::Matches($bloatList, "'([^']+)'").ForEach{ $_.Groups[1].Value }
    $installed = @(Get-AppxPackage -AllUsers | Where-Object Name -in $bloat)
    $provisioned = @(Get-AppxProvisionedPackage -Online | Where-Object DisplayName -in $bloat)
    Assert ($bloat.Count -gt 0 -and $installed.Count -eq 0 -and $provisioned.Count -eq 0) "Built-in apps remained: $installed $provisioned"
    Write-Output 'Passed.'
} finally { Remove-Item -LiteralPath $temporary -Recurse -Force }
