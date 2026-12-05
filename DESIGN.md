# Bamboo: design

Status 2026-12-05: design agreed, David said go. Build 0.1.0 runs (stages 1 and 2 for SMB, NFS and WebDAV). See "What 0.1.0 has" at the end.

David designs, decides and tests. Claude writes the code.

## Why

Finder is hard to use for anyone who comes from Windows Explorer or a Linux file manager. The worst part is network folders. Connecting to the NAS goes through Go > Connect to Server, the share does not stay in the sidebar, and the mount is gone after sleep or a network change. Paid tools that fix this exist (ForkLift, Path Finder, QSpace). David would rather have his own.

The goal is a native Mac app that works like a cross between Windows Explorer and Finder, with a modern design and proper network folder handling.

## Decisions

| Topic | Decision |
|---|---|
| Name | Bamboo |
| Default layout | One pane. A second pane is one click or shortcut away. |
| Platform | macOS 27, Apple Silicon, written in Swift |
| UI | SwiftUI for the window, sidebar, toolbar and dialogs. AppKit (NSTableView, NSOutlineView, NSCollectionView) inside it for the file lists, because they handle tens of thousands of rows smoothly. |
| Code | Private repo on the home Forgejo |
| Checkout | ~/Projects/Bamboo. ~/Projects syncs to the NAS through Syncthing, so the build folders go into ~/Projects/.stignore. |
| Licence | Decided later, only if the app is ever published. Until then: all rights reserved. |
| Signing and updates | Ad-hoc signing and Sparkle, the same setup as Droidmount. The update feed on Forgejo is reachable only on the LAN or VPN, which is fine for one user. |
| Icon | A folder made of bamboo with two leaves. Three drafts in icon-drafts/. The final icon follows Apple's Human Interface Guidelines for app icons: a layered .icon from Icon Composer like Droidmount's, with its own light, dark and tinted (clear) appearances, checked in all styles with ictool before release. |

## Features

### Stage 1: the browser

- Sidebar with four sections:
  - Favourites. By default: home, Desktop, Documents, Downloads, Pictures, Music, Movies, Applications. Any of them can be removed. A folder is added by dragging it in, by right-click > Add to Favourites, or with ⌘D. Items can be reordered by dragging and renamed without renaming the folder on disk. A favourite on a network share that is not mounted mounts the share first, then opens the folder.
  - This Mac: internal disk, external disks, USB sticks, phones mounted by Droidmount.
  - Servers: saved network connections, mounted or not (stage 2).
  - Saved searches (stage 3).
- Tabs in every pane.
- A path bar that is a breadcrumb when you click it and a text field when you type into it, the way Windows Explorer works. Typing a path with ~, a /Volumes path or an smb:// address works.
- Views: list, details (columns you can choose and sort), icons with thumbnails, and Finder-style columns. Remembered per folder.
- Thumbnails for images, PDFs, documents and video, from Quick Look, the way Windows Explorer shows them.
- A preview pane on the right (⌥⌘P), like Explorer's: a large preview of the selected file plus its kind, size and date.
- One or two panes, switched with a toolbar button.
- Quick Look on the space bar.
- Drag and drop within the app and to and from other apps.
- Copy and move with a queue window: progress, speed, pause, cancel, and a dialog when a name already exists (replace, skip, keep both, apply to all).
- Context menu with the usual actions: open with, rename, duplicate, compress, move to Trash, copy path, show info, new folder, new file.
- Hidden files toggle (⌘⇧.).
- Copying is fast and safe: copyfile(3) clones on APFS (instant), keeps all metadata, reports bytes for progress, and can pause and cancel. One job runs at a time so two copies do not fight over a disk.
- Full file management: new file and folder, rename, duplicate, move to Trash, clipboard with cut, drag and drop. A Get Info window with permissions and owner comes in a later stage.
- Back and forward like a web browser: two-finger swipe on the trackpad, three-finger swipe if the trackpad is set that way, and the side buttons of a mouse.
- Keyboard: arrows, Enter opens, Backspace goes up, F2 renames, Delete moves to Trash. These are the Windows habits. Finder's own shortcuts work too.

