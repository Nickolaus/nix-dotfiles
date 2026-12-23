<#
.SYNOPSIS
    Installs or updates the Windows side of nix-dotfiles (Windows counterpart of install.sh).
.DESCRIPTION
    1. Takes modules\windows and hosts\<host>\windows from a local checkout (-Source, or the folder this
       script is in) or downloads them from GitHub (-Ref) when run as a one-liner.
    2. Copies them to %LOCALAPPDATA%\nix-dotfiles\windows (code + host config; staged next to it,
       verified by hash and swapped in as a whole on every run).
       Mutable state stays in %LOCALAPPDATA%\nix-dotfiles\windows-state.
    3. Registers the scheduled task 'nix-dotfiles-windows-health' (normal rights; at logon and weekly,
       catch-up when a run was missed) unless -NoTask.
    3a. With -AiBundle, copies the Nix-built AI bundle the same way (nix build .#windows-ai-bundle-<host>) to
       <install root>\ai-bundle; without it, the previously installed bundle stays (with a warning).
       The bundle is only built in WSL, so the GitHub one-liner never changes it.
    4. Applies the declared state once (Test-WindowsHealth.ps1 -Fix) unless -NoApply.
    Without hosts\<host>\windows, steps 3 and 4 are skipped unless -AllowDefaults: an undeclared machine
    is never changed silently. No administrator rights needed. Idempotent: run it again to update.
.PARAMETER Source
    Repository root to install from. Default: the checkout this script is in; otherwise GitHub.
.PARAMETER Ref
    Branch, tag or commit to download when installing from GitHub. Default: main.
.PARAMETER HostName
    Host config to use (hosts\<name>\windows). Default: the computer name, lowercased.
.PARAMETER Rev
    Revision label recorded in install.json (scripts/windows-apply.sh passes it; Windows git refuses
    \\wsl.localhost checkouts owned by another user, see git-config safe.directory).
.PARAMETER NoTask
    Do not register the scheduled task.
.PARAMETER NoApply
    Do not run the health check with -Fix after installing.
.PARAMETER AllowDefaults
    Register the task and apply even when the host has no config (module defaults only).
.PARAMETER AiBundle
    Folder of a Windows AI bundle to install (scripts/windows-apply.sh builds it and passes it). Its
    manifest.json must be for -HostName.
.PARAMETER Uninstall
    Remove the scheduled task and the installed files; AI files deployed into the profile are moved to
    the quarantine folder (only those the state lists as owned). State is kept.
.NOTES
    NIX_DOTFILES_WINDOWS_INSTALL overrides the install root and disables every scheduled-task
    operation (tests only).
.EXAMPLE
    # One-liner on any Windows machine (Windows PowerShell or PowerShell 7):
    irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1 | iex
.EXAMPLE
    # One-liner with parameters:
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1))) -NoTask
.EXAMPLE
    # From WSL (uses the working tree): ./scripts/windows-apply.sh
    # From a Windows checkout:
    .\install.ps1 -HostName bender
