# AI tooling on native Windows: deploys the Nix-built Windows AI bundle
# (home/features/ai/windows-bundle.nix, flake output windows-ai-bundle-<host>) into the user
# profile as owned files, and keeps them in sync.
#
# Ownership model: every root the bundle manifest lists (a file such as .claude/CLAUDE.md, or a
# directory such as .claude/skills/<name>) is one unit. A root is owned once this module has
# deployed or adopted it; the owned roots and files are recorded in windows-state\ai\state.json.
# Owned roots are compared byte for byte and repaired by -Fix; a root that left the bundle is
# moved to quarantine, never deleted. For a directory root only the files this module deployed
# move: files the user added inside stay in place, with the folders that hold them. Anything
# else in the profile is never written: an existing path at a root name that is not owned is a
# collision (WARN) unless its content is already identical, in which case it is adopted.
# Junctions and symbolic links are never entered, moved or replaced, at a root or anywhere below
# it (Orca links its skills into ~\.claude\skills that way): a managed path that runs through
# one is a collision.
#
# Runs on Windows PowerShell 5.1 (the scheduled task) and PowerShell 7.
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
# Modules do not inherit the caller's script-scope preference: without this, interactive runs continue past errors.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

$script:SchemaVersion = 1
$script:TmpSuffix = '.nix-dotfiles-tmp'
$script:LockTimeoutSec = 120

function Get-AiHomeRoot {
    # Where the bundle's home/ tree is deployed. Tests point this at a temporary folder.
    if ($env:NIX_DOTFILES_WINDOWS_AI_HOME) { return $env:NIX_DOTFILES_WINDOWS_AI_HOME }
    $env:USERPROFILE
}

function Get-AiBundleDir {
    # The bundle install.ps1 mirrored (<install root>\ai-bundle). From a repository checkout the
    # install root is the checkout, so fall back to the installed copy.
    if ($env:NIX_DOTFILES_WINDOWS_AI_BUNDLE) { return $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE }
    $installed = Join-Path (Get-WsInstallRoot) 'ai-bundle'
    if (Test-Path -LiteralPath $installed) { return $installed }
    Join-Path $env:LOCALAPPDATA 'nix-dotfiles\windows\ai-bundle'
}

