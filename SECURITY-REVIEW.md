# Reviewing Glint

For people who decide whether Glint may run on a computer: what it touches, what it doesn't, and how to check both. It covers Windows first, then Linux and Mac. Found a problem? See [SECURITY.md](SECURITY.md).

Glint lets a keyboard's brightness and volume keys control an external monitor over DDC/CI, the control channel in the monitor's own cable. It is open source under the [GNU AGPL, version 3 or later](LICENSE) and free, with no accounts and no paid edition.

## In short

- **No network.** Glint has no network code and no updater. It works fully offline. *Glint website* and *Support future development* in its menu open a page in the default browser when someone clicks them; nothing else leads outside.
- **No administrator rights** on Windows, neither to install for one user nor to run.
- **It can't see typing on Windows.** It asks Windows for the volume keys, two brightness shortcuts and media-key reports. There is no keyboard hook.
- **No telemetry.** Settings and a small log stay on the computer.
- **No drivers, services, scheduled tasks or browser extensions** on Windows.

## Windows

### What it uses, and why

| What | Why | When | Code |
|---|---|---|---|
| Monitor configuration API (`dxva2.dll`) | Reads and sets the monitor's brightness, volume and mute | On start, on display changes, on a key press or slider move | [`ddc.rs`](windows/src/ddc.rs) |
| `RegisterHotKey` for volume up, down and mute | Sends the keys to the monitor's speakers | While *Intercept volume keys* is on and Glint is to handle them; otherwise they are released | [`app.rs`](windows/src/app.rs) |
| `RegisterHotKey` for two brightness shortcuts | Ctrl+Alt+Page Up / Page Down, or the pair chosen in the menu | While *Intercept brightness keys* is on | [`app.rs`](windows/src/app.rs) |
| Raw input, HID page `0x0C` usage `0x01` only | Brightness keys on keyboards that have them. Windows has no key code for these. This page carries media keys; typing is on page `0x01`, which Glint doesn't ask for | While *Intercept brightness keys* is on | [`hidkeys.rs`](windows/src/hidkeys.rs) |
| Display configuration API | Finds displays, and sets Windows' *SDR content brightness* on HDR displays. Setting it uses a request type Microsoft hasn't documented, the one Windows' own Settings app sends | As above | [`hdr.rs`](windows/src/hdr.rs) |
| WMI, `root\WMI` | Brightness of a laptop's own screen | As above | [`wmi.rs`](windows/src/wmi.rs) |
| Core Audio | Which device plays sound, and Windows' volume in sync mode. No recording | As above | [`audio.rs`](windows/src/audio.rs) |

### What it leaves on the computer

