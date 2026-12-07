# Brew Man

A native macOS app for managing the Homebrew Brewfiles in `~/brewfile`. It replaces the
old Python web app, which only displayed what was installed.

It works on the four component files that `~/brewfile/Brewfile` loads:
`Brewfile.Tap`, `Brewfile.Brew`, `Brewfile.Cask` and `Brewfile.Mas`.

## Status

Phase 1 (this skeleton) is read-only:

- Parses the four files. Each line is kept as written, so a parse and render gives back the same text.
- Lists entries by category, with search and a commented-out filter.
- Runs `brew bundle check` and shows what is not installed.

## Roadmap

1. Toggle an entry between active and commented out (`#cask "x"`).
2. Add an entry, inserted in sorted position.
3. Install: `brew bundle install --no-upgrade`, with live output.
4. Cleanup: show `brew bundle cleanup` as a dry run first, and let you keep an item (add or uncomment it) before anything is removed.
5. Retire `~/brewfile/web_app` once this covers the same ground.

Casks that need `sudo` (Tunnelblick, Logi Options+) cannot ask for a password from a
GUI app. The install step will need an askpass helper or a hand-off to Terminal.

## Layout

    Sources/BrewManCore    model, parser, BrewRunner (no UI, tested)
    Sources/BrewMan        SwiftUI app
    Tests/                 Swift Testing suites
    scripts/bundle.sh      build and wrap into build/BrewMan.app
    Resources/Info.plist   bundle metadata

## Build and run

    swift build
    swift test
    swift run BrewMan       # runs the app directly
    scripts/bundle.sh       # builds build/BrewMan.app

It reads `~/brewfile` and runs `/opt/homebrew/bin/brew` directly, so it is not
sandboxed. This is a local build, not for the App Store.
