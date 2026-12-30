# <img src="docs/icon.png" alt="" width="56" align="absmiddle"> Bamboo Files

A file manager for the Mac, a cross between Windows Explorer and Finder. Its network folders stay connected.

I design Bamboo Files, decide what goes into it and test it. An AI (Claude) writes the code.

If you like it, please give it a star. Stars help other people find the app, and they keep me going. If something is broken or missing, [open an issue](https://github.com/TursiThePanda/bamboo-files/issues/new) and tell me. You can also write what you would like to see in a future release.

I also make [Bamboo Pictures](https://github.com/TursiThePanda/bamboo-pictures), a photo library for the Mac. Try it if you have a lot of photos in folders: they stay where they are, and you get albums, search, basic editing and a search for duplicates.

[Ailurus Memory](https://github.com/TursiThePanda/ailurus-memory), another app of mine, helped a lot with the development. It is a memory for AI agents: Claude writes down how each part was built, what we decided and how a problem was solved, and looks it up the next time. That saves tokens, because it does not have to work everything out again. The memory stays on my own server in one encrypted file. It runs on the Mac, Windows and Linux, and in Docker.

![The same window in each theme colour: the folders with some of their files showing, the path, sidebar icons, the selection and the checkboxes follow it](docs/screenshots/theme-colours.gif)

## Why not just Finder

Finder is fine for local files. If you work with servers, or you are used to Windows or Linux, it gets in the way:

- A network share mounted in Finder is gone after the Mac sleeps or changes network, and it does not stay in the sidebar. Bamboo Files keeps your servers in the sidebar and mounts them again on its own.
- Finder has no SFTP and no S3. Bamboo Files browses SFTP, FTP and FTPS servers and S3 buckets like any folder, and a file you open from a server goes back up when you save it.
- Two panes side by side, with F5 to copy and F6 to move to the other one, as in Total Commander.
- A path bar you can type into, like Explorer's address bar: paths, `~`, `smb://` and `sftp://` addresses.
- Windows keys work: Return opens, Backspace goes up, F2 renames.
- Finder's preview column shows only a few facts. The inspector in Bamboo Files has permissions you can change, checksums, the size of a folder, EXIF data and older versions from Time Machine.
- Finder makes ZIP files only. Bamboo Files also makes 7z and tar archives, encrypts them with AES-256, splits them into parts, and opens RAR.
- Finder cannot open an Android phone. Bamboo Files shows a phone plugged in over USB under This Mac, like a USB stick, and you do not have to install macFUSE or another system extension.

## What it does

**Browsing**
- One or two panes, each with tabs
- Four views (⌘1 to ⌘4): Icons with thumbnails, Details with columns you choose (dates, size, kind, permissions, owner, group), Columns as in Finder, and List with names only
- Folders in Icons show some of the files in them
- Groups by kind, date, size or tags, and one view for all folders or a separate one for each
- Preview pane with an inspector (⌘I), which shows what is in a folder too, Quick Look on Space, pinch or ⌘+ and ⌘− for icon size
- Select by dragging a rectangle over icons or rows
- Sidebar with favourites, recent files, disks, the Trash, cloud drives, servers and Finder tags
- Hold a dragged item over a folder and it opens
- A header with few buttons: the path with the search in it, + for a new folder, one View menu and Two Panes; you can add more, and give the path the look of a bamboo stalk
- Back and forward with a two-finger swipe or the side buttons of a mouse
- Search by name: Spotlight on your disks, its own walk on network shares and in folders Spotlight does not index
- Saved searches in the sidebar, run again with a click
- Search on SFTP, FTP and S3 servers too, with progress, and saved in the sidebar
- Space map: what takes the room in a folder or a disk, as cards you can open

![Two panes: pictures as icons on the left, a folder as a list on the right](docs/screenshots/two-panes.png)

**Files**
- Copy and move through a queue with progress, pause, stop and a conflict dialog that compares both items, merges folders and can apply a rule to all
- Instant copies on APFS (clones)
- Rename many files at once (⇧F2): find and replace, numbering, dates, added text, upper and lower case, in steps you combine, with every new name shown before anything is renamed, and steps you can keep as named rules
- Undo and Redo for copies, moves, renames, the Trash and changed permissions
- Finder tags, Get Info with permissions and owner, Copy Path, Open With
- Convert pictures to JPEG, HEIC or PNG, and rotate several at once, from the context menu
- Duplicate (⌘D), New Folder with Selection (⌃⌘N), Go to Folder (⇧⌘G)
- Open in Terminal (⇧⌘T) in your terminal of choice; on an SFTP server it opens ssh in that folder

![Rename 6 Items: one find and replace step, with the old and the new names side by side](docs/screenshots/batch-rename.png)

**Inspector**
- Under the preview: where the file is, sizes and dates, in sections that fold
- Permissions as checkboxes or as a number, group, Locked, Hidden and Hide extension, all with Undo
- What a folder holds and how much room it takes
- For pictures the camera, lens, exposure and place; for video and sound the length and format; for PDF the pages; for text the lines, words, encoding and line endings
- Checksums: SHA-256, SHA-512, SHA-1 and MD5, with a field to compare against one you were given
- Where a file came from, and the app that opens it, which you can change
- Time Machine: the older versions of a file or folder (Show Older Versions in the context menu), to look at, restore beside the file or put back in its place

![A picture selected, and beside it the inspector with its preview, the facts about the file, the app that opens it and the permissions](docs/screenshots/inspector.png)

**Pictures**
- A viewer of its own for the pictures in a folder: arrow keys, zoom, a strip of thumbnails, full screen
- Videos in the same strip, played in the viewer
- Rotate, rename, move to a folder or to the Trash without leaving it

![The picture viewer stepping through a folder: the background takes the colours of each picture, the strip of thumbnails is at the bottom and the facts of the picture are on the right](docs/screenshots/image-viewer.gif)

**Servers**
- SMB, NFS and WebDAV, mounted like Finder does it, reconnected after sleep or a network change
- SFTP through the Mac's own ssh: your keys, ssh agent and ~/.ssh/config work
- FTP and FTPS (explicit and implicit TLS)
- S3 and compatible services (MinIO, Backblaze B2, Wasabi, Garage and others), with multipart uploads
- Servers on your local network show up by themselves
- Passwords in the macOS Keychain
- Edit a server file in any app: Bamboo uploads it again when you save, and warns when someone changed it on the server first

![Connect to Server: the protocol, the address and what to remember about the server](docs/screenshots/connect.png)

**Archives**
- Extract ZIP, tar (gz, bz2, xz), 7z, RAR, xar and cpio, encrypted and split ones too
- Create ZIP, 7z, tar.gz and tar.xz, with a password and split into parts

**Other**
- Can stand in for Finder: "Show in Finder" in other apps opens Bamboo Files (folders themselves still open in Finder)
- Android phones over USB (MTP), built in. With macFUSE installed they can also open as a disk that other apps see, through [Droidmount](https://github.com/TursiThePanda/droidmount)'s helpers
- One theme colour for icons, folders and highlights, from System Settings or your own choice
- iCloud Drive, Google Drive, Dropbox, OneDrive and other cloud drives in the sidebar
- Updates itself
- Help in the app (Help > Bamboo Files Help) and in [docs/help](docs/help/README.md)

Bamboo Files is in English, Czech, German, French, Polish, Spanish and Italian. It follows the language order in System Settings, or the language chosen in Settings > General. The Help pages are in the same languages.

## Install

Needs macOS 26 or newer on Apple Silicon.

With [Homebrew](https://brew.sh):

    brew install --cask tursithepanda/tap/bamboo-files

Homebrew asks you once to trust the tap (`brew trust tursithepanda/tap`), because the cask lives outside its main repository.

Or download the DMG from the [latest release](https://github.com/TursiThePanda/bamboo-files/releases/latest) and drag Bamboo Files to Applications.

Either way, the app is not signed with a paid Apple certificate, so the first launch needs System Settings > Privacy & Security > Open Anyway once. After that it updates itself.

## Help

The [help pages](docs/help/README.md) explain every part of the app. The same pages are in the app under Help. Also in [Čeština](docs/help/cs/README.md), [Deutsch](docs/help/de/README.md), [Français](docs/help/fr/README.md), [Polski](docs/help/pl/README.md), [Español](docs/help/es/README.md) and [Italiano](docs/help/it/README.md).

Problems and ideas: [issues](https://github.com/TursiThePanda/bamboo-files/issues).

## Build

Needs the Xcode command line tools (Swift 6) on macOS 26 or newer, Apple Silicon.

    scripts/build.sh

The app lands in `build/Bamboo Files.app`. `scripts/build.sh --dmg` also makes the DMG a release ships; it needs `app/sparkle-public-key.txt`.

`scripts/build.sh --dev` makes a development / test copy, `build/Bamboo Files Dev.app`, with the bundle id `cz.red-panda.bamboo.dev`: its settings, Keychain items, caches, XPC services and phone agent are its own, so it can run next to the installed Bamboo without touching its data. It never updates itself and does not change Finder's defaults. A release is always built without `--dev` (`--dmg` refuses it, and `make-dmg.sh` refuses an app with another id). The dev build and the installed Bamboo can fight over the same phone: only one of them can hold it at a time, so quit one before using the other with a phone.

- `app/Sources/` the Swift code (SwiftUI window, AppKit file lists)
- `app/Info.plist` bundle settings
- `docs/help/` the help pages in English, `docs/help/<language>/` their translations, all bundled into the app
- `scripts/build.sh` compiles, bundles and ad-hoc signs the app
- `DESIGN.md` what Bamboo Files should become, and why
- `icon-drafts/` icon sketches

## Licence

Copyright (C) 2026 David Urban. Bamboo Files is free software under the GNU General Public License, version 3 or (at your option) any later version, see `LICENSE`. You may use it for any purpose, including at work, and share or change it; if you pass on a changed version, its source has to stay open under the same licence. Versions up to 0.7.0 were released under PolyForm Noncommercial 1.0.0. Bundled third-party software (7-Zip, Sparkle, Droidmount's helpers) keeps its own licence, see `NOTICE.md`.
