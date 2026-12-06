<img src="assets/app-icon.png" width="96" height="96" alt="SubLimits icon">

# SubLimits

A native macOS menu bar app that shows how much of your AI subscription limits is left.

- **Menu bar**: the provider's mark and the percentage left in the current 5-hour window.
- **Popover**: one glass card per provider with a single bar (5-hour usage drawn over weekly
  usage). Click a card for each limit and its reset time.
- **Control Centre control** and a **desktop widget** that show the same numbers.
- **Settings**: add, rename, disable or remove providers; choose which one the menu bar shows.

Providers: **Claude** (Claude Code sign-in) and **Antigravity** (`agy` sign-in).

## Requirements

macOS 26 or newer, Xcode 26 or newer, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Build and install

```sh
xcodegen generate
xcodebuild -project SubLimits.xcodeproj -scheme SubLimits -configuration Release -derivedDataPath build build
cp -R build/Build/Products/Release/SubLimits.app /Applications/ && open /Applications/SubLimits.app
```

The app is ad-hoc signed. To add the control, open Control Centre → Edit Controls and search for
"Subscription Limits".

## Where the numbers come from

- **Claude**: `GET api.anthropic.com/api/oauth/usage` with Claude Code's sign-in from the login
  keychain. When that token has expired, the `claude` CLI is asked instead (`get_usage`), which
  renews its own sign-in.
- **Antigravity**: `agy usage --json` (Antigravity 1.5.22+).

The app writes `~/Library/Application Support/SubLimits/snapshot.json`; the sandboxed widget
extension only reads that file. Nothing leaves your Mac except the requests above.

## Layout

| Path | What |
| --- | --- |
| `App/` | Menu bar app: fetchers, store, popover, settings |
| `Widget/` | Control Centre control and desktop widget |
| `Shared/` | Models and the bar view used by both |
| `scripts/make-icon.swift` | Draws the app icon |

The Claude and Antigravity marks belong to their owners and are used only to label each provider.
