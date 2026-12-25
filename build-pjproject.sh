#!/bin/bash
# Builds the pinned PJSIP that MintSIP links into vendor/pjproject. Needs `brew install openssl@4` (or openssl@3).
# Homebrew's own pjproject isn't used: it lags behind on security fixes and keeps assertions on, so one bad
# network message can abort the app.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$PWD/vendor/pjproject"
# The 2.18.x security branch, 18 December 2026. When updating, change both and check the new hash.
COMMIT=24abb0677caced2713848078e24611a7ce6d1692
SHA256=ec4a69bb6d3a69a10fdce2a15007bee90b04a9bdf36e265e5ff4eb208f17e24b
TARBALL="vendor/pjproject-$COMMIT.tar.gz"
WORK="$HOME/.mintsip-build/mac"   # pjproject's makefiles break on paths with spaces
SRC="$WORK/pjproject-$COMMIT"
BREW="${HOMEBREW_PREFIX:-$(brew --prefix)}"
SSL=""
for v in openssl@4 openssl@3 openssl; do [ -f "$BREW/opt/$v/lib/libssl.a" ] && { SSL="$BREW/opt/$v"; break; }; done
[ -n "$SSL" ] || { echo "error: OpenSSL not found; run: brew install openssl@4" >&2; exit 1; }

mkdir -p vendor
[ -f "$TARBALL" ] || curl -fL -o "$TARBALL" "https://github.com/pjsip/pjproject/archive/$COMMIT.tar.gz"
echo "$SHA256  $TARBALL" | shasum -a 256 -c -
rm -rf "$WORK"; mkdir -p "$WORK"
tar xzf "$TARBALL" -C "$WORK"
echo '#define PJMEDIA_HAS_VIDEO 0' > "$SRC/pjlib/include/pj/config_site.h"

export MACOSX_DEPLOYMENT_TARGET=27.0
export CFLAGS="-O2 -DNDEBUG -ffile-prefix-map=$SRC=pjproject" CXXFLAGS="-O2 -DNDEBUG -ffile-prefix-map=$SRC=pjproject"
cd "$SRC"
./configure --prefix="$WORK/out" --with-ssl="$SSL" --disable-video --disable-libyuv --disable-openh264 \
    --disable-v4l2 --disable-sdl --disable-ffmpeg --disable-vpx --disable-opus --disable-opencore-amr \
    --disable-silk --disable-bcg729 > "$WORK/configure.log" 2>&1
make dep > "$WORK/dep.log" 2>&1
make -j"$(sysctl -n hw.ncpu)" lib > "$WORK/make.log" 2>&1

rm -rf "$OUT"; mkdir -p "$OUT/include" "$OUT/lib"
for d in pjlib pjlib-util pjnath pjmedia pjsip; do cp -R "$d/include/." "$OUT/include/"; done
# One archive with a fixed name, without the build triple.
find . -path "*/lib/lib*.a" ! -name "libpjsua2*" -print0 | xargs -0 libtool -static -no_warning_for_no_symbols -o "$OUT/lib/libpjproject.a"
echo "Built $OUT/lib/libpjproject.a"
