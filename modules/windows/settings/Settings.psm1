# Declared Windows settings (desired-settings.json). Registry entries are repaired with -Fix;
# JSON files owned by running apps are only reported, because the app may overwrite them on exit.
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

function Get-SettingsHealth([switch]$Fix) {
    $cfg = Get-WsConfig 'settings' 'desired-settings.json'
    $settings = @(Get-WsConfigValue $cfg 'settings' @())
    if (-not $settings.Count) { return New-WsSkip 'settings' 'no desired settings declared for this host' }
    $drift = @(); $fixed = @()
    foreach ($s in $settings) {
        if ($s.type -eq 'registry') {
            $key = [Environment]::ExpandEnvironmentVariables($s.key)
            $cur = (Get-ItemProperty -LiteralPath $key -Name $s.name -ErrorAction SilentlyContinue).($s.name)
            if ($cur -ne $s.value) {
                if ($Fix) {
                    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
                    $kind = Get-WsConfigValue $s 'kind' 'DWord'
                    New-ItemProperty -LiteralPath $key -Name $s.name -Value $s.value -PropertyType $kind -Force | Out-Null
                    $fixed += $s.description
                } else { $drift += "$($s.description): '$cur' (want '$($s.value)')" }
            }
        } elseif ($s.type -eq 'json') {
            $file = [Environment]::ExpandEnvironmentVariables($s.file)
            if (-not (Test-Path -LiteralPath $file)) { $drift += "$($s.description): file missing ($file)"; continue }
            $node = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($part in ($s.path -split '\.')) {
                $node = if ($null -ne $node -and $node.PSObject.Properties.Name -contains $part) { $node.$part } else { $null }
            }
            if ($node -ne $s.value) { $drift += "$($s.description): '$node' (want '$($s.value)')" }
        } else {
            $drift += "$($s.description): unknown type '$($s.type)'"
        }
    }
    New-WsResult 'settings' 'FAIL' $drift 'Setting differs from desired-settings.json' -Fixed $fixed.Count -FixedItems $fixed
}

Export-ModuleMember -Function Get-SettingsHealth
