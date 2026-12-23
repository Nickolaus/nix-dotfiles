# Declared Windows settings (desired-settings.json). Registry entries are repaired with -Fix;
# JSON files owned by running apps are only reported, because the app may overwrite them on exit.
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
# Modules do not inherit the caller's script-scope preference: without this, interactive runs continue past errors.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

function ConvertTo-WsComparable($Value) {
    # Type-strict comparison key: "False" vs false and [1] vs 1 must count as drift.
    if ($null -eq $Value) { return 'null' }
    ConvertTo-Json -InputObject $Value -Compress -Depth 8
}

function ConvertTo-WsRegistryValue($Value, [string]$Kind) {
    # Registry values are typed by their kind, not by JSON: compare and write in that type,
    # otherwise e.g. kind String with JSON false could never converge.
    switch ($Kind) {
        'String'       { return [string]$Value }
        'ExpandString' { return [string]$Value }
        'DWord'        { return [int64]$Value }
        'QWord'        { return [int64]$Value }
        'MultiString'  { return , [string[]]@($Value) }
        default        { return $Value }
    }
}

function Get-SettingsHealth([switch]$Fix) {
    $cfg = Get-WsConfig 'settings' 'desired-settings.json'
    $settings = @(Get-WsConfigValue $cfg 'settings' @())
    if (-not $settings.Count) { return New-WsSkip 'settings' 'no desired settings declared for this host' }
    $drift = @(); $fixed = @()
    foreach ($s in $settings) {
        # A bad declaration, a denied write or an unreadable file is reported for that entry; it must not
        # take down the other settings.
        $label = 'entry without description'
        try {
            $label = $s.description
            if ($s.type -eq 'registry') {
                $key = [Environment]::ExpandEnvironmentVariables($s.key)
                # A missing key or value is drift, not an error (StrictMode throws on absent properties).
                # Raw value: ExpandString must compare unexpanded, or a %VAR% setting would drift forever.
                $kind = Get-WsConfigValue $s 'kind' 'DWord'
                try { $want = ConvertTo-WsRegistryValue $s.value $kind } catch { $want = $null }
                if ($null -eq $want -or ($kind -eq 'DWord' -and ($want -lt 0 -or $want -gt 4294967295))) {
                    $drift += "$($s.description): invalid declared value $(ConvertTo-WsComparable $s.value) for kind $kind"
                    continue
                }
                $regKey = Get-Item -LiteralPath $key -ErrorAction SilentlyContinue
                $cur = $null; $curKind = $null
                if ($null -ne $regKey -and @($regKey.GetValueNames()) -contains $s.name) {
                    $curKind = [string]$regKey.GetValueKind($s.name)
                    $raw = $regKey.GetValue($s.name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                    # DWORDs come back signed (0xFFFFFFFF -> -1); compare them unsigned like the declaration.
                    if ($curKind -eq 'DWord') { $cur = [int64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$raw), 0) }
                    else { $cur = ConvertTo-WsRegistryValue $raw $curKind }
                }
                if ($curKind -ne $kind -or (ConvertTo-WsComparable $cur) -ne (ConvertTo-WsComparable $want)) {
                    if ($Fix) {
                        if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
                        $writeValue = $want
                        if ($kind -eq 'DWord') { $writeValue = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$want), 0) }
                        New-ItemProperty -LiteralPath $key -Name $s.name -Value $writeValue -PropertyType $kind -Force | Out-Null
                        $fixed += $s.description
                    } else {
                        $have = if ($null -eq $curKind) { 'missing' } else { "$curKind $(ConvertTo-WsComparable $cur)" }
                        $drift += "$($s.description): $have (want $kind $(ConvertTo-WsComparable $want))"
                    }
                }
            } elseif ($s.type -eq 'json') {
                $file = [Environment]::ExpandEnvironmentVariables($s.file)
                if (-not (Test-Path -LiteralPath $file)) { $drift += "$($s.description): file missing ($file)"; continue }
                $node = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($part in ($s.path -split '\.')) {
                    # Plain assignment: an if-expression would unroll a one-element array ([1] -> 1; output is
                    # enumerated, see about_Pipelines).
                    if ($null -ne $node -and $node.PSObject.Properties.Name -contains $part) { $node = $node.$part } else { $node = $null }
                }
                if ((ConvertTo-WsComparable $node) -ne (ConvertTo-WsComparable $s.value)) {
                    $drift += "$($s.description): $(ConvertTo-WsComparable $node) (want $(ConvertTo-WsComparable $s.value))"
                }
            } else {
                $drift += "$($s.description): unknown type '$($s.type)'"
            }
        } catch {
            $drift += "${label}: $($_.Exception.Message)"
        }
    }
    New-WsResult 'settings' 'FAIL' $drift 'Setting differs from desired-settings.json' -Fixed $fixed.Count -FixedItems $fixed
}

Export-ModuleMember -Function Get-SettingsHealth