### Stage 2: network folders

- A Connect to Network Folder dialog with a protocol picker: SMB, NFS, WebDAV, SFTP, S3. Fields: server, share or path, user name, password, "remember". SMB, NFS and WebDAV connect in stage 2. SFTP and S3 can be saved but connect only in stage 5.
- Saved servers appear in the sidebar under Servers whether they are mounted or not. A click mounts.
- Passwords live in the login Keychain.
- Per server: mount at app start, reconnect after sleep, reconnect after a network change.
- The NAS (smb://<NAS address>/home, by IP because the NAS's DNS name points to a reverse proxy) is the first saved server.

### Stage 5: remote storage without a mount

- SFTP and S3 (Amazon S3 and compatible services such as MinIO, Backblaze B2, Wasabi) through Bamboo's own clients. Bamboo lists, copies, renames and deletes on them itself; other apps do not see them as disks.
- Optional later: a real mount through macFUSE (sshfs, rclone).

### Stage 3: search

- Local disks: Spotlight through NSMetadataQuery. Instant, because the index already exists.
- Network shares: Spotlight usually has no index there, so the app walks the folders itself and shows results as they arrive.
- Filters: name, kind, size, date. Searches can be saved to the sidebar.

### Stage 4: archives

- Open an archive like a folder and browse it.
- Extract all or a selection, by drag or menu.
- Create zip, 7z, tar.gz and tar.xz.
- Read RAR. Creating RAR is not possible: it needs RARLAB's paid tool, and 7-Zip cannot do it either.

The first runnable build is stages 1 and 2 together, because network folders are the main reason for the app. Stages 3 and 4 follow.

## How it works

### Mounting SMB and NFS

Apple's NetFS framework (NetFSMountURLAsync) mounts smb:// and nfs:// URLs to /Volumes, the same code path as Finder's Connect to Server. The resulting mount is visible to every app. It does not need sudo or any extra software, and it works from a non-sandboxed app.

A share mounted this way does not appear in Finder's sidebar by itself. Apple's DTS confirmed this on the developer forums. Bamboo has its own sidebar, so this does not matter.

WebDAV goes through the same NetFS call with an https:// URL.

NFS sometimes needs mount options such as resvport or vers=4. Finder cannot set them. Correction 2026-12-05: the NetFS header has no key for NFS-specific options, so the advanced section is not in 0.1.0. If David's NFS servers need options, the way to pass them still has to be found (nfs.conf, or the URL).

### Keeping mounts alive

A small "mount keeper" in the app:

- watches NSWorkspace notifications for wake from sleep and for volumes mounted and unmounted,
- watches network changes with NWPathMonitor,
- after a wake or a network change, waits for the network to settle, then checks each saved server that should be mounted and remounts the missing ones,
- shows the state of each server in the sidebar (mounted, connecting, unreachable) and never blocks the UI while a server is slow to answer.

The keeper runs while Bamboo is open. Whether it should also run without the window (a menu bar item or a login item) is an open question. See the end of this file.

### SFTP

macOS has no built-in way to mount SFTP as a disk. The plan:

- Stage 5: Bamboo browses SFTP servers itself through a Swift SSH library. Files are listed, copied, renamed and deleted inside Bamboo. Other apps do not see the server as a disk.
- Later, optional: a real mount through macFUSE and sshfs. macFUSE is already on David's Mac because of Droidmount.

Which SSH library to use is checked when stage 2 starts (candidates: Citadel, built on SwiftNIO SSH; libssh2 through a thin wrapper).

### Archives

libarchive ships with macOS and reads and writes zip, 7z, tar and its compressions, and reads RAR and RAR5. Bamboo calls it through a thin C wrapper. A copy of libarchive may need to be bundled if the system one lacks a format. That gets checked when stage 4 starts.

### Previews and thumbnails

QuickLookThumbnailing for the icon view, QLPreviewPanel for the space bar preview. Both come with macOS.

### File operations

FileManager does the actual copying. A queue runs one or more jobs, reports progress per file and per byte, and can pause between files. Copy within one volume uses APFS clones, which are instant. Moving to the Trash uses FileManager.trashItem so items can be put back.

## Open-source projects to learn from

Code is not copied from them without checking the licence first.

- Nimble Commander (mikekazakov/nimble-commander): fast dual-pane manager for macOS, open source.
- Folderium (abdullahguch/folderium): SwiftUI file manager, MIT.
- Pterodactyl (dunkeltech/pterodactyl): keyboard-driven dual-pane manager.
- LanMount (wangxso/LanMount): menu bar app that mounts SMB through NetFS and keeps credentials in the Keychain.

## Rejected options and why

- **Two panes by default (Total Commander style).** David does not use two panes day to day. Two panes stay available as an option.
- **Pure SwiftUI file lists.** SwiftUI's List and Table get slow with very large folders and give less control over selection, drag and keyboard. AppKit lists are used inside the SwiftUI window instead.
- **Electron or Tauri.** Not native, heavier, and needs native bridges for Quick Look, drag and drop and mounting anyway.
- **autofs (/etc/auto_master) for persistent mounts.** Needs sudo, macOS updates can reset it, and it has no UI. Bamboo's mount keeper does the same job from user space.
- **The mount command or mount_smbfs from a shell.** NetFS is the supported API, returns proper errors, and handles the Keychain and Kerberos the same way Finder does.
- **Homebrew sshfs for SFTP.** The gromgit/fuse sshfs-mac formula was disabled in February 2026 because nobody maintains it. A real SFTP mount may come later through macFUSE, but not as the first SFTP solution.
- **File Provider extension for SFTP.** It is the modern way to show remote files in Finder, but it needs an app extension, sandboxing and much more code. It is too much for the first version and may be reconsidered later.
- **GitHub as the code host.** David's own Forgejo is the home for this code. GitHub can come later if the app is published.
- **A plain bamboo stalk with two leaves as the icon.** It does not say "files". A folder made of bamboo does.
- **Creating RAR archives.** Only RARLAB's own paid tool can do it.
- **Mounting S3 as a disk in the first versions.** macOS has no S3 file system. A mount would need macFUSE plus rclone or similar. Bamboo's own S3 client comes first.

## What 0.1.0 has (2026-12-05)

Built and tried on David's Mac: sidebar (favourites with defaults, rename, reorder, drop to add; disks with eject; servers incl. shares mounted by Finder), tabs, two panes, editable path bar (also takes smb://, nfs://, https:// addresses), details view (sortable columns, rename with F2, type to select), icons view with Quick Look thumbnails, preview pane, Quick Look on Space, swipe and mouse back/forward, copy/move queue with progress, pause, cancel and conflict dialog, Trash with a fallback for shares without one, clipboard copy/cut/paste, Compress to ZIP, Connect dialog for SMB/NFS/WebDAV with Keychain passwords and auto-reconnect (launch, wake, network change, every 60 s).

Checked by Claude on 2026-12-05: browsing the NAS share, typing a path, icons with thumbnails, two panes, preview pane, the connect dialog, an 800 MB copy to another volume (byte-identical), a folder copy (identical), the conflict dialog (Keep Both). Not checked yet: mounting a server from Bamboo (needs David's password), reconnect after sleep, swipe gestures, WebDAV, NFS.

Not in 0.1.0: the list and columns views, search, archives beyond Compress to ZIP, SFTP and S3, Get Info, Sparkle updates, the final icon (0.1.0 uses draft 1).

## Open questions

- Should the mount keeper also run when Bamboo is closed (menu bar item or login item)?
- Which icon variant (1 mat, 2 stalks, 3 smooth), and what to change on it?
- Should Bamboo be able to replace Finder as the default folder handler (opening folders from other apps in Bamboo)?
