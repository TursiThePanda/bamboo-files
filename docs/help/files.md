# Working with files

## Copy, move and paste

Copy with ⌘C and paste with ⌘V. To move instead of copy, use ⌥⌘V (Move Here) where you would paste, or cut with ⌘X first. Drag and drop works inside Bamboo Files and to and from other apps. With two panes, F5 copies the selection to the other pane and F6 moves it.

Copies and moves go into a queue at the bottom of the window. It shows the progress and speed and has buttons to pause and stop. One job runs at a time, so two copies do not fight over a disk. Copying on the same APFS disk makes a clone, which is instant and takes no extra space.

When a file with the same name is already there, Bamboo asks: Replace, Skip or Keep Both, with a box to do the same for the rest.

## New, rename, duplicate

- New folder: ⇧⌘N. New text file: File > New Text File.
- Rename: F2, or a right-click > Rename.
- Duplicate: ⇧⌘D.
- Copy Path: ⌥⌘C copies the full path of the selected items, or of the folder you are in.

## The Trash

⌘⌫ moves the selection to the Trash, where it can be put back. On a network share without a Trash, Bamboo asks first, because the files would be deleted for good.

The Trash in the sidebar opens it. macOS lets only apps with Full Disk Access look inside the Trash, so Bamboo shows a button that opens the right page of System Settings. Turn Bamboo Files on there and open the Trash again. Empty Trash asks before it deletes anything.

Files on SFTP, FTP and S3 servers have no Trash: deleting them is permanent, and Bamboo says so before it deletes.

## Tags

Bamboo uses Finder's tags, stored with the files. Tagged files show coloured dots next to the name. Right-click > Tags adds or removes a tag. Tags in the sidebar list every file with that tag. Settings > Tags renames tags and changes their colours.

## Get Info

⌘I opens Get Info for the selection: size, dates, where it is, and the permissions: read, write and execute, the same as a number, the owner, the group and the lock. On SFTP and FTP servers Get Info changes the permissions too, if the server allows it.

## Undo

Edit > Undo (⌘Z) takes back the last Move to Trash, rename, move, copy, duplicate, new folder or new text file, as in Finder. Edit > Redo (⇧⌘Z) does it again. Undoing a copy moves the copies to the Trash. Operations on SFTP, FTP and S3 servers cannot be undone, because a server has no Trash.

## Opening files

Return or a double-click opens a file in its default app. Right-click > Open With picks another app. A file on a server is downloaded first; see [Servers and network folders](servers.md) for how edits go back to the server.
