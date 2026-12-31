<p align="center">
  <a href="https://wemiller.com/apps/glint/"><img src="docs/readme/icon.png" width="128" height="128" alt="Glint's app icon"></a>
</p>

<h1 align="center">Glint</h1>

<p align="center"><b>Press a key. The monitor answers.</b></p>

<p align="center">
  <a href="https://github.com/blaineam/Glint/releases/latest/download/Glint.dmg"><img src="docs/readme/download.png" height="44" alt="Download Glint for Mac"></a>&nbsp;
  <a href="https://apps.microsoft.com/detail/9P1FWJFH6063"><img src="docs/readme/microsoft-store.png" height="44" alt="Get Glint for Windows from the Microsoft Store"></a>&nbsp;
  <a href="https://wemiller.com/apps/glint/"><img src="docs/readme/website.png" height="44" alt="See more on the website"></a>
</p>

<p align="center">
  <img src="docs/readme/hero.webp" width="100%" alt="Glint on Windows: brightness and volume sliders for three monitors, and the small indicators for brightness, volume and mute">
</p>

There's a tiny button behind your monitor. You can't see it, so you feel around for it, press the wrong one, and now the menu is in Portuguese. Glint lets you leave that button alone.

It makes the brightness and volume keys on your keyboard work on the monitor you plugged in. The real backlight gets brighter or dimmer, not a gray film on top of the picture.

## What the keys do now

- **All together now.** One press, and every screen goes up or down as one, the built-in one included.
- **Or one at a time.** Turn sync off, and the keys only change the screen your cursor is on.
- **Sound follows the sound.** Playing through the monitor? The volume keys turn its speakers up and down. Headphones work as they always have.
- **It can vanish.** Hide the menu bar icon and Glint keeps listening. Open the app again when you want it back.
- **Very little of it.** A small app that waits for a key, with no ads, no tracking and no account.

## Get it

Glint is free on every system, and there's no paid version.

- **Mac:** [download Glint.dmg](https://github.com/blaineam/Glint/releases/latest/download/Glint.dmg), or run `brew install --cask blaineam/tap/glint`. You need Apple silicon and macOS 13 or later.
- **Windows 10 and 11 (preview):** the [Microsoft Store](https://apps.microsoft.com/detail/9P1FWJFH6063), or the installer for [most PCs](https://github.com/blaineam/Glint/releases/latest/download/Glint-windows-x64.msi) and for [ARM PCs](https://github.com/blaineam/Glint/releases/latest/download/Glint-windows-arm64.msi).
- <a id="linux-experimental"></a>**Linux (experimental):** `.deb`, `.rpm` and `.tar.gz` files are on the [releases page](https://github.com/blaineam/Glint/releases/latest). It hasn't been tried on real monitors yet, so be careful with it, and read [how to set it up](docs/GUIDE.md#linux-experimental) first.

Most monitors with their own brightness menu will work. On a Mac before macOS 27.3, Glint asks for Accessibility access so that it can hear the keys. It only gets the brightness, volume and media keys, never what you type.

## Build it yourself

For the Mac app you need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/blaineam/Glint.git
cd Glint
xcodegen generate
open Glint.xcodeproj
```

The Windows and Linux versions are written in Rust. Run `cargo build --release` in the `windows` or `linux` folder.

[The Glint guide](docs/GUIDE.md) has every setting and the answers to common questions. [How Glint works](docs/HOW-IT-WORKS.md) follows a key press all the way to the monitor.

## Lend a hand

Does your monitor ignore Glint? We'd love to know, and [the guide says what to send](docs/GUIDE.md#if-your-monitor-doesnt-listen). Other bugs, ideas and pull requests are welcome too. [Open an issue](https://github.com/blaineam/Glint/issues), or read [how to contribute](CONTRIBUTING.md) first. We keep things friendly here, and the [code of conduct](CODE_OF_CONDUCT.md) says how. For a security problem, please use **Report a vulnerability** on the Security tab.

## Code signing policy

The Mac app is notarized by Apple, and the Microsoft Store version is signed by Microsoft. The other downloads aren't signed yet. [SIGNING.md](SIGNING.md#code-signing-policy) says what gets signed, who approves it, and how to check a download.

## License

Glint is free software under the [GNU AGPL, version 3 or later](LICENSE). Read it, change it and share it, as long as you pass the same freedoms on.

The name, icon and artwork stay with Glint, and [TRADEMARKS.md](TRADEMARKS.md) explains what that means for a fork. Versions shared before December 31, 2026 were MIT licensed and stay that way, and [that license](LICENSES/MIT.txt) is kept here.

<p align="center"><sub>Made by <a href="https://wemiller.com">Blaine Miller</a>, along with <a href="https://wemiller.com/apps/">a whole family of apps</a>.</sub></p>
