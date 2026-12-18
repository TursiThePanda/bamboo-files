#!/bin/zsh
# Small headless tests: each test file is compiled with the few sources it needs and run.
set -euo pipefail
ROOT="${0:A:h:h}"
# macOS mktemp ignores TMPDIR unless the template says where.
OUT="$(mktemp -d "${TMPDIR:-/tmp}/bamboo-tests.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT

# Inside a sandbox swiftc cannot nest sandbox-exec for macros (see build.sh).
SWIFTC_EXTRA=(${=BAMBOO_SWIFTC_FLAGS:-})
sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1 || SWIFTC_EXTRA=(-disable-sandbox $SWIFTC_EXTRA)

swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Tests/SavedList/main.swift" \
    -o "$OUT/saved-list-tests"
"$OUT/saved-list-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Tests/SafeReplace/main.swift" \
    -o "$OUT/safe-replace-tests"
"$OUT/safe-replace-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Tests/S3ServerCopy/main.swift" \
    -o "$OUT/s3-server-copy-tests"
"$OUT/s3-server-copy-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/Provenance.swift" "$ROOT/app/Tests/DownloadOrigin/main.swift" \
    -o "$OUT/download-origin-tests"
"$OUT/download-origin-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Sources/SavedSearches.swift" "$ROOT/app/Tests/SavedSearches/main.swift" \
    -o "$OUT/saved-searches-tests"
"$OUT/saved-searches-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Sources/ServerGroups.swift" "$ROOT/app/Tests/ServerGroups/main.swift" \
    -o "$OUT/server-groups-tests"
"$OUT/server-groups-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Sources/RenameRules.swift" "$ROOT/app/Tests/RenameRules/main.swift" \
    -o "$OUT/rename-rules-tests"
"$OUT/rename-rules-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ConflictCompare.swift" "$ROOT/app/Tests/ConflictCompare/main.swift" \
    -o "$OUT/conflict-compare-tests"
"$OUT/conflict-compare-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FolderMerge.swift" "$ROOT/app/Tests/FolderMerge/main.swift" \
    -o "$OUT/folder-merge-tests"
"$OUT/folder-merge-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FolderMerge.swift" "$ROOT/app/Sources/RemoteMerge.swift" "$ROOT/app/Tests/RemoteMerge/main.swift" \
    -o "$OUT/remote-merge-tests"
"$OUT/remote-merge-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" \
    "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/RemoteServers/Loopback.swift" "$ROOT/app/Tests/RemoteServers/main.swift" \
    -o "$OUT/remote-servers-tests"
"$OUT/remote-servers-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/RemoteServers/Loopback.swift" "$ROOT/app/Tests/RemoteSearch/main.swift" \
    -o "$OUT/remote-search-tests"
"$OUT/remote-search-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ServerSearch.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/ServerSearch/main.swift" \
    -o "$OUT/server-search-tests"
"$OUT/server-search-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FolderWalk.swift" "$ROOT/app/Sources/FolderSize.swift" "$ROOT/app/Sources/DiskTree.swift" "$ROOT/app/Sources/TreemapLayout.swift" "$ROOT/app/Tests/DiskTree/main.swift" \
    -o "$OUT/disk-tree-tests"
"$OUT/disk-tree-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/DiskTree.swift" "$ROOT/app/Sources/FolderWalk.swift" "$ROOT/app/Sources/FolderSize.swift" "$ROOT/app/Sources/TreemapLayout.swift" "$ROOT/app/Tests/Treemap/main.swift" \
    -o "$OUT/treemap-tests"
"$OUT/treemap-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/MTPClient.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/MTPThumb/main.swift" \
    -o "$OUT/mtp-thumb-tests"
"$OUT/mtp-thumb-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/MTPClient.swift" "$ROOT/app/Sources/MTPThumbs.swift" "$ROOT/app/Sources/MTPVideo.swift" "$ROOT/app/DecoderService/DecoderProtocol.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/MTPThumbs/main.swift" \
    -o "$OUT/mtp-thumbs-tests"
"$OUT/mtp-thumbs-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/DecoderService/DocumentDecoding.swift" "$ROOT/app/DecoderService/ImageDecoding.swift" "$ROOT/app/DecoderService/DecoderProtocol.swift" "$ROOT/app/Tests/RangedReader/main.swift" \
    -o "$OUT/ranged-reader-tests"
"$OUT/ranged-reader-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/DecoderService/ImageDecoding.swift" "$ROOT/app/Tests/ImageDecoding/main.swift" \
    -o "$OUT/image-decoding-tests"
"$OUT/image-decoding-tests" "$OUT"

# The app must not parse media itself (DESIGN.md, sandboxed decoder service): the service does, and
# only AVPlayer (AVKit, to play a video) opens a file in the app.
if grep -rnE "AVURLAsset|AVAssetImageGenerator|AVAssetReader|import AVFoundation" "$ROOT/app/Sources" | grep -v "DecoderClient.swift"; then
    echo "media parsing in the app: use DecoderClient.mediaInfo / mediaPoster" >&2
    exit 1
fi

# JobWorker.run() is on a worker thread: MainActor.assumeIsolated there traps (BAM-63). Job fields are
# copied in init (called on the main thread); anything later hops with DispatchQueue.main first.
if grep -n "assumeIsolated" "$ROOT/app/Sources/JobWorker.swift" | grep -v "self\.[a-zA-Z]* = MainActor" | grep -v "DispatchQueue.main"; then
    echo "JobWorker: assumeIsolated off the main thread: copy the value in init instead" >&2
    exit 1
fi