function Enter-AiLock([int]$TimeoutSec = $script:LockTimeoutSec) {
    # One writer at a time: the scheduled task and a manual -Fix or uninstall would otherwise see
    # each other's half-written roots as collisions. An open file handle, so a killed run releases
    # it. Returns the handle; the caller disposes it. install.ps1 -Unattended takes it too while it
    # swaps the installed tree (and with it the bundle a -Fix copies from).
    $path = Join-Path (Get-WsStateDir 'ai') 'lock'
    $until = (Get-Date).AddSeconds($TimeoutSec)
    while ($true) {
        try { return [IO.File]::Open($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
        catch [IO.IOException] {
            if ((Get-Date) -ge $until) { throw "another run is changing the AI files (lock $path held for $TimeoutSec s); nothing was changed, try again later" }
            Start-Sleep -Milliseconds 250
        }
    }
}

function Write-AiUtf8File([string]$Path, [string]$Text) {
    # Byte-exact UTF-8 without BOM on both shells (5.1's Set-Content -Encoding UTF8 adds a BOM),
    # written to a temporary file first so a reader never sees half a file.
    $tmp = "$Path$($script:TmpSuffix)"
    [IO.File]::WriteAllText($tmp, $Text, (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function ConvertTo-AiRelPath([string]$Rel, [string]$Where = 'the bundle manifest') {
    # Manifest roots are forward-slash paths relative to the profile, state.json entries the same
    # with backslashes. Refuse anything that could leave it: absolute paths, drive letters, empty
    # or '..' segments.
    $p = $Rel -replace '/', '\'
    if (-not $p -or $p.StartsWith('\') -or $p.Contains(':') -or $p.EndsWith('\')) { throw "invalid path '$Rel' in $Where" }
    foreach ($seg in $p.Split('\')) { if ($seg -eq '' -or $seg -eq '.' -or $seg -eq '..') { throw "invalid path '$Rel' in $Where" } }
    $p
}

function Get-AiAttributes([string]$Path) {
    # File attributes, or $null if nothing (not even a dangling link) is there.
    try { [IO.File]::GetAttributes($Path) } catch { $null }
}

function Test-AiIsReparse([string]$Path) {
    $a = Get-AiAttributes $Path
    $null -ne $a -and ($a -band [IO.FileAttributes]::ReparsePoint)
}

function Get-AiReparseAncestor([string]$HomeRoot, [string]$Rel) {
    # The first existing component below the home root, down to the root itself, that is a
    # junction or symbolic link; writing through it would change files this module does not own.
    $p = $HomeRoot
    foreach ($seg in $Rel.Split('\')) {
        $p = Join-Path $p $seg
        $a = Get-AiAttributes $p
        if ($null -eq $a) { return $null }
        if ($a -band [IO.FileAttributes]::ReparsePoint) { return $p }
    }
    $null
}

function Get-AiTreeEntries([string]$Dir) {
    # Relative paths of every file below $Dir, unsorted. Junctions and symbolic links are listed
    # as entries and never entered (Get-ChildItem -Recurse follows them on 5.1).
    $out = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push('')
    while ($stack.Count) {
        $rel = $stack.Pop()
        $full = if ($rel) { Join-Path $Dir $rel } else { $Dir }
        foreach ($entry in [IO.Directory]::GetFileSystemEntries($full)) {
            $name = [IO.Path]::GetFileName($entry)
            $r = if ($rel) { "$rel\$name" } else { $name }
            $a = [IO.File]::GetAttributes($entry)
            if (($a -band [IO.FileAttributes]::Directory) -and -not ($a -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push($r) }
            else { $out.Add($r) }
        }
    }
    $out.ToArray()  # unrolled: callers collect with @()
}

function Test-AiTmpName([string]$Rel) { $Rel.EndsWith($script:TmpSuffix, [StringComparison]::OrdinalIgnoreCase) }

function Get-AiTreeFiles([string]$Dir) {
    # Get-AiTreeEntries sorted ordinally, without the temporary files of an interrupted copy
    # (Copy-AiFile, Write-AiUtf8File); Remove-AiTmpLeftovers deletes those.
    $arr = @(Get-AiTreeEntries $Dir | Where-Object { -not (Test-AiTmpName $_) })
    [Array]::Sort($arr, [StringComparer]::OrdinalIgnoreCase)
    $arr  # unrolled: callers collect with @()
}

function Remove-AiTmpLeftovers([string]$Dir) {
    # Deletes the temporary files an interrupted copy left below $Dir: this module's own partial
    # writes, never a user file (Test-AiTmpName) and never a junction or symbolic link.
    foreach ($r in @(Get-AiTreeEntries $Dir | Where-Object { Test-AiTmpName $_ })) {
        $p = Join-Path $Dir $r
        $a = Get-AiAttributes $p
        if ($null -eq $a -or ($a -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory))) { continue }
        [IO.File]::SetAttributes($p, [IO.FileAttributes]::Normal)
        [IO.File]::Delete($p)
    }
}

function Test-AiTreeHasReparse([string]$Dir) {
    # True when a junction or symbolic link sits anywhere below $Dir. Such a tree is never moved:
    # Move-Item across volumes copies through the link and deletes what it points to.
    foreach ($r in @(Get-AiTreeEntries $Dir)) { if (Test-AiIsReparse (Join-Path $Dir $r)) { return $true } }
    $false
}

function Remove-AiEmptyDirs([string]$Dir) {
    # Deletes $Dir and the folders below it that hold nothing, deepest first. Never enters or
    # deletes a junction; a folder with any entry left (a user file, a link) stays.
    foreach ($sub in [IO.Directory]::GetDirectories($Dir)) { if (-not (Test-AiIsReparse $sub)) { Remove-AiEmptyDirs $sub } }
    if (@([IO.Directory]::GetFileSystemEntries($Dir)).Count -eq 0) { [IO.Directory]::Delete($Dir) }
}

function Get-AiFileInTheWay([string]$HomeRoot, [string]$Rel) {
    # The parent of $Rel (relative path) that exists as a file, so $Rel cannot be created; or $null.
    $parts = $Rel.Split('\')
    for ($i = 1; $i -lt $parts.Count; $i++) {
        $p = $parts[0..($i - 1)] -join '\'
        $a = Get-AiAttributes (Join-Path $HomeRoot $p)
        if ($null -eq $a) { return $null }
        if (-not ($a -band [IO.FileAttributes]::Directory)) { return $p }
    }
    $null
}

function Test-AiSameFile([string]$Expected, [string]$Actual) {
    $e = New-Object IO.FileInfo $Expected
    $a = New-Object IO.FileInfo $Actual
    if (-not $a.Exists -or (Test-AiIsReparse $Actual) -or $e.Length -ne $a.Length) { return $false }
    (Get-AiFileHash $Expected) -eq (Get-AiFileHash $Actual)
}

function Get-AiFileHash([string]$Path) {
    # SHA256 through .NET: an unreadable (locked) file throws, which Invoke-AiSync turns into a
    # finding for that root; Get-FileHash would only write a non-terminating error and return
    # nothing.
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try { [BitConverter]::ToString($sha.ComputeHash($fs)) }
    finally { $fs.Dispose(); $sha.Dispose() }
}

function Copy-AiFile([string]$Source, [string]$Destination) {
    # Byte-exact copy. Store files arrive read-only over \\wsl.localhost; an owned copy must stay
    # replaceable, so attributes are reset to Normal.
    $dir = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir -ErrorAction Stop | Out-Null }
    $tmp = "$Destination$($script:TmpSuffix)"
    if ($null -ne (Get-AiAttributes $tmp)) { [IO.File]::SetAttributes($tmp, [IO.FileAttributes]::Normal) }
    [IO.File]::Copy($Source, $tmp, $true)
    [IO.File]::SetAttributes($tmp, [IO.FileAttributes]::Normal)
    if ($null -ne (Get-AiAttributes $Destination)) {
        [IO.File]::SetAttributes($Destination, [IO.FileAttributes]::Normal)
        [IO.File]::Delete($Destination)
    }
    [IO.File]::Move($tmp, $Destination)
}

function Get-AiQuarantineDir {
    # One folder per run, as the start menu junk quarantine does (Invoke-SmJunk); Invoke-AiSync and
    # Uninstall-AiFiles reset the stamp, so every file of one run lands in the same folder.
    if (-not $script:AiRunStamp) { $script:AiRunStamp = Get-Date -Format 'yyyy-MM-dd_HHmmss' }
    Get-WsStateDir ("quarantine\{0}\ai" -f $script:AiRunStamp)
}

function Move-AiToQuarantine([string]$Path, [string]$Rel) {
    # Never delete: managed files that are replaced or pruned go to the state folder's quarantine.
    $dst = Join-Path (Get-AiQuarantineDir) $Rel
    if ($null -ne (Get-AiAttributes $dst)) { $dst = '{0}.{1}' -f $dst, (Get-Date -Format 'HHmmssfff') }
    $parent = Split-Path -Parent $dst
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent -ErrorAction Stop | Out-Null }
    # -ErrorAction Stop: a locked file must fail this root, not continue with a half-done replace.
    Move-Item -LiteralPath $Path -Destination $dst -Force -ErrorAction Stop
    $dst
}

function Read-AiManifest([string]$Bundle) {
    # Validated view of manifest.json: RepoRev, and per target its roots (Windows relative
    # paths, each present in the bundle) and MCP server names. Throws on anything malformed.
    $path = Join-Path $Bundle 'manifest.json'
    $m = Read-WsJson $path
    if ($null -eq $m) { throw "no manifest.json in $Bundle" }
    $names = @($m.PSObject.Properties.Name)
    if ($names -notcontains 'schemaVersion' -or $m.schemaVersion -ne $script:SchemaVersion) {
        throw "manifest.json schemaVersion is not $($script:SchemaVersion); update the Windows modules (install.ps1) together with the bundle"
    }
    if ($names -notcontains 'targets' -or $null -eq $m.targets) { throw 'manifest.json has no targets' }
    $targets = [ordered]@{}
    foreach ($t in $m.targets.PSObject.Properties) {
        $tnames = @($t.Value.PSObject.Properties.Name)
        $roots = @(if ($tnames -contains 'roots') { @($t.Value.roots) | ForEach-Object { ConvertTo-AiRelPath $_ } })
        foreach ($r in $roots) {
            if ($null -eq (Get-AiAttributes (Join-Path (Join-Path $Bundle 'home') $r))) { throw "root $r is listed in manifest.json but missing from the bundle" }
        }
        $mcp = @(if ($tnames -contains 'mcpServers') { @($t.Value.mcpServers) })
        # Absent in bundles built before the ai-mcp-tools check.
        $programs = @(if ($tnames -contains 'mcpPrograms') { @($t.Value.mcpPrograms) })
        $targets[$t.Name] = [pscustomobject]@{ Roots = $roots; McpServers = $mcp; McpPrograms = $programs }
    }
    [pscustomobject]@{
        RepoRev = $(if ($names -contains 'repoRev') { "$($m.repoRev)" } else { '' })
        Host    = $(if ($names -contains 'host') { "$($m.host)" } else { '' })
        Targets = $targets
    }
}

# State paths are computed without creating windows-state\ai, so a dry run (the read-only
# `windows-apply.sh --check`) leaves no trace; the writers create it.
function Get-AiStatePath { Join-Path (Join-Path (Get-WsStateDir) 'ai') 'state.json' }

function Read-AiState {
    # The owned roots and files of the last -Fix. A missing or corrupt state owns nothing, so
    # nothing is pruned on a guess; identical content is adopted again on the next -Fix. Corrupt
    # says why a state that exists holds no usable content; a file that cannot be read at all
    # (locked, denied) throws, because overwriting it later would forget what is owned. Entries
    # get the same path validation as manifest roots: one that could leave the profile is never
    # owned (listed in Invalid), so prune and uninstall cannot act on it.
    $s = $null; $corrupt = ''
    $path = Get-AiStatePath
    if ($null -ne (Get-AiAttributes $path)) {
        $text = [IO.File]::ReadAllText($path)
        try { $s = $text | ConvertFrom-Json } catch { $corrupt = $_.Exception.Message }
        if (-not $corrupt -and ($null -eq $s -or $null -eq $s.PSObject.Properties['roots'] -or $null -eq $s.PSObject.Properties['files'])) {
            $s = $null; $corrupt = 'it has no roots and files lists'
        }
    }
    $roots = New-Object System.Collections.Generic.List[string]
    $files = New-Object System.Collections.Generic.List[string]
    $invalid = New-Object System.Collections.Generic.List[string]
    if ($null -ne $s) {
        foreach ($k in @('roots', 'files')) {
            foreach ($e in @($s.$k | Where-Object { $_ })) {
                try { $p = ConvertTo-AiRelPath "$e" 'windows-state\ai\state.json' } catch { $invalid.Add("$e"); continue }
                if ($k -eq 'roots') { $roots.Add($p) } else { $files.Add($p) }
            }
        }
    }
    [pscustomobject]@{ Roots = $roots.ToArray(); Files = $files.ToArray(); Invalid = $invalid.ToArray(); Corrupt = $corrupt }
}

function Write-AiState([string[]]$Roots, [string[]]$Files, [string]$BundleRev) {
    $state = [ordered]@{
        schemaVersion = $script:SchemaVersion; bundleRev = $BundleRev; updated = (Get-Date -Format s)
        roots = @($Roots | Sort-Object -Unique); files = @($Files | Sort-Object -Unique)
    }
    $null = Get-WsStateDir 'ai'
    Write-AiUtf8File (Get-AiStatePath) ($state | ConvertTo-Json -Depth 4)
}

function Get-AiDesiredRoots($Manifest, [string]$Bundle, [string[]]$SkipTargets) {
    # One entry per root of every target not skipped by the host's deploy policy.
    foreach ($t in $Manifest.Targets.Keys) {
        if ($SkipTargets -contains $t) { continue }
        foreach ($r in $Manifest.Targets[$t].Roots) {
            $src = Join-Path (Join-Path $Bundle 'home') $r
            $isDir = [bool]((Get-AiAttributes $src) -band [IO.FileAttributes]::Directory)
            $files = @(if ($isDir) { Get-AiTreeFiles $src | ForEach-Object { "$r\$_" } } else { $r })
            [pscustomobject]@{ Rel = $r; Target = $t; Source = $src; IsDir = $isDir; Files = $files }
        }
    }
}

function Test-AiSameRoot($Root, [string]$HomeRoot, [string]$BundleHome) {
    # True when the profile already holds exactly the bundle's content for this root.
    $dst = Join-Path $HomeRoot $Root.Rel
    $a = Get-AiAttributes $dst
    if ($null -eq $a) { return $false }
    if ([bool]($a -band [IO.FileAttributes]::Directory) -ne $Root.IsDir) { return $false }
    if (-not $Root.IsDir) { return Test-AiSameFile $Root.Source $dst }
    # Same file list first: a junction inside is an entry of its own and never matches a file
    # path below it, so nothing is read through a link.
    $have = @(Get-AiTreeFiles $dst | ForEach-Object { "$($Root.Rel)\$_" })
    if ($have.Count -ne $Root.Files.Count) { return $false }
    for ($i = 0; $i -lt $have.Count; $i++) { if ($have[$i] -ne $Root.Files[$i]) { return $false } }
    foreach ($f in $Root.Files) {
        if (-not (Test-AiSameFile (Join-Path $BundleHome $f) (Join-Path $HomeRoot $f))) { return $false }
    }
    $true
}

function Remove-AiOwnedRoot([string]$HomeRoot, [string]$Rel, $OwnedFiles) {
    # Moves what this module deployed under one owned root to quarantine. A file root moves as a
    # whole. A directory root moves only the files state.json lists as owned: files the user
    # added inside stay in place, and so do the folders that still hold them. Nothing below the
    # root is entered or moved through a junction or symbolic link. The caller has checked the
    # root and its ancestors (Get-AiReparseAncestor). Returns Quarantine, Moved and Kept.
    $dst = Join-Path $HomeRoot $Rel
    $qdir = Join-Path (Get-AiQuarantineDir) $Rel
    if (-not ((Get-AiAttributes $dst) -band [IO.FileAttributes]::Directory)) {
        return [pscustomobject]@{ Quarantine = (Move-AiToQuarantine $dst $Rel); Moved = 1; Kept = @() }
    }
    Remove-AiTmpLeftovers $dst
    $moved = 0
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($f in @(Get-AiTreeFiles $dst)) {
        $full = Join-Path $dst $f
        $frel = "$Rel\$f"
        if ($OwnedFiles.Contains($frel) -and -not (Test-AiIsReparse $full)) { $null = Move-AiToQuarantine $full $frel; $moved++ }
        else { $kept.Add($frel) }
    }
    Remove-AiEmptyDirs $dst
    [pscustomobject]@{ Quarantine = $qdir; Moved = $moved; Kept = $kept.ToArray() }
}

function Invoke-AiSync {
    # Compares the profile with the bundle; with -Fix makes them equal. Returns the raw findings:
    # Drift (FAIL items left), Fixed, Collisions (WARN), and the state it would record.
    param([Parameter(Mandatory)]$Manifest, [Parameter(Mandatory)][string]$Bundle, [string[]]$SkipTargets = @(),
        [ValidateSet('warn', 'quarantine')][string]$Collision = 'warn', [switch]$Fix)
    $script:AiRunStamp = $null
    $homeRoot = Get-AiHomeRoot
    $state = Read-AiState
    $ownedRoots = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in $state.Roots) { [void]$ownedRoots.Add(($r -replace '/', '\')) }
    $ownedFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($f in $state.Files) { [void]$ownedFiles.Add(($f -replace '/', '\')) }

    $drift = New-Object System.Collections.Generic.List[string]
    $fixed = New-Object System.Collections.Generic.List[string]
    $collisions = New-Object System.Collections.Generic.List[string]
    $newRoots = New-Object System.Collections.Generic.List[string]
    $newFiles = New-Object System.Collections.Generic.List[string]
    $processed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $desired = @(Get-AiDesiredRoots $Manifest $Bundle $SkipTargets)
    $desiredRels = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($d in $desired) { [void]$desiredRels.Add($d.Rel) }
    $bundleHome = Join-Path $Bundle 'home'
    foreach ($e in $state.Invalid) { $collisions.Add("windows-state\ai\state.json lists '$e', which is not a path inside the profile (ignored, never pruned)") }
    if ($state.Corrupt) {
        $note = "windows-state\ai\state.json is corrupt ($($state.Corrupt)): ownership is rebuilt from identical content only"
        if ($Fix) {
            $bad = '{0}.corrupt-{1}' -f (Get-AiStatePath), (Get-Date -Format 'yyyy-MM-dd_HHmmss')
            Move-Item -LiteralPath (Get-AiStatePath) -Destination $bad
            $note += "; the corrupt file is kept as $bad"
        }
        $collisions.Add($note)
    }

    # Keeps an owned root and its owned files in the next state as they were: used when a root
    # could not be handled, so a failure never turns owned files into collisions or forgets prunes.
    $keepRoot = {
        param([string]$Rel)
        if (-not $ownedRoots.Contains($Rel) -and $newRoots -notcontains $Rel) { return }
        if ($newRoots -notcontains $Rel) { $newRoots.Add($Rel) }
        foreach ($f in $ownedFiles) { if ($f -eq $Rel -or $f.StartsWith("$Rel\", [StringComparison]::OrdinalIgnoreCase)) { $newFiles.Add($f) } }
    }

    if ($Fix) {
        # Record everything this run is about to create before creating it: a killed run (power
        # loss, the task's time limit) skips the finally below, and the next run must recognize
        # half-written roots as its own instead of reporting them as collisions forever.
        $preRoots = @($desired | Where-Object {
                -not $ownedRoots.Contains($_.Rel) -and $null -eq (Get-AiAttributes (Join-Path $homeRoot $_.Rel)) -and -not (Get-AiReparseAncestor $homeRoot $_.Rel) } |
                ForEach-Object { $_.Rel })
        $preFiles = @($desired | Where-Object { $ownedRoots.Contains($_.Rel) -or $preRoots -contains $_.Rel } | ForEach-Object { $_.Files } |
                Where-Object { -not $ownedFiles.Contains($_) -and $null -eq (Get-AiAttributes (Join-Path $homeRoot $_)) })
        if ($preRoots.Count -or $preFiles.Count) { Write-AiState (@($ownedRoots) + $preRoots) (@($ownedFiles) + $preFiles) $Manifest.RepoRev }
    }

    try {
        foreach ($d in $desired) {
            try {
                $dst = Join-Path $homeRoot $d.Rel
                $link = Get-AiReparseAncestor $homeRoot $d.Rel
                if ($link) {
                    $collisions.Add("$($d.Rel): $link is a junction or symbolic link (left alone)")
                    continue
                }
                $owned = $ownedRoots.Contains($d.Rel)
                $attr = Get-AiAttributes $dst
                $isDirNow = $null -ne $attr -and [bool]($attr -band [IO.FileAttributes]::Directory)
                if (-not $owned -and $null -ne $attr) {
                    if (Test-AiSameRoot $d $homeRoot $bundleHome) {
                        # Identical content (for example after the state file was lost): adopt it.
                        $newRoots.Add($d.Rel); foreach ($f in $d.Files) { $newFiles.Add($f) }
                        continue
                    }
                    if ($Collision -eq 'quarantine' -and $Fix -and -not ($isDirNow -and (Test-AiTreeHasReparse $dst))) {
                        $q = Move-AiToQuarantine $dst $d.Rel
                        $fixed.Add("$($d.Rel): unmanaged content moved to $q")
                        $attr = $null
                    } else {
                        $why = if ($isDirNow -and $Collision -eq 'quarantine' -and (Test-AiTreeHasReparse $dst)) { 'it contains a junction or symbolic link, so it is never moved' } else { 'move it away, or set collision to quarantine in ai\ai.json' }
                        $collisions.Add("$($d.Rel) exists and is not managed (left alone; $why)")
                        continue
                    }
                }
                # From here on the root is ours.
                $newRoots.Add($d.Rel)
                if ($Fix) {
                    if ($null -ne $attr -and $isDirNow) { Remove-AiTmpLeftovers $dst }
                    $tmpLeft = "$dst$($script:TmpSuffix)"
                    $ta = Get-AiAttributes $tmpLeft
                    if ($null -ne $ta -and -not ($ta -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory))) {
                        [IO.File]::SetAttributes($tmpLeft, [IO.FileAttributes]::Normal); [IO.File]::Delete($tmpLeft)
                    }
                }
                if ($null -ne $attr -and $isDirNow -ne $d.IsDir) {
                    if (-not $Fix) { $drift.Add("$($d.Rel): is a $(if ($d.IsDir) { 'file' } else { 'directory' }), the bundle has a $(if ($d.IsDir) { 'directory' } else { 'file' })"); continue }
                    if ($isDirNow -and (Test-AiTreeHasReparse $dst)) {
                        & $keepRoot $d.Rel
                        $collisions.Add("$($d.Rel): is a directory holding a junction or symbolic link, the bundle has a file (left alone)")
                        continue
                    }
                    $q = Move-AiToQuarantine $dst $d.Rel
                    $fixed.Add("$($d.Rel): replaced (file/directory mismatch, previous in $q)")
                    $attr = $null
                }
                if ($null -eq $attr) {
                    # A root that is not there yet: one finding for the whole root, not one per file.
                    foreach ($f in $d.Files) { $newFiles.Add($f) }
                    if ($Fix) {
                        foreach ($f in $d.Files) { Copy-AiFile (Join-Path $bundleHome $f) (Join-Path $homeRoot $f) }
                        $fixed.Add("$($d.Rel): deployed ($($d.Files.Count) file(s))")
                    } else { $drift.Add("$($d.Rel): missing ($($d.Files.Count) file(s))") }
                    continue
                }
                # Prune before copying: a path can change between file and folder from one bundle to the next.
                if ($d.IsDir -and $null -ne (Get-AiAttributes $dst)) {
                    $want = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                    foreach ($f in $d.Files) { [void]$want.Add($f) }
                    foreach ($have in @(Get-AiTreeFiles $dst | ForEach-Object { "$($d.Rel)\$_" })) {
                        if ($want.Contains($have)) { continue }
                        $full = Join-Path $homeRoot $have
                        if (Test-AiIsReparse $full) {
                            $collisions.Add("$have`: junction or symbolic link inside a managed directory (left alone)")
                        } elseif ($ownedFiles.Contains($have)) {
                            if ($Fix) { $q = Move-AiToQuarantine $full $have; $fixed.Add("$have`: pruned (no longer in the bundle, moved to $q)") }
                            else { $newFiles.Add($have); $drift.Add("$have`: no longer in the bundle") }
                        } else {
                            $collisions.Add("$have`: unmanaged file inside a managed directory (left alone)")
                        }
                    }
                }
                foreach ($f in $d.Files) {
                    # Every path component below the profile, not just the root: a junction inside
                    # an owned directory would otherwise let a compare, quarantine or copy reach
                    # files outside the profile.
                    $flink = Get-AiReparseAncestor $homeRoot $f
                    if ($flink) {
                        if ($ownedFiles.Contains($f)) { $newFiles.Add($f) }
                        $collisions.Add("$f`: $flink is a junction or symbolic link (left alone)")
                        continue
                    }
                    $src = Join-Path $bundleHome $f
                    $target = Join-Path $homeRoot $f
                    $block = Get-AiFileInTheWay $homeRoot $f
                    if ($block -and -not $ownedFiles.Contains($block)) {
                        $collisions.Add("$f`: $block is an unmanaged file where the bundle has a folder (left alone)")
                        continue
                    }
                    $tattr = Get-AiAttributes $target
                    if ($null -ne $tattr -and ($tattr -band [IO.FileAttributes]::Directory)) {
                        # The bundle has a file where the profile has a folder: ours when it holds nothing but owned files.
                        $foreign = @(Get-AiTreeFiles $target | Where-Object { -not $ownedFiles.Contains("$f\$_") -or (Test-AiIsReparse (Join-Path $target $_)) })
                        $mine = -not $foreign.Count
                        if ($mine -and $Fix) { Remove-AiEmptyDirs $target; $tattr = Get-AiAttributes $target }
                    } elseif ($null -ne $tattr) {
                        if (Test-AiSameFile $src $target) { $newFiles.Add($f); continue }
                        $mine = $ownedFiles.Contains($f)
                    }
                    if ($null -eq $tattr) {
                        $newFiles.Add($f)
                        if ($Fix) { Copy-AiFile $src $target; $fixed.Add("$f`: created") } else { $drift.Add("$f`: missing") }
                    } elseif ($mine) {
                        $newFiles.Add($f)
                        if ($Fix) {
                            $q = Move-AiToQuarantine $target $f
                            Copy-AiFile $src $target
                            $fixed.Add("$f`: restored (previous in $q)")
                        } else { $drift.Add("$f`: differs from the bundle") }
                    } elseif ($Collision -eq 'quarantine' -and $Fix -and -not (($tattr -band [IO.FileAttributes]::Directory) -and (Test-AiTreeHasReparse $target))) {
                        $q = Move-AiToQuarantine $target $f
                        $newFiles.Add($f)
                        Copy-AiFile $src $target
                        $fixed.Add("$f`: created (unmanaged content moved to $q)")
                    } else {
                        $collisions.Add("$f exists and is not managed, the bundle has a file of that name (left alone)")
                    }
                }
            } catch {
                & $keepRoot $d.Rel
                $drift.Add("$($d.Rel): could not be checked or repaired, retried on the next run ($($_.Exception.Message))")
            } finally {
                [void]$processed.Add($d.Rel)
            }
        }

        # Owned roots the bundle (or the deploy policy) no longer has: prune to quarantine.
        foreach ($r in @($ownedRoots)) {
            if ($desiredRels.Contains($r)) { continue }
            try {
                $dst = Join-Path $homeRoot $r
                if ($null -eq (Get-AiAttributes $dst)) { continue }
                $link = Get-AiReparseAncestor $homeRoot $r
                if ($link) { $collisions.Add("$r`: $link is a junction or symbolic link now (no longer managed, left alone)"); continue }
                if ($Fix) {
                    $p = Remove-AiOwnedRoot $homeRoot $r $ownedFiles
                    $kept = if ($p.Kept.Count) { "; $($p.Kept.Count) unmanaged file(s) kept in place" } else { '' }
                    $fixed.Add("$r`: pruned (no longer in the bundle, moved to $($p.Quarantine)$kept)")
                } else {
                    $drift.Add("$r`: no longer in the bundle")
                }
            } catch {
                & $keepRoot $r
                $drift.Add("$r`: could not be pruned, retried on the next run ($($_.Exception.Message))")
            } finally {
                [void]$processed.Add($r)
            }
        }
    } finally {
        if ($Fix) {
            # Roots an unexpected error left unvisited stay owned exactly as before.
            foreach ($r in @($ownedRoots)) { if (-not $processed.Contains($r)) { & $keepRoot $r } }
            Write-AiState $newRoots.ToArray() $newFiles.ToArray() $Manifest.RepoRev
        }
    }
    [pscustomobject]@{ Drift = $drift.ToArray(); Fixed = $fixed.ToArray(); Collisions = $collisions.ToArray() }
}

# --- Claude Code MCP servers (user scope, through the claude CLI)
#
# Claude Code keeps user-scope MCP servers in ~/.claude.json, a large file it rewrites itself
# (OWN-1: never edited here). They are registered through its own CLI instead:
# `claude mcp add-json --scope user <name> <json>` and `claude mcp remove --scope user <name>`
# (https://code.claude.com/docs/en/mcp). Only names recorded in the sidecar
# windows-state\ai\claude-mcp.json are ever removed or replaced; a server of the same name that
# this module did not add is a collision. Claude Code writes ~/.claude.json while it runs, so
# nothing is registered while a Claude Code process exists (Test-AiClaudeRunning).

function Get-AiClaudeCli {
    # The claude executable (.exe, or an npm .cmd shim), or $null. Tests point
    # NIX_DOTFILES_WINDOWS_AI_CLAUDE at a fake.
    if ($env:NIX_DOTFILES_WINDOWS_AI_CLAUDE) { return $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE }
    $c = Get-Command claude -CommandType Application -All -ErrorAction SilentlyContinue |
        Where-Object { @('.exe', '.cmd', '.bat') -contains "$($_.Extension)".ToLowerInvariant() } | Select-Object -First 1
    if ($c) { $c.Source } else { $null }
}

function Resolve-AiClaudeInvocation([string]$Cli) {
    # How to start the CLI without cmd.exe: { FileName; Prefix } or, when that is impossible, a
    # string saying why. A .exe (native installer, WinGet) starts directly. An npm .cmd shim would
    # run through cmd.exe, which re-parses the command line and mangles the JSON argument of
    # `claude mcp add-json` (quotes, &, |, <, >, ^, %), so its package entry is started instead:
    # <shim dir>\node_modules\@anthropic-ai\claude-code\ with bin\claude.exe or cli.js under node.
    $ext = [IO.Path]::GetExtension($Cli).ToLowerInvariant()
    if ($ext -eq '.exe') { return [pscustomobject]@{ FileName = $Cli; Prefix = @() } }
    if (@('.cmd', '.bat') -notcontains $ext) { return "claude CLI $Cli is neither an .exe nor an npm .cmd shim" }
    $dir = Split-Path -Parent $Cli
    $pkg = Join-Path $dir 'node_modules\@anthropic-ai\claude-code'
    $exe = Join-Path $pkg 'bin\claude.exe'
    if (Test-Path -LiteralPath $exe -PathType Leaf) { return [pscustomobject]@{ FileName = $exe; Prefix = @() } }
    $js = Join-Path $pkg 'cli.js'
    if (Test-Path -LiteralPath $js -PathType Leaf) {
        $node = Join-Path $dir 'node.exe'
        if (-not (Test-Path -LiteralPath $node -PathType Leaf)) {
            $n = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            $node = if ($n) { $n.Source } else { $null }
        }
        if ($node) { return [pscustomobject]@{ FileName = $node; Prefix = @($js) } }
    }
    "claude CLI $Cli is a .cmd shim without a Claude Code entry point next to it; cmd.exe would mangle the JSON arguments, so nothing is registered"
}

function Test-AiClaudeCodeProcess([string]$Path, [string]$Product) {
    # Whether a process named claude is Claude Code. The Claude desktop app's executable is also
    # claude.exe and runs in the background all the time; its Claude Code sessions run as separate
    # claude.exe processes of their own. Observed on Windows 11 (Claude desktop 19.39161 from the
    # Microsoft Store, Claude Code 2.1.351 from WinGet, 2.1.353 inside the desktop app): the
    # desktop app's file version ProductName is 'Claude' under WindowsApps\Claude_*, Claude Code's
    # is 'Claude Code'. A process whose path cannot be read counts as Claude Code (fail safe).
    if (-not $Path) { return $true }
    if ($Path -match '\\WindowsApps\\Claude_[^\\]*\\' -or $Product -eq 'Claude') { return $false }
    $true
}

function Test-AiClaudeRunning {
    # NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS (tests): any process of that name counts.
    if ($env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS) { return [bool](Get-Process -Name $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS -ErrorAction SilentlyContinue) }
    foreach ($p in @(Get-Process -Name claude -ErrorAction SilentlyContinue)) {
        $path = $null; $product = $null
        try {
            $path = $p.Path
            if ($path) { $product = [Diagnostics.FileVersionInfo]::GetVersionInfo($path).ProductName }
        } catch { $null = $_ }
        if (Test-AiClaudeCodeProcess $path $product) { return $true }
    }
    # An npm install runs Claude Code as node.exe ...\node_modules\@anthropic-ai\claude-code\cli.js.
    foreach ($n in @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue)) {
        if ("$($n.CommandLine)" -match '@anthropic-ai[\\/]claude-code[\\/]') { return $true }
    }
    $false
}

function ConvertTo-AiNativeArg([string]$Value) {
    # Quote one argument for the Windows command line (CommandLineToArgvW rules). Windows
    # PowerShell 5.1 passes embedded double quotes to native programs unescaped, which would
    # corrupt the JSON argument of `claude mcp add-json`, so the command line is built here.
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') { [void]$sb.Append([char]'\', 2 * $slashes + 1); [void]$sb.Append('"') }
        else { if ($slashes) { [void]$sb.Append([char]'\', $slashes) }; [void]$sb.Append($ch) }
        $slashes = 0
    }
    if ($slashes) { [void]$sb.Append([char]'\', 2 * $slashes) }
    [void]$sb.Append('"')
    $sb.ToString()
}

function Invoke-AiClaude($Invocation, [string[]]$Arguments) {
    # Runs in the state folder: no project .mcp.json or local-scope entry can match a name there,
    # and it is not a folder anyone trusts in Claude Code, where `claude mcp get` does not start
    # user-scope stdio servers to health-check them (`claude mcp get --help`, 2.1.351).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Invocation.FileName
    $psi.Arguments = (@(@($Invocation.Prefix) + $Arguments | ForEach-Object { ConvertTo-AiNativeArg $_ }) -join ' ')
    $psi.WorkingDirectory = Get-WsStateDir 'ai'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { $null = $_ }; throw "claude $($Arguments -join ' ') timed out" }
    [pscustomobject]@{ ExitCode = $p.ExitCode; Output = ("$($out.Result)$($err.Result)").Trim() }
}

function Get-AiClaudeMcpStatePath { Join-Path (Join-Path (Get-WsStateDir) 'ai') 'claude-mcp.json' }

function Read-AiClaudeMcpState {
    # name -> SHA256 of the JSON last registered under that name by this module.
    $map = [ordered]@{}
    # Unreadable or corrupt throws: treating it as empty would forget which servers are ours.
    $path = Get-AiClaudeMcpStatePath
    if ($null -eq (Get-AiAttributes $path)) { return $map }
    try { $s = [IO.File]::ReadAllText($path) | ConvertFrom-Json } catch { throw "cannot read $path ($($_.Exception.Message)); repair it, or delete it to give up ownership of the registered servers" }
    if ($null -eq $s -or $null -eq $s.PSObject.Properties['servers']) { throw "$path has no servers list; repair it, or delete it to give up ownership of the registered servers" }
    if ($null -ne $s.servers) {
        foreach ($p in $s.servers.PSObject.Properties) { $map[$p.Name] = "$($p.Value)" }
    }
    $map
}

function Write-AiClaudeMcpState($Map) {
    $null = Get-WsStateDir 'ai'
    Write-AiUtf8File (Get-AiClaudeMcpStatePath) ([ordered]@{ schemaVersion = $script:SchemaVersion; servers = [pscustomobject]$Map } | ConvertTo-Json -Depth 4)
}

function Get-AiTextHash([string]$Text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') }) }
    finally { $sha.Dispose() }
}

function Sync-AiClaudeMcp {
    # Desired: name -> JSON text (empty when disabled). Returns Drift, Fixed, Collisions, Busy.
    param([System.Collections.IDictionary]$Desired, [switch]$Fix)
    $state = Read-AiClaudeMcpState
    $drift = New-Object System.Collections.Generic.List[string]
    $fixed = New-Object System.Collections.Generic.List[string]
    $collisions = New-Object System.Collections.Generic.List[string]
    $plan = @()
    foreach ($n in $Desired.Keys) {
        $h = Get-AiTextHash $Desired[$n]
        if (-not $state.Contains($n)) { $plan += [pscustomobject]@{ Name = $n; Action = 'add' } }
        elseif ($state[$n] -ne $h) { $plan += [pscustomobject]@{ Name = $n; Action = 'update' } }
    }
    foreach ($n in @($state.Keys)) { if (-not $Desired.Contains($n)) { $plan += [pscustomobject]@{ Name = $n; Action = 'remove' } } }
    if (-not $plan.Count) { return [pscustomobject]@{ Drift = @(); Fixed = @(); Collisions = @(); Busy = '' } }

    $busy = ''
    $cli = $null
    if ($Fix) {
        $cliPath = Get-AiClaudeCli
        if (-not $cliPath) { $busy = 'claude CLI not found on PATH' }
        else {
            $cli = Resolve-AiClaudeInvocation $cliPath
            if ($cli -is [string]) { $busy = $cli }
            elseif (Test-AiClaudeRunning) { $busy = 'Claude Code is running; it rewrites ~/.claude.json, so MCP registration waits for the next run without it' }
        }
    }
    if (-not $Fix -or $busy) {
        foreach ($p in $plan) { $drift.Add("$($p.Name): $($p.Action) (user scope)") }
        return [pscustomobject]@{ Drift = $drift.ToArray(); Fixed = @(); Collisions = @(); Busy = $busy }
    }
    # `claude mcp get` has no --scope option (`claude mcp get --help`, 2.1.351); Invoke-AiClaude runs
    # it where no project or local server can match, so it answers for the user scope.
    try {
        foreach ($p in $plan) {
            $n = $p.Name
            if ($p.Action -eq 'add' -and (Invoke-AiClaude $cli @('mcp', 'get', $n)).ExitCode -eq 0) {
                $collisions.Add("$n`: a user-scope MCP server of this name exists and was not added by nix-dotfiles (left alone)")
                continue
            }
            if ($p.Action -ne 'add') {
                $null = Invoke-AiClaude $cli @('mcp', 'remove', '--scope', 'user', $n)
                if ((Invoke-AiClaude $cli @('mcp', 'get', $n)).ExitCode -eq 0) { $drift.Add("$n`: claude mcp remove did not remove it"); continue }
                $state.Remove($n)
                if ($p.Action -eq 'remove') { $fixed.Add("$n`: removed (user scope)"); continue }
            }
            $r = Invoke-AiClaude $cli @('mcp', 'add-json', '--scope', 'user', $n, $Desired[$n])
            if ($r.ExitCode -ne 0) { $drift.Add("$n`: claude mcp add-json failed: $($r.Output)"); continue }
            $state[$n] = Get-AiTextHash $Desired[$n]
            $fixed.Add("$n`: $(if ($p.Action -eq 'add') { 'added' } else { 'updated' }) (user scope)")
        }
    } finally {
        Write-AiClaudeMcpState $state
    }
    [pscustomobject]@{ Drift = $drift.ToArray(); Fixed = $fixed.ToArray(); Collisions = $collisions.ToArray(); Busy = '' }
}

function Get-AiClaudeMcpDesired($Manifest, [string]$Bundle, [bool]$Enabled, [string[]]$SkipTargets) {
    $d = [ordered]@{}
    if (-not $Enabled -or $SkipTargets -contains 'claude' -or -not $Manifest.Targets.Contains('claude')) { return $d }
    foreach ($n in $Manifest.Targets['claude'].McpServers) {
        $f = Join-Path (Join-Path (Join-Path $Bundle 'claude') 'mcp') "$n.json"
        if (-not (Test-Path -LiteralPath $f)) { throw "MCP server $n is listed in manifest.json but $f is missing" }
        $d[$n] = ([IO.File]::ReadAllText($f)).Trim()
    }
    $d
}

function Get-AiMissingPrograms($Manifest, [bool]$ClaudeMcp, [string[]]$SkipTargets) {
    # Programs the deployed MCP servers start that are not on PATH, one line per client.
    foreach ($t in $Manifest.Targets.Keys) {
        if ($SkipTargets -contains $t -or ($t -eq 'claude' -and -not $ClaudeMcp)) { continue }
        foreach ($p in $Manifest.Targets[$t].McpPrograms) {
            if (-not (Get-Command -Name $p -CommandType Application -ErrorAction SilentlyContinue)) { "$p (needed by the $t MCP servers)" }
        }
    }
}

function Get-AiInstalledRev {
    # The revision install.ps1 recorded for the deployed modules, or $null outside an install.
    $info = Join-Path (Get-WsInstallRoot) 'install.json'
    if (-not (Test-Path -LiteralPath $info)) { return $null }
    $j = Read-WsJson $info
    if ($null -ne $j -and @($j.PSObject.Properties.Name) -contains 'rev' -and $j.rev) { return "$($j.rev)" }
    ''
}

function Test-AiSameRev([string]$A, [string]$B) {
    # Short revisions of the same commit can differ in length; '-dirty' marks a working tree.
    $a = ($A -replace '-dirty$', '').ToLowerInvariant(); $b = ($B -replace '-dirty$', '').ToLowerInvariant()
    if ($a.Length -lt 7 -or $b.Length -lt 7) { return $false }
    $n = [Math]::Min($a.Length, $b.Length)
    $a.Substring(0, $n) -eq $b.Substring(0, $n)
}

function Get-AiHealth([switch]$Fix) {
    $cfg = Get-WsConfig 'ai' 'ai.json'
    $requireBundle = [bool](Get-WsConfigValue $cfg 'requireBundle' $false)
    $collision = "$(Get-WsConfigValue $cfg 'collision' 'warn')"
    $skip = @(Get-WsConfigValue $cfg 'skipTargets' @())
    $bundle = Get-AiBundleDir
    $state = Read-AiState

    # ai-bundle (FAIL): without a readable bundle nothing below can be measured.
    if ($null -eq (Get-AiAttributes (Join-Path $bundle 'manifest.json'))) {
        if (-not $requireBundle -and -not @($state.Roots).Count) {
            New-WsSkip 'ai-bundle' "no AI bundle at $bundle (deliver one with scripts/windows-apply.sh from WSL)"
            return
        }
        New-WsResult 'ai-bundle' 'FAIL' @("no AI bundle at $bundle") 'AI bundle missing: managed AI files cannot be checked (run scripts/windows-apply.sh from WSL)'
        return
    }
    try { $manifest = Read-AiManifest $bundle }
    catch {
        New-WsResult 'ai-bundle' 'FAIL' @("$bundle`: $($_.Exception.Message)") 'AI bundle unreadable'
        return
    }
    if ($collision -notin @('warn', 'quarantine')) {
        New-WsResult 'ai-bundle' 'FAIL' @("ai.json collision is '$collision', expected warn or quarantine") 'AI deploy policy invalid'
        return
    }
    New-WsResult 'ai-bundle' 'FAIL' @() 'AI bundle unreadable'

    # ai-bundle-stale (WARN): the one-liner updates the modules from GitHub but keeps the last
    # bundle delivered from WSL, which may then describe another revision.
    $installedRev = Get-AiInstalledRev
    if ($null -eq $installedRev) { New-WsSkip 'ai-bundle-stale' 'not an installed copy (no install.json)' }
    else {
        New-WsResult 'ai-bundle-stale' 'WARN' @($(if (-not (Test-AiSameRev $installedRev $manifest.RepoRev)) {
                    "bundle $($manifest.RepoRev), modules $installedRev" })) 'AI bundle was built from another revision than the installed modules (re-run scripts/windows-apply.sh from WSL)'
    }

    $claudeMcp = [bool](Get-WsConfigValue $cfg 'claudeMcp' $false)
    New-WsResult 'ai-mcp-tools' 'WARN' @(Get-AiMissingPrograms $manifest $claudeMcp $skip) 'Program not on PATH: these MCP servers cannot start (install Node.js for npx, uv for uvx)'

    $lock = if ($Fix) { Enter-AiLock } else { $null }
    try {
        $r = Invoke-AiSync -Manifest $manifest -Bundle $bundle -SkipTargets $skip -Collision $collision -Fix:$Fix
        New-WsResult 'ai-files' 'FAIL' $r.Drift 'Managed AI file differs from the bundle' -Fixed $r.Fixed.Count -FixedItems $r.Fixed

        # ai-claude-mcp (FAIL): disabled by default (claudeMcp in ai.json). Disabling it removes what
        # it registered, so the check also runs while a sidecar still lists servers.
        try {
            $desiredMcp = Get-AiClaudeMcpDesired $manifest $bundle $claudeMcp $skip
            if (-not $claudeMcp -and -not (Read-AiClaudeMcpState).Count) {
                New-WsSkip 'ai-claude-mcp' 'claudeMcp is off in ai\ai.json'
            } else {
                $m = Sync-AiClaudeMcp -Desired $desiredMcp -Fix:$Fix
                New-WsResult 'ai-claude-mcp' 'FAIL' $m.Drift 'Claude Code user-scope MCP servers differ from the bundle' -Fixed $m.Fixed.Count -FixedItems $m.Fixed
                foreach ($c in $m.Collisions) { $r.Collisions += "claude mcp $c" }
                if ($m.Busy) { $r.Collisions += "claude mcp: $($m.Busy)" }
            }
        } catch {
            # A CLI timeout or a broken sidecar must not hide the ai-files result above.
            New-WsResult 'ai-claude-mcp' 'FAIL' @($_.Exception.Message) 'Claude Code MCP servers could not be checked'
        }
    } finally { if ($lock) { $lock.Dispose() } }
    New-WsResult 'ai-collision' 'WARN' $r.Collisions 'Path or name the bundle manages is held by something else, or could not be changed now (left alone)'
}

function Uninstall-AiFiles {
    # Moves what this module deployed to quarantine and forgets it; unmanaged paths stay
    # untouched. A file root moves as a whole; a directory root moves only its owned files, so
    # files the user added inside one stay in place with their folders (Remove-AiOwnedRoot).
    # A root that cannot be moved now stays in state.json, so re-running the uninstall retries it.
    $lock = Enter-AiLock
    try {
        $script:AiRunStamp = $null
        $homeRoot = Get-AiHomeRoot
        $state = Read-AiState
        if ($state.Corrupt) { throw "$(Get-AiStatePath) is corrupt ($($state.Corrupt)), so the deployed AI files are unknown. Run Test-WindowsHealth.ps1 -Fix to rebuild it, or delete it to leave the AI files in place, then uninstall again." }
        $ownedFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($f in $state.Files) { [void]$ownedFiles.Add($f) }
        $warnings = New-Object System.Collections.Generic.List[string]
        $leftRoots = New-Object System.Collections.Generic.List[string]
        $leftFiles = New-Object System.Collections.Generic.List[string]
        foreach ($e in $state.Invalid) { $warnings.Add("state.json lists '$e', which is not a path inside the profile (ignored)") }
        foreach ($rel in $state.Roots) {
            try {
                $dst = Join-Path $homeRoot $rel
                if ($null -eq (Get-AiAttributes $dst)) { continue }
                $link = Get-AiReparseAncestor $homeRoot $rel
                if ($link) { $warnings.Add("$rel ($link is a junction or symbolic link, left alone)"); continue }
                $p = Remove-AiOwnedRoot $homeRoot $rel $ownedFiles
                if ($p.Kept.Count) { $warnings.Add("$rel`: $($p.Kept.Count) file(s) not deployed by nix-dotfiles kept in place: $($p.Kept -join ', ')") }
                [pscustomobject]@{ Root = $rel; Quarantine = $p.Quarantine }
            } catch {
                $leftRoots.Add($rel)
                foreach ($f in $state.Files) { if ($f -eq $rel -or $f.StartsWith("$rel\", [StringComparison]::OrdinalIgnoreCase)) { $leftFiles.Add($f) } }
                $warnings.Add("$rel could not be moved ($($_.Exception.Message)); still owned, re-run the uninstall")
            }
        }
        Write-AiState $leftRoots.ToArray() $leftFiles.ToArray() ''
        foreach ($w in $warnings) { Write-Warning "AI uninstall: $w" }
        # Claude Code MCP servers this module registered (sidecar only).
        if ((Read-AiClaudeMcpState).Count) {
            $m = Sync-AiClaudeMcp -Desired ([ordered]@{}) -Fix
            foreach ($f in $m.Fixed) { [pscustomobject]@{ Root = "claude mcp $f"; Quarantine = '' } }
            foreach ($w in @($m.Drift) + @($m.Collisions) + @($(if ($m.Busy) { $m.Busy }))) { Write-Warning "AI uninstall: claude mcp $w (still registered; re-run the uninstall)" }
        }
    } finally { $lock.Dispose() }
}

function Test-AiStillOwned {
    # True while an uninstall left something behind; install.ps1 then keeps this module for the retry.
    [bool](@((Read-AiState).Roots).Count -or (Read-AiClaudeMcpState).Count)
}

Export-ModuleMember -Function Enter-AiLock, Get-AiHealth, Get-AiMissingPrograms, Uninstall-AiFiles, Test-AiStillOwned, Invoke-AiSync, Sync-AiClaudeMcp, ConvertTo-AiNativeArg, Read-AiManifest, Read-AiState, Get-AiBundleDir, Get-AiHomeRoot, Get-AiTreeFiles, Test-AiClaudeCodeProcess, Resolve-AiClaudeInvocation
