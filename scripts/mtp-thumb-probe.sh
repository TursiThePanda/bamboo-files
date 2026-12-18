#!/bin/zsh
# Measures, on a real phone, how long the phone takes to give one thumbnail and whether the
# thumbnail is turned like the photo. Needs a normal login session and a phone in File transfer
# mode that no other program holds; Bamboo Files must not have the phone open.
#
#   scripts/mtp-thumb-probe.sh [--original] <phone path> [<phone path> ...]
#   scripts/mtp-thumb-probe.sh --video <phone path> [<phone path> ...]    (parts of videos, see below)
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

tab=$'\t'
esc() { print -rn -- "$1" | sed -e 's/%/%25/g' -e $'s/\t/%09/g'; }

# --video (BAM-101): how the phone serves the parts of a video, for the limits of reading a video
# in parts (RangedMedia in app/DecoderService/DecoderProtocol.swift). For every path it reads the
# first 64 KiB, the first MiB, the last MiB, the last byte, a place past the end (the helper never
# asks the phone for it: it must answer 0 bytes), the middle, and, for a file over 4 GiB, a part
# at 4 GiB (a phone without 64 bit offsets answers nooffset64). It prints bytes and milliseconds
# of each read, whether "moov" (the index) is in the first or the last MiB, and what a picture
# costs if it needs the first and the last MiB.
if [[ ${1:-} == --video ]]; then
    shift
    (( $# )) || { print -u2 "usage: ${0:t} --video <phone path> ..."; exit 2; }
    vwork=$(mktemp -d "${TMPDIR:-/tmp}/mtp-thumb-probe.XXXXXX") || exit 1
    trap 'rm -rf "$vwork"' EXIT
    helper_run() { { printf '%s\n' "$@"; print quit; } | "$HELPER" 2>/dev/null; }
    stats=()
    for p in "$@"; do stats+=("stat${tab}$(esc "$p")"); done
    sizes=("${(@f)$(helper_run "${stats[@]}" | grep -v '^ready' | grep "^e${tab}" | cut -f4)}")
    (( ${#sizes} == $# )) || { print -u2 "error: could not read the sizes (is the phone free and unlocked?)"; exit 1; }
    mib=1048576
    paths=("$@")
    # Whether the index (moov) is in the first or the last MiB, and what the first and last MiB cost together.
    video_summary() {
        local i=$1 h t
        h=no; t=no
        LC_ALL=C grep -q moov "$vwork/part-$i-headMiB.bin" 2>/dev/null && h=yes
        LC_ALL=C grep -q moov "$vwork/part-$i-tailMiB.bin" 2>/dev/null && t=yes
        print "  moov in the first MiB: $h, in the last MiB: $t; first + last MiB: $costb bytes, $costms ms"
    }
    reqs=(); labels=(); i=0
    for p in "$@"; do
        i=$((i + 1)); size=${sizes[$i]}
        add() { labels+=("$i $1 $2 $3"); reqs+=("range${tab}$(esc "$p")${tab}$2${tab}$3${tab}$vwork/part-$i-$1.bin"); }
        add head64k 0 65536
        add headMiB 0 $mib
        (( size > mib )) && add tailMiB $((size - mib)) $mib
        add lastbyte $((size - 1)) 4096
        add pastend $((size + 100)) 4096
        (( size > 4 * mib )) && add middle $((size / 2)) $mib
        (( size > 4294967296 + mib )) && add at4GiB 4294967296 $mib
    done
    helper_run "${reqs[@]}" > "$vwork/out"
    head -1 "$vwork/out" | grep -q '^ready' || { print -u2 "error: the phone did not open: $(head -1 "$vwork/out")"; exit 1; }
    ans=("${(@f)$(tail -n +2 "$vwork/out" | grep -v '^p')}")
    k=0; cur=0; costb=0; costms=0
    for l in "${labels[@]}"; do
        parts=(${=l}); idx=$parts[1]; name=$parts[2]; off=$parts[3]; len=$parts[4]
        if (( idx != cur )); then
            (( cur )) && video_summary $cur
            cur=$idx; costb=0; costms=0
            print "== ${paths[$idx]} (size ${sizes[$idx]} bytes)"
        fi
        got=""; nb=0; nms=0
        while (( k < ${#ans} )); do
            k=$((k + 1)); line=${ans[$k]}
            case $line in
                t$tab*) nb=${${line#t$tab}%%$tab*}; nms=${line##*$tab}; got="$nb bytes, $nms ms" ;;
                ok) break ;;
                err$tab*) got="error: ${line#err$tab}"; break ;;
            esac
        done
        [[ $name == (headMiB|tailMiB) ]] && { costb=$((costb + nb)); costms=$((costms + nms)); }
        printf '  %-9s offset %-12s ask %-8s -> %s\n' "$name" "$off" "$len" "${got:-?}"
    done
    (( cur )) && video_summary $cur
    exit 0
fi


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
