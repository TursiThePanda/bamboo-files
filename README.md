# Bamboo

A file manager for macOS that works like a cross between Windows Explorer and Finder, with network folders that stay connected.

David designs, decides and tests Bamboo. The code is written by an AI (Claude).

## Build

Needs Xcode command line tools (Swift 6) on macOS 26 or newer, Apple Silicon.

    scripts/build.sh

The app lands in `build/Bamboo.app`. Copy it to /Applications to keep it.

## Layout

- `app/Sources/` the Swift code (SwiftUI window, AppKit file list)
- `app/Info.plist` bundle settings
- `scripts/build.sh` compiles, bundles and ad-hoc signs the app
- `DESIGN.md` what Bamboo should become and why
- `icon-drafts/` icon sketches

## Keys

Enter opens, ⌫ goes up, ⌘⌫ moves to Trash, F2 renames, Space previews, ⌘T new tab, ⌘W closes a tab, ⌘L edits the path, ⌘K connects to a server, ⌘D adds to favourites, ⌥⌘2 two panes, F5/F6 copy/move to the other pane, ⌥⌘P preview pane, ⌘1/⌘2 details/icons. Two-finger swipe goes back and forward.
