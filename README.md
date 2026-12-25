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
  <a href="#installation" aria-label="Install FLUX on iPhone">
    <img src="public/install-button.svg" alt="Install FLUX on iPhone" width="265" height="38">
  </a>
</p>

<p align="center">
  <a href="https://github.com/shifatsrm09/FLUX-ios/releases">All Releases</a>
  · <a href="#a-look-around">A look around</a>
  · <a href="#teleparty">Teleparty</a>
  · <a href="#installation">Installation</a>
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

## Sync Devices

In FLUX on Windows, open **Settings → Sync Devices** and create a code. Scan the QR
with iPhone Camera and tap the FLUX prompt, or enter the ten digits under **Settings →
Sync Devices** on iPhone. Compare all three groups of characters. If they match,
tap **Codes match** once on the joining device. The host links automatically.
Keep the QR and code private. Anyone with the active code can join.

The five-minute link contains only the pairing code. Each trusted device can invite
or disconnect others. FLUX syncs online bookmarks and playback history, including
Continue Watching, through encrypted records. Pausing, closing the player and finishing
a video save progress. Pending changes retry on reconnect. Local files stay on the device.
Disconnecting the last device deletes the cloud copy. There is no account recovery.

The client uses CryptoKit and [Monocypher](Vendor/CMonocypher/LICENCE.md) for
compatibility with FLUX on Windows.

## Installation

You can install `FLUX.ipa` using your preferred IPA sideloading method. The steps below use
[Sideloadly](https://sideloadly.io/). For a visual walkthrough, [search YouTube for Sideloadly tutorials](https://www.youtube.com/results?search_query=how+to+install+ipa+on+iphone+using+sideloadly+auto+refresh).

1. On your iPhone, open **Settings → Privacy & Security → Developer Mode** and turn it on. Restart your iPhone and confirm when prompted.
2. Download `FLUX.ipa` from [FLUX for iOS Releases](https://github.com/shifatsrm09/FLUX-ios/releases) to your computer.
3. Connect your iPhone to your computer and open **Sideloadly**. Select your iPhone, drag in `FLUX.ipa`, enter your Apple ID, and enable **Auto Refresh**. Click **Start**.
4. On your iPhone, open **Settings → General → VPN & Device Management**. Under **Developer App**, select your Apple ID and tap **Trust**. You can now open FLUX.

**Installation video** — Coming soon.

## Currently Supported Platforms

| Platform | Status |
|----------|--------|
| Windows | ✅ Available in [FLUX](https://github.com/shifatsrm09/FLUX) |
| Android | In Development |
| Linux | ✅ Available in [FLUX](https://github.com/shifatsrm09/FLUX) |
| iOS | In active development · iPhone, iOS 16+ |
