# Decant

> **decant** (verb): to pour wine gently from its bottle into another vessel, leaving the sediment behind.

Decant runs Windows games from the macOS Steam client. It is a fork of
[NotProton](https://github.com/NotProtonNot/NotProton) and is not made or supported by its authors.
Report problems with Decant here, not upstream.

## Coming from NotProton

Decant replaces NotProton in Steam and uses its own names and folders. On first install it moves your
NotProton app, data and tools into `~/Library/Application Support/Decant-NotProton-backup`, keeps a
copy of your prefixes there as they were, and carries over your database, plugins and each game's tool
choice. **Restore** puts it all back; **Remove Decant and NotProton** sends both to the Trash. Quit
NotProton before installing. Plugins written for NotProton need rebuilding for Decant.

## What is different from NotProton

- **Ships its own Wine.** Stock Wine 11.0 with CrossOver 26.3.0's published changes. CrossOver is not required.
- **CrossOver is optional.** If an activated CrossOver 26 is installed, it is set up too and is the default tool.
- **D3DMetal is not included.** You import it from Apple, see below.

## Requirements

An Apple silicon Mac, macOS 15 or later, Rosetta, and the Steam client.

## Install

1. Download `Decant.zip` from the [latest release](https://github.com/Livinglive234/Decant/releases/latest) and move `Decant.app` to Applications.
2. The app is not notarized by Apple. If macOS blocks it, open **System Settings → Privacy & Security** and choose **Open Anyway**.
3. Close Steam, open Decant and click **Install**. Allow it under **App Management** when asked.
4. In Steam, open a game's **Properties → Compatibility** and pick **Wine 11.0 (Decant)** or CrossOver.

Picking a compatibility tool makes Steam download the Windows version of a game.

## D3DMetal (recommended for DirectX 11 and 12)

D3DMetal is Apple's software, so Decant does not distribute it. Download the
[Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) from Apple, then use
**Status → D3DMetal → Import** and choose the disk image. If macOS wants you to accept Apple's license,
open the image in Finder first and choose the mounted disk.

With CrossOver installed, its copy is used without importing. **Without either, performance can suffer
greatly and some DirectX 12 games may not start.** Decant warns you at launch.

## Game fixes (optional)

CrossOver's per-game fix database is not included. An installed, activated CrossOver 26 supplies it
automatically. Otherwise **Status → Game fixes database** opens the folder for your own copy.

## Limits

Valve Anti-Cheat is not supported. Games that use it start in insecure mode and cannot matchmake.
Only a small number of games have been tried.

## Building

`make wine` builds the runtime (`wine/build.sh`, `wine/package.sh`; needs mingw-w64, bison, sdl2-compat
and Rosetta). `make app` builds the app. The app workflow downloads the prebuilt runtime from the
`runtime` release and checks it against `wine/runtime.sha256`.

The macOS app is in `app`, the Steam-side core in `dylib`, the Steam bridge in `lsteamclient` and `steam-shim`.

## Licenses and credits

Decant's code is GPL-3.0, like NotProton. See `LICENSE` and `NOTICE`. The bundled components, their
licenses and their source are listed in [THIRD_PARTY.md](THIRD_PARTY.md).

NotProton is the work of its authors; see the original project for its credits and documentation.
CrossOver is a product of CodeWeavers, Steam and Proton of Valve, and D3DMetal of Apple.
Decant is not affiliated with any of them.
