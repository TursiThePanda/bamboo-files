# The inspector

⌥⌘P shows the preview pane on the right of the window. On top is a preview of the selected file. Under it is the inspector: what Bamboo Files knows about the file, in sections. Click a section's title to fold it; Bamboo Files remembers which ones you folded.

Every change you make here (permissions, the group, Locked, Hidden, Hide extension) is one step for Edit > Undo (⌘Z).

## General

The folder the file is in, its size with the exact number of bytes, the dates, when it was last opened, and its tags. Two switches: **Hide extension** hides the part after the dot in the name, and **Hidden** hides the file itself (⇧⌘. shows hidden files).

For a folder, Bamboo Files counts what is inside: the number of items and how much room they take. A big folder takes a while and the number grows as it counts.

For a file that came from the internet or from Mail, **Where from** shows the address it was downloaded from and the page that linked to it, and which app saved it and when (Safari, Mail, Bamboo Files...), as Finder's Get Info does. It is only shown, never changed, and a file without these marks has no such line.

With several items selected the inspector shows how many they are, their total size (folders are counted) and the folder they are in.

## Open With

The app that opens the file. Pick another one to open this file in it, or to make it the app for every file of this kind.

## Permissions

Read, write and execute for the owner, the group and everyone, as boxes to tick. The same as a number: type 644 and press Return. The group is picked from the groups you are in. **Locked** protects the file from changes and from the Trash. Changing the owner needs an administrator, so Bamboo Files only shows it.

On SFTP and FTP servers the permissions can be changed too, if the server allows it.

## Details by kind of file

- A picture: its size in pixels, the camera and lens, exposure, aperture and ISO, when it was taken, and the place. Click the place to open it in Maps.
- A video or a song: length, size of the picture, codecs, bit rate, title, artist and album.
- A PDF: pages, title, author and whether it has a password.
- An app: version, the macOS it needs and the processors it runs on.
- A text file: lines, words, encoding and line endings.

Files on a server show General and Permissions only.

## Checksum

A checksum is a fingerprint of a file. A website often prints one beside a download, so you can check that the file arrived whole.

1. Pick the algorithm the website names: SHA-256, SHA-512, SHA-1 or MD5.
2. Click Calculate. A big file takes a while; Stop ends it.
3. Paste the checksum from the website into the field under the result. Bamboo Files says whether the two match.

Copy puts the result on the clipboard. MD5 and SHA-1 are old: a match shows that the file is not damaged, but not that nobody changed it on purpose. Use SHA-256 when the website gives it.

## Time Machine

When this Mac is backed up by Time Machine, the inspector lists the older versions of the selected file or folder. The backup disk has to be connected, and Bamboo Files needs Full Disk Access (see [Problems and answers](troubleshooting.md)).

Click Show Versions. Each version has its date and size, and the one that equals the file as it is now is marked Same as now. Each version has three small buttons; hold the pointer over one to see its name:

- **Open** shows that version without changing anything.
- **Restore as a copy** puts the old version beside the file, under a new name.
- **Replace** puts the old version in the file's place, after asking. The file that was there goes to the Trash.

Both can be undone with ⌘Z. A big folder takes a while to restore; Stop ends it and removes what was written so far.

Right-click one file or folder on this Mac > Show Older Versions opens the preview pane on it with this section unfolded and lists the versions at once.
