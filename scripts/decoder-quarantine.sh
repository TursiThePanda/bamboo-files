#!/bin/sh
# BAM-8 stage 2, step 1: does the sandboxed ad-hoc decoder service start in an app that carries the
# download quarantine, runs translocated, or was replaced the way Sparkle replaces it?
# Needs a Mac outside the waker's sandbox (launchd lookups). Prints one line per case.
# Usage: scripts/decoder-quarantine.sh
set -eu
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || { echo "needs a normal login session (not the waker sandbox): skipped" >&2; exit 77; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SPIKE="$ROOT/build/decoder-spike/Spike.app"
[ -d "$SPIKE" ] || "$ROOT/scripts/decoder-spike.sh" >/dev/null
W=$(mktemp -d "${TMPDIR:-/tmp}/decoder-quarantine.XXXXXX")
trap 'rm -rf "$W"' EXIT
Q='0083;00000000;Safari;'
run() { # name app
    out=$("$2/Contents/MacOS/Spike" "$ROOT/VERSION" 2>&1) || true
    if printf '%s' "$out" | grep -q 'FAIL'; then r=FAIL; else r=ok; fi
    printf '%-34s %s\n' "$1" "$r"
    [ "$r" = ok ] || printf '%s\n' "$out" | sed 's/^/    /'
}
quarantine() { xattr -w com.apple.quarantine "$Q" "$1"; xattr -rw com.apple.quarantine "$Q" "$1"; }

# 1. quarantine on the app and on everything inside it, started from where it is
ditto "$SPIKE" "$W/Q.app"; quarantine "$W/Q.app"
run "quarantined, run in place" "$W/Q.app"

# 2. App Translocation: a quarantined app opened by LaunchServices from Downloads runs from a
#    read-only randomised mount. Opening the app starts it through LaunchServices; the spike
#    binary prints to a file there.
mkdir -p "$W/Downloads"; ditto "$SPIKE" "$W/Downloads/T.app"; quarantine "$W/Downloads/T.app"
/usr/bin/open -W -n --stdout "$W/t.out" --stderr "$W/t.err" "$W/Downloads/T.app" --args "$ROOT/VERSION" || true
if grep -q 'FAIL' "$W/t.out" "$W/t.err" 2>/dev/null || ! grep -q 'cold start' "$W/t.out" 2>/dev/null; then
    echo "translocated (open)                FAIL"; cat "$W/t.out" "$W/t.err" 2>/dev/null | sed 's/^/    /'
else
    echo "translocated (open)                ok"; grep -i 'path\|cold' "$W/t.out" | sed 's/^/    /'
fi

# 3. Sparkle replaces the app bundle: a new ad-hoc build over the old one (same identifier, new
#    cdhash), service running at that moment; then the new app must start the new service.
rm -rf "$W/U.app"; ditto "$SPIKE" "$W/U.app"
run "before replace" "$W/U.app"
"$ROOT/scripts/decoder-spike.sh" >/dev/null   # rebuild: new cdhash for the same identifier
rm -rf "$W/U.app"; ditto "$SPIKE" "$W/U.app"; quarantine "$W/U.app"
run "after replace (new build, quarantine)" "$W/U.app"
echo "done"
