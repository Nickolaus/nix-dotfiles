<#
.SYNOPSIS
    Regression tests for modules/windows. Dependency-free; run on both shells before committing:
        powershell.exe -NoProfile -ExecutionPolicy Bypass -File modules\windows\tests\Invoke-WindowsTests.ps1
        pwsh -NoProfile -File modules\windows\tests\Invoke-WindowsTests.ps1
.DESCRIPTION
    Works on temporary copies of the modules and a test host config, a temporary state folder and a
    throwaway key under HKCU:\Software\nix-dotfiles-test-*. The AI deployer runs against a temporary
    profile root and bundle (NIX_DOTFILES_WINDOWS_AI_HOME / _AI_BUNDLE) and a fake claude CLI
    compiled into the temporary folder (NIX_DOTFILES_WINDOWS_AI_CLAUDE). Never touches the installed
    copy, the scheduled task, the Start menu, the real profile, Claude Code's MCP servers or real
    settings. Exit code = number of failed assertions.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$script:passed = 0
$script:failed = 0
function Assert-That([string]$Name, [bool]$Condition, $Detail) {
    if ($Condition) { $script:passed++ } else { $script:failed++; Write-Host "FAIL $Name -> $Detail" -ForegroundColor Red }
}
function ConvertFrom-TestJson([string]$Text) { $Text | ConvertFrom-Json }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("nix-dotfiles-test-" + [guid]::NewGuid().ToString('N'))
$regKey = "HKCU:\Software\nix-dotfiles-test-$PID"
$savedHost = $env:NIX_DOTFILES_WINDOWS_HOST
$savedState = $env:NIX_DOTFILES_WINDOWS_STATE
$aiEnvNames = 'NIX_DOTFILES_WINDOWS_INSTALL', 'NIX_DOTFILES_WINDOWS_TASK_HOOK', 'NIX_DOTFILES_WINDOWS_UNATTENDED_TIMEOUT', 'NIX_DOTFILES_WINDOWS_AI_HOME', 'NIX_DOTFILES_WINDOWS_AI_BUNDLE', 'NIX_DOTFILES_WINDOWS_AI_CLAUDE', 'NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS', 'FAKE_CLAUDE_DB'
$savedAiEnv = @{}
foreach ($n in $aiEnvNames) { $savedAiEnv[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
    # The AI deployer must never see the real profile, bundle or claude CLI, also in the runner's
    # child processes below: point everything at the temporary folder first.
    $aiHome = Join-Path $tmp 'aihome'
    $aiBundle = Join-Path $tmp 'aibundle'
    $fakeDb = Join-Path $tmp 'fakeclaude'
    $env:NIX_DOTFILES_WINDOWS_AI_HOME = $aiHome
    $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $aiBundle
    $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE = Join-Path $tmp 'fake-claude.exe'
    $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS = "no-such-process-$PID"
    $env:FAKE_CLAUDE_DB = $fakeDb
    # Layout as in the repository: <tmp>\modules\windows, <tmp>\hosts\testhost\windows
    New-Item -ItemType Directory -Path (Join-Path $tmp 'modules'), (Join-Path $tmp 'hosts\testhost') -Force | Out-Null
    robocopy (Join-Path $repoRoot 'modules\windows') (Join-Path $tmp 'modules\windows') /E /XD tests /NFL /NDL /NJH /NJS /NP | Out-Null
    robocopy (Join-Path $repoRoot 'hosts\bender\windows') (Join-Path $tmp 'hosts\testhost\windows') /E /NFL /NDL /NJH /NJS /NP | Out-Null
    $global:LASTEXITCODE = 0
    $mods = Join-Path $tmp 'modules\windows'
    $hostCfg = Join-Path $tmp 'hosts\testhost\windows'
    $env:NIX_DOTFILES_WINDOWS_HOST = 'testhost'
    $env:NIX_DOTFILES_WINDOWS_STATE = Join-Path $tmp 'state'
    Import-Module (Join-Path $mods 'WindowsSetup.psm1') -Force

    # --- Merge-WsObject
    $r = Merge-WsObject (ConvertFrom-TestJson '{"l":["x"]}') (ConvertFrom-TestJson '{"l":["y"]}')
    Assert-That 'merge: one-element arrays append' ((@($r.l) -join ',') -eq 'x,y') (@($r.l) -join ',')
    $r = Merge-WsObject (ConvertFrom-TestJson '{"o":[{"n":1},{"n":2}]}') (ConvertFrom-TestJson '{"o":[{"n":3}]}')
    Assert-That 'merge: object arrays kept' (@($r.o).Count -eq 3) @($r.o).Count
    $r = Merge-WsObject (ConvertFrom-TestJson '{"Keep":["d"]}') (ConvertFrom-TestJson '{"keep":["h"]}')
    Assert-That 'merge: case-insensitive keys' ((@($r.keep) -join ',') -eq 'd,h') (@($r.keep) -join ',')
    $r = Merge-WsObject (ConvertFrom-TestJson '{"l":["a","b"]}') (ConvertFrom-TestJson '{"l":["b","c"]}')
    Assert-That 'merge: scalar dedupe' ((@($r.l) -join ',') -eq 'a,b,c') (@($r.l) -join ',')
    $r = Merge-WsObject (ConvertFrom-TestJson '{"l":["a"],"m":["k"]}') (ConvertFrom-TestJson '{"_replace":["l"],"l":["z"]}')
    Assert-That 'merge: _replace' ((@($r.l) -join ',') -eq 'z' -and (@($r.m) -join ',') -eq 'k' -and $r.PSObject.Properties.Name -notcontains '_replace') ($r | ConvertTo-Json -Compress)
    $r = Merge-WsObject (ConvertFrom-TestJson '{"a":{"x":1,"y":[1]}}') (ConvertFrom-TestJson '{"a":{"y":[2],"z":3}}')
    Assert-That 'merge: nested objects' ($r.a.x -eq 1 -and (@($r.a.y) -join ',') -eq '1,2' -and $r.a.z -eq 3) ($r | ConvertTo-Json -Compress)
    $r = Merge-WsObject (ConvertFrom-TestJson '{"l":[]}') (ConvertFrom-TestJson '{"l":["y"]}')
    Assert-That 'merge: empty + one' ((@($r.l) -join ',') -eq 'y') (@($r.l) -join ',')
    $r = Merge-WsObject (ConvertFrom-TestJson '{"a":["x"]}') (ConvertFrom-TestJson '{"a":"y"}')
    Assert-That 'merge: scalar over array wins' ($r.a -eq 'y') ($r | ConvertTo-Json -Compress)

    # Empty objects are valid config (StrictMode throws on .Properties.Name of an empty object)
    $empty = ConvertFrom-TestJson '{}'
    $r = Merge-WsObject (ConvertFrom-TestJson '{"a":1}') $empty
    Assert-That 'merge: empty host object keeps defaults' ($r.a -eq 1) ($r | ConvertTo-Json -Compress)
    Assert-That 'config: value of an empty object is the default' ((Get-WsConfigValue $empty 'x' 'd') -eq 'd') ''

    # --- Real overlay: one host entry must not drop the defaults
    Set-Content (Join-Path $hostCfg 'startmenu\junk-rules.json') '{"pathPatterns":["\\\\Extras\\\\"]}' -Encoding UTF8
    $jr = Get-WsConfig 'startmenu' 'junk-rules.json'
    Assert-That 'overlay: default pathPattern kept' (@($jr.pathPatterns).Count -eq 2) (@($jr.pathPatterns) -join ' ')
    Assert-That 'overlay: autoFix default' ((@($jr.autoFix) -join ',') -eq 'remove,target') (@($jr.autoFix) -join ',')

    # --- Junk classes
    Import-Module (Join-Path $mods 'startmenu\StartMenu.psm1') -Force
    $sc = { param($n, $t) [pscustomobject]@{ Rel = "X\$n.lnk"; Name = $n; Url = $null; Target = $t } }
    Assert-That 'junk: doc-like app name is class name' ((Get-SmJunkReason (& $sc 'Help Viewer' 'C:\x\viewer.exe') $jr).Class -eq 'name') ''
    Assert-That 'junk: uninstaller is class target' ((Get-SmJunkReason (& $sc 'Remove X' 'C:\x\unins000.exe') $jr).Class -eq 'target') ''
    Assert-That 'junk: uninstaller named like one is class target' ((Get-SmJunkReason (& $sc 'Uninstall X' 'C:\x\unins000.exe') $jr).Class -eq 'target') ''
    Assert-That 'junk: normal app is no junk' ($null -eq (Get-SmJunkReason (& $sc 'Editor' 'C:\x\editor.exe') $jr)) ''

    # --- Shortcut scan: only .lnk/.url (5.1 ignores -Include together with -LiteralPath)
    $scan = Join-Path $tmp 'programs'
    New-Item -ItemType Directory -Path $scan | Out-Null
    Set-Content (Join-Path $scan 'Site.url') "[InternetShortcut]`r`nURL=https://example.com" -Encoding ASCII
    Set-Content (Join-Path $scan 'Help.appref-ms') 'x' -Encoding ASCII
    $found = @(Get-SmShortcut -Roots ([ordered]@{ User = $scan }))
    Assert-That 'shortcuts: other files ignored' ($found.Count -eq 1 -and $found[0].Rel -eq 'Site.url') (@($found | ForEach-Object Rel) -join ',')

    # --- Quarantine: Programs folder, pins and admin state replaced by test doubles inside the module
    $sm = Get-Module StartMenu
    & $sm { param($Root)
        $script:testRoot = $Root; $script:testPins = @()
        function script:Get-SmRoots { [ordered]@{ User = (Join-Path $script:testRoot 'user'); All = (Join-Path $script:testRoot 'all') } }
        function script:Get-SmPinnedList { $script:testPins }
        function script:Test-WsIsAdmin { $false }
    } (Join-Path $tmp 'quarantine-test')
    $userDir = Join-Path $tmp 'quarantine-test\user'
    $allDir = Join-Path $tmp 'quarantine-test\all'
    New-Item -ItemType Directory -Path $userDir, $allDir -Force | Out-Null
    $link = { param($Path, $Id) Set-Content $Path "[InternetShortcut]`r`nURL=https://example.com/$Id" -Encoding ASCII }
    & $link (Join-Path $userDir 'Pinned.url') 1
    & $link (Join-Path $userDir 'Loose.url') 1
    & $link (Join-Path $allDir 'Shared.url') 1
    & $sm { param($Pin) $script:testPins = @($Pin) } (Join-Path $userDir 'Pinned.url')
    $levels = { param($Rows) (@($Rows | Sort-Object Rel | ForEach-Object { "$($_.Rel)=$($_.Action)" }) -join ';') }
    $dry = & $levels @(Invoke-SmJunk)
    Assert-That 'junk: dry run classifies pinned and all-users' ($dry -eq 'Loose.url=found;Pinned.url=skipped (pinned);Shared.url=skipped (needs admin)') $dry
    $done = & $levels @(Invoke-SmJunk -Apply)
    Assert-That 'junk: -Apply moves only the loose shortcut' ($done -eq 'Loose.url=quarantined;Pinned.url=skipped (pinned);Shared.url=skipped (needs admin)' -and (Test-Path (Join-Path $userDir 'Pinned.url')) -and -not (Test-Path (Join-Path $userDir 'Loose.url'))) $done
    Start-Sleep -Milliseconds 1100
    & $link (Join-Path $userDir 'Loose.url') 2
    $null = Invoke-SmJunk -Apply
    $kept = @(Get-ChildItem (Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'quarantine') -Recurse -File)
    Assert-That 'junk: second quarantine keeps the first copy' ($kept.Count -eq 2) $kept.Count
    & $link (Join-Path $userDir 'A.url') 1
    & $link (Join-Path $userDir 'B.url') 1
    & $sm { function script:Move-Item { param($LiteralPath, $Destination)
            if ($LiteralPath -like '*A.url') { throw 'denied' }
            Microsoft.PowerShell.Management\Move-Item -LiteralPath $LiteralPath -Destination $Destination } }
    $part = & $levels @(Invoke-SmJunk -Apply)
    Assert-That 'junk: failed move is reported, others continue' ($part -like 'A.url=failed: denied;B.url=quarantined;*') $part
    Import-Module (Join-Path $mods 'startmenu\StartMenu.psm1') -Force

    # --- Export-StartLayout runs in a child process with a deadline (the command is a test double)
    $sm = Get-Module StartMenu
    & $sm { $script:StartLayoutCommand = 'Set-Content -LiteralPath $args[0] -Encoding UTF8 -Value ''{"pinnedList":[{"desktopAppLink":"%APPDATA%\\x.lnk"},{"packagedAppId":"A_b!App"}]}''' }
    $pl = @(Get-SmPinnedList)
    Assert-That 'start layout: pins are read through the child process' (($pl -join ',') -eq '%APPDATA%\x.lnk,A_b!App') ($pl -join ',')
    & $sm { $script:StartLayoutCommand = 'throw "layout broken"' }
    $msg = ''; try { $null = Get-SmPinnedList } catch { $msg = "$_" }
    Assert-That 'start layout: a failing export names its error' ($msg -like '*Export-StartLayout failed*layout broken*' -and $msg -notlike '*CLIXML*') $msg
    & $sm { $script:StartLayoutCommand = 'Write-Error "Element not found"' }
    $msg = ''; try { $null = Get-SmPinnedList } catch { $msg = "$_" }
    Assert-That 'start layout: a non-terminating export error is named too' ($msg -like '*exit code 1*Element not found*' -and $msg -notlike '*CLIXML*') $msg
    & $sm { $script:StartLayoutCommand = 'Start-Sleep -Seconds 60'; $script:StartLayoutTimeoutSec = 2 }
    $sw = [Diagnostics.Stopwatch]::StartNew(); $msg = ''
    try { $null = Get-SmPinnedList } catch { $msg = "$_" }
    $sw.Stop()
    Assert-That 'start layout: a hung export is killed after the timeout' ($msg -like '*timed out after 2 s*restart StartMenuExperienceHost*' -and $sw.Elapsed.TotalSeconds -lt 15) "$msg ($([int]$sw.Elapsed.TotalSeconds) s)"
    $h = @(Get-StartMenuHealth)
    $lv = @($h | Where-Object { $_.Check -in 'start-layout', 'junk', 'junk-pinned', 'pinned-links', 'pins' } | ForEach-Object { "$($_.Check)=$($_.Level)" }) -join ','
    Assert-That 'start layout: a hung export is one FAIL, junk and pin checks are skipped' ($lv -eq 'start-layout=FAIL,junk=SKIP,junk-pinned=SKIP,pinned-links=SKIP,pins=SKIP' -and "$(@($h | Where-Object Check -eq 'start-layout')[0].Items)" -like '*timed out*') $lv
    Import-Module (Join-Path $mods 'startmenu\StartMenu.psm1') -Force

    # --- The pins are read before the categories fix, which restarts the Start menu host
    $sm = Get-Module StartMenu
    & $sm { $script:callOrder = [Collections.Generic.List[string]]::new()
        function script:Get-SmPinnedList { $script:callOrder.Add('pins'); throw 'layout broken' }
        function script:Invoke-SmCategories { $script:callOrder.Add('categories') } }
    $null = @(Get-StartMenuHealth)
    $order = (& $sm { $script:callOrder }) -join ','
    Assert-That 'start layout: pins are read once, before the categories fix' ($order -eq 'pins,categories') $order
    Import-Module (Join-Path $mods 'startmenu\StartMenu.psm1') -Force

    # --- Category rule overlap (uses a real visible app name)
    $app = @(Get-SmVisibleApps | Select-Object -First 1)
    if ($app.Count) {
        $rules = [ordered]@{ Games = @($app[0].Name); Creativity = @($app[0].Name) }
        $rules | ConvertTo-Json | Set-Content (Join-Path $hostCfg 'startmenu\category-rules.json') -Encoding UTF8
        $ov = @(Get-SmRuleOverlaps)
        Assert-That 'categories: overlap detected as object' ($ov.Count -eq 1 -and $ov[0].Name -eq $app[0].Name -and @($ov[0].Categories).Count -eq 2) ($ov | ConvertTo-Json -Compress)
        $d = @(Invoke-SmCategories -ExcludeNames @($app[0].Name))
        Assert-That 'categories: overlapping app excluded' (@($d | Where-Object Name -eq $app[0].Name).Count -eq 0) ''
        # Two patterns of one category matching the same app: one diff entry, not two.
        $curCat = Get-SmCategoryGroup (Get-SmTileCategory $app[0].AppID)
        $other = if ($curCat -eq 'Games') { 'Creativity' } else { 'Games' }
        $prefix = $app[0].Name.Substring(0, [Math]::Min(2, $app[0].Name.Length)) + '*'
        [ordered]@{ $other = @($app[0].Name, $prefix) } | ConvertTo-Json | Set-Content (Join-Path $hostCfg 'startmenu\category-rules.json') -Encoding UTF8
        $d = @(Get-SmCategoryDiff | Where-Object AppID -eq $app[0].AppID)
        Assert-That 'categories: one diff per app and category' ($d.Count -eq 1) $d.Count
    }

    # --- Settings (throwaway registry key)
    New-Item $regKey -Force | Out-Null
    New-ItemProperty $regKey -Name Str -Value 'True' -PropertyType String -Force | Out-Null
    New-ItemProperty $regKey -Name Exp -Value '%SystemRoot%\x' -PropertyType ExpandString -Force | Out-Null
    New-ItemProperty $regKey -Name Max -Value -1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty $regKey -Name Kind -Value '1' -PropertyType String -Force | Out-Null
    $appJson = Join-Path $tmp 'app.json'
    Set-Content $appJson '{"a":{"b":"False","c":[1],"d":32}}' -Encoding UTF8
    $ds = [ordered]@{ settings = @(
            [ordered]@{ description = 'missing reg'; type = 'registry'; key = $regKey; name = 'Missing'; value = 1 },
            [ordered]@{ description = 'string differs'; type = 'registry'; key = $regKey; name = 'Str'; value = 'False'; kind = 'String' },
            [ordered]@{ description = 'expandstring in sync'; type = 'registry'; key = $regKey; name = 'Exp'; value = '%SystemRoot%\x'; kind = 'ExpandString' },
            [ordered]@{ description = 'dword max in sync'; type = 'registry'; key = $regKey; name = 'Max'; value = 4294967295 },
            [ordered]@{ description = 'wrong value kind'; type = 'registry'; key = $regKey; name = 'Kind'; value = 1 },
            [ordered]@{ description = 'invalid dword'; type = 'registry'; key = $regKey; name = 'Bad'; value = -1 },
            [ordered]@{ description = 'no value'; type = 'registry'; key = $regKey; name = 'NoValue' },
            [ordered]@{ description = 'json string vs bool'; type = 'json'; file = $appJson; path = 'a.b'; value = $false },
            [ordered]@{ description = 'json array vs scalar'; type = 'json'; file = $appJson; path = 'a.c'; value = 1 },
            [ordered]@{ description = 'json in sync'; type = 'json'; file = $appJson; path = 'a.d'; value = 32 }) }
    $ds | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $hostCfg 'settings\desired-settings.json') -Encoding UTF8
    Import-Module (Join-Path $mods 'settings\Settings.psm1') -Force
    $s = Get-SettingsHealth
    Assert-That 'settings: 7 drifts incl. invalid declarations, in-sync entries pass' ($s.Level -eq 'FAIL' -and $s.Count -eq 7 -and @($s.Items -like 'invalid dword: invalid declared value*').Count -eq 1) ($s.Items -join ' | ')
    $s = Get-SettingsHealth -Fix
    $v = (Get-ItemProperty $regKey).Missing
    $kindNow = (Get-Item $regKey).GetValueKind('Kind')
    Assert-That 'settings: -Fix creates missing value, fixes kind, 3 registry entries' ($v -eq 1 -and "$kindNow" -eq 'DWord' -and $s.Fixed -eq 3) "value=$v kind=$kindNow fixed=$($s.Fixed)"
    $s = Get-SettingsHealth
    Assert-That 'settings: converged after -Fix (json and invalid entries stay reported)' ($s.Count -eq 4) ($s.Items -join ' | ')

    # --- Modules stop on errors even when the caller's global preference is Continue (interactive runs)
    $savedPreference = $global:ErrorActionPreference
    try {
        $global:ErrorActionPreference = 'Continue'
        Import-Module (Join-Path $mods 'packages\Packages.psm1') -Force
        Import-Module (Join-Path $mods 'ai\Ai.psm1') -Force
        $lax = @('WindowsSetup', 'StartMenu', 'Settings', 'Packages', 'Ai' | Where-Object { (& (Get-Module $_) { $ErrorActionPreference }) -ne 'Stop' })
    } finally { $global:ErrorActionPreference = $savedPreference }
    Assert-That 'modules: stop on errors for any caller' ($lax.Count -eq 0) ($lax -join ',')

    # --- Corrupt install.json falls back to the computer name
    Set-Content (Join-Path (Join-Path $tmp 'modules') 'install.json') '{ truncated' -Encoding UTF8
    $env:NIX_DOTFILES_WINDOWS_HOST = $null
    $hn = Get-WsHostName
    $env:NIX_DOTFILES_WINDOWS_HOST = 'testhost'
    Remove-Item (Join-Path (Join-Path $tmp 'modules') 'install.json')
    Assert-That 'host: corrupt install.json falls back' ($hn -eq $env:COMPUTERNAME.ToLowerInvariant()) $hn

    # --- AI bundle deployer: temporary profile and bundle, fake claude CLI
    Import-Module (Join-Path $mods 'ai\Ai.psm1') -Force
    $aiState = Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'ai\state.json'
    $aiHostJson = Join-Path $hostCfg 'ai\ai.json'
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $storeTime = New-Object DateTime 1970, 1, 1, 0, 0, 1, ([DateTimeKind]::Utc)
    function Set-TestAiPolicy([string]$Json) { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $aiHostJson) | Out-Null; Set-Content $aiHostJson $Json -Encoding UTF8 }
    function Get-TestCheck($Results, [string]$Name) { @($Results | Where-Object Check -eq $Name)[0] }
    function Get-TestQuarantined([string]$Rel) { @(Get-ChildItem -LiteralPath (Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'quarantine') -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like "*\ai\$Rel*" }) }
    function New-TestBundle([System.Collections.IDictionary]$Files, [System.Collections.IDictionary]$Targets, [System.Collections.IDictionary]$Mcp = @{}) {
        # Same layout as home/features/ai/windows-bundle.nix; read-only files, as from the Nix store.
        if (Test-Path -LiteralPath $aiBundle) { Remove-Item -LiteralPath $aiBundle -Recurse -Force }
        foreach ($k in $Files.Keys) {
            $p = Join-Path $aiBundle ('home\' + ($k -replace '/', '\'))
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p) | Out-Null
            [IO.File]::WriteAllText($p, $Files[$k], $utf8)
        }
        foreach ($k in $Mcp.Keys) {
            New-Item -ItemType Directory -Force -Path (Join-Path $aiBundle 'claude\mcp') | Out-Null
            [IO.File]::WriteAllText((Join-Path $aiBundle "claude\mcp\$k.json"), $Mcp[$k], $utf8)
        }
        $m = [ordered]@{ schemaVersion = 1; host = 'testhost'; repoRev = 'abc1234'; targets = $Targets }
        [IO.File]::WriteAllText((Join-Path $aiBundle 'manifest.json'), ($m | ConvertTo-Json -Depth 5), $utf8)
        # Every Nix store file has mtime 1970-01-01T00:00:01Z: equal sizes and times must not hide a change.
        Get-ChildItem -LiteralPath $aiBundle -Recurse -File | ForEach-Object { $_.LastWriteTimeUtc = $storeTime; $_.IsReadOnly = $true }
    }
    $nonAscii = "# Rules`n" + [string][char]0xE9 + " caf" + [char]0xE9 + "`nlast line`n"
    $v1Files = [ordered]@{
        '.claude/CLAUDE.md' = $nonAscii; '.codex/AGENTS.md' = $nonAscii
        '.claude/skills/alpha/SKILL.md' = "---`nname: alpha`n---`n"; '.claude/skills/alpha/ref/a.md' = "ref`n"
        '.claude/skills/orca-cli/SKILL.md' = "bundle orca`n"; '.claude/skills/taken/SKILL.md' = "bundle taken`n"
        '.agents/skills/alpha/SKILL.md' = "---`nname: alpha`n---`n"
    }
    $v1Targets = [ordered]@{
        claude = [ordered]@{ roots = @('.claude/CLAUDE.md', '.claude/skills/alpha', '.claude/skills/orca-cli', '.claude/skills/taken'); mcpServers = @() }
        codex  = [ordered]@{ roots = @('.codex/AGENTS.md', '.agents/skills/alpha'); mcpServers = @() }
    }
    New-TestBundle $v1Files $v1Targets
    # Pre-existing profile: an Orca-style junction, an unmanaged skill, user-owned config files.
    New-Item -ItemType Directory -Force -Path (Join-Path $aiHome '.agents\skills\orca-real'), (Join-Path $aiHome '.claude\skills\taken'), (Join-Path $aiHome '.codex') | Out-Null
    Set-Content (Join-Path $aiHome '.agents\skills\orca-real\SKILL.md') 'orca' -Encoding ASCII
    cmd /c mklink /J (Join-Path $aiHome '.claude\skills\orca-cli') (Join-Path $aiHome '.agents\skills\orca-real') | Out-Null
    Set-Content (Join-Path $aiHome '.claude\skills\taken\SKILL.md') 'mine' -Encoding ASCII
    Set-Content (Join-Path $aiHome '.claude\settings.json') '{"hooks":{}}' -Encoding ASCII
    Set-Content (Join-Path $aiHome '.codex\config.toml') 'model = "x"' -Encoding ASCII
    $userFiles = @('.claude\settings.json', '.codex\config.toml', '.agents\skills\orca-real\SKILL.md', '.claude\skills\taken\SKILL.md')
    $userHash = { @($userFiles | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $aiHome $_)).Hash }) -join ',' }
    $userBefore = & $userHash

    $h = @(Get-AiHealth)
    $files = Get-TestCheck $h 'ai-files'
    Assert-That 'ai: dry run reports missing roots, writes nothing' ($files.Level -eq 'FAIL' -and @($files.Items) -contains '.claude\CLAUDE.md: missing (1 file(s))' -and -not (Test-Path (Join-Path $aiHome '.claude\CLAUDE.md')) -and -not (Test-Path (Split-Path -Parent $aiState))) ($files.Items -join ' | ')
    $col = Get-TestCheck $h 'ai-collision'
    Assert-That 'ai: junction and unmanaged dir are collisions' ($col.Level -eq 'WARN' -and $col.Count -eq 2) ($col.Items -join ' | ')
    Assert-That 'ai: claude mcp off by default' ((Get-TestCheck $h 'ai-claude-mcp').Level -eq 'SKIP') ''

    $h = @(Get-AiHealth -Fix)
    $files = Get-TestCheck $h 'ai-files'
    $claudeMd = Join-Path $aiHome '.claude\CLAUDE.md'
    $same = [Convert]::ToBase64String([IO.File]::ReadAllBytes($claudeMd)) -eq [Convert]::ToBase64String($utf8.GetBytes($nonAscii))
    Assert-That 'ai: -Fix deploys byte-exact (UTF-8, LF, no BOM), writable' ($files.Level -eq 'FIXED' -and $same -and -not (Get-Item $claudeMd).IsReadOnly) "level=$($files.Level) same=$same"
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    $stateBytes = [IO.File]::ReadAllBytes($aiState)
    Assert-That 'ai: state lists the owned roots only, without BOM' (@($st.roots).Count -eq 4 -and @($st.roots) -notcontains '.claude\skills\taken' -and $stateBytes[0] -ne 0xEF) (@($st.roots) -join ',')
    $junction = Get-Item -LiteralPath (Join-Path $aiHome '.claude\skills\orca-cli') -Force
    Assert-That 'ai: junction, unmanaged dir and user files untouched' ("$($junction.LinkType)" -eq 'Junction' -and (& $userHash) -eq $userBefore) "link=$($junction.LinkType)"

    $h = @(Get-AiHealth -Fix)
    $files = Get-TestCheck $h 'ai-files'
    Assert-That 'ai: second -Fix changes nothing' ($files.Level -eq 'PASS' -and $files.Fixed -eq 0) "$($files.Level) fixed=$($files.Fixed)"

    # A temporary file of an interrupted copy is neither drift nor a collision, and -Fix deletes it.
    $leftover = Join-Path $aiHome '.claude\skills\alpha\SKILL.md.nix-dotfiles-tmp'
    [IO.File]::WriteAllText($leftover, 'half', $utf8)
    $h = @(Get-AiHealth)
    $seen = @(@((Get-TestCheck $h 'ai-files').Items) + @((Get-TestCheck $h 'ai-collision').Items) | Where-Object { $_ -like '*nix-dotfiles-tmp*' }).Count
    $null = Get-AiHealth -Fix
    Assert-That 'ai: tmp leftovers are not listed and -Fix deletes them' ($seen -eq 0 -and -not (Test-Path -LiteralPath $leftover) -and (Get-TestCheck $h 'ai-files').Level -eq 'PASS') "seen=$seen"

    # A junction inside an owned directory root is never entered: nothing outside the profile is
    # compared, quarantined or overwritten through it.
    $outside = Join-Path $tmp 'outside'
    New-Item -ItemType Directory -Force -Path $outside | Out-Null
    [IO.File]::WriteAllText((Join-Path $outside 'a.md'), "outside`n", $utf8)
    $refDir = Join-Path $aiHome '.claude\skills\alpha\ref'
    Remove-Item -LiteralPath $refDir -Recurse -Force
    cmd /c mklink /J $refDir $outside | Out-Null
    $h = @(Get-AiHealth -Fix)
    $outsideIntact = [IO.File]::ReadAllText((Join-Path $outside 'a.md')) -eq "outside`n" -and @(Get-ChildItem -LiteralPath $outside -Force).Count -eq 1
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That 'ai: junction inside an owned root is a collision, never entered' ($outsideIntact -and "$((Get-Item -LiteralPath $refDir -Force).LinkType)" -eq 'Junction' -and @(Get-TestQuarantined '.claude\skills\alpha\ref').Count -eq 0 -and @((Get-TestCheck $h 'ai-collision').Items | Where-Object { $_ -like '.claude\skills\alpha\ref\a.md*junction*' }).Count -eq 1 -and @($st.files) -contains '.claude\skills\alpha\ref\a.md') ((Get-TestCheck $h 'ai-collision').Items -join ' | ')
    cmd /c rmdir $refDir | Out-Null
    $null = Get-AiHealth -Fix
    Assert-That 'ai: after the junction is gone -Fix redeploys the file' ((Get-Content (Join-Path $refDir 'a.md') -Raw) -eq "ref`n" -and [IO.File]::ReadAllText((Join-Path $outside 'a.md')) -eq "outside`n") ''

    # A locked file fails its own root only: the other roots are still repaired and state.json
    # keeps every owned root.
    Set-Content $claudeMd 'edited and locked' -Encoding ASCII
    Remove-Item -LiteralPath (Join-Path $aiHome '.codex\AGENTS.md')
    $rootsBefore = @((Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json).roots)
    $lock = [IO.File]::Open($claudeMd, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try { $h = @(Get-AiHealth -Fix) } finally { $lock.Dispose() }
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    $failItems = @((Get-TestCheck $h 'ai-files').Items | Where-Object { $_ -like '.claude\CLAUDE.md: could not be checked or repaired*' })
    Assert-That 'ai: a locked file fails its root, the rest is repaired, state keeps every root' ($failItems.Count -eq 1 -and (Get-TestCheck $h 'ai-files').Level -eq 'FAIL' -and (Test-Path (Join-Path $aiHome '.codex\AGENTS.md')) -and @($st.roots).Count -eq $rootsBefore.Count -and @($st.roots) -contains '.claude\CLAUDE.md' -and @($st.files) -contains '.claude\CLAUDE.md') "items=$((Get-TestCheck $h 'ai-files').Items -join ' | ') roots=$(@($st.roots) -join ',')"
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: after the lock is gone -Fix restores the file' ((Get-TestCheck $h 'ai-files').Level -eq 'FIXED' -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($claudeMd)) -eq [Convert]::ToBase64String($utf8.GetBytes($nonAscii))) ((Get-TestCheck $h 'ai-files').Items -join ' | ')

    # Drift: an edited managed file is restored and the edit kept in quarantine; a file the user
    # added inside a managed directory is reported, never touched.
    $alphaSkill = Join-Path $aiHome '.claude\skills\alpha\SKILL.md'
    Set-Content $alphaSkill 'edited' -Encoding ASCII
    Set-Content (Join-Path $aiHome '.claude\skills\alpha\user.txt') 'note' -Encoding ASCII
    $h = @(Get-AiHealth)
    Assert-That 'ai: drift and unmanaged extra file detected' ((Get-TestCheck $h 'ai-files').Items -contains '.claude\skills\alpha\SKILL.md: differs from the bundle' -and @((Get-TestCheck $h 'ai-collision').Items | Where-Object { $_ -like '*alpha\user.txt*' }).Count -eq 1) ((Get-TestCheck $h 'ai-files').Items -join ' | ')
    $h = @(Get-AiHealth -Fix)
    $q = @(Get-TestQuarantined '.claude\skills\alpha\SKILL.md')
    Assert-That 'ai: -Fix restores, previous version quarantined, extra file kept' ((Get-Content $alphaSkill -Raw) -like '*name: alpha*' -and $q.Count -eq 1 -and (Get-Content $q[0].FullName -Raw) -like 'edited*' -and (Test-Path (Join-Path $aiHome '.claude\skills\alpha\user.txt'))) "quarantined=$($q.Count)"

    # Prune: a file and a whole root leave the bundle.
    $v2Files = [ordered]@{}; foreach ($k in $v1Files.Keys) { if ($k -notin @('.claude/skills/alpha/ref/a.md', '.agents/skills/alpha/SKILL.md')) { $v2Files[$k] = $v1Files[$k] } }
    $v2Targets = [ordered]@{
        claude = $v1Targets.claude
        codex  = [ordered]@{ roots = @('.codex/AGENTS.md'); mcpServers = @() }
    }
    $agentsAlpha = Join-Path $aiHome '.agents\skills\alpha'
    Set-Content (Join-Path $agentsAlpha 'mine.txt') 'user note' -Encoding ASCII
    cmd /c mklink /J (Join-Path $agentsAlpha 'link') $outside | Out-Null
    New-TestBundle $v2Files $v2Targets
    $h = @(Get-AiHealth)
    Assert-That 'ai: pruning is reported before -Fix' (@((Get-TestCheck $h 'ai-files').Items) -contains '.agents\skills\alpha: no longer in the bundle' -and @((Get-TestCheck $h 'ai-files').Items) -contains '.claude\skills\alpha\ref\a.md: no longer in the bundle') ((Get-TestCheck $h 'ai-files').Items -join ' | ')
    $null = Get-AiHealth -Fix
    Assert-That 'ai: pruning a folder root keeps user files and junctions in place' (-not (Test-Path (Join-Path $agentsAlpha 'SKILL.md')) -and (Test-Path (Join-Path $agentsAlpha 'mine.txt')) -and "$((Get-Item -LiteralPath (Join-Path $agentsAlpha 'link') -Force).LinkType)" -eq 'Junction' -and [IO.File]::ReadAllText((Join-Path $outside 'a.md')) -eq "outside`n" -and @(Get-ChildItem -LiteralPath $outside -Force).Count -eq 1 -and @(Get-ChildItem -LiteralPath $agentsAlpha -Force).Count -eq 2) (@(Get-ChildItem -LiteralPath $agentsAlpha -Force | ForEach-Object Name) -join ',')
    cmd /c rmdir (Join-Path $agentsAlpha 'link') | Out-Null
    Remove-Item -LiteralPath $agentsAlpha -Recurse -Force
    Assert-That 'ai: -Fix prunes to quarantine, never deletes' (-not (Test-Path (Join-Path $agentsAlpha 'SKILL.md')) -and -not (Test-Path (Join-Path $aiHome '.claude\skills\alpha\ref\a.md')) -and @(Get-TestQuarantined '.agents\skills\alpha').Count -ge 1 -and @(Get-TestQuarantined '.claude\skills\alpha\ref\a.md').Count -ge 1) ''

    Remove-Item -LiteralPath (Join-Path $aiHome '.claude\skills\alpha\user.txt')

    # Deploy policy: skipped target pruned; lost state re-adopted; collision=quarantine.
    Set-TestAiPolicy '{"skipTargets":["codex"]}'
    $null = Get-AiHealth -Fix
    Assert-That 'ai: skipTargets prunes that target, user config stays' (-not (Test-Path (Join-Path $aiHome '.codex\AGENTS.md')) -and (Test-Path (Join-Path $aiHome '.codex\config.toml'))) ''
    Set-TestAiPolicy '{"_comment":"defaults only"}'
    $null = Get-AiHealth -Fix
    Remove-Item -LiteralPath $aiState
    $h = @(Get-AiHealth -Fix)
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That 'ai: identical content is adopted after the state was lost' ((Get-TestCheck $h 'ai-files').Fixed -eq 0 -and @($st.roots) -contains '.claude\CLAUDE.md' -and (Get-TestCheck $h 'ai-collision').Count -eq 2) "fixed=$((Get-TestCheck $h 'ai-files').Fixed) roots=$(@($st.roots) -join ',')"
    Set-TestAiPolicy '{"collision":"quarantine"}'
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: collision=quarantine replaces an unmanaged dir, never a junction' ((Get-Content (Join-Path $aiHome '.claude\skills\taken\SKILL.md') -Raw) -like 'bundle taken*' -and @(Get-TestQuarantined '.claude\skills\taken').Count -ge 1 -and "$((Get-Item -LiteralPath (Join-Path $aiHome '.claude\skills\orca-cli') -Force).LinkType)" -eq 'Junction' -and (Get-Content (Join-Path $aiHome '.agents\skills\orca-real\SKILL.md') -Raw) -like 'orca*') ''
    $victim = Join-Path $tmp 'victim.txt'
    Set-Content $victim 'not in the profile' -Encoding ASCII
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    $st.roots = @(@($st.roots) + @('..\victim.txt', "$victim", '.claude\..\..\victim.txt'))
    [IO.File]::WriteAllText($aiState, ($st | ConvertTo-Json -Depth 4), $utf8)
    $h = @(Get-AiHealth -Fix)
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That 'ai: state.json roots outside the profile are ignored, never pruned' ((Test-Path $victim) -and @(Get-TestQuarantined 'victim.txt').Count -eq 0 -and @($st.roots | Where-Object { $_ -like '*victim*' }).Count -eq 0 -and @((Get-TestCheck $h 'ai-collision').Items | Where-Object { $_ -like '*state.json lists*victim*' }).Count -eq 3) ((Get-TestCheck $h 'ai-collision').Items -join ' | ')
    Set-TestAiPolicy '{"collision":"bogus"}'
    Assert-That 'ai: invalid policy fails' ((Get-TestCheck @(Get-AiHealth) 'ai-bundle').Level -eq 'FAIL') ''
    Set-TestAiPolicy '{"_comment":"defaults only"}'

    # Bundle checks: invalid manifest, missing bundle, stale revision.
    $savedBundle = $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE
    New-TestBundle $v2Files ([ordered]@{ claude = [ordered]@{ roots = @('../escape'); mcpServers = @() } })
    Assert-That 'ai: manifest root outside the profile fails' ((Get-TestCheck @(Get-AiHealth) 'ai-bundle').Level -eq 'FAIL') ''
    $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = Join-Path $tmp 'no-bundle'
    Assert-That 'ai: missing bundle with owned files fails' ((Get-TestCheck @(Get-AiHealth) 'ai-bundle').Level -eq 'FAIL') ''
    $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $savedBundle
    New-TestBundle $v2Files $v2Targets
    $installJson = Join-Path (Split-Path -Parent $mods) 'install.json'
    Set-Content $installJson '{"hostName":"testhost","rev":"def5678"}' -Encoding UTF8
    $stale1 = (Get-TestCheck @(Get-AiHealth) 'ai-bundle-stale').Level
    Set-Content $installJson '{"hostName":"testhost","rev":"abc1234-dirty"}' -Encoding UTF8
    $stale2 = (Get-TestCheck @(Get-AiHealth) 'ai-bundle-stale').Level
    Remove-Item -LiteralPath $installJson
    Assert-That 'ai: bundle from another revision warns' ($stale1 -eq 'WARN' -and $stale2 -eq 'PASS') "$stale1 $stale2"

    # Claude MCP through a fake claude CLI (a real .exe, so quoting goes through CreateProcess).
    Assert-That 'ai: native argument quoting' ((ConvertTo-AiNativeArg 'plain') -eq 'plain' -and (ConvertTo-AiNativeArg 'a b') -eq '"a b"' -and (ConvertTo-AiNativeArg '{"k":"v"}') -eq '"{\"k\":\"v\"}"' -and (ConvertTo-AiNativeArg 'C:\x y\') -eq '"C:\x y\\"' -and (ConvertTo-AiNativeArg '') -eq '""') ''
    $fakeSrc = @'
using System;
using System.Collections.Generic;
using System.IO;
public static class FakeClaude {
    public static int Main(string[] args) {
        string db = Environment.GetEnvironmentVariable("FAKE_CLAUDE_DB");
        File.AppendAllText(Path.Combine(db, "calls.log"), string.Join(" | ", args) + "\n");
        if (args.Length < 3 || args[0] != "mcp") return 2;
        List<string> pos = new List<string>();
        for (int i = 2; i < args.Length; i++) { if (args[i] == "--scope") { i++; continue; } pos.Add(args[i]); }
        string file = Path.Combine(db, pos[0] + ".json");
        if (args[1] == "get") return File.Exists(file) ? 0 : 1;
        if (args[1] == "remove") { if (!File.Exists(file)) return 1; File.Delete(file); return 0; }
        if (args[1] == "add-json") { if (File.Exists(file)) return 1; File.WriteAllText(file, pos[1]); return 0; }
        return 2;
    }
}
'@
    New-Item -ItemType Directory -Force -Path $fakeDb | Out-Null
    $fakeCs = Join-Path $tmp 'FakeClaude.cs'
    Set-Content $fakeCs $fakeSrc -Encoding ASCII
    # Add-Type can emit a console exe only on Windows PowerShell 5.1, so compile there on both shells.
    & (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -NonInteractive -Command "Add-Type -Path '$fakeCs' -OutputAssembly '$($env:NIX_DOTFILES_WINDOWS_AI_CLAUDE)' -OutputType ConsoleApplication"
    $global:LASTEXITCODE = 0
    $mcpJson = '{"type":"stdio","command":"cmd","args":["/c","npx","-y","@x/y@1.0.0","C:\\dir with space\\"]}'
    New-TestBundle $v2Files ([ordered]@{ claude = [ordered]@{ roots = $v2Targets.claude.roots; mcpServers = @('ctx', 'other') }; codex = $v2Targets.codex }) ([ordered]@{ ctx = $mcpJson; other = '{"type":"http","url":"https://example.invalid/mcp"}' })
    [IO.File]::WriteAllText((Join-Path $fakeDb 'other.json'), 'user-added', $utf8)
    Set-TestAiPolicy '{"claudeMcp":true}'
    $h = @(Get-AiHealth)
    Assert-That 'ai: claude mcp dry run lists additions, calls nothing' ((Get-TestCheck $h 'ai-claude-mcp').Count -eq 2 -and -not (Test-Path (Join-Path $fakeDb 'calls.log'))) ((Get-TestCheck $h 'ai-claude-mcp').Items -join ' | ')
    $h = @(Get-AiHealth -Fix)
    $reg = if (Test-Path (Join-Path $fakeDb 'ctx.json')) { [IO.File]::ReadAllText((Join-Path $fakeDb 'ctx.json')) } else { '' }
    Assert-That 'ai: claude mcp add-json gets the exact JSON in user scope' ($reg -eq $mcpJson -and (Get-Content (Join-Path $fakeDb 'calls.log') -Raw) -like '*add-json | --scope | user | ctx | *') $reg
    Assert-That 'ai: unmanaged server of the same name is a collision, untouched' (([IO.File]::ReadAllText((Join-Path $fakeDb 'other.json'))) -eq 'user-added' -and @((Get-TestCheck $h 'ai-collision').Items | Where-Object { $_ -like 'claude mcp other*' }).Count -eq 1) ((Get-TestCheck $h 'ai-collision').Items -join ' | ')
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: claude mcp converged, the collision stays a warning' ((Get-TestCheck $h 'ai-claude-mcp').Level -eq 'PASS' -and (Get-TestCheck $h 'ai-collision').Level -eq 'WARN') ((Get-TestCheck $h 'ai-claude-mcp').Items -join ' | ')
    Remove-Item -LiteralPath (Join-Path $fakeDb 'other.json')
    $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS = (Get-Process -Id $PID).ProcessName
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: nothing registered while Claude Code runs' (-not (Test-Path (Join-Path $fakeDb 'other.json')) -and @((Get-TestCheck $h 'ai-collision').Items | Where-Object { $_ -like '*Claude Code is running*' }).Count -eq 1) ''
    $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS = "no-such-process-$PID"
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: claude mcp fully converged' ((Get-TestCheck $h 'ai-claude-mcp').Level -eq 'FIXED' -and (Test-Path (Join-Path $fakeDb 'other.json'))) ((Get-TestCheck $h 'ai-claude-mcp').Items -join ' | ')
    $desktopExe = 'C:\Program Files\WindowsApps\Claude_19.39161.4.0_x64__pzs8sxrjxfjjc\app\Claude.exe'
    Assert-That 'ai: the Claude desktop app is not Claude Code, its Claude Code sessions are' (-not (Test-AiClaudeCodeProcess $desktopExe 'Claude') -and -not (Test-AiClaudeCodeProcess 'C:\Users\u\AppData\Local\AnthropicClaude\app-1.0\claude.exe' 'Claude') -and (Test-AiClaudeCodeProcess 'C:\Users\u\AppData\Local\Microsoft\WinGet\Packages\Anthropic.ClaudeCode_x\claude.exe' 'Claude Code') -and (Test-AiClaudeCodeProcess 'C:\Users\u\AppData\Roaming\Claude\claude-code\2.1.353\f5626b3f7bde\claude.exe' 'Claude Code') -and (Test-AiClaudeCodeProcess 'C:\Users\u\.local\bin\claude.exe' $null) -and (Test-AiClaudeCodeProcess $null $null)) ''
    # An npm .cmd shim is bypassed: cmd.exe would mangle JSON with & | ^ % < >.
    $shimDir = Join-Path $tmp 'npm'
    New-Item -ItemType Directory -Force -Path (Join-Path $shimDir 'node_modules\@anthropic-ai\claude-code\bin') | Out-Null
    Set-Content (Join-Path $shimDir 'claude.cmd') '@echo off' -Encoding ASCII
    Copy-Item -LiteralPath $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE -Destination (Join-Path $shimDir 'node_modules\@anthropic-ai\claude-code\bin\claude.exe')
    $bare = Join-Path $tmp 'bare'
    New-Item -ItemType Directory -Force -Path $bare | Out-Null
    Set-Content (Join-Path $bare 'claude.cmd') '@echo off' -Encoding ASCII
    $inv = Resolve-AiClaudeInvocation (Join-Path $shimDir 'claude.cmd')
    Assert-That 'ai: a .cmd shim resolves to its package entry, a bare .cmd is refused' ($inv -isnot [string] -and $inv.FileName -like '*\claude-code\bin\claude.exe' -and (Resolve-AiClaudeInvocation (Join-Path $bare 'claude.cmd')) -is [string]) "$inv"
    $savedCli = $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE
    $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE = Join-Path $shimDir 'claude.cmd'
    $mcpJson2 = '{"type":"stdio","command":"cmd","args":["/c","a&b|c^d","%PATH%","<x>"]}'
    New-TestBundle $v2Files ([ordered]@{ claude = [ordered]@{ roots = $v2Targets.claude.roots; mcpServers = @('ctx', 'other') }; codex = $v2Targets.codex }) ([ordered]@{ ctx = $mcpJson2; other = '{"type":"http","url":"https://example.invalid/mcp"}' })
    $h = @(Get-AiHealth -Fix)
    $reg = if (Test-Path (Join-Path $fakeDb 'ctx.json')) { [IO.File]::ReadAllText((Join-Path $fakeDb 'ctx.json')) } else { '' }
    Assert-That 'ai: through a .cmd shim the JSON arrives unchanged' ($reg -ceq $mcpJson2 -and (Get-TestCheck $h 'ai-claude-mcp').Level -eq 'FIXED') "$reg | $((Get-TestCheck $h 'ai-claude-mcp').Items -join ' | ')"
    $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE = $savedCli
    Set-TestAiPolicy '{"claudeMcp":false}'
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: turning claudeMcp off removes exactly what it registered' (-not (Test-Path (Join-Path $fakeDb 'ctx.json')) -and -not (Test-Path (Join-Path $fakeDb 'other.json')) -and (Get-TestCheck @(Get-AiHealth) 'ai-claude-mcp').Level -eq 'SKIP') ''
    Set-TestAiPolicy '{"_comment":"defaults only"}'

    # Ownership edge cases, on a profile, bundle and state of their own.
    $savedAi = @($aiHome, $aiBundle, $aiState, $env:NIX_DOTFILES_WINDOWS_STATE)
    $aiHome = Join-Path $tmp 'edgehome'; $aiBundle = Join-Path $tmp 'edgebundle'
    $env:NIX_DOTFILES_WINDOWS_AI_HOME = $aiHome; $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $aiBundle
    $env:NIX_DOTFILES_WINDOWS_STATE = Join-Path $tmp 'edgestate'
    $aiState = Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'ai\state.json'
    $one = Join-Path $aiHome '.claude\skills\one'
    $edgeTargets = [ordered]@{ claude = [ordered]@{ roots = @('.claude/skills/one'); mcpServers = @() } }
    $edge = { param([System.Collections.IDictionary]$Files) $m = [ordered]@{}; foreach ($k in $Files.Keys) { $m[".claude/skills/one/$k"] = $Files[$k] }; New-TestBundle $m $edgeTargets }
    $ownedNow = { @((Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json).files) }

    & $edge ([ordered]@{ 'SKILL.md' = "one`n" })
    $null = Get-AiHealth -Fix
    [IO.File]::WriteAllText((Join-Path $one 'notes.md'), 'mine', $utf8)
    & $edge ([ordered]@{ 'SKILL.md' = "one`n"; 'notes.md' = "theirs`n" })
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: a user file the bundle later names is a collision, not replaced' ([IO.File]::ReadAllText((Join-Path $one 'notes.md')) -eq 'mine' -and (& $ownedNow) -notcontains '.claude\skills\one\notes.md' -and @((Get-TestCheck $h 'ai-collision').Items | Where-Object { $_ -like '*one\notes.md exists and is not managed*' }).Count -eq 1) ((Get-TestCheck $h 'ai-collision').Items -join ' | ')
    Set-TestAiPolicy '{"collision":"quarantine"}'
    $null = Get-AiHealth -Fix
    $kept = @(Get-ChildItem -LiteralPath (Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'quarantine') -Recurse -File -Force -Filter 'notes.md')
    Assert-That 'ai: collision=quarantine replaces it and keeps the user copy' ([IO.File]::ReadAllText((Join-Path $one 'notes.md')) -eq "theirs`n" -and $kept.Count -eq 1 -and [IO.File]::ReadAllText($kept[0].FullName) -eq 'mine') "kept=$($kept.Count)"
    Set-TestAiPolicy '{"_comment":"defaults only"}'

    # A bundle path that changes from file to folder and back.
    & $edge ([ordered]@{ 'SKILL.md' = "one`n"; 'ref' = "file`n" })
    $null = Get-AiHealth -Fix
    & $edge ([ordered]@{ 'SKILL.md' = "one`n"; 'ref/a.md' = "folder`n" })
    $l1 = (Get-TestCheck @(Get-AiHealth -Fix) 'ai-files').Level; $l2 = (Get-TestCheck @(Get-AiHealth) 'ai-files').Level
    $asFolder = Test-Path -LiteralPath (Join-Path $one 'ref\a.md') -PathType Leaf
    Start-Sleep -Milliseconds 1100  # quarantine folders are per second; 'ref' is a file in the last one
    & $edge ([ordered]@{ 'SKILL.md' = "one`n"; 'ref' = "file`n" })
    $dry = Get-TestCheck @(Get-AiHealth) 'ai-collision'
    $l3 = (Get-TestCheck @(Get-AiHealth -Fix) 'ai-files').Level; $l4 = (Get-TestCheck @(Get-AiHealth) 'ai-files').Level
    Assert-That 'ai: file to folder and back converges in one -Fix' ("$l1 $l2 $l3 $l4" -eq 'FIXED PASS FIXED PASS' -and $asFolder -and (Test-Path -LiteralPath (Join-Path $one 'ref') -PathType Leaf) -and $dry.Level -eq 'PASS') "$l1 $l2 $l3 $l4 dry=$($dry.Items -join ' | ')"

    # A killed first deploy: replay the state as it was at the first copy, with half the files there.
    Remove-Item -LiteralPath $aiHome, $aiState -Recurse -Force
    & (Get-Module Ai) { function script:Copy-AiFile { throw [IO.File]::ReadAllText((Get-AiStatePath)) } }
    $h = @(Get-AiHealth -Fix)
    Import-Module (Join-Path $mods 'ai\Ai.psm1') -Force
    $atFirstCopy = ((Get-TestCheck $h 'ai-files').Items -join '') -replace '(?s)^[^{]*(\{.*\})\)$', '$1'
    New-Item -ItemType Directory -Force -Path $one | Out-Null
    [IO.File]::WriteAllText((Join-Path $one 'SKILL.md'), "one`n", $utf8)
    [IO.File]::WriteAllText($aiState, $atFirstCopy, $utf8)
    & $edge ([ordered]@{ 'SKILL.md' = "two`n"; 'ref' = "file`n" })
    $h = @(Get-AiHealth -Fix)
    Assert-That 'ai: a killed first deploy is resumed, not a collision' ((Get-TestCheck $h 'ai-files').Level -eq 'FIXED' -and (Get-TestCheck $h 'ai-collision').Level -eq 'PASS' -and [IO.File]::ReadAllText((Join-Path $one 'SKILL.md')) -eq "two`n" -and (Test-Path (Join-Path $one 'ref'))) "state=$atFirstCopy | $((Get-TestCheck $h 'ai-collision').Items -join ' | ')"

    # Only one run changes files at a time; a dry run does not wait.
    Remove-Item -LiteralPath (Join-Path $one 'ref')
    & (Get-Module Ai) { $script:LockTimeoutSec = 1 }
    $lock = [IO.File]::Open((Join-Path (Split-Path -Parent $aiState) 'lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $blocked = @()
    try {
        $dryLevel = (Get-TestCheck @(Get-AiHealth) 'ai-files').Level
        try { $null = Get-AiHealth -Fix } catch { $blocked += "$_" }
        try { $null = Uninstall-AiFiles } catch { $blocked += "$_" }
        $untouched = -not (Test-Path (Join-Path $one 'ref')) -and (Test-Path (Join-Path $one 'SKILL.md'))
    } finally { $lock.Dispose() }
    & (Get-Module Ai) { $script:LockTimeoutSec = 120 }
    Assert-That 'ai: a second writer waits, then gives up without changes' ($dryLevel -eq 'FAIL' -and @($blocked -like '*another run is changing the AI files*').Count -eq 2 -and $untouched -and (Get-TestCheck @(Get-AiHealth -Fix) 'ai-files').Level -eq 'FIXED') "dry=$dryLevel blocked=$($blocked -join ' | ')"

    # Programs the MCP servers need: reported per client, Claude Code only with claudeMcp.
    $need = { param($Claude, $Skip) $m = [pscustomobject]@{ Targets = [ordered]@{
                claude = [pscustomobject]@{ McpPrograms = @("no-such-a-$PID") }; codex = [pscustomobject]@{ McpPrograms = @("no-such-b-$PID", 'whoami') } } }
        @(Get-AiMissingPrograms $m $Claude $Skip) -join ',' }
    $n1 = & $need $false @(); $n2 = & $need $true @('codex')
    Assert-That 'ai: missing MCP programs are reported for deployed clients only' ($n1 -eq "no-such-b-$PID (needed by the codex MCP servers)" -and $n2 -eq "no-such-a-$PID (needed by the claude MCP servers)") "$n1 / $n2"

    # A state that cannot be read stops the run; a corrupt one is kept aside and rebuilt.
    $lock = [IO.File]::Open($aiState, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $threw = $false
    try { $null = Get-AiHealth -Fix } catch { $threw = $true } finally { $lock.Dispose() }
    Assert-That 'ai: an unreadable state stops the run and is not overwritten' ($threw -and (& $ownedNow).Count -eq 2) "threw=$threw"
    $bad = @(foreach ($text in '{}', '{ truncated', '') {
            [IO.File]::WriteAllText($aiState, $text, $utf8)
            $refused = $false
            try { $null = Uninstall-AiFiles } catch { $refused = $true }
            $h = @(Get-AiHealth -Fix)
            if (-not $refused -or (& $ownedNow).Count -ne 2 -or (Get-TestCheck $h 'ai-collision').Level -ne 'WARN') { "'$text' refused=$refused owned=$((& $ownedNow).Count)" }
            Start-Sleep -Milliseconds 1100
        })
    Assert-That 'ai: a corrupt state is kept aside and rebuilt, uninstall refuses it' ($bad.Count -eq 0 -and @(Get-ChildItem -LiteralPath (Split-Path -Parent $aiState) -Filter 'state.json.corrupt-*').Count -eq 3) ($bad -join '; ')
    $aiHome, $aiBundle, $aiState, $env:NIX_DOTFILES_WINDOWS_STATE = $savedAi
    $env:NIX_DOTFILES_WINDOWS_AI_HOME = $aiHome; $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $aiBundle

    # Runner integration with -AiBundle, then uninstall.
    New-TestBundle $v1Files $v1Targets
    $shellExe = (Get-Process -Id $PID).Path
    & $shellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $mods 'Test-WindowsHealth.ps1') -Quiet -Only ai -Fix -AiBundle $aiBundle -ReportName aitest
    $rep = Get-Content (Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'reports\aitest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That 'ai: runner registers the feature and passes -AiBundle' (@($rep.results | Where-Object { $_.Feature -eq 'ai' -and $_.Check -eq 'ai-files' }).Count -eq 1 -and (Test-Path (Join-Path $aiHome '.agents\skills\alpha\SKILL.md'))) ''
    $u = @(Uninstall-AiFiles)
    $st = Get-Content $aiState -Raw -Encoding UTF8 | ConvertFrom-Json
    $left = @(Get-ChildItem -LiteralPath $aiHome -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($aiHome.Length + 1) })
    Assert-That 'ai: uninstall quarantines owned roots only' ($u.Count -ge 4 -and @($st.roots).Count -eq 0 -and -not (Test-Path $claudeMd) -and (Test-Path (Join-Path $aiHome '.claude\settings.json')) -and (Test-Path (Join-Path $aiHome '.codex\config.toml')) -and "$((Get-Item -LiteralPath (Join-Path $aiHome '.claude\skills\orca-cli') -Force).LinkType)" -eq 'Junction' -and @($left | Where-Object { $_ -like '.claude\skills\alpha*' -or $_ -like '.codex\AGENTS.md' }).Count -eq 0) ($left -join ', ')

    # install.ps1 -AiBundle / -Uninstall against a test install root (no scheduled task operations).
    $testInstall = Join-Path $tmp 'install'
    $env:NIX_DOTFILES_WINDOWS_INSTALL = $testInstall
    $installPs1 = Join-Path $repoRoot 'install.ps1'
    # Continue: Windows PowerShell 5.1 turns the child's stderr into error records.
    $runInstall = { param([string[]]$Extra) $ErrorActionPreference = 'Continue'; & $shellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $installPs1 -Source $tmp -HostName testhost -Rev abc1234 -NoTask -NoApply @Extra *>&1 | Out-String }
    $out = & $runInstall @('-AiBundle', $aiBundle)
    $instManifest = Join-Path $testInstall 'ai-bundle\manifest.json'
    Assert-That 'install: -AiBundle mirrors the bundle, files writable' ((Test-Path $instManifest) -and -not (Get-Item (Join-Path $testInstall 'ai-bundle\home\.claude\CLAUDE.md')).IsReadOnly) $out
    $v1Same = [ordered]@{}; foreach ($k in $v1Files.Keys) { $v1Same[$k] = $v1Files[$k] }
    $v1Same['.claude/CLAUDE.md'] = $nonAscii.Replace('last line', 'next line')
    New-TestBundle $v1Same $v1Targets
    # Leftover staging folder of an interrupted install, next to the install root.
    New-Item -ItemType Directory -Force -Path "$testInstall.new\ai-bundle" | Out-Null
    Set-Content "$testInstall.new\ai-bundle\junk.txt" 'interrupted' -Encoding ASCII
    $out = & $runInstall @('-AiBundle', $aiBundle)
    $instClaude = Get-Item -LiteralPath (Join-Path $testInstall 'ai-bundle\home\.claude\CLAUDE.md')
    $leftovers = @(Get-ChildItem -LiteralPath (Split-Path -Parent $testInstall) -Directory | Where-Object { $_.Name -like '*.new' -or $_.Name -like '*.old' } | ForEach-Object Name)
    Assert-That 'install: a changed file of the same size and mtime (1970) is replaced' ([IO.File]::ReadAllText($instClaude.FullName) -ceq $v1Same['.claude/CLAUDE.md'] -and $instClaude.LastWriteTimeUtc -eq $storeTime -and $instClaude.Length -eq $utf8.GetByteCount($nonAscii)) $out
    Assert-That 'install: leftovers of an interrupted swap are cleaned up' ($leftovers.Count -eq 0 -and -not (Test-Path (Join-Path $testInstall 'ai-bundle\junk.txt'))) ($leftovers -join ',')
    $out = & $runInstall @()
    Assert-That 'install: without -AiBundle the installed bundle stays, with a warning' ((Test-Path $instManifest) -and $out -match 'keeping the installed AI bundle') $out
    Move-Item -LiteralPath $testInstall -Destination "$testInstall.old"
    $out = & $runInstall @()
    Assert-That 'install: a swap interrupted before the second rename keeps the bundle' ((Test-Path $instManifest) -and -not (Test-Path -LiteralPath "$testInstall.old")) $out
    $wrong = Join-Path $tmp 'wrongbundle'
    robocopy $aiBundle $wrong /E /A-:R /NFL /NDL /NJH /NJS /NP | Out-Null
    $global:LASTEXITCODE = 0
    [IO.File]::WriteAllText((Join-Path $wrong 'manifest.json'), ([IO.File]::ReadAllText((Join-Path $wrong 'manifest.json')) -replace '"testhost"', '"otherhost"'), $utf8)
    $out = & $runInstall @('-AiBundle', $wrong)
    Assert-That 'install: bundle for another host is refused' ($out -match "is for host 'otherhost'" -and (Get-Content $instManifest -Raw) -match 'testhost') $out
    $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $null
    & $shellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $testInstall 'modules\Test-WindowsHealth.ps1') -Quiet -Only ai -Fix -ReportName aiinstalled
    $rep = Get-Content (Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'reports\aiinstalled.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $levels = @($rep.results | Where-Object Feature -eq 'ai' | ForEach-Object { "$($_.Check)=$($_.Level)" }) -join ','
    Assert-That 'install: installed runner deploys from the installed bundle, revisions match' ((Test-Path $claudeMd) -and $levels -match 'ai-bundle=PASS' -and $levels -match 'ai-bundle-stale=PASS') $levels
    $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $aiBundle
    $lock = [IO.File]::Open($claudeMd, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try { $out = & $runInstall @('-Uninstall') } finally { $lock.Dispose() }
    Assert-That 'install: -Uninstall keeps the install while an AI file cannot be moved' ((Test-Path (Join-Path $testInstall 'modules\ai\Ai.psm1')) -and (Test-Path $claudeMd) -and $out -match 'run -Uninstall again') $out
    $out = & $runInstall @('-Uninstall')
    Assert-That 'install: -Uninstall quarantines AI files, removes the install root' (-not (Test-Path $testInstall) -and -not (Test-Path $claudeMd) -and @(Get-TestQuarantined '.claude\CLAUDE.md').Count -ge 2 -and (Test-Path (Join-Path $aiHome '.codex\config.toml'))) $out

    # install.ps1 -Unattended (what a switch runs): a script stands in for the scheduled task.
    $taskDir = Join-Path $tmp 'task'
    New-Item -ItemType Directory -Force -Path $taskDir | Out-Null
    $taskLog = Join-Path $taskDir 'calls.log'
    $taskState = Join-Path $taskDir 'state.txt'
    Set-Content (Join-Path $taskDir 'hook.ps1') @'
param([string]$Action)
$dir = Split-Path -Parent $PSCommandPath
Add-Content -LiteralPath (Join-Path $dir 'calls.log') -Value $Action
if ($Action -eq 'state') {
    $s = 'Ready'
    if (Test-Path -LiteralPath (Join-Path $dir 'state.txt')) { $s = (Get-Content -LiteralPath (Join-Path $dir 'state.txt') -Raw).Trim() }
    if ($s -eq 'hang') { Start-Sleep -Seconds 60 }
    if ($s -eq 'none') { return }
    if ($s -eq 'finishing') { Remove-Item -LiteralPath (Join-Path $dir 'state.txt'); $s = 'Running' }
    $s
}
'@ -Encoding ASCII
    $env:NIX_DOTFILES_WINDOWS_TASK_HOOK = Join-Path $taskDir 'hook.ps1'
    $installJsonPath = Join-Path $testInstall 'install.json'
    $runUnattended = { param([string[]]$Extra)
        $ErrorActionPreference = 'Continue'
        $o = & $shellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $installPs1 -Source $tmp -HostName testhost -Rev def5678 -Unattended @Extra *>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o } }
    $taskCalls = { if (Test-Path -LiteralPath $taskLog) { (@(Get-Content -LiteralPath $taskLog) -join ',') } else { '' } }
    $installHash = { if (Test-Path -LiteralPath $installJsonPath) { (Get-FileHash -LiteralPath $installJsonPath).Hash } else { 'none' } }

    $u = & $runUnattended @('-AiBundle', $aiBundle)
    Assert-That 'unattended: no install yet changes nothing, exits 0' ($u.Code -eq 0 -and $u.Out -match 'first install: run scripts/windows-apply.sh' -and -not (Test-Path -LiteralPath $testInstall) -and (& $taskCalls) -eq '') "$($u.Code) $($u.Out)"
    $null = & $runInstall @()
    $u = & $runUnattended @('-AiBundle', $aiBundle)
    $inst = Get-Content $installJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That 'unattended: AI not adopted yet, the bundle is ignored, modules are updated' ($u.Code -eq 0 -and $u.Out -match 'AI not adopted yet' -and -not (Test-Path (Join-Path $testInstall 'ai-bundle')) -and $inst.rev -eq 'def5678') "$($u.Code) $($u.Out)"
    Assert-That 'unattended: success starts the task and prints one summary line' ((& $taskCalls) -eq 'state,start' -and @($u.Out -split "`r?`n" | Where-Object { $_ -like 'nix-dotfiles windows: updated to def5678 (host testhost, AI bundle not adopted yet); health check*started' }).Count -eq 1) "$(& $taskCalls) | $($u.Out)"
    $null = & $runInstall @('-AiBundle', $aiBundle)
    $v1Next = [ordered]@{}; foreach ($k in $v1Files.Keys) { $v1Next[$k] = $v1Files[$k] }
    $v1Next['.claude/CLAUDE.md'] = "switched`n"
    New-TestBundle $v1Next $v1Targets
    Remove-Item -LiteralPath $taskLog
    $u = & $runUnattended @('-AiBundle', $aiBundle)
    Assert-That 'unattended: an adopted AI bundle is updated, then the task starts' ($u.Code -eq 0 -and [IO.File]::ReadAllText((Join-Path $testInstall 'ai-bundle\home\.claude\CLAUDE.md')) -eq "switched`n" -and (& $taskCalls) -eq 'state,start' -and $u.Out -match 'AI bundle rev abc1234') "$($u.Code) $($u.Out)"
    Assert-That 'unattended: implies -NoApply' ($u.Out -notmatch 'Applying declared state') $u.Out

    $before = & $installHash
    Set-Content $taskState 'Running' -Encoding ASCII
    Remove-Item -LiteralPath $taskLog
    $env:NIX_DOTFILES_WINDOWS_UNATTENDED_TIMEOUT = '20'
    $u = & $runUnattended @('-AiBundle', $aiBundle)
    $env:NIX_DOTFILES_WINDOWS_UNATTENDED_TIMEOUT = $null
    Assert-That 'unattended: a running health check skips with exit 2, nothing changed' ($u.Code -eq 2 -and $u.Out -match 'is running: nothing changed' -and (& $installHash) -eq $before -and (& $taskCalls) -like 'state,state*' -and (& $taskCalls) -notlike '*start*') "$($u.Code) $($u.Out)"
    Set-Content $taskState 'finishing' -Encoding ASCII
    Remove-Item -LiteralPath $taskLog
    $u = & $runUnattended @('-AiBundle', $aiBundle)
    Assert-That 'unattended: a health check that ends in time is waited for' ($u.Code -eq 0 -and (& $taskCalls) -eq 'state,state,start') "$($u.Code) $(& $taskCalls) $($u.Out)"
    foreach ($off in 'none', 'Disabled') {
        Set-Content $taskState $off -Encoding ASCII
        Remove-Item -LiteralPath $taskLog
        $u = & $runUnattended @('-AiBundle', $aiBundle)
        Assert-That "unattended: a missing or disabled task is not started ($off)" ($u.Code -eq 0 -and (& $taskCalls) -eq 'state' -and $u.Out -match 'missing or disabled' -and $u.Out -match 'health check not started') "$($u.Code) $(& $taskCalls) $($u.Out)"
    }
    $before = & $installHash
    Remove-Item -LiteralPath $taskState
    $lockFile = Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'ai\lock'
    $lock = [IO.File]::Open($lockFile, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try { $u = & $runUnattended @('-AiBundle', $aiBundle) } finally { $lock.Dispose() }
    Assert-That 'unattended: a held AI lock skips with exit 2, nothing changed' ($u.Code -eq 2 -and $u.Out -match 'another run is changing the AI files' -and (& $installHash) -eq $before -and -not (Test-Path -LiteralPath "$testInstall.new")) "$($u.Code) $($u.Out)"
    Set-Content $taskState 'hang' -Encoding ASCII
    $env:NIX_DOTFILES_WINDOWS_UNATTENDED_TIMEOUT = '3'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $u = & $runUnattended @('-AiBundle', $aiBundle)
    $sw.Stop()
    $env:NIX_DOTFILES_WINDOWS_UNATTENDED_TIMEOUT = $null
    Remove-Item -LiteralPath $taskState
    Assert-That 'unattended: a hang ends at the deadline, nothing changed' ($u.Code -ne 0 -and $sw.Elapsed.TotalSeconds -lt 30 -and (& $installHash) -eq $before) "$($u.Code) $([int]$sw.Elapsed.TotalSeconds) s $($u.Out)"
    $env:NIX_DOTFILES_WINDOWS_TASK_HOOK = $null
    $u = & $runUnattended @()
    Assert-That 'unattended: without the hook a test install root starts no task' ($u.Code -eq 0 -and $u.Out -match 'health check not started') "$($u.Code) $($u.Out)"
    $null = & $runInstall @('-Uninstall')
    $env:NIX_DOTFILES_WINDOWS_INSTALL = $null

    # --- Runner: crash isolation, corrupt previous report, host-config warning
    $shell = (Get-Process -Id $PID).Path
    $runner = Join-Path $mods 'Test-WindowsHealth.ps1'
    $reports = Join-Path $env:NIX_DOTFILES_WINDOWS_STATE 'reports'
    New-Item -ItemType Directory -Path $reports -Force | Out-Null
    Set-Content (Join-Path $reports 'latest.json') '{ truncated' -Encoding UTF8
    Set-Content (Join-Path $hostCfg 'settings\desired-settings.json') '{ broken' -Encoding UTF8
    & $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $runner -Quiet
    $code = $LASTEXITCODE
    $rep = Get-Content (Join-Path $reports 'latest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $err = @($rep.results | Where-Object Check -eq 'error')
    Assert-That 'runner: crash isolated, report rewritten over corrupt one' ($code -eq 1 -and $err.Count -eq 1 -and $err[0].Feature -eq 'settings' -and @($rep.results | Where-Object Check -eq 'packages').Count -eq 1) "exit=$code errors=$($err.Count)"
    Assert-That 'runner: no temp report left' (-not (Test-Path (Join-Path $reports 'latest.json.tmp'))) ''
    & $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $runner -Quiet -Only packages -HostName nosuchhost -ReportName check
    $chk = Get-Content (Join-Path $reports 'check.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That 'runner: missing host config warns' ((@($chk.results | Where-Object Check -eq 'host-config'))[0].Level -eq 'WARN') ''
    Assert-That 'runner: -ReportName keeps history to latest runs' (@(Get-Content (Join-Path $reports 'history.log')).Count -eq 1) ''
} finally {
    $env:NIX_DOTFILES_WINDOWS_HOST = $savedHost
    $env:NIX_DOTFILES_WINDOWS_STATE = $savedState
    foreach ($n in $aiEnvNames) { [Environment]::SetEnvironmentVariable($n, $savedAiEnv[$n]) }
    if (Test-Path $regKey) { Remove-Item $regKey -Recurse -Force }
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
Write-Host ("{0}: {1} passed, {2} failed" -f $PSVersionTable.PSVersion, $script:passed, $script:failed)
exit $script:failed
