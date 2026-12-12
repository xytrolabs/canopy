#!/bin/sh
# bundle-tools.sh — put the small helper programs Canopy spawns inside the payload.
#
#   sh scripts/bundle-tools.sh <stage-dir>
#
# Why
# ---
# The payload already carries the compositor, the shell, the QML engine and their
# whole library closure. What it did not carry were the handful of tiny programs
# the desktop shells out to by name: `grim` and `slurp` for a screenshot when the
# shell's own capture is unavailable, `wl-copy`/`wl-paste` for the clipboard.
#
# They are 40-50 KB each and their libraries are almost entirely already in the
# bundle, so leaving them to the distribution was a bad trade: it is the one
# remaining reason a Canopy install can be complete and still have a dead
# screenshot key. `canopy-screenshot` already falls back to grim+slurp, and
# ScreenshotService pipes PNGs through wl-copy.
#
# What is NOT here, and cannot be
# -------------------------------
# D-Bus, PipeWire, WirePlumber, NetworkManager, BlueZ, UPower and polkit are
# daemons, not programs. They are started by the init system, run as their own
# users, own hardware and system state, and are shared by every application on
# the machine. A copy inside a desktop payload would be a second bus, a second
# audio server and a second network stack - not a self-contained desktop. Those
# stay host-provided and are reported by `canopy-host-deps`.
#
# Xwayland is deliberately not bundled either: it needs libdecor, libepoxy,
# libnettle, libtirpc, libXfont2, libxcvt, libxshmfence, libfontenc, libei and
# liboeffis, and it is a server that must match the compositor's protocol
# version. It is a recommended dependency, not a required one - X11 apps are the
# only thing that stops working without it.
set -eu

STAGE="${1:-}"
[ -n "$STAGE" ] || { echo "usage: bundle-tools.sh <stage-dir>" >&2; exit 2; }
[ -d "$STAGE" ] || { echo "bundle-tools: no such stage directory: $STAGE" >&2; exit 2; }

say() { printf '%s\n' "$*"; }

mkdir -p "$STAGE/bin" "$STAGE/lib"

# The programs, in the order they matter. Each is optional: a build machine
# without one simply does not carry it, and the shell falls back to the host's.
TOOLS="grim slurp wl-copy wl-paste"

# Same exclusion list as build-shade.sh and bundle-quickshell.sh: glibc and the
# GPU stack must come from the host.
bundle_closure() {
    _bin="$1"
    _dest="$2"
    [ -x "$_bin" ] || return 0
    ldd "$_bin" 2>/dev/null | awk '/=>/ { print $3 }' | sort -u | while IFS= read -r _lib; do
        [ -f "$_lib" ] || continue
        case "$_lib" in
            */ld-linux*|*/libc.so*|*/libm.so*|*/libpthread.so*|*/librt.so*|*/libdl.so* \
            |*/libresolv.so*|*/libutil.so*|*/libnss_*) continue ;;
            */libEGL.so*|*/libGLESv2.so*|*/libGLESv1_CM.so*|*/libGLX.so*|*/libGL.so* \
            |*/libGLdispatch.so*|*/libOpenGL.so*|*/libglvnd.so*|*/libwayland-egl.so* \
            |*/libgbm.so*|*/libdrm.so*|*/libvulkan.so*|*/_drirc*|*/libnvidia* \
            |*/libgallium*|*/libMesa*|*/libLLVM*) continue ;;
        esac
        _name="$(basename "$_lib")"
        [ -f "$_dest/$_name" ] || cp -L "$_lib" "$_dest/$_name" 2>/dev/null || true
    done
}

_bundled=""
_missing=""
for _tool in $TOOLS; do
    _src="$(command -v "$_tool" 2>/dev/null || true)"
    if [ -z "$_src" ]; then
        _missing="$_missing $_tool"
        continue
    fi
    install -m755 "$_src" "$STAGE/bin/$_tool"
    bundle_closure "$_src" "$STAGE/lib"
    _bundled="$_bundled $_tool"
done

if [ -n "$_bundled" ]; then
    say "   bundled:$_bundled"
fi
if [ -n "$_missing" ]; then
    say "   not on this build machine, left to the host:$_missing"
fi

# Runpaths: the tools find the bundle through $ORIGIN/../lib, and the libraries
# they pulled in need $ORIGIN so they can find each other.
CANOPY_PATCHELF="${CANOPY_PATCHELF:-$(command -v patchelf 2>/dev/null || true)}"
if [ -z "$CANOPY_PATCHELF" ]; then
    _pf="$(cd "$(dirname "$0")/.." && pwd)/build-tools/patchelf"
    [ -x "$_pf" ] && CANOPY_PATCHELF="$_pf"
fi
if [ -n "$CANOPY_PATCHELF" ] && [ -x "$CANOPY_PATCHELF" ]; then
    for _tool in $TOOLS; do
        [ -x "$STAGE/bin/$_tool" ] || continue
        "$CANOPY_PATCHELF" --set-rpath '$ORIGIN/../lib' "$STAGE/bin/$_tool" 2>/dev/null || true
    done
    # Only the libraries this script added: the rest were already given $ORIGIN
    # by the compositor and engine bundlers.
    for _lib in "$STAGE/lib"/*.so*; do
        [ -f "$_lib" ] || continue
        [ -L "$_lib" ] && continue
        "$CANOPY_PATCHELF" --set-rpath '$ORIGIN' "$_lib" 2>/dev/null || true
    done
fi

# Verify: a bundled tool that cannot load is worse than no bundled tool, because
# the shell finds it on PATH and then fails instead of falling back.
_broken=""
for _tool in $TOOLS; do
    [ -x "$STAGE/bin/$_tool" ] || continue
    _unresolved="$(LD_LIBRARY_PATH="$STAGE/lib" ldd "$STAGE/bin/$_tool" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
    [ -z "$_unresolved" ] || _broken="$_broken $_tool($_unresolved)"
done
if [ -n "$_broken" ]; then
    say "   warning: bundled tools with unresolved libraries:$_broken" >&2
    say "            these are expected to be the GPU stack, which comes from the host" >&2
fi
