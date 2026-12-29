#Requires -Version 7.5
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# Native commands write UTF-8; a Japanese console would decode it as cp932.
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

function Assert {
    param([bool]$Condition, [string]$Message)

    if (!$Condition) {
        throw $Message
    }
}

function Invoke-Chezmoi {
    & $chezmoi @options @args
}

# Runs a command that must succeed, or fail with -Fails, print $Text and make exactly these installer calls.
function Assert-Run {
    param([scriptblock]$Command, [string[]]$Calls, [string]$Text, [switch]$Fails)

    [IO.File]::WriteAllText($log, '')
    $output = (& $Command 2>&1) -join "`n"
    $made = [IO.File]::ReadAllText($log).Trim()
    Assert (($LASTEXITCODE -ne 0) -eq $Fails -and $output.Contains($Text) -and $made -ceq ($Calls -join "`n")) "{$Command} exited $LASTEXITCODE, called [$made] and printed: $output"
}

# Renders a script as if for the real home, checks that it parses, and returns its path.
function Expand-Script {
    param([string]$Name, [hashtable]$Data = @{})

    $json = $Data + @{ chezmoi = @{ destDir = '/'; homeDir = '/' } } | ConvertTo-Json -Compress -Depth 5
    $output = (Invoke-Chezmoi execute-template --override-data $json --file "$source/.chezmoiscripts/run_onchange_after_$Name.ps1.tmpl" 2>&1) -join "`n"
    Assert ($LASTEXITCODE -eq 0) "The $Name script does not render: $output"
    $path = Join-Path $temporary "$([IO.Path]::GetRandomFileName()).ps1"
    [IO.File]::WriteAllText($path, $output)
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
    $data = "$source/.chezmoidata"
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

    $config = Invoke-Chezmoi data --format json | ConvertFrom-Json -AsHashtable
    $tools = $config.tools
    foreach ($file in Get-ChildItem -LiteralPath $data) {
        $table = $file.BaseName -ceq 'windows' ? 'windows' : "tools.$($file.BaseName)"
        $headers = [regex]::Matches([IO.File]::ReadAllText($file.FullName), '(?m)^\[(.*)\]').ForEach{ $_.Groups[1].Value }
        Assert ($file.Name -cmatch '^[a-z0-9]+(-[a-z0-9]+)*\.toml$' -and "$headers" -ceq $table) "$($file.Name) must have a lowercase name and only [$table]."
    }
    foreach ($setting in $config.windows.GetEnumerator()) {
        $valid = if ($setting.Key -like '*_minutes' -or $setting.Key -like '*_mb') {
            $setting.Value -is [long] -and $setting.Value -ge 0
        } elseif ($setting.Key -ceq 'remove_bloat_apps') {
            $setting.Value -is [object[]] -and @($setting.Value | Where-Object { $_ -isnot [string] -or $_ -cnotmatch '^[A-Za-z0-9._-]+$' }).Count -eq 0
        } else {
            $setting.Value -is [bool]
        }
        Assert $valid "windows.toml has a malformed $($setting.Key)."
    }
    $pfInit = $config.windows.pagefile_initial_mb
    $pfMax = $config.windows.pagefile_max_mb
    Assert (($pfInit -eq 0 -and $pfMax -eq 0) -or ($pfInit -gt 0 -and $pfMax -ge $pfInit)) 'windows.toml has an invalid pagefile size range.'
    # README's table lists the settings tool files may use.
    $settingNames = [regex]::Matches([IO.File]::ReadAllText("$repository/README.md"), '(?m)^\| `([a-z_]+)` \|').ForEach{ $_.Groups[1].Value }
    $scripts = Get-Content -Raw "$repository/home/.chezmoiscripts/*"
    $patterns = @{ source = '^(winget|msstore)$'; startup = '^(on|off)$' }
    $requires = @{ source = 'winget'; version = 'winget'; override = 'winget'; backend = 'mise'; shortcut = 'mise'; startup_entry = 'startup' }
    foreach ($tool in $tools.GetEnumerator()) {
        $settings = $tool.Value
        $scripted = "$scripts".Contains("`"$($tool.Key)`"")
        Assert ($settings.Contains('winget') -or $settings.Contains('mise') -or $scripted) "$($tool.Key) installs nothing."
        Assert (!$settings.Contains('startup') -or $settings.Contains('startup_entry') -or $scripted) "$($tool.Key) sets startup without startup_entry or a script."
        foreach ($setting in $settings.GetEnumerator()) {
            Assert ($setting.Key -cin $settingNames -and $setting.Value -is [string] -and $setting.Value -cmatch ($patterns[$setting.Key] ?? '.')) "$($tool.Key) has an unknown or malformed $($setting.Key)."
            Assert (!$requires[$setting.Key] -or $settings.Contains($requires[$setting.Key])) "$($tool.Key) sets $($setting.Key) without $($requires[$setting.Key])."
        }
    }

    # `cmd` sets the exit code the way the real programs do.
    $mock = @'
function Write-Call { [IO.File]::AppendAllText($env:INSTALL_LOG, "$args`n") }
function winget.exe { Write-Call @args; cmd.exe /c "exit $($args[0] -eq 'install' ? $env:WINGET_EXIT : 0)" }
function mise { Write-Call mise @args; cmd.exe /c "exit $env:MISE_EXIT" }
function pwsh { Write-Call pwsh @args; cmd.exe /c "exit $env:VP_EXIT" }
function vp { Write-Call vp @args; cmd.exe /c "exit $env:VP_EXIT" }
$env:LOCALAPPDATA = $env:MOCK_LOCALAPPDATA
$env:APPDATA = $env:MOCK_APPDATA

'@
    foreach ($script in Get-ChildItem "$repository/home/.chezmoiscripts/*-install-*") {
        [IO.File]::WriteAllText("$source/.chezmoiscripts/$($script.Name)", $mock + [IO.File]::ReadAllText($script.FullName))
    }
    $env:INSTALL_LOG = $log
    $env:MOCK_LOCALAPPDATA = "$temporary/local"
    $env:MOCK_APPDATA = "$temporary/roaming"
    $programs = "$env:MOCK_APPDATA/Microsoft/Windows/Start Menu/Programs"
    $null = [IO.Directory]::CreateDirectory($programs)
    $env:MISE_EXIT = $env:VP_EXIT = 0

    $wingetCalls = foreach ($settings in $tools.Values | Where-Object { $_.Contains('winget') }) {
        $call = "install --id $($settings.winget) --exact --source $($settings['source'] ?? 'winget') --no-upgrade"
        if ($settings.Contains('version')) { $call += " --version $($settings.version)" }
        if ($settings.Contains('override')) { $call += " --override $($settings.override)" }
        "$call --accept-package-agreements --accept-source-agreements --disable-interactivity"
        if ($settings.Contains('version')) {
            "pin add --id $($settings.winget) --exact --version $($settings.version) --force --accept-source-agreements --disable-interactivity"
        }
    }
    $vpInstall = 'pwsh -NoProfile -Command irm https://vite.plus/ps1 | iex'

    $env:WINGET_EXIT = 37
    Assert-Run { Invoke-Chezmoi apply } $wingetCalls[0] -Fails -Text 'exit 37'
    $env:WINGET_EXIT = -1978335135 # Already installed.
    $env:MISE_EXIT = 38
    Assert-Run { Invoke-Chezmoi apply } ($wingetCalls + 'mise install') -Fails -Text '38 (0x'
    $env:MISE_EXIT = 0
    $env:VP_EXIT = 39
    Assert-Run { Invoke-Chezmoi apply } 'mise install', $vpInstall -Fails -Text '39 (0x'
    $null = New-Item -ItemType File -Force "$env:MOCK_LOCALAPPDATA/vite-plus/bin/vp.exe"
    Assert-Run { Invoke-Chezmoi apply } 'vp env on' -Fails -Text '39 (0x'
    [IO.File]::Delete("$env:MOCK_LOCALAPPDATA/vite-plus/bin/vp.exe")
    $env:VP_EXIT = 0
    Assert-Run { Invoke-Chezmoi apply } $vpInstall, 'vp env on'
    Assert-Run { Invoke-Chezmoi apply }
    Assert-Run { Invoke-Chezmoi verify }

    $mise = [IO.File]::ReadAllText("$destination/.config/mise/config.toml")
    $entries = $tools.GetEnumerator() | Where-Object { $_.Value.Contains('mise') } | ForEach-Object { "`"$($_.Value['backend'] ?? $_.Key)`" = `"$($_.Value.mise)`"`n" }
    Assert ($mise -ceq "[tools]`n$(-join $entries)") "mise configuration is wrong: $mise"
    foreach ($settings in $tools.Values | Where-Object { $_.Contains('shortcut') }) {
        $link = "$programs/$([IO.Path]::GetFileNameWithoutExtension($settings.shortcut)).lnk"
        Assert (Test-Path -LiteralPath $link) "$link is missing."
        $linked = (New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath
        Assert ($linked.EndsWith("\local\mise\installs\$($settings.shortcut)")) "$link opens $linked."
    }
    Assert ((git config --file "$destination/.gitconfig" --get user.name) -ceq $name) 'Git name was not quoted correctly.'

    [IO.File]::WriteAllText("$destination/.claude/settings.json", '{}')
    Assert-Run { Invoke-Chezmoi apply }
    Assert ([IO.File]::ReadAllText("$destination/.claude/settings.json") -ceq '{}') 'Claude Code settings were replaced.'

    $profilePath = "$destination/Documents/PowerShell/profile.ps1"
    Assert-Run { pwsh -NoProfile -Command ". '$($profilePath.Replace("'", "''"))'; [bool](Get-Command update -ErrorAction Ignore)" } -Text 'False'
    $errors = $null
    $statements = [Management.Automation.Language.Parser]::ParseFile($profilePath, [ref]$null, [ref]$errors).EndBlock.Statements
    Assert ($errors.Count -eq 0 -and $statements[0].Extent.Text -match '^if .*\{\s*return\s*\}$') "The profile does not parse or start with the agent guard: $errors"
    $human = @($statements | Select-Object -Skip 1).Extent.Text -join "`n"
    foreach ($snippet in $tools.Values.ForEach{ $_['human'], $_['upgrade'] } | Where-Object { $_ }) {
        Assert ($human.Contains($snippet.Trim())) "The profile misses: $snippet"
    }

    # The Documents guard runs only when applying to the real home; another home stands in for a redirected Documents.
    foreach ($userHome in $HOME, $destination) {
        $json = @{ chezmoi = @{ destDir = $userHome; homeDir = $userHome } } | ConvertTo-Json -Compress
        $redirected = $userHome -eq $destination
        Assert-Run { Invoke-Chezmoi execute-template --override-data $json --file "$source/Documents/PowerShell/profile.ps1.tmpl" } -Fails:$redirected -Text ($redirected ? 'Documents is redirected to' : '')
    }

    # Agents act on the docs literally, so their links must resolve.
    foreach ($document in Get-ChildItem "$repository/*.md", "$repository/docs/*.md") {
        foreach ($link in [regex]::Matches([IO.File]::ReadAllText($document), '\]\((?!https?://)([^)#]*)#?([^)]*)\)')) {
            $target = $link.Groups[1].Value ? (Join-Path $document.DirectoryName $link.Groups[1].Value) : $document.FullName
            Assert (Test-Path -LiteralPath $target) "$document has a broken link: $($link.Value)."
            $anchors = [regex]::Matches((Get-Content -Raw -LiteralPath $target), '(?m)^#+ (.+)$').ForEach{ $_.Groups[1].Value.ToLowerInvariant() -replace '[^a-z0-9 -]' -replace ' ', '-' }
            Assert (!$link.Groups[2].Value -or $anchors -ccontains $link.Groups[2].Value) "$document has a broken anchor: $($link.Value)."
        }
    }

    $environmentScript = Expand-Script 10-environment
    # The current settings, then the other value of each switch.
    $cases = @{ windows = $config.windows; tools = $tools }, @{
        windows = @{
            sleep_minutes = 0
            display_off_minutes = 0
            dark_mode = $false
            ctrl_space_ime = $false
            game_dvr = $true
            accessibility_hotkeys = $true
            copilot_and_search_highlights = $true
            suggestions_and_ads = $true
            ac_power_tuning = $false
            game_scheduling = $false
            delivery_optimization_p2p = $true
            ntfs_last_access = $true
            realtek_power_saving = $true
            unused_services = $true
            pagefile_initial_mb = 0
            pagefile_max_mb = 0
            remove_bloat_apps = @()
        }
        tools = @{ powertoys = @{ startup = 'off' } }
    }
    $settingsScripts = $cases.ForEach{ Expand-Script 40-settings $_ }
    $systemScripts = $cases.ForEach{ Expand-Script 45-system $_ }
    $emptySystemText = [IO.File]::ReadAllText($systemScripts[1])
    Assert (!$emptySystemText.Contains('Remove-AppxPackage') -and !$emptySystemText.Contains('Remove-AppxProvisionedPackage')) 'Empty remove_bloat_apps should omit Appx removal.'

    # Adding a tool reruns only its installer, and any tool file can be deleted.
    $env:WINGET_EXIT = -1978334967 # Reboot required.
    [IO.File]::WriteAllText("$data/zz-package.toml", "[tools.zz-package]`nwinget = `"Test.Package`"`n")
    Assert-Run { Invoke-Chezmoi apply } ($wingetCalls + 'install --id Test.Package --exact --source winget --no-upgrade --accept-package-agreements --accept-source-agreements --disable-interactivity') -Text 'Reboot to finish installing Test.Package.'
    [IO.File]::WriteAllText("$data/zz-runtime.toml", "[tools.zz-runtime]`nmise = `"1`"`n")
    Assert-Run { Invoke-Chezmoi apply } 'mise install'
    Get-ChildItem -LiteralPath $data -Exclude windows.toml, mise.toml | Remove-Item
    Assert-Run { Invoke-Chezmoi apply } (@($wingetCalls -match ' jdx\.mise ') + 'mise install')
    $null = '10-environment', '40-settings', '45-system' | ForEach-Object { Expand-Script $_ }

    # They change the real user and machine.
    if ($env:GITHUB_ACTIONS -ne 'true') {
        Write-Output 'Passed; only CI runs the environment and settings scripts.'
        return
    }

    $key = Get-Item HKCU:\Environment
    $original = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    [Microsoft.Win32.Registry]::SetValue($key.Name, 'Path', "$original;$env:LOCALAPPDATA\vite-plus\bin;$env:LOCALAPPDATA\mise\shims", 'ExpandString')
    foreach ($run in 1, 2) {
        Assert-Run { pwsh -NoProfile -File $environmentScript }
    }
    Assert ($null -eq $key.GetValue('DOTFILES_RELOAD')) 'The environment script left a variable behind.'
    Assert ($key.GetValueKind('Path') -eq 'ExpandString' -and
        $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq ((@('%LOCALAPPDATA%\vite-plus\bin', '%LOCALAPPDATA%\mise\shims') + ($original -split ';' -ne '')) -join ';')) 'User PATH is wrong.'
    Assert ($key.GetValue('VP_SELF_SETUP_NO_MODIFY_PATH') -ceq '1') 'VP_SELF_SETUP_NO_MODIFY_PATH is not set.'

    # Stand-ins for an installed PowerToys that has startup turned off.
    $powerToys = "$env:LOCALAPPDATA\PowerToys\PowerToys.exe"
    $powerToysSettings = "$env:LOCALAPPDATA\Microsoft\PowerToys\settings.json"
    $null = New-Item -ItemType File -Force $powerToys, $powerToysSettings
    [IO.File]::WriteAllText($powerToysSettings, '{"startup":false,"theme":"dark"}')
    $microsoft = 'HKEY_CURRENT_USER\Software\Microsoft'
    $acPowerKeys = @(
        '501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5'
        '2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
        '0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e'
    )
    $initialDc = @{}
    foreach ($powerKey in $acPowerKeys) {
        $query = (powercfg.exe /query SCHEME_CURRENT @($powerKey -split ' ')) -join "`n"
        $initialDc[$powerKey] = [regex]::Match($query, 'Current DC Power Setting Index: (0x[0-9a-fA-F]{8})').Groups[1].Value
    }
    foreach ($index in 0, 1) {
        $windows = $cases[$index].windows
        [Microsoft.Win32.Registry]::SetValue("$microsoft\IME\15.0\IMEJP\MSIME", 'KeyAssignmentCtrlSpace', 0)
        # Seed a non-hotkey bit on StickyKeys and drop ToggleKeys\Flags once before case 0 so case 1 tests flipping bit 0x4 from 0 back to 1.
        if ($index -eq 0) {
            [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys', 'Flags', '511', 'String')
            [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Control Panel\Accessibility\Keyboard Response', 'Flags', '126', 'String')
            Remove-ItemProperty -LiteralPath 'HKCU:\Control Panel\Accessibility\ToggleKeys' -Name 'Flags' -ErrorAction Ignore
        }
        foreach ($run in 1, 2) {
            Assert-Run { pwsh -NoProfile -File $settingsScripts[$index] }
        }
        foreach ($timeout in @{ 'SUB_SLEEP STANDBYIDLE' = $windows.sleep_minutes; 'SUB_VIDEO VIDEOIDLE' = $windows.display_off_minutes }.GetEnumerator()) {
            $query = (powercfg.exe /query SCHEME_CURRENT @($timeout.Key -split ' ')) -join "`n"
            Assert ([regex]::Matches($query, "Index: 0x$('{0:x8}' -f ($timeout.Value * 60))").Count -eq 2) "$($timeout.Key) is not $($timeout.Value) minutes: $query"
        }
        foreach ($theme in 'AppsUseLightTheme', 'SystemUsesLightTheme') {
            Assert ([Microsoft.Win32.Registry]::GetValue("$microsoft\Windows\CurrentVersion\Themes\Personalize", $theme, $null) -eq [int]!$windows.dark_mode) "$theme was not set."
        }
        Assert ([Microsoft.Win32.Registry]::GetValue("$microsoft\IME\15.0\IMEJP\MSIME", 'KeyAssignmentCtrlSpace', $null) -eq ($windows.ctrl_space_ime ? 2 : 0)) 'Ctrl+Space has the wrong assignment.'
        Assert ([Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\System\GameConfigStore', 'GameDVR_Enabled', $null) -eq [int]$windows.game_dvr) 'GameDVR_Enabled was not set.'
        Assert ([Microsoft.Win32.Registry]::GetValue("$microsoft\Windows\CurrentVersion\GameDVR", 'AppCaptureEnabled', $null) -eq [int]$windows.game_dvr) 'AppCaptureEnabled was not set.'
        $expectedFlags = $windows.accessibility_hotkeys ? @{ StickyKeys = '511'; 'Keyboard Response' = '126'; ToggleKeys = '62' } : @{ StickyKeys = '507'; 'Keyboard Response' = '122'; ToggleKeys = '58' }
        foreach ($entry in $expectedFlags.GetEnumerator()) {
            Assert ([Microsoft.Win32.Registry]::GetValue("HKEY_CURRENT_USER\Control Panel\Accessibility\$($entry.Key)", 'Flags', $null) -ceq $entry.Value) "$($entry.Key) Flags was not set."
        }
        $explorer = "$microsoft\Windows\CurrentVersion\Explorer\Advanced"
        Assert ([Microsoft.Win32.Registry]::GetValue($explorer, 'ShowCopilotButton', $null) -eq [int]$windows.copilot_and_search_highlights) 'ShowCopilotButton was not set.'
        Assert ([Microsoft.Win32.Registry]::GetValue("$microsoft\Windows\CurrentVersion\SearchSettings", 'IsDynamicSearchBoxEnabled', $null) -eq [int]$windows.copilot_and_search_highlights) 'IsDynamicSearchBoxEnabled was not set.'
        foreach ($name in 'Start_IrisRecommendations', 'ShowSyncProviderNotifications') {
            Assert ([Microsoft.Win32.Registry]::GetValue($explorer, $name, $null) -eq [int]$windows.suggestions_and_ads) "$name was not set."
        }
        $content = "$microsoft\Windows\CurrentVersion\ContentDeliveryManager"
        foreach ($name in 'SubscribedContent-338389Enabled', 'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled', 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled', 'RotatingLockScreenOverlayEnabled') {
            Assert ([Microsoft.Win32.Registry]::GetValue($content, $name, $null) -eq [int]$windows.suggestions_and_ads) "$name was not set."
        }
        Assert ([Microsoft.Win32.Registry]::GetValue("$microsoft\Windows\CurrentVersion\UserProfileEngagement", 'ScoobeSystemSettingEnabled', $null) -eq [int]$windows.suggestions_and_ads) 'ScoobeSystemSettingEnabled was not set.'
        foreach ($settings in $tools.Values | Where-Object { $_.Contains('startup_entry') }) {
            $approved = [Microsoft.Win32.Registry]::GetValue("$microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run", $settings.startup_entry, $null)
            Assert ("$approved" -eq "$($settings.startup -eq 'on' ? 2 : 3)$(' 0' * 11)") "Startup of $($settings.startup_entry) is not $($settings.startup)."
        }
        $starts = $cases[$index].tools.powertoys.startup -eq 'on'
        $task = Get-ScheduledTask -TaskPath '\PowerToys\' -TaskName "Autorun for $env:USERNAME" -ErrorAction Ignore
        Assert ($starts ? $task.Actions.Execute -eq $powerToys -and $task.Triggers.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' : !$task) 'The PowerToys sign-in task is wrong.'
        Assert ([IO.File]::ReadAllText($powerToysSettings) -ceq "{`"startup`":$("$starts".ToLowerInvariant()),`"theme`":`"dark`"}") 'The PowerToys startup setting is wrong.'

        foreach ($run in 1, 2) {
            Assert-Run { pwsh -NoProfile -File $systemScripts[$index] }
        }
        $expectedAc = @{
            '501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5' = $windows.ac_power_tuning ? 0 : 1
            '2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226' = $windows.ac_power_tuning ? 0 : 1
            '0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e' = $windows.ac_power_tuning ? 0 : 1200
        }
        foreach ($entry in $expectedAc.GetEnumerator()) {
            $query = (powercfg.exe /query SCHEME_CURRENT @($entry.Key -split ' ')) -join "`n"
            Assert ($query -match "Current AC Power Setting Index: 0x$('{0:x8}' -f $entry.Value)") "AC power setting $($entry.Key) is wrong: $query"
            Assert ($query -match "Current DC Power Setting Index: $($initialDc[$entry.Key])") "DC power setting $($entry.Key) changed unexpectedly: $query"
        }
        $mm = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        Assert ([Microsoft.Win32.Registry]::GetValue($mm, 'SystemResponsiveness', $null) -eq ($windows.game_scheduling ? 10 : 20)) 'SystemResponsiveness was not set.'
        Assert ([Microsoft.Win32.Registry]::GetValue($mm, 'NetworkThrottlingIndex', $null) -eq ($windows.game_scheduling ? -1 : 10)) 'NetworkThrottlingIndex was not set.'
        Assert ([Microsoft.Win32.Registry]::GetValue("$mm\Tasks\Games", 'Priority', $null) -eq ($windows.game_scheduling ? 6 : 2)) 'Games Priority was not set.'
        Assert ([Microsoft.Win32.Registry]::GetValue("$mm\Tasks\Games", 'Scheduling Category', $null) -ceq ($windows.game_scheduling ? 'High' : 'Medium')) 'Games Scheduling Category was not set.'
        if (Get-CimClass -Namespace root\Microsoft\Windows\DeliveryOptimization -ClassName MSFT_DeliveryOptimizationConfig -ErrorAction Ignore) {
            $doConfig = Get-CimInstance -Namespace root\Microsoft\Windows\DeliveryOptimization -ClassName MSFT_DeliveryOptimizationConfig
            Assert ($doConfig.DownloadMode -eq [int]$windows.delivery_optimization_p2p) "Delivery Optimization DownloadMode is $($doConfig.DownloadMode), expected $([int]$windows.delivery_optimization_p2p)."
        }
        $fs = (fsutil.exe behavior query disablelastaccess) -join "`n"
        Assert ($fs -match "DisableLastAccess\s*=\s*$($windows.ntfs_last_access ? 2 : 1)\b") "DisableLastAccess was not set: $fs"
        $expectedPaging = $windows.pagefile_initial_mb -gt 0 ? "$env:SystemDrive\pagefile.sys $($windows.pagefile_initial_mb) $($windows.pagefile_max_mb)" : '?:\pagefile.sys'
        $actualPaging = @([Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', 'PagingFiles', $null))
        Assert ($actualPaging.Count -eq 1 -and $actualPaging[0] -ceq $expectedPaging) "PagingFiles was not set: $($actualPaging -join ' | ')"
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem
        Assert ($cs.AutomaticManagedPagefile -eq ($windows.pagefile_initial_mb -eq 0)) "AutomaticManagedPagefile is $($cs.AutomaticManagedPagefile)."
        if ($windows.pagefile_initial_mb -gt 0) {
            $pf = Get-CimInstance -ClassName Win32_PageFileSetting | Where-Object Name -ieq "$env:SystemDrive\pagefile.sys"
            Assert ($pf -and $pf.InitialSize -eq $windows.pagefile_initial_mb -and $pf.MaximumSize -eq $windows.pagefile_max_mb) 'Win32_PageFileSetting does not match windows.toml.'
        }
        foreach ($svc in @{ MapsBroker = 2; RetailDemo = 3 }.GetEnumerator()) {
            if (Get-Service -Name $svc.Key -ErrorAction Ignore) {
                $expectedStart = $windows.unused_services ? $svc.Value : 4
                Assert ([Microsoft.Win32.Registry]::GetValue("HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$($svc.Key)", 'Start', $null) -eq $expectedStart) "$($svc.Key) Start was not set."
                if ($windows.unused_services -and $svc.Key -ceq 'MapsBroker') {
                    Assert ([Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\MapsBroker', 'DelayedAutostart', $null) -eq 1) 'MapsBroker DelayedAutostart was not restored.'
                }
            }
        }
        if ($windows.remove_bloat_apps.Count -gt 0) {
            $remainingAppx = @(Get-AppxPackage -AllUsers | Where-Object { $_.Name -in $windows.remove_bloat_apps })
            $remainingProv = @(Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -in $windows.remove_bloat_apps })
            Assert ($remainingAppx.Count -eq 0 -and $remainingProv.Count -eq 0) 'Bloat apps remained after 45-system.'
        }
    }
    Write-Output 'Passed.'
} finally {
    Remove-Item -LiteralPath $temporary -Recurse -Force
}
