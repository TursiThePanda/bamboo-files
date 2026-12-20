#!/bin/zsh
# BAM-56: GUI test of Bamboo through the Accessibility API (AXUIElement). Builds a fresh app and the
# small runner (app/Tests/UI/main.swift), makes a folder of test files, and walks the scenarios:
#   1. open the folder, select a file, ⌘I shows the inspector (preview pane) for it
# It OPENS WINDOWS on this Mac and presses keys in them: run it only when nobody works at the
# machine, and never from the Ailurus waker. The program that runs it (Terminal...) needs
# Accessibility (System Settings > Privacy & Security > Accessibility); without it the runner stops
# at once and says so. On a failure a screenshot and a dump of the windows go to build/ui-test/.
# It builds and runs "Bamboo Files Dev" (build.sh --dev, bundle id cz.red-panda.bamboo.dev), which
# has its own preferences: the installed Bamboo and its settings are never touched, and it may be
# running meanwhile. At the end only the copy this test started is quit, by its pid.
# Usage: scripts/ui-test.sh [--no-build]    (--no-build reuses build/Bamboo Files Dev.app)
#        scripts/ui-test.sh --compile-only  (builds app and runner, runs nothing)
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/ui-test"
APP="$ROOT/build/Bamboo Files Dev.app"

[[ "${1:-}" == --no-build ]] || "$ROOT/scripts/build.sh" --dev
[[ -d "$APP" ]] || { echo "no $APP: run scripts/build.sh --dev first" >&2; exit 1; }

# Inside a sandbox swiftc cannot nest sandbox-exec for macros (see build.sh).
SWIFTC_EXTRA=(${=BAMBOO_SWIFTC_FLAGS:-})
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SWIFTC_EXTRA=(-disable-sandbox $SWIFTC_EXTRA)
mkdir -p "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 5 -target arm64-apple-macos26.0 \
    "$ROOT/app/Tests/UI/main.swift" -o "$OUT/ui-test"
[[ "${1:-}" == --compile-only ]] && { echo "Built $OUT/ui-test (not run)"; exit 0; }

# macOS mktemp ignores TMPDIR unless the template says where.
FILES="$(mktemp -d "${TMPDIR:-/tmp}/bamboo-ui-test.XXXXXX")"
print hello > "$FILES/alpha.txt"
print hello > "$FILES/beta.txt"
mkdir "$FILES/gamma"

# Known state for the run, written to the Dev app's own preferences only.
ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
[[ "$ID" == *.dev ]] || { echo "$APP has bundle id $ID, not a .dev one: refusing to touch its preferences" >&2; exit 1; }
PIDFILE="$FILES.pid"
cleanup() {
    # Quit the copy this test started (by pid, never by name: both apps are "Bamboo Files"),
    # wait for it, then force it.
    local pid; pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        for i in {1..50}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        kill -9 "$pid" 2>/dev/null || true
    fi
    rm -rf "$FILES" "$PIDFILE"
}
trap cleanup EXIT
trap "exit 130" INT
trap "exit 143" TERM
trap "exit 129" HUP
defaults write "$ID" showPreview -bool NO
defaults delete "$ID" inspectorFolded 2>/dev/null || true
defaults write "$ID" defaultViewMode -string details   # the list view; a new folder has no view of its own

rm -f "$OUT"/*.png(N)   # (N): an empty folder is no error in zsh
"$OUT/ui-test" "$APP" "$FILES" "$OUT" "$PIDFILE"
