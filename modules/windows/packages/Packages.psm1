# Windows package ownership: every app is managed by exactly one package manager (packages.json).
# Keep this file ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).
Set-StrictMode -Version Latest
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WindowsSetup.psm1') -Force -Global

function Get-PkgKey([string]$Name, $Aliases) {
    $k = ($Name.ToLowerInvariant() -replace '[^a-z0-9]', '')
    if ($null -ne $Aliases -and $Aliases.PSObject.Properties.Name -contains $k) { $k = $Aliases.$k }
    $k
}

function Get-PkgInventory {
    # One row per (manager, package) with a normalized key. winget IDs use the segment after the
    # publisher (Git.Git -> git, Mozilla.Firefox.de -> firefox).
    $aliases = Get-WsConfigValue (Get-WsConfig 'packages' 'packages.json') 'aliases' $null
    $scoopDir = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $HOME 'scoop' }
    $scoopApps = Join-Path $scoopDir 'apps'
    if (Test-Path -LiteralPath $scoopApps) {
        Get-ChildItem -LiteralPath $scoopApps -Directory | Where-Object Name -ne 'scoop' | ForEach-Object {
            [pscustomobject]@{ Manager = 'scoop'; Id = $_.Name; Key = (Get-PkgKey $_.Name $aliases) }
        }
    }
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $tmp = Join-Path $env:TEMP ("pkgwinget-{0}.json" -f $PID)
        try {
            winget export -o $tmp --accept-source-agreements --disable-interactivity *> $null
            if (Test-Path -LiteralPath $tmp) {
                foreach ($src in (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8 | ConvertFrom-Json).Sources) {
                    $name = $src.SourceDetails.Name
                    foreach ($p in $src.Packages) {
                        $id = $p.PackageIdentifier
                        $seg = if ($name -eq 'winget' -and $id -like '*.*') { ($id -split '\.')[1] } else { $id }
                        [pscustomobject]@{ Manager = $(if ($name -eq 'msstore') { 'msstore' } else { 'winget' }); Id = $id; Key = (Get-PkgKey $seg $aliases) }
                    }
                }
            }
        } finally { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
    }
    if (Get-Command choco -ErrorAction SilentlyContinue) {
        choco list -r 2>$null | Where-Object { $_ -match '^[^|]+\|' } | ForEach-Object {
            $id = ($_ -split '\|')[0]
            if ($id -notin 'chocolatey', 'chocolatey-core.extension') {
                [pscustomobject]@{ Manager = 'choco'; Id = $id; Key = (Get-PkgKey $id $aliases) }
            }
        }
    }
}

function Get-PackagesHealth {
    $cfg = Get-WsConfig 'packages' 'packages.json'
    $expected = @(Get-WsConfigValue $cfg 'expectedManagers' @('winget', 'scoop'))
    $allow = @(Get-WsConfigValue $cfg 'allowMultiple' @())
    $deprecated = @(Get-WsConfigValue $cfg 'deprecatedManagers' @())
    $inventory = @(Get-PkgInventory)
    $seen = @($inventory | ForEach-Object Manager | Select-Object -Unique)

    # A manager that returns nothing makes the other checks blind: that is a FAIL, never a silent PASS.
    New-WsResult 'pkg-coverage' 'FAIL' @($expected | Where-Object { $seen -notcontains $_ } |
            ForEach-Object { "$_ returned no packages (missing or failed in this context)" }) 'Package manager could not be read'
    New-WsResult 'packages' 'FAIL' @($inventory | Group-Object Key |
            Where-Object { @($_.Group | ForEach-Object Manager | Select-Object -Unique).Count -gt 1 -and $allow -notcontains $_.Name } |
            ForEach-Object { "$($_.Name): $(($_.Group | ForEach-Object { "$($_.Manager):$($_.Id)" }) -join ' + ')" }) `
        'App managed by more than one package manager'
    New-WsResult 'pkg-deprecated' 'WARN' @($inventory | Where-Object { $deprecated -contains $_.Manager } |
            ForEach-Object { "$($_.Manager):$($_.Id)" }) 'Package managed by a deprecated manager'
}

Export-ModuleMember -Function Get-PkgInventory, Get-PackagesHealth
