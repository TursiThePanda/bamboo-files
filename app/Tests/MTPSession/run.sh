#!/bin/sh
# run.sh <mtp-session.c> : the phone helper against a phone in memory (fakephone.c). Needs only the
# headers of libmtp and libusb, which scripts/build-mtp.sh leaves in build/mtp.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${1:-$ROOT/app/MTPHelper/mtp-session.c}; MTP=${MTP_BUILD:-$ROOT/build/mtp}
if [ ! -f "$MTP/libmtp/src/libmtp.h" ]; then echo "skip phone helper tests: no libmtp headers in $MTP (scripts/build.sh makes them)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-/tmp}/bamboo-mtp.XXXXXX"); trap 'rm -rf "$T"' EXIT
# What is known counts as old at once here, so that no test has to wait for it.
cc -O1 -Wall -Wno-unused-parameter -DGUARD_AGE_MS=0 -I"$MTP/libmtp/src" -I"$MTP/libusb-install/include/libusb-1.0" -I"$ROOT/app/MTPHelper" \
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
export FAKEPHONE_DROP=FOTO.jpg
check "when the cable is pulled there, the answer says which name it has now" "err	gone	The phone is no longer connected.	foto.bamboo-rename-0.jpg" "$(ask "mv\t$D/foto.jpg\t$D/FOTO.jpg" | tail -1)"
unset FAKEPHONE_DROP
S=/Internal/DCIM/Sub; P="put\t$T/new\t$S/foto.jpg\n"
check "a file moves to another folder" "ok old picture" "$(ask "mv\t$D/foto.jpg\t$S/foto.jpg" | tail -1) $(got "mv\t$D/foto.jpg\t$S/foto.jpg" $S/foto.jpg)"
check "under a new name, beside a file with the old one (#9)" "ok old picture" "$(ask "${P}mv\t$D/foto.jpg\t$S/foto 2.jpg" | tail -1) $(got "${P}mv\t$D/foto.jpg\t$S/foto 2.jpg" "$S/foto 2.jpg")"
check "the one that was there stays" "new picture" "$(got "${P}mv\t$D/foto.jpg\t$S/foto 2.jpg" $S/foto.jpg)"
export FAKEPHONE_NORENAME="foto 2.jpg"
check "when its last step fails, it goes back" "err	io	Could not move it. $ALL" "$(ask "${P}mv\t$D/foto.jpg\t$S/foto 2.jpg" | tail -1) $(names "${P}mv\t$D/foto.jpg\t$S/foto 2.jpg")"
unset FAKEPHONE_NORENAME; export FAKEPHONE_NOMOVE=1
check "a phone that moves nothing says so" "err	nomove	The phone does not move it." "$(ask "mv\t$D/foto.jpg\t$S/foto.jpg" | tail -1)"
check "and the item keeps its place and name" "err	nomove	The phone does not move it. $ALL" "$(ask "${P}mv\t$D/foto.jpg\t$S/x.jpg" | tail -1) $(names "${P}mv\t$D/foto.jpg\t$S/x.jpg")"
unset FAKEPHONE_NOMOVE; export FAKEPHONE_SLYMOVE=1
check "a move that the phone made and denied counts as made" "ok" "$(ask "mv\t$D/foto.jpg\t$S/foto.jpg" | tail -1)"
unset FAKEPHONE_SLYMOVE
check "a folder at the top of the storage (#87)" "ok" "$(ask "mkdir\t/Internal/New" | tail -1)"
check "renamed there, the old name is gone" "New2" "$(ask "mkdir\t/Internal/New\nlist\t/Internal\nmv\t/Internal/New\t/Internal/New2\nlist\t/Internal" | tail -4 | grep New | cut -f2)"
check "a file of the very same name is replaced" "new picture" "$(got "put\t$T/new\t$D/foto.jpg" $D/foto.jpg)"
check "a new name is sent" "new picture" "$(got "put\t$T/new\t$D/other.jpg" $D/other.jpg)"
check "a delete goes by the exact name" "$ALL" "$(names "rm\t$D/FOTO.JPG")"
export FAKEPHONE_GROW=new.jpg
check "a file listed with 0 bytes while the phone wrote it comes whole" "whole picture" "$(got "list\t$D" $D/new.jpg)"
unset FAKEPHONE_GROW
rm -f "$T/out"; check "an empty file is still copied" "ok 0" "$(ask "get\t$D/empty.txt\t$T/out" | tail -1) $(stat -f %z "$T/out")"
export FAKEPHONE_PERSON=cam.jpg   # (#106)
check "a file made on the phone after the folder was listed is known when asked" "e	cam.jpg" "$(ask "list\t$D\nstorages\nstat\t$D/cam.jpg" | tail -2 | head -1 | cut -f1,2)"
check "one with the same name in other case is not replaced" "err	case	cam.jpg" "$(ask "list\t$D\nstorages\nput\t$T/new\t$D/CAM.jpg" | tail -1)"
check "nor by a rename" "made by the person" "$(got "list\t$D\nstorages\nmv\t$D/new.jpg\t$D/cam.jpg" $D/cam.jpg)"
export FAKEPHONE_PERSON=foto.jpg
check "a file changed on the phone has its new size when asked" "18" "$(ask "list\t$D\nstorages\nstat\t$D/foto.jpg" | tail -2 | head -1 | cut -f4)"
unset FAKEPHONE_PERSON; export FAKEPHONE_MEANWHILE=cam.jpg
check "a file made while another of its name was sent stays" "err	exist	$D/cam.jpg made by the person" "$(ask "put\t$T/new\t$D/cam.jpg" | tail -1) $(got "put\t$T/new\t$D/cam.jpg" $D/cam.jpg)"
check "nothing else is left of the send" "Café.txt Sub cam.jpg empty.txt foto.jpg new.jpg " "$(names "put\t$T/new\t$D/cam.jpg")"
export FAKEPHONE_MEANWHILE=foto.jpg
check "a file changed while it was to be replaced stays" "err	changed	$D/foto.jpg made by the person" "$(ask "put\t$T/new\t$D/foto.jpg" | tail -1) $(got "put\t$T/new\t$D/foto.jpg" $D/foto.jpg)"
unset FAKEPHONE_MEANWHILE
# A folder that is removed only when it is empty (#120).
last() { ask "$1" | tail -1; }
inside() { ask "$1\nlist\t$S" | grep "^e$(printf '\t')" | cut -f2 | sort | tr '\n' ' '; }
check "an empty folder goes" "ok Café.txt empty.txt foto.jpg new.jpg " "$(last "rmdir\t$S") $(names "rmdir\t$S")"
check "a full one stays, with all that is in it" "err	notempty	$S foto.jpg " "$(last "${P}rmdir\t$S") $(inside "${P}rmdir\t$S")"
export FAKEPHONE_REFUSEFULL=1
check "also on a phone that refuses a full folder" "err	notempty	$S foto.jpg " "$(last "${P}rmdir\t$S") $(inside "${P}rmdir\t$S")"
check "a delete that was asked for still takes all of it" "ok Café.txt empty.txt foto.jpg new.jpg " "$(last "${P}rm\t$S") $(names "${P}rm\t$S")"
unset FAKEPHONE_REFUSEFULL; export FAKEPHONE_LATE=cam.jpg
check "a picture taken after the folder was listed stays" "err	notempty	$S made by the person" "$(last "list\t$S\nrmdir\t$S") $(got "list\t$S\nrmdir\t$S" $S/cam.jpg)"
unset FAKEPHONE_LATE; export FAKEPHONE_UNREADABLE=foto.jpg
check "what the phone counts but does not describe counts" "err	notempty	$S" "$(last "${P}list\t$S\nrmdir\t$S")"
unset FAKEPHONE_UNREADABLE; export FAKEPHONE_NOHANDLES=1
check "not known what is in it: it stays" "err	io	Could not read the folder. $ALL" "$(last "rmdir\t$S") $(names "rmdir\t$S")"
for how in empty cut; do export FAKEPHONE_NOHANDLES=$how
check "an answer that says nothing ($how) is not an empty folder" "err	io	Could not read the folder. foto.jpg " "$(last "${P}rmdir\t$S") $(inside "${P}rmdir\t$S")"; done
unset FAKEPHONE_NOHANDLES
check "a file is not a folder" "err	notdir	$D/foto.jpg $ALL" "$(last "rmdir\t$D/foto.jpg") $(names "rmdir\t$D/foto.jpg")"
check "nor is a storage removed" "err	inval	A storage cannot be deleted." "$(last "rmdir\t/Internal")"
[ $fails = 0 ] || { echo "$fails FAILED"; exit 1; }
echo "all phone helper tests passed"
