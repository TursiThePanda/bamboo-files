#!/bin/zsh
# Measures, on a real phone, how long the phone takes to give one thumbnail and whether the
# thumbnail is turned like the photo. Needs a normal login session and a phone in File transfer
# mode that no other program holds; Bamboo Files must not have the phone open.
#
#   scripts/mtp-thumb-probe.sh [--original] <phone path> [<phone path> ...]
#
# Phone paths are like /Internal storage/DCIM/Camera/PXL_1.jpg (the first part is the storage
# name Bamboo shows). For every path it prints the thumbnail's size in bytes, the time the phone
# took, and what `sips` says about the thumbnail's pixel size and orientation. With --original it
# also copies the photo itself and prints the same, so the two orientations can be compared.
# Only for looking at by a person: nothing here is part of the app, which never reads these bytes.
set -uo pipefail

ROOT=${0:A:h:h}
HELPER=${MTP_SESSION:-$ROOT/build/mtp/bin/mtp-session}
[[ -x $HELPER ]] || { print -u2 "error: $HELPER not found; run scripts/build-mtp.sh"; exit 1; }

original=0
if [[ ${1:-} == --original ]]; then original=1; shift; fi
(( $# )) || { print -u2 "usage: ${0:t} [--original] <phone path> ..."; exit 2; }

work=$(mktemp -d "${TMPDIR:-/tmp}/mtp-thumb-probe.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

esc() { print -rn -- "$1" | sed -e 's/%/%25/g' -e $'s/\t/%09/g'; }
tab=$'\t'

i=0
requests=()
for p in "$@"; do
    i=$((i + 1))
    requests+=("thumb${tab}$(esc "$p")${tab}$work/thumb-$i.bin")
    (( original )) && requests+=("get${tab}$(esc "$p")${tab}$work/orig-$i.bin")
done

describe() {
    [[ -s $1 ]] || { print "    (no file)"; return; }
    sips -g pixelWidth -g pixelHeight -g orientation "$1" 2>/dev/null | tail -n +2 | sed 's/^ */    /'
}

{ printf '%s\n' "${requests[@]}"; print quit; } | "$HELPER" 2>/dev/null > "$work/out"
head -1 "$work/out" | grep -q '^ready' || { print -u2 "error: the phone did not open: $(head -1 "$work/out")"; exit 1; }

i=0
for p in "$@"; do
    i=$((i + 1))
    print "== $p"
    # One answer per request: lines up to and including "ok" or "err".
    for kind in thumb $( (( original )) && print get ); do
        answer=""
        while IFS= read -r line; do
            case $line in
                t$tab*) bytes=${${line#t$tab}%%$tab*}; ms=${line##*$tab}; answer="$bytes bytes, $ms ms" ;;
                ok) break ;;
                err$tab*) answer="error: ${line#err$tab}"; break ;;
            esac
        done
        if [[ $kind == thumb ]]; then
            print "  thumbnail: ${answer:-?}"
            describe "$work/thumb-$i.bin"
        else
            print "  original: ${answer:-copied}"
            describe "$work/orig-$i.bin"
        fi
    done
done < <(tail -n +2 "$work/out")
