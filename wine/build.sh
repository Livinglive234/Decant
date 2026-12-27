#!/bin/sh
# Builds stock Wine 11.0 plus CodeWeavers' CrossOver 26.3.0 changes, x86_64 (Rosetta).
# ./package.sh then turns the build into the runtime the app installs.
#
#   brew install mingw-w64 bison sdl2
#   ./build.sh
#
# WORK must be a path without spaces, or Wine's build fails.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-/private/tmp/notproton-wine}
case "$WORK" in *' '*) echo "WORK must not contain spaces" >&2; exit 1 ;; esac

dl=$WORK/downloads
mkdir -p "$dl" "$WORK/inc" "$WORK/build"

# name, url, sha256
fetch() {
    [ -f "$dl/$1" ] || curl -sSfL -o "$dl/$1" "$2"
    echo "$3  $dl/$1" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $1" >&2; exit 1; }
}
fetch wine-11.0.tar.xz https://dl.winehq.org/wine/source/11.0/wine-11.0.tar.xz \
    c07a6857933c1fc60dff5448d79f39c92481c1e9db5aa628db9d0358446e0701
# Headers only: FreeType and GnuTLS
fetch cx-sources.tar.gz https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz \
    ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872
# x86_64 support libraries only
fetch wine-runtime.tar.xz https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.0_1/wine-stable-11.0_1-macos-x64.tar.xz \
    b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388

if [ ! -d "$WORK/wine" ]; then
    mkdir "$WORK/unpack"
    tar -xf "$dl/wine-11.0.tar.xz" -C "$WORK/unpack"
    patch -d "$WORK/unpack/wine-11.0" -p2 -s < "$here/patches/0001-codeweavers-wine-26.3.0.patch"
    patch -d "$WORK/unpack/wine-11.0" -p1 -s < "$here/patches/0002-notproton-steam-bridge.patch"
    patch -d "$WORK/unpack/wine-11.0" -p1 -s < "$here/patches/0003-notproton-graphics-backend.patch"
    mv "$WORK/unpack/wine-11.0" "$WORK/wine"
    rmdir "$WORK/unpack"
fi
[ -d "$WORK/sources/freetype" ] ||
    tar -xf "$dl/cx-sources.tar.gz" -C "$WORK" sources/freetype sources/gnutls
if [ ! -d "$WORK/deps-lib" ]; then
    mkdir "$WORK/runtime"
    tar -xf "$dl/wine-runtime.tar.xz" -C "$WORK/runtime"
    cp -R "$WORK"/runtime/*/Contents/Resources/wine/lib "$WORK/deps-lib"
    rm -rf "$WORK/runtime"
fi

# wineserver links libinotify, whose bare install name dyld can't resolve
install_name_tool -id "$WORK/deps-lib/libinotify.0.dylib" "$WORK/deps-lib/libinotify.0.dylib"

# GnuTLS ships only the header template
gnutls_inc=$(dirname "$(find "$WORK/sources/gnutls" -path '*/lib/includes/gnutls/gnutls.h.in')")/..
ver=$(strings "$WORK/deps-lib/libgnutls.30.dylib" | grep -xE '3\.[0-9]+\.[0-9]+' | head -1)
major=${ver%%.*}; rest=${ver#*.}; minor=${rest%%.*}; micro=${rest#*.}
sed -e "s/@VERSION@/$ver/g" -e "s/@MAJOR_VERSION@/$major/g" -e "s/@MINOR_VERSION@/$minor/g" \
    -e "s/@PATCH_VERSION@/$micro/g" \
    -e "s/@NUMBER_VERSION@/$(printf '0x%02x%02x%02x' "$major" "$minor" "$micro")/g" \
    -e 's|@DEFINE_IOVEC_T@|#include <sys/uio.h>\
typedef struct iovec giovec_t;|' \
    "$gnutls_inc/gnutls/gnutls.h.in" > "$gnutls_inc/gnutls/gnutls.h"

ln -sfn "$(brew --prefix)/include/SDL2" "$WORK/inc/SDL2"
# No debug info, to keep the build small. The sonames are given because configure
# cannot parse these libraries' install names.
# Wine's font tool loads FreeType from the build directory
ln -sf "$WORK/deps-lib/libfreetype.6.dylib" "$WORK/deps-lib/libfreetype.dylib" "$WORK/build/"

PATH="$(brew --prefix bison)/bin:$(brew --prefix)/bin:$PATH"
cd "$WORK/build"
[ -f Makefile ] || "$WORK/wine/configure" --enable-archs=i386,x86_64 --host=x86_64-apple-darwin --without-x \
    CC="clang -arch x86_64" CXX="clang++ -arch x86_64" PKG_CONFIG=false \
    CFLAGS="-O2" CROSSCFLAGS="-O2" \
    ac_cv_lib_soname_freetype=libfreetype.6.dylib ac_cv_lib_soname_gnutls=libgnutls.30.dylib \
    FREETYPE_CFLAGS="-I$WORK/sources/freetype/include" FREETYPE_LIBS="-L$WORK/deps-lib -lfreetype" \
    GNUTLS_CFLAGS="-I$gnutls_inc" GNUTLS_LIBS="-L$WORK/deps-lib -lgnutls" \
    SDL2_CFLAGS="-I$WORK/inc/SDL2" SDL2_LIBS="-L$WORK/deps-lib -lSDL2" \
    LDFLAGS="-L$WORK/deps-lib"
make -j"$(sysctl -n hw.ncpu)"
