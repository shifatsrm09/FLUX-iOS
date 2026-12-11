#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
archive=".tools/downloads/VLCKit-4.0-20261209-2142.zip"
checksum="d24dd8461168aa5a6e5f5248b0d21bd6dcf91345115c966da2edb19c8c480aa5"
mkdir -p .tools/downloads
if [[ ! -f "$archive" ]] || [[ "$(stat -c %s "$archive")" != 874164291 ]]; then
    curl --http1.1 --location --fail --retry 8 --retry-all-errors \
        --connect-timeout 30 --continue-at - \
        https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20261209-2142.zip \
        --output "$archive"
fi
printf '%s  %s\n' "$checksum" "$archive" | sha256sum --check
python3 - <<'PY'
import pathlib, zipfile
root = pathlib.Path(".tools/vlckit")
root.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(".tools/downloads/VLCKit-4.0-20261209-2142.zip") as archive:
    for entry in archive.infolist():
        target = (root / entry.filename).resolve()
        if not target.is_relative_to(root.resolve()):
            raise ValueError("Invalid path in archive")
    archive.extractall(root)
frameworks = list(root.rglob("VLCKit.xcframework"))
if len(frameworks) != 1:
    raise ValueError("Expected one VLCKit XCFramework")
pathlib.Path(".tools/vlckit-path").write_text(str(frameworks[0]))
PY
