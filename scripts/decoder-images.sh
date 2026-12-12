#!/bin/sh
# BAM-8 stage 2: builds a throwaway ad-hoc signed app that calls the decoder service through the
# app's real DecoderClient with the pictures given, plus bad files, and prints timings and checks.
# Needs a normal login session (the waker's sandbox cannot reach launchd). Not part of a release.
# Usage: scripts/decoder-images.sh picture [picture ...]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/build/decoder-images/Images.app"
SRC="$ROOT/app/DecoderService"
SANDBOXED=0
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SANDBOXED=1
[ -n "${ZSH_VERSION:-}" ] && setopt SH_WORD_SPLIT   # run as "zsh script": split $SWIFTC_EXTRA like sh does
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ "$SANDBOXED" = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/XPCServices"
# shellcheck disable=SC2086
swiftc -O $SWIFTC_EXTRA -D DECODER_TESTING -swift-version 5 -target arm64-apple-macos26.0 \
    "$SRC/Spike/images/main.swift" "$ROOT/app/Sources/DecoderClient.swift" "$SRC/DecoderProtocol.swift" \
    -o "$APP/Contents/MacOS/Images"
DECODER_FLAGS="-D DECODER_TESTING" "$ROOT/scripts/build-decoder.sh" "$APP/Contents/XPCServices"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>' \
    '<key>CFBundleIdentifier</key><string>cz.red-panda.bamboo.images</string>' \
    '<key>CFBundleExecutable</key><string>Images</string><key>CFBundlePackageType</key><string>APPL</string>' \
    '</dict></plist>' > "$APP/Contents/Info.plist"
codesign --force --sign - --options runtime "$APP" >/dev/null
"$APP/Contents/MacOS/Images" "$@"
