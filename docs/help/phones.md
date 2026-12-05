# Android phones

Bamboo Files opens an Android phone plugged in over USB like a disk. It does this together with [Droidmount](<https://github.com/TursiThePanda/droidmount>), a free app that mounts the phone through macFUSE. Install Droidmount once and follow its setup; after that the phone shows in Bamboo and in Finder whenever you plug it in.

## Plugging in

1. Plug the phone in and unlock it. Android shares its files only while the phone is unlocked.
2. In the phone's USB notification, choose File transfer.
3. The phone appears under This Mac in the sidebar, with a phone icon and an eject button.

A phone that is plugged in for File transfer but not open is listed in grey. Click it to see why: Droidmount is not installed or not running, the phone is locked, or it was ejected. After an eject, unplug the phone and plug it in again to open it again.

## Copying

Copy and move files to and from the phone as with any folder: drag them, use F5 and F6 between two panes, or drop them on the phone in the sidebar. A phone keeps the contents of a file only, so tags, Finder comments and permissions are not copied to it. Copies from the phone keep the file's date.

The speed depends on the phone and the cable. A USB 2 cable gives roughly 5 to 20 MB/s.

If a file cannot be sent (the phone was locked, its storage is full, the cable came out), nothing is lost: Droidmount keeps a copy. Right-click the phone in the sidebar and choose Show Unsent Files.

## Changes made on the phone

The phone does not tell the Mac when its files change. Bamboo checks an open phone folder every few seconds, which catches changes made from this Mac. Droidmount keeps the list of a folder once it has read it, so a photo taken on the phone while it is plugged in may show only after the phone is plugged in again.

## Ejecting

Click the eject button beside the phone, or right-click it and choose Eject. Bamboo will not eject while it is still copying to or from the phone. The phone stays ejected until you unplug it and plug it in again.
