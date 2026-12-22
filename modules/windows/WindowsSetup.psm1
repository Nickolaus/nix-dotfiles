# Shared helpers for the Windows side of nix-dotfiles.
# Runs on Windows PowerShell 5.1 (what the scheduled task uses) and PowerShell 7.
# Keep this file ASCII: Windows PowerShell 5.1 reads BOM-less scripts as ANSI.
Set-StrictMode -Version Latest

$script:ModulesRoot = $PSScriptRoot

function Get-WsInstallRoot {
    # Installed layout: <root>\modules (this folder) and <root>\host (host config).
    Split-Path -Parent $script:ModulesRoot
}

function Get-WsHostName {
    $info = Join-Path (Get-WsInstallRoot) 'install.json'
    if (Test-Path -LiteralPath $info) {
        return (Get-Content -LiteralPath $info -Raw -Encoding UTF8 | ConvertFrom-Json).hostName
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
    # Arrays concatenate (unique, order kept), objects merge one level deep, scalars: overlay wins.
    if ($null -eq $Base) { return $Overlay }
    if ($null -eq $Overlay) { return $Base }
    $out = [ordered]@{}
    foreach ($p in $Base.PSObject.Properties) { $out[$p.Name] = $p.Value }
    foreach ($p in $Overlay.PSObject.Properties) {
        $cur = $(if ($out.Contains($p.Name)) { $out[$p.Name] } else { $null })
        if ($cur -is [array] -and $p.Value -is [array]) {
            $out[$p.Name] = @(@($cur) + @($p.Value) | Select-Object -Unique)
        } elseif ($cur -is [System.Management.Automation.PSCustomObject] -and $p.Value -is [System.Management.Automation.PSCustomObject]) {
            $m = [ordered]@{}
            foreach ($q in $cur.PSObject.Properties) { $m[$q.Name] = $q.Value }
            foreach ($q in $p.Value.PSObject.Properties) { $m[$q.Name] = $q.Value }
            $out[$p.Name] = [pscustomobject]$m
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
    if ($null -ne $Config -and $Config.PSObject.Properties.Name -contains $Name) { return $Config.$Name }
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
