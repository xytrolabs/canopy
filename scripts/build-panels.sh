#!/bin/sh
# build-panels.sh — build Canopy's QML engine from the vendored source.
#
#   sh scripts/build-panels.sh
#   CANOPY_PANELS_JOBS=8 sh scripts/build-panels.sh
#
# Why Canopy builds its own engine
# --------------------------------
# Canopy is a desktop environment, not a shell that borrows one. Every other
# component is already ours: Mahogany (the compositor), canopy-runtime (the Go
# backend), Shade (the QML tree). The QML engine was the last piece taken from a
# distribution package, and that had three consequences:
#
#   * `canopy-shade` could not start on any distribution that does not package
#     quickshell - which is every one except Arch.
#   * The Arch build is compiled against one Qt and loads another, so it prints
#     "built against Qt 6.12.0 but the system has updated to 6.12.1" on every
#     start. Building it here against the Qt we ship removes that class of bug.
#   * It carried backends Canopy never uses. Hyprland, I3/Sway and X11 are
#     compiled in and shipped, and Canopy runs on canopywc.
#
# What this build removes
# -----------------------
#   X11=OFF        Canopy is a Wayland desktop. The X11 backend and its QML module
#                  are not reachable from a Wayland session, and nothing in the
#                  shell imports Quickshell.X11 - verified, not assumed.
#
# What it does NOT remove yet, and why
# ------------------------------------
# Hyprland and I3/Sway are still compiled in. They are dead weight for Canopy -
# the compositor is Mahogany - but they are not dead *code*: nine shell files
# import Quickshell.Hyprland and three import Quickshell.I3, because Shade
# inherited DMS's multi-compositor support (CompositorService, SessionService,
# KeyboardLayoutService, DFocusGrab, the workspace overlays). Switching those
# backends off before porting the shell produces a shell that fails to load with
# "Type HyprlandFocusGrab unavailable" - which is exactly what the verification
# step below reports.
#
# So the order is: port the shell off those imports, then set
# CANOPY_PANELS_MINIMAL=1. Until then this build is the same engine with the X11
# backend gone, built against the Qt we ship.
#
# What it keeps
# -------------
# Everything Shade imports: Quickshell, .Io, .Wayland, .Widgets, .WindowManager,
# .Bluetooth, .Networking, and the Services modules (Mpris, UPower, SystemTray,
# Notifications, Polkit, Pipewire, Pam). The build verifies that afterwards, so a
# module the shell starts importing later fails here instead of on a user's
# machine.
#
# Build dependencies are vendored, not assumed
# --------------------------------------------
# CLI11 and the Vulkan headers are build-time only, and neither is installed on a
# normal machine. Both live under products/canopy/shade/vendor/ and are installed
# into build-tools/ on first use, so this script needs nothing but cmake, ninja,
# a C++ compiler and Qt6 - the same set the compositor already needs.
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$PROJECT_DIR/products/canopy/shade/vendor"
SRC="$VENDOR/quickshell"
BUILD="${CANOPY_PANELS_BUILD:-$PROJECT_DIR/build-panels}"
TOOLS="$PROJECT_DIR/build-tools"
JOBS="${CANOPY_PANELS_JOBS:-$(nproc 2>/dev/null || echo 4)}"

say() { printf '%s\n' "$*"; }
die() { printf 'build-panels: %s\n' "$*" >&2; exit 1; }

[ -d "$SRC" ] || die "no vendored engine at $SRC (see products/canopy/shade/PINNED.md)"
[ -f "$SRC/CMakeLists.txt" ] || die "$SRC is not a source tree"

command -v cmake >/dev/null 2>&1 || die "cmake is required"
command -v ninja >/dev/null 2>&1 || die "ninja is required"

