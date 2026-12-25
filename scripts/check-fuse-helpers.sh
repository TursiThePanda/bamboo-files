#!/bin/sh
# Checks that the programs which load macFUSE's libfuse3 may do so in a signed "Bamboo Files.app":
# each must carry the entitlement and, with macFUSE installed, must start.
# Usage: scripts/check-fuse-helpers.sh <path to Bamboo Files.app>
set -eu
APP=${1:?usage: check-fuse-helpers.sh <Bamboo Files.app>}
for tool in simple-mtpfs fskit-probe; do
    bin="$APP/Contents/Helpers/$tool"
    if [ ! -f "$bin" ]; then echo "$tool is not in the app" >&2; exit 1; fi
    if ! codesign -d --entitlements - --xml "$bin" 2>/dev/null | grep -q disable-library-validation; then
        echo "$tool is signed without disable-library-validation: it cannot load libfuse3" >&2; exit 1
    fi
    [ -f /usr/local/lib/libfuse3.4.dylib ] || { echo "$tool: entitlement ok (no macFUSE here, not started)"; continue; }
    # Without arguments both end at once, one with its usage. Only a library that dyld refuses counts.
    out=$("$bin" 2>&1 </dev/null) || true
    case $out in
        *"Library not loaded"*) echo "$tool does not start:" >&2; echo "$out" >&2; exit 1 ;;
    esac
    echo "$tool starts"
done
