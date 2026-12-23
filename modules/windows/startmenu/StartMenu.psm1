# Start menu (Windows 11 "All > Category" view): categories, junk shortcuts, pins.
# Config (host overlays module defaults): category-rules.json, junk-rules.json, desired-pins.json, health.json.
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
# Modules do not inherit the caller's script-scope preference: without this, interactive runs continue past errors.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

$script:TileRel = 'Software\Microsoft\Windows\CurrentVersion\Start\TileProperties'

# Category IDs the Start menu reads from TileProperties\<id>\Category. Undocumented interface:
# mapping from bmcleod/windows-start-menu-category-editor, checked against values Windows wrote itself.
$script:CategoryPrimary = [ordered]@{
    'Other' = 0; 'Accessibility' = 1; 'Games' = 3; 'Social' = 8; 'Utilities & Tools' = 9; 'Productivity' = 13
    'Information & Reading' = 14; 'Developer Tools' = 15; 'Entertainment' = 16; 'Music & Audio' = 17; 'Creativity' = 23
}
$script:CategoryMembers = @{
    'Other' = @(0, 4, 10, 11, 12, 18, 19); 'Accessibility' = @(1); 'Games' = @(3); 'Social' = @(8, 2)
    'Utilities & Tools' = @(9); 'Productivity' = @(13, 5, 20); 'Information & Reading' = @(14, 21, 24, 25)
    'Developer Tools' = @(15); 'Entertainment' = @(16, 26); 'Music & Audio' = @(17); 'Creativity' = @(23, 6, 7, 22)
}

function Get-SmCategoryGroup($Id) {
    if ($null -eq $Id) { return $null }
    foreach ($k in $script:CategoryMembers.Keys) { if ($script:CategoryMembers[$k] -contains [int]$Id) { return $k } }
    'Other'
}

function Get-SmTileSubKey([string]$AppID) {
    # Path-based AppIDs contain backslashes and become nested keys, the layout Windows uses itself.
    $packaged = $AppID -like '*!*' -and ($AppID -split '!')[0] -like '*_*'
    $script:TileRel + '\' + $(if ($packaged) { 'P~' } else { 'W~' }) + $AppID
}

function Get-SmTileCategory([string]$AppID) {
    # .NET registry API: PowerShell's registry provider mishandles the "C:" inside these key names (observed).
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-SmTileSubKey $AppID))
    if (-not $k) { return $null }
    try { $k.GetValue('Category') } finally { $k.Close() }
}

function Set-SmTileCategory([string]$AppID, [int]$Value) {
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-SmTileSubKey $AppID), $true)
    try { $k.SetValue('Category', $Value, [Microsoft.Win32.RegistryValueKind]::DWord) } finally { $k.Close() }
}

function Get-SmVisibleApps {
    # Apps shown in Start "All", minus web links and document entries.
    Get-StartApps | Where-Object { $_.AppID -notmatch '^https?://' -and $_.AppID -notmatch '\.(url|chm|pdf|txt|html?)$' }
}

function Get-SmRoots {
    [ordered]@{ User = [Environment]::GetFolderPath('Programs'); All = [Environment]::GetFolderPath('CommonPrograms') }
}

function Get-SmShortcut {
    param([System.Collections.IDictionary]$Roots = (Get-SmRoots))
    $sh = New-Object -ComObject WScript.Shell
    foreach ($scope in $Roots.Keys) {
        $root = $Roots[$scope]
        # Not -Include: Windows PowerShell 5.1 ignores it together with -LiteralPath and returns every file.
        Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.lnk', '.url' } | ForEach-Object {
            $target = $null; $arguments = $null; $url = $null
            if ($_.Extension -eq '.lnk') { $l = $sh.CreateShortcut($_.FullName); $target = $l.TargetPath; $arguments = $l.Arguments }
            else {
                $line = @(Get-Content -LiteralPath $_.FullName -ErrorAction SilentlyContinue) -match '^URL=' | Select-Object -First 1
                if ($line) { $url = $line -replace '^URL=', '' }
            }
            [pscustomobject]@{
                Scope = $scope; Root = $root; Rel = $_.FullName.Substring($root.Length + 1); Name = $_.BaseName
                Path = $_.FullName; Target = $target; Arguments = $arguments; Url = $url
            }
        }
    }
}

