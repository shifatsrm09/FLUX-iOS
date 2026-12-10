# FLUX-ios

Native SwiftUI iOS port of FLUX, with VLC playback through VLCKit and a
SwiftPM/xtool build workflow from Windows via WSL. Minimum target: iOS 16.

This is an initial, uncompiled development scaffold, not the stable Windows app
or a complete feature port. All project changes belong in this repository.
`M:\WorkDIR\FLUX` is read-only reference material.

## Current scope

- Dark SwiftUI stream-entry screen, HTTP/HTTPS URL validation, and last-opened URL.
- VLCKit video surface with play/pause and close controls.
- Pause when leaving the foreground; stop and release the video surface on close.
- xtool app metadata and a PowerShell build wrapper.

Catalog/search, playback error and buffering UI, seek/progress restoration,
audio/subtitle selection, bookmarks, downloads, offline library, and Teleparty
are not implemented yet. The last-opened URL is stored locally in UserDefaults;
do not use secret-bearing links on shared devices.

## Windows setup

Follow the [official xtool Linux/Windows guide](https://github.com/xtool-org/xtool/blob/main/Documentation/xtool.docc/Installation-Linux.md).
xtool runs through WSL, not the Windows Swift compiler.

1. Have a working WSL 2 Linux distribution. Check `wsl --list --verbose` from
   PowerShell. System installation and toolchain setup occur outside this repo;
   they have not been performed by this scaffold.
2. Inside WSL, install the Swift version required by the xtool release you choose,
   then install that xtool release and verify `swift --version` and `xtool --help`.
3. Obtain the matching Xcode `.xip` from Apple's developer downloads after signing
   in and accepting Apple's terms. Run `xtool setup` interactively inside WSL to
   configure authentication and extract the Darwin SDK. Verify `swift sdk list`.
   Never put Apple credentials, signing keys, or the Xcode archive in git.
4. For device deployment, configure USB passthrough/usbmuxd as described by xtool,
   connect and trust the iPhone, enable Developer Mode when required, and check
   `xtool devices`.
5. Choose your signing bundle identifier in `xtool.yml` before distribution.

From this repository in PowerShell:

```powershell
.\tools\build.ps1
.\tools\build.ps1 -Action run
# To choose a distribution:
.\tools\build.ps1 -Distribution Ubuntu
```

Equivalent commands inside WSL, after changing into this repository's mounted
directory, are `xtool dev build` and `xtool dev run`. The wrapper passes the
actual Windows project path to WSL; it does not assume M: is mounted at /mnt/m.
The drive must still be accessible to the selected WSL distribution.

## VLC dependency

`Package.swift` pins the binary URL and SHA-256 published in
[VideoLAN's official Swift package](https://github.com/videolan/vlckit/blob/master/Package.swift)
at project creation. It is the **VLCKit 4 development snapshot dated 2026-12-09**,
not a stable release. SwiftPM downloads it on first resolution. Windows VLC DLLs
cannot be reused on iOS.

First build must verify that xtool processes this XCFramework, links its device
slice and embeds/signs all required frameworks. API compatibility and playback
are unverified until that succeeds. Keep the dependency pinned, commit the
generated Package.resolved if one is produced, and review VideoLAN's license and
redistribution requirements before shipping.

## Validation status and next checkpoint

The authoring environment has no Swift command available. WSL enumeration fails
with `Wsl/E_ACCESSDENIED`; the Docker Linux engine is unavailable. Consequently,
no iOS build, IPA, simulator run, or device playback test has succeeded yet.
The plist XML and PowerShell syntax can be checked locally, but these do not
validate Swift or VLC linkage.

Next checkpoint: resolve the binary and compile with xtool, fix any SDK/VLCKit
integration errors, then test a reachable HTTPS stream and a BDIX HTTP stream
on a physical iPhone. Verify local-network permission, audio, pause/resume,
rotation, dismissal, failed URLs, and background interruption. Add observable
playback/error state before expanding the catalog UI.

BDIX server reachability depends on the phone's network. The plist declares
local-network use and media/local-network transport exceptions; actual HTTP
behavior with VLCKit needs device verification.
