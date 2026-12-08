#Requires -Version 7.5
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# Native commands write UTF-8; a Japanese console would decode it as cp932.
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$repository = Split-Path -Parent $PSScriptRoot
$chezmoi = (Get-Command chezmoi -CommandType Application -TotalCount 1).Source

function Assert {
    param([bool]$Condition, [string]$Message)

    if (!$Condition) {
        throw $Message
    }
}

# Callers check $LASTEXITCODE.
function Invoke-Chezmoi {
    (& $chezmoi @options @args 2>&1) -join "`n"
}

# Renders a script for another home than the real one, checks that it parses, and returns its path.
function Expand-Script {
    param([string]$Name, [string]$Data = '{"chezmoi":{"destDir":"/","homeDir":"/"}}')

    $output = Invoke-Chezmoi execute-template --override-data $Data --file (Join-Path $source ".chezmoiscripts/run_onchange_after_$Name.ps1.tmpl")
    Assert ($LASTEXITCODE -eq 0) "The $Name script does not render: $output"
    $path = Join-Path $temporary.FullName ([IO.Path]::GetRandomFileName() + '.ps1')
    [IO.File]::WriteAllText($path, $output)
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
    Assert ($errors.Count -eq 0) "The $Name script does not parse: $errors"
    $path
}

# README's settings tables list the settings data files may use.
function Get-DocumentedSetting {
    param([string]$Section)

    $table = [regex]::Match([IO.File]::ReadAllText((Join-Path $repository 'README.md')), "(?ms)^## $Section$.*?^## ").Value
    [regex]::Matches($table, '(?m)^\| `([a-z_]+)` \|') | ForEach-Object { $_.Groups[1].Value }
}

