# Third-party software in Bamboo Files

Bamboo Files itself is under the GNU General Public License, version 3 or later (`LICENSE`).
The parts below are not; each keeps its own licence.

## 7-Zip
`7zz`, the official 7-Zip console program for macOS, unmodified, runs as a separate
program inside the app. Copyright (C) Igor Pavlov. GNU LGPL, parts under the BSD licence,
and the unRAR restriction for the RAR code. The full text is in
`Bamboo Files.app/Contents/Resources/7-Zip-License.txt`. Version and source:
`app/Tools/README.md`, https://7-zip.org.

## Sparkle
Automatic updates. `Sparkle.framework` 2.10.1 (unmodified, from
https://github.com/sparkle-project/Sparkle/releases) is included in the app.
Copyright (c) 2006-2013 Andy Matuschak and the Sparkle contributors. MIT licence; the
full licence text, including the licences of the code Sparkle itself contains, is in
`Bamboo Files.app/Contents/Resources/Sparkle-LICENSE.txt`. https://sparkle-project.org

## Droidmount
Android phones. `simple-mtpfs` (the file system) and `android-automount` (the USB watcher)
from Droidmount, built unchanged from its source by `scripts/build.sh`, run as separate
programs in `Bamboo Files.app/Contents/Helpers`, together with `fskit-probe`. simple-mtpfs is Copyright (C) 2012-2016
Peter Hatina, with macOS changes by Su Z and Droidmount's own changes. GNU GPL version 2 or
later; the full text is in `Bamboo Files.app/Contents/Resources/Droidmount-LICENSE.txt`, and
`Droidmount-source.txt` beside it names the exact source commit. Source:
https://github.com/TursiThePanda/droidmount, and every Bamboo Files release on GitHub carries
the source it was built from (Droidmount-source-<commit>.tar.gz, with the libmtp and libusb
archives).

Statically linked into those programs: libmtp 1.1.23 (https://github.com/libmtp/libmtp) and
libusb 1.0.30 (https://libusb.info), both GNU LGPL version 2.1 or later. Their source is
downloaded by Droidmount's `scripts/build-helpers.sh`, which pins the versions and checksums.

Bamboo Files only starts these programs and reads what they print; none of their code is
compiled into Bamboo Files itself.

## mtp-session
Android phones without macFUSE. `mtp-session` in `Bamboo Files.app/Contents/Helpers` is part
of Bamboo Files (source in `app/MTPHelper`, built by `scripts/build-mtp.sh`) and runs as a
separate program. Statically linked into it: libmtp 1.1.23 and libusb 1.0.30, both GNU LGPL
version 2.1 or later, the same versions and checksums as above, so their source archives on
every release cover it too. To use other versions of libmtp or libusb, change the versions
in `scripts/build-mtp.sh` and build the app again.

macFUSE (https://macfuse.github.io) is not included. Bamboo Files offers to download its
official installer from the macFUSE releases on GitHub, checks the installer's signature,
and leaves the installation to macOS Installer.
