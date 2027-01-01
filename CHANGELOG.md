# Changelog

## Unreleased

### Changed
- The Windows and Linux downloads now carry the licence notices of the third-party software inside them, and their D-Bus library is updated.

## v1.10.0

This release is about Glint for Windows behaving like the ordinary, inspectable app it is, with fewer antivirus false alarms. The Mac and Linux apps work as before.

### Added
- **Windows: a normal installer.** `Glint-windows-x64.msi` (and `-arm64`) installs Glint for your user without admin rights, updates it, and removes it from **Settings › Apps**, all done by Windows itself. It takes over from Glint 1.8 and 1.9 and keeps your settings. Administrators can install it for everyone, silently and offline.
- **For security reviewers:** [SECURITY-REVIEW.md](SECURITY-REVIEW.md) lists everything Glint uses on each system. Releases now come with debug symbols and a list of every library (SBOM).

### Changed
- **Windows: `Glint-windows-x64.exe` is now portable only.** It no longer copies, updates or deletes itself, and `--install` and `--uninstall` are gone: use the `.msi`.
- **Windows: no keyboard hook.** The volume keys are ordinary hotkeys that Glint holds only while it needs them, and it stops listening for brightness keys when *Intercept brightness keys* is off. If another app already uses the volume keys, the menu says so.

### Fixed
- **Windows: Glint didn't start on a PC without Microsoft's Visual C++ runtime.** It no longer needs it.
- **Windows:** the exe's numeric version said 1.7.0 whatever the release.
- **Windows:** trying a second copy of Glint no longer points launch at login at that copy.

## v1.9.1

### Added
- **Mac: the keys without any permission.** Settings › Keyboard Controls › *Read the keys with* now offers *Shortcuts*, and macOS 27.3 and later start with it. While a monitor Glint controls is connected, macOS turns the brightness and volume keys into F16–F20 and Glint uses those as shortcuts, so it needs neither System & App Protection Override nor Input Monitoring, and macOS doesn't react to the keys a second time. While it does, F16–F20 on a full-size keyboard control brightness and volume too. The keys go back to macOS on the lock screen, in the screen saver, with no such monitor, and when Glint quits or crashes: a small helper copy of Glint watches for that and gives them back.

### Changed
- **Mac:** *Only listen to keys* is now *Input Monitoring* in that menu. Earlier macOS versions keep the method they used.

### Fixed
- **Mac: Glint made macOS warn about it at every launch without access.** It now asks for control of the Mac only when you choose *Accessibility* and press the button for it.
- **Mac:** a permission granted while Glint is running is picked up without a relaunch where macOS reports it.

## v1.9.0

### Added
- **Mac: Only listen to keys** (Settings › Keyboard Controls, off by default). Glint can follow the brightness and volume keys with Input Monitoring instead of the access macOS 27.3 lists as control of your entire Mac. The trade-off: macOS reacts to the keys too, so its own indicator appears, the Mac's own screen and speakers move in macOS's steps, and with *Sync with built-in display* off a MacBook's own screen changes along with the monitor. After switching it on, quit Glint, remove it from System & App Protection Override, reopen it and allow Input Monitoring.

### Changed
- **Mac: Glint is only handed the brightness and volume keys.** Its event tap used to include every key press, which it ignored. It no longer asks for them.
- **Mac: no key feature, no permission.** With both *Intercept brightness keys* and *Intercept volume keys* off, Glint releases its access and doesn't ask for any.

### Security
- Linux: the control socket is owner-only (0600) and reads at most one short line per connection. All GitHub Actions are pinned to commit SHAs, the Pages workflow no longer holds `id-token: write` outside its deploy job, and the store-screens DPI input is passed through the environment. serde moves off a yanked release. See `SECURITY-AUDIT.md`.

## v1.8.0

