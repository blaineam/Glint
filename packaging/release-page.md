## ✨ Glint @VERSION@

DDC display control from your keyboard. Tiny, invisible, always ready.

### What's new
@NEWS@

### Install on Mac
1. Download `Glint.dmg` below
2. Open the DMG and drag Glint to Applications
3. Launch Glint and grant Accessibility access when prompted

**Notarized by Apple** — safe to run on any Mac.

### Install on Windows 10/11 (no admin needed)
1. Download `Glint-windows-x64.msi` (most PCs) or `Glint-windows-arm64.msi` (Snapdragon/ARM PCs) below
2. Open it. Glint installs for your user, opens in the tray and starts when you sign in; uninstall it from Settings › Apps. A newer .msi updates it and keeps your settings, also if you have Glint 1.8 or 1.9. If Windows asks to close Glint first, choose OK.

Prefer not to install? `Glint-windows-x64.exe` and `Glint-windows-arm64.exe` are the same app, portable. The downloads aren't code-signed yet, so Windows may ask before opening them. The [Microsoft Store](https://apps.microsoft.com/detail/9P1FWJFH6063) version is signed by Microsoft. For security reviews and managed PCs, see [SECURITY-REVIEW.md](../../blob/main/SECURITY-REVIEW.md).

Glint lives in the tray. Brightness: your keyboard's brightness keys, or **Ctrl+Alt+Page Up / Page Down** (changeable in the tray menu). Click the tray icon for sliders, right-click for settings. Volume keys drive your monitor's speakers when Windows plays through it.

### Install on Linux (experimental — untested, use with caution)
Glint for Linux hasn't been tested on real monitors yet. Please report problems with the output of `glint status`.
- Ubuntu, Debian, Raspberry Pi OS: `sudo apt install ./glint_*_amd64.deb` (or `_arm64` / `_armhf`)
- Rocky, RHEL, Fedora, openSUSE: `sudo dnf install ./glint-*.x86_64.rpm` (or `.aarch64`)
- SteamOS and others: extract `glint-linux-x86_64.tar.gz` (or `aarch64` / `armv7`) and run `./install.sh`

---
_See [CHANGELOG](../../blob/main/CHANGELOG.md) for details._
