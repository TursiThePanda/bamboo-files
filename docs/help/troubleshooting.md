# Problems and answers

## macOS says Bamboo Files cannot be opened

Bamboo Files is not signed with a paid Apple developer certificate, so macOS stops it the first time. Open System Settings > Privacy & Security, scroll down to the message about Bamboo Files and click Open Anyway. This is needed only once; updates open without it.

## macOS keeps asking whether Bamboo Files may open a folder

macOS protects Desktop, Documents, Downloads, iCloud Drive and other cloud drives, network disks and external disks. Without Full Disk Access it asks the first time Bamboo Files opens each of them. To answer once for all of them, open Settings > General > Access to files and click Turn On…, or go to System Settings > Privacy & Security > Full Disk Access and turn on Bamboo Files. macOS may ask you to reopen Bamboo Files.

Full Disk Access lets Bamboo Files open everything in your account, so turn it on only if you trust Bamboo Files. The app is signed with a certificate of its own, not with a paid one from Apple. macOS knows it by that certificate: the access stays on after an update, and another program that calls itself Bamboo Files does not get it.

The permission stays when Bamboo Files updates itself. Bamboo Files offers this once, at the first launch.

## The Trash looks empty or says it needs access

macOS shows the Trash only to apps with Full Disk Access. Turn it on as described above and open the Trash again.

## A network share does not reconnect

Check that "Connect when Bamboo starts and reconnect after sleep or a network change" is on for the server (right-click it in the sidebar > Edit…). Bamboo reconnects only while it is open. If the server is on your home network and you are away, a VPN has to be connected first.

## SFTP asks for a password every time

Bamboo uses the Mac's ssh. Set up a key (`ssh-keygen`, then `ssh-copy-id user@host`) and ssh will log in without a password, in Bamboo and in Terminal alike. A password saved in the connect dialog is kept in the Keychain.

## FTPS refuses the certificate

A NAS or router with its own certificate is not trusted by the Mac. Edit the server and tick "Accept a self-signed certificate". Do this only for your own devices.

## "Show in Finder" in another app still opens Finder

After turning on "Open “Show in Finder” in Bamboo Files", quit and reopen the other app. Apps read the setting when they start.

## Something else

Report it at <https://github.com/TursiThePanda/bamboo-files/issues> with what you did, what happened and the version from Bamboo Files > About Bamboo Files.
