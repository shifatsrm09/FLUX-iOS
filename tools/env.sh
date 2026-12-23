#!/usr/bin/env bash
FLUX_IOS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$FLUX_IOS_ROOT/.tools/swiftly/env.sh"
flux_xtool_version=1.26.0
if [[ "${FLUX_BUILD_ONLY:-}" == 1 ]]; then
    flux_xtool_version=beta.4
fi
flux_xtool_dir="$FLUX_IOS_ROOT/.tools/xtool-${flux_xtool_version}/squashfs-root"
export PATH="$flux_xtool_dir/usr/bin:$PATH"
flux_run_tool() {
    if [[ -n "${FLUX_SWIFT_LIBS:-}" ]]; then
        LD_LIBRARY_PATH="$FLUX_SWIFT_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" command "$@"
    else
        command "$@"
    fi
}
xtool() { flux_run_tool "$flux_xtool_dir/AppRun" "$@"; }

# Fedora's ncurses and libcurl builds lack the ELF versions Swift expects.
# Use only the matching runtime libraries from the project's xtool AppImage.
flux_runtime="$flux_xtool_dir/usr/lib"
FLUX_SWIFT_LIBS=""
flux_libs="$FLUX_IOS_ROOT/.tools/swift-libs-$flux_xtool_version"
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
