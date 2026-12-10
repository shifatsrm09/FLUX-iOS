#!/usr/bin/env bash
FLUX_IOS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$FLUX_IOS_ROOT/.tools/swiftly/env.sh"
export PATH="$FLUX_IOS_ROOT/.tools/xtool-beta/squashfs-root/usr/bin:$PATH"
xtool() { "$FLUX_IOS_ROOT/.tools/xtool-beta/squashfs-root/AppRun" "$@"; }
