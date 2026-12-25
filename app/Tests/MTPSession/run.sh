#!/bin/sh
# run.sh <mtp-session.c> : the phone helper against a phone in memory (fakephone.c). Needs only the
# headers of libmtp and libusb, which scripts/build-mtp.sh leaves in build/mtp.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${1:-$ROOT/app/MTPHelper/mtp-session.c}; MTP=${MTP_BUILD:-$ROOT/build/mtp}
if [ ! -f "$MTP/libmtp/src/libmtp.h" ]; then echo "skip phone helper tests: no libmtp headers in $MTP (scripts/build.sh makes them)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-/tmp}/bamboo-mtp.XXXXXX"); trap 'rm -rf "$T"' EXIT
cc -O1 -Wall -Wno-unused-parameter -I"$MTP/libmtp/src" -I"$MTP/libusb-install/include/libusb-1.0" -I"$ROOT/app/MTPHelper" \
    -o "$T/session" "$SRC" "$HERE/fakephone.c" -framework CoreFoundation
printf 'new picture' > "$T/new"
fails=0
# ask <requests, one per line>: the answers without the first line
ask() { printf '%b\nquit\n' "$1" | "$T/session" 2>/dev/null | tail -n +2; }
check() { # what, wanted, got
    if [ "$2" = "$3" ]; then echo "ok   $1"; else fails=$((fails + 1)); echo "FAIL $1"; printf 'wanted:\n%s\ngot:\n%s\n' "$2" "$3"; fi; }
names() { ask "$1\nlist\t/Internal/DCIM" | grep "^e$(printf '\t')" | cut -f2 | sort | tr '\n' ' '; }
D=/Internal/DCIM; ALL="Café.txt Sub empty.txt foto.jpg new.jpg "
got() { rm -f "$T/out"; ask "$1\nget\t$2\t$T/out" >/dev/null; cat "$T/out" 2>/dev/null || echo "(nothing)"; }

check "a file sent as foto.JPG does not replace foto.jpg" "old picture" "$(got "put\t$T/new\t$D/foto.JPG" $D/foto.jpg)"
check "and the answer names the one that is there" "err	case	foto.jpg" "$(ask "put\t$T/new\t$D/foto.JPG" | tail -1)"
check "nothing else is left of it" "$ALL" "$(names "put\t$T/new\t$D/foto.JPG")"
check "the same with an accented letter" "err	case	Café.txt" "$(ask "put\t$T/new\t$D/CAFÉ.TXT" | tail -1)"
check "a rename to FOTO.jpg does not replace foto.jpg" "$ALL" "$(names "mv\t$D/new.jpg\t$D/FOTO.jpg")"
check "a new folder and a new file neither" "err	case	Sub
err	case	foto.jpg" "$(ask "mkdir\t$D/SUB\ntouch\t$D/Foto.jpg")"
check "a file may change the case of its own name" "Café.txt FOTO.jpg Sub empty.txt new.jpg " "$(names "mv\t$D/foto.jpg\t$D/FOTO.jpg")"
check "with its content, and no second entry" "old picture" "$(got "mv\t$D/foto.jpg\t$D/FOTO.jpg" $D/FOTO.jpg)"
check "so may a folder" "Café.txt SUB empty.txt foto.jpg new.jpg " "$(names "mv\t$D/Sub\t$D/SUB")"
export FAKEPHONE_NORENAME=FOTO.jpg
check "when that breaks off half way, the old name is back" "$ALL" "$(names "mv\t$D/foto.jpg\t$D/FOTO.jpg")"
unset FAKEPHONE_NORENAME
check "a file of the very same name is replaced" "new picture" "$(got "put\t$T/new\t$D/foto.jpg" $D/foto.jpg)"
check "a new name is sent" "new picture" "$(got "put\t$T/new\t$D/other.jpg" $D/other.jpg)"
check "a delete goes by the exact name" "$ALL" "$(names "rm\t$D/FOTO.JPG")"
export FAKEPHONE_GROW=new.jpg
check "a file listed with 0 bytes while the phone wrote it comes whole" "whole picture" "$(got "list\t$D" $D/new.jpg)"
unset FAKEPHONE_GROW
rm -f "$T/out"; check "an empty file is still copied" "ok 0" "$(ask "get\t$D/empty.txt\t$T/out" | tail -1) $(stat -f %z "$T/out")"
[ $fails = 0 ] || { echo "$fails FAILED"; exit 1; }
echo "all phone helper tests passed"
