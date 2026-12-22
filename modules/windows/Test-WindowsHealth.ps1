<#
.SYNOPSIS
    Fitness function for the Windows side: deterministic checks against the declared host config.
.DESCRIPTION
    FAIL = drift from the declared state, WARN = needs a decision, FIXED = repaired by -Fix, SKIP =
    nothing declared. Features: startmenu, settings, packages (see README.md for every check).
    -Fix repairs only the safe classes (Start menu categories, junk shortcuts, registry settings).
    Exit code: 0 = no FAIL, 1 = at least one FAIL. The report goes to
    %LOCALAPPDATA%\nix-dotfiles\windows-state\reports\latest.json.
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
    [ValidateSet('startmenu', 'settings', 'packages')]
    [string[]]$Only = @('startmenu', 'settings', 'packages')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'WindowsSetup.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'startmenu\StartMenu.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'settings\Settings.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'packages\Packages.psm1') -Force

if ($SnapshotPins) {
    $snap = Save-SmPinSnapshot
    Write-Host "Saved $($snap.Count) pins to $($snap.Path)"
    Write-Host "To declare them, copy that file to $($snap.Target) in the repository and re-install."
    return
}

$results = [System.Collections.Generic.List[object]]::new()
foreach ($feature in $Only) {
    $r = switch ($feature) {
        'startmenu' { Get-StartMenuHealth -Fix:$Fix }
        'settings'  { Get-SettingsHealth -Fix:$Fix }
        'packages'  { Get-PackagesHealth }
    }
    foreach ($x in @($r)) { $x | Add-Member -NotePropertyName Feature -NotePropertyValue $feature -Force; $results.Add($x) }
}

$fail = @($results | Where-Object Level -eq 'FAIL').Count
$warn = @($results | Where-Object Level -eq 'WARN').Count
$fixed = [int](($results | Measure-Object -Property Fixed -Sum).Sum)

$reports = Get-WsStateDir 'reports'
$report = [ordered]@{
    time = (Get-Date -Format s); host = (Get-WsHostName); fix = [bool]$Fix
    fail = $fail; warn = $warn; fixed = $fixed; results = $results
}
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $reports 'latest.json') -Encoding UTF8
Add-Content -LiteralPath (Join-Path $reports 'history.log') -Value ("{0} fail={1} warn={2} fixed={3}" -f $report.time, $fail, $warn, $fixed)

if (-not $Quiet) {
    $colors = @{ PASS = 'Green'; FIXED = 'Cyan'; WARN = 'Yellow'; FAIL = 'Red'; SKIP = 'DarkGray' }
    foreach ($r in $results) {
        $detail = if ($r.Count) { "$($r.Count) - $($r.Message)" } elseif ($r.Fixed) { "$($r.Fixed) fixed - $($r.Message)" } else { $r.Message }
        Write-Host ('{0,-6} {1,-10} {2,-14} {3}' -f $r.Level, $r.Feature, $r.Check, $detail) -ForegroundColor $colors[$r.Level]
        @($r.Items) + @($r.FixedItems) | Select-Object -First 15 | ForEach-Object { Write-Host "         $_" -ForegroundColor DarkGray }
    }
    Write-Host ("`nResult: {0} FAIL, {1} WARN, {2} fixed -> {3}" -f $fail, $warn, $fixed, (Join-Path $reports 'latest.json'))
}

if ($Notify -and ($fail -or $warn -or $fixed)) {
    Show-WsToast 'Windows setup health' ("{0} fail, {1} warn, {2} auto-fixed. Run Test-WindowsHealth.ps1 for details." -f $fail, $warn, $fixed)
}
exit [int]($fail -gt 0)
