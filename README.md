<h1 align="center"><sup><img src="Sources/Resources/flux-icon-60@3x.png" alt="FLUX logo" width="40" height="40" align="middle"></sup>&nbsp;FLUX for iOS</h1>

<p align="center">
  <strong>A media browser and player built for BDIX networks.</strong>
</p>

<p align="center">
  Browse your media catalog, play streams, keep a local library, and watch together with friends on iPhone.
  Built with Swift, SwiftUI and VideoLAN’s VLCKit.
</p>

<p align="center">
  <img alt="FLUX version 0.1.0" src="https://img.shields.io/badge/version-0.1.0-e50914">
  <img alt="Swift 6.4.3" src="https://img.shields.io/badge/Swift-6.4.3-F05138?logo=swift&amp;logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-007AFF?logo=swift&amp;logoColor=white">
  <img alt="iPhone running iOS 16 or later" src="https://img.shields.io/badge/platform-iOS%2016%2B-111111?logo=apple&amp;logoColor=white">
  <img alt="In active development" src="https://img.shields.io/badge/status-active%20development-e50914">
</p>

<p align="center">
  <a href="#install" aria-label="Install FLUX on iPhone">
    <img src="public/install-button.svg" alt="Install FLUX on iPhone" width="265" height="38">
  </a>
</p>

<p align="center">
  <a href="https://github.com/shifatsrm09/FLUX-ios/releases">All Releases</a>
  · <a href="#features">Features</a>
  · <a href="#a-look-around">A look around</a>
  · <a href="#teleparty">Teleparty</a>
  · <a href="#build-from-source">Build from source</a>
</p>

<br>

<h1 align="center">A Look Around</h1>

<table align="center" width="100%">
<tr>
<td width="33%" valign="top">
  <img src="public/foa7oHXH.jpg" alt="FLUX Browse on iPhone with Continue Watching and Top Picks" width="100%">
  <p align="center"><sub><strong>Browse</strong><br>Pick up where you left off or find a movie in Top Picks.</sub></p>
</td>
<td width="34%" valign="top">
  <img src="public/tN1iyWSO.jpg" alt="Season 1 of The Punisher opened from Bookmarks with episodes in a three-column poster grid" width="100%">
  <p align="center"><sub><strong>Bookmarks</strong><br>Open a saved season and tap an episode to play.</sub></p>
</td>
<td width="33%" valign="top">
  <img src="public/6FRvL35h.jpg" alt="FLUX Settings with playback, subtitles, media servers, downloads and watch history" width="100%">
  <p align="center"><sub><strong>Settings</strong><br>Choose a server, set playback preferences, and manage storage.</sub></p>
</td>
</tr>
</table>

<h1 align="center">TELEPARTY</h1>

<p align="center">
  <strong>Host a room or join a friend with a five-digit code. Watch a supported stream together in FLUX on iPhone or desktop.</strong>
</p>

<table align="center" width="100%">
<tr>
<td width="50%" valign="top">
  <p align="center"><strong>Host a room</strong><br>Tap the people icon beside Search or in the player. Choose <strong>Create room</strong>, then tap <strong>Copy</strong> to share the code.</p>
</td>
<td width="50%" valign="top">
  <p align="center"><strong>Join a friend</strong><br>Open Teleparty, enter the five-digit code, and tap <strong>Join</strong>. The people icon turns green when connected.</p>
</td>
</tr>
</table>

## Overview

FLUX brings the [desktop FLUX](https://github.com/shifatsrm09/FLUX) experience to iPhone.
Pull down on Browse to search Dhaka Flix, ICC FTP, or Circle FTP. Open a series, choose a
season, and tap an episode. Continue Watching saves your place for the next time you open FLUX.

Each viewer needs a network that can reach the selected BDIX source. Teleparty synchronizes
playback controls while each device streams the video directly. Local files stay on your phone.

## Features

- **Browse and search** — Switch servers in Search and find titles across differences in spacing, punctuation, and common spelling mistakes.
- **Continue Watching** — Resume a movie or return to the episode you last played.
- **Bookmarks** — Long-press a card to save a video, season, or series.
- **VLC playback** — Seek, change speed, choose an aspect ratio, or lock the controls and screen rotation.
- **Picture in Picture** — Swipe home during playback to keep watching in a floating window.
- **Audio and subtitles** — Prefer English tracks, switch tracks during playback, import subtitles from Files, or search OpenSubtitles with an API key.
- **Offline Library** — Download a video or an entire folder. Track progress by folder, then browse seasons and episodes offline. Select multiple files to share or delete them.
- **Viewing cache** — Save streams while watching, choose a storage limit, and inspect saved files in Downloads &amp; Storage.
- **Watch together** — Share play, pause, and seek controls in a Teleparty room.

## Install

If you already have a FLUX IPA and a configured [xtool](https://github.com/xtool-org/xtool)
installation, connect your iPhone over USB, unlock it, and trust the computer. Enable Developer
Mode on the phone. From the repository root, install the IPA with your Apple developer account.

```bash
xtool install --usb xtool/FLUX.ipa
```

Replace `xtool/FLUX.ipa` with your IPA’s path if you saved it elsewhere. If you need to create
the IPA first, follow [Build from source](#build-from-source).

## Build from source

### Requirements

- Linux or WSL 2 with USB passthrough for device installation
- Swift 6.4.3 and an xtool release with XCFramework support
- An Apple Darwin SDK configured from an Xcode archive
- An iPhone running iOS 16 or later and an Apple account for signing and installation

Follow the [xtool setup guide](https://github.com/xtool-org/xtool/blob/main/Documentation/xtool.docc/Installation-Linux.md)
to install the toolchain and configure the SDK. The project has been built with xtool
2.0.0-beta.2 and the SDK from Xcode 27.2.

With Swift and xtool on your PATH, run these commands from the repository root.

```bash
swift sdk list
xtool dev build --ipa
```

The unsigned package is written to `xtool/FLUX.ipa`. To build, sign, and run directly on a
connected iPhone, use the following commands.

```bash
xtool devices --usb --no-wait
xtool dev run --usb
```

SwiftPM downloads the VLCKit version pinned in [Package.swift](Package.swift). If the download
is interrupted, the helper can resume it and verify the archive before the next build.

```bash
bash tools/prepare-vlc.sh
export FLUX_VLCKIT_PATH="$(cat .tools/vlckit-path)"
xtool dev build --ipa
```

### Project shortcuts

The root scripts use the local Swiftly and xtool paths in [tools/env.sh](tools/env.sh).
If your tools are installed elsewhere, use the direct commands above.

| Command | Action |
|---------|--------|
| `./build` | Build the unsigned IPA |
| `./install` | Install the existing IPA over USB |
| `./dinstall` | Build, sign, and install on the connected iPhone |

## Currently Supported Platforms

| Platform | Status |
|----------|--------|
| Windows | ✅ Available in [FLUX](https://github.com/shifatsrm09/FLUX) |
| Android | In Development |
| Linux | ✅ Available in [FLUX](https://github.com/shifatsrm09/FLUX) |
| iOS | In active development · iPhone, iOS 16+ |
