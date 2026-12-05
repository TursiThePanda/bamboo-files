#!/bin/sh
# Builds "build/Bamboo Files.app" (arm64, ad-hoc signed). Usage: scripts/build.sh [--debug]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
APP="$BUILD/Bamboo Files.app"
VERSION=$(cat "$ROOT/VERSION")
BUILDNUM=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 0)
OPT="-O"
[ "${1:-}" = "--debug" ] && OPT="-Onone -g"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling Bamboo $VERSION ($BUILDNUM)"
# shellcheck disable=SC2086
swiftc $OPT -parse-as-library -swift-version 5 -target arm64-apple-macos26.0 \
    -framework NetFS -framework Quartz -framework QuickLookThumbnailing \
    "$ROOT"/app/Sources/*.swift -o "$APP/Contents/MacOS/Bamboo"

# 7-Zip (official, unmodified) for 7z, encrypted archives and RAR; see app/Tools/README.md.
cp "$ROOT/app/Tools/7zz" "$APP/Contents/MacOS/7zz"
cp "$ROOT/app/Tools/7-Zip-License.txt" "$APP/Contents/Resources/"

sed -e "s/@VERSION@/$VERSION/g" "$ROOT/app/Info.plist" > "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION.$BUILDNUM" "$APP/Contents/Info.plist"

# Icon: the layered Icon Composer icon app/AppIcon.icon (follows light, dark, clear and tinted)
# needs Xcode's actool. Without Xcode the flat app/AppIcon-1024.png is used.
if xcrun --find actool >/dev/null 2>&1; then
    rm -rf "$BUILD/actool" && mkdir -p "$BUILD/actool"
    xcrun actool "$ROOT/app/AppIcon.icon" --compile "$BUILD/actool" --platform macosx \
        --minimum-deployment-target 26.0 --app-icon AppIcon --target-device mac \
        --output-partial-info-plist "$BUILD/actool/partial.plist" >/dev/null
    cp "$BUILD/actool/Assets.car" "$BUILD/actool/AppIcon.icns" "$APP/Contents/Resources/"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Set :CFBundleIconName AppIcon" "$APP/Contents/Info.plist"
else
    echo "actool not found (no Xcode): using the flat icon"
    ICONSET="$BUILD/AppIcon.iconset"
    rm -rf "$ICONSET" && mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s "$ROOT/app/AppIcon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        d=$((s * 2))
        sips -z $d $d "$ROOT/app/AppIcon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

xattr -cr "$APP"
codesign --force --sign - "$APP/Contents/MacOS/7zz" >/dev/null
codesign --force --sign - -r='designated => identifier "cz.red-panda.bamboo"' "$APP" >/dev/null
echo "Built $APP"