$script:StartLayoutTimeoutSec = 30
# PowerShell code that writes the layout to the path in $args[0]; tests replace it.
$script:StartLayoutCommand = 'Export-StartLayout -Path $args[0]'

function Get-SmPinnedList {
    # Export-StartLayout asks the Start menu host for its layout and has no timeout of its own; with
    # a hung StartMenuExperienceHost it never returned and held every caller (observed). So it runs
    # in a Windows PowerShell child process that is killed after $script:StartLayoutTimeoutSec.
    $tmp = Join-Path $env:TEMP ("smpins-{0}-{1}.json" -f $PID, [guid]::NewGuid().ToString('N'))
    # The child reports its own error as plain text: with a redirected stderr Windows PowerShell
    # writes errors and progress records as CLIXML, also with -OutputFormat Text (observed). Stop
    # also catches the non-terminating "Element not found", which otherwise ends with exit code 0.
    $code = "`$ErrorActionPreference = 'Stop'; `$ProgressPreference = 'SilentlyContinue'; try { & { $script:StartLayoutCommand } '$($tmp -replace "'", "''")' } " +
        'catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi.Arguments = '-NoProfile -NonInteractive -OutputFormat Text -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $psi.UseShellExecute = $false
    # Windows PowerShell 5.1 must use its own module path, not the one of a PowerShell 7 caller.
    $psi.EnvironmentVariables.Remove('PSModulePath')
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardOutput = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        # Read both streams asynchronously, so a chatty child cannot block on a full pipe.
        $err = $p.StandardError.ReadToEndAsync()
        $null = $p.StandardOutput.ReadToEndAsync()
        if (-not $p.WaitForExit($script:StartLayoutTimeoutSec * 1000)) {
            try { $p.Kill() } catch { }
            throw ("Export-StartLayout timed out after $($script:StartLayoutTimeoutSec) s; restart " +
                'StartMenuExperienceHost (Stop-Process -Name StartMenuExperienceHost -Force) and run again')
        }
        $p.WaitForExit()
        if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $tmp)) {
            throw "Export-StartLayout failed (exit code $($p.ExitCode)): $(($err.Result -split "`r?`n" | Where-Object { $_ } | Select-Object -First 3) -join ' ')"
        }
        (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8 | ConvertFrom-Json).pinnedList |
            ForEach-Object { $_.PSObject.Properties.Value | Select-Object -First 1 }
    } finally {
        $p.Dispose()
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
}

function Get-SmCategoryDiff {
    # Rules (category -> display names, wildcards allowed) vs. current values. One object per app and
    # category, even when several patterns of that category match it.
    $rules = Get-WsConfig 'startmenu' 'category-rules.json'
    if ($null -eq $rules) { return }
    $apps = @(Get-SmVisibleApps)
    $seen = @{}
    foreach ($p in $rules.PSObject.Properties) {
        if ($p.Name -like '_*') { continue }
        if (-not $script:CategoryPrimary.Contains($p.Name)) { Write-Warning "Unknown category '$($p.Name)'"; continue }
        $target = $script:CategoryPrimary[$p.Name]
        foreach ($pattern in $p.Value) {
            foreach ($a in @($apps | Where-Object Name -like $pattern)) {
                $id = "$($a.AppID)|$($p.Name)"
                if ($seen.ContainsKey($id)) { continue }
                $seen[$id] = 1
                $cur = Get-SmTileCategory $a.AppID
                if ($cur -ne $target) {
                    [pscustomobject]@{ Name = $a.Name; AppID = $a.AppID; Current = $cur; Target = $target; Category = $p.Name }
                }
            }
        }
    }
}

function Get-SmUnmatchedRules {
    $rules = Get-WsConfig 'startmenu' 'category-rules.json'
    if ($null -eq $rules) { return }
    $names = @(Get-SmVisibleApps | ForEach-Object Name)
    foreach ($p in $rules.PSObject.Properties) {
        if ($p.Name -like '_*') { continue }
        foreach ($pattern in $p.Value) { if (-not @($names | Where-Object { $_ -like $pattern }).Count) { "$pattern ($($p.Name))" } }
    }
}

