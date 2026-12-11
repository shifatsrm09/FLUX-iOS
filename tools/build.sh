#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
cd "$FLUX_IOS_ROOT"
if [[ -f .tools/vlckit-path ]]; then
    export FLUX_VLCKIT_PATH
    FLUX_VLCKIT_PATH="$(cat .tools/vlckit-path)"
fi
xtool dev build --ipa "$@"
