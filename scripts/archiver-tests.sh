#!/bin/sh
# BAM-29: builds a throwaway ad-hoc signed app that calls the sandboxed archive service through
# the app's real ArchiverSession, with good archives and hostile ones (../, absolute names, a link
# out of the folder), and checks what was extracted and that nothing outside was read or written.
# Needs a normal login session (the waker's sandbox cannot reach launchd). Not part of a release.
# Usage: scripts/archiver-tests.sh [folder on another volume] [sample.rar with docs/hello.txt]
# The service is built with the probe call (-DARCHIVER_TESTING); the real app has none.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/build/archiver-tests/Archiver Tests.app"
SRC="$ROOT/app/ArchiverService"
SANDBOXED=0
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SANDBOXED=1
[ "$SANDBOXED" = 1 ] && { echo "needs a normal login session (not the waker sandbox): skipped" >&2; exit 77; }
[ -n "${ZSH_VERSION:-}" ] && setopt SH_WORD_SPLIT   # run as "zsh script": split $SWIFTC_EXTRA like sh does
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ "$SANDBOXED" = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
OTHER=${1:--}
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/XPCServices"
# shellcheck disable=SC2086
swiftc -O $SWIFTC_EXTRA -D ARCHIVER_TESTING -swift-version 6 -target arm64-apple-macos26.0 \
    "$SRC/Spike/tests/main.swift" "$ROOT/app/Sources/ArchiverClient.swift" "$ROOT/app/Sources/AppIdentity.swift" "$SRC/ArchiverProtocol.swift" \
    -o "$APP/Contents/MacOS/Tests"
BAMBOO_BUNDLE_ID=cz.red-panda.bamboo.archivertests ARCHIVER_FLAGS="-D ARCHIVER_TESTING" "$ROOT/scripts/build-archiver.sh" "$APP/Contents/XPCServices"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>' \
    '<key>CFBundleIdentifier</key><string>cz.red-panda.bamboo.archivertests</string>' \
    '<key>CFBundleExecutable</key><string>Tests</string><key>CFBundlePackageType</key><string>APPL</string>' \
    '</dict></plist>' > "$APP/Contents/Info.plist"
codesign --force --sign - --options runtime "$APP" >/dev/null
F=$(mktemp -d "${TMPDIR:-/tmp}/archiver-fixtures.XXXXXX")
trap 'rm -rf "$F"' EXIT
python3 -I "$ROOT/scripts/archiver-fixtures.py" "$F" "$ROOT/app/Tools/7zz"
[ -n "${2:-}" ] && cp "$2" "$F/plain.rar"
"$APP/Contents/MacOS/Tests" "$F" "$OTHER"
