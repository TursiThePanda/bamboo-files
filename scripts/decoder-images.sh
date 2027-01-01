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
[ "$SANDBOXED" = 1 ] && { echo "needs a normal login session (not the waker sandbox): skipped" >&2; exit 77; }
[ -n "${ZSH_VERSION:-}" ] && setopt SH_WORD_SPLIT   # run as "zsh script": split $SWIFTC_EXTRA like sh does
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ "$SANDBOXED" = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/XPCServices"
# shellcheck disable=SC2086
swiftc -O $SWIFTC_EXTRA -D DECODER_TESTING -swift-version 6 -target arm64-apple-macos26.0 \
    "$SRC/Spike/images/main.swift" "$ROOT/app/Sources/DecoderClient.swift" "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/SafeNumbers.swift" "$ROOT/app/Sources/PictureTurn.swift" "$SRC/DecoderProtocol.swift" \
    -o "$APP/Contents/MacOS/Images"
DECODER_FLAGS="-D DECODER_TESTING" BAMBOO_BUNDLE_ID=cz.red-panda.bamboo.images "$ROOT/scripts/build-decoder.sh" "$APP/Contents/XPCServices"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>' \
    '<key>CFBundleIdentifier</key><string>cz.red-panda.bamboo.images</string>' \
    '<key>CFBundleExecutable</key><string>Images</string><key>CFBundlePackageType</key><string>APPL</string>' \
    '</dict></plist>' > "$APP/Contents/Info.plist"
ID=${BAMBOO_SIGN_IDENTITY:--}   # BAM-31: set it to run against a service signed like a release
if [ "$ID" != - ]; then
    codesign --force --sign "$ID" --options runtime --entitlements "$SRC/Decoder.entitlements" "$APP/Contents/XPCServices/Bamboo Decoder.xpc" >/dev/null
    codesign -d --entitlements - "$APP/Contents/XPCServices/Bamboo Decoder.xpc" 2>&1 | tail -3
fi
codesign --force --sign "$ID" --options runtime "$APP" >/dev/null
pkill -f "$APP/Contents/XPCServices/" 2>/dev/null || true   # cold start; only this probe's service, not a running Bamboo's
"$APP/Contents/MacOS/Images" "$@"