function Get-SmRuleOverlaps {
    # An app matched by rules of two categories would flip between them on every run.
    # Returns objects { Name; Categories } (names may contain ': ', so never parse a formatted string).
    $rules = Get-WsConfig 'startmenu' 'category-rules.json'
    if ($null -eq $rules) { return }
    $seen = @{}
    foreach ($a in @(Get-SmVisibleApps)) {
        $cats = @(foreach ($p in $rules.PSObject.Properties) {
                if ($p.Name -like '_*') { continue }
                if (@($p.Value | Where-Object { $a.Name -like $_ }).Count) { $p.Name }
            })
        if ($cats.Count -gt 1 -and -not $seen.ContainsKey($a.Name)) {
            $seen[$a.Name] = 1
            [pscustomobject]@{ Name = $a.Name; Categories = $cats }
        }
    }
}

function Invoke-SmCategories([switch]$Apply, [switch]$NoRestart, [string[]]$ExcludeNames = @()) {
    $diff = @(Get-SmCategoryDiff | Where-Object { $ExcludeNames -notcontains $_.Name })
    if ($Apply -and $diff.Count) {
        foreach ($d in $diff) { Set-SmTileCategory $d.AppID $d.Target }
        if (-not $NoRestart) { Get-Process StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force }
    }
    $diff
}

function Get-SmJunkReason($Shortcut, $Rules) {
    # Returns $null or { Class; Reason }. Classes in match order: remove, path, web, target, name.
    # target before name: 'Uninstall X' -> unins000.exe must get the autoFix class target, not name.
    $s = $Shortcut
    $hit = { param($c, $r) [pscustomobject]@{ Class = $c; Reason = $r } }
    if (@($Rules.keep) -contains $s.Rel) { return $null }
    $top = ($s.Rel -split '\\')[0]
    if ($s.Rel -match '\\' -and @($Rules.excludeFolders) -contains $top) { return $null }
    if (@($Rules.remove) -contains $s.Rel) { return & $hit 'remove' 'explicit remove list' }
    foreach ($p in @($Rules.pathPatterns)) { if ($s.Rel -match "(?i)$p") { return & $hit 'path' "path ~ $p" } }
    if ($Rules.webLinksAreJunk -and $s.Url -match '^https?://') { return & $hit 'web' 'web link' }
    if ($s.Target) { foreach ($p in @($Rules.targetPatterns)) { if ($s.Target -match "(?i)$p") { return & $hit 'target' "target ~ $p" } } }
    foreach ($p in @($Rules.namePatterns)) { if ($s.Name -match "(?i)$p") { return & $hit 'name' "name ~ $p" } }
    $null
}

function Invoke-SmJunk {
    # Finds junk shortcuts; with -Apply moves them to the quarantine state folder (all-users ones need admin).
    # -Classes limits what -Apply moves (the unattended -Fix passes junk-rules autoFix); the rest stays 'found'.
    # -Pinned: the pins as Get-SmPinnedList returns them, when the caller has read them already.
    param([switch]$Apply, [string[]]$Classes, [System.Collections.IDictionary]$Roots, [object[]]$Pinned)
    if ($Apply -and $Roots) { throw '-Roots is for testing only and cannot be combined with -Apply.' }
    if (-not $PSBoundParameters.ContainsKey('Pinned')) { $Pinned = @(Get-SmPinnedList) }
    $rules = Get-WsConfig 'startmenu' 'junk-rules.json'
    $isAdmin = Test-WsIsAdmin
    # One folder per run, so a shortcut that comes back never replaces the copy quarantined earlier.
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
    $shortcuts = if ($Roots) { Get-SmShortcut -Roots $Roots } else { Get-SmShortcut }
    # Pins reference the .lnk path: moving a pinned shortcut breaks the pin, so pinned junk is never moved.
    # Pinned and needs-admin are classified in dry runs too, so a check and a -Fix run report the same levels.
    $pinnedSet = @{}
    foreach ($p in @($Pinned)) { if ($p) { $pinnedSet[[Environment]::ExpandEnvironmentVariables("$p").ToLowerInvariant()] = 1 } }
    foreach ($s in $shortcuts) {
        $hit = Get-SmJunkReason $s $rules
        if (-not $hit) { continue }
        $reason = $hit.Reason
        $action = 'found'
        if ($pinnedSet.ContainsKey($s.Path.ToLowerInvariant())) {
            $action = 'skipped (pinned)'
        } elseif ($s.Scope -eq 'All' -and -not $isAdmin) {
            $action = 'skipped (needs admin)'
        } elseif ($Apply -and $Classes -and $Classes -notcontains $hit.Class) {
            # not auto-fixable: reported for review
        } elseif ($Apply) {
            # One shortcut that cannot be moved must not hide what happened to the others.
            try {
                $dst = Join-Path (Get-WsStateDir "quarantine\$stamp\$($s.Scope)") $s.Rel
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                # No -Force: an existing quarantined file is never overwritten.
                Move-Item -LiteralPath $s.Path -Destination $dst
                $action = 'quarantined'
                $dir = Split-Path -Parent $s.Path
                # Remove emptied folders up to the Programs root; stop on any listing error (never prompt).
                while ($dir -ne $s.Root) {
                    $left = @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop)
                    if ($left.Count) { break }
                    Remove-Item -LiteralPath $dir -Force -ErrorAction Stop
                    $dir = Split-Path -Parent $dir
                }
            } catch {
                # After the move only the folder cleanup can fail; an empty folder left behind is harmless.
                if ($action -ne 'quarantined') { $action = "failed: $($_.Exception.Message)" }
            }
        }
        [pscustomobject]@{ Scope = $s.Scope; Rel = $s.Rel; Class = $hit.Class; Reason = $reason; Action = $action }
    }
}

