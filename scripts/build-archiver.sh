#!/bin/sh
# Builds "Bamboo Archiver.xpc", the sandboxed 7-Zip service (DESIGN.md "7-Zip in a sandbox"),
# into the folder given: scripts/build-archiver.sh <XPCServices folder>
# Its own copy of 7zz sits inside it. Signed ad hoc here (so it runs on its own); scripts/sign.sh
# signs it again with the release identity. ARCHIVER_FLAGS=-DARCHIVER_TESTING adds the probe call
# used by scripts/archiver-escape.sh (never in the app).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEST=${1:?usage: build-archiver.sh <XPCServices folder>}
VERSION=$(cat "$ROOT/VERSION")
# The app's id (build.sh --dev gives BAMBOO_BUNDLE_ID); the service id is "<id>.archiver".
BUNDLE_ID=${BAMBOO_BUNDLE_ID:-$(cat "$ROOT/app/bundle-id.txt")}
OPT=${OPT:--O}
SANDBOXED=0
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SANDBOXED=1
[ -n "${ZSH_VERSION:-}" ] && setopt SH_WORD_SPLIT   # run as "zsh script": split $SWIFTC_EXTRA like sh does
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ "$SANDBOXED" = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
SRC="$ROOT/app/ArchiverService"
XPC="$DEST/Bamboo Archiver.xpc"
SEVENZIP_SHA256=56cf8eb2fdc6f9c0ac5d7a3cd238505814ac8ed6b88a7c64a7e3256036252c60
if [ "$(shasum -a 256 "$ROOT/app/Tools/7zz" | cut -d' ' -f1)" != "$SEVENZIP_SHA256" ]; then
    echo "app/Tools/7zz does not match the checksum in build.sh (see app/Tools/README.md)" >&2
    exit 1
fi
rm -rf "$XPC"
mkdir -p "$XPC/Contents/MacOS"
# shellcheck disable=SC2086
swiftc $OPT $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    ${ARCHIVER_FLAGS:-} "$SRC/main.swift" "$SRC/ArchiverProtocol.swift" -o "$XPC/Contents/MacOS/Bamboo Archiver"
cp "$ROOT/app/Tools/7zz" "$XPC/Contents/MacOS/7zz"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUNDLE_ID@/$BUNDLE_ID/g" "$SRC/Info.plist" > "$XPC/Contents/Info.plist"
# 7zz first: it inherits the service's sandbox, so it carries only app-sandbox + inherit.
codesign --force --sign - --options runtime --entitlements "$SRC/SevenZip.entitlements" "$XPC/Contents/MacOS/7zz" >/dev/null
codesign --force --sign - --options runtime --entitlements "$SRC/Archiver.entitlements" \
    -r='designated => identifier "'"$BUNDLE_ID.archiver"'"' "$XPC" >/dev/null
