#!/bin/sh
# Makes build/Bamboo-Files-<version>.dmg and its .sha256 from build/Bamboo Files.app.
# Usage: scripts/make-dmg.sh   (build.sh --dmg runs it; the release workflow runs it again
# after signing the app with the release identity)
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
APP="$BUILD/Bamboo Files.app"
VERSION=$(cat "$ROOT/VERSION")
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
