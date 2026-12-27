#!/bin/sh
# Assembles the runtime the app installs, from a finished ./build.sh:
# Wine, the support libraries, GStreamer, DXMT and DXVK, laid out the way the
# launch script expects (CrossOver/bin, lib, lib64, share).
#
#   ./package.sh          writes $WORK/runtime.tar.xz
#
# D3DMetal is not included: it is Apple's, and users import their own copy.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-/private/tmp/notproton-wine}
dl=$WORK/downloads
dist=$WORK/dist
root=$dist/CrossOver
lib64=$root/lib64

fetch() {
    [ -f "$dl/$1" ] || curl -sSfL -o "$dl/$1" "$2"
    echo "$3  $dl/$1" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $1" >&2; exit 1; }
}
fetch gst.pkg https://gstreamer.freedesktop.org/data/pkg/osx/1.28.1/gstreamer-1.0-1.28.1-universal.pkg \
    02803f73435daabe8fb12b79c38c6775d0efb83af001474558ba25c4f874d305
fetch dxmt.tar.gz https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz \
    476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3
fetch dxvk.tar.gz https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/dxvk-macOS-async-v1.10.3-20230507-repack-builtin.tar.gz \
    810b1e5caf8ce975b784fae866a130ad23fa0ea233b0e5609cbc4a45f3ef6f00
fetch mono.tar.xz https://dl.winehq.org/wine/wine-mono/10.4.1/wine-mono-10.4.1-x86.tar.xz \
    a16606ef0724202e6a6848ece6e0cbba64d11e2f11aefe744af1d93c6d9f99bb
fetch wine-gecko-2.47.4-x86.msi https://dl.winehq.org/wine/wine-gecko/2.47.4/wine-gecko-2.47.4-x86.msi \
    26cecc47706b091908f7f814bddb074c61beb8063318e9efc5a7f789857793d6
fetch wine-gecko-2.47.4-x86_64.msi https://dl.winehq.org/wine/wine-gecko/2.47.4/wine-gecko-2.47.4-x86_64.msi \
    e590b7d988a32d6aa4cf1d8aa3aa3d33766fdd4cf4c89c2dcc2095ecb28d066f

tmp=$WORK/pack
rm -rf "$dist" "$tmp"
mkdir -p "$tmp/gst" "$tmp/media" "$tmp/dxmt" "$tmp/dxvk"

make -C "$WORK/build" install-lib DESTDIR="$dist" prefix=/CrossOver >"$tmp/install.log" 2>&1
mkdir -p "$lib64/gstreamer-1.0"

