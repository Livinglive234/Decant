# Third-party components

Decant's own code is GPL-3.0 (see `LICENSE` and `NOTICE`). The runtime it ships also contains the
components below, each under its own license. License texts are in `wine/licenses`, and are copied
into the runtime at `share/licenses`.

## Main components

| Component | Version | License | Source |
|---|---|---|---|
| Wine | 11.0 | LGPL-2.1-or-later | https://dl.winehq.org/wine/source/11.0/wine-11.0.tar.xz |
| CodeWeavers' Wine changes | CrossOver 26.3.0 | LGPL (as Wine) | https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz |
| Video and audio modules for Wine (prebuilt by Gcenx) | 11.0_1 | LGPL-2.1-or-later | https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.0_1 |
| DXMT | 0.81 | LGPL-2.1-or-later | https://github.com/3Shain/dxmt/tree/v0.81 |
| DXVK-macOS | 1.10.3 | zlib | https://github.com/Gcenx/DXVK-macOS |
| MoltenVK | as packaged | Apache-2.0 | https://github.com/KhronosGroup/MoltenVK |
| Wine Mono | 10.4.1 | Mixed, see its COPYING | https://gitlab.winehq.org/mono/wine-mono/-/tree/wine-mono-10.4.1 |
| Wine Gecko | 2.47.4 | MPL-2.0 | https://dl.winehq.org/wine/wine-gecko/2.47.4/ |
| GStreamer and its plugins | 1.28.1 | LGPL-2.1-or-later | https://gstreamer.freedesktop.org/src/ |
| Sparkle (in the app) | 2.10.0 | MIT | https://github.com/sparkle-project/Sparkle |

Our changes to Wine are in `wine/patches`, and `wine/build.sh` and `wine/package.sh` reproduce the runtime.

## Supporting libraries

The licenses here are the ones each project is generally published under. They have not been checked
against the exact builds shipped.

| Library | License |
|---|---|
| FFmpeg (libav*, libsw*) | LGPL-2.1-or-later |
| GLib, GObject, GIO, gettext (libintl), libiconv | LGPL |
| GnuTLS, libtasn1 | LGPL-2.1-or-later |
| Nettle, GMP, libidn2, libunistring | LGPL-3.0 or GPL-2.0 |
| FreeType | FreeType License |
| SDL2, zlib | zlib |
| libpng | libpng |
| libjpeg-turbo | IJG and BSD-3-Clause |
| Orc, zstd, PCRE2 | BSD |
| p11-kit | BSD-3-Clause |
| Brotli, libffi, Graphene, libinotify-kqueue | MIT |
| bzip2 | bzip2 license |
| MacPorts legacy support | Permissive, per file |

## Steam bridge

`lsteamclient` and `steam-shim` come from Valve's Proton. `lsteamclient` is under the Steamworks SDK
license and `steam-shim` is BSD-3-Clause; see `NOTICE`.

## Not included

Apple's D3DMetal and CrossOver's game fix database are not distributed. Decant uses the user's own copies.