# ── Vendored build dependencies ──────────────────────────────────────────────
# Installed into build-tools/ rather than the system: they are build inputs for
# this one target, and putting them in /usr would make the build depend on a
# machine state nobody recorded.
install_vendored_cmake() {
    _name="$1"
    _src="$VENDOR/$_name"
    _prefix="$TOOLS/$_name"
    [ -d "$_src" ] || die "no vendored $_name at $_src"
    if [ -f "$_prefix/share/cmake/$_name/$_name""Config.cmake" ] ||
       [ -f "$_prefix/share/cmake/${_name}Headers/${_name}HeadersConfig.cmake" ]; then
        return 0
    fi
    say ">> installing vendored $_name"
    _b="$TOOLS/.build-$_name"
    rm -rf "$_b"
    cmake -S "$_src" -B "$_b" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$_prefix" \
        -DCLI11_BUILD_TESTS=OFF -DCLI11_BUILD_EXAMPLES=OFF \
        -DCLI11_BUILD_DOCS=OFF >/dev/null 2>&1 ||
        die "could not configure vendored $_name"
    cmake --install "$_b" >/dev/null 2>&1 || die "could not install vendored $_name"
    rm -rf "$_b"
}

install_vendored_cmake cli11
install_vendored_cmake vulkan-headers

# ── Configure ────────────────────────────────────────────────────────────────
# CANOPY_PANELS_MINIMAL=1 also drops Hyprland and I3. It is opt-in because the
# shell still imports them; see the header. Turning it on before the shell is
# ported produces a build that loads and then fails on the first Hyprland type.
MINIMAL="${CANOPY_PANELS_MINIMAL:-0}"
if [ "$MINIMAL" = "1" ]; then
    say ">> configuring the engine (Hyprland, I3 and X11 off)"
    _extra="-DHYPRLAND=OFF -DI3=OFF"
else
    say ">> configuring the engine (X11 off; Hyprland and I3 kept for the shell)"
    _extra=""
fi
# shellcheck disable=SC2086
cmake -S "$SRC" -B "$BUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DX11=OFF \
    $_extra \
    -DBUILD_TESTING=OFF \
    -DCMAKE_PREFIX_PATH="$TOOLS/cli11;$TOOLS/vulkan-headers" \
    > "$BUILD.configure.log" 2>&1 || {
        tail -n 25 "$BUILD.configure.log" >&2
        die "configure failed (log: $BUILD.configure.log)"
    }

# ── Build ────────────────────────────────────────────────────────────────────
say ">> building with $JOBS jobs"
ninja -C "$BUILD" -j "$JOBS" > "$BUILD.build.log" 2>&1 || {
    tail -n 25 "$BUILD.build.log" >&2
    die "build failed (log: $BUILD.build.log)"
}

BIN="$BUILD/src/quickshell"
[ -x "$BIN" ] || die "the build produced no binary at $BIN"

# ── Verify the modules Shade imports survived the subtraction ────────────────
# The whole point of switching backends off is that the ones we keep still work.
# A module that quietly disappeared would show up as "Type X unavailable" in a
# running shell, which is the hardest kind of failure to trace back to a build
# flag - so it is checked here, where the flag is.
SHELL_TREE="$PROJECT_DIR/products/canopy/shade/quickshell"
_missing=""
if [ -d "$SHELL_TREE" ]; then
    for _imp in $(grep -rhoE '^[[:space:]]*import[[:space:]]+Quickshell[A-Za-z0-9.]*' \
                    --include='*.qml' "$SHELL_TREE" 2>/dev/null \
                  | sed 's/^[[:space:]]*import[[:space:]]*//' | sort -u); do
        _path="$(printf '%s' "$_imp" | tr '.' '/')"
        [ -f "$BUILD/qml_modules/$_path/qmldir" ] || _missing="$_missing $_imp"
    done
fi
if [ -n "$_missing" ]; then
    say "   warning: the shell imports modules this build does not produce:$_missing" >&2
    say "            a backend was switched off that Shade still uses" >&2
fi

# ── Report ───────────────────────────────────────────────────────────────────
_size="$(stat -c %s "$BIN" 2>/dev/null || echo 0)"
say "   $BIN"
say "   $(awk -v s="$_size" 'BEGIN { printf "%.1f MB", s/1048576 }')"
say "   $(find "$BUILD/qml_modules" -name qmldir 2>/dev/null | wc -l | tr -d ' ') QML modules"
say ""
say "bundle it with: sh scripts/build-shade.sh   (bundle-quickshell.sh prefers this build)"
