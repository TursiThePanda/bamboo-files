#!/bin/sh
# Signs a built "Bamboo Files.app" (and the programs inside it) in place.
# Usage: scripts/sign.sh <path to Bamboo Files.app>
#
# BAMBOO_SIGN_IDENTITY  name (or SHA-1) of a code signing identity in the keychain. Unset: the
#                       app is signed ad hoc, which builds and runs anywhere (local builds, the
#                       Ailurus sandbox, trial runs) but proves nothing about who built it.
# BAMBOO_SIGN_KEYCHAIN  keychain file that holds the identity (default: the user's search list).
#
# Why an identity: an ad-hoc signature can only be pinned to the bundle identifier, so any
# local program signed ad hoc with the same identifier would be "Bamboo" to macOS and inherit
# its Full Disk Access and its Keychain items. With a certificate the designated requirement
# also holds the certificate's SHA-1 fingerprint, and only the holder of the private key can
# satisfy it. For a self-signed certificate the leaf is its own root, so codesign prints
# certificate root = H"..." (certificate leaf = H"..." for a certificate with an issuer). The certificate is self-signed: Gatekeeper still warns on
# first launch (only a Developer ID changes that); this is about identity across updates.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP=${1:?usage: sign.sh <Bamboo Files.app>}
AGENT="$APP/Contents/Library/LoginItems/Bamboo Phones.app"
ID=${BAMBOO_SIGN_IDENTITY:-}
# The ids of the app and its parts come from the built app (release or development), not from here.
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")

if [ -n "$ID" ]; then
    set -- --force --sign "$ID"
    [ -n "${BAMBOO_SIGN_KEYCHAIN:-}" ] && set -- "$@" --keychain "$BAMBOO_SIGN_KEYCHAIN"
    ADHOC=0
    echo "Signing with the identity $ID"
else
    set -- --force --sign -
    ADHOC=1
    echo "Signing ad hoc (BAMBOO_SIGN_IDENTITY is not set)"
fi

# Ad hoc needs an explicit requirement: its default is the cdhash, which changes with every
# build and would break Sparkle's "signed the same" check and the login item. With a
# certificate the default (identifier plus certificate fingerprint) is exactly what we want.

xattr -cr "$APP"
[ -f "$APP/Contents/MacOS/7zz" ] && codesign "$@" --options runtime "$APP/Contents/MacOS/7zz" >/dev/null
codesign "$@" --options runtime "$APP/Contents/Helpers/"* >/dev/null
# These two load macFUSE's library, which has another signer: see app/FuseHelper.entitlements.
for tool in simple-mtpfs fskit-probe; do
    [ -f "$APP/Contents/Helpers/$tool" ] || continue
    codesign "$@" --options runtime --entitlements "$ROOT/app/FuseHelper.entitlements" "$APP/Contents/Helpers/$tool" >/dev/null
done
if [ -d "$AGENT" ]; then
    # A login item, like the app, needs an identity that stays the same across updates.
    if [ $ADHOC = 1 ]; then
        codesign "$@" --options runtime -r='designated => identifier "'"$BUNDLE_ID.phones"'"' "$AGENT" >/dev/null
    else
        codesign "$@" --options runtime "$AGENT" >/dev/null
    fi
fi
# The sandboxed decoder service has its own entitlements (App Sandbox); signed before the app seals it.
XPC="$APP/Contents/XPCServices/Bamboo Decoder.xpc"
if [ -d "$XPC" ]; then
    if [ $ADHOC = 1 ]; then
        codesign "$@" --options runtime --entitlements "$ROOT/app/DecoderService/Decoder.entitlements" \
            -r='designated => identifier "'"$BUNDLE_ID.decoder"'"' "$XPC" >/dev/null
    else
        codesign "$@" --options runtime --entitlements "$ROOT/app/DecoderService/Decoder.entitlements" "$XPC" >/dev/null
    fi
fi
# The sandboxed archive service (BAM-29): its 7zz inherits the service's sandbox, so it is signed
# first, with the inherit entitlements; then the service.
XPC="$APP/Contents/XPCServices/Bamboo Archiver.xpc"
if [ -d "$XPC" ]; then
    codesign "$@" --options runtime --entitlements "$ROOT/app/ArchiverService/SevenZip.entitlements" \
        "$XPC/Contents/MacOS/7zz" >/dev/null
    if [ $ADHOC = 1 ]; then
        codesign "$@" --options runtime --entitlements "$ROOT/app/ArchiverService/Archiver.entitlements" \
            -r='designated => identifier "'"$BUNDLE_ID.archiver"'"' "$XPC" >/dev/null
    else
        codesign "$@" --options runtime --entitlements "$ROOT/app/ArchiverService/Archiver.entitlements" "$XPC" >/dev/null
    fi
fi
# The hardened runtime stops other programs from loading code into Bamboo with dyld variables
# (DYLD_INSERT_LIBRARIES), which would otherwise run with its Full Disk Access. See
# app/Bamboo.entitlements for the one exception.
if [ $ADHOC = 1 ]; then
    codesign "$@" --options runtime --entitlements "$ROOT/app/Bamboo.entitlements" \
        -r='designated => identifier "'"$BUNDLE_ID"'"' "$APP" >/dev/null
else
    codesign "$@" --options runtime --entitlements "$ROOT/app/Bamboo.entitlements" "$APP" >/dev/null
fi
codesign --verify --strict "$APP"
echo "Signed $APP"
