#!/bin/sh
# Builds build/Bamboo.app (arm64, ad-hoc signed). Usage: scripts/build.sh [--debug]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
APP="$BUILD/Bamboo.app"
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

sed -e "s/@VERSION@/$VERSION/g" "$ROOT/app/Info.plist" > "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION.$BUILDNUM" "$APP/Contents/Info.plist"

# Temporary icon from the first draft until the final layered icon exists.
ICONSET="$BUILD/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z $s $s "$ROOT/app/AppIcon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d "$ROOT/app/AppIcon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

xattr -cr "$APP"
codesign --force --sign - -r='designated => identifier "cz.red-panda.bamboo"' "$APP" >/dev/null
echo "Built $APP"
