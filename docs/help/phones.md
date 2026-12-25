# Android phones

Bamboo Files opens an Android phone plugged in over USB. A Mac cannot read an Android phone's files by itself: Android shares them over MTP, which macOS does not understand. Bamboo Files opens the phone in one of two ways:

- **In Bamboo Files.** Bamboo talks to the phone itself. Nothing else needs to be installed, but only Bamboo Files sees the phone; Finder and other apps do not.
- **As a disk.** The phone becomes a disk like a USB stick, which Finder and other apps see too. This needs macFUSE, a free add-on that lets apps show other kinds of disks. Bamboo Files includes the phone part of [Droidmount](<https://github.com/TursiThePanda/droidmount>) for it. If Droidmount itself is running, Bamboo Files leaves the disk to it.

Only one app can use a phone at a time. When the phone can open as a disk, the disk wins: Bamboo Files lets go of the phone once the disk is ready, and a tab that showed the phone moves to the same folder on the disk.

## Plugging in

1. Plug the phone in and unlock it. Android shares its files only while the phone is unlocked.
2. In the phone's USB notification, choose File transfer.
3. The phone appears under This Mac in the sidebar, with a phone icon and its name. Click it to open it.

While Bamboo Files is using the phone, it has an eject button.

If the phone is set to open as a disk, it is listed in grey until the disk is ready, which can take up to a minute. Click it to see why it is waiting, or choose Browse in Bamboo Files to open it right away. Bamboo Files then keeps the phone until you eject or unplug it, and the disk does not open meanwhile.

If the phone does not open, check that it is unlocked and set to File transfer, and that no other app is using it (Android File Transfer, OpenMTP, or Droidmount with the phone already open as a disk).

## Setting up the disk (optional)

To open phones as a disk, open Settings > Phones > Android phones > Set Up…

1. Click Install macFUSE. Bamboo Files downloads the official installer, checks that its developer signed it and that Apple checked it, and opens it. The installer asks for your password once.
2. Click Open System Settings. Switch the list to By Category, click ⓘ beside File System Extensions and turn on macFUSE and macFUSE (local).

When both steps show a check mark, plug the phone in. Without macFUSE, phones still open in Bamboo Files.

macFUSE can be removed at any time with its own uninstaller, in /Library/Filesystems/macfuse.fs/Contents/Resources.

## Settings

In Settings > Phones > Android phones:

- **Open Android phones as a disk** turns the disk on or off. With it off, phones open in Bamboo Files.
- **Also when Bamboo Files is closed** keeps a small helper, Bamboo Phones, running in the background, so a phone opens as a disk in Finder and other apps even with Bamboo Files closed. It starts when you log in. macOS lists it in System Settings > General > Login Items & Extensions, under Allow in the Background. With the switch off, phones open as a disk only while Bamboo Files is open. This works only for the copy of Bamboo Files in the Applications folder, so a copy opened from the disk image or from Downloads does not start at every login.

## Copying

Copy and move files to and from the phone as with any folder: drag them, use F5 and F6 between two panes, or drop them on the phone in the sidebar. A phone keeps the contents of a file only, so tags, Finder comments and permissions are not copied to it. The phone has no Trash: deleted files are gone for good, and Bamboo Files says so before it deletes. Android takes Report.txt and report.txt for the same name, so Bamboo Files does not copy a file over one whose name differs only in case. It stops and says so.

The speed depends on the phone and the cable. A USB 2 cable gives roughly 5 to 20 MB/s.

When the phone is open as a disk and a file cannot be sent (the phone was locked, its storage is full, the cable came out), nothing is lost: a copy is kept, and a notification says so. Right-click the phone in the sidebar and choose Show Unsent Files.

## Thumbnails

When Bamboo Files shows the phone itself (not as a disk), photos and videos show a small picture instead of the file's icon, from an icon size of 32 points in the list and in the Icons view.

- **Photos** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG) show the small picture the phone keeps for them.
- **Videos** (MP4, M4V, MOV, 3GP) show one frame. Bamboo Files reads only the few parts of the video it needs, never the whole file.

Only the rows you can see get a picture, a moment after you stop scrolling, and a picture that fails to load is tried once more. They wait while you copy to or from the phone, and whatever you ask for (opening a folder, copying) goes first.

Some files keep their icon: other video types (MKV, WebM, AVI), files the phone has no small picture for, files that are damaged, and videos too big or too slow to read quickly. A phone that is locked or unplugged shows icons only.

The small pictures are kept on the Mac, in ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, up to 200 MB; the oldest go first. They show what is in your photos. To delete them all, choose Settings > Phones > Delete Phone Thumbnails.

## Changes made on the phone

The phone does not tell the Mac when its files change. In Bamboo Files, reload the folder (⌘R) to see a photo taken on the phone while it is plugged in.

On the disk, Bamboo checks an open phone folder every few seconds, which catches changes made from this Mac. The phone's file system keeps the list of a folder once it has read it, so a photo taken on the phone while it is plugged in may show only after the phone is plugged in again.

## Ejecting

Click the eject button beside the phone, or right-click it and choose Eject. Bamboo will not eject while it is still copying to or from the phone.

When the phone was open in Bamboo Files, its tabs go to your home folder, and a click on the phone opens it again. A disk stays ejected until you unplug the phone and plug it in again.

When no tab shows the phone for 30 seconds, Bamboo Files lets go of it by itself, so another app can use it.
