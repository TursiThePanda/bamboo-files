#!/bin/sh
# Builds "Bamboo Decoder.xpc", the sandboxed decoder service (DESIGN.md "Sandboxed decoder
# service"), into the folder given: scripts/build-decoder.sh <XPCServices folder>
# Signed ad hoc here (so it runs on its own); scripts/sign.sh signs it again with the release identity.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEST=${1:?usage: build-decoder.sh <XPCServices folder>}
VERSION=$(cat "$ROOT/VERSION")
# The app's id (build.sh --dev gives BAMBOO_BUNDLE_ID); the service id is "<id>.decoder".
BUNDLE_ID=${BAMBOO_BUNDLE_ID:-$(cat "$ROOT/app/bundle-id.txt")}
OPT=${OPT:--O}
SANDBOXED=0
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SANDBOXED=1
[ -n "${ZSH_VERSION:-}" ] && setopt SH_WORD_SPLIT   # run as "zsh script": split $SWIFTC_EXTRA like sh does
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ "$SANDBOXED" = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
SRC="$ROOT/app/DecoderService"
XPC="$DEST/Bamboo Decoder.xpc"
rm -rf "$XPC"
mkdir -p "$XPC/Contents/MacOS"
# shellcheck disable=SC2086
swiftc $OPT $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    ${DECODER_FLAGS:-} "$SRC/main.swift" "$SRC/DecoderProtocol.swift" "$SRC/ImageDecoding.swift" "$SRC/DocumentDecoding.swift" -o "$XPC/Contents/MacOS/Bamboo Decoder"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUNDLE_ID@/$BUNDLE_ID/g" "$SRC/Info.plist" > "$XPC/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements "$SRC/Decoder.entitlements" \
    -r='designated => identifier "'"$BUNDLE_ID.decoder"'"' "$XPC" >/dev/null
