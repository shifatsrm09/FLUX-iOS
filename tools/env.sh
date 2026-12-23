#!/usr/bin/env bash
FLUX_IOS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$FLUX_IOS_ROOT/.tools/swiftly/env.sh"
export PATH="$FLUX_IOS_ROOT/.tools/xtool-1.26.0/squashfs-root/usr/bin:$PATH"
flux_run_tool() {
    if [[ -n "${FLUX_SWIFT_LIBS:-}" ]]; then
        LD_LIBRARY_PATH="$FLUX_SWIFT_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" command "$@"
    else
        command "$@"
    fi
}
xtool() { flux_run_tool "$FLUX_IOS_ROOT/.tools/xtool-1.26.0/squashfs-root/AppRun" "$@"; }

# Fedora's ncurses and libcurl builds lack the ELF versions Swift expects.
# Use only the matching runtime libraries from the project's xtool AppImage.
flux_runtime="$FLUX_IOS_ROOT/.tools/xtool-1.26.0/squashfs-root/usr/lib"
FLUX_SWIFT_LIBS=""
flux_libs="$FLUX_IOS_ROOT/.tools/swift-libs"
if [[ -f /etc/fedora-release && -d "$flux_runtime" ]]; then
    mkdir -p "$flux_libs"
    for lib in libtinfo.so.6 libncurses.so.6 libcurl.so.4 libldap-2.5.so.0 liblber-2.5.so.0 libsasl2.so.2; do
        if [[ -f "$flux_runtime/$lib" && ! "$flux_libs/$lib" -ef "$flux_runtime/$lib" ]]; then
            ln -sfn "$flux_runtime/$lib" "$flux_libs/$lib"
        fi
    done
    # Keep system tools (especially Fedora curl) on their native libraries.
    FLUX_SWIFT_LIBS="$flux_libs"
    swift() { flux_run_tool swift "$@"; }
    swiftc() { flux_run_tool swiftc "$@"; }
    swift-package() { flux_run_tool swift-package "$@"; }
    unset lib
fi
unset flux_libs flux_runtime
