# Bundled tools

`7zz` is the official 7-Zip console build for macOS, unmodified: 7-Zip 26.06 (2026-11-06), arm64,
from https://github.com/ip7z/7zip/releases/download/26.06/7z2606-mac.tar.xz (linked from
https://7-zip.org/download.html). sha256 of that tar.xz:
b6f17920b4240940461dac8ef4009891881ac44d2a5ead625ede2ec8472185dd

sha256 of `7zz` itself, which scripts/build.sh checks before it copies the binary into the app:
56cf8eb2fdc6f9c0ac5d7a3cd238505814ac8ed6b88a7c64a7e3256036252c60

Bamboo runs it as a separate program (it is not linked in), to write 7z, to encrypt ZIP and 7z
with AES-256 and to extract 7z, RAR and encrypted archives. Its licence (GNU LGPL, parts BSD,
the unRAR restriction for the RAR code) is in `7-Zip-License.txt`, which ships inside the app
next to it. Source: https://github.com/ip7z/7zip.

To update: download the new mac tar.xz from 7-zip.org, replace `7zz` and `7-Zip-License.txt`,
update the version and both checksums above, and `SEVENZIP_SHA256` in scripts/build.sh.
