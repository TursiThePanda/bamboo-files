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

python3 -I "$ROOT/scripts/check-localizations.py"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Tests/SavedList/main.swift" \
    -o "$OUT/saved-list-tests"
"$OUT/saved-list-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/Groups.swift" "$ROOT/app/Tests/Groups/main.swift" \
    -o "$OUT/groups-tests"
"$OUT/groups-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FolderPeek.swift" "$ROOT/app/Sources/MountTable.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Tests/FolderPeek/main.swift" \
    -o "$OUT/folder-peek-tests"
"$OUT/folder-peek-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/HeaderFit.swift" "$ROOT/app/Tests/HeaderFit/main.swift" \
    -o "$OUT/header-fit-tests"
"$OUT/header-fit-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ViewerList.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Tests/ViewerList/main.swift" \
    -o "$OUT/viewer-list-tests"
"$OUT/viewer-list-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Tests/PlainPath/main.swift" \
    -o "$OUT/plain-path-tests"
"$OUT/plain-path-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/VolumeGate.swift" "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Tests/VolumeGate/main.swift" \
    -o "$OUT/volume-gate-tests"
"$OUT/volume-gate-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SafeNumbers.swift" "$ROOT/app/Tests/SafeNumbers/main.swift" \
    -o "$OUT/safe-numbers-tests"
"$OUT/safe-numbers-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/VolumeTrash.swift" "$ROOT/app/Tests/VolumeTrash/main.swift" \
    -o "$OUT/volume-trash-tests"
"$OUT/volume-trash-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/CloudDrives.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Tests/CloudDrives/main.swift" \
    -o "$OUT/cloud-drives-tests"
"$OUT/cloud-drives-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FileStamp.swift" "$ROOT/app/Sources/MountTable.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Tests/FileStamp/main.swift" \
    -o "$OUT/file-stamp-tests"
"$OUT/file-stamp-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ThumbVerdict.swift" "$ROOT/app/Tests/ThumbVerdict/main.swift" \
    -o "$OUT/thumb-verdict-tests"
"$OUT/thumb-verdict-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/LocalNames.swift" "$ROOT/app/Tests/LocalNames/main.swift" \
    -o "$OUT/local-names-tests"
"$OUT/local-names-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/LazyMenu.swift" "$ROOT/app/Sources/ThumbnailJob.swift" "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Tests/LazyMenu/main.swift" \
    -o "$OUT/lazy-menu-tests"
"$OUT/lazy-menu-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FileIcons.swift" "$ROOT/app/Sources/ThumbnailJob.swift" "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Tests/FileIcons/main.swift" \
    -o "$OUT/file-icons-tests"
"$OUT/file-icons-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/EscapeUp.swift" "$ROOT/app/Tests/EscapeUp/main.swift" \
    -o "$OUT/escape-up-tests"
"$OUT/escape-up-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AddressWidth.swift" "$ROOT/app/Tests/AddressWidth/main.swift" \
    -o "$OUT/address-width-tests"
"$OUT/address-width-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AlertKeys.swift" "$ROOT/app/Tests/AlertKeys/main.swift" \
    -o "$OUT/alert-keys-tests"
"$OUT/alert-keys-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/NameExtension.swift" "$ROOT/app/Tests/NameExtension/main.swift" \
    -o "$OUT/name-extension-tests"
"$OUT/name-extension-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/PictureOpener.swift" "$ROOT/app/Tests/PictureOpener/main.swift" \
    -o "$OUT/picture-opener-tests"
"$OUT/picture-opener-tests"

# #124: what the decoder service wrote replaces a picture only when the original can be made from it again
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/PictureTurn.swift" "$ROOT/app/Tests/PictureTurn/main.swift" \
    -o "$OUT/picture-turn-tests"
"$OUT/picture-turn-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/NumberedName.swift" "$ROOT/app/Tests/NumberedName/main.swift" \
    -o "$OUT/numbered-name-tests"
"$OUT/numbered-name-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/PutBack.swift" "$ROOT/app/Tests/PutBack/main.swift" \
    -o "$OUT/put-back-tests"
"$OUT/put-back-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/UnfinishedCopies.swift" "$ROOT/app/Tests/UnfinishedCopies/main.swift" \
    -o "$OUT/unfinished-copies-tests"
"$OUT/unfinished-copies-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/UnfinishedCopies.swift" "$ROOT/app/Sources/BatchMove.swift" "$ROOT/app/Tests/BatchMove/main.swift" \
    -o "$OUT/batch-move-tests"
"$OUT/batch-move-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/Security.swift" "$ROOT/app/Tests/Quarantine/main.swift" \
    -o "$OUT/quarantine-tests"
