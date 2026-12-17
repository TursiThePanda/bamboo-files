#!/bin/zsh
# BAM-56: GUI test of Bamboo through the Accessibility API (AXUIElement). Builds a fresh app and the
# small runner (app/Tests/UI/main.swift), makes a folder of test files, and walks the scenarios:
#   1. open the folder, select a file, ⌘I shows the inspector (preview pane) for it
# It OPENS WINDOWS on this Mac and presses keys in them: run it only when nobody works at the
# machine, and never from the Ailurus waker. The program that runs it (Terminal...) needs
# Accessibility (System Settings > Privacy & Security > Accessibility); without it the runner stops
# at once and says so. On a failure a screenshot and a dump of the windows go to build/ui-test/.
# The debug app shares the bundle id and the preferences of the installed Bamboo: the script
# refuses to run while a Bamboo is open, sets showPreview=NO, no folded inspector sections and the list view
# for the run, and puts the three values back afterwards (also on INT/TERM/HUP, not on SIGKILL).
# Usage: scripts/ui-test.sh [--no-build]    (--no-build reuses build/Bamboo Files.app)
#        scripts/ui-test.sh --compile-only  (builds app and runner, runs nothing)
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/ui-test"
APP="$ROOT/build/Bamboo Files.app"

if [[ "${1:-}" != --compile-only ]] && pgrep -x "Bamboo Files" >/dev/null; then
    echo "Bamboo Files is running: quit it first (the test shares its preferences)" >&2; exit 1
fi
[[ "${1:-}" == --no-build ]] || "$ROOT/scripts/build.sh" --debug
[[ -d "$APP" ]] || { echo "no $APP: run scripts/build.sh first" >&2; exit 1; }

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

# Known preferences for the run; the user's own come back on exit.
ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
SAVED_PREVIEW="$(defaults read "$ID" showPreview 2>/dev/null || true)"
SAVED_FOLDED="$(defaults read "$ID" inspectorFolded 2>/dev/null || true)"
SAVED_VIEW="$(defaults read "$ID" defaultViewMode 2>/dev/null || true)"
restore() {
    # The app may still be quitting (or running, after an interrupt): wait for it, then force it,
    # so it cannot overwrite the restored values.
    pkill -x "Bamboo Files" 2>/dev/null || true
    for i in {1..50}; do pgrep -x "Bamboo Files" >/dev/null || break; sleep 0.1; done
    pkill -9 -x "Bamboo Files" 2>/dev/null || true
    rm -rf "$FILES"
    if [[ -n "$SAVED_PREVIEW" ]]; then defaults write "$ID" showPreview -bool "$([[ $SAVED_PREVIEW == 1 ]] && echo YES || echo NO)"
    else defaults delete "$ID" showPreview 2>/dev/null || true; fi
    if [[ -n "$SAVED_FOLDED" ]]; then defaults write "$ID" inspectorFolded -string "$SAVED_FOLDED"
    else defaults delete "$ID" inspectorFolded 2>/dev/null || true; fi
    if [[ -n "$SAVED_VIEW" ]]; then defaults write "$ID" defaultViewMode -string "$SAVED_VIEW"
    else defaults delete "$ID" defaultViewMode 2>/dev/null || true; fi
}
trap restore EXIT
trap "exit 130" INT
trap "exit 143" TERM
trap "exit 129" HUP
defaults write "$ID" showPreview -bool NO
defaults delete "$ID" inspectorFolded 2>/dev/null || true
defaults write "$ID" defaultViewMode -string details   # the list view; a new folder has no view of its own

rm -f "$OUT"/*.png(N)   # (N): an empty folder is no error in zsh
"$OUT/ui-test" "$APP" "$FILES" "$OUT"
