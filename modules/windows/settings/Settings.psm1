# Declared Windows settings (desired-settings.json). Registry entries are repaired with -Fix;
# JSON files owned by running apps are only reported, because the app may overwrite them on exit.
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

function ConvertTo-WsComparable($Value) {
    # Type-strict comparison key: "False" vs false and [1] vs 1 must count as drift.
    if ($null -eq $Value) { return 'null' }
    ConvertTo-Json -InputObject $Value -Compress -Depth 8
}

function Get-SettingsHealth([switch]$Fix) {
    $cfg = Get-WsConfig 'settings' 'desired-settings.json'
    $settings = @(Get-WsConfigValue $cfg 'settings' @())
    if (-not $settings.Count) { return New-WsSkip 'settings' 'no desired settings declared for this host' }
    $drift = @(); $fixed = @()
    foreach ($s in $settings) {
        if ($s.type -eq 'registry') {
            $key = [Environment]::ExpandEnvironmentVariables($s.key)
            # A missing key or value is drift, not an error (StrictMode throws on absent properties).
            $item = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
            $cur = $null
            if ($null -ne $item -and $item.PSObject.Properties[$s.name]) { $cur = $item.($s.name) }
            if ((ConvertTo-WsComparable $cur) -ne (ConvertTo-WsComparable $s.value)) {
                if ($Fix) {
                    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
                    $kind = Get-WsConfigValue $s 'kind' 'DWord'
                    New-ItemProperty -LiteralPath $key -Name $s.name -Value $s.value -PropertyType $kind -Force | Out-Null
                    $fixed += $s.description
                } else { $drift += "$($s.description): $(ConvertTo-WsComparable $cur) (want $(ConvertTo-WsComparable $s.value))" }
            }
        } elseif ($s.type -eq 'json') {
            $file = [Environment]::ExpandEnvironmentVariables($s.file)
            if (-not (Test-Path -LiteralPath $file)) { $drift += "$($s.description): file missing ($file)"; continue }
            $node = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($part in ($s.path -split '\.')) {
                # Plain assignment: an if-expression would unroll a one-element array ([1] -> 1).
                if ($null -ne $node -and $node.PSObject.Properties.Name -contains $part) { $node = $node.$part } else { $node = $null }
            }
            if ((ConvertTo-WsComparable $node) -ne (ConvertTo-WsComparable $s.value)) {
                $drift += "$($s.description): $(ConvertTo-WsComparable $node) (want $(ConvertTo-WsComparable $s.value))"
            }
        } else {
            $drift += "$($s.description): unknown type '$($s.type)'"
        }
    }
    New-WsResult 'settings' 'FAIL' $drift 'Setting differs from desired-settings.json' -Fixed $fixed.Count -FixedItems $fixed
}

Export-ModuleMember -Function Get-SettingsHealth