$temporary = [IO.Directory]::CreateTempSubdirectory('dotfiles-verify-')
try {
    $checkout = Join-Path $temporary.FullName 'checkout [apps] 日本語'
    $destination = Join-Path $temporary.FullName 'home with spaces'
    $null = [IO.Directory]::CreateDirectory($checkout)
    $null = [IO.Directory]::CreateDirectory($destination)
    foreach ($file in '.chezmoiroot', 'home') {
        Copy-Item -LiteralPath (Join-Path $repository $file) -Destination $checkout -Recurse
    }
    $source = Join-Path $checkout 'home'
    $data = Join-Path $source '.chezmoidata'
    $options = @('--source', $checkout, '--config', (Join-Path $temporary.FullName 'config.toml'), '--destination', $destination,
        '--persistent-state', (Join-Path $temporary.FullName 'state.boltdb'),
        '--cache', (Join-Path $temporary.FullName 'cache'), '--no-tty', '--no-pager')

    foreach ($empty in 'Git name= ,Git email=test@example.invalid', 'Git name=Test User,Git email= ') {
        $null = Invoke-Chezmoi init --promptString $empty
        Assert ($LASTEXITCODE -ne 0) 'Empty Git identity was accepted.'
    }
    $name = 'Test "User" \ 日本語'
    $output = Invoke-Chezmoi init --promptString ('"Git name=' + $name.Replace('"', '""') + '",Git email=test@example.invalid')
    Assert ($LASTEXITCODE -eq 0) "chezmoi init failed: $output"

    $config = & $chezmoi @options data --format json | ConvertFrom-Json -AsHashtable
    $tools = $config.tools
    $windows = $config.windows
    $expectedFiles = @($tools.Keys) + 'windows' | ForEach-Object { "$_.toml" } | Sort-Object
    Assert ((@((Get-ChildItem -LiteralPath $data).Name | Sort-Object) -join ',') -ceq ($expectedFiles -join ',')) 'Each tool needs its own top-level file.'
    foreach ($file in Get-ChildItem -LiteralPath $data) {
        $table = $file.BaseName -ceq 'windows' ? 'windows' : "tools.$($file.BaseName)"
        $headers = [regex]::Matches([IO.File]::ReadAllText($file.FullName), '(?m)^\[(.*)\]') | ForEach-Object { $_.Groups[1].Value }
        Assert ($file.Name -cmatch '^[a-z0-9]+(-[a-z0-9]+)*\.toml$' -and "$headers" -ceq $table) "$($file.Name) must have a lowercase name and only [$table]."
    }
    Assert ((@($windows.Keys | Sort-Object) -join ',') -ceq (@(Get-DocumentedSetting 'Windows settings' | Sort-Object) -join ',')) 'windows.toml must set exactly what README documents.'
    foreach ($setting in $windows.GetEnumerator()) {
        $valid = $setting.Key -like '*_minutes' ? ($setting.Value -is [long] -and $setting.Value -ge 0) : ($setting.Value -is [bool])
        Assert $valid "windows.toml has a malformed $($setting.Key)."
    }
    $settingNames = Get-DocumentedSetting 'Tool settings'
    $scripts = (Get-ChildItem -LiteralPath (Join-Path $source '.chezmoiscripts')).FullName | ForEach-Object { [IO.File]::ReadAllText($_) }
    $patterns = @{ source = '^(winget|msstore)$'; startup = '^(on|off)$' }
    $requires = @{ source = 'winget'; version = 'winget'; override = 'winget'; mise_name = 'mise'; startup_entry = 'startup' }
    foreach ($tool in $tools.GetEnumerator()) {
        $settings = $tool.Value
        Assert ($settings.Contains('winget') -or $settings.Contains('mise') -or "$scripts".Contains(".tools.$($tool.Key) ")) "$($tool.Key) installs nothing."
        foreach ($setting in $settings.GetEnumerator()) {
            Assert ($setting.Key -cin $settingNames -and $setting.Value -is [string] -and $setting.Value -cmatch ($patterns[$setting.Key] ?? '.')) "$($tool.Key) has an unknown or malformed $($setting.Key)."
            Assert (!$requires[$setting.Key] -or $settings.Contains($requires[$setting.Key])) "$($tool.Key) sets $($setting.Key) without $($requires[$setting.Key])."
        }
    }

    $mock = @'
function winget.exe {
    if (![IO.File]::Exists((Join-Path $env:CHEZMOI_DEST_DIR '.gitconfig'))) {
        throw 'Installer ran before configuration.'
    }
    [IO.File]::AppendAllText((Join-Path $env:CHEZMOI_DEST_DIR 'install.log'), "$args`n")
    $global:LASTEXITCODE = $args[0] -eq 'install' ? [int]$env:WINGET_EXIT : 0
}
function mise {
    [IO.File]::AppendAllText((Join-Path $env:CHEZMOI_DEST_DIR 'install.log'), "mise $args`n")
    $global:LASTEXITCODE = 0
}
function pwsh {
    [IO.File]::AppendAllText((Join-Path $env:CHEZMOI_DEST_DIR 'install.log'), "pwsh $args`n")
    $global:LASTEXITCODE = [int]$env:VP_EXIT
}
function vp {
    [IO.File]::AppendAllText((Join-Path $env:CHEZMOI_DEST_DIR 'install.log'), "vp $args`n")
    $global:LASTEXITCODE = [int]$env:VP_EXIT
}
$env:LOCALAPPDATA = $env:CHEZMOI_DEST_DIR

'@
    foreach ($hook in '20-install-winget', '30-install-mise', '35-install-vp') {
        $path = Join-Path $source ".chezmoiscripts/run_onchange_after_$hook.ps1.tmpl"
        [IO.File]::WriteAllText($path, $mock + [IO.File]::ReadAllText($path))
    }
    $log = Join-Path $destination 'install.log'

    $env:WINGET_EXIT = 37
    $output = Invoke-Chezmoi apply
    Assert ($LASTEXITCODE -ne 0 -and $output.Contains('exit 37')) "WinGet failure was not reported: $output"
    [IO.File]::Delete($log)
    $env:WINGET_EXIT = -1978335135 # Already installed.

    $output = Invoke-Chezmoi apply
    Assert ($LASTEXITCODE -eq 0) "Apply failed: $output"
    [string[]]$names = $tools.Keys
    [Array]::Sort($names, [StringComparer]::Ordinal)
    $expected = foreach ($tool in $names | Where-Object { $tools[$_].Contains('winget') }) {
        $settings = $tools[$tool]
        $call = "install --id $($settings.winget) --exact --source $($settings['source'] ?? 'winget') --no-upgrade"
        if ($settings.Contains('version')) { $call += " --version $($settings.version)" }
        if ($settings.Contains('override')) { $call += " --override $($settings.override)" }
        "$call --accept-package-agreements --accept-source-agreements --disable-interactivity"
        if ($settings.Contains('version')) {
            "pin add --id $($settings.winget) --exact --version $($settings.version) --force --accept-source-agreements --disable-interactivity"
        }
    }
    $calls = [IO.File]::ReadAllLines($log)
    $expected = @($expected) + 'mise install' + 'pwsh -NoProfile -Command irm https://vite.plus/ps1 | iex' + 'vp env off'
    Assert (($expected -join "`n") -ceq ($calls -join "`n")) "Install calls changed: $($calls -join "`n")"
    $output = Invoke-Chezmoi apply
    Assert ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllLines($log).Count -eq $calls.Count) "Unchanged tools ran the installers again: $output"

    $env:WINGET_EXIT = -1978334967 # Reboot required.
    [IO.File]::WriteAllText((Join-Path $data 'test-package.toml'), "[tools.test-package]`nwinget = `"Test.Package`"`n")
    $output = Invoke-Chezmoi apply
    $rerun = @([IO.File]::ReadAllLines($log) | Select-Object -Skip $calls.Count)
    Assert ($LASTEXITCODE -eq 0 -and $output.Contains('Reboot to finish installing') -and $rerun.Count -eq @($calls -cmatch '^(install|pin) ').Count + 1 -and
        @($rerun -match '^install --id Test\.Package ').Count -eq 1 -and $rerun -notcontains 'mise install') "A new package did not rerun WinGet alone: $output"
    $env:WINGET_EXIT = -1978335135
    $count = [IO.File]::ReadAllLines($log).Count
    [IO.File]::WriteAllText((Join-Path $data 'test-runtime.toml'), "[tools.test-runtime]`nmise = `"1`"`n")
    $output = Invoke-Chezmoi apply
    Assert ($LASTEXITCODE -eq 0 -and "$([IO.File]::ReadAllLines($log) | Select-Object -Skip $count)" -ceq 'mise install') "A new mise tool did not rerun mise alone: $output"
    [IO.File]::Delete((Join-Path $data 'test-package.toml'))
    [IO.File]::Delete((Join-Path $data 'test-runtime.toml'))
    $output = Invoke-Chezmoi apply
    Assert ($LASTEXITCODE -eq 0) "Apply after removing test tools failed: $output"

    $vpScript = Expand-Script 35-install-vp
    $env:CHEZMOI_DEST_DIR = $destination
    $env:VP_EXIT = 38
    $count = [IO.File]::ReadAllLines($log).Count
    $output = (& pwsh -NoProfile -File $vpScript 2>&1) -join "`n"
    Assert ($LASTEXITCODE -ne 0 -and $output.Contains('installer failed (exit 38)') -and
        "$([IO.File]::ReadAllLines($log) | Select-Object -Skip $count)" -ceq 'pwsh -NoProfile -Command irm https://vite.plus/ps1 | iex') "Vite+ installer failure was not reported: $output"
    $null = New-Item -ItemType File -Force (Join-Path $destination 'vite-plus/bin/vp.exe')
    $count = [IO.File]::ReadAllLines($log).Count
    $output = (& pwsh -NoProfile -File $vpScript 2>&1) -join "`n"
    Assert ($LASTEXITCODE -ne 0 -and $output.Contains('vp env off failed (exit 38)') -and
        "$([IO.File]::ReadAllLines($log) | Select-Object -Skip $count)" -ceq 'vp env off') "An installed Vite+ was reinstalled or its failure not reported: $output"
    $env:VP_EXIT = 0

    $mise = [IO.File]::ReadAllText((Join-Path $destination '.config/mise/config.toml'))
    $entries = foreach ($tool in $names | Where-Object { $tools[$_].Contains('mise') }) {
        "`"$($tools[$tool]['mise_name'] ?? $tool)`" = `"$($tools[$tool].mise)`""
    }
    Assert ($mise -ceq "[tools]`n$($entries -join "`n")`n`n[settings]`nnpm.package_manager = `"npm`"`n") "mise configuration is wrong: $mise"
    Assert ((& git config --file (Join-Path $destination '.gitconfig') --get user.name) -ceq $name) 'Git name was not quoted correctly.'

    $claudeSettings = Join-Path $destination '.claude/settings.json'
    Assert (Test-Path -LiteralPath $claudeSettings) 'Claude Code settings were not created.'
    [IO.File]::WriteAllText($claudeSettings, '{}')
    $output = Invoke-Chezmoi apply
    Assert ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($claudeSettings) -ceq '{}') "Claude Code settings were replaced: $output"

    $profile = Join-Path $destination 'Documents/PowerShell/profile.ps1'
    $agent = & pwsh -NoProfile -Command ". '$($profile.Replace("'", "''"))'; [bool](Get-Command update -ErrorAction Ignore)"
    Assert ($LASTEXITCODE -eq 0 -and $agent -ceq 'False') 'The profile set up an agent shell.'
    $errors = $null
    $statements = [Management.Automation.Language.Parser]::ParseFile($profile, [ref]$null, [ref]$errors).EndBlock.Statements
    Assert ($errors.Count -eq 0 -and $statements[0] -is [Management.Automation.Language.IfStatementAst] -and
        $statements[0].Clauses[0].Item2.Extent.Text -match '^\{\s*return\s*\}$') "The profile does not parse or start with the agent guard: $errors"
    $human = @($statements | Select-Object -Skip 1).Extent.Text -join "`n"
    foreach ($settings in $tools.Values) {
        foreach ($snippet in $settings['human'], $settings['upgrade'] | Where-Object { $_ }) {
            Assert ($human.Contains($snippet.Trim())) "The profile misses: $snippet"
        }
    }

    # The Documents guard runs only when applying to the real home; another home stands in for a redirected Documents.
    $profileTemplate = Join-Path $source 'Documents/PowerShell/profile.ps1.tmpl'
    $output = Invoke-Chezmoi execute-template --override-data (@{ chezmoi = @{ destDir = $HOME; homeDir = $HOME } } | ConvertTo-Json -Compress) --file $profileTemplate
    Assert ($LASTEXITCODE -eq 0) "Documents guard rejected an unredirected Documents folder: $output"
    $output = Invoke-Chezmoi execute-template --override-data (@{ chezmoi = @{ destDir = $destination; homeDir = $destination } } | ConvertTo-Json -Compress) --file $profileTemplate
    Assert ($LASTEXITCODE -ne 0 -and $output.Contains('Documents is redirected to')) 'Documents guard accepted a redirected Documents folder.'

    # Agents act on the docs literally, so their links must resolve.
    foreach ($document in (Get-ChildItem -LiteralPath $repository, (Join-Path $repository 'docs') -Filter *.md).FullName) {
        foreach ($link in [regex]::Matches([IO.File]::ReadAllText($document), '\]\((?!https?://)([^)#]*)(?:#([^)]*))?\)')) {
            $target = if ($link.Groups[1].Value) { Join-Path (Split-Path $document) $link.Groups[1].Value } else { $document }
            Assert (Test-Path -LiteralPath $target) "$document has a broken link: $($link.Value)."
            if ($link.Groups[2].Success) {
                $anchors = [regex]::Matches([IO.File]::ReadAllText($target), '(?m)^#+ (.+)$') |
                    ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() -replace '[^a-z0-9 -]' -replace ' ', '-' }
                Assert ($anchors -ccontains $link.Groups[2].Value) "$document has a broken anchor: $($link.Value)."
            }
        }
    }

    $output = Invoke-Chezmoi verify
    Assert ($LASTEXITCODE -eq 0) "Target verification failed: $output"

    $environmentScript = Expand-Script 10-environment
    $settingsScript = Expand-Script 40-settings
    $settingsTemplate = [IO.File]::ReadAllText((Join-Path $source '.chezmoiscripts/run_onchange_after_40-settings.ps1.tmpl'))
    foreach ($tool in $tools.Keys | Where-Object { $tools[$_].Contains('startup') -and !$tools[$_].Contains('startup_entry') }) {
        Assert ($settingsTemplate.Contains(".tools.$tool ")) "$tool.toml sets startup without startup_entry, and the settings script does not handle it."
    }
    # The other value of each switch.
    $flippedScript = Expand-Script 40-settings '{"chezmoi":{"destDir":"/","homeDir":"/"},"windows":{"sleep_minutes":0,"display_off_minutes":0,"dark_mode":false,"ctrl_space_ime":false},"tools":{"powertoys":{"startup":"off"}}}'
    $flipped = [IO.File]::ReadAllText($flippedScript)
    Assert ($flipped.Contains('$light = 1') -and $flipped.Contains("'standby-timeout' = 0") -and
        !$flipped.Contains('KeyAssignmentCtrlSpace') -and $flipped.Contains('Unregister-ScheduledTask')) "The settings script ignores windows.toml or powertoys.toml: $flipped"
    # They change the real user and machine.
    if ($env:GITHUB_ACTIONS -ne 'true') {
        Write-Output 'Passed; only CI runs the environment and settings scripts.'
        return
    }

    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $original = "$($key.GetValue('Path', '', 'DoNotExpandEnvironmentNames'))"
        $key.SetValue('Path', "$original;$env:LOCALAPPDATA\mise\shims;$env:LOCALAPPDATA\vite-plus\bin", 'ExpandString')
        foreach ($run in 1, 2) {
            & pwsh -NoProfile -File $environmentScript
            Assert ($LASTEXITCODE -eq 0) 'Environment script failed.'
        }
        Assert ($null -eq $key.GetValue('DOTFILES_RELOAD')) 'The environment script left a variable behind.'
        Assert ($key.GetValueKind('Path') -eq 'ExpandString' -and
            $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq ((@('%LOCALAPPDATA%\mise\shims', '%LOCALAPPDATA%\vite-plus\bin') +($original -split ';' -ne '')) -join ';')) 'User PATH is wrong.'
        Assert ($key.GetValue('VP_ENV_FORBIDDEN') -ceq '1' -and $key.GetValue('VP_SELF_SETUP_NO_MODIFY_PATH') -ceq '1') 'Vite+ variables are not set.'
    } finally {
        $key.Dispose()
    }

    # Stand-ins for an installed PowerToys that has startup turned off.
    $powerToys = "$env:LOCALAPPDATA\PowerToys\PowerToys.exe"
    $powerToysSettings = "$env:LOCALAPPDATA\Microsoft\PowerToys\settings.json"
    foreach ($file in $powerToys, $powerToysSettings) {
        $null = New-Item -ItemType Directory -Force (Split-Path $file)
    }
    [IO.File]::WriteAllText($powerToys, '')
    [IO.File]::WriteAllText($powerToysSettings, '{"startup":false,"theme":"dark"}')
    foreach ($run in 1, 2) {
        & pwsh -NoProfile -File $settingsScript
        Assert ($LASTEXITCODE -eq 0) 'Settings script failed.'
    }
    foreach ($timeout in @{ 'SUB_SLEEP STANDBYIDLE' = $windows.sleep_minutes; 'SUB_VIDEO VIDEOIDLE' = $windows.display_off_minutes }.GetEnumerator()) {
        $query = (& powercfg.exe /query SCHEME_CURRENT @($timeout.Key -split ' ')) -join "`n"
        Assert (([regex]::Matches($query, ": 0x$('{0:x8}' -f ($timeout.Value * 60))")).Count -eq 2) "$($timeout.Key) is not $($timeout.Value) minutes: $query"
    }
    $theme = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    Assert ($theme.AppsUseLightTheme -eq [int]!$windows.dark_mode -and $theme.SystemUsesLightTheme -eq [int]!$windows.dark_mode) 'The theme was not set.'
    if ($windows.ctrl_space_ime) {
        $ime = Get-ItemProperty 'HKCU:\Software\Microsoft\IME\15.0\IMEJP\MSIME'
        Assert ($ime.IsKeyAssignmentEnabled -eq 1 -and $ime.KeyAssignmentCtrlSpace -eq 2) 'Ctrl+Space was not assigned to the IME.'
    }
    $approved = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
    foreach ($settings in $tools.Values | Where-Object { $_.Contains('startup_entry') }) {
        $expected = @(if ($settings.startup -eq 'on') { 2 } else { 3 }) + @(0) * 11
        Assert (($approved.($settings.startup_entry) -join ',') -eq ($expected -join ',')) "Startup of $($settings.startup_entry) is not $($settings.startup)."
    }
    $task = Get-ScheduledTask -TaskPath '\PowerToys\' -TaskName "Autorun for $env:USERNAME"
    Assert ($task.Actions.Execute -eq $powerToys -and $task.Triggers.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger') 'PowerToys does not start at sign-in.'
    Assert ([IO.File]::ReadAllText($powerToysSettings) -ceq '{"startup":true,"theme":"dark"}') 'PowerToys startup setting was not turned on alone.'
    & pwsh -NoProfile -File $flippedScript
    Assert ($LASTEXITCODE -eq 0 -and !(Get-ScheduledTask -TaskPath '\PowerToys\' -ErrorAction SilentlyContinue) -and
        [IO.File]::ReadAllText($powerToysSettings) -ceq '{"startup":false,"theme":"dark"}') 'PowerToys still starts at sign-in.'
    Write-Output 'Passed.'
} finally {
    $temporary.Delete($true)
}
