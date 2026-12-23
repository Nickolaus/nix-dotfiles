# Shared helpers for the Windows side of nix-dotfiles.
# Runs on Windows PowerShell 5.1 (what the scheduled task uses) and PowerShell 7.
# Keep this file ASCII: Windows PowerShell 5.1 reads BOM-less scripts as ANSI.
Set-StrictMode -Version Latest
# Modules do not inherit the caller's script-scope preference: without this, interactive runs continue past errors.
$ErrorActionPreference = 'Stop'

$script:ModulesRoot = $PSScriptRoot

function Get-WsInstallRoot {
    # Installed layout: <root>\modules (this folder) and <root>\host (host config).
    Split-Path -Parent $script:ModulesRoot
}

function Get-WsHostName {
    if ($env:NIX_DOTFILES_WINDOWS_HOST) { return $env:NIX_DOTFILES_WINDOWS_HOST }
    $info = Join-Path (Get-WsInstallRoot) 'install.json'
    if (Test-Path -LiteralPath $info) {
        # A corrupt install.json must not crash the health check after it has run: fall back.
        try {
            $h = (Get-Content -LiteralPath $info -Raw -Encoding UTF8 | ConvertFrom-Json).hostName
            if ($h) { return $h }
        } catch { }
    }
    $env:COMPUTERNAME.ToLowerInvariant()
}

function Get-WsHostConfigDir {
    # Installed: <root>\host. Repository checkout: <repo>\hosts\<host>\windows.
    $installed = Join-Path (Get-WsInstallRoot) 'host'
    if (Test-Path -LiteralPath $installed) { return $installed }
    $repoRoot = Split-Path -Parent (Split-Path -Parent $script:ModulesRoot)
    Join-Path (Join-Path (Join-Path $repoRoot 'hosts') (Get-WsHostName)) 'windows'
}

function Get-WsStateDir([string]$Sub) {
    # Mutable state (reports, quarantine, snapshots) never lives in the deployed tree.
    $base = if ($env:NIX_DOTFILES_WINDOWS_STATE) { $env:NIX_DOTFILES_WINDOWS_STATE }
            else { Join-Path $env:LOCALAPPDATA 'nix-dotfiles\windows-state' }
    $dir = if ($Sub) { Join-Path $base $Sub } else { $base }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $dir
}

function Read-WsJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Merge-WsObject($Base, $Overlay) {
    # Overlay rules (host config over module defaults), applied recursively:
    #   arrays append (strings/numbers deduplicated, objects kept as they are), objects merge,
    #   scalars and type mismatches: overlay wins. Keys are case-insensitive.
    #   "_replace": [keys] in the overlay object replaces those keys instead of merging them.
    # Never assign through $( ) here: it unrolls one-element arrays into scalars (output is enumerated,
    # see about_Pipelines).
    if ($null -eq $Base) { return $Overlay }
    if ($null -eq $Overlay) { return $Base }
    $isObj = { param($v) $v -is [System.Management.Automation.PSCustomObject] }
    if (-not (& $isObj $Base) -or -not (& $isObj $Overlay)) { return $Overlay }
    $replace = @()
    if ($null -ne $Overlay.PSObject.Properties['_replace']) { $replace = @($Overlay._replace) }
    $out = [ordered]@{}
    foreach ($p in $Base.PSObject.Properties) { $out[$p.Name] = $p.Value }
    foreach ($p in $Overlay.PSObject.Properties) {
        if ($p.Name -eq '_replace') { continue }
        if (-not $out.Contains($p.Name) -or $replace -contains $p.Name) { $out[$p.Name] = $p.Value; continue }
        $cur = $out[$p.Name]
        if ($cur -is [array] -and $p.Value -is [array]) {
            $list = New-Object System.Collections.Generic.List[object]
            foreach ($v in @($cur) + @($p.Value)) {
                if ($null -eq $v) { continue }
                if (($v -is [string] -or $v -is [ValueType]) -and $list.Contains($v)) { continue }
                $list.Add($v)
            }
            $out[$p.Name] = $list.ToArray()
        } elseif ((& $isObj $cur) -and (& $isObj $p.Value)) {
            $out[$p.Name] = Merge-WsObject $cur $p.Value
        } else {
            $out[$p.Name] = $p.Value
        }
    }
    [pscustomobject]$out
}

function Get-WsConfig([string]$Feature, [string]$Name) {
    # Module default (<modules>\<feature>\defaults\<name>) overlaid by host config (<host>\<feature>\<name>).
    $default = Read-WsJson (Join-Path (Join-Path (Join-Path $script:ModulesRoot $Feature) 'defaults') $Name)
    $hostCfg = Read-WsJson (Join-Path (Join-Path (Get-WsHostConfigDir) $Feature) $Name)
    Merge-WsObject $default $hostCfg
}

function Get-WsConfigValue($Config, [string]$Name, $Default) {
    # Indexer, not .Properties.Name: StrictMode throws on the latter for an empty object ({}).
    if ($null -ne $Config -and $null -ne $Config.PSObject.Properties[$Name]) { return $Config.$Name }
    $Default
}

function New-WsResult {
    param([string]$Check, [string]$Level, $Items, [string]$Message, [int]$Fixed = 0, [string[]]$FixedItems = @())
    $list = @($Items | Where-Object { $null -ne $_ -and "$_" -ne '' })
    $final = if ($list.Count) { $Level } elseif ($Fixed -gt 0) { 'FIXED' } else { 'PASS' }
    [pscustomobject]@{
        Check = $Check; Level = $final; Count = $list.Count; Message = $Message; Items = $list
        Fixed = $Fixed; FixedItems = @($FixedItems)
    }
}

function New-WsSkip([string]$Check, [string]$Message) {
    [pscustomobject]@{ Check = $Check; Level = 'SKIP'; Count = 0; Message = $Message; Items = @(); Fixed = 0; FixedItems = @() }
}

function Test-WsIsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Show-WsToast([string]$Title, [string]$Text) {
    # WinRT toasts from Windows PowerShell 5.1, out of process so PowerShell 7 callers work too.
    $esc = { param($s) [Security.SecurityElement]::Escape($s) -replace "'", "''" }
    $ps = @"
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
`$x = New-Object Windows.Data.Xml.Dom.XmlDocument
`$x.LoadXml('<toast><visual><binding template="ToastGeneric"><text>$(& $esc $Title)</text><text>$(& $esc $Text)</text></binding></visual></toast>')
`$id = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier(`$id).Show([Windows.UI.Notifications.ToastNotification]::new(`$x))
"@
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ps))
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc -WindowStyle Hidden
}

Export-ModuleMember -Function *-Ws*, Get-WsConfigValue
