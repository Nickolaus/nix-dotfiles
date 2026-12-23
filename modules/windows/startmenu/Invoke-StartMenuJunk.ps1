<#
.SYNOPSIS
    Finds junk Start menu shortcuts (startmenu\junk-rules.json) and, with -Apply, quarantines them.
.DESCRIPTION
    Quarantine keeps the files under %LOCALAPPDATA%\nix-dotfiles\windows-state\quarantine\<date_time>\, so
    anything moved can be restored. All-users shortcuts need an elevated shell; without one they are
    reported as skipped. For those, run this script elevated from the repository checkout, never from
    the installed copy in %LOCALAPPDATA% (any normal-rights process can rewrite that one).
    Interactive -Apply moves every class; the scheduled -Fix moves only the autoFix classes.
.EXAMPLE
    .\Invoke-StartMenuJunk.ps1
    .\Invoke-StartMenuJunk.ps1 -Apply
#>
[CmdletBinding()]
param([switch]$Apply)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'StartMenu.psm1') -Force

$found = @(Invoke-SmJunk -Apply:$Apply)
$found | Format-Table Scope, Rel, Class, Reason, Action -AutoSize -Wrap | Out-Host
Write-Host "$($found.Count) junk shortcut(s)$(if (-not $Apply) { '. Dry run: -Apply quarantines them.' })"
