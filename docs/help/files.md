# Working with files

## Copy, move and paste

Copy with ⌘C and paste with ⌘V. To move instead of copy, use ⌥⌘V (Move Here) where you would paste, or cut with ⌘X first. Drag and drop works inside Bamboo Files and to and from other apps. With two panes, F5 copies the selection to the other pane and F6 moves it.

Copies and moves go into a queue at the bottom of the window. It shows the progress and speed and has buttons to pause and stop. One job runs at a time, so two copies do not fight over a disk; only opening and saving a file on a server does not wait for it. A copy gets its name when it is complete; until then it is a hidden file. Copying on the same APFS disk makes a clone, which is instant and takes no extra space.

When an item with the same name is already there, Bamboo asks: **Replace**, **Skip** or **Keep Both**. When two folders have the same name, **Merge** is offered too: it keeps what is only in the existing folder, while Replace puts the whole existing folder in the Trash. Skip is offered when more than one item is being copied, also inside the one folder you merge. The dialog shows both items side by side: a preview, size and date of each, with the newer and the larger one marked (on a server, what its listing gives). **Apply to all** does the same for the rest of the job; folders that cannot be merged are always asked again. So is a Replace once the job reaches a place without a Trash, when you said it where there is one; the same goes for *Replace only older* below. The **For all** menu sets a rule for every conflict instead: *Ask each time*, *Replace only older* or *Skip same* (same size and date). The rule in force is shown the next time, and *Ask each time* lifts it. On a server or a share without a Trash, Replace deletes the existing item for good and cannot be undone; the dialog says so, and Return then means Keep Both. Esc always cancels.

When a file inside a folder cannot be copied, the copy of that folder stops and Bamboo removes what it wrote, so no half-copied folder is left behind. A move never deletes the original before the whole copy has arrived.

A folder from a server is an exception: an item the server refuses (a link that points nowhere, a file you may not read) is left out and named at the end, and the rest is copied. A move leaves that item on the server.

Hold a dragged item over a folder for about a second and the folder opens, so you can drop the item deeper inside, as in Finder.

## Selecting

Click an item to select it. ⇧-click selects everything up to it, ⌘-click adds or removes one item, ⌘A selects all. You can also drag a rectangle: in the Icons view start on empty space, in the Details view start anywhere in a row except on the icon or the name. A drag that starts on the icon or the name moves the files.

## New, rename, duplicate

- New folder: ⇧⌘N. New text file: File > New Text File.
- Rename: F2, or a right-click > Rename. If a new name would drop or change the extension (stary.zip to zprava), Bamboo asks, as Finder does: Keep the extension (Return), use the new name, or Cancel (Esc). Folders and names that only change the case of the extension are not asked about.
- Duplicate: ⌘D.
- New Folder with Selection: ⌃⌘N makes a folder beside the selected items and moves them into it.
- Copy Path: ⌥⌘C copies the full path of the selected items, or of the folder you are in.

## Rename many files at once

Select several items and press F2 (File > Rename 3 Items…). ⇧F2 opens the same sheet for a single item too. A sheet opens with the steps at the top and every old and new name in a table below them. The part of a name that changes is coloured.

Add as many steps as you need. They run from the top and you can move them up and down:

- **Find and replace**: with or without matching case. With Regular expression on, `$1` in the replacement stands for the first group in brackets.
- **Number**: where to start, how much to add each time, how many digits, and whether the number goes before the name, after it or in its place. The numbers follow the order the folder is sorted in.
- **Date**: the day a photo was taken, or the date the file was changed or created, in one of four formats.
- **Upper and lower case**.
- **Add text** at the start or at the end.

Under the steps, **Rules** keeps steps under a name: *Save Steps as…* saves the current steps, a saved rule in the list puts its steps back, and *Rename Rule* and *Delete Rule* change the list. Saving under a name that is taken asks before it replaces the steps, and Delete Rule asks first. The rules are kept on this Mac only.

The extension is left alone unless you turn on Change extensions too. A name that cannot be used is red, with the reason beside it: an empty name, a name two items would share, one that is already in the folder. Rename stays off until every name is fine.

The whole rename is one step for Edit > Undo. It works in folders on this Mac and on mounted disks, not on SFTP, FTP and S3 servers or phones, and not in Recents, tags or search results.

## Rotate pictures

Right-click one or more pictures > Rotate Left or Rotate Right turns them without opening the viewer. As in the viewer, only the direction stored in the file changes and the picture is not recompressed. The items are offered for JPEG, HEIC, PNG, TIFF and Photoshop files. One ⌘Z takes back every picture that was turned together. If a picture cannot be turned, a message names it.

