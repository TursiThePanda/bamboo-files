#!/bin/sh
# BAM-8 stage 1: builds a throwaway ad-hoc signed app whose only job is to call the decoder
# service (fd in, IOSurface out, crash, restart, timings) and runs it. Not part of a release.
# Usage: scripts/decoder-spike.sh [--copy]   --copy runs the app from a copy under TMPDIR
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/build/decoder-spike/Spike.app"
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
    "$SRC/Spike/main.swift" "$SRC/DecoderProtocol.swift" -o "$APP/Contents/MacOS/Spike"
"$ROOT/scripts/build-decoder.sh" "$APP/Contents/XPCServices"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>' \
    '<key>CFBundleIdentifier</key><string>cz.red-panda.bamboo.spike</string>' \
    '<key>CFBundleExecutable</key><string>Spike</string><key>CFBundlePackageType</key><string>APPL</string>' \
    '</dict></plist>' > "$APP/Contents/Info.plist"
codesign --force --sign - --options runtime "$APP" >/dev/null
RUN="$APP"
if [ "${1:-}" = --copy ]; then
    RUN="$(mktemp -d "${TMPDIR:-/tmp}/decoder-spike.XXXXXX")/Spike.app"
    ditto "$APP" "$RUN"
fi
"$RUN/Contents/MacOS/Spike" "$ROOT/VERSION"
