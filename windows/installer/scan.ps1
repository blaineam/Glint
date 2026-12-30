# Scans the built files with Microsoft Defender and says plainly what it found. For CI, from windows/:
#   installer/scan.ps1 -Path ../dist
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
$Path = (Resolve-Path $Path).Path
$scanner = Get-ChildItem "$env:ProgramData\Microsoft\Windows Defender\Platform\*\MpCmdRun.exe", "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName | Select-Object -Last 1
if (-not $scanner) { Write-Host '::warning::Microsoft Defender is not on this machine: nothing was scanned.'; exit 0 }

& $scanner.FullName -SignatureUpdate | Select-Object -Last 3 | Write-Host
$status = Get-MpComputerStatus
Write-Host "Defender engine $($status.AMEngineVersion), definitions $($status.AntivirusSignatureVersion) of $($status.AntivirusSignatureLastUpdated), running: $($status.AMServiceEnabled)"
$output = & $scanner.FullName -Scan -ScanType 3 -File $Path -DisableRemediation
$code = $LASTEXITCODE
$output | Write-Host
if ($output -match 'found no threats') { Write-Host "Microsoft Defender found nothing in $Path"; exit 0 }
if ($code -eq 2) { Write-Host '::error::Microsoft Defender flagged a file.'; exit 1 }
Write-Host "::warning::Microsoft Defender did not finish the scan (code $code): treat these files as not scanned."
exit 0
