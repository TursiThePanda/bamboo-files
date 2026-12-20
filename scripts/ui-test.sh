#!/bin/zsh
# BAM-56, BAM-107: GUI test of Bamboo through the Accessibility API (AXUIElement). Builds a fresh app
# and the small runner (app/Tests/UI/main.swift) and walks the scenarios, each with its own folder of
# test files and its own fresh copy of the app, so a failure in one does not stop the next:
#   inspector      open the folder, select a file, ⌘I shows the inspector (preview pane) for it
#   rename         File > Rename on a file, a new name, Return: the disk and the window follow
#   copy-conflict  two panes, Copy to Other Pane over a file with other content, Keep Both
#   context-menu   the context menu of a file through AXShowMenu, its items checked, Esc, nothing run
# At the end a summary; exit 1 when any scenario failed. The clipboard is not touched.
# It OPENS WINDOWS on this Mac and presses keys in them: run it only when nobody works at the
# machine, and never from the Ailurus waker. The program that runs it (Terminal...) needs
# Accessibility (System Settings > Privacy & Security > Accessibility); without it the runner stops
# at once and says so. On a failure a screenshot and a dump of the windows, one pair per scenario,
# go to build/ui-test/.
# It builds and runs "Bamboo Files Dev" (build.sh --dev, bundle id cz.red-panda.bamboo.dev), which
# has its own preferences: the installed Bamboo and its settings are never touched, and it may be
# running meanwhile. Each scenario quits the copy it started; at the end this script stops it by pid
# if one is left, and only while that pid still belongs to the Dev app.
# Usage: scripts/ui-test.sh [--no-build] [scenario ...]
#        (--no-build reuses build/Bamboo Files Dev.app; scenarios named: only those, in that order
#         of the list above, e.g. scripts/ui-test.sh rename context-menu)
#        scripts/ui-test.sh --compile-only  (builds app and runner, runs nothing)
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/ui-test"
APP="$ROOT/build/Bamboo Files Dev.app"

BUILD=1; COMPILE_ONLY=0; SCENARIOS=()
for arg in "$@"; do
    case "$arg" in
        --no-build) BUILD=0 ;;
        --compile-only) COMPILE_ONLY=1 ;;
        -*) echo "unknown option $arg" >&2; exit 2 ;;
        *) SCENARIOS+=("$arg") ;;
    esac
done

if (( BUILD )); then "$ROOT/scripts/build.sh" --dev; fi
[[ -d "$APP" ]] || { echo "no $APP: run scripts/build.sh --dev first" >&2; exit 1; }

# Inside a sandbox swiftc cannot nest sandbox-exec for macros (see build.sh).
SWIFTC_EXTRA=(${=BAMBOO_SWIFTC_FLAGS:-})
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SWIFTC_EXTRA=(-disable-sandbox $SWIFTC_EXTRA)
mkdir -p "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 5 -target arm64-apple-macos26.0 \
    "$ROOT/app/Tests/UI/main.swift" -o "$OUT/ui-test"
if (( COMPILE_ONLY )); then echo "Built $OUT/ui-test (not run)"; exit 0; fi

# macOS mktemp ignores TMPDIR unless the template says where. The runner makes a folder per scenario in it.
FILES="$(mktemp -d "${TMPDIR:-/tmp}/bamboo-ui-test.XXXXXX")"

# The runner writes the Dev app's own preferences before each scenario; here only the check that this is the Dev app.
ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
[[ "$ID" == *.dev ]] || { echo "$APP has bundle id $ID, not a .dev one: refusing to touch its preferences" >&2; exit 1; }
PIDFILE="$FILES.pid"
cleanup() {
    # Quit a copy this test left running (by pid, never by name: both apps are "Bamboo Files"), wait
    # for it, then force it. Only while the pid still is the Dev app: the runner quits each copy
    # itself, and a number that is gone may belong to another program by now.
    local pid; pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    mine() { [[ "$(ps -p "$pid" -o command= 2>/dev/null)" == "$APP/Contents/MacOS/"* ]]; }
    if [[ -n "$pid" ]] && mine; then
        kill "$pid" 2>/dev/null || true
        for i in {1..50}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        if mine; then kill -9 "$pid" 2>/dev/null || true; fi
    fi
    rm -rf "$FILES" "$PIDFILE"
}
trap cleanup EXIT
trap "exit 130" INT
trap "exit 143" TERM
trap "exit 129" HUP

rm -f "$OUT"/*.png(N) "$OUT"/*.txt(N)   # (N): an empty folder is no error in zsh
"$OUT/ui-test" "$APP" "$FILES" "$OUT" "$PIDFILE" "${SCENARIOS[@]}"
