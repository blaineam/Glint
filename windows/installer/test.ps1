# Installs, updates, uses and removes the built Glint the way people do, and checks what is left.
# For CI: it installs and uninstalls Glint for the user who runs it. From windows/:
#   installer/test.ps1 -Dist ../dist -Version 1.10.0 [-Next <a second build of the same version>]
param(
    [Parameter(Mandatory)][string]$Dist,
    [Parameter(Mandatory)][string]$Version,
    [string]$Next
)
$ErrorActionPreference = 'Stop'
$Dist = (Resolve-Path $Dist).Path
$number = $Version -replace '-.*$'
$msi = "$Dist\Glint-windows-x64.msi"
$portable = "$Dist\Glint-windows-x64.exe"

$installed = "$env:LOCALAPPDATA\Programs\Glint\Glint.exe"
$shortcut = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Glint.lnk"
$logFile = "$env:LOCALAPPDATA\Glint\glint.log"
$settings = 'HKCU:\Software\wemiller\Glint'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$selfInstalled = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Glint'
$script:failed = 0

function Check($what, $ok) {
    if ($ok) { Write-Host "  ok    $what"; return }
    $script:failed++
    Write-Host "  FAIL  $what" -ForegroundColor Red
    Write-Host "        running: $((Glints | ForEach-Object { "$($_.Id) $($_.Path)" }) -join ', ')"
    Write-Host "        apps: $(Entries | ForEach-Object { "$($_.PSChildName) $($_.DisplayVersion)" })"
    Write-Host "        login: $(LoginEntry); exe there: $(Test-Path $installed); shortcut: $(Test-Path $shortcut)"
    if (Test-Path (Split-Path $installed)) { Write-Host "        folder: $(Get-ChildItem -Force (Split-Path $installed) | ForEach-Object Name)" }
    if (Test-Path $logFile) { Get-Content $logFile -Tail 12 | ForEach-Object { Write-Host "        | $_" } }
}
# What Settings > Apps lists. Windows Installer files a package under HKCU, or under HKLM when an
# elevated administrator installs it, even if only for themselves.
function Entries {
    'HKCU', 'HKLM' | ForEach-Object { Get-ItemProperty "${_}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" -ErrorAction SilentlyContinue } | Where-Object DisplayName -eq 'Glint'
}
function LoginEntry { (Get-ItemProperty $run -ErrorAction SilentlyContinue).Glint }
function WaitFor($seconds, [scriptblock]$test) {
    for ($i = 0; $i -lt $seconds * 4; $i++) { if (& $test) { return $true }; Start-Sleep -Milliseconds 250 }
    return [bool](& $test)
}
# The portable exe keeps its download name.
function Glints { Get-Process Glint, Glint-windows-x64, Glint-1.9.1 -ErrorAction SilentlyContinue }
# Not Start-Process -Wait: that also waits for everything the program leaves running.
function Run($file, $arguments) {
    $p = Start-Process $file -ArgumentList $arguments -PassThru
    if (-not $p.WaitForExit(120000)) { throw "$file $arguments is still running after two minutes" }
    $p.ExitCode
}
function Msi($arguments) {
    $log = "$env:TEMP\glint-msi.log"
    $code = Run msiexec "$arguments /l*v `"$log`""
    if ($code) { Get-Content $log -Tail 60 | Write-Host; throw "msiexec $arguments ended with $code" }
}

Add-Type -Namespace Glint -Name Native -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr FindWindowW(string cls, string title);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool PostMessageW(System.IntPtr hwnd, uint msg, System.IntPtr w, System.IntPtr l);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern void keybd_event(byte vk, byte scan, uint flags, System.UIntPtr extra);
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
public static extern bool RegisterHotKey(System.IntPtr hwnd, int id, uint mods, uint vk);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool UnregisterHotKey(System.IntPtr hwnd, int id);
'@
$VolumeUp = 0xAF
function Quit {
    $w = [Glint.Native]::FindWindowW('GlintMainWindow', [NullString]::Value)
    if ($w -ne [IntPtr]::Zero) { [void][Glint.Native]::PostMessageW($w, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
    [void](WaitFor 10 { -not (Glints) })
}
function Press($vk) {
    [Glint.Native]::keybd_event($vk, 0, 1, [UIntPtr]::Zero)
    [Glint.Native]::keybd_event($vk, 0, 3, [UIntPtr]::Zero)
}
# Windows gives a hotkey to one app only, so asking for it tells whether Glint holds it.
function KeyIsFree($vk) {
    $free = [Glint.Native]::RegisterHotKey([IntPtr]::Zero, 77, 0, $vk)
    if ($free) { [void][Glint.Native]::UnregisterHotKey([IntPtr]::Zero, 77) }
    $free
}
function Log { if (Test-Path $logFile) { Get-Content -Raw $logFile } else { '' } }
function NewestLog { (Log) -replace '(?s)^.*(?=hardware brightness keys)' }

Write-Host "== What is in Glint.exe"
$info = (Get-Item $portable).VersionInfo
Check "file version $number" ($info.FileVersion -eq $Version -and "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)" -eq $number)
Check 'product, company and file name' ($info.ProductName -eq 'Glint' -and $info.CompanyName -eq 'Blaine Miller' -and $info.OriginalFilename -eq 'Glint.exe')
$dumpbin = Get-ChildItem "$env:ProgramFiles\Microsoft Visual Studio\*\*\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe", "${env:ProgramFiles(x86)}\Microsoft Visual Studio\*\*\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" -ErrorAction SilentlyContinue | Select-Object -Last 1
$imports = (& $dumpbin.FullName /nologo /imports $portable) -join "`n"
Check 'dumpbin read the imports' ($imports -match 'RegisterHotKey')
foreach ($name in 'SetWindowsHookEx', 'GetAsyncKeyState', 'PrintWindow', 'BitBlt', 'OpenProcess\b', 'WriteProcessMemory', 'CreateRemoteThread') {
    Check "doesn't import $($name -replace '\\b')" ($imports -notmatch $name)
}
foreach ($dll in 'ws2_32', 'wininet', 'winhttp', 'urlmon', 'dnsapi', 'VCRUNTIME') {
    Check "doesn't need $dll" ($imports -notmatch "(?i)$dll")
}

Write-Host "== Portable: runs where it is and installs nothing"
Start-Process $portable
Check 'runs' (WaitFor 15 { (Log) -match "started v$([regex]::Escape($Version))" })
Start-Sleep 1
Check 'no copy, no Start menu entry, no login entry' (-not (Test-Path $installed) -and -not (Test-Path $shortcut) -and -not (LoginEntry))
Check 'nothing in Settings > Apps' (-not (Entries))
Check 'holds the volume keys' ((NewestLog) -match 'volume keys held by Glint' -and -not (KeyIsFree $VolumeUp))
Check 'listens for brightness keys' ((NewestLog) -match 'raw input\): listening')
Quit
Check 'quits when asked, and gives the volume keys back' (-not (Glints) -and (KeyIsFree $VolumeUp))
Check '--install is refused and installs nothing' ((Run $portable '--install') -eq 2 -and -not (Test-Path $installed))

Write-Host "== Settings decide what Glint listens to"
Set-ItemProperty $settings RouteVolume 0
Set-ItemProperty $settings InterceptBrightness 0
Clear-Content $logFile
Start-Process $portable
[void](WaitFor 15 { (Log) -match 'started v' })
Start-Sleep 1
Check 'volume keys off: Windows keeps them' ((Log) -notmatch 'held by Glint' -and (KeyIsFree $VolumeUp))
Check 'brightness keys off: no raw input' ((Log) -match 'raw input\): off' -and (Log) -notmatch 'listening')
Quit
Set-ItemProperty $settings RouteVolume 1
Set-ItemProperty $settings InterceptBrightness 1

Write-Host "== Taking over from Glint 1.9.1, which installed itself"
$old = "$env:TEMP\Glint-1.9.1.exe"
Invoke-WebRequest https://github.com/blaineam/Glint/releases/download/v1.9.1/Glint-windows-x64.exe -OutFile $old
if ((Get-FileHash $old).Hash -ne '45C66729FE8F59E7AC3D673D471E06F3463FC62E9341B140241EC040B188A631') { throw 'not the released 1.9.1' }
[void](Run $old '--install')
Check '1.9.1 installed itself and runs' ((WaitFor 15 { Glints }) -and (Test-Path $selfInstalled) -and (Test-Path $installed))
Set-ItemProperty $settings BrightnessStep 1000
Set-ItemProperty $settings DebugLogging 1
Start-Sleep 2
$started = Get-Date
Msi "/i `"$msi`" /qn"
Check "$Version replaced it" ((Get-Item $installed).VersionInfo.FileVersion -eq $Version)
Check 'the old Glint was closed' (-not (Glints | Where-Object { $_.StartTime -lt $started }))
Check 'one entry in Settings > Apps, the new one' (@(Entries).Count -eq 1 -and (Entries).DisplayVersion -eq $number -and -not (Test-Path $selfInstalled))
Check 'settings kept' ((Get-ItemProperty $settings).BrightnessStep -eq 1000)
Check 'Start menu entry and login entry' ((Test-Path $shortcut) -and (LoginEntry) -eq "`"$installed`" --background")

Write-Host "== Volume keys, pressed"
Quit
Clear-Content $logFile
Start-Process $installed
Check 'opens from where it is installed' (WaitFor 15 { (Log) -match 'volume keys held by Glint' })
Press $VolumeUp
Check 'the volume key reaches Glint' (WaitFor 5 { (Log) -match 'volume key 0xAF' })

if ($Next) {
    Write-Host "== Update while it runs, with launch at login turned off"
    Remove-ItemProperty $run Glint
    $before = (Glints).Id
    Msi "/i `"$((Resolve-Path $Next).Path)\Glint-windows-x64.msi`" /qn"
    Check 'updated' ((Test-Path $installed) -and @(Entries).Count -eq 1)
    Check 'launch at login stays off' (-not (LoginEntry))
    Check 'settings kept' ((Get-ItemProperty $settings).BrightnessStep -eq 1000)
    Check 'Windows closed Glint and opened it again' (WaitFor 20 { $g = @(Glints); $g.Count -eq 1 -and $g[0].Id -ne $before })
}

Write-Host "== Uninstall while it runs"
if (-not (Test-Path $run)) { New-Item $run | Out-Null }
Set-ItemProperty $run Glint "`"$installed`" --background"
$code = (Entries).PSChildName
Msi "/x $code /qn"
Check 'Glint and its folder are gone' (-not (Glints) -and -not (Test-Path (Split-Path $installed)))
Check 'Start menu entry, login entry and Settings > Apps entry are gone' (-not (Test-Path $shortcut) -and -not (LoginEntry) -and -not (Entries))
Check 'settings and log are gone' (-not (Test-Path $settings) -and -not (Test-Path (Split-Path $logFile)))

Write-Host "== For everyone, by an administrator"
Msi "/i `"$msi`" ALLUSERS=1 /qn"
$everyone = "$env:ProgramFiles\Glint\Glint.exe"
Check 'in Program Files, nothing in this profile' ((Test-Path $everyone) -and @(Entries).Count -eq 1 -and -not (Test-Path $installed) -and -not (LoginEntry))
Check 'the third-party notices are beside it' (Test-Path "$env:ProgramFiles\Glint\THIRD-PARTY-NOTICES.txt")
Msi "/x $((Entries).PSChildName) /qn"
Check 'gone again' (-not (Test-Path (Split-Path $everyone)) -and -not (Entries))

Write-Host "== By someone who isn't an administrator"
$name = 'glint-standard'
$password = ConvertTo-SecureString "$([guid]::NewGuid())aA1!" -AsPlainText -Force
New-LocalUser $name -Password $password | Out-Null
Add-LocalGroupMember -SID S-1-5-32-545 -Member $name -ErrorAction SilentlyContinue
$who = [pscredential]::new("$env:COMPUTERNAME\$name", $password)
$shared = "$env:PUBLIC\glint-test"
New-Item -ItemType Directory -Force $shared | Out-Null
Copy-Item $msi $shared
icacls $shared /grant "${name}:(OI)(CI)M" | Out-Null
$theirs = "$env:SystemDrive\Users\$name\AppData\Local\Programs\Glint"
# Windows Server, which CI runs on, forbids this by default. Windows 10 and 11 allow it: do as they do.
$policy = 'HKLM:\Software\Policies\Microsoft\Windows\Installer'
if (-not (Test-Path $policy)) { New-Item $policy | Out-Null }
Set-ItemProperty $policy DisableMSI 0 -Type DWord
foreach ($step in '/i', '/x') {
    $p = Start-Process msiexec -Credential $who -LoadUserProfile -WorkingDirectory $shared -PassThru -ArgumentList "$step `"$shared\Glint-windows-x64.msi`" /qn /l*v `"$shared\log.txt`""
    $done = $p.WaitForExit(60000)
    Check "msiexec $step works" ($done -and $p.ExitCode -eq 0)
    if ($step -eq '/i') { Check 'Glint is in their folder' (Test-Path "$theirs\Glint.exe") } else { Check 'and gone again' (-not (Test-Path $theirs)) }
    if (-not $done -or $p.ExitCode) { Get-Content "$shared\log.txt" -Tail 40 -ErrorAction SilentlyContinue | Write-Host }
}
Remove-ItemProperty $policy DisableMSI
Remove-LocalUser $name

if ($script:failed) { throw "$($script:failed) checks failed" }
Write-Host 'All installer checks passed.'
