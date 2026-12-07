#!/bin/zsh
# Small headless tests: each test file is compiled with the few sources it needs and run.
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

swiftc -swift-version 5 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Tests/SavedList/main.swift" \
    -o "$OUT/saved-list-tests"
"$OUT/saved-list-tests"
