# Android phones

Bamboo Files opens an Android phone plugged in over USB like a disk. It includes the phone part of [Droidmount](<https://github.com/TursiThePanda/droidmount>), so nothing else needs to be installed except macFUSE.

## Setting up

A Mac cannot read an Android phone's files by itself: Android shares them over MTP, which macOS does not understand. Bamboo Files turns the phone into a disk with the help of macFUSE, a free add-on that lets apps show other kinds of disks. Many apps use it for cloud and network drives.

The first time you plug in a phone, Bamboo Files offers the setup. You can also open it in Settings > General > Android phones > Set Up…

1. Click Install macFUSE. Bamboo Files downloads the official installer, checks that its developer signed it and that Apple checked it, and opens it. The installer asks for your password once.
2. Click Open System Settings. Switch the list to By Category, click ⓘ beside File System Extensions and turn on macFUSE and macFUSE (local).

When both steps show a check mark, plug the phone in. If you click Not Now, Bamboo Files does not offer the setup again by itself and works as before, just without phones.

macFUSE can be removed at any time with its own uninstaller, in /Library/Filesystems/macfuse.fs/Contents/Resources.

## Settings

In Settings > General > Android phones:

- **Open Android phones plugged in over USB** turns the whole feature on or off.
- **Also when Bamboo Files is closed** keeps a small helper, Bamboo Phones, running in the background, so a phone opens in Finder and other apps even with Bamboo Files closed. It starts when you log in. macOS lists it in System Settings > General > Login Items & Extensions, under Allow in the Background. With the switch off, phones open only while Bamboo Files is open. This works only for the copy of Bamboo Files in the Applications folder, so a copy opened from the disk image or from Downloads does not start at every login.

If Droidmount itself is running, Bamboo Files leaves the phones to it.

## Plugging in

1. Plug the phone in and unlock it. Android shares its files only while the phone is unlocked.
2. In the phone's USB notification, choose File transfer.
3. The phone appears under This Mac in the sidebar, with a phone icon and an eject button.

A phone that is plugged in for File transfer but not open is listed in grey. Click it to see why: macFUSE is not set up, the phone is locked, or it was ejected. After an eject, unplug the phone and plug it in again to open it again.

## Copying

Copy and move files to and from the phone as with any folder: drag them, use F5 and F6 between two panes, or drop them on the phone in the sidebar. A phone keeps the contents of a file only, so tags, Finder comments and permissions are not copied to it. Copies from the phone keep the file's date.

The speed depends on the phone and the cable. A USB 2 cable gives roughly 5 to 20 MB/s.

If a file cannot be sent (the phone was locked, its storage is full, the cable came out), nothing is lost: a copy is kept, and a notification says so. Right-click the phone in the sidebar and choose Show Unsent Files.

## Changes made on the phone

The phone does not tell the Mac when its files change. Bamboo checks an open phone folder every few seconds, which catches changes made from this Mac. The phone's file system keeps the list of a folder once it has read it, so a photo taken on the phone while it is plugged in may show only after the phone is plugged in again.

## Ejecting

Click the eject button beside the phone, or right-click it and choose Eject. Bamboo will not eject while it is still copying to or from the phone. The phone stays ejected until you unplug it and plug it in again.