## Convert pictures

Right-click one or more pictures > Convert Image… opens a window with the format (JPEG, HEIC or PNG), the quality, the size (original, 640, 1280, 2560 pixels or your own longest side) and Remove metadata (EXIF, GPS), which is off by default. Each result is a new file beside the original, named like “photo 2.jpg”; the original is never changed. Animated and multi-page pictures (GIF, APNG, TIFF pages) and RAW photos are skipped, and the queue says so. Pictures are read and written by the isolated decoder, not by the app itself.

## The Trash

⌘⌫ moves the selection to the Trash, where it can be put back. On a network share without a Trash, Bamboo asks first, because the files would be deleted for good. Where a delete cannot be taken back, the question has Cancel as its default, so both Return and Esc cancel.

The Trash in the sidebar opens it. macOS lets only apps with Full Disk Access look inside the Trash, so Bamboo shows a button that opens the right page of System Settings. Turn Bamboo Files on there and open the Trash again. Empty Trash asks before it deletes anything. It also empties the Trash of the other disks that are connected, and says so in the question. A disk that takes more than two seconds to answer, such as one that has to spin up, is left out; empty the Trash again once it is awake.

Files on SFTP, FTP and S3 servers have no Trash: deleting them is permanent, and Bamboo says so before it deletes.

## Tags

Bamboo uses Finder's tags, stored with the files. Tagged files show coloured dots next to the name. Right-click > Tags adds or removes a tag. Tags in the sidebar list every file with that tag. Settings > Tags renames tags and changes their colours.

## Get Info

⌘I (and Get Info in the File menu and the context menu) shows [the inspector](inspector.md) beside the files, on the selected file or folder. Pressed again, it hides the inspector. It has the size, dates, where the item is, where it came from, and the permissions: read, write and execute, the same as a number, the owner, the group and the lock. With nothing selected it shows the current folder. On SFTP and FTP servers the inspector changes the permissions too, if the server allows it. While it is shown, the item is called Hide Info.

## Undo

Edit > Undo (⌘Z) takes back the last Move to Trash, rename, move, copy, duplicate, new folder or new text file, as in Finder. So it does for a rename of many files, changed permissions, and a picture rotated in the viewer. Edit > Redo (⇧⌘Z) does it again. Undoing a copy moves the copies to the Trash. Operations on SFTP, FTP and S3 servers cannot be undone, because a server has no Trash.

## Opening files

Return or a double-click opens a file in its default app. Right-click > Open With picks another app. Pictures open in the viewer of Bamboo Files; see [Pictures](pictures.md). A file on a server is downloaded first; see [Servers and network folders](servers.md) for how edits go back to the server.

## Space map

Right-click a folder, a disk or a favourite and choose **Show Space Map** (or use the same command in the File menu) to see what takes the space. Every item of the folder is a card, the larger the card, the more room it takes on disk, largest at the top left. A folder's card has a header with its name and size and shows what it holds inside; open it to go deeper. The first seven items have a colour each, the same in the list beside the map, the rest are grey. The map fills in while Bamboo counts; the Stop button in the window's header ends the count early and keeps what was found, **Scan Again** starts it over.

Hold the mouse over a piece to see its name, place, size and share in a bubble; its line in the list lights up too, and the other way round. Click a folder to open it and a file to see its path and size under the map, on the map and in the list alike. The Up button, Esc or a step of the path above the map go back. A card for **Smaller items** stands for many items too small to draw. Right-click anything, also a card's header, for **Show in Enclosing Folder**, **Show in Finder** and **Move to Trash**. Moving to the Trash can be undone with Edit > Undo, and the map adds up the sizes again without a new scan.

Beside the map is a list of the largest items of the folder shown, with their size and share. It shows the same items as the map and is made for VoiceOver: each line says the name, the kind, the size and the share, and the Open action goes into a folder.

The total can differ from what Finder shows. Bamboo adds up what files take on disk. On an APFS disk, clones (copies that share their data) and snapshots can be counted twice, and a file with several names is counted once. Treat the numbers as a good guide to where the space went, not as an exact balance.

Some folders cannot be read without **Full Disk Access**. Without it the map says how many were closed and offers the button to open System Settings; turn Bamboo Files on there and scan again. Bamboo Files cannot turn it on by itself. When it is already on, a few system folders stay closed even so, because macOS protects them from every app. The map then says so and does not ask again; that is normal, and the notice can be closed.
