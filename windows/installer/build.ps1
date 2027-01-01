# Builds everything a release offers for Windows. Run from windows/ after `cargo build --release` for both targets.
#   installer/build.ps1 -Version 1.10.0 -OutDir ../dist
# Writes to OutDir:
#   Glint-windows-<arch>.exe       portable
#   Glint-windows-<arch>.msi       installer
#   Glint-windows-symbols.zip      Glint.pdb for each, for debuggers and reviewers
#   Glint-windows-sbom.cdx.json    every library in Glint.exe (CycloneDX)
#   Glint-windows-THIRD-PARTY-NOTICES.txt  their licences (the .msi installs them too)
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$OutDir
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
# Windows Installer versions are numbers only: 1.10.0-rc.1 is packaged as 1.10.0.
if ($Version -notmatch '^(\d+\.\d+\.\d+)(-rc\.\d+)?$') { throw "expected X.Y.Z or X.Y.Z-rc.N, not '$Version'" }
$number = $Matches[1]

New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$symbols = Join-Path ([IO.Path]::GetTempPath()) "glint-symbols-$PID"

Push-Location $root
try {
    dotnet tool restore
    if ($LASTEXITCODE) { throw 'could not restore WiX' }
    foreach ($arch in 'x64', 'arm64') {
        $target = @{ x64 = 'x86_64'; arm64 = 'aarch64' }[$arch] + '-pc-windows-msvc'
        $built = "target/$target/release"
        $exe = Join-Path $OutDir "Glint-windows-$arch.exe"
        Copy-Item "$built/Glint.exe" $exe
        New-Item -ItemType Directory -Force "$symbols/$arch" | Out-Null
        Copy-Item "$built/Glint.pdb" "$symbols/$arch/"

        $msi = Join-Path $OutDir "Glint-windows-$arch.msi"
        dotnet wix build "$PSScriptRoot/Glint.wxs" -arch $arch -d "Version=$number" -d "Exe=$exe" -bindpath $PSScriptRoot -pdbtype none -out $msi
        if ($LASTEXITCODE) { throw "wix build failed for $arch" }
    }
    # Beside the portable .exe among the release files.
    Copy-Item "$root/../THIRD-PARTY-NOTICES.txt" (Join-Path $OutDir 'Glint-windows-THIRD-PARTY-NOTICES.txt')
    Compress-Archive -Force "$symbols/*" (Join-Path $OutDir 'Glint-windows-symbols.zip')
    Remove-Item -Recurse -Force $symbols

    if (Get-Command cargo-cyclonedx -ErrorAction SilentlyContinue) {
        cargo cyclonedx --format json --target x86_64-pc-windows-msvc --override-filename glint-sbom
        if ($LASTEXITCODE) { throw 'cargo cyclonedx failed' }
        Move-Item -Force glint-sbom.json (Join-Path $OutDir 'Glint-windows-sbom.cdx.json')
        # It writes one for the shared crate as well, which the first already lists.
        Remove-Item -ErrorAction SilentlyContinue ../core/glint-sbom.json
    }
    else { Write-Warning 'cargo-cyclonedx is not installed: no SBOM' }
}
finally { Pop-Location }
Get-ChildItem $OutDir | Format-Table Name, Length
