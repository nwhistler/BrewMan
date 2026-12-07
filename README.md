# Brew Man

A native macOS app for managing the Homebrew Brewfiles in `~/brewfile`. It replaces the
old Python web app, which only displayed what was installed.

It works on the four component files that `~/brewfile/Brewfile` loads:
`Brewfile.Tap`, `Brewfile.Brew`, `Brewfile.Cask` and `Brewfile.Mas`.

## Status

Phases 1 to 4 and the follow-ups below are done. Phase 1 is read-only:

- Parses the four files. Each line is kept as written, so a parse and render gives back the same text.
- Lists entries by category, with search and a commented-out filter.
- Runs `brew bundle check` and shows what is not installed.

- Installs with `brew bundle install --no-upgrade` and streams the output into a sheet (Cancel stops brew). Casks that need `sudo` get a native password dialog through a `SUDO_ASKPASS` helper written to `~/Library/Application Support/BrewMan/askpass.sh`. Homebrew adds `-A` to its own `sudo` calls when that variable is set. A `sudo` call inside a cask's own scripts that does not use `-A` would still fail.
- Previews `brew bundle cleanup` (dry run only, never `--force`). Each removable item has a Keep button that uncomments or adds its Brewfile entry. Tick items and confirm to uninstall exactly those: casks first, then formulae, then taps, one `brew uninstall`/`untap` per item with live output. It does not run `brew bundle cleanup --force`, so the `brew cleanup` Cellar step is never triggered. Nothing is ticked by default, and a failure on one item does not stop the others.
- Searches Homebrew (formulae and casks) from the Add sheet. Picking a result fills in the name and type and shows its description and homepage; results already in a Brewfile are marked. The App Store (`mas`) and taps are still typed by hand.
- Upgrades: lists outdated formulae and casks (`brew outdated`), with Refresh Index (`brew update`) and one `brew upgrade` per ticked package, streamed live. Pinned packages are skipped. Casks that need `sudo` use the askpass dialog.
- The Add sheet also searches the App Store (`mas search`, which fills in the id) and checks that a tap exists on GitHub (`github.com/user/homebrew-repo`).
- Install, removal and upgrade logs hide Homebrew warning blocks (such as tap deprecation notices) and show a count; a button shows them dimmed. Errors are never hidden.
- The Dock icon shows how many Brewfile items are not installed.
- Update notifications: while the app is open it checks on launch and every 6 hours. Settings (⌘,) has a switch that installs a launchd agent (`~/Library/LaunchAgents/com.nate.BrewMan.updatecheck.plist`) that runs `BrewMan --check-updates` daily at 10:00 with no window, so the notice arrives when the app is closed too. It runs `brew update`, then `brew outdated`. You are told at most once per 20 hours, and the same list is repeated only after 3 days. Clicking the notification opens the Upgrades sheet. This needs the built app (`scripts/bundle.sh`), because notifications do not work from `swift run`. The agent points at the app's path, so switch it off and on again if you move the app.
- Detail pane: Homebrew's description, the latest version, the installed version (only shown separately when it differs, or when not installed), and a link to the release notes. For GitHub and GitLab projects (found from the source or download URL) the link goes to the releases page; otherwise it is the homepage. App Store apps link to their App Store page and show the versions from `mas`. The Upgrades list has the same link beside each package. Descriptions are Homebrew's own one-liners, not generated text.
- Notes: the detail pane has an Add/Edit button on the Note row. Save writes the `# note` on that one line (empty removes it); options such as `, trusted: true` and the commented-out state are kept. Old free-text notes without a `#` are rewritten into the `# note` form when edited.
- Self-update: while the app is open (and at launch, then every 3 hours) it asks GitHub for the latest release of `nwhistler/BrewMan`. If it is newer than the running version, a card appears at the bottom right with the release notes, **Update** and **Later**. Update downloads `BrewMan-<version>.zip`, checks it against the published `.sha256`, checks the unpacked app's signature, bundle id and version, then quits; a small helper waits for the app to exit, swaps the new copy in (keeping the old one until the new one is in place) and reopens it. Progress and errors go to `~/Library/Logs/BrewMan-update.log`. The app must live in a folder you can write to, such as `/Applications`. It will not update while an install, upgrade or removal is running.
- Setup wizard: shown when `~/brewfile` is not set up (no loader plus the four component files), and under File → Set Up Brewfile…. It looks for existing Brewfiles (`~/Brewfile`, `~/.Brewfile`, `~/.config/homebrew/Brewfile`, `~/dotfiles/Brewfile`, `~/.dotfiles/Brewfile`; Desktop, Documents and Downloads are not scanned, to avoid permission prompts) and lets you add others. You can also add everything installed now (`brew bundle dump`). It then writes `~/brewfile/Brewfile` (a loader) and `Brewfile.Tap/.Brew/.Cask/.Mas`, sorted, with duplicates merged (an active entry beats a commented-out one). Entries Brew Man does not manage (`vscode`, `go`, `cargo`, `cask_args`, multi-line or `if`-conditional entries) go to `Brewfile.Other`, kept verbatim and loaded by the loader. A file that uses Ruby logic (`if`/`end`/`do`) is not imported. Nothing is deleted: originals you choose to move go to `~/brewfile-backup-<date>/`, every file it changes is copied there first, and any failure undoes all the steps. If `~/brewfile` already exists, its files and anything else in the folder are kept, and new entries are inserted into the component files. Note that on a normal Mac `~/Brewfile` (a file) and `~/brewfile` (the folder) are the same path, so a `~/Brewfile` file is moved to the backup before the folder is created.
- Toggles an entry between active and commented out (`#cask "x"`). Only that line changes.
- Adds an entry in sorted position (rejects duplicates, including commented-out ones). Edits re-read the file first, so outside changes are not overwritten.

## Roadmap

The old Python web app (`~/brewfile/web_app`), its launchd agents and its `brew bundle` hook in `~/.zshrc` were retired on 2026-12-06. Brew Man replaces them.

## Layout

    Sources/BrewManCore    model, parser, BrewRunner (no UI, tested)
    Sources/BrewMan        SwiftUI app
    Tests/                 Swift Testing suites
    scripts/bundle.sh      build and wrap into build/BrewMan.app
    Resources/Info.plist   bundle metadata
    Resources/AppIcon.icns light Dock/Finder icon (dark sibling: AppIcon-Dark.icns)

## Build and run

    swift build
    swift test
    swift run BrewMan       # runs the app directly
    scripts/bundle.sh       # builds build/BrewMan.app

It reads `~/brewfile` and runs `/opt/homebrew/bin/brew` directly, so it is not
sandboxed. This is a local build, not for the App Store.

## Releasing

    scripts/release.sh 0.2.0

Needs a clean working tree and `gh` signed in. It runs the tests, builds with that version, zips the app, writes the checksum, pushes, and creates release `v0.2.0` with notes from the commit subjects since the last release. The build is ad-hoc signed and not notarized: updates made by the app itself are not quarantined, but a copy downloaded in a browser needs right-click, Open the first time.
