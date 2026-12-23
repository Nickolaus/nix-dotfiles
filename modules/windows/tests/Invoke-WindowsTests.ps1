<#
.SYNOPSIS
    Regression tests for modules/windows. Dependency-free; run on both shells before committing:
        powershell.exe -NoProfile -ExecutionPolicy Bypass -File modules\windows\tests\Invoke-WindowsTests.ps1
        pwsh -NoProfile -File modules\windows\tests\Invoke-WindowsTests.ps1
.DESCRIPTION
    Works on temporary copies of the modules and a test host config, a temporary state folder and a
    throwaway key under HKCU:\Software\nix-dotfiles-test-*. Never touches the installed copy, the
    scheduled task, the Start menu or real settings. Exit code = number of failed assertions.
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
try {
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
        $lax = @('WindowsSetup', 'StartMenu', 'Settings', 'Packages' | Where-Object { (& (Get-Module $_) { $ErrorActionPreference }) -ne 'Stop' })
    } finally { $global:ErrorActionPreference = $savedPreference }
    Assert-That 'modules: stop on errors for any caller' ($lax.Count -eq 0) ($lax -join ',')

    # --- Corrupt install.json falls back to the computer name
    Set-Content (Join-Path (Join-Path $tmp 'modules') 'install.json') '{ truncated' -Encoding UTF8
    $env:NIX_DOTFILES_WINDOWS_HOST = $null
    $hn = Get-WsHostName
    $env:NIX_DOTFILES_WINDOWS_HOST = 'testhost'
    Remove-Item (Join-Path (Join-Path $tmp 'modules') 'install.json')
    Assert-That 'host: corrupt install.json falls back' ($hn -eq $env:COMPUTERNAME.ToLowerInvariant()) $hn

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
    if (Test-Path $regKey) { Remove-Item $regKey -Recurse -Force }
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
Write-Host ("{0}: {1} passed, {2} failed" -f $PSVersionTable.PSVersion, $script:passed, $script:failed)
exit $script:failed