### Added
- **Windows: install for your user, no admin** — on first run, Glint offers to install itself: it's copied to `%LOCALAPPDATA%\Programs\Glint`, gets a Start menu shortcut, starts at login from there, and is listed in **Settings › Apps** (per-user Uninstall entry) with a working Uninstall that removes the app, shortcut, login entry, settings and log. Running a newer downloaded exe offers to update the installed copy (closing the running one first); the same or an older version just opens the installed copy. *No* keeps Glint portable and isn't asked again; the tray menu's *Install Glint…* installs later and hands over to the installed copy. Command line: `--install`, `--uninstall [--quiet]`, `--portable`. All new text is in the 9 languages.
- **Shared version ordering** (`logic::compare_versions`, pre-releases before finals) in the core, with tests.

### Changed
- **Windows dependencies:** the `windows` and `windows-core` crates move to 0.101 (together, with their `windows-*` support crates). No behavior change.

## v1.7.0

### Fixed
- **Hotkey names follow the keyboard's language** — the *Brightness hotkeys* menu (Windows and Linux) showed "Ctrl+Alt+Page Down / Page Up" in every language while the welcome message used local key names; it now reads e.g. "Strg+Alt+Bild ab / Bild auf" in German, "Ctrl+Alt+Av Pág / Re Pág" in Spanish.

