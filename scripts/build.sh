#!/bin/sh
# Builds "build/Bamboo Files.app" (arm64, ad-hoc signed).
# Usage: scripts/build.sh [--debug] [--dmg]
#   --dmg  also makes build/Bamboo-Files-<version>.dmg and its .sha256 (what a release ships)
# BAMBOO_FEED_URL and BAMBOO_ED_KEY point the updater at another feed and key (local tests).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
APP="$BUILD/Bamboo Files.app"
VERSION=$(cat "$ROOT/VERSION")
BUILDNUM=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 0)
OPT="-O"
DMG=0
# Inside a sandbox (the Ailurus waker's) swiftc must not start its own sandbox-exec for macro
# plugins: macOS cannot nest them, and the outer sandbox still applies. A sandbox is recognised by
# sandbox-exec failing to start; BAMBOO_SWIFTC_FLAGS adds any other flags. Outside nothing changes.
SANDBOXED=0
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SANDBOXED=1
SWIFTC_EXTRA=${BAMBOO_SWIFTC_FLAGS:-}
[ $SANDBOXED = 1 ] && SWIFTC_EXTRA="-disable-sandbox $SWIFTC_EXTRA"
for arg in "$@"; do
    case $arg in
        --debug) OPT="-Onone -g" ;;
        --dmg) DMG=1 ;;
        *) echo "unknown option $arg" >&2; exit 2 ;;
    esac
done