"$OUT/quarantine-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ServerFileCache.swift" "$ROOT/app/Tests/ServerFileCache/main.swift" \
    -o "$OUT/server-file-cache-tests"
"$OUT/server-file-cache-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Tests/SafeReplace/main.swift" \
    -o "$OUT/safe-replace-tests"
"$OUT/safe-replace-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ArchiverOutput.swift" "$ROOT/app/Tests/ArchiverOutput/main.swift" \
    -o "$OUT/archiver-output-tests"
"$OUT/archiver-output-tests" "$OUT"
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
    "$ROOT/app/Sources/NetProtocol.swift" "$ROOT/app/Tests/NetProtocol/main.swift" \
    -o "$OUT/net-protocol-tests"
"$OUT/net-protocol-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Tests/AskpassPolicy/main.swift" \
    -o "$OUT/askpass-policy-tests"
"$OUT/askpass-policy-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ConflictMemory.swift" "$ROOT/app/Tests/ConflictMemory/main.swift" \
    -o "$OUT/conflict-memory-tests"
"$OUT/conflict-memory-tests"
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
    "$ROOT/app/Sources/SavedList.swift" "$ROOT/app/Sources/EditRecords.swift" "$ROOT/app/Tests/EditRecords/main.swift" \
    -o "$OUT/edit-records-tests"
"$OUT/edit-records-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/UnsentCopies.swift" "$ROOT/app/Tests/UnsentCopies/main.swift" \
    -o "$OUT/unsent-copies-tests"
"$OUT/unsent-copies-tests"
sh "$ROOT/app/Tests/MTPSession/run.sh"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SourceItems.swift" "$ROOT/app/Tests/SourceItems/main.swift" \
    -o "$OUT/source-items-tests"
"$OUT/source-items-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/SourceItems.swift" "$ROOT/app/Sources/SourceRecord.swift" "$ROOT/app/Tests/SourceRecord/main.swift" \
    -o "$OUT/source-record-tests"
"$OUT/source-record-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/UnfinishedCopies.swift" "$ROOT/app/Sources/SourceItems.swift" "$ROOT/app/Sources/SourceRecord.swift" "$ROOT/app/Sources/CopyWatch.swift" "$ROOT/app/Sources/WholeMove.swift" "$ROOT/app/Tests/WholeMove/main.swift" \
    -o "$OUT/whole-move-tests"
"$OUT/whole-move-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/KeychainReading.swift" "$ROOT/app/Tests/KeychainReading/main.swift" \
    -o "$OUT/keychain-reading-tests"
"$OUT/keychain-reading-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" \
    "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/RemoteServers/Loopback.swift" "$ROOT/app/Tests/RemoteServers/FakeSFTP.swift" "$ROOT/app/Tests/RemoteServers/main.swift" \
    -o "$OUT/remote-servers-tests"
"$OUT/remote-servers-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/UnfinishedCopies.swift" "$ROOT/app/Sources/UnfinishedUploads.swift" "$ROOT/app/Sources/RemoteTree.swift" "$ROOT/app/Sources/SourceItems.swift" \
    "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" \
    "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" \
    "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/UnfinishedUploads/main.swift" \
    -o "$OUT/unfinished-uploads-tests"
"$OUT/unfinished-uploads-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/RemoteServers/Loopback.swift" "$ROOT/app/Tests/RemoteSearch/main.swift" \
    -o "$OUT/remote-search-tests"
"$OUT/remote-search-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/RemoteTree.swift" "$ROOT/app/Sources/SourceItems.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/RemoteTree/main.swift" \
    -o "$OUT/remote-tree-tests"
"$OUT/remote-tree-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/ServerSearch.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/ServerSearch/main.swift" \
    -o "$OUT/server-search-tests"
"$OUT/server-search-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/FolderWalk.swift" "$ROOT/app/Sources/FolderSize.swift" "$ROOT/app/Sources/VolumeGate.swift" "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Sources/DiskTree.swift" "$ROOT/app/Sources/TreemapLayout.swift" "$ROOT/app/Tests/DiskTree/main.swift" \
    -o "$OUT/disk-tree-tests"
"$OUT/disk-tree-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/DiskTree.swift" "$ROOT/app/Sources/FolderWalk.swift" "$ROOT/app/Sources/FolderSize.swift" "$ROOT/app/Sources/VolumeGate.swift" "$ROOT/app/Sources/OffMainBlocking.swift" "$ROOT/app/Sources/PlainPath.swift" "$ROOT/app/Sources/TreemapLayout.swift" "$ROOT/app/Tests/Treemap/main.swift" \
    -o "$OUT/treemap-tests"