function Save-SmPinSnapshot {
    # Writes the current pins to the state folder; copying them into the host config is a deliberate step.
    $pins = @(Get-SmPinnedList)
    $file = Join-Path (Get-WsStateDir 'snapshots') 'desired-pins.json'
    [ordered]@{ pins = $pins } | ConvertTo-Json | Set-Content -LiteralPath $file -Encoding UTF8
    [pscustomobject]@{ Count = $pins.Count; Path = $file; Target = "hosts/$(Get-WsHostName)/windows/startmenu/desired-pins.json" }
}

function Get-StartMenuHealth([switch]$Fix) {
    $health = Get-WsConfig 'startmenu' 'health.json'
    $minSize = Get-WsConfigValue $health 'minCategorySize' 3
    $allowOther = @(Get-WsConfigValue $health 'allowOther' @())
    $allowDup = @(Get-WsConfigValue $health 'allowDuplicates' @())

    # The pins are read once, before the categories fix: that fix restarts StartMenuExperienceHost,
    # and an export in the following seconds fails with "Element not found" (observed). A category
    # change does not change the pins.
    $pinned = @()
    $pinError = $null
    try { $pinned = @(Get-SmPinnedList) } catch { $pinError = $_.Exception.Message }

    # categories (FAIL, fixable)
    if ($null -eq (Get-WsConfig 'startmenu' 'category-rules.json')) {
        New-WsSkip 'categories' 'no category-rules.json for this host'
    } else {
        $overlaps = @(Get-SmRuleOverlaps)
        New-WsResult 'rule-overlap' 'FAIL' @($overlaps | ForEach-Object { "$($_.Name): $($_.Categories -join ', ')" }) `
            'App matched by rules of more than one category (not applied)'
        # Overlapping apps are left alone, so they cannot flip-flop and restart Start on every run.
        $overlapNames = @($overlaps | ForEach-Object Name)
        $diff = @(Invoke-SmCategories -Apply:$Fix -ExcludeNames $overlapNames)
        $fmt = @($diff | ForEach-Object { "$($_.Name): $($_.Current) -> $($_.Target) ($($_.Category))" })
        if ($Fix) { New-WsResult 'categories' 'FAIL' @() 'Category differs from rules' -Fixed $diff.Count -FixedItems $fmt }
        else { New-WsResult 'categories' 'FAIL' $fmt 'Category differs from rules' }
        New-WsResult 'stale-rules' 'WARN' @(Get-SmUnmatchedRules) 'Category rule matches no installed app'
    }

    # start-layout (FAIL): without the pins no junk shortcut can be moved (it might be pinned, and
    # moving it breaks the pin) and no pin can be checked, so those are skipped.
    New-WsResult 'start-layout' 'FAIL' @($pinError) 'Start pins could not be read (junk and pin checks skipped)'
    if ($pinError) {
        foreach ($c in 'junk', 'junk-admin', 'junk-pinned') { New-WsSkip $c 'Start pins unreadable (see start-layout)' }
    } else {
        # junk (FAIL; -Fix quarantines only the autoFix classes, the rest needs a reviewed -Apply; all-users needs admin -> WARN)
        $autoFix = @(Get-WsConfigValue (Get-WsConfig 'startmenu' 'junk-rules.json') 'autoFix' @())
        $junk = @(Invoke-SmJunk -Apply:($Fix -and $autoFix.Count -gt 0) -Classes $autoFix -Pinned $pinned)
        $moved = @($junk | Where-Object Action -eq 'quarantined' | ForEach-Object { "[$($_.Scope)] $($_.Rel)" })
        New-WsResult 'junk' 'FAIL' @($junk | Where-Object { $_.Action -eq 'found' -or $_.Action -like 'failed: *' } |
                ForEach-Object { "[$($_.Scope)] $($_.Rel) ($($_.Reason))$(if ($_.Action -ne 'found') { " $($_.Action)" })" }) `
            'Junk shortcuts present: review, then Invoke-StartMenuJunk.ps1 -Apply (or add the app to keep)' -Fixed $moved.Count -FixedItems $moved
        New-WsResult 'junk-admin' 'WARN' @($junk | Where-Object Action -eq 'skipped (needs admin)' | ForEach-Object { "[$($_.Scope)] $($_.Rel)" }) `
            'All-users junk needs admin: run Invoke-StartMenuJunk.ps1 -Apply elevated, from the repository checkout'
        New-WsResult 'junk-pinned' 'WARN' @($junk | Where-Object Action -eq 'skipped (pinned)' | ForEach-Object { "[$($_.Scope)] $($_.Rel)" }) `
            'Junk shortcut is pinned, so it was not moved: unpin it or add it to keep'
    }

    # broken shortcuts (FAIL)
    $broken = @(Get-SmShortcut | Where-Object { $_.Target -and -not (Test-Path -LiteralPath $_.Target) } |
        ForEach-Object { "[$($_.Scope)] $($_.Rel) -> $($_.Target)" })
    New-WsResult 'broken' 'FAIL' $broken 'Shortcut target missing'

    # pins (FAIL)
    if ($pinError) {
        foreach ($c in 'pinned-links', 'pins') { New-WsSkip $c 'Start pins unreadable (see start-layout)' }
    } else {
        New-WsResult 'pinned-links' 'FAIL' @($pinned | Where-Object {
                $_ -like '*.lnk' -and -not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($_))) }) `
            'Pinned shortcut file no longer exists'
        $desired = @(Get-WsConfigValue (Get-WsConfig 'startmenu' 'desired-pins.json') 'pins' @())
        if ($desired.Count) {
            $pinDiff = @(Compare-Object $desired $pinned | ForEach-Object {
                    "$(if ($_.SideIndicator -eq '<=') { 'missing' } else { 'extra' }): $($_.InputObject)" })
            New-WsResult 'pins' 'FAIL' $pinDiff 'Pinned set differs from desired-pins.json (Start drops pins silently)'
        } else {
            New-WsSkip 'pins' 'no desired pins declared (Test-WindowsHealth.ps1 -SnapshotPins)'
        }
    }

    # uncategorized / thin / duplicates (WARN)
    $apps = @(Get-SmVisibleApps | ForEach-Object {
            [pscustomobject]@{ Name = $_.Name; AppID = $_.AppID; Group = (Get-SmCategoryGroup (Get-SmTileCategory $_.AppID)) } })
    New-WsResult 'uncategorized' 'WARN' @($apps | Where-Object { ($null -eq $_.Group -or $_.Group -eq 'Other') -and $allowOther -notcontains $_.Name } |
            Sort-Object Name | ForEach-Object { "$($_.Name)  [$($_.AppID)]" }) `
        'Visible app in Other without rule (add it to category-rules.json or allowOther)'
    New-WsResult 'thin' 'WARN' @($apps | Where-Object { $_.Group -and $_.Group -ne 'Other' } | Group-Object Group |
            Where-Object Count -lt $minSize | ForEach-Object { "$($_.Name): $($_.Count) app(s): $(($_.Group | ForEach-Object Name) -join ', ')" }) `
        "Category below $minSize apps is hidden by Windows"
    New-WsResult 'duplicates' 'WARN' @($apps | Group-Object Name | Where-Object { $_.Count -gt 1 -and $allowDup -notcontains $_.Name } |
            ForEach-Object { "$($_.Name): $(($_.Group | ForEach-Object AppID) -join ' | ')" }) `
        'Same name for different apps (often two installs)'
}

Export-ModuleMember -Function Get-Sm*, Set-SmTileCategory, Invoke-Sm*, Save-SmPinSnapshot, Get-StartMenuHealth
