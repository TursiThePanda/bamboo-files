# Bamboo Files: design

Status 2026-12-05: design agreed, David said go. Build 0.1.0 runs (stages 1 and 2 for SMB, NFS and WebDAV). See "What 0.1.0 has" at the end.

David designs, decides and tests. Claude writes the code.

## Why

Finder is hard to use for anyone who comes from Windows Explorer or a Linux file manager. The worst part is network folders. Connecting to the NAS goes through Go > Connect to Server, the share does not stay in the sidebar, and the mount is gone after sleep or a network change. Paid tools that fix this exist (ForkLift, Path Finder, QSpace). David would rather have his own.

The goal is a native Mac app that works like a cross between Windows Explorer and Finder, with a modern design and proper network folder handling.

## Decisions

| Topic | Decision |
|---|---|
| Name | Bamboo Files (David 2026-12-05). Short "Bamboo" in running text is fine; the product, repository and downloads say Bamboo Files. |
| Default layout | One pane. A second pane is one click or shortcut away. |
| Platform | macOS 27, Apple Silicon, written in Swift |
| UI | SwiftUI for the window, sidebar, toolbar and dialogs. AppKit (NSTableView, NSOutlineView, NSCollectionView) inside it for the file lists, because they handle tens of thousands of rows smoothly. |
| Code | Two places (David 2026-12-05). The home Forgejo is the alpha: every commit, pushed as it is made. The public GitHub repository TursiThePanda/bamboo-files is the beta: it gets main when a release is ready, and the releases with the update feed live there. |
| Checkout | ~/Projects/Bamboo. ~/Projects syncs to the NAS through Syncthing, so the build folders go into ~/Projects/.stignore. |
| Licence | GNU GPL version 3 or later (David 2026-12-15), open source. Before that PolyForm Noncommercial 1.0.0 (2026-12-05, up to 0.7.0). Why GPL and not MIT: a changed copy must stay open, so nobody can close it up and sell it, and the GPL keeps closed App Store copies away. Rejected: staying source-available (keeps Bamboo out of open-source lists, and the protection is weak for AI-written code); MIT (allows closed resale). Third-party parts: NOTICE.md. |
| Signing and updates | Ad-hoc signing and Sparkle 2.10.1, the same setup as Droidmount. The feed is the appcast.xml of the latest GitHub release (David 2026-12-05: GitHub Releases, not the LAN-only Forgejo). See "Updates". |
| Icon | A folder made of bamboo with two leaves. Three drafts in icon-drafts/. The final icon follows Apple's Human Interface Guidelines for app icons: a layered .icon from Icon Composer like Droidmount's, with its own light, dark and tinted (clear) appearances, checked in all styles with ictool before release. |

## Features

### Stage 1: the browser