| Where | What |
|---|---|
| `%LOCALAPPDATA%\Programs\Glint\Glint.exe` | The app, from the installer (`%ProgramFiles%\Glint` when installed for everyone) |
| `HKCU\Software\wemiller\Glint` | Settings |
| `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, value `Glint` | Launch at login. Written by the per-user installer, switched in Glint's menu |
| `%LOCALAPPDATA%\Glint\glint.log` | Log, at most two files of about 256 KB: versions, monitor names and capabilities, the sound device's name, errors. With *Debug logging* on, also which volume or media key was pressed |
| Start menu entry, *Settings › Apps* entry | From the installer |

Glint doesn't change other programs, firewall or security settings, and starts no other program except the browser or the log folder from its menu.

### Installing, also offline

`Glint-windows-x64.msi` and `Glint-windows-arm64.msi` are ordinary Windows Installer packages. They hold one program and its icon, no scripts or DLLs, download nothing, and need nothing else to be installed first.

```
msiexec /i Glint-windows-x64.msi                       for the signed-in user, no administrator rights
msiexec /i Glint-windows-x64.msi /qn GLINT_STARTATLOGIN=0    silently, without launch at login
msiexec /i Glint-windows-x64.msi /qn ALLUSERS=1        for everyone, in Program Files (as administrator)
```

Where a policy only lets administrators install software, use the last one.

Windows does the installing, updating and uninstalling. Two steps run `Glint.exe` itself: after an install by hand the package opens it, and an uninstall runs `Glint.exe --remove-user-data`, which deletes that user's settings, log and login entry ([`user_data.rs`](windows/src/user_data.rs)). Read the whole package in [`Glint.wxs`](windows/installer/Glint.wxs), or open the `.msi` in any MSI table viewer.

`Glint-windows-x64.exe` and `Glint-windows-arm64.exe` are the same program without an installer. They run from any folder and copy themselves nowhere.

Up to version 1.9.1 the exe installed, updated and removed itself, and it used a low-level keyboard hook. Neither is in Glint any more, and the `.msi` replaces such a copy.

### Checking the program

- **Version information** is filled in, and matches the release.
- **Nothing is packed, encrypted or obfuscated.** The exe is optimized for size.
- **Debug symbols** for every release are in `Glint-windows-symbols.zip`.
- **Libraries** are listed in `Glint-windows-sbom.cdx.json` (CycloneDX). They are Microsoft's `windows` crates and their helpers, plus tools that only run during the build.
- **Imports** are checked in every build: [`test.ps1`](windows/installer/test.ps1) fails if Glint imports a keyboard hook, screen capture, another process' memory or a network library. The same script installs, updates and removes Glint on a real Windows and checks what is left.
- **Microsoft Defender** scans the built files in the [Windows workflow](.github/workflows/windows.yml); its log says what was found and with which definitions.

## Linux

Glint for Linux is experimental. It needs more access than on Windows, because Linux has no hotkey service that works the same on every desktop:

- A [udev rule](linux/packaging/60-glint.rules) lets the person signed in at the computer reach the monitors' I²C buses, `/dev/uinput` and **keyboard input devices**. It doesn't apply to remote sessions or other users. While it is there, any program that person runs can read the keyboard, not only Glint. If that is unacceptable, don't install Glint for Linux.
- Glint takes over keyboards that have brightness or volume keys and passes every key it doesn't handle on through a virtual keyboard. It doesn't store or log typed keys ([`input.rs`](linux/src/input.rs)).
- The packages load the `i2c-dev` and `uinput` modules. They and `sudo glint setup` are the only parts that run as root; the app runs as the user.
- It talks to the desktop over D-Bus and to `pactl` for the volume, and takes commands on a Unix socket that only the same user can open. It has no network code.
- Settings are in `~/.config/glint`, the log in `~/.local/state/glint`.

`sudo glint setup --remove`, or removing the package, takes the rule away again. Libraries are listed in `glint-linux-sbom.cdx.json`.

## Mac

- Signed with a Developer ID and notarized by Apple. Not sandboxed, because the sandbox blocks the monitor connection.
- On macOS 27.3 and later it reads the keys as shortcuts and needs no privacy permission. Earlier versions use Accessibility or Input Monitoring, chosen in Settings, and receive only the brightness, volume and media keys.
- No network code, and no other libraries.

## Checking a download

Every release lists SHA-256 checksums: `Glint-windows-SHA256SUMS.txt` and `Glint-linux-SHA256SUMS.txt`. On Windows:

```
certutil -hashfile Glint-windows-x64.msi SHA256
```

GitHub shows its own checksum next to each file on the [release page](https://github.com/blaineam/Glint/releases), and every file is built by the [release workflow](.github/workflows/release.yml), whose log is public.

The Windows and Linux downloads aren't signed yet ([SIGNING.md](SIGNING.md)). The [Microsoft Store](https://apps.microsoft.com/detail/9P1FWJFH6063) version is signed by Microsoft.

## Building it yourself

```
cd windows
cargo build --release --locked --target x86_64-pc-windows-msvc
cargo test --locked --target x86_64-pc-windows-msvc
```

`Cargo.lock` fixes every library's version and checksum. The package is made by [`build.ps1`](windows/installer/build.ps1) with WiX 5.
