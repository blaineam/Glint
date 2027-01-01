# Lays out and packs Glint's Microsoft Store package for one architecture.
#   msix/pack.ps1 -Arch x64 -BinDir target/x86_64-pc-windows-msvc/release -OutDir msix-out [-Version 2.1.0]
# Writes <OutDir>/layout-<arch>/ (installable for testing with Add-AppxPackage -Register) and
# <OutDir>/Glint-<version>-<arch>.msix. The package is unsigned: the Store signs what it publishes.
# GLINT_MSIX_NAME, GLINT_MSIX_PUBLISHER and GLINT_MSIX_PUBLISHER_DISPLAY carry the Partner Center identity.
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Arch,
    [Parameter(Mandatory)][string]$BinDir,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Version
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

if (-not $Version) {
    $Version = (Select-String -Path "$here/../Cargo.toml" -Pattern '^version\s*=\s*"([^"]+)"').Matches[0].Groups[1].Value
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "the Store needs X.Y.Z, not '$Version'" }

function Setting($name, $default) {
    $value = [Environment]::GetEnvironmentVariable($name)
    if ($value) { return $value } else { return $default }
}
$values = @{
    IdentityName         = Setting 'GLINT_MSIX_NAME' 'BlaineMiller.Glint.Dev'
    Publisher            = Setting 'GLINT_MSIX_PUBLISHER' 'CN=Glint Development'
    PublisherDisplayName = Setting 'GLINT_MSIX_PUBLISHER_DISPLAY' 'Blaine Miller'
    # The Store keeps the fourth number for itself: it must be 0.
    Version              = "$Version.0"
    Arch                 = $Arch
}

$layout = Join-Path $OutDir "layout-$Arch"
if (Test-Path $layout) { Remove-Item -Recurse -Force $layout }
New-Item -ItemType Directory -Force $layout | Out-Null
Copy-Item (Join-Path $BinDir 'Glint.exe') $layout
Copy-Item "$here/../../LICENSE", "$here/../../THIRD-PARTY-NOTICES.txt" $layout
Copy-Item -Recurse "$here/Assets" $layout

$manifest = Get-Content -Raw -Encoding utf8 "$here/AppxManifest.xml"
foreach ($key in $values.Keys) {
    $manifest = $manifest.Replace("{$key}", [Security.SecurityElement]::Escape($values[$key]))
}
Set-Content -Path (Join-Path $layout 'AppxManifest.xml') -Value $manifest -Encoding utf8

$kits = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
$makeappx = Get-ChildItem "$kits\10.*\x64\makeappx.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $makeappx) { throw "makeappx.exe not found under $kits (install the Windows SDK)" }
$package = Join-Path $OutDir "Glint-$Version-$Arch.msix"
& $makeappx.FullName pack /o /d $layout /p $package
if ($LASTEXITCODE -ne 0) { throw "makeappx failed ($LASTEXITCODE)" }
Write-Host "packed $package as $($values.IdentityName) $($values.Version)"
