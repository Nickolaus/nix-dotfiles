# AI tooling on native Windows: deploys the Nix-built Windows AI bundle
# (home/features/ai/windows-bundle.nix, flake output windows-ai-bundle-<host>) into the user
# profile as owned files, and keeps them in sync.
#
# Ownership model: every root the bundle manifest lists (a file such as .claude/CLAUDE.md, or a
# directory such as .claude/skills/<name>) is one unit. A root is owned once this module has
# deployed or adopted it; the owned roots and files are recorded in windows-state\ai\state.json.
# Owned roots are compared byte for byte and repaired by -Fix; a root that left the bundle is
# moved to quarantine, never deleted. Anything else in the profile is never written: an existing
# path at a root name that is not owned is a collision (WARN) unless its content is already
# identical, in which case it is adopted. Junctions and symbolic links are never entered or
# replaced (Orca links its skills into ~\.claude\skills that way).
#
# Runs on Windows PowerShell 5.1 (the scheduled task) and PowerShell 7.
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

$script:SchemaVersion = 1
$script:TmpSuffix = '.nix-dotfiles-tmp'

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

function Write-AiUtf8File([string]$Path, [string]$Text) {
    # Byte-exact UTF-8 without BOM on both shells (5.1's Set-Content -Encoding UTF8 adds a BOM),
    # written to a temporary file first so a reader never sees half a file.
    $tmp = "$Path$($script:TmpSuffix)"
    [IO.File]::WriteAllText($tmp, $Text, (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function ConvertTo-AiRelPath([string]$Rel) {
    # Manifest roots are forward-slash paths relative to the profile. Refuse anything that could
    # leave it: absolute paths, drive letters, empty or '..' segments.
    $p = $Rel -replace '/', '\'
    if (-not $p -or $p.StartsWith('\') -or $p.Contains(':') -or $p.EndsWith('\')) { throw "invalid root '$Rel' in the bundle manifest" }
    foreach ($seg in $p.Split('\')) { if ($seg -eq '' -or $seg -eq '.' -or $seg -eq '..') { throw "invalid root '$Rel' in the bundle manifest" } }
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

function Get-AiTreeFiles([string]$Dir) {
    # Relative paths of every file below $Dir, sorted ordinally. Junctions and symbolic links are
    # listed as entries and never entered (Get-ChildItem -Recurse follows them on 5.1).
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
    $arr = $out.ToArray()
    [Array]::Sort($arr, [StringComparer]::OrdinalIgnoreCase)
    $arr  # unrolled: callers collect with @()
}

function Test-AiSameFile([string]$Expected, [string]$Actual) {
    $e = New-Object IO.FileInfo $Expected
    $a = New-Object IO.FileInfo $Actual
    if (-not $a.Exists -or (Test-AiIsReparse $Actual) -or $e.Length -ne $a.Length) { return $false }
    (Get-FileHash -LiteralPath $Expected -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $Actual -Algorithm SHA256).Hash
}

function Copy-AiFile([string]$Source, [string]$Destination) {
    # Byte-exact copy. Store files arrive read-only over \\wsl.localhost; an owned copy must stay
    # replaceable, so attributes are reset to Normal.
    $dir = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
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

function Move-AiToQuarantine([string]$Path, [string]$Rel) {
    # Never delete: managed files that are replaced or pruned go to the state folder's quarantine.
    $dst = Join-Path (Get-WsStateDir ("quarantine\{0}\ai" -f (Get-Date -Format 'yyyy-MM-dd'))) $Rel
    if ($null -ne (Get-AiAttributes $dst)) { $dst = '{0}.{1}' -f $dst, (Get-Date -Format 'HHmmssfff') }
    $parent = Split-Path -Parent $dst
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    Move-Item -LiteralPath $Path -Destination $dst -Force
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
        $targets[$t.Name] = [pscustomobject]@{ Roots = $roots; McpServers = $mcp }
    }
    [pscustomobject]@{
        RepoRev = $(if ($names -contains 'repoRev') { "$($m.repoRev)" } else { '' })
        Host    = $(if ($names -contains 'host') { "$($m.host)" } else { '' })
        Targets = $targets
    }
}

function Get-AiStatePath { Join-Path (Get-WsStateDir 'ai') 'state.json' }

function Read-AiState {
    # The owned roots and files of the last -Fix. A missing or corrupt state owns nothing, so
    # nothing is pruned on a guess; identical content is adopted again on the next -Fix.
    $s = $null
    try { $s = Read-WsJson (Get-AiStatePath) } catch { $s = $null }
    $roots = @(); $files = @()
    if ($null -ne $s) {
        $n = @($s.PSObject.Properties.Name)
        if ($n -contains 'roots') { $roots = @($s.roots | Where-Object { $_ }) }
        if ($n -contains 'files') { $files = @($s.files | Where-Object { $_ }) }
    }
    [pscustomobject]@{ Roots = $roots; Files = $files }
}

function Write-AiState([string[]]$Roots, [string[]]$Files, [string]$BundleRev) {
    $state = [ordered]@{
        schemaVersion = $script:SchemaVersion; bundleRev = $BundleRev; updated = (Get-Date -Format s)
        roots = @($Roots | Sort-Object -Unique); files = @($Files | Sort-Object -Unique)
    }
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
    $have = @(Get-AiTreeFiles $dst)
    if ($have.Count -ne $Root.Files.Count) { return $false }
    foreach ($f in $Root.Files) {
        if (-not (Test-AiSameFile (Join-Path $BundleHome $f) (Join-Path $HomeRoot $f))) { return $false }
    }
    $true
}

function Invoke-AiSync {
    # Compares the profile with the bundle; with -Fix makes them equal. Returns the raw findings:
    # Drift (FAIL items left), Fixed, Collisions (WARN), and the state it would record.
    param([Parameter(Mandatory)]$Manifest, [Parameter(Mandatory)][string]$Bundle, [string[]]$SkipTargets = @(),
        [ValidateSet('warn', 'quarantine')][string]$Collision = 'warn', [switch]$Fix)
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
    $desired = @(Get-AiDesiredRoots $Manifest $Bundle $SkipTargets)
    $desiredRels = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($d in $desired) { [void]$desiredRels.Add($d.Rel) }
    $bundleHome = Join-Path $Bundle 'home'

    try {
        foreach ($d in $desired) {
            $dst = Join-Path $homeRoot $d.Rel
            $link = Get-AiReparseAncestor $homeRoot $d.Rel
            if ($link) {
                $collisions.Add("$($d.Rel): $link is a junction or symbolic link (left alone)")
                continue
            }
            $owned = $ownedRoots.Contains($d.Rel)
            $attr = Get-AiAttributes $dst
            if (-not $owned -and $null -ne $attr) {
                if (Test-AiSameRoot $d $homeRoot $bundleHome) {
                    # Identical content (for example after the state file was lost): adopt it.
                    $newRoots.Add($d.Rel); foreach ($f in $d.Files) { $newFiles.Add($f) }
                    continue
                }
                if ($Collision -eq 'quarantine' -and $Fix) {
                    $q = Move-AiToQuarantine $dst $d.Rel
                    $fixed.Add("$($d.Rel): unmanaged content moved to $q")
                    $attr = $null
                } else {
                    $collisions.Add("$($d.Rel) exists and is not managed (left alone; move it away, or set collision to quarantine in ai\ai.json)")
                    continue
                }
            }
            # From here on the root is ours; record it before writing so an interrupted -Fix
            # never leaves a half-written root that the next run would see as a collision.
            $newRoots.Add($d.Rel)
            if ($null -ne $attr -and ([bool]($attr -band [IO.FileAttributes]::Directory) -ne $d.IsDir)) {
                if ($Fix) {
                    $q = Move-AiToQuarantine $dst $d.Rel
                    $fixed.Add("$($d.Rel): replaced (file/directory mismatch, previous in $q)")
                } else { $drift.Add("$($d.Rel): is a $(if ($d.IsDir) { 'file' } else { 'directory' }), the bundle has a $(if ($d.IsDir) { 'directory' } else { 'file' })"); continue }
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
            foreach ($f in $d.Files) {
                $newFiles.Add($f)
                $src = Join-Path $bundleHome $f
                $target = Join-Path $homeRoot $f
                $tattr = Get-AiAttributes $target
                if ($null -eq $tattr) {
                    if ($Fix) { Copy-AiFile $src $target; $fixed.Add("$f`: created") } else { $drift.Add("$f`: missing") }
                } elseif (-not (Test-AiSameFile $src $target)) {
                    if ($Fix) {
                        $q = Move-AiToQuarantine $target $f
                        Copy-AiFile $src $target
                        $fixed.Add("$f`: restored (previous in $q)")
                    } else { $drift.Add("$f`: differs from the bundle") }
                }
            }
            if ($d.IsDir -and $null -ne (Get-AiAttributes $dst)) {
                $want = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                foreach ($f in $d.Files) { [void]$want.Add($f) }
                foreach ($have in @(Get-AiTreeFiles $dst | ForEach-Object { "$($d.Rel)\$_" })) {
                    if ($want.Contains($have)) { continue }
                    if ($ownedFiles.Contains($have)) {
                        if ($Fix) { $q = Move-AiToQuarantine (Join-Path $homeRoot $have) $have; $fixed.Add("$have`: pruned (no longer in the bundle, moved to $q)") }
                        else { $drift.Add("$have`: no longer in the bundle") }
                    } else {
                        $collisions.Add("$have`: unmanaged file inside a managed directory (left alone)")
                    }
                }
            }
        }

        # Owned roots the bundle (or the deploy policy) no longer has: prune to quarantine.
        foreach ($r in @($ownedRoots)) {
            if ($desiredRels.Contains($r)) { continue }
            $dst = Join-Path $homeRoot $r
            if ($null -eq (Get-AiAttributes $dst)) { continue }
            $link = Get-AiReparseAncestor $homeRoot $r
            if ($link) { $collisions.Add("$r`: $link is a junction or symbolic link now (no longer managed, left alone)"); continue }
            if ($Fix) {
                $q = Move-AiToQuarantine $dst $r
                $fixed.Add("$r`: pruned (no longer in the bundle, moved to $q)")
            } else {
                $drift.Add("$r`: no longer in the bundle")
            }
        }
    } finally {
        if ($Fix) { Write-AiState $newRoots.ToArray() $newFiles.ToArray() $Manifest.RepoRev }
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
# nothing is registered while a claude process exists.

function Get-AiClaudeCli {
    # The claude executable, or $null. Tests point NIX_DOTFILES_WINDOWS_AI_CLAUDE at a fake.
    if ($env:NIX_DOTFILES_WINDOWS_AI_CLAUDE) { return $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE }
    $c = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { $c.Source } else { $null }
}

function Test-AiClaudeRunning {
    $name = if ($env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS) { $env:NIX_DOTFILES_WINDOWS_AI_CLAUDE_PROCESS } else { 'claude' }
    [bool](Get-Process -Name $name -ErrorAction SilentlyContinue)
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

function Invoke-AiClaude([string]$Cli, [string[]]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Cli
    $psi.Arguments = (@($Arguments | ForEach-Object { ConvertTo-AiNativeArg $_ }) -join ' ')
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

function Get-AiClaudeMcpStatePath { Join-Path (Get-WsStateDir 'ai') 'claude-mcp.json' }

function Read-AiClaudeMcpState {
    # name -> SHA256 of the JSON last registered under that name by this module.
    $map = [ordered]@{}
    $s = $null
    try { $s = Read-WsJson (Get-AiClaudeMcpStatePath) } catch { $s = $null }
    if ($null -ne $s -and @($s.PSObject.Properties.Name) -contains 'servers' -and $null -ne $s.servers) {
        foreach ($p in $s.servers.PSObject.Properties) { $map[$p.Name] = "$($p.Value)" }
    }
    $map
}

function Write-AiClaudeMcpState($Map) {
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
        $cli = Get-AiClaudeCli
        if (-not $cli) { $busy = 'claude CLI not found on PATH' }
        elseif (Test-AiClaudeRunning) { $busy = 'Claude Code is running; it rewrites ~/.claude.json, so MCP registration waits for the next run without it' }
    }
    if (-not $Fix -or $busy) {
        foreach ($p in $plan) { $drift.Add("$($p.Name): $($p.Action) (user scope)") }
        return [pscustomobject]@{ Drift = $drift.ToArray(); Fixed = @(); Collisions = @(); Busy = $busy }
    }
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

    $r = Invoke-AiSync -Manifest $manifest -Bundle $bundle -SkipTargets $skip -Collision $collision -Fix:$Fix
    New-WsResult 'ai-files' 'FAIL' $r.Drift 'Managed AI file differs from the bundle' -Fixed $r.Fixed.Count -FixedItems $r.Fixed

    # ai-claude-mcp (FAIL): disabled by default (claudeMcp in ai.json). Disabling it removes what
    # it registered, so the check also runs while a sidecar still lists servers.
    $claudeMcp = [bool](Get-WsConfigValue $cfg 'claudeMcp' $false)
    $desiredMcp = Get-AiClaudeMcpDesired $manifest $bundle $claudeMcp $skip
    if (-not $claudeMcp -and -not (Read-AiClaudeMcpState).Count) {
        New-WsSkip 'ai-claude-mcp' 'claudeMcp is off in ai\ai.json'
    } else {
        $m = Sync-AiClaudeMcp -Desired $desiredMcp -Fix:$Fix
        New-WsResult 'ai-claude-mcp' 'FAIL' $m.Drift 'Claude Code user-scope MCP servers differ from the bundle' -Fixed $m.Fixed.Count -FixedItems $m.Fixed
        foreach ($c in $m.Collisions) { $r.Collisions += "claude mcp $c" }
        if ($m.Busy) { $r.Collisions += "claude mcp: $($m.Busy)" }
    }
    New-WsResult 'ai-collision' 'WARN' $r.Collisions 'Path or name the bundle manages is held by something else, or could not be changed now (left alone)'
}

function Uninstall-AiFiles {
    # Moves every owned root to quarantine and forgets them; unmanaged paths stay untouched.
    $homeRoot = Get-AiHomeRoot
    $state = Read-AiState
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($r in $state.Roots) {
        $rel = $r -replace '/', '\'
        $dst = Join-Path $homeRoot $rel
        if ($null -eq (Get-AiAttributes $dst)) { continue }
        $link = Get-AiReparseAncestor $homeRoot $rel
        if ($link) { $kept.Add("$rel ($link is a junction or symbolic link, left alone)"); continue }
        $q = Move-AiToQuarantine $dst $rel
        [pscustomobject]@{ Root = $rel; Quarantine = $q }
    }
    Write-AiState @() @() ''
    foreach ($k in $kept) { Write-Warning "AI uninstall: $k" }
    # Claude Code MCP servers this module registered (sidecar only).
    if ((Read-AiClaudeMcpState).Count) {
        $m = Sync-AiClaudeMcp -Desired ([ordered]@{}) -Fix
        foreach ($f in $m.Fixed) { [pscustomobject]@{ Root = "claude mcp $f"; Quarantine = '' } }
        foreach ($w in @($m.Drift) + @($m.Collisions) + @($(if ($m.Busy) { $m.Busy }))) { Write-Warning "AI uninstall: claude mcp $w (still registered; re-run the uninstall)" }
    }
}

Export-ModuleMember -Function Get-AiHealth, Uninstall-AiFiles, Invoke-AiSync, Sync-AiClaudeMcp, ConvertTo-AiNativeArg, Read-AiManifest, Read-AiState, Get-AiBundleDir, Get-AiHomeRoot, Get-AiTreeFiles
