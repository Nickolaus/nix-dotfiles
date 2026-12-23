<#
.SYNOPSIS
    Fitness function for the Windows side: deterministic checks against the declared host config.
.DESCRIPTION
    FAIL = drift from the declared state, WARN = needs a decision, FIXED = repaired by -Fix, SKIP =
    nothing declared. Features: startmenu, settings, packages, ai (see README.md for every check).
    -Fix repairs only the safe classes (Start menu categories, autoFix junk classes, registry settings,
    AI files owned by the bundle deployer; replaced and pruned files go to quarantine).
    A feature that throws becomes the FAIL check 'error'; the report is always written.
    Exit code: 0 = no FAIL, 1 = at least one FAIL. Report:
    %LOCALAPPDATA%\nix-dotfiles\windows-state\reports\latest.json (state root: NIX_DOTFILES_WINDOWS_STATE).
.PARAMETER Fix
    Repair the safe classes.
.PARAMETER Notify
    Toast when something FAILs, was fixed, or the set of warnings changed since the last report.
.PARAMETER Quiet
    No console output (scheduled task).
.PARAMETER SnapshotPins
    Save the current Start pins to the state folder (to copy into the host config) and exit.
.PARAMETER Only
    Run a subset of features.
.PARAMETER HostName
    Host config to use when running from a repository checkout (default: install.json or computer name).
.PARAMETER ReportName
    Report file name in the reports folder (default 'latest', which the scheduled task and its toast
    comparison use; scripts/windows-apply.sh --check writes 'check' and leaves history.log alone).
.PARAMETER AiBundle
    AI bundle to compare against instead of the installed one (scripts/windows-apply.sh --check passes
    the freshly built bundle; sets NIX_DOTFILES_WINDOWS_AI_BUNDLE).
.EXAMPLE
    .\Test-WindowsHealth.ps1                     # report only
    .\Test-WindowsHealth.ps1 -Fix -Notify -Quiet # what the scheduled task runs
    .\Test-WindowsHealth.ps1 -SnapshotPins       # save the current pins for the host config
#>
[CmdletBinding()]
param(
    [switch]$Fix,
    [switch]$Notify,
    [switch]$Quiet,
    [switch]$SnapshotPins,
    [ValidateSet('startmenu', 'settings', 'packages', 'ai')]
    [string[]]$Only = @('startmenu', 'settings', 'packages', 'ai'),
    [string]$HostName,
    [ValidatePattern('^[A-Za-z0-9-]+$')]
    [string]$ReportName = 'latest',
    [string]$AiBundle
)
$ErrorActionPreference = 'Stop'
# -HostName and -AiBundle are passed to the modules through the environment; restore them on every
# exit path so an in-process run (.\Test-WindowsHealth.ps1 -HostName x) does not change later runs.
$savedHostEnv = $env:NIX_DOTFILES_WINDOWS_HOST
$savedAiBundleEnv = $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE
$restoreHostEnv = { $env:NIX_DOTFILES_WINDOWS_HOST = $savedHostEnv; $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $savedAiBundleEnv }
if ($HostName) { $env:NIX_DOTFILES_WINDOWS_HOST = $HostName }
if ($AiBundle) { $env:NIX_DOTFILES_WINDOWS_AI_BUNDLE = $AiBundle }
trap { & $restoreHostEnv; break }
# Feature registry: name -> module file and health function. A new feature adds one line here.
$features = [ordered]@{
    startmenu = @{ Module = 'startmenu\StartMenu.psm1'; Health = 'Get-StartMenuHealth'; Fixable = $true }
    settings  = @{ Module = 'settings\Settings.psm1'; Health = 'Get-SettingsHealth'; Fixable = $true }
    packages  = @{ Module = 'packages\Packages.psm1'; Health = 'Get-PackagesHealth'; Fixable = $false }
    ai        = @{ Module = 'ai\Ai.psm1'; Health = 'Get-AiHealth'; Fixable = $true }
}
Import-Module (Join-Path $PSScriptRoot 'WindowsSetup.psm1') -Force

if ($SnapshotPins) {
    Import-Module (Join-Path $PSScriptRoot $features.startmenu.Module) -Force
    $snap = Save-SmPinSnapshot
    Write-Host "Saved $($snap.Count) pins to $($snap.Path)"
    Write-Host "To declare them, copy that file to $($snap.Target) in the repository, commit, and re-install."
    & $restoreHostEnv
    return
}

