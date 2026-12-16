#!/bin/zsh
# BAM-56: GUI test of Bamboo through the Accessibility API (AXUIElement). Builds a fresh app and the
# small runner (app/Tests/UI/main.swift), makes a folder of test files, and walks the scenarios:
#   1. open the folder, select a file, ⌘I opens its Get Info window
# It OPENS WINDOWS on this Mac and presses keys in them: run it only when nobody works at the
# machine, and never from the Ailurus waker. The program that runs it (Terminal...) needs
# Accessibility (System Settings > Privacy & Security > Accessibility); without it the runner stops
# at once and says so. On a failure a screenshot and a dump of the windows go to build/ui-test/.
# Usage: scripts/ui-test.sh [--no-build]    (--no-build reuses build/Bamboo Files.app)
#        scripts/ui-test.sh --compile-only  (builds app and runner, runs nothing)
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/ui-test"
APP="$ROOT/build/Bamboo Files.app"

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
trap 'rm -rf "$FILES"' EXIT
print hello > "$FILES/alpha.txt"
print hello > "$FILES/beta.txt"
mkdir "$FILES/gamma"

rm -f "$OUT"/*.png
"$OUT/ui-test" "$APP" "$FILES" "$OUT"
