#!/bin/zsh
# Build mtp-session, the helper that lets Bamboo Files browse an Android phone over MTP without
# macFUSE (see DESIGN.md "Phones without macFUSE"). libusb and libmtp are downloaded, checked
# and linked statically, so the helper needs nothing from Homebrew at run time. Unlike
# Droidmount's helpers this needs no macFUSE on the build machine.
#
#   scripts/build-mtp.sh    -> build/mtp/bin/mtp-session
set -euo pipefail

ROOT=${0:A:h:h}
BUILD=${MTP_BUILD:-$ROOT/build/mtp}

# Same versions as Droidmount's scripts/build-helpers.sh.
LIBUSB_VER=1.0.30
LIBUSB_URL=https://github.com/libusb/libusb/releases/download/v$LIBUSB_VER/libusb-$LIBUSB_VER.tar.bz2
LIBUSB_SHA256=fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf

LIBMTP_VER=1.1.23
LIBMTP_URL=https://downloads.sourceforge.net/project/libmtp/libmtp/$LIBMTP_VER/libmtp-$LIBMTP_VER.tar.gz
LIBMTP_SHA256=74a2b6e8cb4a0304e95b995496ea3ac644c29371649b892b856e22f12a0bdeed

say() { print -P "%F{cyan}==>%f $*"; }
die() { print -P "%F{red}error:%f $*" >&2; exit 1; }
sha_ok() { [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$2" ]]; }

for t in pkg-config cc; do command -v $t >/dev/null || die "$t not found"; done
mkdir -p "$BUILD/downloads" "$BUILD/bin"
MINOS=26.0
export MACOSX_DEPLOYMENT_TARGET=$MINOS

USB=$BUILD/libusb-install
if [[ ! -f "$USB/lib/libusb-1.0.a" ]]; then
    say "libusb $LIBUSB_VER"
    tbz=$BUILD/downloads/libusb-$LIBUSB_VER.tar.bz2
    [[ -f $tbz ]] || curl -fsSL -o "$tbz" "$LIBUSB_URL"
    sha_ok "$tbz" $LIBUSB_SHA256 || die "libusb checksum mismatch"
    rm -rf "$BUILD/libusb" && mkdir -p "$BUILD/libusb"
    tar -xjf "$tbz" -C "$BUILD/libusb" --strip-components 1
    # pipe2() exists only from macOS 27: found in a macOS 27 SDK it is weak-linked, and libusb
    # calls it without checking, which crashes on macOS 26. Tell configure it is not there.
    (cd "$BUILD/libusb" && ./configure --prefix="$USB" --enable-static --disable-shared \
        ac_cv_func_pipe2=no CFLAGS="-O2 -mmacosx-version-min=$MINOS" >/dev/null && make -j8 >/dev/null && make install >/dev/null)
fi
export PKG_CONFIG_PATH=$USB/lib/pkgconfig

if [[ ! -f "$BUILD/libmtp/src/.libs/libmtp.a" ]]; then
    say "libmtp $LIBMTP_VER"
    tgz=$BUILD/downloads/libmtp-$LIBMTP_VER.tar.gz
    [[ -f $tgz ]] || curl -fsSL -o "$tgz" "$LIBMTP_URL"
    sha_ok "$tgz" $LIBMTP_SHA256 || die "libmtp checksum mismatch"
    rm -rf "$BUILD/libmtp" && mkdir -p "$BUILD/libmtp"
    tar -xzf "$tgz" -C "$BUILD/libmtp" --strip-components 1
    (cd "$BUILD/libmtp" && ./configure --disable-mtpz --enable-static --disable-shared \
        CFLAGS="-O2 -mmacosx-version-min=$MINOS" >/dev/null && make -C src -j8 >/dev/null)
fi

say "mtp-session"
SRC=$ROOT/app/MTPHelper
# ptp.h and the other private headers come from the libmtp source tree (the batched listing
# calls libmtp's internal ptp_* functions, which is why libmtp is linked statically).
cc -O2 -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=$MINOS \
    -DHAVE_LIBUSB1 -I"$BUILD/libmtp/src" -I"$BUILD/libmtp" -I"$USB/include/libusb-1.0" \
    -o "$BUILD/bin/mtp-session" "$SRC/mtp-session.c" "$SRC/mtp-batch.c" \
    "$BUILD/libmtp/src/.libs/libmtp.a" "$USB/lib/libusb-1.0.a" -liconv \
    -framework IOKit -framework CoreFoundation -framework Security