### Added
- **Glint for Linux (experimental, untested on real hardware — use with caution)** in `linux/`: Rocky Linux/RHEL 8+, Ubuntu, Raspberry Pi OS and SteamOS first, and any systemd distribution. Static musl binaries for x86_64, ARM64 and ARMv7 (no glibc dependency, so the same build runs on Rocky 8 and current releases), as `.deb`, `.rpm` and a tarball with a per-user `install.sh` for SteamOS.
  - DDC/CI spoken directly over `/dev/i2c-N`, with monitors found through `/sys/class/drm` and EDID (buses matched by EDID for NVIDIA's proprietary driver); laptop and Steam Deck panels through systemd-logind.
  - Keys through evdev on X11, Wayland, Game Mode and the console: keyboards with brightness/volume keys are grabbed and everything else is passed through a uinput virtual keyboard (lock-key LEDs mirrored back), so volume keys can be taken when sound goes to a monitor. Same hotkey choices as Windows. Keyboards plugged in or switched in by a KVM are picked up within two seconds; monitors are rescanned on hotplug.
  - Same settings and rules as Mac and Windows (sync with system volume via `pactl`, intercept/always-intercept, write-only volume, mute memory, write verification), a StatusNotifierItem tray menu, notification-based level indicator, launch at login as a systemd user service, and the 9 languages, chosen from the POSIX locale.
  - `sudo glint setup` (run by the packages and `install.sh`) installs a udev rule granting the seat user (`uaccess`) access to I²C, uinput and keyboards, and loads `i2c-dev` and `uinput`; `--remove` undoes it. `glint status`, `glint brightness …` and `glint volume …` on the command line.
- **Shared core** — the step math, settings model, mute and routing rules and UI strings now live in `core/` (crate `glint-core`), used by both the Windows and Linux apps; `core/tools/gen_strings.py` generates the strings for both.
- **Linux packages carry the release version** — `.deb`/`.rpm` versions come from the release tag (`linux/packaging/build-release.sh`, shared by CI and releases), and a `Linux release assets` workflow can rebuild a release's Linux packages without re-running the Mac and Windows jobs. (The first v1.7.0 upload was labelled 1.6.0; it was replaced.)
- **CI** — a `Linux` workflow runs fmt, clippy (warnings as errors) and tests, cross-builds all three binaries, smoke-tests them on Rocky Linux 8, Ubuntu 20.04, Arch and Debian (ARM64 and ARMv7 under QEMU), and installs the `.deb` and `.rpm`; releases attach the Linux packages.

## v1.6.0

### Added
- **Glint for Windows (preview)** — a native Windows 10/11 tray app in `windows/` (Rust, one ~1 MB exe for x64 and ARM64, no installer, no admin rights). It controls external monitors over DDC/CI through the Windows monitor configuration API:
  - **Brightness keys** — keyboards with brightness keys (HID Consumer usages 0x6F/0x70, e.g. Mac-layout keyboards) work directly through Raw Input, with Glint repeating a held key; Windows has no key code for them. Hotkeys work on any keyboard: Ctrl+Alt+Page Down / Page Up by default, or Ctrl+Alt+F1/F2, plain F1/F2 (Apple keyboards without Boot Camp drivers), F14/F15 or off from the tray menu. Cursor-aware. Built-in laptop panels are adjusted through WMI.
  - **Volume and mute keys** drive the monitor's speakers over DDC when Windows plays through a monitor (HDMI, DisplayPort, USB-C); otherwise Windows handles them. Mute is one decision across monitors and restores each monitor's own pre-mute volume, as on the Mac.
  - **Sync all displays and Windows volume** — on by default, as the Mac's *Sync with built-in display*: brightness keys move every display to the cursor display's level; volume and mute keys move Windows' own volume and every monitor's speakers together.
  - **Mac settings parity** — *Intercept brightness keys*, *Always intercept brightness* (monitors that take DDC writes but not reads start at an assumed 50%), *Intercept volume keys*, *Always intercept volume*, *Write-only volume*, brightness/volume step (1–10%, default 6.25%), launch at login (per-user Run key), hidden-icon mode (open Glint again to show it), on-screen indicator, and *Diagnostics* with *Debug logging* and the log folder.
  - **Tray flyout with sliders** — a click on the tray icon opens per-display brightness and volume sliders (the Mac popover); right-click opens the settings menu, which also offers 10% brightness and volume levels per display. A pill OSD shows the level at the bottom of the screen under the cursor.
  - **Localized** into the Mac app's languages (de, es, fr, it, ja, ko, pt-BR, zh-Hans), reusing the Mac translations where the strings are shared; `windows/tools/gen_strings.py` generates the table and a test fails if any UI string is untranslated.
  - **Brightness on HDR displays** — monitors lock their backlight in HDR, so DDC brightness is ignored (Windows' own brightness control too). For a display Windows drives in HDR, Glint's keys, hotkeys and sliders adjust Windows' SDR content brightness (Settings › Display › HDR) instead, labelled *Brightness (HDR)*; turning HDR off switches back to DDC on the next key press. Reading the HDR state and SDR white level uses documented display-configuration calls; setting the white level uses the undocumented `DisplayConfigSetDeviceInfo` type that Windows Settings sends, guarded by a layout test.
  - **DDC diagnostics** — each scan logs the monitor's MCCS capabilities string (or that nothing answered), debug logging records every DDC read and write, and the first write of brightness and of volume on each monitor is read back. When a monitor accepts a write but doesn't apply it (a KVM, dock, adapter or EDID emulator dropping DDC/CI writes, or a picture mode locking the control), Glint logs it and shows a one-time notification instead of silently showing a level that never reached the screen.
  - Monitors are rescanned after display changes, device changes (KVM switches) and resume. DDC runs on its own thread, and held keys are coalesced into one write.
- **Release pipeline** — tagged releases now attach `Glint-windows-x64.exe`, `Glint-windows-arm64.exe` and SHA-256 sums next to the Mac DMG; a new `Windows` workflow runs fmt, clippy (warnings as errors), tests and both builds on every change to `windows/`.

## v1.5.1

### Fixed
- **Brightness key right after the slider** — a brightness key pressed within two seconds of moving the menu-bar slider (or of sync mode's first keystroke) stepped from a stale cached value and jumped back (e.g. 46 → slider 80 → key gave 52 instead of 86). Slider writes now update the same cache volume writes already did.
- **Mute restores each monitor's own volume** — DDC unmute used to write a fixed 50%, so a monitor at 20% came back much louder. Glint now remembers each monitor's volume before muting (per monitor, by vendor/model/serial, persisted so unmuting after a relaunch still restores it) and puts it back; 50% is only the fallback when no earlier volume is known. The restored value also seeds the DDC adjust cache, so a volume key right after unmute steps from it.
- **Mute with several monitors is one decision** — Mute toggled every display independently and showed the last one's state, so a monitor already at 0 jumped to 50% while the OSD said "unmuted" and the other monitor went silent. Now if anything Glint controls is audible, everything is muted; otherwise everything is unmuted. Displays without DDC audio are still ignored.

## v1.5.0

### Added
- **Configurable brightness and volume step** ([#3](https://github.com/blaineam/Glint/issues/3)) — Settings gains *Brightness step* and *Volume step* pickers (1, 2, 3, 4, 5, 6.25, 8 or 10% per key press). The step applies to external displays over DDC, the built-in display and the Mac's own volume. The default stays 6.25% (1/16, matching macOS), so nothing changes until you pick a different step. Translated into all shipped languages.

### Fixed
- **OSD overlay compiler warning cleared** — the hide timer now captures the overlay weakly instead of mixing a weak inner capture with an implicit strong one.

## v1.4.4

### Changed
- **Apple silicon only** — release builds are now arm64-only (`ARCHS[sdk=macosx*] = arm64`, `EXCLUDED_ARCHS[sdk=macosx*] = x86_64` in `project.yml`). Apple's September 2026 guidance lets apps that require macOS 13+ drop Intel, and macOS 27 runs only on Apple silicon. Intel Macs should stay on v1.4.3.

### Fixed
- **DDC on Macs with more than one display port (Mac mini, Mac Studio)** — the port a display is attached to is now discovered instead of assumed. Apple silicon publishes one `DCPAVServiceProxy` per physical port (HDMI, each Thunderbolt) even when the port is empty; with a single monitor Glint always talked to the first proxy, so a monitor on the "other" port (e.g. a Mac mini driving a DisplayPort monitor over Thunderbolt) saw every read fail and both rows showed *Not applicable*. Candidate ports are now ordered (last port that answered → EDID UUID match in the IORegistry → positional guess → unclaimed ports) and probed with a real DDC read until one replies; the winner is remembered per display and re-discovered on display reconfiguration. Writes go through the same resolution so they can't land on an empty or neighbouring port. Ports another connected display would claim positionally are skipped unless the EDID says otherwise, so a monitor without DDC can't fall through to its neighbour.
- **Two compiler warnings cleared** — the menu-bar visibility observer now asserts main-actor isolation (`MainActor.assumeIsolated`) instead of calling MainActor-isolated methods from a nonisolated closure, and the CoreAudio device-name lookup receives its +1 `CFString` as `Unmanaged` instead of forming a raw pointer to a `CFString` variable.

### Added
- **Settings → "Support Future Development"** (MillerKit 1.2.0): a heart row in the *Enjoying Glint?* block that opens wemiller.com/support — GitHub Sponsors, Ko-fi, a one-time tip.

### Build
- **Unit coverage 26.6% → 73.7%** — the menu-bar popover, Settings form, OSD pill, Settings/Support window controllers, media-key event-tap plumbing and app-delegate reopen routing are now unit-tested over injected fakes (off-screen windows, a fake event tap, in-memory DDC/CoreAudio), and Soren's `unit` suite enforces a coverage floor. The views, `MediaKeyInterceptor`, `OSDOverlay` and the window controllers gained optional initializer parameters for this; app behaviour is unchanged.
- **MillerKit pinned at 1.3.0** — `Package.resolved` had stayed at 1.2.0 after `project.yml` moved to `from: "1.2.2"` (structural funding-link gate), so every `xcodebuild` re-resolved the package and rewrote the lockfile, leaving the tree dirty after any build. The pin now records what the requirement actually resolves to; 1.3.0 itself only registers Kern in MillerKit's shared suite registry, nothing Glint-visible.

### Docs
- **Landing page redesign** — glint.wemiller.com is now a short magazine page: one promise, one "Download for Mac" button (Homebrew and source as quiet links, macOS 13 + Apple silicon stated under it), the live desk demo as the hero, three stories (real backlight over DDC, the screen under your cursor, volume through the monitor's speakers) each with a small drawn scene, one trust beat, a seven-question FAQ and a closing button. The nine-card feature grid, size callout and separate support section are gone (the support link lives in the trust beat); the Google Fonts import is dropped for the system font; `docs/i18n/i18n.js` is synced with the portfolio's runtime.
- **Support future development** — the landing page and README gained a support block with GitHub Sponsors and Ko-fi links (plus a link to every way to support at wemiller.com/support). Glint stays free: no ads, no tracking, no subscription

## v1.4.3

### Fixed
- **Settings no longer duplicates Support** — removed the redundant “Open Support in Its Own Window” button; support/feedback stay inline via MillerKit’s `SupportSection`. The detachable support window remains available from the menu bar **Support…** item.

## v1.4.2

### Changed
- **MillerKit 1.1.0** — real version display, working privacy link, and shared About presentation

## v1.4.1

### Icon
- **Liquid-glass app icon** — the monitor-and-sun glyph is now a transparent Icon Composer layer over a purple manifest fill (taken from the original artwork's gradient), so macOS renders the same glass depth (shadow + translucency) as the rest of the suite. Previously the layer was a fully opaque square that occluded the fill and read as a flat tile.
- `Scripts/generate-assets.swift` now emits the transparent glyph layer alongside the .icns and DMG assets

## v1.4.0

### Localization
- **Fully localized in 8 languages** — German, Spanish, French, Italian, Japanese, Korean, Portuguese (Brazil), and Simplified Chinese, across the menu bar UI, settings, and support window

### Added
- **Dedicated support window** — help, feedback, and the rest of the app family in one place (via the shared MillerKit support kit)

### Build
- **MillerKit now resolves from GitHub** (`blaineam/MillerKit` 1.0.0) instead of a local sibling checkout, so CI builds no longer depend on the machine layout

## v1.3.11

### Icon
- **App icon background fills the full square** — removed pre-baked rounded corners and transparency from icon generation scripts (`generate-assets.swift`, `generate-web-assets.swift`); the design now extends edge-to-edge and macOS applies its own squircle mask, eliminating visible transparent corners in Finder, Dock, and Spotlight

## v1.3.10

### Build
- **App icon now sourced from the asset catalog** — removed the post-build `.icns` injection from `Scripts/build-dmg.sh`; the icon now comes exclusively from `Assets.xcassets/AppIcon.appiconset` as compiled by `actool`, eliminating a duplicate icon source that could drift from the bundled catalog
- **project.yml version aligned** — `CFBundleShortVersionString` had drifted to 1.3.8 in `project.yml` while shipped builds were 1.3.9; both `project.yml` and `Info.plist` are now in sync

## v1.3.9

### Icon
- **Refreshed app icon to match Apple's macOS guidelines** — removed the 10% inset that was making the squircle float in extra padding, and scaled the monitor-with-glint logo up to fill the icon properly; affects the in-app icon, the DMG installer, and all web/portfolio icons
- **Bundle plist version aligned** — the Info.plist `CFBundleShortVersionString` had drifted to 1.3.2 across several releases; now correctly reflects the released version

## v1.3.8

- **Fix Swift 6 strict concurrency errors**: Add `@MainActor` annotation to `promptAccessibility()` and wrap the OSD fade-out completion handler with `MainActor.assumeIsolated` to satisfy Sendable closure requirements
- **Runtime API resolution for future macOS resilience**: IOAVService (Apple Silicon DDC) and DisplayServices (built-in brightness) are now resolved at runtime via `dlsym`/`dlopen` instead of link-time binding. If Apple removes or renames these private symbols in a future macOS, Glint still launches and falls back to IOKit APIs instead of crashing on startup
- **Runtime transport detection**: DDC transport selection (IOAVService vs IOFramebuffer) is now based on runtime symbol availability instead of compile-time `#if arch(arm64)`, making the app resilient to future hardware changes

## v1.3.7

- **Write-only volume mode**: New toggle in Settings that skips DDC volume reads entirely — initializes at 50% and tracks volume in memory, sending only DDC writes. Fixes monitors (e.g., some LG displays) where DDC volume reads always fail but writes work fine
- Volume adjustment falls back to write-only automatically when `ddc.adjust` fails and the setting is enabled

## v1.3.6

- **Exponential backoff DDC reads**: Failed reads now retry up to 3 times with exponential backoff (100ms, 200ms, 400ms), fixing volume reads that fail after brightness reads on rate-limited LG monitors
- **Default max volume/brightness to 100**: If a monitor reports a current value but a zero or missing max, Glint defaults max to 100 instead of showing broken sliders
- **Smart key interception**: Brightness and volume keys are only intercepted when DDC successfully detected that capability on startup. If DDC volume reads fail, volume keys pass through to macOS as normal
- **Always intercept override**: New per-control "Always intercept" toggles in Settings for monitors that respond to DDC writes but not reads

## v1.3.5

- **Serial DDC queue**: All I2C operations (reads and writes) now go through a serial `DispatchQueue`, preventing concurrent bus access that caused LG monitors to drop commands. Every operation enforces a 100ms cooldown before hitting the bus
- **Startup reliability**: DDC retry loop no longer re-reads values that already succeeded — if brightness reads OK on the first attempt, only volume is retried. Retry delay increased from 100ms to 500ms to give LG monitors more recovery time
- **TTL read cache**: 2-second read cache avoids hammering DDC reads on rapid key presses. Cache is updated after every successful write so subsequent adjustments stay accurate without extra reads

## v1.3.4

- **TTL read cache for DDC**: Adds a 2-second read cache to avoid hammering DDC reads on rate-limited monitors (e.g., LG). Rapid key presses reuse the cached value and write immediately; on cache miss a real DDC read is performed with an I2C settling delay before writing. Cache is updated after every successful write so subsequent adjustments stay accurate without extra reads
- **Volume adjust uses ddc.write**: Volume adjustment now uses direct `ddc.write` calls with cached reads instead of raw `ddc.read` per keystroke, fixing volume control failures on monitors that rate-limit DDC commands

## v1.3.3

- **Fix volume adjustment**: Use `ddc.read` then `ddc.write` for volume changes instead of `ddc.adjust` which added an unnecessary 50ms delay between read and write

## v1.3.2

- **DDC read retries on startup**: Initial display refresh now retries DDC reads up to 3 times with 100ms delays — fixes "N/A" sliders on monitors that need time to respond after connection
- **I2C bus settling delay**: Added 50ms delay between DDC read and write in adjust commands — fixes monitors (e.g., some LG displays) that drop writes arriving too quickly after a read
- **Adjust returns max value**: DDC adjust now updates both current and max values in the display state, ensuring sliders and OSD always have correct ranges

## v1.3.0

- **Debug logging**: Optional debug log that records DDC commands, audio routing decisions, display detection, and I2C results to `~/Library/Application Support/Glint/debug.log` — toggle in Settings with a button to reveal the log in Finder
- **Better audio/display name matching**: Partial word-level matching for audio device names against display names (e.g., "LG HDR" matches "LG HDR 4K (2)")

## v1.2.3

- **USB-C hub audio detection**: Volume keys now correctly use DDC for monitors connected through USB-C hubs/docks by matching the audio device name against connected display names

## v1.2.2

- **Fix About version**: Settings now reads version from the app bundle instead of a hardcoded string

## v1.2.1

- **Mute OSD**: Mute key now shows a muted speaker icon when muting and the volume level when unmuting
- **Accessibility restart notice**: Alert and settings view now inform users that Glint must be relaunched after enabling Accessibility access

## v1.2.0

- **Smart volume routing**: Volume keys now automatically use DDC when audio output is HDMI/DisplayPort, and system volume when using built-in speakers, headphones, USB, or Bluetooth — switches gracefully when you change output devices
- **Audio-aware mute**: Mute key targets the correct output based on the active audio device

## v1.1.0

- **Cursor-aware brightness**: When sync is off, brightness keys now only adjust the display the cursor is on
- **Proper display sync**: When sync is on, the first brightness key press forces all displays (built-in + externals) to match the cursor display's brightness before adjusting them together
- **Menu bar slider sync**: Dragging a brightness slider in the menu bar popover now propagates to all displays when sync is enabled
- **OSD on correct screen**: The brightness overlay now appears on the screen the cursor is on

## v1.0.0

- Initial release
- DDC/CI brightness and volume control for external displays via keyboard media keys
- Sync mode to keep built-in and external displays in lockstep
- Subtle pill-style OSD overlay
- Invisible mode (hide from menu bar and dock)
- Launch at login
- Menu bar popover with per-display brightness and volume sliders
