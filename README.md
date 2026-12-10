# FLUX for iPhone

A native SwiftUI port of the Windows FLUX media browser for iOS 16 and later. Playback uses VideoLAN’s VLCKit. The app is packaged with SwiftPM and xtool.

## Feature adaptation

| Windows feature | iPhone implementation |
| --- | --- |
| Catalog and search | Dhaka Flix h5ai requests, ICC search and detail parsing, Circle categories/search and episodes. Source picker and optional Dhaka search category. |
| Top Picks | Preferred server selects the corresponding stream or detail page. |
| Bookmarks | Persistent video and folder bookmarks, with context actions. |
| Continue Watching | Recent streams and saved positions, with history clearing. |
| VLC playback | Touch play/pause, seek slider, ten-second jumps, speed, fit/fill, track selection, subtitle delay, equalizer presets, and control lock. |
| Subtitles | Import through Files or search/download using an OpenSubtitles application API key. |
| Episodes | Natural sorting and next-episode detection with a series-name guard. |
| Downloads | Persistent background URLSession transfers, two active transfers, progress, pause/resume where the server supports it, restart, retry, deletion, and recursive folder collection. |
| Offline Library | Downloaded videos, Files import, search, deletion, and Files app access. |
| Viewing cache | Optional downloaded copies, 10 GB completed-cache limit, and cache clearing. |
| Settings | Media server, connection diagnostics, cellular downloads, autoplay, cache, storage, and history. |
| Desktop integration | SwiftUI navigation and Files import replace desktop windows and folder pickers. Updates use the iOS distribution channel. |
| Teleparty | Excluded from this port at the user's request. |

All iOS-specific behavior remains subject to a successful iOS build and physical-device testing. In particular, background transfer restoration, VLCKit API imports, subtitle attachment, and screen layouts are unverified. Linux syntax parsing does not establish those behaviors.

Circle results follow the response returned by the server, matching the desktop search request. ICC sessions can be supplied in Settings when required. Episode lists opened in the browser are retained for playback, with a series-name guard for directory-based discovery. Cache downloads may temporarily exceed the cache limit until a transfer completes. The OpenSubtitles application key is stored in local app preferences.

## Build and install with xtool

Use the [xtool Linux and Windows installation guide](https://github.com/xtool-org/xtool/blob/main/Documentation/xtool.docc/Installation-Linux.md) for a matching Swift toolchain, xtool release, and Xcode archive. On Windows use WSL 2. On a Linux host run the commands directly.

1. Install Swift and xtool. Use an xtool release with XCFramework support, such as the 2.0 beta series.
2. Download the matching Xcode archive from Apple and run `xtool setup` to configure the Darwin SDK. Confirm it appears in `swift sdk list`.
3. From this repository run `xtool dev build`.
4. Connect and trust the iPhone, enable Developer Mode, and check `xtool devices`. On WSL configure USB passthrough per the installation guide.
5. Run `xtool dev run` to sign and deploy with your Apple developer account. Set the bundle identifier in `xtool.yml` if the signing account requires a different one.

From Windows PowerShell the same build and deployment commands are available through WSL:

```powershell
.\tools\build.ps1
.\tools\build.ps1 -Action run
.\tools\build.ps1 -Distribution Ubuntu
```

The port pins VideoLAN’s [VLCKit 4 development snapshot](https://github.com/videolan/vlckit/blob/master/Package.swift) dated 2026-12-09. A first build must verify selection of the iOS arm64 slice, linking, embedding, and signing. Review VideoLAN’s redistribution requirements before distributing the app.

## Verification

**Compilation.** Swift 6.4.3 and xtool 2.0.0-beta.2 are installed. Source the repository environment with `source tools/env.sh`. Swift syntax parsing and SwiftPM manifest evaluation passed. The IPA build stops at the Xcode archive prompt because no Darwin SDK or Xcode archive is present. iOS type checking, VLCKit linking, and IPA generation remain pending.

Run `bash tools/build.sh` to build an unsigned IPA after SDK installation. Pass `--sign` after configuring Apple signing credentials to generate a signed IPA. Install the SDK using `xtool sdk install /absolute/path/to/Xcode.xip` from a shell where `tools/env.sh` has been sourced.

Swiftly stores the toolchain in the user toolchain directory and its environment in the ignored `.tools` directory. xtool runs from an extracted AppImage because FUSE mounting is unavailable here. The Ubuntu Swift binary emits library version warnings on Fedora, but the compiler and manifest checks succeeded.

**Device testing.** Pending on a physical iPhone. On the first device run, check HTTPS and BDIX HTTP playback, local network permission, directory and episode navigation, seek and resume after a relaunch, audio and subtitle selection, rotation, background pause, and downloading and playing a video in airplane mode.

Catalog sources require a network that can reach the BDIX servers. The app persists bookmarks, stream URLs, and playback positions locally. Direct-stream URLs can contain private tokens, so avoid saving such links on shared phones.