# Sparkle, the update framework (https://sparkle-project.org). The feed is the appcast.xml of
# the latest GitHub release; every update must be signed with the EdDSA key whose public half
# is in app/sparkle-public-key.txt.
SPARKLE_VER=2.10.1
SPARKLE_SHA256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
FEED_URL=${BAMBOO_FEED_URL:-https://github.com/TursiThePanda/bamboo-files/releases/latest/download/appcast.xml}
ED_KEY=${BAMBOO_ED_KEY:-$(cat "$ROOT/app/sparkle-public-key.txt" 2>/dev/null || true)}
if [ -z "$ED_KEY" ] && [ $DMG = 1 ]; then
    echo "app/sparkle-public-key.txt is missing: a release without it could never be updated" >&2
    exit 1
fi

SPK="$BUILD/sparkle"
if [ ! -d "$SPK/Sparkle.framework" ]; then
    mkdir -p "$BUILD/downloads"
    txz="$BUILD/downloads/Sparkle-$SPARKLE_VER.tar.xz"
    [ -f "$txz" ] || curl -fsSL -o "$txz" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VER/Sparkle-$SPARKLE_VER.tar.xz"
    if [ "$(shasum -a 256 "$txz" | cut -d' ' -f1)" != $SPARKLE_SHA256 ]; then
        rm -f "$txz"; echo "Sparkle checksum mismatch" >&2; exit 1
    fi
    rm -rf "$SPK" && mkdir -p "$SPK"
    tar -xJf "$txz" -C "$SPK"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

echo "Compiling Bamboo $VERSION ($BUILDNUM)"
# The compiler also lists every localizable string it meets (.stringsdata); see "Translations" below.
STRINGS="$BUILD/strings"
rm -rf "$STRINGS" && mkdir -p "$STRINGS/app" "$STRINGS/agent"
# shellcheck disable=SC2086
swiftc $OPT $SWIFTC_EXTRA -parse-as-library -swift-version 5 -strict-concurrency=complete -target arm64-apple-macos26.0 \
    -emit-localized-strings -emit-localized-strings-path "$STRINGS/app" \
    -framework NetFS -framework Quartz -framework QuickLookThumbnailing \
    -F "$SPK" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "$ROOT"/app/Sources/*.swift "$ROOT/app/DecoderService/DecoderProtocol.swift" -o "$APP/Contents/MacOS/Bamboo Files"
ditto "$SPK/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# Android phones: Droidmount's programs (simple-mtpfs, android-automount, fskit-probe), unchanged,
# built by Droidmount's own script from its checkout (DROIDMOUNT_SRC, by default next to this
# one), plus Bamboo Phones, the background app that runs them. See DESIGN.md "Droidmount".
DROIDMOUNT=${DROIDMOUNT_SRC:-$ROOT/../Droidmount}
PHONES=0
# Droidmount's programs link libfuse3, so they need macFUSE on the build machine (a release
# always has it). Without it a local build still opens phones through mtp-session below.
FUSE=0
[ -d /usr/local/include/fuse3 ] && FUSE=1
if [ -x "$DROIDMOUNT/scripts/build-helpers.sh" ] && [ $FUSE = 1 ]; then
    # A release ships exactly the Droidmount commit named in droidmount.ref.
    PINNED=$(cat "$ROOT/droidmount.ref")
    USED=$(git -C "$DROIDMOUNT" rev-parse HEAD 2>/dev/null || echo unknown)
    if [ "$USED" != "$PINNED" ]; then
        if [ $DMG = 1 ]; then
            echo "Droidmount checkout is at $USED, droidmount.ref says $PINNED" >&2
            exit 1
        fi
        echo "Note: Droidmount checkout is at $USED, not the pinned $PINNED"
    fi
    if [ $DMG = 1 ] && [ -n "$(git -C "$DROIDMOUNT" status --porcelain --untracked-files=no)" ]; then
        echo "Droidmount checkout has uncommitted changes: a release must ship the pinned source" >&2
        exit 1
    fi
    "$DROIDMOUNT/scripts/build-helpers.sh"
    mkdir -p "$APP/Contents/Helpers"
    for tool in simple-mtpfs android-automount fskit-probe; do
        cp "$DROIDMOUNT/build/bin/$tool" "$APP/Contents/Helpers/"
    done
    cp "$DROIDMOUNT/LICENSE" "$APP/Contents/Resources/Droidmount-LICENSE.txt"
    git -C "$DROIDMOUNT" log -1 --format='Droidmount commit %H (%cs), https://github.com/TursiThePanda/droidmount' \
        > "$APP/Contents/Resources/Droidmount-source.txt" 2>/dev/null || true
    AGENT="$APP/Contents/Library/LoginItems/Bamboo Phones.app"
    mkdir -p "$AGENT/Contents/MacOS" "$AGENT/Contents/Resources"
    # shellcheck disable=SC2086
    swiftc $OPT $SWIFTC_EXTRA -parse-as-library -swift-version 5 -strict-concurrency=complete -target arm64-apple-macos26.0 \
        -emit-localized-strings -emit-localized-strings-path "$STRINGS/agent" \
        "$ROOT"/app/PhoneAgent/*.swift -o "$AGENT/Contents/MacOS/Bamboo Phones"
    sed -e "s/@VERSION@/$VERSION/g" "$ROOT/app/PhoneAgent/Info.plist" > "$AGENT/Contents/Info.plist"
    PHONES=1
elif [ $DMG = 1 ]; then
    echo "no Droidmount checkout at $DROIDMOUNT or no macFUSE: a release must open phones as a disk" >&2
    exit 1
elif [ $FUSE = 0 ]; then
    echo "No macFUSE on this Mac: building without phones as a disk (Bamboo still browses them)"
else
    echo "No Droidmount checkout at $DROIDMOUNT: building without phones as a disk"
fi

# Phones without macFUSE: mtp-session lets Bamboo browse a phone over MTP itself (MTP.swift,
# app/MTPHelper). Needs no Droidmount checkout and no macFUSE on the build machine.
"$ROOT/scripts/build-mtp.sh"
mkdir -p "$APP/Contents/Helpers"
cp "$ROOT/build/mtp/bin/mtp-session" "$APP/Contents/Helpers/"

# Translations. app/Localizable.xcstrings holds every language for the app and Bamboo Phones;
# app/InfoPlist.xcstrings the texts macOS shows from Info.plist. The build adds strings new in
# the source to the catalog (marking removed ones stale, as Xcode does), then compiles one
# <language>.lproj per language into each bundle.
if [ $PHONES = 1 ]; then
    xcrun xcstringstool sync "$ROOT/app/Localizable.xcstrings" --stringsdata "$STRINGS"/app/*.stringsdata "$STRINGS"/agent/*.stringsdata
else
    xcrun xcstringstool sync "$ROOT/app/Localizable.xcstrings" --stringsdata "$STRINGS"/app/*.stringsdata --skip-marking-strings-stale
fi
for bundle in "$APP" ${AGENT:+"$AGENT"}; do
    xcrun xcstringstool compile "$ROOT/app/Localizable.xcstrings" --output-directory "$bundle/Contents/Resources"
done
xcrun xcstringstool compile "$ROOT/app/InfoPlist.xcstrings" --output-directory "$APP/Contents/Resources"

# 7-Zip (official, unmodified) for 7z, encrypted archives and RAR; see app/Tools/README.md.
# It parses every archive Bamboo opens, so a changed binary must stop the build.
SEVENZIP_SHA256=56cf8eb2fdc6f9c0ac5d7a3cd238505814ac8ed6b88a7c64a7e3256036252c60
if [ "$(shasum -a 256 "$ROOT/app/Tools/7zz" | cut -d' ' -f1)" != "$SEVENZIP_SHA256" ]; then
    echo "app/Tools/7zz does not match the checksum in build.sh (see app/Tools/README.md)" >&2
    exit 1
fi
cp "$ROOT/app/Tools/7zz" "$APP/Contents/MacOS/7zz"
cp "$ROOT/app/Tools/7-Zip-License.txt" "$APP/Contents/Resources/"
cp "$ROOT/LICENSE" "$ROOT/NOTICE.md" "$APP/Contents/Resources/"
# Help > Bamboo Files Help reads the same pages GitHub shows.
mkdir -p "$APP/Contents/Resources/Help"
cp "$ROOT"/docs/help/*.md "$APP/Contents/Resources/Help/"
for dir in "$ROOT"/docs/help/*/; do
    [ -d "$dir" ] || continue
    lang=$(basename "$dir")
    mkdir -p "$APP/Contents/Resources/Help/$lang"
    cp "$dir"*.md "$APP/Contents/Resources/Help/$lang/"
done
cp "$SPK/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"

sed -e "s/@VERSION@/$VERSION/g" -e "s|@FEED_URL@|$FEED_URL|g" -e "s|@ED_KEY@|$ED_KEY|g" "$ROOT/app/Info.plist" > "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION.$BUILDNUM" "$APP/Contents/Info.plist"

# Icon: the layered Icon Composer icon app/AppIcon.icon (follows light, dark, clear and tinted)
# needs Xcode's actool. Without Xcode the flat app/AppIcon-1024.png is used.
# actool needs CoreSimulatorService, which a sandbox blocks: the flat icon is used there.
if [ $SANDBOXED = 0 ] && xcrun --find actool >/dev/null 2>&1; then
    rm -rf "$BUILD/actool" && mkdir -p "$BUILD/actool"
    xcrun actool "$ROOT/app/AppIcon.icon" --compile "$BUILD/actool" --platform macosx \
        --minimum-deployment-target 26.0 --app-icon AppIcon --target-device mac \
        --output-partial-info-plist "$BUILD/actool/partial.plist" >/dev/null
    cp "$BUILD/actool/Assets.car" "$BUILD/actool/AppIcon.icns" "$APP/Contents/Resources/"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Set :CFBundleIconName AppIcon" "$APP/Contents/Info.plist"
elif [ $SANDBOXED = 1 ]; then
    # sips and iconutil write to the user temp folder (not TMPDIR), which a sandbox blocks.
    echo "sandbox: building without an app icon"
else
    echo "actool not found (no Xcode): using the flat icon"
    ICONSET="$BUILD/AppIcon.iconset"
    rm -rf "$ICONSET" && mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        d=$((s * 2))
        sips -z $s $s "$ROOT/app/AppIcon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $d $d "$ROOT/app/AppIcon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

if [ $PHONES = 1 ] && [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
    cp "$APP/Contents/Resources/AppIcon.icns" "$AGENT/Contents/Resources/"
    [ -f "$APP/Contents/Resources/Assets.car" ] && cp "$APP/Contents/Resources/Assets.car" "$AGENT/Contents/Resources/"
fi

xattr -cr "$APP"
codesign --force --sign - "$APP/Contents/MacOS/7zz" >/dev/null
codesign --force --sign - --options runtime "$APP/Contents/Helpers/"* >/dev/null
# The sandboxed decoder service (BAM-8, stage 1: empty, nothing calls it yet); signed by its own
# script, so before the app, which seals it.
OPT="$OPT" "$ROOT/scripts/build-decoder.sh" "$APP/Contents/XPCServices"
if [ $PHONES = 1 ]; then
    # A login item, like the app, needs an identity that stays the same across updates.
    codesign --force --sign - -r='designated => identifier "cz.red-panda.bamboo.phones"' "$AGENT" >/dev/null
fi
# Sparkle checks that an update is signed "the same" as the running app. An ad-hoc signature's
# default requirement is the cdhash, which changes with every build, so the requirement is
# pinned to the bundle identifier.
# The hardened runtime stops other programs from loading code into Bamboo with dyld variables
# (DYLD_INSERT_LIBRARIES), which would otherwise run with its Full Disk Access. See
# app/Bamboo.entitlements for the one exception.
codesign --force --sign - --options runtime --entitlements "$ROOT/app/Bamboo.entitlements" \
    -r='designated => identifier "cz.red-panda.bamboo"' "$APP" >/dev/null
echo "Built $APP"

[ $DMG = 1 ] || exit 0
stage=$(mktemp -d "${TMPDIR:-/tmp}/bamboo-dmg.XXXXXX")
cp -R "$APP" "$stage/"
ln -s /Applications "$stage/Applications"
cp "$ROOT/docs/First launch.txt" "$stage/"
dmg="$BUILD/Bamboo-Files-$VERSION.dmg"
rm -f "$dmg"
hdiutil create -volname "Bamboo Files $VERSION" -srcfolder "$stage" -format UDZO -ov "$dmg" >/dev/null
rm -rf "$stage"
# The checksum file names only the file, not the local path.
(cd "$BUILD" && shasum -a 256 "$(basename "$dmg")" | tee "$(basename "$dmg").sha256")
echo "Built $dmg"
