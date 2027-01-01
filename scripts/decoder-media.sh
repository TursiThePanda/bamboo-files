#!/bin/sh
# BAM-8 stage 3: builds a throwaway ad-hoc signed app that calls the decoder service through the
# app's real DecoderClient with the PDFs, audio and video files given, plus bad files, and prints
# timings and checks. Needs a normal login session (the waker's sandbox cannot reach launchd).
# Not part of a release. Usage: scripts/decoder-media.sh file.pdf|file.mp4|file.m4a ...
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/build/decoder-media/Media.app"
SRC="$ROOT/app/DecoderService"
SANDBOXED=0
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SANDBOXED=1
[ "$SANDBOXED" = 1 ] && { echo "needs a normal login session (not the waker sandbox): skipped" >&2; exit 77; }
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ $SANDBOXED = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/XPCServices"
# shellcheck disable=SC2086
swiftc -O $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$SRC/Spike/media/main.swift" "$SRC/Spike/media/UTTypeHint.swift" "$ROOT/app/Sources/DecoderClient.swift" \
    "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/SafeNumbers.swift" \
    "$SRC/DecoderProtocol.swift" -o "$APP/Contents/MacOS/Media"
"$ROOT/scripts/build-decoder.sh" "$APP/Contents/XPCServices"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>' \
    '<key>CFBundleIdentifier</key><string>cz.red-panda.bamboo.media</string>' \
    '<key>CFBundleExecutable</key><string>Media</string><key>CFBundlePackageType</key><string>APPL</string>' \
    '</dict></plist>' > "$APP/Contents/Info.plist"
codesign --force --sign - --options runtime "$APP" >/dev/null
"$APP/Contents/MacOS/Media" "$@"