$results = New-Object System.Collections.Generic.List[object]
# A missing or empty host config means only module defaults apply: say so, never look green silently.
$hostDir = Get-WsHostConfigDir
$hostFiles = @(Get-ChildItem -LiteralPath $hostDir -Recurse -File -ErrorAction SilentlyContinue)
$hc = New-WsResult 'host-config' 'WARN' @($(if (-not $hostFiles.Count) { "no host config for '$(Get-WsHostName)' at $hostDir" })) `
    'Only module defaults apply'
$hc | Add-Member -NotePropertyName Feature -NotePropertyValue 'host' -Force
$results.Add($hc)
foreach ($name in $Only) {
    $f = $features[$name]
    try {
        Import-Module (Join-Path $PSScriptRoot $f.Module) -Force
        $r = if ($f.Fixable) { & $f.Health -Fix:$Fix } else { & $f.Health }
        foreach ($x in @($r)) { $x | Add-Member -NotePropertyName Feature -NotePropertyValue $name -Force; $results.Add($x) }
    } catch {
        $e = [pscustomobject]@{
            Check = 'error'; Level = 'FAIL'; Count = 1; Message = 'Feature check crashed'
            Items = @("$($_.Exception.Message) ($($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber))")
            Fixed = 0; FixedItems = @(); Feature = $name
        }
        $results.Add($e)
    }
}

$fail = @($results | Where-Object Level -eq 'FAIL').Count
$warn = @($results | Where-Object Level -eq 'WARN').Count
$fixed = [int](($results | Measure-Object -Property Fixed -Sum).Sum)
$warnKey = (@($results | Where-Object Level -eq 'WARN' | ForEach-Object { "$($_.Check):$(@($_.Items) -join '|')" }) -join ';')

$reports = Get-WsStateDir 'reports'
$latest = Join-Path $reports "$ReportName.json"
# A corrupt previous report (power loss mid-write) must not stop every later run.
$previous = $null
try { $previous = Read-WsJson $latest } catch { $previous = $null }
$prevWarnKey = if ($null -ne $previous -and $null -ne $previous.PSObject.Properties['warnKey']) { $previous.warnKey } else { '' }
$report = [ordered]@{
    time = (Get-Date -Format s); host = (Get-WsHostName); fix = [bool]$Fix
    fail = $fail; warn = $warn; fixed = $fixed; warnKey = $warnKey; results = $results
}
# Write to a temp file and move it over the report, so readers never see a half-written file.
$tmpReport = "$latest.tmp"
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $tmpReport -Encoding UTF8
Move-Item -LiteralPath $tmpReport -Destination $latest -Force
if ($ReportName -eq 'latest') {
    Add-Content -LiteralPath (Join-Path $reports 'history.log') -Value ("{0} fail={1} warn={2} fixed={3}" -f $report.time, $fail, $warn, $fixed)
}

if (-not $Quiet) {
    $colors = @{ PASS = 'Green'; FIXED = 'Cyan'; WARN = 'Yellow'; FAIL = 'Red'; SKIP = 'DarkGray' }
    foreach ($r in $results) {
        $detail = switch ($r.Level) {
            'PASS'  { '' }
            'FIXED' { "$($r.Fixed) fixed - $($r.Message)" }
            'SKIP'  { $r.Message }
            default { "$($r.Count) - $($r.Message)" }
        }
        Write-Host ('{0,-6} {1,-10} {2,-14} {3}' -f $r.Level, $r.Feature, $r.Check, $detail) -ForegroundColor $colors[$r.Level]
        @($r.Items) + @($r.FixedItems) | Select-Object -First 15 | ForEach-Object { Write-Host "         $_" -ForegroundColor DarkGray }
    }
    Write-Host ("`nResult: {0} FAIL, {1} WARN, {2} fixed -> {3}" -f $fail, $warn, $fixed, $latest)
}

# Toast only on news: a FAIL, a repair, or warnings that differ from the last run (no nagging every logon).
if ($Notify -and ($fail -or $fixed -or ($warn -and $warnKey -ne $prevWarnKey))) {
    Show-WsToast 'Windows setup health' ("{0} fail, {1} warn, {2} auto-fixed. Run Test-WindowsHealth.ps1 for details." -f $fail, $warn, $fixed)
}
& $restoreHostEnv
exit [int]($fail -gt 0)
