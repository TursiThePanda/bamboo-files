# Bamboo Files

A file manager for macOS that works like a cross between Windows Explorer and Finder, with network folders that stay connected.

David designs, decides and tests Bamboo Files. The code is written by an AI (Claude).

## Install

Download the DMG from the latest release on GitHub and drag Bamboo Files to Applications. The app is not signed with a paid Apple certificate, so the first launch needs System Settings > Privacy & Security > Open Anyway once. After that it updates itself (Sparkle).

## Build

Needs Xcode command line tools (Swift 6) on macOS 26 or newer, Apple Silicon.

    scripts/build.sh

The app lands in `build/Bamboo Files.app`. `scripts/build.sh --dmg` also makes the DMG a release ships; it needs `app/sparkle-public-key.txt`.

## Layout

- `app/Sources/` the Swift code (SwiftUI window, AppKit file list)
- `app/Info.plist` bundle settings
- `scripts/build.sh` compiles, bundles and ad-hoc signs the app
- `DESIGN.md` what Bamboo should become and why
- `icon-drafts/` icon sketches

## Keys

Enter opens, ⌫ goes up, ⌘⌫ moves to Trash, F2 renames, Space previews, ⌘T new tab, ⌘W closes a tab, ⌘L edits the path, ⌘K connects to a server, ⌘D adds to favourites, ⌥⌘2 two panes, F5/F6 copy/move to the other pane, ⌥⌘P preview pane, ⌘1/⌘2 details/icons. Two-finger swipe goes back and forward.

## Licence

PolyForm Noncommercial 1.0.0, see `LICENSE`. Free for personal and other non-commercial use; a company needs a separate written licence. Bundled third-party software (7-Zip, Sparkle) keeps its own licence, see `NOTICE.md`.
