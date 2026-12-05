#Requires -Version 7.5
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repository = Split-Path -Parent $PSScriptRoot
$chezmoi = (Get-Command chezmoi -CommandType Application -TotalCount 1 -ErrorAction Stop).Source

function Assert {
    param([bool]$Condition, [string]$Message)

    if (!$Condition) {
        throw $Message
    }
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
    $options = @('--source', $checkout, '--config', (Join-Path $temporary.FullName 'config.toml'), '--destination', $destination,
        '--persistent-state', (Join-Path $temporary.FullName 'state.boltdb'),
        '--cache', (Join-Path $temporary.FullName 'cache'), '--no-tty', '--no-pager')

    foreach ($empty in 'Git name= ,Git email=test@example.invalid', 'Git name=Test User,Git email= ') {
        $null = & $chezmoi @options init --promptString $empty 2>&1
        Assert ($LASTEXITCODE -ne 0) 'Empty Git identity was accepted.'
    }
    $name = 'Test "User" \ 日本語'
    & $chezmoi @options init --promptString ('"Git name=' + $name.Replace('"', '""') + '",Git email=test@example.invalid')
    Assert ($LASTEXITCODE -eq 0) 'chezmoi init failed.'

    # Each tool file holds one tool named after the file, with known settings only.
    $data = Join-Path $source '.chezmoidata'
    Assert (!(Get-ChildItem -LiteralPath $data -Directory)) 'Tool files must not be nested.'
    $names = (Get-ChildItem -LiteralPath $data -File).Name
    $files = & $chezmoi @options execute-template ('{{ $files := dict }}' + (($names | ForEach-Object {
        "{{ `$_ := set `$files `"$_`" (include `".chezmoidata/$_`" | fromToml) }}" }) -join '') + '{{ $files | toJson }}') |
        ConvertFrom-Json -AsHashtable
    Assert ($LASTEXITCODE -eq 0 -and $files.Count -eq $names.Count -and $files.Count -gt 0) 'Tool files could not be read.'
    # windows.toml holds the Windows settings, each of a fixed type; every other file is a tool file.
    $windowsTypes = [ordered]@{ sleep_minutes = [long]; display_off_minutes = [long]; dark_mode = [bool]; ctrl_space_ime = [bool] }
    Assert ($files.Contains('windows.toml') -and ($files['windows.toml'].Keys -join ',') -ceq 'windows') 'windows.toml must define only windows.'
    $windows = $files['windows.toml'].windows
    $files.Remove('windows.toml')
    Assert ((@($windows.Keys | Sort-Object) -join ',') -ceq (@($windowsTypes.Keys | Sort-Object) -join ',')) "windows.toml must set exactly: $($windowsTypes.Keys -join ', ')."
    foreach ($type in $windowsTypes.GetEnumerator()) {
        Assert ($windows[$type.Key] -is $type.Value -and ($type.Value -ne [long] -or $windows[$type.Key] -ge 0)) "windows.toml has a malformed $($type.Key)."
    }
    $tools = @{}
    $settingNames = 'winget', 'source', 'version', 'override', 'mise', 'mise_name', 'human', 'upgrade', 'startup', 'startup_entry'
    foreach ($file in $files.GetEnumerator()) {
        $tool = $file.Key -replace '\.toml$'
        Assert ($file.Key -ceq "$tool.toml" -and $tool -cmatch '^[a-z0-9]+(-[a-z0-9]+)*$') "$($file.Key) is not a lowercase .toml name."
        Assert (($file.Value.Keys -join ',') -ceq 'tools' -and ($file.Value.tools.Keys -join ',') -ceq $tool) "$($file.Key) must define only tools.$tool."
        $settings = $file.Value.tools[$tool]
        foreach ($setting in $settings.GetEnumerator()) {
            Assert ($setting.Key -cin $settingNames -and $setting.Value -is [string] -and $setting.Value) "$($file.Key) has an unknown or malformed setting: $($setting.Key)."
        }
        Assert ($settings.Contains('winget') -or $settings.Contains('mise')) "$($file.Key) installs nothing."
        Assert (!$settings.Contains('source') -or $settings.source -in 'winget', 'msstore') "$($file.Key) has an unknown source."
        Assert (!$settings.Contains('mise_name') -or $settings.Contains('mise')) "$($file.Key) names a mise tool without a version."
        Assert (!($settings.Contains('version') -or $settings.Contains('override') -or $settings.Contains('source')) -or $settings.Contains('winget')) "$($file.Key) sets WinGet options without a package."
        Assert (!$settings.Contains('startup') -or $settings.startup -cin 'on', 'off') "$($file.Key) sets startup to neither on nor off."
        Assert (!$settings.Contains('startup_entry') -or $settings.Contains('startup')) "$($file.Key) names a startup entry without startup."
        $tools[$tool] = $settings
    }

    # Replace WinGet and mise in the copied hook; record each call, fail on demand and report installed packages.
    $hook = Join-Path $source '.chezmoiscripts/run_onchange_after_install.ps1.tmpl'
    $mock = @'
function winget.exe {
    if (![IO.File]::Exists((Join-Path $env:CHEZMOI_DEST_DIR '.gitconfig'))) {
        throw 'Installer ran before configuration.'
    }
    [IO.File]::AppendAllText((Join-Path $env:CHEZMOI_DEST_DIR 'install.log'), "$args`n")
    $global:LASTEXITCODE = if ([IO.File]::Exists((Join-Path $env:CHEZMOI_DEST_DIR 'fail'))) { 37 }
        elseif ($args[0] -ne 'install') { 0 }
        elseif ([IO.File]::Exists((Join-Path $env:CHEZMOI_DEST_DIR 'reboot'))) { -1978334967 } else { -1978335135 }
}
function mise {
    [IO.File]::AppendAllText((Join-Path $env:CHEZMOI_DEST_DIR 'install.log'), "mise $args`n")
    $global:LASTEXITCODE = 0
}

'@
    [IO.File]::WriteAllText($hook, $mock + [IO.File]::ReadAllText($hook))
    $log = Join-Path $destination 'install.log'
    $profile = Join-Path $destination 'Documents/PowerShell/profile.ps1'

    [IO.File]::WriteAllText((Join-Path $destination 'fail'), '')
    $output = (& $chezmoi @options apply 2>&1) -join "`n"
    Assert ($LASTEXITCODE -ne 0 -and $output.Contains('exit 37')) "WinGet failure was not reported: $output"
    [IO.File]::Delete((Join-Path $destination 'fail'))
    [IO.File]::Delete($log)

    & $chezmoi @options apply
    Assert ($LASTEXITCODE -eq 0) 'Apply failed.'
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
    $expected = @($expected) + 'mise install'
    $calls = [IO.File]::ReadAllLines($log)
    Assert (($expected -join "`n") -ceq ($calls -join "`n")) "Install calls changed: $($calls -join "`n")"
    & $chezmoi @options apply
    Assert ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllLines($log).Count -eq $calls.Count) 'Unchanged tools ran the installers again.'
    # A new package reruns every installer, and a pending reboot does not stop them.
    [IO.File]::WriteAllText((Join-Path $destination 'reboot'), '')
    [IO.File]::WriteAllText((Join-Path $data 'test-package.toml'), "[tools.test-package]`nwinget = `"Test.Package`"`n")
    $output = (& $chezmoi @options apply 2>&1) -join "`n"
    $rerun = [IO.File]::ReadAllLines($log) | Select-Object -Skip $calls.Count
    Assert ($LASTEXITCODE -eq 0 -and $output.Contains('Reboot to finish installing') -and $rerun.Count -eq $calls.Count + 1 -and
        ($rerun -match '^install --id Test\.Package ').Count -eq 1) "A new package did not rerun the installers: $output"
    [IO.File]::Delete((Join-Path $destination 'reboot'))
    $count = [IO.File]::ReadAllLines($log).Count
    [IO.File]::WriteAllText((Join-Path $data 'test-runtime.toml'), "[tools.test-runtime]`nmise = `"1`"`n")
    & $chezmoi @options apply
    Assert ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllLines($log).Count -gt $count) 'A new mise tool did not rerun mise.'
    [IO.File]::Delete((Join-Path $data 'test-package.toml'))
    [IO.File]::Delete((Join-Path $data 'test-runtime.toml'))
    & $chezmoi @options apply
    Assert ($LASTEXITCODE -eq 0) 'Apply after removing test tools failed.'

    $mise = [IO.File]::ReadAllText((Join-Path $destination '.config/mise/config.toml'))
    $entries = foreach ($tool in $names | Where-Object { $tools[$_].Contains('mise') }) {
        "`"$($tools[$tool]['mise_name'] ?? $tool)`" = `"$($tools[$tool].mise)`""
    }
    Assert ($mise -ceq "[tools]`n$($entries -join "`n")`n") "mise configuration is wrong: $mise"
    Assert ((& git config --file (Join-Path $destination '.gitconfig') --get user.name) -ceq $name) 'Git name was not quoted correctly.'

    # Claude Code writes to its settings, so they are created once and never replaced.
    $claudeSettings = Join-Path $destination '.claude/settings.json'
    Assert (Test-Path -LiteralPath $claudeSettings) 'Claude Code settings were not created.'
    [IO.File]::WriteAllText($claudeSettings, '{}')
    & $chezmoi @options apply
    Assert ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($claudeSettings) -ceq '{}') 'Claude Code settings were replaced.'

    # Agents get nothing from the profile; people get every human snippet and upgrade command.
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

    # The environment script touches the real user environment, so only a disposable CI runner runs it.
    $environmentScript = Join-Path $temporary.FullName 'environment.ps1'
    & $chezmoi @options execute-template --override-data '{"chezmoi":{"destDir":"/","homeDir":"/"}}' `
        --file (Join-Path $source '.chezmoiscripts/run_onchange_after_environment.ps1.tmpl') > $environmentScript
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($environmentScript, [ref]$null, [ref]$errors)
    Assert ($errors.Count -eq 0) "Environment script does not parse: $errors"
    if ($env:GITHUB_ACTIONS -eq 'true') {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
        try {
            $original = "$($key.GetValue('Path', '', 'DoNotExpandEnvironmentNames'))"
            $key.SetValue('Path', "$original;$env:LOCALAPPDATA\mise\shims", 'ExpandString')
            foreach ($run in 1, 2) {
                & pwsh -NoProfile -File $environmentScript
                Assert ($LASTEXITCODE -eq 0) 'Environment script failed.'
            }
            Assert ($null -eq $key.GetValue('DOTFILES_RELOAD')) 'The environment script left a variable behind.'
            Assert ($key.GetValueKind('Path') -eq 'ExpandString' -and
                $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq ((@('%LOCALAPPDATA%\mise\shims') + ($original -split ';' -ne '')) -join ';')) 'User PATH is wrong.'
        } finally {
            $key.Dispose()
        }
    } else {
        Write-Output 'Skipped running the environment script outside CI.'
    }

    # The settings script changes the real machine, so only a disposable CI runner runs it.
    $settingsScript = Join-Path $temporary.FullName 'settings.ps1'
    & $chezmoi @options execute-template --override-data '{"chezmoi":{"destDir":"/","homeDir":"/"}}' `
        --file (Join-Path $source '.chezmoiscripts/run_onchange_after_settings.ps1.tmpl') > $settingsScript
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($settingsScript, [ref]$null, [ref]$errors)
    Assert ($errors.Count -eq 0) "Settings script does not parse: $errors"
    # A tool without a Run entry starts some other way, which the settings script handles by name.
    $settingsTemplate = [IO.File]::ReadAllText((Join-Path $source '.chezmoiscripts/run_onchange_after_settings.ps1.tmpl'))
    foreach ($tool in $tools.Keys | Where-Object { $tools[$_].Contains('startup') -and !$tools[$_].Contains('startup_entry') }) {
        Assert ($settingsTemplate.Contains(".tools.$tool ")) "$tool.toml sets startup without startup_entry, and the settings script does not handle it."
    }
    # The other value of each switch: light theme, the IME's Ctrl+Space left alone, and PowerToys off at sign-in.
    $flipped = (& $chezmoi @options execute-template --file (Join-Path $source '.chezmoiscripts/run_onchange_after_settings.ps1.tmpl') `
        --override-data '{"chezmoi":{"destDir":"/","homeDir":"/"},"windows":{"sleep_minutes":0,"display_off_minutes":0,"dark_mode":false,"ctrl_space_ime":false},"tools":{"powertoys":{"startup":"off"}}}') -join "`n"
    Assert ($LASTEXITCODE -eq 0 -and $flipped.Contains('$light = 1') -and $flipped.Contains("'standby-timeout' = 0") -and
        !$flipped.Contains('KeyAssignmentCtrlSpace') -and $flipped.Contains('Unregister-ScheduledTask')) "The settings script ignores windows.toml or powertoys.toml: $flipped"
    if ($env:GITHUB_ACTIONS -eq 'true') {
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
        $flippedScript = Join-Path $temporary.FullName 'flipped.ps1'
        [IO.File]::WriteAllText($flippedScript, $flipped)
        & pwsh -NoProfile -File $flippedScript
        Assert ($LASTEXITCODE -eq 0 -and !(Get-ScheduledTask -TaskPath '\PowerToys\' -ErrorAction SilentlyContinue) -and
            [IO.File]::ReadAllText($powerToysSettings) -ceq '{"startup":false,"theme":"dark"}') 'PowerToys still starts at sign-in.'
    } else {
        Write-Output 'Skipped running the settings script outside CI.'
    }

    # The Documents guard runs only when applying to the real home; another home stands in for a redirected Documents.
    $profileTemplate = Join-Path $source 'Documents/PowerShell/profile.ps1.tmpl'
    foreach ($home_ in $HOME, $destination) {
        $override = @{ chezmoi = @{ destDir = $home_; homeDir = $home_ } } | ConvertTo-Json -Compress
        $output = (& $chezmoi @options execute-template --override-data $override --file $profileTemplate 2>&1) -join "`n"
        if ($home_ -eq $HOME) {
            Assert ($LASTEXITCODE -eq 0) "Documents guard rejected an unredirected Documents folder: $output"
        } else {
            Assert ($LASTEXITCODE -ne 0 -and $output.Contains('Documents is redirected to')) 'Documents guard accepted a redirected Documents folder.'
        }
    }

    # Agents act on the docs literally, so their links and settings must match the repository.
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
    $readme = [IO.File]::ReadAllText((Join-Path $repository 'README.md'))
    foreach ($section in @{ 'Tool settings' = $settingNames; 'Windows settings' = $windowsTypes.Keys }.GetEnumerator()) {
        $documented = [regex]::Matches([regex]::Match($readme, "(?ms)^## $($section.Key)$.*?^## ").Value, '(?m)^\| `([a-z_]+)` \|') |
            ForEach-Object { $_.Groups[1].Value }
        Assert (($documented -join ',') -ceq (@($section.Value) -join ',')) "README's $($section.Key.ToLower()) differ from the test: $($documented -join ',')."
    }

    & $chezmoi @options verify
    Assert ($LASTEXITCODE -eq 0) 'Target verification failed.'
    Write-Output 'Windows: identity, tool files, installs, reruns, mise, Claude Code settings, profile, environment, settings, Documents guard and docs passed.'
} finally {
    $temporary.Delete($true)
}