#>
[CmdletBinding()]
param(
    [string]$Source,
    [string]$Ref = 'main',
    [string]$HostName = $env:COMPUTERNAME.ToLowerInvariant(),
    [string]$Rev,
    [switch]$NoTask,
    [switch]$NoApply,
    [switch]$AllowDefaults,
    [string]$AiBundle,
    [switch]$Uninstall
)
# Keep this file ASCII: it also runs through `irm | iex` and on Windows PowerShell 5.1.
# Everything runs in a child scope so `irm | iex` leaves no new variables or preferences in the caller's shell.
# Observed: under plain `irm | iex`, caller variables that share a parameter name ($Source, $Ref, $HostName, ...)
# can be shadowed while the script runs; the scriptblock form `& ([scriptblock]::Create((irm <url>)))` avoids it.
& {
    $ErrorActionPreference = 'Stop'
    $repo = 'Nickolaus/nix-dotfiles'
    $taskName = 'nix-dotfiles-windows-health'
    $installRoot = if ($env:NIX_DOTFILES_WINDOWS_INSTALL) { $env:NIX_DOTFILES_WINDOWS_INSTALL } else { Join-Path $env:LOCALAPPDATA 'nix-dotfiles\windows' }
    $staging = "$installRoot.new"
    $retired = "$installRoot.old"
    # A test install root never touches the real scheduled task.
    $manageTask = -not $env:NIX_DOTFILES_WINDOWS_INSTALL
    $stateRoot = if ($env:NIX_DOTFILES_WINDOWS_STATE) { $env:NIX_DOTFILES_WINDOWS_STATE } else { Join-Path $env:LOCALAPPDATA 'nix-dotfiles\windows-state' }
    $winPS = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

    function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }

    function Get-TreeHashes([string]$Dir) {
        # Relative path -> SHA256 of every file below $Dir. The trees copied here hold no junctions
        # (a checkout's modules\windows, hosts\<host>\windows, or a Nix-built bundle without symlinks).
        $base = (Get-Item -LiteralPath $Dir).FullName.TrimEnd('\')
        $map = @{}
        foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force)) {
            $map[$f.FullName.Substring($base.Length + 1)] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
        }
        $map
    }

    function Copy-Tree([string]$From, [string]$To) {
        # Copies $From into the not yet existing $To inside the staging folder and verifies every file by
        # hash. Copying into an empty target matters: robocopy treats files with equal size and timestamp
        # as unchanged and skips them
        # (https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/robocopy),
        # and every file in the Nix store carries the same mtime (1970-01-01T00:00:01Z, observed), so a
        # mirror over an existing copy would miss a changed bundle file of unchanged size. The hash check
        # turns any other incomplete copy into an error before the staged tree is swapped in.
        if (Test-Path -LiteralPath $To) { throw "Copy-Tree target $To already exists" }
        # /A-:R: Nix store files are read-only; the installed copy must stay replaceable.
        robocopy $From $To /E /A-:R /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy $From -> $To failed with exit code $LASTEXITCODE" }
        $global:LASTEXITCODE = 0
        $want = Get-TreeHashes $From
        $have = Get-TreeHashes $To
        $bad = @($want.Keys | Where-Object { $have[$_] -ne $want[$_] })
        if ($bad.Count -or $have.Count -ne $want.Count) {
            throw "copy of $From is incomplete ($($have.Count) of $($want.Count) files, $($bad.Count) differ); install left unchanged"
        }
    }

    function Get-SourceRev([string]$Dir) {
        # Best effort: a missing git, an unsafe-ownership refusal or any stderr must not abort the install.
        if (-not (Get-Command git -ErrorAction SilentlyContinue) -or -not (Test-Path -LiteralPath (Join-Path $Dir '.git'))) { return $null }
        $ErrorActionPreference = 'Continue'
        $r = (& git -C $Dir rev-parse --short HEAD 2>$null)
        if ($LASTEXITCODE -ne 0 -or -not $r) { $global:LASTEXITCODE = 0; return $null }
        $dirty = (& git -C $Dir status --porcelain 2>$null)
        $global:LASTEXITCODE = 0
        if ($dirty) { "$r-dirty" } else { "$r" }
    }

    function Read-AiBundleManifest([string]$Dir) {
        $m = Join-Path $Dir 'manifest.json'
        if (-not (Test-Path -LiteralPath $m)) { throw "No manifest.json in AI bundle $Dir" }
        $j = [IO.File]::ReadAllText($m) | ConvertFrom-Json
        if ($j.schemaVersion -ne 1) { throw "AI bundle $Dir has schemaVersion $($j.schemaVersion), expected 1" }
        $j
    }

    # An install interrupted between the two renames of the swap left only .old: put it back first, so the
    # installed AI bundle and the uninstall module are found.
    if ((Test-Path -LiteralPath $retired) -and -not (Test-Path -LiteralPath $installRoot)) { Move-Item -LiteralPath $retired -Destination $installRoot }

    if ($Uninstall) {
        # The task first, or a run in between would deploy the AI files again.
        if ($manageTask -and (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
            Write-Step "Removed scheduled task $taskName"
        }
        # Then the AI files in the profile, with the installed module (it knows what it owns).
        $aiModule = Join-Path $installRoot 'modules\ai\Ai.psm1'
        if (Test-Path -LiteralPath $aiModule) {
            Import-Module (Join-Path $installRoot 'modules\WindowsSetup.psm1') -Force
            Import-Module $aiModule -Force
            foreach ($q in @(Uninstall-AiFiles)) { Write-Step "Moved $($q.Root) to $(if ($q.Quarantine) { $q.Quarantine } else { 'nowhere (unregistered)' })" }
            if (Test-AiStillOwned) { throw "Some AI files or MCP servers could not be removed (see the warnings above). $installRoot is kept: fix the cause and run -Uninstall again." }
        }
        foreach ($d in $installRoot, $staging, $retired) {
            if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force; Write-Step "Removed $d" }
        }
        Write-Host "State (reports, quarantine, snapshots) kept in $stateRoot."
        return
    }

    $tmp = $null
    try {
        # 1. Source: explicit, the checkout this script lives in, or a GitHub archive.
        $src = $Source
        if (-not $src -and $PSCommandPath -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $PSCommandPath) 'modules\windows'))) {
            $src = Split-Path -Parent $PSCommandPath
        }
        $origin = $src
        $rev = $Rev
        if (-not $src) {
            Write-Step "Downloading $repo@$Ref"
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $tmp = Join-Path ([IO.Path]::GetTempPath()) ("nix-dotfiles-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmp | Out-Null
            $zip = Join-Path $tmp 'src.zip'
            # codeload resolves branches, tags and commit SHAs alike (the endpoint behind GitHub's source archives:
            # https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives).
            Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/$repo/zip/$Ref" -OutFile $zip
            # ZipFile instead of Expand-Archive: identical on 5.1 and 7, independent of the Archive module version.
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $tmp 'x'))
            $src = (Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -Directory | Select-Object -First 1).FullName
            $origin = "github:$repo@$Ref"
            if (-not $rev) { $rev = $Ref }
        }
        $modules = Join-Path $src 'modules\windows'
        $hostDir = Join-Path $src "hosts\$HostName\windows"
        if (-not (Test-Path -LiteralPath $modules)) { throw "No modules\windows in $src" }
        $declared = Test-Path -LiteralPath $hostDir
        if (-not $rev) { $rev = Get-SourceRev $src }

        # 2. Deploy code and host config; nothing mutable lives here. Build the complete tree in a staging folder and
        #    swap it in, so an interrupted install never leaves new modules with an old or missing host config.
        Write-Step "Installing to $installRoot (host: $HostName)"
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
        Copy-Tree $modules (Join-Path $staging 'modules')
        $hostTarget = Join-Path $staging 'host'
        if ($declared) { Copy-Tree $hostDir $hostTarget }
        else { New-Item -ItemType Directory -Path $hostTarget | Out-Null }
        # 2a. AI bundle: part of the staged tree, replaced only when a new one is given.
        $aiTarget = Join-Path $installRoot 'ai-bundle'
        $aiStaged = Join-Path $staging 'ai-bundle'
        if ($AiBundle) {
            $m = Read-AiBundleManifest $AiBundle
            if ("$($m.host)" -ne $HostName) { throw "AI bundle $AiBundle is for host '$($m.host)', not '$HostName'" }
            Write-Step "Installing AI bundle (rev $($m.repoRev)) to $aiTarget"
            Copy-Tree $AiBundle $aiStaged
        } elseif (Test-Path -LiteralPath (Join-Path $aiTarget 'manifest.json')) {
            # An unusable installed bundle must not block an update of the modules.
            $old = $null; $why = ''
            try { $old = Read-AiBundleManifest $aiTarget } catch { $why = $_.Exception.Message }
            if ($old -and "$($old.host)" -ne $HostName) { $why = "it is for host '$($old.host)'" }
            if ($why) { Write-Warning "Dropping the installed AI bundle ($why). Run scripts/windows-apply.sh in WSL to deliver a new one." }
            else {
                Write-Warning ("No -AiBundle: keeping the installed AI bundle (rev $($old.repoRev)). " +
                    'Only scripts/windows-apply.sh in WSL builds a new one.')
                Copy-Tree $aiTarget $aiStaged
            }
        }
        [ordered]@{ hostName = $HostName; source = $origin; rev = $rev; installedAt = (Get-Date -Format s) } |
            ConvertTo-Json | Set-Content -LiteralPath (Join-Path $staging 'install.json') -Encoding UTF8
        if (Test-Path -LiteralPath $installRoot) {
            # Only when a current install exists: after an interrupted swap, .old is the last good copy.
            if (Test-Path -LiteralPath $retired) { Remove-Item -LiteralPath $retired -Recurse -Force }
            Move-Item -LiteralPath $installRoot -Destination $retired
        }
        try { Move-Item -LiteralPath $staging -Destination $installRoot }
        catch {
            if ((Test-Path -LiteralPath $retired) -and -not (Test-Path -LiteralPath $installRoot)) { Move-Item -LiteralPath $retired -Destination $installRoot }
            throw
        }
        if (Test-Path -LiteralPath $retired) { Remove-Item -LiteralPath $retired -Recurse -Force -ErrorAction SilentlyContinue }

        $converge = $declared -or $AllowDefaults
        if (-not $converge) {
            # A task left from an earlier install would keep running -Fix with defaults only: remove it.
            if ($manageTask -and (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) {
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
                Write-Step "Removed existing scheduled task $taskName (host is not declared)"
            }
            Write-Warning ("No host config at hosts\$HostName\windows: installed only, no scheduled task and no -Fix. " +
                "Declare the host (see modules\windows\README.md) or re-run with -AllowDefaults.")
        }

        # 3. Scheduled task: Windows PowerShell 5.1 (always present), normal rights, headless, never prompts.
        if ($converge -and -not $NoTask -and $manageTask) {
            Write-Step "Registering scheduled task $taskName"
            $runner = Join-Path $installRoot 'modules\Test-WindowsHealth.ps1'
            $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
            # conhost --headless keeps the console hidden (undocumented conhost switch, verified on Windows 11).
            $action = New-ScheduledTaskAction -Execute (Join-Path $env:WINDIR 'System32\conhost.exe') `
                -Argument "--headless `"$winPS`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$runner`" -Fix -Notify -Quiet"
            $logon = New-ScheduledTaskTrigger -AtLogOn -User $user
            $logon.Delay = 'PT2M'
            $weekly = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 12:00
            $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                -ExecutionTimeLimit (New-TimeSpan -Minutes 15) -MultipleInstances IgnoreNew
            $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
            Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $logon, $weekly -Settings $settings `
                -Principal $principal -Description "nix-dotfiles Windows fitness function ($runner)" -Force -ErrorAction Stop | Out-Null
            if ((Get-ScheduledTask -TaskName $taskName).Principal.RunLevel -ne 'Limited') { throw "Task $taskName is not Limited." }
        }

        # 4. Converge once.
        if ($converge -and -not $NoApply) {
            Write-Step 'Applying declared state (Test-WindowsHealth.ps1 -Fix)'
            & $winPS -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $installRoot 'modules\Test-WindowsHealth.ps1') -Fix
            if ($LASTEXITCODE -ne 0) { Write-Warning 'Health check reported FAIL items (see above). Installation itself succeeded.' }
            $global:LASTEXITCODE = 0
        }
        Write-Step "Done ($origin$(if ($rev) { " $rev" }))"
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
