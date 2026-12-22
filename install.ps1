<#
.SYNOPSIS
    Installs or updates the Windows side of nix-dotfiles (Windows counterpart of install.sh).
.DESCRIPTION
    1. Takes modules\windows and hosts\<host>\windows from a local checkout (-Source, or the folder this
       script is in) or downloads them from GitHub (-Ref) when run as a one-liner.
    2. Mirrors them to %LOCALAPPDATA%\nix-dotfiles\windows (code + host config; replaced on every run).
       Mutable state stays in %LOCALAPPDATA%\nix-dotfiles\windows-state.
    3. Registers the scheduled task 'nix-dotfiles-windows-health' (normal rights; at logon and weekly,
       catch-up when a run was missed) unless -NoTask.
    4. Applies the declared state once (Test-WindowsHealth.ps1 -Fix) unless -NoApply.
    No administrator rights needed. Idempotent: run it again to update.
.EXAMPLE
    # One-liner on any Windows machine (Windows PowerShell or PowerShell 7):
    irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1 | iex
.EXAMPLE
    # From a checkout on Windows, or from WSL: ./scripts/windows-apply.sh
    .\install.ps1 -HostName bender
.EXAMPLE
    # One-liner with parameters:
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/Nickolaus/nix-dotfiles/main/install.ps1))) -NoTask
.EXAMPLE
    .\install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$Source,
    [string]$Ref = 'main',
    [string]$HostName = $env:COMPUTERNAME.ToLowerInvariant(),
    [string]$Rev,
    [switch]$NoTask,
    [switch]$NoApply,
    [switch]$Uninstall
)
# Keep this file ASCII: it also runs through `irm | iex` and on Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$repo = 'Nickolaus/nix-dotfiles'
$taskName = 'nix-dotfiles-windows-health'
$installRoot = Join-Path $env:LOCALAPPDATA 'nix-dotfiles\windows'

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }

function Invoke-Mirror([string]$From, [string]$To) {
    robocopy $From $To /MIR /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy $From -> $To failed with exit code $LASTEXITCODE" }
    $global:LASTEXITCODE = 0
}

if ($Uninstall) {
    if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        Write-Step "Removed scheduled task $taskName"
    }
    if (Test-Path -LiteralPath $installRoot) { Remove-Item -LiteralPath $installRoot -Recurse -Force; Write-Step "Removed $installRoot" }
    Write-Host 'State (reports, quarantine, snapshots) kept in %LOCALAPPDATA%\nix-dotfiles\windows-state.'
    return
}

$tmp = $null
try {
    # 1. Source: explicit, the checkout this script lives in, or a GitHub archive.
    if (-not $Source -and $PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'modules\windows'))) {
        $Source = $PSScriptRoot
    }
    $origin = $Source
    if (-not $Source) {
        Write-Step "Downloading $repo@$Ref"
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ("nix-dotfiles-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $zip = Join-Path $tmp 'src.zip'
        Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/$repo/zip/refs/heads/$Ref" -OutFile $zip
        Expand-Archive -LiteralPath $zip -DestinationPath $tmp
        $Source = (Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1).FullName
        $origin = "github:$repo@$Ref"
    }
    $modules = Join-Path $Source 'modules\windows'
    $hostDir = Join-Path $Source "hosts\$HostName\windows"
    if (-not (Test-Path -LiteralPath $modules)) { throw "No modules\windows in $Source" }

    # 2. Deploy code and host config; nothing mutable lives here.
    Write-Step "Installing to $installRoot (host: $HostName)"
    Invoke-Mirror $modules (Join-Path $installRoot 'modules')
    if (Test-Path -LiteralPath $hostDir) { Invoke-Mirror $hostDir (Join-Path $installRoot 'host') }
    else {
        Write-Warning "No host config at hosts\$HostName\windows: only module defaults apply."
        if (Test-Path -LiteralPath (Join-Path $installRoot 'host')) { Remove-Item -LiteralPath (Join-Path $installRoot 'host') -Recurse -Force }
        New-Item -ItemType Directory -Path (Join-Path $installRoot 'host') | Out-Null
    }
    # Revision: passed in (scripts/windows-apply.sh; Windows git refuses \\wsl.localhost repos as unsafe), else read locally.
    $rev = $Rev
    if (-not $rev -and (Get-Command git -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $Source '.git'))) {
        $rev = (git -C $Source rev-parse --short HEAD 2>$null)
        if ((git -C $Source status --porcelain 2>$null)) { $rev = "$rev-dirty" }
    }
    [ordered]@{ hostName = $HostName; source = $origin; rev = $rev; installedAt = (Get-Date -Format s) } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $installRoot 'install.json') -Encoding UTF8

    # 3. Scheduled task: Windows PowerShell 5.1 (always present), normal rights, headless.
    if (-not $NoTask) {
        Write-Step "Registering scheduled task $taskName"
        $runner = Join-Path $installRoot 'modules\Test-WindowsHealth.ps1'
        $shell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $action = New-ScheduledTaskAction -Execute (Join-Path $env:WINDIR 'System32\conhost.exe') `
            -Argument "--headless `"$shell`" -NoProfile -ExecutionPolicy Bypass -File `"$runner`" -Fix -Notify -Quiet"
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
    if (-not $NoApply) {
        Write-Step 'Applying declared state (Test-WindowsHealth.ps1 -Fix)'
        & (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass `
            -File (Join-Path $installRoot 'modules\Test-WindowsHealth.ps1') -Fix
        $code = $LASTEXITCODE
        if ($code -ne 0) { Write-Warning 'Health check reported FAIL items (see above). Installation itself succeeded.' }
    }
    Write-Step "Done ($origin$(if ($rev) { " $rev" }))"
} finally {
    if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