# Video and audio playback. These two need GStreamer and FFmpeg headers to
# build, so they come from the stock 11.0 build made against the same versions.
tar -xf "$dl/wine-runtime.tar.xz" -C "$tmp/media" '*/lib/wine/*winegstreamer*' '*/lib/wine/*winedmo*'
for arch in i386-windows x86_64-windows x86_64-unix; do
    cp "$tmp"/media/*/Contents/Resources/wine/lib/wine/$arch/wine[dg]* "$root/lib/wine/$arch/"
done

# pbzx is Apple's chunked xz wrapper around a cpio archive
cat >"$tmp/pbzx.py" <<'PY'
import lzma, struct, sys
f = sys.stdin.buffer
assert f.read(4) == b'pbzx'
f.read(8)
while len(h := f.read(16)) == 16:
    d = f.read(struct.unpack('>QQ', h)[1])
    sys.stdout.buffer.write(lzma.decompress(d) if d[:6] == b'\xfd7zXZ\x00' else d)
PY
for p in gstreamer-1.0-core base-system-1.0 gstreamer-1.0-system gstreamer-1.0-playback \
         gstreamer-1.0-codecs base-crypto gstreamer-1.0-effects gstreamer-1.0-libav; do
    n=$p-1.28.1-universal.pkg
    (cd "$tmp" && xar -xf "$dl/gst.pkg" "$n/Payload")
    python3 -I "$tmp/pbzx.py" <"$tmp/$n/Payload" | (cd "$tmp/gst" && cpio -idmu --quiet '*.dylib')
    rm -rf "${tmp:?}/$n"
done

# The GStreamer plugins CrossOver ships, plus FFmpeg's decoders
for p in applemedia audioconvert audioparsers audioresample avi coreelements deinterlace \
         id3demux isomp4 libav opengl playback typefindfunctions videoconvertscale videofilter \
         videoparsersbad wavparse; do
    cp "$tmp/gst/lib/gstreamer-1.0/libgst$p.dylib" "$lib64/gstreamer-1.0/"
done

# Copy every library something asks for by @rpath, until nothing is missing.
# The last group is loaded by name at run time, so nothing links to it.
for f in libfreetype.6 libgnutls.30 libSDL2-2.0.0 libMoltenVK libinotify.0; do
    cp "$WORK/deps-lib/$f.dylib" "$lib64/"
done
# A few Wine modules were linked against a bare file name, which dyld can't find
for f in "$root/lib/wine/x86_64-unix"/*.so "$root/bin/wineserver"; do
    for name in $(otool -L "$f" | sed -nE 's#^\t([^/@ ]+\.dylib) .*#\1#p'); do
        case "$name" in
            libpcap.dylib) install_name_tool -change "$name" /usr/lib/libpcap.A.dylib "$f" ;;
            *)
                cp -L "$WORK/deps-lib/$name" "$lib64/$name"
                install_name_tool -change "$name" "@rpath/$name" "$f" ;;
        esac
    done
done

while :; do
    added=0
    for name in $(find "$root/lib/wine/x86_64-unix" "$lib64" -type f \( -name '*.so' -o -name '*.dylib' \) \
                    -exec otool -L {} + | sed -nE 's#^\t@(rpath|loader_path)/([^ /]+) .*#\2#p' | sort -u); do
        [ -e "$lib64/$name" ] || [ -e "$root/lib/wine/x86_64-unix/$name" ] && continue
        for from in "$tmp/gst/lib" "$WORK/deps-lib"; do
            if [ -e "$from/$name" ]; then
                cp -L "$from/$name" "$lib64/$name"
                added=1
                break
            fi
        done
    done
    [ "$added" = 1 ] || break
done

tar -xzf "$dl/dxmt.tar.gz" -C "$tmp/dxmt" --strip-components=1
mkdir -p "$root/lib/dxmt" "$root/lib/dxvk"
cp -R "$tmp/dxmt/i386-windows" "$tmp/dxmt/x86_64-windows" "$tmp/dxmt/x86_64-unix" "$root/lib/dxmt/"
# As in CrossOver: without these two, a new prefix gets no winemetal.dll and DXMT cannot load
for arch in i386-windows x86_64-windows; do
    cp "$root/lib/dxmt/$arch/winemetal.dll" "$root/lib/wine/$arch/"
done
tar -xzf "$dl/dxvk.tar.gz" -C "$tmp/dxvk" --strip-components=1
cp -R "$tmp/dxvk/i386-windows" "$tmp/dxvk/x86_64-windows" "$root/lib/dxvk/"

# Keep only Intel code, then point every unix library at lib64
find "$root" -type f \( -name '*.so' -o -name '*.dylib' -o -name wine -o -name wineserver \) | while read -r f; do
    case "$(lipo -archs "$f" 2>/dev/null)" in
        '') continue ;;
        *' '*) lipo "$f" -thin x86_64 -output "$f.thin" && mv "$f.thin" "$f" ;;
    esac
    dir=${f%/*}
    up=$(python3 -c 'import os,sys;print(os.path.relpath(sys.argv[1],sys.argv[2]))' "$lib64" "$dir")
    install_name_tool -add_rpath "@loader_path/$up" "$f" 2>/dev/null || true
    # Nothing may point back into this machine's build folder
    for d in $(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep -E "^(/opt/|$WORK)"); do
        if [ "$d" = "$(otool -D "$f" | sed -n 2p)" ]; then
            install_name_tool -id "@rpath/${d##*/}" "$f"
        else
            [ -e "$lib64/${d##*/}" ] || { echo "$f needs $d, which is not packaged" >&2; exit 1; }
            install_name_tool -change "$d" "@rpath/${d##*/}" "$f"
        fi
    done
    codesign -f -s - "$f" 2>/dev/null
done

# D3DMetal is Apple's and is not shipped. The launch script points this at the user's copy.
ln -s ../../../../gptk-active "$root/lib64/apple_gptk"

# .NET and HTML support. Without these every new prefix stops on an install dialog.
# The versions are the ones dlls/appwiz.cpl/addons.c asks for.
mkdir -p "$root/share/wine/mono" "$root/share/wine/gecko"
tar -xf "$dl/mono.tar.xz" -C "$root/share/wine/mono"
cp "$dl"/wine-gecko-2.47.4-x86*.msi "$root/share/wine/gecko/"

# Licenses travel with the binaries
mkdir -p "$root/share/licenses"
cp "$here"/licenses/* "$here/../THIRD_PARTY.md" "$here/../NOTICE" "$root/share/licenses/"

# CrossOver's game fixes, which the launch script gathers into NotProton/database-active
mkdir -p "$root/share/crossover/data"
ln -s ../../../../../../database-active/cxcompatdb.so "$root/lib/wine/x86_64-unix/cxcompatdb.so"
ln -s ../../../../../../database-active/tie.pub "$root/share/crossover/data/tie.pub"

# The loader takes DYLD_* variables from the launch script
cat >"$tmp/wine.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.cs.allow-unsigned-executable-memory</key><true/>
  <key>com.apple.security.cs.disable-executable-page-protection</key><true/>
  <key>com.apple.security.cs.disable-library-validation</key><true/>
  <key>com.apple.security.cs.allow-dyld-environment-variables</key><true/>
  <key>com.apple.security.device.audio-input</key><true/>
  <key>com.apple.security.device.camera</key><true/>
</dict></plist>
PLIST
codesign -f -s - --options runtime --entitlements "$tmp/wine.entitlements" "$root/lib/wine/x86_64-unix/wine"

if find "$root" -type f \( -name '*.so' -o -name '*.dylib' -o -name wine -o -name wineserver \) -exec otool -L {} + |
        grep -E "^[[:space:]]+(/Applications/|/opt/|/usr/local/|$WORK)"; then
    echo "the runtime links outside itself" >&2
    exit 1
fi
rm -rf "$tmp"
XZ_OPT='-T0 -6' tar -cJf "$WORK/runtime.tar.xz" -C "$dist" CrossOver
echo "==> wrote $WORK/runtime.tar.xz"
