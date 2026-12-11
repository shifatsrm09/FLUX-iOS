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

The iOS arm64 build succeeded using Xcode 27.2 and xtool 2.0.0-beta.2. Physical-device verification remains pending for background transfer restoration, subtitle attachment, playback, and screen layouts.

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

**Compilation.** On December 11, 2026, the iOS arm64 build succeeded with Swift 6.4.3, xtool 2.0.0-beta.2, and the Darwin SDK extracted from Xcode 27.2. The unsigned IPA is `xtool/FLUX.ipa` (45,672,383 bytes). Its ZIP integrity, embedded VLCKit framework, catalog resources, and iOS 16 deployment target were checked.

The VideoLAN HTTP/2 download failed midway. The archive was fetched over HTTP/1.1 using partial transfers and verified against the pinned SHA-256. To prepare a local framework again, run `bash tools/prepare-vlc.sh`. The build wrapper automatically uses that verified local framework when `.tools/vlckit-path` exists. Without a local framework override, Package.swift retains the pinned remote binary dependency.

Run `bash tools/build.sh` for an unsigned IPA. Use `bash tools/build.sh --sign` after configuring Apple signing and device provisioning for an installable IPA. The current unsigned artifact contains no provisioning profile.

Swiftly stores the compiler in the user toolchain directory. Tool configuration, downloads, and the extracted AppImage live under the ignored `.tools` directory. Fedora library version warnings still appear, but the iOS build completes.

**Device testing.** Pending on a physical iPhone. On the first device run, check HTTPS and BDIX HTTP playback, local network permission, directory and episode navigation, seek and resume after a relaunch, audio and subtitle selection, rotation, background pause, and downloading and playing a video in airplane mode.

Catalog sources require a network that can reach the BDIX servers. The app persists bookmarks, stream URLs, and playback positions locally. Direct-stream URLs can contain private tokens, so avoid saving such links on shared phones.
