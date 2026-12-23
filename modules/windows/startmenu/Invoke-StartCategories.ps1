<#
.SYNOPSIS
    Applies the host's startmenu\category-rules.json to the Start menu category view.
.DESCRIPTION
    Dry run unless -Apply. With -Apply the per-app Category values are written and the Start menu
    host is restarted so the change shows immediately.
.EXAMPLE
    .\Invoke-StartCategories.ps1
    .\Invoke-StartCategories.ps1 -Apply
#>
[CmdletBinding()]
param([switch]$Apply, [switch]$NoRestart)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'StartMenu.psm1') -Force

# Same protection as the health check: an app matched by two categories is left alone, or it would flip on every run.
$overlaps = @(Get-SmRuleOverlaps)
foreach ($o in $overlaps) { Write-Warning "Matched by more than one category, not applied: $($o.Name) ($($o.Categories -join ', '))" }
$diff = @(Invoke-SmCategories -Apply:$Apply -NoRestart:$NoRestart -ExcludeNames @($overlaps | ForEach-Object Name))
foreach ($u in @(Get-SmUnmatchedRules)) { Write-Warning "Rule matches no installed app: $u" }
$diff | Format-Table Name, Current, Target, Category -AutoSize | Out-Host
if ($Apply) { Write-Host "$($diff.Count) category value(s) written." }
else { Write-Host "$($diff.Count) difference(s). Dry run: -Apply writes them." }