"$OUT/treemap-tests"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/MTPClient.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
    "$ROOT/app/Sources/SafeReplace.swift" "$ROOT/app/Sources/RemoteSearch.swift" "$ROOT/app/Tests/RemoteServers/Stubs.swift" "$ROOT/app/Tests/MTPThumb/main.swift" \
    -o "$OUT/mtp-thumb-tests"
"$OUT/mtp-thumb-tests" "$OUT"
swiftc $SWIFTC_EXTRA -swift-version 6 -target arm64-apple-macos26.0 \
    "$ROOT/app/Sources/AppIdentity.swift" "$ROOT/app/Sources/MTPClient.swift" "$ROOT/app/Sources/MTPThumbs.swift" "$ROOT/app/Sources/MTPVideo.swift" "$ROOT/app/DecoderService/DecoderProtocol.swift" "$ROOT/app/Sources/RemoteClient.swift" "$ROOT/app/Sources/S3.swift" "$ROOT/app/Sources/FTP.swift" \
    "$ROOT/app/Sources/SFTP.swift" "$ROOT/app/Sources/Askpass.swift" "$ROOT/app/Sources/AskpassPolicy.swift" "$ROOT/app/Sources/AlertKeys.swift" "$ROOT/app/Sources/S3ServerCopy.swift" "$ROOT/app/Sources/Security.swift" \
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
# `done?(await question())` skips the question when nobody passed `done`: Move to Trash on a share did
# nothing at all in 0.9.4 to 0.10.0. The question goes on a line of its own.
if grep -nE '[A-Za-z_]\?(\.[A-Za-z_]+)?\([^)]*await ' "$ROOT"/app/Sources/*.swift | grep -vE '^[^:]+:[0-9]+: *//'; then
    echo "await inside an optional call: it is skipped when the closure is nil" >&2
    exit 1
fi
if grep -n "assumeIsolated" "$ROOT/app/Sources/JobWorker.swift" | grep -v "self\.[a-zA-Z]* = MainActor" | grep -v "DispatchQueue.main"; then
    echo "JobWorker: assumeIsolated off the main thread: copy the value in init instead" >&2
    exit 1
fi

# BAM-97: the bundle id is written in one place. A development build (build.sh --dev) has an id of
# its own, so its settings, Keychain items and caches never touch the installed Bamboo's; that only
# holds while nothing in the app spells the release id out.
RELEASE_ID=$(cat "$ROOT/app/bundle-id.txt")
if ! grep -q "releaseID = \"$RELEASE_ID\"" "$ROOT/app/Sources/AppIdentity.swift"; then
    echo "AppIdentity.releaseID differs from app/bundle-id.txt" >&2
    exit 1
fi
if grep -rn "cz\.red-panda\.bamboo" "$ROOT/app/Sources" "$ROOT/app/PhoneAgent" "$ROOT/app/DecoderService" "$ROOT/app/ArchiverService" --exclude-dir=Spike | grep -v "^$ROOT/app/Sources/AppIdentity.swift:"; then
    echo "a bundle id spelled out in the app: use AppIdentity (BAM-97)" >&2
    exit 1
fi
# the Info.plists take the id from the build
for plist in app/Info.plist app/PhoneAgent/Info.plist app/DecoderService/Info.plist app/ArchiverService/Info.plist; do
    if grep -q "cz\.red-panda" "$ROOT/$plist" || ! grep -q "@BUNDLE_ID@" "$ROOT/$plist"; then
        echo "$plist must use @BUNDLE_ID@, not an id of its own" >&2
        exit 1
    fi
done
# build.sh --dev never makes a release
rc=0; sh "$ROOT/scripts/build.sh" --dev --dmg >/dev/null 2>&1 || rc=$?
if [ $rc != 2 ]; then echo "build.sh --dev --dmg must refuse (exit 2), exit was $rc" >&2; exit 1; fi
# make-dmg.sh refuses an app that has another id than the release (checked before it builds anything)
FAKE="$OUT/fake-release"
mkdir -p "$FAKE/scripts" "$FAKE/app" "$FAKE/build/Bamboo Files.app/Contents"
cp "$ROOT/scripts/make-dmg.sh" "$FAKE/scripts/"
cp "$ROOT/app/bundle-id.txt" "$FAKE/app/"
echo 0.0.0 > "$FAKE/VERSION"
for id in "$RELEASE_ID.dev" "$RELEASE_ID.other"; do
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string></dict></plist>\n' "$id" \
        > "$FAKE/build/Bamboo Files.app/Contents/Info.plist"
    rc=0; sh "$FAKE/scripts/make-dmg.sh" >/dev/null 2>&1 || rc=$?
    if [ $rc != 1 ]; then echo "make-dmg.sh must refuse an app with the id $id (exit 1), exit was $rc" >&2; exit 1; fi
done
echo "bundle id checks passed"
