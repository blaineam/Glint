# Contributing to Glint

Glint lets your keyboard's brightness and volume keys control an external monitor over DDC, on Mac, Windows and Linux. Thank you for thinking about helping. Small fixes, bug reports and good questions are all welcome.

## Before you start

- Please read our [Code of Conduct](CODE_OF_CONDUCT.md). Be kind; assume good intent.
- For anything bigger than a small fix, please **open an issue first** so we can talk about the approach
  before you spend a week on it.
- Found a security problem? Do not open a public issue. Follow [SECURITY.md](SECURITY.md) instead.

## Build and test

**Mac.** You need Xcode and [xcodegen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate
xcodebuild -scheme Glint -configuration Release build
xcodebuild test -scheme Glint       # unit tests (GlintTests)
```

The `GlintUITests` scheme runs UI tests against fixture monitors, so you do not need a monitor or Accessibility permission. Debug builds use their own bundle ID and never touch an installed Glint. To try real DDC you need an external monitor that supports it.

**Windows and Linux** are written in Rust: `cd windows && cargo build --release`, or `cd linux && cargo build --release`.

## Style

Match the code around yours. The Mac app is plain Swift and IOKit with no extra frameworks, and we would like to keep it that way. Rust code follows the `rustfmt.toml` in each folder (`cargo fmt`). New visible text needs translations in every language we ship.

## Proposing a change

1. Fork the repository and make a branch.
2. Keep the change focused: one idea per pull request, with the tests that go with it.
3. Run the checks above, then open a pull request that says what changed and why.

## License of your contribution

Contributions are accepted under the project's [GNU AGPL, version 3 or later](LICENSE). By opening a pull request you confirm that you wrote the change, or have the right to submit it, and that it may be distributed under that license.

The name, icon and artwork are not licensed: see [TRADEMARKS.md](TRADEMARKS.md).

## Reporting a bug

Open an issue and tell us what you did, what you expected, what happened instead, and your version and
device or system. A screenshot or log helps. Please leave personal data out of it.

Thanks again. We are glad you are here.