- Sidebar with four sections:
  - Favourites. By default: home, Desktop, Documents, Downloads, Pictures, Music, Movies, Applications. Any of them can be removed. A folder is added by dragging it in, by right-click > Add to Favourites, or with ⌘D. Items can be reordered by dragging and renamed without renaming the folder on disk. A favourite on a network share that is not mounted mounts the share first, then opens the folder.
  - Recents at the top of Favourites: files opened in the last 30 days, newest first (Spotlight's last-used date).
  - This Mac: internal disk, external disks, USB sticks, phones mounted by Droidmount, and the Trash (open it, drop on it, Empty Trash with a confirmation; inside it Delete Permanently). macOS shows the Trash only to apps with Full Disk Access, so Bamboo explains that and links to the setting.
  - Remote (decided 2026-12-05, before: separate Servers and Network sections): saved servers of every protocol, mounted or not; network shares mounted by another app; and servers that announce themselves on the local network over Bonjour (SMB, NFS, WebDAV, SFTP) and are not saved yet. The last row of the section, Connect to Server… in grey, adds a server; the heading's context menu has it too (David 2026-12-28, before: a + beside the heading; rejected: an entry in the + menu of the window header, which is for things made in the folder). A click on an announced SMB, NFS or WebDAV server lets macOS ask for the login and the share; an SFTP one opens its home folder through ssh. Two sections for "servers I saved" and "servers the network shows" made the same machine appear twice.
  - Tags: Finder's tags (the same tags, stored in the files). A click lists every file with that tag through Spotlight.
  - Saved searches (stage 3).
- Tabs in every pane.
- A path bar in the Linux style (Nautilus, Dolphin): a house button for home, one button per folder, the current folder highlighted, left-aligned. Clicking the empty part turns it into a text field like Windows Explorer's address bar. Typing a path with ~, a /Volumes path or an smb:// address works.
- Views: list, details (columns you can choose and sort), icons with thumbnails, and Finder-style columns. The view, the sort order and Group By are the same in all folders; Settings > View can make each folder remember its own (`viewPerFolder`, David 2026-12-28; before, view and groups were per folder and the sort order was shared).
- Thumbnails for images, PDFs, documents and video, from Quick Look, the way Windows Explorer shows them.
- A preview pane on the right (⌥⌘P), like Explorer's: a large preview of the selected file plus its kind, size and date.
- One or two panes, switched with a toolbar button.
- Quick Look on the space bar.
- Drag and drop within the app and to and from other apps.
- Copy and move with a queue window: progress, speed, pause, cancel, and a dialog when a name already exists (replace, skip, keep both, apply to all). Replace deletes for good only after a question that said so (#242): "Apply to all" and the "For all" rule remember whether their question spoke of the Trash or not, and ask again at the first place without one. A rule that only stood in that question while Skip was clicked agrees to nothing. Where the disk refuses the Trash after the question promised it, the old item stays and the error says so.
- Context menu with the usual actions: open with, rename, duplicate, compress, move to Trash, copy path, show info, new folder, new file.
- Hidden files toggle (⌘⇧.).
- Sorting in every view: name, date modified, created, added, size, kind (and date last opened in Recents), ascending or descending. Sort By in the View button of the header, in the View menu and in the context menu of the folder, column headers in the details view. Remembered. Extra date columns are shown or hidden from the header's right-click menu.
- Tags in the lists as coloured dots next to the name, and a Tags submenu in the context menu to add or remove them.
- Copying is fast and safe: copyfile(3) clones on APFS (instant), keeps all metadata, reports bytes for progress, and can pause and cancel. One job runs at a time so two copies do not fight over a disk.
- Full file management: new file and folder, rename, duplicate, move to Trash, clipboard with cut, drag and drop. A Get Info window with permissions and owner comes in a later stage.
- Back and forward like a web browser: two-finger swipe on the trackpad, three-finger swipe if the trackpad is set that way, and the side buttons of a mouse. One rule for each view (David 2026-12-28): in List and Columns two fingers sideways always scroll, in Details and Icons they are always Back and Forward. Rejected the same day: Back and Forward once the content stands at its end, and only while it fits the pane; both made one gesture do two things in one view.
- Keyboard: arrows, Enter opens, Backspace goes up, F2 renames, Delete moves to Trash. These are the Windows habits. Finder's own shortcuts work too (checked against Apple's list 2026-12-06: ⌘D Duplicate, ⇧⌘D Desktop, ⇧⌘O Documents, ⇧⌘I iCloud Drive, ⇧⌘G Go to Folder = the path field like ⌘L, ⌃⌘N New Folder with Selection, ⌃⌘T Add to Favourites (Finder's Add to Sidebar), ⌘E Eject). Not taken over: Return renames in Finder (here it opens, David's Windows habit); Finder's Computer (⇧⌘C) and Network (⇧⌘K) windows have no Bamboo equivalent.

### Stage 2: network folders

- A Connect to Network Folder dialog with a protocol picker: SMB, NFS, WebDAV, SFTP, S3. Fields: server, share or path, user name, password, "remember"; S3 adds region and plain HTTP. SMB, NFS and WebDAV connect in stage 2, SFTP and S3 in stage 5.
- Saved servers appear in the sidebar under Servers whether they are mounted or not. A click mounts.
- Shares mounted by Finder or another app are under Servers too, saved or not. On This Network holds only computers found on the network that are not saved. The two sections fold separately (David 2026-12-28; before, mounted shares were under On This Network and folding Servers hid it). Whoever had Servers folded keeps both folded after the update.
- Passwords live in the login Keychain.
- Per server: mount at app start, reconnect after sleep, reconnect after a network change.
- The NAS (smb://<NAS address>/home, by IP because the NAS's DNS name points to a reverse proxy) is the first saved server.

### Stage 5: remote storage without a mount

- SFTP and S3 (Amazon S3 and compatible services such as MinIO, Backblaze B2, Wasabi) through Bamboo's own clients. Bamboo lists, copies, renames and deletes on them itself; other apps do not see them as disks.
- Optional later: a real mount through macFUSE (sshfs, rclone).

### Stage 3: search

- Local disks: Spotlight through NSMetadataQuery. Instant, because the index already exists.
- Network shares, and any folder Spotlight has nothing about (hidden, temporary, taken out of the index): the app walks the folders itself and shows results as they arrive.
- Filters: name, kind, size, date. Searches can be saved to the sidebar.

Built 2026-12-05 (name search): ⌘F, the magnifier at the end of the path turns the path bar into a search field. Results follow the typing after a short pause and replace each other in the history, so Back goes to the folder, not through every letter. The search looks in the folder and every folder below it, by name, ignoring case and accents: Spotlight through the mdfind tool (the same helper Recents and tags use), and for a folder under /Volumes that Spotlight returns nothing for, a walk of the folder. At most 2000 results. Esc or ✕ goes back to the folder. Not on SFTP servers yet. Filters and saved searches are still to come.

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

### SFTP (built 2026-12-05)

macOS has no built-in way to mount SFTP as a disk, so Bamboo browses SFTP servers itself. Other apps do not see the server as a disk.

**Connection: the Mac's own OpenSSH, Bamboo speaks SFTP over it.** Bamboo starts `/usr/bin/ssh -s <host> sftp` (the way sshfs does) and talks the SFTP protocol (version 3, the one every server speaks) over its stdin/stdout. Everything about logging in stays with ssh: keys in ~/.ssh, ssh-agent and the macOS Keychain for key passphrases, ~/.ssh/config (Host aliases, User, Port, ProxyJump), known_hosts. A password is asked through SSH_ASKPASS with SSH_ASKPASS_REQUIRE=force (OpenSSH 10.5 on macOS 26 has it), pointing at Bamboo itself: it answers from the Keychain or shows its own dialog. An unknown host key shows the fingerprint in a Bamboo dialog before anything is sent. One ssh process per server, shared by all tabs on it.

**Browsing:** sftp://user@host/path addresses in tabs, the path bar and the sidebar (saved servers, like SMB ones). Details and icons views as for local folders; icons by file type, no thumbnails over the network at first.

**Files:** download (drag out, copy, paste locally), upload (drag in, paste), new folder, rename, delete (a server has no Trash: Bamboo asks and says it is permanent), permissions (chmod; SFTP has it directly). All transfers go through the existing queue with progress, pause, cancel and the conflict dialog. Opening a file or Quick Look downloads it to a cache first.

**Saved SFTP servers:** host can be an alias from ~/.ssh/config; an empty folder opens the home folder (`sftp://host/~`, resolved with realpath). There is no "connect at start" for SFTP: connecting is cheap and happens on first use. A password typed in the Connect dialog and not remembered is put in the Keychain for that one connection and removed after it.

**Launch argument:** `open "Bamboo Files.app" --args -open <path or URL>` opens the address in the first window; used for testing and scripting.

**Later:** edit a remote file in a local app and upload it back on save, resume of broken transfers, thumbnails from the cache, symlinks shown as links.

Rejected:
- A Swift SSH library (Citadel on SwiftNIO SSH): Bamboo would have to re-implement keys, agent, ssh config, known_hosts and ProxyJump that the system ssh already does well; it needs SwiftPM and a dependency tree in a project built with plain swiftc; last activity seen was late 2024.
- libssh2: a C library to build and bundle with its crypto library, and again no ~/.ssh/config or ProxyJump.
- Running the `sftp` command and reading its text output: fragile parsing, no progress per file.
- A real mount (macFUSE + sshfs, or an FSKit module): the Homebrew sshfs build was disabled in Feb 2026, and a file system module is a big project of its own. Kept as a possible later step.

### S3 (built 2026-12-05)

Bamboo's own client (app/Sources/S3.swift): plain URLSession requests signed with AWS Signature Version 4 through CryptoKit, no SDK. Path-style addresses (`endpoint/bucket/key`), which every S3-compatible server accepts; virtual-host style is not used.

- The address is `s3://ACCESSKEY@endpoint[:port]/bucket/folder`. The secret key is in the Keychain under the saved server's id, with region and plain HTTP saved on the server. An S3 address typed in the path bar for a server that is not saved opens Connect to Server filled in from it.
- The top level lists the buckets; New Folder there makes a bucket (`new-bucket`, since bucket names are lowercase without spaces).
- Folders are key prefixes. New Folder writes an empty `folder/` marker, which listings hide. Rename is copy plus delete, for a folder every object under it. Delete of a folder deletes every object under it; of a bucket, its objects and then the bucket.
- Files larger than one part (Settings > Network, default 64 MB, at least 5 MB) go up as a multipart upload. Stopping or failing aborts it, so no parts stay on the server.
- SFTP and S3 share one interface (RemoteClient) used by the browser, the transfer queue, Get Info and the file actions. S3 has no Unix permissions; those controls are hidden for it.
- URLSession's cache is off. With it on, a HEAD or DELETE of a file that had been downloaded was answered from the cached GET and the delete never reached the server (seen with RustFS 2026-12-05).
- Tested 2026-12-05 against RustFS on a home server: buckets, folders, small and multipart upload, download (identical hashes), stopped upload, rename of files and folders, delete of folders and buckets, names with spaces, diacritics and `+&=`.

### FTP (built 2026-12-05)

David asked for it after SFTP and S3 ("I need FTP"), for servers that offer nothing else. Bamboo's own client (app/Sources/FTP.swift) on CFStream, no library: a control connection for commands and a passive data connection (EPSV, else PASV with the server's own name instead of the address it reports, which is often a private one behind NAT) for each listing or transfer.

- The address is `ftp://user@host[:port]/folder`. No user name means anonymous. The password is in the Keychain under the saved server, read once per session and kept in memory so a dropped connection can come back. `ftps://` typed in the path bar opens Connect to Server with explicit TLS chosen.
- Encryption is chosen per server: none, explicit TLS (AUTH TLS on port 21, then PBSZ 0 / PROT P so the data connections are encrypted too) or implicit TLS (port 990). CFStream can start TLS on a connection that is already open, which explicit FTPS needs. A switch accepts a self-signed certificate for a device on the LAN; without it an untrusted certificate is refused with a message that says so.
- Listings use MLSD when the server lists MLST in FEAT, after asking for every fact it offers with OPTS MLST (permissions and owner are often off by default). Otherwise LIST -a (and plain LIST if the server refuses -a), parsed as Unix `ls -l` or the DOS style of IIS. LIST times are read as UTC, the default of vsftpd and most servers.
- Transfers run on a connection of their own, so browsing goes on while a file copies. A stopped transfer closes its connection instead of reading the answers of an aborted one.
- A data connection waits for the TLS handshake before it is used. A transfer that sends nothing (an empty file) otherwise closed the connection before the handshake and the server waited for good.
- Permissions are changed with SITE CHMOD where the server allows it.
- Tested 2026-12-05 against pyftpdlib on the Mac (plain, explicit TLS, and a server without MLSD): folders, 3 MB upload and download with identical bytes, a stopped download, rename, chmod, recursive delete, names with spaces, anonymous login, a wrong password, an untrusted certificate. In the app: connect, browse, preview, a folder with a sub-folder up and back down, delete.

Not built: active mode (PORT), which only matters for servers that cannot do passive; TLS session reuse on the data connection, which vsftpd demands with `require_ssl_reuse=YES` (that server then refuses the data connection).

### Editing server files (built 2026-12-05)

David asked for it as the WinSCP feature he misses ("Edit remote files"). A server file opened from Bamboo (SFTP, FTP, S3) is edited in its local copy in the cache (~/Library/Caches/cz.red-panda.bamboo/<scheme>/<server>/<path>). Bamboo checks the copies it opened once a second; when one has a new date or size and has been quiet for 0.8 s, it goes back over the server file through the copy queue, so the upload shows in the operations bar. The queue skips its conflict dialog for these (FileJob.overwrite).

- Polling, not a file watcher: editors save by writing a new file and renaming it over the old one, which a watcher on the file loses.
- Before uploading, Bamboo compares the server file's date with the one it had when it was opened (or last uploaded). If someone else changed it, Bamboo asks: Upload Mine or Don't Upload. After its own upload it reads the server's new date, so the next save is not taken for a foreign change.
- Settings > Network > Server files turns it off.
- Tested 2026-12-05 against pyftpdlib: open from the FTP pane, an atomic save of the cache copy reached the server; a change made on the server first brought the question; Upload Mine sent the local version; the next save went up without a question.

### Updates (built 2026-12-05)

- Sparkle 2.10.1, downloaded and checked against its sha256 by scripts/build.sh, linked and copied into Contents/Frameworks.
- Feed: https://github.com/TursiThePanda/bamboo-files/releases/latest/download/appcast.xml. Every update must be signed with the EdDSA key whose public half is app/sparkle-public-key.txt. The private half lives in David's login Keychain (Sparkle `generate_keys --account bamboo-files`), in the GitHub secret SPARKLE_ED_PRIVATE_KEY and in Bitwarden. Losing it means installed copies can never update again.
- Bamboo Files > Check for Updates…, and Settings > General > Updates: check once a day (on by default, Sparkle does not ask), install without asking (off by default), Check Now, the version and the last check.
- A build without the key file still runs; the updater stays off and Settings says why. `scripts/build.sh --dmg` refuses to build a release without it.
- Ad-hoc signing works with Sparkle because build.sh pins the designated requirement to the bundle id, so every build counts as "signed the same".
- Release: bump VERSION, write docs/release-notes/<version>.md, commit, tag v<version>, push the tag to GitHub. .github/workflows/release.yml builds the DMG on GitHub's macOS runner, signs it, writes appcast.xml and attaches all three to the release.
- Every release also updates what people read about the app (David 2026-12-06): the README feature list and docs/help in all seven languages on GitHub, the repository's About text and topics when they no longer fit, and the Bamboo page of the portfolio (Portfolio_web, src/content/projects/bamboo-files.json, Czech and English: new features and fixed bugs; the version number there comes from the GitHub release by itself).
- When the look of the app has changed since the last one, every 0.x.0 release gets new screenshots, an updated website (the portfolio page and /bamboo/ in all languages) and an updated README before it is published (David 2026-12-28). The screenshots show demo files only (scripts/demo-files.swift, docs/demo-photos.md).
- Before every 0.x.0 release, after David has tested and approved its features: a full review like the one of 2026-12-05 (code, security, Apple HIG), reports in reviews/, fixes before the release. Patch releases skip it.
- The build number is the commit count, so the alpha (Forgejo) and the beta (GitHub) must share one history; GitHub only lags behind.
- Tested 2026-12-05 with a throwaway key and a feed on 127.0.0.1: 0.0.9 downloaded 0.0.10 on its own and installed it on quit; a DMG changed by one byte was refused.
- 0.1.0, the first public release, 2026-12-05: tag v0.1.0, built by the workflow (build 0.1.0.80). The DMG from the release matched its .sha256, its signature in appcast.xml checked out against the key, and a changed copy was refused. Installed on David's Mac from that DMG.

### Help (built 2026-12-05)

David asked for help both in the repository and in the app. The pages are Markdown in docs/help (README.md is the contents page), so GitHub shows them as they are; build.sh copies them into Contents/Resources/Help, and Help.swift shows them in a window of its own: a topic list in the order the contents page links them, a search field that filters the topics, and links between pages. The Help menu's own search field finds topics and headings too (NSUserInterfaceItemSearching). The renderer knows only what the pages use: headings, paragraphs, "- " lists and inline Markdown. Rejected: an Apple Help Book (a separate HTML bundle with its own index tool, and a second copy of the text for GitHub).

### Bamboo instead of Finder (built 2026-12-05)

David asked whether Bamboo can be the default file browser. macOS keeps the desktop, the Trash in the Dock and some system dialogs for Finder; what other apps can take over is "Show in Finder" and the opening of folders. Settings > General > "Use Bamboo Files instead of Finder" sets both:
- NSFileViewer in the global defaults (CFPreferences, any application, current user), the app NSWorkspace sends "reveal" to. Apps read it when they start, so open apps switch after a restart. Off removes the key.
- The default app for public.folder (NSWorkspace.setDefaultApplication(at:toOpen: .folder)); Info.plist declares public.folder (role Viewer, rank Alternate), which also puts Bamboo in Open With for folders. Off gives folders back to Finder.
Bamboo answers the Finder's reveal Apple Event (misc/mvis) and the open-documents event: a folder opens in a new tab of the front window, revealed items open their folder in a new tab with the items selected, and with no window open one is opened first (ExternalOpen). The WindowGroup has handlesExternalEvents(matching: []), so SwiftUI does not add a window for every event.
How Path Finder and ForkLift do it is not documented (Path Finder's support page was not readable; a 2021 St. Clair Software post and a Catalina-era ForkLift thread describe the same two settings, with mixed results). Tested 2026-12-05 without changing system settings: `open -a` with a folder, a raw misc/mvis event from osascript, and both with no window open. Not tested yet: the toggle itself (it changes David's system defaults; for David to try), and whether every app's "Show in Finder" really arrives as misc/mvis.

### Security (audit 2026-12-05)

A read-only audit of the code (full report: side-session notes, bamboo-security-audit.md) found 16 issues. David reviewed them and approved the fixes below; the shared checks are in Security.swift.

Fixed (commit "Security fixes from the audit"):
- A server's file names are not trusted. Names with "/", ".", ".." or NUL are dropped in the SFTP, FTP and S3 listings (S3 keys must also start with the folder's prefix), and every download path is checked to stay inside its target folder. Before this, a server (or anyone who could add a key to an S3 bucket) could list "../../.zshrc" or "../../Library/LaunchAgents/x.plist" and Bamboo would write it there.
- The open-file cache keeps each server file in a folder named after a hash of its full address: ~/Library/Caches/cz.red-panda.bamboo/<scheme>/<server>/<hash>/<name>. The server's path is no longer rebuilt locally, and Report.txt and report.txt (two files on Linux, one on a Mac disk) no longer share a copy, which made a save upload one over the other.
- ssh option injection: a host or user starting with "-" or containing spaces or control characters is refused (SFTPTarget.isPlainName), and ssh gets "--" before the host. "sftp://-oProxyCommand=..." ran a command before.
- Quarantine: everything downloaded from a server (files and folders) gets com.apple.quarantine as Safari's downloads do, so Gatekeeper checks a script or app before it runs. Extracting an archive passes the archive's quarantine to everything that comes out (7-Zip does not). Read-only and locked members are made writable for that moment, since macOS refuses the mark on them otherwise; what still cannot be marked is named to the user (#114).
- Server permission bits are masked to 0755: no setuid, setgid or write access for others from a server.
- A move to another disk takes from the source only what was copied. SourceRecord notes size and date of every item before the first byte is read, and each item is compared with that right before it is removed: what was added or changed meanwhile stays and is named (#115). .DS_Store does not count, and on a phone only the size does. Undo does not put the copy over a folder that kept such items.
- A folder merge never lets one item of the source take the place of another from the same source: Report.txt and report.txt on a disk that takes them for one, or a name that Keep Both has just made. The second one stays and is reported, whatever rule was chosen for conflicts (#118).
- Moves outside the queue (the viewer's Move to Folder, Undo, Redo) go through WholeMove: to another disk under a hidden name first, as in the queue, and quitting waits for them for up to 20 s (#119, #123). They still show no progress and cannot be cancelled.
- An upload to an SFTP or FTP server has a hidden name (.bamboo-part-…) until all of it has arrived, a folder as a whole; then it is renamed, never over something that has the name by then (#117). Whether the server renames in that folder is tried once with an empty item; where it does not (upload-only folders, names with a dot refused), the upload goes straight to its name, as before. A folder that lets nothing be deleted either keeps that one empty item; it is told, and remembered so that no second one appears. Each hidden name is noted in Application Support ("Unfinished Uploads") before anything is sent. What a crash or a dead server left is removed when the person opens that server the next time: Bamboo never connects for this alone, since that could ask for a password. The old item of a Replace is noted too and comes back when nothing took its place. S3 and phones are not concerned.
- Uploading a folder skips symlinks inside it, so a link in an extracted archive cannot send ~/.ssh to a server. The same holds when the folder is merged into one that is already there, on a server or a phone (#112); each link left out is named in the job. A link picked on its own still uploads what it points to.
- A connected disk is never deleted with everything on it: Move to Trash and Delete refuse a mount point and a folder that contains one, and offer Eject (#105).
- Deleting a folder on FTP tries to delete each entry as a file before going into it, because servers such as pyftpdlib list a link to a folder as a folder (#113). A Windows junction, which such a server may refuse to delete as a file, is still entered.
- ssh prompts: only ssh's own "Enter passphrase for key" gets the "Passphrase for your SSH key" dialog. A question from the server (OpenSSH starts those with "(user@host)") is titled "<server> asks:" and says the answer goes to the server.
- tar gets "./name" operands, so a file named "--use-compress-program=..." stays a file name.

Tested 2026-12-05: 22 unit checks (names, option-like hosts, FTP listings with "../", cache paths, quarantine), a cache download and a folder download from the pyftpdlib test server (quarantined, mode 644), and extracting a quarantined tar.gz with an app inside (quarantine on the app and its contents). The audit's own MLST answer case caught one regression during testing: MLST names are full paths, so stat parses them with isPath.

Low findings, fixed in a second commit:
- FTPS: data read before TLS started is refused (a man in the middle could have written it); a server that encrypts the login but refuses PROT P is refused instead of sending files in clear.
- FTP commands with a line break in them are refused (a local file name with CR/LF would have added a command).
- Limits: SFTP packets over 1 MB end the connection (OpenSSH's own limit is 256 KB), FTP lines over 64 KB and replies over 10,000 lines end it, and server folders nested more than 100 deep stop a download (a link to its own parent).
- A malformed -open launch argument no longer crashes the app.
Tested against pyftpdlib: plain and explicit TLS listing and stat still work, a name with a line break is refused.

Not fixed yet, by decision:
- The askpass helper gives a saved password to any local process that starts Bamboo's binary with the right environment. Fixing it properly needs a one-time channel between the app and the helper, and only holds with a stable signature and the hardened runtime. To be decided together with signing.
- Signing: ad-hoc, identifier-only requirement, no hardened runtime. A Developer ID (99 USD a year) or at least a self-signed code-signing certificate, plus --options runtime.

### Apple's Human Interface Guidelines (checked 2026-12-05)

David asked to compare Bamboo with Apple's guidelines (developer.apple.com/design/human-interface-guidelines: menu bar, menus, context menus, keyboards, alerts, sheets, settings, windows, toolbars, sidebars, progress, file management, drag and drop, undo, accessibility, dark mode, colour, typography, SF Symbols, materials, app icons, launching).

Fixed:
- The system's window tabs are off (NSWindow.allowsAutomaticWindowTabbing). Bamboo has its own tabs; the system ones added Show Tab Bar, Show All Tabs, Merge All Windows and a second Next/Previous Tab to the menus.
- Context menus show no shortcuts. The guidelines keep them in the menu bar, so every context menu command is now there too: File > Open ⌘O, Open in New Tab, Quick Look ⌘Y, Find ⌘F (moved from View > Search, where Finder has it); Edit > Rename F2, Copy to Other Pane F5, Move to Other Pane F6.
- Open in Terminal moved from ⌥⌘T to ⇧⌘T: ⌥⌘T is the system's Show/Hide Toolbar.
- View > Two Panes and Preview Pane are checkmark items, Switch Pane is dimmed with one pane, Show/Hide Sidebar (⌃⌘S) added.
- Settings opens on the pane last looked at.
- Alerts: Empty Trash has no caution icon (the guidelines' own example: chosen on purpose). The permanent delete that a Move to Trash turns into on a volume without a Trash has a red Delete button, since nobody asked for it. Sentence titles end with a full stop.

Already in line: app menu order, Settings… ⌘,, standard shortcuts kept (⌘H ⌘M ⌘Q ⌘W ⌘I for Get Info, as the guidelines allow in an app without text styling), menus dim what cannot run and context menus hide it, Cancel is never the default and Escape cancels, alert buttons are verbs, settings window titled after its pane with no Apply button, system colours and SF Symbols, follows the system appearance, no launch screen, layout restored on launch, determinate progress with Cancel.

Done later the same day:
- Undo and Redo for local file operations (Undo.swift): Move to Trash, Rename, Move, Copy, Duplicate, New Folder, New Text File. Each is recorded as items moved from one place to another, or as items created; undoing a creation moves the items to the Trash, and Redo takes them out again. Undo steps go to the front window's undo manager, which Edit > Undo uses. Server operations are not undoable. Tested 2026-12-05: Move to Trash, Undo, Redo, Undo again; New Folder and Undo. Copy and move through the queue use the same steps but were not tried by hand. Undoing a move between two disks moves the files back on the main thread, so a big one blocks the window for that time.
- Reduce Motion: the only animation, the help window's scroll to a heading, is off when it is on.
- Help > Bamboo Files Help: docs/help, see "Help".

Left open (a decision or a bigger job):
- Context menus have five or six separated groups; the guidelines suggest about three. Finder has as many; left as is.
- ⌘D adds to Favourites (Finder: Duplicate, here ⇧⌘D). Not in Apple's list of standard shortcuts, so not a breach; David's call.
- Accessibility not yet tried with VoiceOver itself and Full Keyboard Access. Checked 2026-12-05 with an accessibility reader: every header button now has its own name (the New Tab and view buttons had none, so some readers took the group's "Back").

### Open in Terminal (built 2026-12-05)

⇧⌘T (File menu, and the context menu of a folder or of the folder background) opens the selected folder, or the folder shown, in a new terminal window. In a folder on an SFTP server it opens ssh to that server, already in that folder, the way WinSCP opens PuTTY.

- Which app: Settings > General > "Open in Terminal uses". The Mac's Terminal is the default (David); the menu lists the terminals that are installed and can open a folder (Terminal, Ghostty, iTerm, Warp, WezTerm, kitty, Alacritty, Hyper, Rio, read from each app's declared document types).
- Every app is driven the same way, through Launch Services: the folder is opened with the app, and for ssh a small .command script in ~/Library/Caches/cz.red-panda.bamboo/terminal (deleted after a minute). No AppleScript, so no Automation permission prompt. An app that cannot open scripts falls back to Terminal for ssh.
- The script runs the Mac's /usr/bin/ssh -t with the server's user and port, then `cd <folder>; exec "$SHELL" -l` on the server. Keys, the agent and ~/.ssh/config work as when typed by hand; a password is asked in the terminal. Paths are single-quoted for both shells; a missing folder leaves you in the home folder.
- Not for FTP or S3: they have no shell.
- Tested 2026-12-05: local folders in Terminal and Ghostty 1.4; the ssh script's quoting checked with a fake ssh (user with a space, port, ~ paths, a folder named "it's dir/a b"). Not tested against a real SSH server: none on this Mac accepts a key login.

### Cloud drives (built 2026-12-05)

A Cloud section in the sidebar, between This Mac and Remote. It lists iCloud Drive (~/Library/Mobile Documents/com~apple~CloudDocs, when it exists) and every folder in ~/Library/CloudStorage, which is where macOS puts File Provider drives: Google Drive, Dropbox, OneDrive, Box, pCloud, Nextcloud, Proton Drive. Their own apps sync; Bamboo only browses the folders, so no protocol code is needed for any of them.

- Names come from the folder: "GoogleDrive-jan@example.com" shows as "Google Drive (jan@example.com)" (CloudDrives.name).
- Bamboo watches ~/Library/CloudStorage, so a drive appears when its app signs in and goes when it signs out.
- The path bar starts at the drive's name ("iCloud Drive › Documents"), the same way it starts at a disk.
- Settings > Sidebar turns the section off. It is hidden when there is no drive.
- Direct APIs for Google Drive, OneDrive or Dropbox (without their apps) were not built: the apps already give a folder, and an API client would mean OAuth apps registered with each provider.

### Layout that is remembered (David 2026-12-05)

- Details columns: each side of two panes has its own set of columns (Settings `columns` for the left or only pane, `columnsRight` for the right one) and its own saved widths and order (table autosave `BambooDetails` / `BambooDetailsRight`). View > Columns and the header menu change the active pane.
- The columns always fill the pane exactly. Name takes or gives the difference; when Name is at its minimum, the columns to the right of the one being dragged give way. There is no sideways scrolling, because a two-finger sideways swipe is Back and Forward. A double-click on a divider sizes the column to its widest text.
- Kept between launches: two panes on or off, the divider between the panes (`paneRatio`; a double-click on it gives half and half), the preview pane on or off and its width (`previewWidth`; the preview is in a SwiftUI split of its own, since AppKit's HSplitView drew its divider through the header and gave the pane a new width each time it appeared). SwiftUI saves the sidebar width itself.

### Archives

Built 2026-12-05. Three tools, each for what it does best:

- `/usr/bin/ditto` for plain ZIP, both ways, so tags, extended attributes and resource forks survive.
- `/usr/bin/tar` (bsdtar 3.5.3 with libarchive 3.7.4) for tar, tar.gz, tar.xz, tar.bz2, xar and cpio. It is written with COPYFILE_DISABLE=1, so no `._` files end up in the archive.
- The bundled 7-Zip console program for 7z, RAR, encrypted archives and split archives. It is `app/Tools/7zz`, version 26.06, official and unmodified, copied to Contents/MacOS. Its version, source and checksum are in app/Tools/README.md.

The macOS bsdtar cannot write 7z, cannot decrypt 7z and has no zstd or lz4, which is why 7-Zip is bundled. 7-Zip is LGPL, with parts under BSD and the unRAR restriction. Bamboo only starts it as a separate program and ships its License.txt, so Bamboo's own code is not bound by it.

Extraction first goes into a hidden `.bamboo-extract-UUID` folder in the destination. One item inside comes out as it is; several items go into a folder named after the archive.

Passwords:
- Compress… asks for the format, a password and splitting. The password is entered twice.
- ZIP is encrypted with AES-256 (`-mem=AES256`). 7z is encrypted with AES-256 too, and Settings decides whether the file names are hidden as well (`-mhe=on`, on by default).
- The password goes to 7-Zip on stdin, so it never shows in `ps`.
- 7-Zip quirk: `-p` with nothing after it means "ask" when writing but "empty password" when reading. So reading passes no `-p` at all, and 7-Zip asks on stdin.
- Detecting encryption: `7zz l -slt` with an empty stdin. An archive needs a password when the output says "Encrypted = +" (encrypted data) or "Cannot open encrypted archive" / "Break signaled" (encrypted names).
- A wrong password asks again. Cancelling removes the work folder.
- With "Remember archive passwords" on (off by default), a password that worked is saved in the Keychain (service cz.red-panda.bamboo.archive, a JSON list of at most 50). The saved ones are tried first.

Splitting works for 7z and ZIP only:
- By size: 7-Zip `-v<bytes>b`.
- Into a number of parts: Bamboo cuts the finished archive into equal byte ranges. A 7-Zip volume is nothing more than that, so 7-Zip reads them back.
- Parts are named name.7z.001, .002 and so on. Opening the .001 part extracts the whole set, and "trash after extract" removes every part.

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

## Phones: signature check of libfuse (BAM-9, 2026-12-12)

- Bamboo Files checks /usr/local/lib/libfuse3.4.dylib (SecStaticCodeCheckValidity, leaf OU 3T5GSNBU6W) before fskit-probe; Bamboo Phones now checks it too, before every start of android-automount (and so of simple-mtpfs). If the library does not exist (macFUSE is optional since 0.5.0, so this is the usual case) the watcher is not started and nothing is said, as before. If it exists but the signature does not match, the watcher is not started, one notification says so, and the agent tries again every 5 seconds (macFUSE may be reinstalled).
- Not covered: a swap of the library between the check and the start (a race a static check cannot close without owning the folder), and a library that is genuine but old.
- How others do it (from memory of the projects and Apple's documents; this run had no web access, so the links are not re-checked): macFUSE-based clients (sshfs, mount_osxfuse users) simply load libfuse and trust /usr/local/lib; fuse-t clients link libfuse-t the same way. Nobody checks the signature by hand. Apple's answer is the Hardened Runtime's library validation: dyld loads only libraries signed by Apple or by the same team as the process, and `com.apple.security.cs.disable-library-validation` switches it off (developer.apple.com, "Hardened Runtime"; TN3127 "Inside Code Signing: Requirements"). It does not fit here: Droidmount's helpers are ad-hoc signed and the library is signed by macFUSE's team, not ours, so validation would have to stay off and the explicit requirement above stands in for it.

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
- **/usr/bin/zip -e for password ZIPs.** It only knows the old ZipCrypto, which is broken. AES-256 through 7-Zip instead.
- **A Homebrew 7-Zip (sevenzip, p7zip) instead of bundling.** Every Mac would need it installed, and p7zip is unmaintained. The bundled binary is 3 MB.
- **Linking libarchive or 7-Zip code into Bamboo.** More work, and the licences would then reach into Bamboo's code. Running the official program costs nothing.
- **Encrypting tar formats.** Tar has no encryption of its own. A password makes it a 7z or ZIP.
- **Splitting into archives of N files each.** David confirmed (2026-12-05) that "by the number" means into N parts.
- **Mounting S3 as a disk in the first versions.** macOS has no S3 file system. A mount would need macFUSE plus rclone or similar. Bamboo's own S3 client comes first.

## Ideas waiting for a decision

### MCP server (David 2026-12-05)
Bamboo would run a small MCP server so an AI can use it: read the folder and what David has selected, open folders and tabs, select files, show previews, copy/move/rename/trash through Bamboo's queue, connect saved servers without ever seeing a password. Local only (127.0.0.1) with a token, off by default. Every change to files asks David in a dialog first (can be turned off later); no permanent delete over MCP. Built on the official Swift MCP SDK if it is mature enough, otherwise a small own implementation as in Ailurus Tone Editor. Open: which AI clients (only this Mac, or Mothership over the LAN), the confirmation default, and when.

### LocalSend (David 2026-12-05)
Dropped. The LocalSend app adds itself to the macOS Share menu (System Settings → Extensions), so Bamboo's Share button and Share menu item already send to LocalSend devices, and the LocalSend app itself receives. David checked it and said that is enough. Earlier plan, for reference: speak the protocol in Bamboo (github.com/localsend/protocol, multicast 224.0.0.167, HTTPS 53317), send and receive.

### Full Disk Access (David 2026-12-05)
David asked for one setting instead of a macOS question per folder. Full Disk Access covers every protected place at once (Desktop, Documents, Downloads, iCloud Drive and cloud drives, network and removable volumes, the Trash). Only the user can turn it on, so Bamboo shows its state in Settings > General > Access to files with a button to System Settings > Privacy & Security > Full Disk Access, and offers it once at the first launch (alert with Open System Settings / Not Now, remembered in UserDefaults offeredFullDiskAccess). The state is read by opening ~/Library/Application Support/com.apple.TCC/TCC.db, which only an app with Full Disk Access can do; access(2) does not know the privacy rules. The grant is tied to the designated requirement, which build.sh pins to the bundle id, so it survives updates. Test copies signed with their cdhash as identity were what asked again and again on 2026-12-05.

### Droidmount (David 2026-12-05)
Droidmount (David's own app, github.com/TursiThePanda/droidmount) mounts an Android phone at /Volumes/<phone name> through simple-mtpfs on macFUSE FSKit (`backend=fskit,local`), so Bamboo already sees a plugged-in phone as a local volume. The plan is to cooperate with Droidmount rather than bundle it:
- a "Phones" section in the sidebar (or a phone icon under This Mac) for volumes whose file system is macFUSE/simple-mtpfs, with eject;
- copying to and from a phone without the metadata copyfile cannot write over MTP (data only, no clone, no extended attributes), and no folder watcher there, which MTP does not support;
- when no Droidmount is installed and an Android phone is plugged in, a hint with a link to install it.

Stage 1 built 2026-12-05 (works with Droidmount.app, nothing of Droidmount bundled yet), in Phones.swift:
- A phone volume is one whose file system is "macfuse" and whose mount point a running `simple-mtpfs` process has among its arguments (read with KERN_PROCARGS2). statfs alone cannot tell: an FSKit mount shows a fake /dev/diskN as its source.
- It sits under This Mac with an SF "smartphone" icon, an eject button, a drop target and Show Unsent Files (~/Library/Application Support/Droidmount/unsent, the folder Droidmount's file system writes to).
- Eject calls unmount(2) with MNT_FORCE, as Droidmount does: NSWorkspace's eject first asks the volume for its path and waits 10 to 17 s behind Finder and Quick Look. Refused while a queued copy touches the phone. Droidmount's watcher then treats the phone as ejected until it is replugged.
- Copies to a phone use COPYFILE_DATA only, copies from it DATA and STAT. Correction of the note above: copyfile with all metadata does work, because simple-mtpfs answers chmod, chown and setxattr with success and drops them. Data only just skips those pointless calls.
- A phone folder has no kqueue watcher; it is listed every 3 s off the main thread and reloaded when the names differ. simple-mtpfs answers from its cache, so this catches changes made from the Mac, not photos taken on the phone meanwhile.
- PhoneDetector watches IOUSBHostInterface services whose kUSBString contains "MTP" (Android's File transfer, any vendor). A phone plugged in without a volume shows greyed; a click explains: Droidmount missing (link), installed but not running (Open Droidmount), or running (unlock, or replug after an eject).
- A tab whose folder is on a volume that gets unmounted (a phone or any disk, ejected or unplugged) goes to the home folder instead of showing a folder that is gone.
- Tested 2026-12-05 with a small FUSE file system named simple-mtpfs on FSKit (detection, listing, polling, eject, tabs going home) and with David's Samsung through Droidmount 0.1.2: detection while not mounted, the explanation and Open Droidmount, recognition once mounted, F5 of a 5 MB file to the phone and back (checksums equal, the date kept), the listing following a delete made from the shell, and Eject (Droidmount logged it as ejected and did not mount again).
Decided 2026-12-05 (David): Droidmount stays a separate app AND is built into Bamboo. How:
- Bamboo.app ships Droidmount's two programs unchanged, `simple-mtpfs` (the file system) and `android-automount` (the USB watcher), in Contents/Helpers, built from the one Droidmount checkout by Bamboo's build script, so the code lives in one place.
- Bamboo starts the watcher as a separate process and reads its `@mounting` / `@mounted` lines, the way Droidmount.app does. No Droidmount source is compiled into Bamboo: separate programs talking over exec and stdout count as aggregation under the GPL FAQ, so Bamboo's licence stays open. Bamboo must still carry the GPL text and a link to the source (NOTICE).
- When Droidmount.app is running, Bamboo does not start its own watcher; the watcher also refuses to mount where something is already mounted.
- macFUSE with its FSKit module is still needed: a one-time setup that David does himself; Bamboo checks it and shows the steps, like Droidmount's Setup.
- With Bamboo installed, Droidmount.app is not needed (David): Bamboo registers the watcher as its own background agent (a LaunchAgent, see stage 2), so a phone mounts on plug-in even when Bamboo is closed, with an on/off switch in Bamboo's settings. The same background agent can later keep network servers mounted while Bamboo is closed (see Open questions).

Stage 2 built 2026-12-05 (David: no macFUSE inside Bamboo, but Bamboo offers to install it, explains why in a dialog that does not make it sound dangerous, and lets the user decline):
- build.sh builds Droidmount's helpers from ../Droidmount (or $DROIDMOUNT_SRC) with its scripts/build-helpers.sh and copies `simple-mtpfs`, `android-automount` and `fskit-probe` into Contents/Helpers, with Droidmount's LICENSE and the source commit in Resources. Without the checkout a normal build goes on without phones and `--dmg` fails.
- The watcher runs in a small agent app, Contents/Library/LoginItems/Bamboo Phones.app (cz.red-panda.bamboo.phones, LSUIElement), not in Bamboo itself, so the same code serves both modes: Bamboo opens it while Bamboo runs, and with "Also when Bamboo Files is closed" on it writes ~/Library/LaunchAgents/cz.red-panda.bamboo.phones.agent.plist (RunAtLoad, KeepAlive only after a crash, Aqua sessions) and loads it with launchctl bootstrap; switching off boots it out and deletes it. Bamboo rewrites the plist when the app moved, and restarts an agent whose program is newer than the running one (after an update).
- Rejected (David 2026-12-05, after testing): an SMAppService login item. launchd pins an ad-hoc signed login item to its code hash (LWCR with a cdhash list) and refuses to start it after any rebuild or update: job state "spawn failed", exit 78 EX_CONFIG, an empty cdhash list, "needs LWCR update". Unregistering and registering again did not help, even for a fresh copy; reports from other projects say it clears only after a restart. Developer ID signing would fix it (the constraint then names the team) but is a separate decision. A plist written by the user's own app carries no such constraint. Builds that registered the login item are unregistered at launch.
- The agent sets DROIDMOUNT_APP=1 so simple-mtpfs prints `@unsent` instead of posting its own notification, and turns `@giveup`, `@hint` and `@unsent` into notifications. It waits while macFUSE is missing and steps aside while Droidmount.app runs. Only one copy runs: a second copy quits at launch, so Bamboo may simply open the agent whenever it is not running, also right after launchd started one. SIGTERM is caught so the watcher unmounts and ends with it.
- The setup window (PhoneSetupView.swift) explains MTP, what macFUSE is, that it is signed and notarized, FSKit (no kernel extension, no security setting lowered), the one password prompt and the uninstaller, then shows two steps with live checks every 2 s: install macFUSE, allow its file system extension. It opens by itself once per launch when a phone is plugged in and something is missing, unless the user clicked Not Now (then only from Settings).
- Install macFUSE… downloads the latest release's .dmg from the GitHub API, attaches it, copies the .pkg out and opens it in Installer only if `pkgutil --check-signature` names "Developer ID Installer: Benjamin Fleischer (3T5GSNBU6W)" and Apple's notarization. On any error it offers the macFUSE website. Rejected: shipping the macFUSE installer inside Bamboo (David), running the installer ourselves (needs admin rights; Installer asks for the password itself).
- The extension check is a real mount: fskit-probe mounts at /Volumes/BambooProbe, as Droidmount's setup does. macfuse.app is run hidden once after install so it registers its modules.
- Tested 2026-12-05 with David's Samsung (Droidmount.app quit): the agent mounted SAMSUNG_Android, Settings and the setup window showed Ready, the login item registered as enabled and allowed, and the phone stayed mounted with Bamboo closed. That test found two agents (one opened, one started by launchd); after the fix one agent ran, a second copy opened by hand quit at once, the agent stayed with Bamboo closed and SIGTERM unmounted the phone. LaunchAgent tested 2026-12-05 with test copies 0.0.98 and 0.0.99 and a local Sparkle feed: the plist was written and loaded, the agent stayed after quitting Bamboo, Sparkle installed 0.0.99 in place, launchd then started the updated agent (launchctl kickstart, the same spawn as at login), restarted it after kill -9, and switching off removed the job and the plist.

Stage 3 (release build), started 2026-12-05:
- droidmount.ref holds the full Droidmount commit a release ships (David: a commit hash, no Droidmount tag needed). `build.sh --dmg` refuses a Droidmount checkout at another commit or with uncommitted changes; a normal build only prints a note.
- The release workflow clones Droidmount at that commit, installs cmake, pkg-config and macFUSE on the runner (headers and libfuse3 for linking only, nothing of macFUSE is shipped) and builds with DROIDMOUNT_SRC pointing there.
- GPL 2 and LGPL 2.1: every release carries Droidmount-source-<commit>.tar.gz (git archive of the pinned commit) and the libmtp and libusb archives the helpers were built from. Chosen over only a link to the repository, which GPL 2 alone does not clearly allow and which could change.
- Trial runs work on any branch: the version check runs only for a tag push or a published run, and file names come from VERSION.
- Checked locally 2026-12-05: actionlint (only the custom runner label xcode-27 is unknown to it), `build.sh --dmg` with the pinned checkout, the DMG holds the three helpers, Bamboo Phones and Droidmount-source.txt with the pinned commit, and passes codesign --verify --deep --strict.

### Phones without macFUSE (DECIDED 2026-12-05: both ways; built and tested on branch phones-mtp)
David wants Bamboo to browse an Android phone with no macFUSE installed, and still work with Droidmount when it is there. Background: an own copy of macFUSE is impossible (kext and FSKit module closed source), see reviews/2026-12-05-macfuse-own-copy.md.

Decision (David 2026-12-05, "spojil bych oba způsoby"): keep mounting the phone as a disk where macFUSE is installed, and add browsing over MTP inside Bamboo where it is not. macFUSE becomes optional: the setup window changes from "needed for phones" to "do you also want the phone in Finder and other apps?". Licence is fine while Bamboo is free (macFUSE clause 4 is about commercial software only).

What each setup gives:
- No macFUSE, no Droidmount: the phone works in Bamboo right after plug-in, with nothing to install. Finder and other apps do not see it.
- macFUSE installed (Bamboo Phones agent, stage 2) or Droidmount running: the phone is a disk at /Volumes/<phone>, Bamboo uses that volume as now, Finder and other apps see it too.

In-app MTP:
- A phone becomes one more RemoteClient (RemoteClient.swift), next to SFTP, FTP and S3, with addresses like `mtp://<USB serial>/<storage>/<path>`. Internal storage and an SD card are two top folders. Copying, rename, delete, new folder, progress, cancel, Quick Look and editing through the cache come from the code the servers already use. hasPermissions = false.
- The MTP work runs in a helper program, `mtp-session`, one process per phone, talking to Bamboo over stdin/stdout (one JSON line per request and answer, progress lines during a transfer, file data through local files Bamboo names). It links libmtp and libusb statically and reuses Droidmount's batched listing (simple-mtpfs-batch.c, GetObjectPropList) and its upload under a temporary name.
- Proposed home of the helper: the Droidmount repository, built by its scripts/build-helpers.sh like the other helpers and copied to Contents/Helpers. The reused code is there and is GPL; Bamboo stays a separate program (exec + pipes, aggregation, as today).

Who holds the phone (only one program can have its MTP session); the disk always wins:
1. Phone mounted (by Bamboo Phones or Droidmount): Bamboo uses the volume. No own session.
2. A mounter is ready but the phone is not mounted yet (agent or Droidmount retrying, about a minute): the sidebar row waits.
3. No mounter ready (macFUSE missing or its extension off, and Droidmount not running), or the mounter gave up: Bamboo opens its own session when the phone is opened in a tab, keeps it while a phone tab is open or a copy runs, and closes it about 30 s after the last one ends. After a user eject the row stays greyed; a click offers browsing in Bamboo.
4. A mounter becomes ready while Bamboo holds the session (macFUSE just installed, Droidmount started): Bamboo releases the session once no copy runs (checked every 3 s), the mounter then mounts within its retries (about a minute), and open phone tabs move to the volume.

Sidebar (David 2026-12-05, final): phones are not shown like servers and get no section of their own. They sit under This Mac like USB sticks: smartphone symbol, the phone's name, an eject button while open. Rows: a phone volume (eject = unmount); a phone waiting for its mounter (greyed, a click explains and offers "Browse in Bamboo Files"); a phone Bamboo browses itself (eject = end the session, tabs go home). Choosing to browse while a mounter is ready is remembered until the phone is unplugged, so the session is not taken away for the mounter. A separate "Phones" section was built first and dropped the same day.

Built 2026-12-05 on branch phones-mtp (worktree ~/Projects/Bamboo-phones-mtp): app/MTPHelper/mtp-session.c + mtp-batch.c (copied from Droidmount), scripts/build-mtp.sh (libusb 1.0.30 + libmtp 1.1.23 static, no macFUSE needed), MTP.swift (PluggedPhone, MTPPhones, MTPSessions, MTPClient, MTPHousekeeping every 3 s), phone rows under This Mac in Sidebar.swift. The agent no longer opens the macFUSE setup window by itself when a phone is plugged in.

Tested 2026-12-06 on a Pixel 9 Pro: browse, 20 MB upload, download (sha256 identical), open, rename, permanent delete, and hand-over (Droidmount started while a tab showed Internal shared storage/Download; the tab moved to /Volumes/Pixel 9 Pro/Download). Lessons: libmtp prints to stdout, so the helper answers on a dup of the original stdout and points fd 1 at stderr; the Pixel re-enumerates with a new USB address after a session closes, so the address is read again at every open; simple-mtpfs drops the storage folder when the phone has one storage, so the tab path is mapped with and without it. Not yet tested: the 30 s idle close, the greyed waiting row with the Bamboo Phones agent. Open: translations, help pages, licence of the helper (it links LGPL libmtp statically).

Built 2026-12-18 (BAM-99, phone thumbnails, part a; nothing runs on a live phone yet): the helper answers `thumb <path> <local file>` with the thumbnail the phone keeps (libmtp LIBMTP_Get_Thumbnail), raw bytes in the file Bamboo names, plus `t <bytes> <ms>`; a file without one is `err nothumb`, which is an answer, not a broken connection (the helper only checks that the phone still answers). `MTPClient.thumbnail` is a background request: `MTPGate` lets a thumbnail onto the phone only when nothing runs and no foreground request (list, stat, copy, delete) waits, and the caller can cancel it while it waits or hold it back (a copy for the phone is queued). A running thumbnail is not interrupted. MTPClient moved to its own file so tests can run it against a fake helper (app/Tests/MTPThumb). The same background lane is meant for reading parts of videos later (LIBMTP_GetPartialObject). Bamboo never reads the thumbnail bytes; they go to the decoder service. scripts/mtp-thumb-probe.sh times one thumbnail on a real phone and shows the orientation of thumbnail and photo. Not yet measured: time per thumbnail, whether Android thumbnails carry the photo's rotation, other makers.

Other points:
- Changes made on the phone itself: refresh on F5 and when the window comes to the front; MTP object events (LIBMTP_Read_Event) maybe later.
- A locked phone shows no storage over MTP: the tab says to unlock it and retries.
- PhoneSetupView: the first-launch window no longer opens by itself just because macFUSE is missing; the Finder option lives in Settings and in the phone row's menu.

To check before building: libusb access from the helper under the hardened runtime (no sandbox, so no USB entitlement expected); a Pixel drops off USB and comes back when a session closes (seen in Droidmount after an eject), so closing after 30 s idle must not look like an unplug.

Rejected:
- Fork of macFUSE: closed core, nothing to fork.
- FUSE-T: same commercial clause as macFUSE.
- Bamboo's own FSKit module: large, FSKit has no official sample and mount hangs are reported on macOS 26, the entitlement may need a paid developer account.
- Dropping the disk mount entirely (in-app only): David wants the phone in Finder and other apps when macFUSE is there (Lightroom, save dialogs, Terminal).
- libmtp linked into Bamboo itself: mixes LGPL/GPL code into the app's own binary; a helper keeps them apart.

Removing a folder that should be empty (the end of a move or of a folder merge, #120) is one helper request, `rmdir`. Android (AOSP source; other makers may differ) does not refuse to delete a full folder: it deletes what is in it first (deletePath in MtpUtils.cpp). So the helper asks the phone how many objects the folder has and deletes only at 0; no answer, or one that is empty or cut off (libmtp reads both as 0), means no delete. It goes by the phone's count and not by a listing, because a listing leaves out objects the phone says nothing about. What stays open: a file written between the count and the delete, or one that the phone's own MTP service has not noticed yet, goes with the folder. MTP has no request that closes this gap.

#### Thumbnails of phone pictures (David 2026-12-18, BAM-33)
Only for a phone Bamboo browses itself (mtp://). A row on screen asks MTPThumbs, which waits ~150 ms, then queues per phone, pictures before videos, newest first (no cap; a row that scrolled away leaves the queue). One request at a time goes through MTPClient's background lane, so everything the user asked for goes first, and none goes while a copy for the phone is queued or running. Three failures in a row pause the phone's thumbnails for 30 s. The phone's own bytes are kept in ~/Library/Caches/<bundle id>/phone-thumbs (key: serial + path + size + date, at most 200 MB, oldest deleted first, deletable in Settings) and only the decoder service reads them. "The phone has no thumbnail" is remembered in memory for the connection only: Android answers some temporary errors the same way. A thumbnail never opens a session and never counts as use of one, so the idle close and the hand-over to Droidmount still work.

What keeps a session open (MTPClient.isBusy, used by the housekeeping tick): a running request that changes something (rm, rmdir, mv, mkdir, touch, put, get, and any kind the client does not know) holds the session until it ends or the phone is unplugged, with no time limit, because the helper sends no progress during an rm and cutting it off leaves a half-deleted folder or half-written file. `stuckAfter` (300 s) applies only to reads without consequences (list, stat, storages): a read that shows no sign of life for that long, and has no changing request running, no longer counts as busy, so a hung phone cannot keep Droidmount out for ever. A running rm with a listing queued behind it stays busy; a hung listing with an rm queued that has not started may be closed. The decision by kind is in `MTPClient.isReadOnly`, the tick's decision in `MTPClient.closesSession`.

Videos (BAM-101): the phone makes no thumbnail for a video (Android answers GeneralError), so the decoder service takes a frame itself and reads only the parts of the file it needs. The helper has `range <path> <offset> <length> <local file>` (LIBMTP_GetPartialObject; 64 bit offsets; it never reads at or past the end of the file because of the Samsung bug of BAM-89, cuts an ask to 4 MiB, and answers nooffset64 or nopartial when the phone cannot). `MTPClient.range` is a background request, so every part is a request of its own and listings and copies go between the parts. The decoder's `mediaPoster(ranged:size:typeHint:maxPixels:)` gets a `RangeSource` (an object of the app, passed over XPC): AVFoundation's resource loader asks for byte ranges, each served on its own thread from the source. The service is the one asked by a stranger's file, so it keeps its own limits (`RangedMedia`): nothing outside 0..<size, aligned blocks of 64 KiB (a bigger read of AVFoundation is asked in one go, at most 1 MiB; the blocks stay in memory for the one video, at most 16 MiB, so a typical video needs about ten asks of the phone), at most 16 MiB of what really came from the phone (so a block is never evicted) and 20 s for the whole video, 30 s for one answer, and it stops at once when the app's connection ends. The app (`MTPVideoReader`) keeps the same limits and the phone's own time (10 s, not counting time waiting behind a copy). Over a limit, on a phone without partial reads, or when the decoder finds no frame, the icon stays and the answer is remembered in memory for the connection only. A decoder that ran out of time while a part still waited behind a copy is not remembered at all and not counted as a failure. The service answers `mediaPoster(ranged:)` from a global queue, not the connection's, so waiting for the app's answers never blocks it or other requests; the Feeder of a local file serves at user-initiated priority, that of a phone video at utility. Only the finished picture (JPEG, at most 512 px) goes into the disk cache; the parts pass through a temporary file that is deleted at once. The limits come from one phone, a Pixel 9 Pro measured on 2026-12-18: 10 of 10 videos (40 to 659 MB, four with the moov at the end) gave a frame with 3 to 10 reads, 250 to 854 KiB, 113 to 415 ms in all, so 16 MiB is about 19 times the worst video; a 1 MiB read takes 61 to 108 ms; 19 of 19 phone thumbnails of photos match the original unrotated (the phone sends them already rotated, so the app never rotates), 30 to 307 ms. Not verified: files over 4 GB, other makes, HEIC, thumbnails in the Bamboo window itself. The app's stats file (environment variable BAMBOO_MTP_VIDEO_STATS: path, size, outcome, reads, bytes, phone ms, seconds, tail or head) and `scripts/mtp-thumb-probe.sh --video` measure more.

### Translations (David 2026-12-05)
- Languages: English (source), Czech, German, French, Polish, Spanish, Italian, for the app, Bamboo Phones and the Help pages. Help: English in docs/help, translations in docs/help/<language> with the same file names (links between pages unchanged); build.sh copies them to Resources/Help/<language>, and the Help window loads the app's language, falling back page by page to English. A page edited in English needs its translations updated too. The Help parser also learned numbered lists (they used to run together into one paragraph, in English as well).
- No Xcode project, so build.sh does what Xcode would: swiftc writes .stringsdata for every localizable string it compiles (-emit-localized-strings), `xcstringstool sync` merges them into app/Localizable.xcstrings (new keys added, removed ones marked stale; the file is committed), and `xcstringstool compile` writes a <lang>.lproj into Bamboo Files and Bamboo Phones. app/InfoPlist.xcstrings holds the Info.plist texts. Both Info.plists list the languages in CFBundleLocalizations.
- In code: SwiftUI literals are keys already; every other visible text goes through String(localized:). Whole sentences per case, never sentences glued from fragments; a count is one Int interpolation (%lld) so each language gets its plural forms (cs one/few/other, pl one/few/many/other). Not translated: wire text of the protocols, strings matched against 7zz and pkgutil output, Finder's tag names (shown through localized colour titles), product and protocol names.
- Settings > General > Language: System or one language, stored as the app's AppleLanguages (also written for Bamboo Phones), applied at the next launch, with Restart Now.
- The first translations were written by Claude. Czech is to be reviewed by David; the others have no native review yet.
- Checked 2026-12-05 in Czech and German: menus, main window, sidebar, Settings > General; German fits the 460 pt Settings window.

### Address bar in the window header (David 2026-12-05)
With one pane, the controls sit in the window header (which ones: see "Header, View button and menus" below) and the title is hidden, since the path already says where you are. With two panes the header holds two address bars, each above its own pane and as wide as it (it follows the divider); + and View move into one menu button (≡) that acts on the active pane, with the Two Panes button kept beside it to switch back in one click. A narrow pane drops Forward and then the arrows before the path gets too short. Rejected: one shared bar that follows the active pane (the other pane's path would be hidden), and an address bar inside each pane below the header (tried first: the header kept the window title only, the controls looked like a second toolbar and the panes lost height).

New tab uses the tab symbol Safari uses (two squares with a +), since a bare + reads as "new file or folder" (David).

### Header, View button and menus (David 2026-12-27, #230 #231 #232)
Agreed over a clickable mock-up. One pane: Back, Forward, the path with the search magnifier at its end, + (New Folder, New Text File), View, and Two Panes at the far right, filled with the accent colour while it is on. View shows the symbol of the current view and holds the views, Sort By, Group By, Show Columns, icon size and hidden files. The context menu of the folder's background and the View menu of the menu bar offer the same groups in the same order (ViewMenu), so what is learned in one place holds in the others. Two panes: the arrows and the path over each pane, then ≡ (+ and View in one) and Two Panes. A very narrow single pane also has the one ≡. The pieces that fit are worked out by arithmetic (HeaderFit), never by ViewThatFits.
Columns view: all columns share one width (drag any divider), fitted so that a whole number of them fills the pane; empty columns fill the rest (ColumnGrid). No strip is left at the edge and the last column keeps its own edge with its arrows (David 2026-12-28; stretching only the last column was tried the same day and rejected, its arrows were far from the names).
Dropped from the header: the Up arrow (⌘↑ and the path do it), Sort, New Tab, and the action buttons. Settings can put New Tab, Share, Reload, Preview and Connect to Server back between View and Two Panes, none by default (`headerExtras`); of a `headerButtons` list that somebody changed in 0.9.6 or earlier, Share, Reload, Preview and Connect are carried over (an update changes nobody's own choice), of the default list nothing.
Rejected: ≡ as a place for everything (it had grown without an order); a separate button for each view; a Sort button of its own; the overflow symbol for sorting and grouping (nobody could tell what it was).

### Folder previews (David 2026-12-28)
In Icons, from 48 pt, a folder shows some of its files: standing in an open folder (default), as a grid of four, as one picture, or not at all (Settings > View, `folderPreviews`). Drawn and agreed from sketches: of four open folders he took the one with the files pushed down inside and the lowest front. macOS has no open folder icon, so Bamboo draws it (FolderPreview) with the shades sampled from the folder icon in use, which follows the highlight colour. Files are picked by FolderPeek: pictures and films, then documents, then music, by name, among the first 2000 entries. When there are folders inside as well, one small folder takes one of the places, so mixed content shows (David).
The big picture in Get Info and in the last column of Columns is the same preview (David).
Left plain: empty folders; folders with an icon, colour or symbol of their own and the system's Pictures, Documents and the like (Dolphin covers custom icons and users complain); SFTP, FTP and S3 servers and phones (there are no thumbnails of files on servers either); a share's own icon among the volumes; files that are only in a cloud; and, without Full Disk Access, the places macOS asks about, or it would ask once for each icon.
Measured on a folder of 3000 folders and 3000 files: listing takes the same time with and without previews, and the main thread is never held longer than about 40 ms while scrolling in either case. Only folders on screen are looked into.
Connected shares (SMB, NFS, AFP, WebDAV) show previews too. They were left plain at first, and to David on his NAS it looked broken, because the files beside the folders have thumbnails there. Two folders are looked into at a time, fewer than the four Quick Look slots, so the files always have room.
Idea for a later release, only if it turns out to be needed (David 2026-12-28): keep thumbnails of all folders on the disk, as is done for phones, mainly for servers and shares: compressed, with a size limit set in Settings, the longest unused go first, and a button that clears it.

### Four views and groups (David 2026-12-27)
With one view for all folders a tab keeps its own while it goes through folders, so two panes can show two views; a new tab or window starts with the last choice. Per-folder records stay saved while the setting is off. Recents always has its own order.
⌘1 Icons, ⌘2 Details, ⌘3 Columns, ⌘4 List. The four keys are handled in the window (DigitShortcuts.changeView) and only shown in the menu: a ticked item of the menu bar keeps its old action and its dimmed state until the menu is opened. A key that the Picture menu has too belongs to it only while a viewer is in front. The header and context menus ask for their symbols (macOS 27 hides them otherwise); the menu bar follows the system. Columns are Finder's: one column for each step of the path and a preview of the selected file at the end (hidden while the inspector is open). The tab's folder is the column that holds the selection, so Paste and New Folder act there; Finder acts in the selected folder instead. Recents, a tag and search results have no path, so they show Details. List is names only in several columns, filled downwards and scrolled sideways, for folders with many items.
Group By (kind, dates, size, tags) is remembered as the view is and works in Details and Icons. Keep Folders on Top holds inside each group; Kind and Size put the folders in a group of their own at the top. An item with several tags stands once, under the tag that comes first in the sidebar. Groups cannot be folded.
Select has All, None (⌥⌘A) and Invert. Get Info becomes Hide Info while the inspector is shown.

### Path as a stalk of bamboo (David 2026-12-28)
Settings > View > Path in the header chooses between **Arrows** (default: the look below, with the gaps between the arrows in the highlight colour), **Bamboo stalk** and **Dividing lines**. Arrows stay the default so that an update does not change what people have (David). All live in BambooStalk.swift; `PathLook` holds their sizes, so folding and hit areas follow the look. The space map's path uses the same choice.
Bamboo stalk: every folder is a piece of the stalk, 2 pt thinner between the joints, with a 1.5 pt ring at each joint. Pieces are tinted in the highlight colour, the current folder more strongly (David asked for more colour after the first, fainter version), and two small leaves close the stalk when the whole path fits. Picked from drawings as "2a": the full green stalk was too loud, and joints without the tint were too close to the plain dividing lines rejected below.
Dividing lines (David, the same day): plain names with a 1 pt vertical line, 14 pt high in the 32 pt bar, so it stays clear of the edges. No tint; the current folder is bold. The rejected version of 2026-12-05 had lines over the full height.

### Path bar look (David 2026-12-05)
"Glass cut into arrow pieces" (variant C of five drawn): every folder in the path is a lightly tinted piece shaped like an arrow, the 2 pt gap between two pieces is the separator, the current folder is tinted with the macOS folder colour (System Settings → Appearance → folder colour, read from AppleIconAppearanceTintColor), which every highlight in Bamboo uses. Every step shows its name, home too ("house david › Downloads"). Clicking the bar shows the full path (/Users/…) selected, ready to copy; right-click has Copy Path. Rejected after trying them in the app: a separate rounded box per folder (looked like loose chips), full-height ">" lines and glass seams between untinted segments (looked artificial). Not chosen from the drawings: Finder-style text with small chevrons, arrows made only by shade, Linux slashes with a chip, folder icons on every step.

### New features to choose from (David 2026-12-05)
David asked what else a file manager like this could use and wants all of the list below kept as candidates, plus his own idea of finding duplicates. Nothing is decided or scheduled yet. Already tracked elsewhere and not repeated here: search and thumbnails on servers, search filters and saved searches, folder compare and sync, SCP, the MCP server. Compared with ForkLift 4 (Multi-Rename with metadata, folder compare and sync, sync browsing) and Path Finder (Drop Stack, Size Browser, bookmarks, terminal).

Claude's suggestion for a start: batch rename, folder sizes, quick filter, command palette. Used daily and independent of the network code.

Duplicates (David's idea):
- Pick one or more folders, find files with the same content. Fast path: group by size, then hash the first and last 64 KB, then a full SHA-256 (CryptoKit) only for files still equal. Zero-length files and packages (.app, .photoslibrary) are skipped by default.
- Hard links (same device and inode) are one file, not duplicates.
- APFS clones share their blocks, so deleting one frees almost nothing. The SDK has ATTR_CMNEXT_CLONEID, ATTR_CMNEXT_CLONE_REFCNT and ATTR_CMNEXT_PRIVATESIZE for getattrlist (sys/attr.h, volumes with VOL_CAP_FMT_CLONE_MAPPING); the result would show what deleting really frees. To verify on a real volume before relying on it.
- Results as groups with the reclaimable size, an automatic choice of which copy stays (newest, oldest, the one in a chosen folder) that the user can change, then Move to Trash through the normal queue with Undo. Never a permanent delete.
- Network shares and phones work but are slow, since every byte is read over the network; the window says so and shows progress.

Duplicate images (David's idea, same day): pictures that look the same but are different files: a resized or recompressed copy, HEIC and its JPEG export, RAW plus JPEG, a screenshot taken twice, a burst. A second mode of the same window, because "looks the same" needs the user's judgement and byte equality does not.
- Vision on the Mac, no network and no model to ship: VNGenerateImageFeaturePrintRequest gives each picture a feature print, computeDistance compares two, smaller is more alike. The request revision is pinned, since prints of different revisions cannot be compared (reported on Apple's forums). Apple publishes no threshold, so one is to be measured on David's own pictures; the window gets a slider from "almost identical" to "similar".
- Pictures are decoded small (thumbnail size) for the print, so a folder of large RAWs stays fast. Prints are cached by path, size and modification date so a second run only does new pictures. Grouping: compare within buckets (same day from EXIF, or close aspect ratio) before a full comparison, which is quadratic.
- Each group is shown side by side with resolution, file size, format, EXIF date and camera. Bamboo suggests keeping the largest resolution, then the original format (RAW or HEIC over a JPEG export), then the oldest; the user can change it. Pairs marked "keep both" are remembered and not offered again (Photos cannot do that, users complain about it).
- The rest goes to the Trash through the queue, with Undo. Never a permanent delete.
- Not for the Photos library: the .photoslibrary package is skipped, Photos has its own Duplicates album and merges there keep albums right. Bamboo says so when the user picks Pictures.

Everyday work:
- Batch rename with a live preview: find and replace (also regex), numbering, date, change case, EXIF date for photos and tags for music. Undo as one step.
- Folder sizes in the list, calculated on request or by a toggle, in the background with a cache. A disk usage view (treemap or list), like Path Finder's Size Browser. attr.h mentions fast directory sizing on volumes with VOL_CAP_FMT_CLONE_MAPPING; to check.
- Quick filter: typing narrows the current folder only, unlike ⌘F which searches below it.
- Shelf (Path Finder's Drop Stack): collect files from several folders, then move, copy or drag them all at once.
- SHA-256 checksum in Get Info, and comparing two selected files.
- Time Machine versions of the selected file or folder, to restore an older one from Bamboo.

Power users:
- Command palette (⌘K): type the name of any action and run it.
- Shortcuts and Spotlight through App Intents: Bamboo's actions usable in the Shortcuts app.
- Own actions on the selection, such as running a script of the user's with the selected paths.
- Saved sets of tabs and panes (workspaces), and sync browsing in two panes (the second pane follows the first).
- Git status in repositories: modified and untracked files marked in the list.

Servers:
- S3 share link: copy a temporary presigned URL. Small, the SigV4 signing exists.
- Import servers from ~/.ssh/config, ssh-agent keys, jump hosts.
- Resume an interrupted transfer of a large file, and a speed limit.

Built-in image viewer (David 2026-12-06): built, see "Image viewer".

More ForkLift features (David 2026-12-06): after the inspector, look at what else ForkLift 4 does that Bamboo lacks and pick the next ones from that list.

Long-term (David 2026-12-06, "much later"): builds for Windows and Linux. Bamboo is SwiftUI and AppKit through and through, so this means a second codebase or a cross-platform rewrite of the UI; the file and network code (SFTP, FTP, S3 clients) is plain Swift and could be shared. Not planned yet.

## Inspector in the preview pane (built 2026-12-06)
David picked the layout from a ForkLift screenshot: the preview on top (240 pt), under it folding sections, each remembered folded or open (defaults key inspectorFolded).
- General: folder (one line, cut in the middle, whole path on hover; David found three wrapped lines ugly), size with exact bytes, dates, last opened, tags, extension, Hide extension and Hidden switches (Hidden is off for dot files).
- Get Info (BAM-49, David 2026-12-14): there is no Get Info window any more. ⌘I, File > Get Info and the context menu item open the preview pane; since 2026-12-27 the same command is Hide Info while the pane is shown and closes it. Named "Get Info" because Mac users look for it and Windows users for Properties; the panel stays the Inspector. Lost against the old window: several Get Info windows side by side. Checked before the window went: several items (MultiSelectionInfo shows count, total size with folders counted, common folder), a window too narrow (showing the pane raises the window's minimum width, MainView.detailMinWidth, so the window grows), Open With (now an inspector section, OpenWithControls) and Permissions (already there). With nothing selected the pane shows the current folder (as ⌘I did). "Where from" row (DownloadOrigin, Provenance.swift): kMDItemWhereFroms and com.apple.quarantine (app, time), read only, hidden without them; no button to remove the quarantine (David rejected it: one click would bypass Gatekeeper).
- Permissions (PermissionsEditor, shared with Get Info): read, write and execute grid, the same as a number to type (three digits, or four with setuid 4, setgid 2, sticky 1), owner read-only (changing it needs an administrator), group from the groups the user is in, Locked (uchg). macOS refuses a chmod on a locked file and the error shows under the grid. Since the 0.6.0 review: the mode is read with lstat and written with lchmod / lchown, so setuid, setgid and sticky survive a click in the grid, and a symlink's own mode changes, never the file it points to. The list shows those bits as ls does (s/S, t/T). Every change in the inspector (permissions, group, Locked, Hidden, Hide extension) is one Edit > Undo step (FileUndo.changed).
- Details by type (FileDetails.swift, read off the main thread, local files only): image EXIF/TIFF/GPS through ImageIO (camera, lens, taken, exposure, aperture, ISO, focal length with full-frame equivalent, flash, location as a link to Apple Maps, altitude), audio and video through AVFoundation (duration, size, frame rate, codecs, bit rates, sample rate and channels, title, artist, album), PDF through PDFKit (pages, title, author, creator, version, encrypted), apps from Info.plist (version, identifier, minimum macOS, architectures, copyright), text files up to 8 MB (lines, words, encoding, line endings).
- Server files show General and Permissions (chmod over SFTP/FTP); details would need a download first.
- Every result that arrives later (details, last opened, folder size, checksum, Time Machine versions) is checked against the file still selected: a slow file selected before must never show its data under the next one. The checksum keeps the file and algorithm it belongs to; Stop really stops the reading (offMain in Helpers.swift passes cancellation on; a plain `await Task.detached {}.value` does not).
- Checksum: an MD5 or SHA-1 match shows without green, with a note that it proves the file is not damaged but not that nobody changed it. Only regular files are read (a named pipe would block).
- Time Machine: versions are looked up under the backup folder named after the file's volume ("Macintosh HD - Data" for the startup disk) and only fall back to the other volume folders when a backup has none, so a file at the same path on another disk is not taken for this one. Restore has no time limit and a Stop button; a stopped or failed restore removes what it wrote. Restore as a copy and Replace are undoable (FileUndo.created, FileUndo.replaced). On a disk without a Trash, Replace keeps the file and leaves the old version as a copy. The Replace confirmation is not styled destructive (the user chose it, and it can be undone).
- "Show Older Versions" in the context menu of one local file or folder opens the preview pane on it, unfolds the Time Machine section and starts reading the versions at once (TimeMachineWork.wanted, taken by the section that shows that file).

## Image viewer (built 2026-12-06)

ImageViewer.swift. One window that steps through the pictures of a local folder in the order the tab shows them.

- Videos (BAM-51): the viewer steps through videos too. Duration, playability (a known codec) and the poster frame come from the decoder service (`mediaInfo`, `mediaPoster`), off the main thread; the app has no AVURLAsset or AVAssetImageGenerator, and test.sh greps for them. Only AVPlayer (AVKit; one player owned by the viewer model, muted until the person unmutes, paused on arrival) opens the file in the app, to play it. A container the service cannot read (MKV, AVI) shows a message and "Open in Default App". `.ts` is never taken for a video.
- Opening: double-click or Return on a picture, or File > Open in Image Viewer. Several pictures selected and opened together open one viewer that steps through them. Settings > General > "Picture viewer" chooses Bamboo Files (default), the system's default app, or any installed app that opens JPEG. A type given an app in Get Info > Open With ("Use … for All … Files") always opens in its default app, whatever Picture viewer says (`ownAppPictureTypes`, PictureOpener.swift; David 2026-12-29: the choice in Get Info was ignored). Get Info offers that button for the current default app too while Picture viewer bypasses it. Settings lists those types under Picture viewer, with Reset. Defaults changed in Finder do not count: Bamboo cannot tell them from the ones macOS came with. (It was "Open pictures in" + option, a sentence that only worked in English: Czech needs "ve výchozí aplikaci".)
- Window (David's feedback, in order): a normal window with its own header in the row of the window buttons, the same glass capsules and gaps as the browser header. Left: previous / next, then "3 / 7" and the name, which fills the room and is cut in the middle. Right, fixed order: zoom, rotate, move / trash, thumbnails / info. No dividing lines. The controls never cover the picture: info is a column on the right, thumbnails a row at the bottom.
- Background: the picture's own colours, a small copy blurred and darkened, the same in a window and in full screen (David: frosted glass showed an odd olive colour in full screen, where there is no desktop behind). Settings can turn it off for black.
- Header technique: an empty NSToolbar only gives the title bar the header's height; the header itself is SwiftUI content. A SwiftUI toolbar bridged into the window (sceneBridgingOptions) gave every button of a toolbar item the first button's tooltip and VoiceOver name, and its hover tinted the whole group. In full screen the empty toolbar is hidden, or it covers the header with a dark band. Backdrop views (AppKit) return nil from hitTest, or they take the clicks meant for the header. The hosting view sits in a plain container: as the content view it shrank the window to SwiftUI's idea of the content size.
- Keys: arrows, Space, Home, End step; ⌘+ ⌘− zoom, ⌘0 fit, ⌘1 actual size (one picture pixel per point, as Preview); ⌘R / ⌘L rotate; ⌘⌫ Trash; ⌘I info; F2 or Return renames; Esc ends a rename, else leaves full screen, else closes. Double-click toggles fit and actual size, a drag pans, pinch zooms. A two-finger sideways swipe steps when the picture is fitted sideways; three-finger swipes too.
- Picture menu (PictureCommands, from the 0.6.0 HIG review): every viewer command, dimmed unless a viewer is the key window (ViewerFocus). The ⌘ keys go from ViewerWindow.performKeyEquivalent to the Picture menu first, because the browser's items on the same keys (⌘I Get Info, ⌘⌫, ⌘L, ⌘R, ⌘1) come earlier in the menu bar and take a key even while dimmed. Asking the menu also gives the layout-adapted keys macOS shows: on a Czech keyboard Actual Size reads ⌘+ (the 1 key) and Zoom to Fit ⌘é. Keys without ⌘ are handled in keyDown and moveLeft/moveRight/cancelOperation, after the focused control, so with Full Keyboard Access Space presses a focused button. Gotcha: the Esc that ends a rename in the name field reaches the window afterwards too; leave() ignores an Esc within 0.3 s of a rename ending.
- Memory: pictures are decoded at most at the screen's pixel size; the full size (up to 16384 px) only when zoomed past the fitted size. Thumbnails sit in an NSCache (400). Rotate, move and file facts run off the main thread.
- Accessibility: thumbnails are buttons named after the file, the counter reads "Picture 3 of 7", the picture is labelled with its name, status messages are announced. The info column has its own dark background, white labels with Increase Contrast; Reduce Motion stops the strip scroll and backdrop fade animations.
- Rotate writes the new EXIF orientation into the file with CGImageDestinationCopyImageSource: JPEG, HEIC, PNG, TIFF, PSD keep their pixels byte for byte (tested; JPEG and HEIC keep their file size). GIF, WebP, RAW and others are not rotated (David: "nechceme obrázky převádět"), the buttons are off with the reason in the tooltip. The new file replaces the old one atomically, with every extended attribute copied over (quarantine and tags kept, tested). Before that the app checks, without decoding, that the original can be made again from the new file and at most 1 MB it keeps in memory (`OriginalPicture`, #124): run over 439 files that come with macOS and its apps, all of them came back exactly; a turn changes under 1 KB in a JPEG, some thousand bytes in a HEIC or TIFF, and up to 400 KB in a PSD or PNG with much XMP, which ImageIO writes anew (a PSD's layers stay). A file with more than 1 MB of such metadata is refused. For a picture under 1 MB the check shows nothing, any result would pass; only Undo brings such a one back, until Bamboo quits. Else the picture stays and the message says why; this is how a HEIC with a video stored behind the photo is refused, ImageIO drops that video. Undo puts the original together from the same bytes, byte for byte and without the service; a file changed since the turn is turned back instead. An atomic replace is a new inode, so a hard link to the picture keeps the old orientation: accepted. Undo and Redo of a rotation are registered on a static target, not the viewer model, so they work after the viewer is closed (the 0.6.0 review found the crash).
- Rename: a click on the name edits the name only; the extension stays and cannot be changed (no conversion). Return renames, Esc cancels.
- Trash, move (favourites or a chosen folder), rotate and rename register with the browser window's undo manager, so Edit > Undo works from the viewer.
- Not yet: server and phone folders (local only), saving other formats rotated.
- The strip follows Edit > Undo and Redo of trash, move and rename (BAM-152): `FileUndo` posts `.filesMovedByUndo` with the steps it really moved, and the viewer's `ViewerList` (ViewerList.swift) keeps every picture it was opened with in the tab's order, so a picture that comes back is in its old place, a Redo takes it out again, a rename back restores the old name. The picture on screen stays selected. Only the reported moves are looked at; the folder is not read again, so a share costs nothing.

## Sandboxed decoder service (proposal, BAM-8, 2026-12-11)

Design only; no code yet. It waits for David's go (at 0.6.0 he said: fix everything except the decoder).

### Problem
Since 0.6.0 Bamboo itself parses pictures (ImageIO in ImageViewer, FileDetails, BatchRename), PDFs (PDFKit in FileDetails) and audio and video (AVFoundation in FileDetails) on every selection. Bamboo has Full Disk Access and no sandbox, so a parser bug triggered by a file from a server, a downloaded archive or a phone runs with everything the user has. Until 0.5.4 only Quick Look did this, in its own sandbox. The size limits already added make memory exhaustion harder, not a codec exploit.

### What goes into the service
One helper, `Bamboo Decoder.xpc` (in Contents/XPCServices of the app; App Sandbox, no network, hardened runtime, no other entitlement). It does the parsing of untrusted bytes by large, historically buggy codecs:
- Images: type and size check, properties (EXIF, TIFF, GPS, orientation), decoding to a bitmap at a requested pixel size (CGImageSourceCreateThumbnailAtIndex) for the viewer, its strip, batch rename dates and the inspector.
- PDF: page count, document attributes, first-page render for the preview.
- Audio and video: AVURLAsset facts (duration, tracks, codecs, tags) and a poster frame.
- Rotate (CGImageDestinationCopyImageSource) parses and writes, so it goes in too: the service gets a read handle and a write handle to a temporary file; the app keeps the atomic replace, the xattr copy and Undo. Every try of a call that writes (rotate, convert) has a temporary file of its own, without a name, and the app copies from it: a request whose connection was dropped still runs to its end in the service, and it wrote into the picture that had taken the file's place (#129).

Stays out:
- Icon-view thumbnails and the space-bar preview: QLThumbnailGenerator and QLPreviewPanel already decode in Quick Look's own sandbox; Bamboo receives a finished image.
- App bundle details: Info.plist is a small plist read with PropertyListSerialization and a size cap, in the app; the architectures come from a few bytes of Mach-O header, bounds-checked.
- Text statistics and checksums: plain bytes, no parser.

### How data is passed
- NSXPCConnection with a small @objc protocol; the service is private to the bundle and the app is its only client.
- The sandbox cannot open the user's files, so the app opens the file read-only (regular file, no pipe, size cap, as now) and sends an NSFileHandle, which travels as a file descriptor. The service never gets a path it could open, cannot be told to read another file, and Bamboo's Full Disk Access is not lent to it. A path may be sent for display only.
- Results are plain values: a property dictionary of property-list types (the app caps key count and string length on receipt) and bitmaps. A bitmap is an IOSurface (NSXPCConnection carries it securely); the app wraps it in a CGImage without a copy. No encoded image comes back, so the app never runs a decoder on the service's output. The pixel format is fixed (BGRA 8 bit, sRGB): the service converts wide-gamut and 16-bit sources. At most 16384 px a side as today (largestDecode), enforced in the service and checked again in the app.
- Every request has an id and a time limit (images 10 s, PDF and media 15 s) and can be cancelled.
- If the service crashes, hangs or is killed, launchd starts it again on the next call. The app shows the file with its icon and "Preview unavailable", as for a damaged file, and is never taken down. That is the point.
- Memory: the service runs with a limit (RLIMIT_AS about 2 GB), so a decompression bomb ends the service, not the app.

### Preview speed
Cost per request: one XPC round trip (about 0.1 to 0.3 ms expected), one fd pass, one IOSurface hand-over. Decoding dominates, as now.
- The app keeps one connection, so the service stays warm; a cold start (about 30 to 80 ms expected) is paid once.
- The service decodes several files at once (a queue of up to 4, bounded by the active cores). A bad file holds only its own slot until its time limit. If it kills the process, the other requests in flight at that moment are repeated once, then reported failed.
- The viewer's prefetch of neighbours is as today, asking the service. The NSCache (400 thumbnails) stays in the app, so a cache hit never crosses the boundary.
- To measure before accepting: a folder of 1000 JPEGs of 12 MP (scroll the strip), a 200 MB TIFF, a 300-page PDF and a 4K video, through the service against today's. Accept if time to first picture is within 15 % and the app's memory peak drops. The numbers above are estimates, not measurements.

### Build and signing
Bamboo is built with swiftc (scripts/build.sh), not Xcode, and signed ad hoc. An XPC service is a small bundle (Contents/MacOS/executable, Info.plist with CFBundlePackageType XPC! and an identifier under cz.red-panda.bamboo). build.sh would compile it with swiftc, fill the plist, and sign it ad hoc with --options runtime and an entitlements file holding com.apple.security.app-sandbox, before the app is signed (the same order as the phone agent). launchd finds a service by its bundle, so no Developer ID should be needed. Open point, to be proved first: that a sandboxed, ad-hoc signed service starts under an ad-hoc signed app on macOS 26, also after the app is moved, quarantined (App Translocation) or updated by Sparkle. The connection checks the peer with a code requirement (identifier only until there is a real signature).

### Stages
1. Spike: an empty service; a call with an fd, an IOSurface back, a crash and restart; build.sh integration; the round trip measured. Nothing else is built until this works.
2. Images (viewer, strip, batch rename, inspector EXIF) and rotate.
3. PDF and media details and poster frames.
4. Remove the direct ImageIO, PDFKit and AVFoundation calls from the app; test.sh fails if one appears outside the service (a grep).
Each stage is a normal commit with unit tests: a corrupt, a truncated and an oversized file of every type through the service must give an error and leave the app running.

### Stage 1 result (2026-12-11, David approved the spike)
Built: app/DecoderService (main.swift, DecoderProtocol.swift, Info.plist, Decoder.entitlements), scripts/build-decoder.sh (compile, plist, ad-hoc sign with hardened runtime and App Sandbox), and a call from build.sh that puts "Bamboo Decoder.xpc" into Contents/XPCServices before the app is signed. The service has four calls: hello (pid, and whether its sandbox refuses to open a path), readHead (reads through a passed fd), makeSurface (an IOSurface back), crash. `scripts/decoder-spike.sh [--copy]` builds a throwaway ad-hoc app that makes the calls and prints the timings.
- Checked here: the full build passes; the .xpc is signed ad hoc with flags adhoc,runtime and the entitlement com.apple.security.app-sandbox; `codesign --verify --deep --strict` of the app passes.
- Measured (2026-12-11, by `spravce` outside the waker's sandbox, on David's Mac, macOS 26, arm64, commit 754fd99). The waker's own run had failed on the launchd lookup (error 159); that was its sandbox, not the signature.

| Question | Result |
|---|---|
| Sandboxed ad-hoc service starts under an ad-hoc app | yes |
| Cold start + first call | 92 ms (72 ms from a copy) |
| Sandbox refuses to open a file by path | yes |
| Round trip, plain / with fd (mean of 5000) | 0.034 ms / 0.041 ms; the fd arrives intact |
| IOSurface 256x256 / 1024x1024 / 4000x3000 back | 0.07 ms / 0.24 ms / 2.7 ms |
| Crash: interruption handler called once, next call works with a new pid | yes, 15 to 34 ms including the restart |
| Same after the app is copied (`--copy`) | yes |
| Quarantined app run in place | yes (`scripts/decoder-quarantine.sh`, run by `spravce`, commit e99344f) |
| App Translocation | not testable: Gatekeeper rejects the whole ad-hoc, un-notarized quarantined app (`spctl -a -vv`: rejected) before the service is reached; the same holds for Bamboo itself (first launch of a downloaded DMG needs "Open Anyway" or `xattr -d`, after which no quarantine applies) |
| Sparkle-style replace (new build, new cdhash, quarantine kept) | yes, the service still starts after the replace |

Conclusion of the quarantine check: the service adds no obstacle that Bamboo does not already have. Translocation would matter only with a notarized build, and then it applies to the app and its bundled service alike.

The round trip is well below the estimates in "Preview speed" (0.1 to 0.3 ms); the cold start is a little above (30 to 80 ms), paid once. Decoding of real files is still unmeasured.

### What this does not give
- The system itself decodes in the app when it draws a file icon or an NSImage in a cell; those paths stay.
- The app is still not sandboxed, and the askpass question stays (see Security). The service lowers the damage of a parser bug; it does not prevent the bug.
- A server file is parsed only after it is downloaded to the cache, as now.

### Rejected
- **Sandboxing the whole app.** Bamboo browses everything, mounts shares and runs ssh, 7-Zip and terminals; the entitlements would make it another app.
- **Quick Look for everything.** It gives no metadata (EXIF, codecs) and no control of size, pixel format or time limit, and the viewer needs the pixels.
- **A helper started with Process and a pipe (like the phone agent), sandboxed with sandbox_init.** The API is deprecated, and there is no launchd restart, no peer check, no fd or IOSurface passing as simple as XPC's.
- **Sending the file's bytes over XPC.** Doubles the memory for a 200 MB file and reads what the decoder may not need. An fd lets the service read only what it asks for.
- **A path plus a security-scoped bookmark or a temporary-exception entitlement.** More moving parts and a wider sandbox; a passed fd is the least that works.
- **Sending an encoded PNG back.** The app would run a decoder on the service's output, which brings the problem back. A fixed-format IOSurface needs none.
- **A memory-safe decoder written for the app.** A new codec for every format (HEIC, RAW, PDF, video) is years of work; the system's decoders are the ones users expect.
- **Limits only.** Done already; they stop memory exhaustion, not a codec bug.

## 7-Zip in a sandbox (proposal, BAM-29, 2026-12-12)

Design only; no code yet. It waits for David's go. Same line as the decoder service (BAM-8): the sandbox, not TCC, does the restricting, because an XPC service counts as part of the app for Full Disk Access.

### Problem
7zz is started with Process from the app, so it inherits Full Disk Access. An archive that exploits a 7zz bug (or a link or `../` entry that 7zz does not stop) reads or writes anything the user can. Reading an archive is the dangerous part: 7zz parses hostile bytes in C++.

### Where 7zz runs today
All in JobWorker.swift and Archives.swift, always as a child of the app:
1. Extract (`x`) of 7z, rar and `.001` sets, and of encrypted zip/jar (extractWith7Zip). Output goes to a hidden folder in the destination, then the app moves it into place.
2. Encryption check (`l -slt`, SevenZip.isEncrypted): runs before every such extract; it parses the archive too.
3. Passwords: the same extract with the password on stdin; "wrong password" on stderr makes the app ask again.
4. Compress (`a`): 7z, and ZIP/7z with a password or splitting. Reads the user's chosen files, writes the archive next to them.
There is no 7zz listing for browsing or previews. ditto and tar (system tools) are not part of this task.

### Design: a second XPC service, `Bamboo Archiver.xpc`
Own bundle in Contents/XPCServices, App Sandbox, no network, hardened runtime, built and signed like the decoder (the build-decoder.sh pattern). The 7zz binary sits inside this bundle and the service starts it as a child; the child inherits the sandbox (needs `com.apple.security.inherit` on 7zz; to be proved in the spike).
Why not the Decoder service: it has a 2 GB memory limit and short time limits; 7-Zip needs more memory and minutes of run time, and a crash of one must not take down the other's requests.

Calls (private to the bundle, peer checked like the decoder):
- `open(archiveFD, siblings, name)` gives a session id.
- `isEncrypted(session)`, `extract(session, password?)` giving ok / needs password / wrong password / failed(text), `cancel(session)`, `close(session)`.
The check and the extract share one hand-over of the archive, and a password retry does not hand it over again.

### How the archive and the destination get in
- Archive: the app opens it read-only (regular file, as for the decoder) and sends the file descriptor. The service never gets a path to open. 7zz needs a name and a seekable file; the spike decides between (a) `/dev/fd/N` through a symlink named like the archive inside the session folder (no copy, best), and (b) an APFS clone (`clonefile`) of the archive into the service's temporary folder, falling back to a copy when a clone is impossible (other volume). Split sets (`.001`, `.002`…) need all parts in one folder, so they take (b).
- Destination: the sandbox cannot write to the user's folder, so 7zz extracts into the service's own temporary folder (its container). When it reports done, the app, not the service, moves the result to the destination: the same step as today (a single item as it is, several into a folder named after the archive, unique name, quarantine copied from the archive, `__MACOSX` and `.DS_Store` dropped). The app treats the tree as untrusted: it moves top-level items only, never follows or reads links, and caps the item count.
- The service deletes its session folder on close, on cancel and at start-up (leftovers of a crash).
- Password: sent over the private XPC connection and given to 7zz on stdin as now; the Keychain stays in the app.
- Cancel: the app calls `cancel`; the service kills 7zz and its process group. If the app dies, the service is invalidated and does the same.
- Disk: before extracting, the app reads the total size from the listing and checks the free space of the temporary folder; the service also stops 7zz when the volume falls below a floor (a bomb must not fill the disk).

### What gets worse
- Extra move: today the result is created next to the destination, so the final move is a rename. Now it is built in the container (home volume); to another volume (external disk, share) the finished files are copied, not renamed. That is slower and needs free space on the home volume for the whole unpacked archive. On the same volume the move is a rename or an APFS clone: no change.
- Split sets, and archives where a clone is impossible, are copied once more before unpacking.
- Start: about 90 ms the first time (measured for the decoder), then about 0.04 ms per call; negligible against unpacking.
- Archives on servers: they are already downloaded to the local cache before opening, so nothing changes; an archive on a mounted share is read through the fd as before.
- Big archives: 7zz may need several GB for a big 7z dictionary, so the service has no small memory limit; only cancel and the disk floor above. A bomb can still use memory and disk for a while, but cannot read or write outside the container.

### Built (2026-12-12, David approved; compress stays outside the sandbox)
- Service: `app/ArchiverService` (protocol, main.swift, entitlements), client `app/Sources/ArchiverClient.swift`, used by `JobWorker.extract`. `scripts/build-archiver.sh` builds it with its own 7zz; `sign.sh` signs 7zz (app-sandbox + inherit) first, then the service.
- **Spike decision: always clone.** `/dev/fd` was dropped without a trial: every `open` of `/dev/fd/N` shares one file offset, so a 7zz that opens the archive twice would read garbage, and `Process` does not hand a descriptor to the child. The service uses `fclonefileat` on the received descriptor (APFS: no data copy) and falls back to a plain copy. Not yet run on a Mac: `scripts/archiver-tests.sh` (needs launchd).
- The app moves the service's output folder to its hidden folder in the destination (rename on the same volume, copy across volumes) and goes on as before.
- Not done: item-count cap on the moved result (only top-level items are moved, links are never followed).

### Compress (David: stays outside the sandbox)
Compressing reads hand-picked files from anywhere, which a sandbox cannot see. No hostile bytes are parsed there; 7zz only compresses what the user chose. Proposal: **compress stays as it is** (a child of the app) in this task, and only reading archives moves to the sandbox. Sandboxing it too means cloning every source into the container first (a copy on other volumes, double disk use) for little gain. The same service can do it later.

### Stages
1. Spike (half a day): 7zz inside the sandboxed service starts under an ad-hoc signature with the inherit entitlement; opens the archive through the fd or symlink; writes only in the container; a link, a `../` entry or an absolute path cannot leave it; a read of `~/.ssh` fails.
2. Service, client, extract, encryption check, passwords, cancel; build.sh integration; the app's move-out step with its checks.
3. Tests: archives with a symlink to a file outside, `../evil`, an absolute path and a hard link; zip, 7z, rar, tar.gz, encrypted 7z (names hidden) and zip, wrong password then the right one, a split set, cancel, killing the service in the middle. Pass: nothing outside the container is read or written, and normal archives extract as before.
4. Only after David's answer: compress.
Estimate: 500 to 700 lines of Swift (service, client, move-out), a build script and tests; 3 to 4 working days with the spike.

### Rejected
- **Dropping Full Disk Access from the app.** Bamboo browses everything; that is the product.
- **Sandboxing the whole app.** See the decoder section.
- **sandbox_init or sandbox-exec on a child started with Process.** Deprecated; no launchd restart, no peer check, no fd passing.
- **Letting the service write straight into the destination** (a sandbox extension or a temporary-exception path). Needs private API or a wide exception, and one bad archive could damage the whole destination folder. A temporary folder plus a move by the app is the least that works.
- **Archive bytes through a pipe (`-si`).** Works only for streaming formats; 7z, rar and zip need to seek.
- **Replacing 7zz with bsdtar/libarchive.** No 7z encryption, only part of RAR 5, and it is memory-unsafe C as well.
- **A memory-safe extractor.** 7z, RAR (unRAR licence) and AES: years of work.
- **Running 7zz inside the Decoder service.** Different limits, see above.

## Batch rename (built 2026-12-06)

BatchRename.swift. A sheet over the browser window for the selected items of one local folder.

- Opening: File > Rename (F2) is one item, as in Finder: "Rename" with one item (in place), "Rename 3 Items…" with several (the sheet). The context menu has the same. ⇧F2 in the file list opens the sheet for one item too. Not in Recents, tags or search results: the items come from many folders and the name checks need one.
- Steps applied in order, any number of them: find and replace (match case, regular expression with $1), number (start, step, digits, before / after / instead of the name, separator), date (taken from EXIF, else modified; modified; created; four fixed formats with dots for the time, since a colon shows as "/" in Finder), letter case, add text at the start or end.
- The extension is left alone unless "Change extensions too" is on, and that is off again every time the sheet opens (David: the viewer's rename keeps the extension too; renaming does not convert a file).
- Numbering follows the tab's current sort order.
- The preview marks the part of each name that changes in the theme colour. Empty names, "/" or ":", names over 255 bytes, two items getting one name, names already in the folder and a new leading dot (it hides the item) are red and keep Rename off; the reason is written on the row and read by VoiceOver. Names are compared without regard to case. Rename also waits until the dates taken are read when a date step uses them.
- Steps can be moved up and down (they run from the top). The sheet can be resized. A number past Int's range leaves the name unchanged.
- One Edit > Undo step. BatchMove renames in the order in which the names come free, so a shift by one needs no temporary name; a circle (a→b, b→a) and a change of case put one item at a time under a hidden name. That item is noted in Application Support/<bundle id>/Parked Items first, and the next start gives it its name back after a crash (#104; before, every item got a temporary name first). Quitting waits for a rename at work. an item whose target is taken by something outside the batch keeps its old name, and if that is gone too it gets "name 2" and an alert lists it. No item may stay under the hidden temporary name (the 0.6.0 review found that path).
- The last steps are kept in UserDefaults (batchRenameSteps).
- Not yet: servers and phones.

## Drag selection (David 2026-12-06)

- List: as in Finder, a drag that starts on an item's icon or name drags files; from anywhere else in the row, or from empty space, it selects rows (BambooTableView.pressOnItem; pasteboardWriterForRow returns nil otherwise).
- Icons: a drag from empty space draws a rectangle in the theme colour and selects the icons it touches; ⇧ adds to the selection, ⌘ toggles. Icon frames come from onGeometryChange into IconDragger.frames. Held at the top or bottom edge, the view scrolls (a 16 ms timer, faster further past the edge; ScrollPosition + onScrollGeometryChange) and the rectangle grows with it.
- Hover in the icon view uses the same shapes as the selection (a box round the icon, a pill round the name), only fainter. Before, hover washed the whole cell, which David found inconsistent.

## Edit menu: Select All, Copy, Cut, Paste (fixed 2026-12-06)

- The list view is an NSTableView and gets copy:, cut:, paste: and selectAll: through the responder chain (BambooTableView).
- The icon view used SwiftUI's onCommand(selectAll:), onCopyCommand, onCutCommand and onPasteCommand on a focusable ScrollView. The view had focus (arrow keys worked) but the Edit menu items stayed dimmed, so ⌘A/⌘C/⌘X/⌘V did nothing there. Apple's forums report the same for onCopyCommand.
- Tried and dropped: an NSResponder inserted after the window (window.nextResponder). SwiftUI resets the window's nextResponder, so it never stayed in the chain.
- Now: AppDelegate implements the four actions plus validateMenuItem (EditResponder.swift) and acts on the active tab of the key browser window (NavigationGestures.windowModel). The app delegate is the end of the chain, so text fields (rename, path bar, search) and the table still handle the keys first.

## File menu follows the selection (fixed 2026-12-06)

- Bug since 0.1.0: the File menu kept the state of an earlier selection (Open, Quick Look, Move to Trash enabled with nothing selected, or dimmed with files selected). Menu content built from nested @ObservedObject views (the old ActiveTab helper) is not reliably rebuilt when the object changes.
- Now MainView's WindowTitle publishes `MenuState` (active tab, folder, selection, view mode, item count) as a focused scene value. A focused value change always rebuilds BambooCommands, and FileCommands / ViewCommands take the state as an input, so their content is rebuilt with it.

## Tooltips (2026-12-06)

- macOS shows tooltips after 1.5 s by default. Bamboo registers NSInitialToolTipDelay = 500 ms for itself (Main.main, registered defaults, so `defaults write` still wins). Measured in the content area: under 0.7 s.
- Header buttons sit in the toolbar. Automated mouse moves give them neither hover nor tooltips, so their delay could not be measured by Claude; David checks by hand.

## Finder parity and visual fixes (2026-12-06)

- Shortcuts: see the Keyboard line under Stage 1. ⌘D used to add to Favourites and ⇧⌘D duplicated, the reverse of Finder.
- New Folder with Selection (⌃⌘N): folder "New Folder With Items" beside the items, items moved in, one undo step (an undo group: the moves back, then the folder to the Trash).
- Eject (⌘E, File menu): the selected disks, else the disk the folder is on; only ejectable, network or phone volumes.
- Type-select in the icon view: keys typed within a second build a name prefix (case and accent blind), the first match is selected and scrolled to. The list had it from NSTableView.
- Open With and Tags in the File menu: a submenu ignores .disabled in the menu bar, so without a valid selection they are plain dimmed items.
- Path bar in a narrow pane: when even the folded row does not fit, the first step folds into "…" too ("… › pics"); before, the row scrolled and both ends were cut. 12 pt kept after the last arrow so it clears the capsule's round end. A path of one step (the home folder, a cloud drive) never folds: before this check it showed an empty "…" piece with the folder's notch cut into it. In light mode the pieces are 11 % black (17 % on hover) instead of 6 %: on light toolbar glass the 2 pt gap between pieces could hardly be seen. Dark mode keeps 6 %.
- Picture viewer header: the name capsule is as wide as the name, a long name is cut in the middle. In a narrow window the capsules fold into a ≡ menu at the right (rotate first, then move and trash, then thumbnails and info, then zoom), worked out by arithmetic over the slot widths, never by measuring variants. Before, the header ran over the window buttons.
- Picture viewer layout: the info column has no box of its own (David: the dark column looked like a foreign frame) and the thumbnails run the full width under the picture and the info. The backdrop is dimmed by 45 % black (was 35 %) and labels are 78 % white, so text stays readable over a pure white picture (checked with a 2400 px white PNG).
- Picture viewer header: a double click on an empty spot does what the title bar does (the global default AppleActionOnDoubleClick: Fill via AppKit's private _zoomFill: when present, Zoom, Minimize, None; missing = Zoom, as Zed reads it), a second double click puts the window back to its earlier frame (kept by Bamboo: AppKit's zoom: called from here did not shrink it back), a drag moves the window (TitleBarClicks in HeaderBar.swift).
- Browser header and the toolbar's » menu: the header is one toolbar item whose width comes from a measured width one frame late. When the window got smaller (an unzoom, or a jump to the minimum size), AppKit laid the toolbar out with the old, wider item, moved it into the » menu and did not bring it back once the width was right; in an unzoom animation it went in and out several times. MainView now lays the toolbar view out again (ToolbarRelayout) after a width change, only when the header item is not among the visible items: a relayout on every live-resize step made the header flicker. A flexible frame (min 300, ideal = max = header width) did not help: SwiftUI reports min = max = the fitting width to the toolbar item.
- While the window shrinks, the header leaves 1.5 steps of room (shrinkLead in MainView, gone 0.15 s after the size settles); with that the header no longer flickers during an unzoom (David checked). The header's toolbar item got the first button's tooltip from SwiftUI, so "Back" showed anywhere over the header; ToolbarRelayout clears the item's tooltip.
- Picture viewer backdrop: the 96 px thumbnail is blurred once with Core Image and only scaled while the window resizes. A live SwiftUI blur of radius 80 over the whole window made resizing jerky.
- List columns: a column narrower than it can be read (dates 112, size 62, kind 72, permissions 96) is hidden, rightmost first, once Name is at its minimum, and comes back when Name would keep 140 pt. A column left narrower than wanted takes width back from Name; one wider than wanted gives the extra to Name. Kind and dates truncate at the end ("JPEG im…"), names in the middle.
- Tabs look like pages (David 2026-12-06): a darker band behind the inactive tabs with a hairline along its bottom; both are cut away under the active tab, which has no fill, so it is the top of the page of files below. With two panes both show their tab strip as soon as one of them has a second tab, so the files start at the same height; with one tab each there is no strip (David 2026-12-28; before, two panes always showed it).
- Checked in the demo copy, dark and light (light forced for the demo only with NSRequiresAquaSystemAppearance): Connect sheet, Get Info, Batch Rename sheet, minimum window size. No other glitches found.

## What 0.1.0 has (2026-12-05)

Built and tried on David's Mac: sidebar (favourites with defaults, rename, reorder, drop to add; disks with eject; servers incl. shares mounted by Finder), tabs, two panes, editable path bar (also takes smb://, nfs://, https:// addresses), details view (sortable columns, rename with F2, type to select), icons view with Quick Look thumbnails, preview pane, Quick Look on Space, swipe and mouse back/forward, copy/move queue with progress, pause, cancel and conflict dialog, Trash with a fallback for shares without one, clipboard copy/cut/paste, Compress to ZIP, Connect dialog for SMB/NFS/WebDAV with Keychain passwords and auto-reconnect (launch, wake, network change, every 60 s).

Checked by Claude on 2026-12-05: browsing the NAS share, typing a path, icons with thumbnails, two panes, preview pane, the connect dialog, an 800 MB copy to another volume (byte-identical), a folder copy (identical), the conflict dialog (Keep Both). Not checked yet: mounting a server from Bamboo (needs David's password), reconnect after sleep, swipe gestures, WebDAV, NFS.

Added the same day after 0.1.0: Trash, Recents, Tags, Network section, sorting menu and extra date columns, Linux-style path bar, bigger sidebar icons. Checked: Trash message without Full Disk Access, Recents (36 files, sorted by last opened), Network shows the NAS.

Not in 0.1.0: the list and columns views, search (name search built since), archives beyond Compress to ZIP, SFTP and S3, Get Info, Sparkle updates, the final icon (0.1.0 uses draft 1; draft 3A chosen since).

### Columns in the details view (David 2026-12-05)
View → Show Columns (also in the View button and on a right-click on the headers) picks the columns, one setting for all panes and windows. Besides the dates, size and kind there are Permissions (as `ls -l` prints them, e.g. drwxr-xr-x), Owner and Group. Name gives up width when a column is turned on. Two panes always start at equal widths; the divider can be dragged and a double-click centres it.

### Icon size: pinch, ⌘+ and ⌘− (David 2026-12-05)
One icon size for the details list (16 to 64 pt) and one for the icons grid (32 to 256 pt), shared by all windows. A pinch on the trackpad changes the view under the active tab smoothly; ⌘+ and ⌘− step through fixed sizes; Settings has sliders. From 32 pt the list shows Quick Look thumbnails like Finder. Thumbnails are made in four sizes (32, 64, 128, 256) so zooming does not ask Quick Look at every step.

### Renaming in the sidebar (David 2026-12-05)
Right-click > Rename turns a Favourites or Remote row into a text field (Return saves, Esc cancels). It changes only the name in the sidebar, never the folder or the server. Servers found on the network and shares mounted by another app keep their sidebar names in a separate list (SidebarNames); an empty name brings the original back.

### Settings window (David 2026-12-05)
Bamboo > Settings… (⌘,) with three tabs. General: the view new folders open in, hidden files, the two icon sizes. Sidebar: show or hide Favourites, Recents, This Mac, Remote and Tags. Header: the extra buttons of the one-pane header and their order (see "Header, View button and menus"). Rejected: a full NSToolbar customisation sheet, because Bamboo draws its own header (see the address bar decision) and the system sheet would not know its buttons.

### App icon (David 2026-12-29)
Chosen: a flat folder cut into three bamboo stalks, white on green #1E7B4A, in dark mode green #4FBF6B on black #161616, with a light green sprout #A8E063 on the tab. It is a pair with the icon of Bamboo Pictures: the same outline, gaps and sprout; that one has a large photo and shades of orange, so the two are not mistaken for each other. app/AppIcon.icon has a fill and two layers (drawing, sprout), without glass and shadow. In the clear and tinted styles macOS colours everything itself, the background too; an app cannot keep its own background there (tried with ictool).

### First app icon (David 2026-12-05, replaced 2026-12-29)
Chosen: draft 3A, a folder made only of vertical bamboo stalks (darker green) with a sprout on the tab, on a light green background (dark green in dark mode). Built as an Icon Composer document app/AppIcon.icon with a fill and two layers (folder, sprout), compiled by actool like Droidmount's icon; macOS 26 draws light, dark, clear and tinted versions from it. The first icon was a flat picture with its own cream rounded square, which macOS 26 put on a white plate. Rejected on the way (icon-drafts/round2 to round5): two panes split by a stalk, a plain folder with a big leaf, a diagonal stalk on orange, a grid of stalk cross-sections, the old folder with horizontal stalks turned vertical, and folders with light front stalks in front of the bamboo back (they read as a fence).

### Name (David 2026-12-05)
The app is called Bamboo Files (menu bar, Dock, Finder, "build/Bamboo Files.app"). Bamboo stays as the short name in text and inside: the project folder, the executable, the bundle id cz.red-panda.bamboo and its settings and Keychain entries, so nothing saved is lost.

## Open questions

- Should the mount keeper also run when Bamboo is closed (menu bar item or login item)?
- Which icon variant (1 mat, 2 stalks, 3 smooth), and what to change on it?
- Should Bamboo be able to replace Finder as the default folder handler (opening folders from other apps in Bamboo)?

### Animated pictures (David 2026-12-11)
- `decodeAnimation` returns every picture of a file ImageIO reports with several pictures and a delay (GIF always; animated PNG, WebP, HEICS take the same path). Limits, checked before decoding: 1000 pictures, 256 Mpixel in all (1 GB BGRA). Over a limit the viewer keeps the first picture. Each picture is one IOSurface in one reply, scaled to the screen size like the still. The strip and the inspector use the first picture only. With Reduce Motion on, the viewer shows the still.
- The service exits when one request has run for 90 s (Watchdog); launchd starts it clean. Stuck threads from ended connections cannot pile up. `stall` exists only in the test build (-D DECODER_TESTING).

### PDF and media through the service (BAM-8 stage 3, BAM-25)
- Four calls: `pdfInfo` (pages, version, encrypted, title, author, creator), `pdfPage` (first page on white, CropBox, at most `maxPixels` and 16384 a side, BGRA sRGB IOSurface), `mediaInfo` (duration, first video track: size, fps, codec, rate; first audio track: codec, rate, sample rate, channels; title, artist, album) and `mediaPoster` (one upright frame of the first video track, at 1 s or the middle of a shorter clip). Replies are plain property lists (strings cut to 1000 characters) or surfaces, as for pictures. The app formats the values; `FileDetails` no longer imports PDFKit or AVFoundation and parses nothing.
- Same rules as pictures: the file is a descriptor of a regular file of at most 2 GB, mapped read-only in the service; every call has a 15 s timeout in the app (the service gives up media after 12 s) and the 90 s watchdog covers the rest; a bad file gives nil.
- PDFKit: `PDFDocument(data:)` on the mapped bytes, no path needed. Checked unsandboxed: works.
- AVFoundation wants a URL, and the service has none. The service gives `AVURLAsset` a made-up `bamboo-fd://file.<ext>` URL and answers its `AVAssetResourceLoaderDelegate` requests from the mapped bytes. Found by trying: the MIME type must be given (`AVURLAssetOverrideMIMETypeKey`, taken from the UTI the app passes as `typeHint`), or AVFoundation answers "format not supported" (-12847); with it, an m4a and a 69 MB QuickTime movie gave duration, tracks and codecs in about 40 ms (unsandboxed).
- Open, to be proved on the Mac outside the waker's sandbox (`scripts/decoder-media.sh`): that the frame decode (`AVAssetImageGenerator`, VideoToolbox) works inside the service's App Sandbox, and that the resource-loader route works there too. In the waker's run the frame decode failed for any video, also without the service (-12911), so that was its environment. If the sandbox refuses the poster, it stays off and only the facts are read; nothing falls back to parsing in the app.

### Spring-loaded folders (BAM-45)

A drag held about 0.9 s over a folder in the list or the icon grid opens it, as in Finder (SpringLoad.swift). The timer restarts when the drag moves to another folder and stops on drop; when it fires, the folder opens only if the left button is still down and the pointer is still over that folder. Not done: the sidebar and path bar, the Finder setting to turn it off or change the delay, and the Space key to open at once. The timer runs in the common run-loop modes (a drag session is not in the default one). Typechecked only; not tried by hand with a real drag.

### Development builds with an id of their own (BAM-97)
A build from scripts/build.sh had the installed app's bundle id, so a test copy read and wrote David's settings, and removing a server there removed it (and its Keychain password) in his Bamboo too. `build.sh --dev` now makes "build/Bamboo Files Dev.app" with the id cz.red-panda.bamboo.dev. It is an explicit choice, not the default, because a plain build must stay the release (cz.red-panda.bamboo: Sparkle updates, saved data, Keychain). Everything that hung on the id follows it: UserDefaults, the Keychain services (<id>.server, <id>.archive), the cache folders, the XPC services (<id>.decoder, <id>.archiver, named in their Info.plists and in the signing requirements by build.sh and sign.sh), the phone agent (<id>.phones) with its LaunchAgent label, and the drag type. The Swift code takes the id from AppIdentity (the running bundle's); the release id itself is app/bundle-id.txt. A development build has no feed and no update key (Updater is off), and Settings does not offer NSFileViewer, which is one setting for the whole Mac. Release safety: `build.sh --dev --dmg` stops, build.sh --dmg and make-dmg.sh stop when the app's id is not the release id, and a dev app is another file, so the release workflow cannot pick it up. scripts/test.sh checks that no id is spelled out in the Swift sources and that the scripts refuse. Limit: a development build has no Full Disk Access of its own until it is granted in System Settings, and the Keychain asks once for its own items.
