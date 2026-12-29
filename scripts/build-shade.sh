#!/bin/sh
# build-shade.sh — package Canopy's flagship desktop (Shade) as one artifact.
#
#   sh scripts/build-shade.sh
#   CANOPY_COMPOSITOR_BUILD=/path/to/build-compositor sh scripts/build-shade.sh
#
# What goes in, and why:
#
#   bin/canopywc          Mahogany — the compositor, shared with Canopy-Go
#   bin/canopy-shade      the launcher (quickshell + the QML tree)
#   bin/canopy-session    the session a display manager runs: it starts canopywc,
#                         which autostarts the shell
#   share/canopy/shade/   the fork: quickshell/ + dux-qml-common/ + licence + notes
#   share/wayland-sessions/canopy.desktop   the session a display manager lists
#   lib/                  the libraries canopywc needs, with an $ORIGIN rpath
#
# Shade does not need Dux's Go daemon: the QML carries its own services and falls
# back to synchronous theme generation when nothing is listening on the DMS socket.
# That is why this payload is a QML tree rather than a second executable.
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION" 2>/dev/null || echo dev)"
SHADE="$PROJECT_DIR/products/canopy/shade"
STAGE="$PROJECT_DIR/build-shade"
DIST="$PROJECT_DIR/dist"
COMPOSITOR="${CANOPY_COMPOSITOR_BIN:-${CANOPY_COMPOSITOR_BUILD:-$PROJECT_DIR/build-compositor}/canopywc}"

# Which product this payload is. Canopy and Willow Shell are the same desktop -
# Mahogany plus Shade - and differ only in identity, licence and config directory.
# The product decides the session entry's Name=, the PRODUCT marker the session
# launcher reads, and the config directory the shell keeps its settings in, so it
# has to be threaded through here rather than stamped on afterwards.
PRODUCT="${CANOPY_PRODUCT:-canopy}"
case "$PRODUCT" in
    canopy)    PRODUCT_LABEL="Canopy" ;;
    willow)    PRODUCT_LABEL="Willow" ;;
    *)
        printf 'build-shade: CANOPY_PRODUCT must be "canopy" or "willow", got "%s"\n' "$PRODUCT" >&2
        exit 2
        ;;
esac
OUT="$DIST/$PRODUCT-$VERSION.tar.gz"

say() { printf '%s\n' "$*"; }
die() { printf 'build-shade: %s\n' "$*" >&2; exit 1; }

[ -d "$SHADE/quickshell" ] || die "no vendored fork at $SHADE/quickshell"
[ -d "$SHADE/quickshell/DCommon" ] || die "quickshell/DCommon is missing: the tree is not self-contained (see PINNED.md)"
[ -x "$COMPOSITOR" ] || die "canopywc is not built: $COMPOSITOR"

say ">> staging $PRODUCT_LABEL $VERSION (Shade)"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/lib" "$STAGE/share/canopy/shade" \
         "$STAGE/share/wayland-sessions" "$STAGE/share/doc/canopy" \
         "$STAGE/share/tmpfiles.d"

# Xwayland's socket directory. wlroots creates /tmp/.X11-unix without the sticky
# bit and then refuses to use it, and a non-root session cannot chmod a directory
# root owns. The tmpfiles entry is the one place the mode can be set before any
# session runs; the compositor also repairs it when it can.
install -m644 "$PROJECT_DIR/packaging/tmpfiles.d/canopy-x11.conf" \
    "$STAGE/share/tmpfiles.d/canopy-x11.conf"

install -m755 "$COMPOSITOR" "${STAGE}/bin/canopywc"
install -m755 "$SHADE/canopy-shade" "$STAGE/bin/canopy-shade"

# canopy-stream — the GameStream server. A Wayland client and a network server in
# one process: it creates a virtual output at the client's mode, captures it
# through ext-image-copy-capture, and injects input through the compositor's
# virtual devices. Built from the same tree as the shell, so it is the same
# release and the same protocol support.
STREAM="${CANOPY_STREAM_BIN:-$PROJECT_DIR/build-release/canopy-stream}"
if [ -x "$STREAM" ]; then
    install -m755 "$STREAM" "$STAGE/bin/canopy-stream"
else
    say "   canopy-stream not built ($STREAM); the payload will not carry it"
fi

# The session entry must start a session, not just a shell. `canopy-shade` draws
# the desktop but owns no compositor: a display manager that ran it directly gave
# a shell with no `canopywc` behind it, no `CANOPY_SOCKET`, no seeded keybinds and
# no `~/.config/canopy` — a bar whose widgets react to nothing. `canopy-session`
# is the missing step: it establishes the runtime dir, seeds the compositor config
# and starts canopywc, which autostarts the shell.
#
# Named after the product, like every other binary here: canopy-session for this
# desktop, canopy-go-session for Canopy-Go. One pattern, so "which binary starts
# which desktop" needs no lookup. canopy-shade-session was the old name and stays
# as an alias, because session entries and scripts written before the rename point
# at it.
install -m755 "$PROJECT_DIR/scripts/canopy-session" "$STAGE/bin/canopy-session"
ln -sfn canopy-session "$STAGE/bin/canopy-shade-session"
# The product's own session name, so `product_of` can tell which desktop this is
# from $0 alone — the strongest of its three signals, and the only one that
# describes what the user actually asked to start. Without it a Willow payload's
# session entry ran `canopy-session`, which resolved to "canopy" and gave the
# install Canopy's config directory and identity.
if [ "$PRODUCT" != "canopy" ]; then
    ln -sfn canopy-session "$STAGE/bin/$PRODUCT-session"
fi
# The IPC helper the keybinds call by name. `qs ipc call …` cannot reach a shell
# started with an absolute path - Quickshell only resolves instances it found under
# <xdg config>/quickshell/<name> - so every shell keybind goes through this.
install -m755 "$PROJECT_DIR/scripts/canopy-ipc" "$STAGE/bin/canopy-ipc"

# Which product this payload is. The session launcher reads it (and
# `canopy-update` does too, in the payloads that carry it), so the same launcher
# installed by both products still starts the right desktop.
printf '%s\n' "$PRODUCT" > "$STAGE/share/canopy/PRODUCT"

# The compositor's default configuration carries Canopy's keybinds. Without it a
# fresh install has a panel and no way to open anything: the shell's actions are
# reached through these chords.
install -m644 "$SHADE/compositor.toml" "$STAGE/share/canopy/compositor.toml"

# Adds shipped keybinds to a config that already exists, so a shortcut introduced in
# a later release reaches people who installed before it did. It never rewrites a
# bind that is already there.
install -m755 "$PROJECT_DIR/scripts/merge-keybinds.py" "$STAGE/share/canopy/merge-keybinds.py"
# The desktop's portal configuration. It names the wlr backend for Screenshot and
# ScreenCast (the only one that hands a portal session the whole desktop) and the GTK
# backend for the file chooser and everything else. Without it a fresh install falls
# back to whichever portal happens to be installed, which on a wlr desktop is the GTK
# one: screenshots then fail, and the failure looks like the screenshot key is broken.
#
# It is installed next to the other XDG data rather than under the runtime, because
# xdg-desktop-portal reads it from XDG_DATA_DIRS - and the file name has to match
# XDG_CURRENT_DESKTOP, which the session sets to the product label.
if [ -f "$PROJECT_DIR/config/xdg-desktop-portal/canopy-portals.conf" ]; then
    install -Dm644 "$PROJECT_DIR/config/xdg-desktop-portal/canopy-portals.conf" \
        "$STAGE/share/xdg-desktop-portal/canopy-portals.conf"
    install -Dm644 "$PROJECT_DIR/config/xdg-desktop-portal/canopy-portals.conf" \
        "$STAGE/share/xdg-desktop-portal/Canopy-portals.conf"
fi
# What this package needs from the host, shipped with the payload rather than
# declared in xpkg.json. xpkg's `deps` names other xpkg packages and aborts on a
# name the repository does not carry, so distribution packages cannot go there;
# its library scan covers linked ELF files only. The table and the checker travel
# together so `canopy-shade --doctor`, `canopy-session` and the install hook all
# read the same list.
# The launcher that runs applications which asked to start with the session. It is
# a program the compositor never called: XDG autostart was simply not implemented,
# so every entry in ~/.config/autostart was written and ignored.
install -m755 "$PROJECT_DIR/scripts/canopy-autostart" "$STAGE/bin/canopy-autostart"
mkdir -p "$STAGE/share/canopy/scripts"
install -m755 "$PROJECT_DIR/scripts/install-icon.sh" "$STAGE/share/canopy/scripts/install-icon.sh"
# Carries an improved decoration default to configs seeded by an older release.
install -m755 "$PROJECT_DIR/scripts/upgrade-appearance.py" "$STAGE/share/canopy/upgrade-appearance.py"
# Adds the [include.optional] table the settings pages write their fragments into,
# so an install seeded before those fragments existed still picks them up.
install -m755 "$PROJECT_DIR/scripts/ensure-includes.py" "$STAGE/share/canopy/ensure-includes.py"
# The table and the checker travel together so `canopy-shade --doctor`,
# `canopy-session` and the install hook all read the same list.
# ── Licences ─────────────────────────────────────────────────────────────────
# The payload bundles Qt6 (LGPL-3.0) and the Quickshell engine (LGPL-3.0/GPL-3.0), and
# those licences require their text to travel with the binaries. It is also the only
# place a user can read what they actually installed, since a .run carries no package
# metadata. XPL-1.0 (ours), MIT (the parts we descend from) and the GPL/LGPL texts
# all land in share/canopy/licenses/.
mkdir -p "$STAGE/share/canopy/licenses"
for f in LICENSE NOTICE THIRD-PARTY.md LICENSE-MIT; do
    [ -f "$PROJECT_DIR/$f" ] && install -m644 "$PROJECT_DIR/$f" "$STAGE/share/canopy/licenses/$f"
done
install -m644 "$PROJECT_DIR/compositor/LICENSE" "$STAGE/share/canopy/licenses/Umbriel-MIT.txt" 2>/dev/null || true
install -m644 "$PROJECT_DIR/products/canopy/runtime/vendor/dux-core/LICENSE" \
    "$STAGE/share/canopy/licenses/du-core-MIT.txt" 2>/dev/null || true
install -m644 "$PROJECT_DIR/products/canopy/shade/vendor/quickshell/LICENSE" \
    "$STAGE/share/canopy/licenses/Quickshell-LGPL-3.0.txt" 2>/dev/null || true
install -m644 "$PROJECT_DIR/products/canopy/shade/vendor/quickshell/LICENSE-GPL" \
    "$STAGE/share/canopy/licenses/Quickshell-GPL-3.0.txt" 2>/dev/null || true
# Qt's own texts come from the Qt that was actually built against.
for d in /usr/share/licenses/qt6-base "/usr/local/share/canopy/shade-runtime/licenses"; do
    [ -d "$d" ] || continue
    for f in LGPL-3.0-only.txt GPL-3.0-only.txt; do
        [ -f "$d/$f" ] && install -m644 "$d/$f" "$STAGE/share/canopy/licenses/$f"
    done
done

mkdir -p "$STAGE/share/canopy/host-deps"
install -m644 "$PROJECT_DIR/scripts/lib-distro.sh" "$STAGE/share/canopy/host-deps/lib-distro.sh"
install -m755 "$PROJECT_DIR/scripts/canopy-host-deps" "$STAGE/share/canopy/host-deps/canopy-host-deps"

# ── Shared desktop payload ───────────────────────────────────────────────────
# The same trees the Canopy-Go payload carries, staged here too. They were missing
# from this payload entirely, which had three visible consequences:
#
#   * install-icon.sh looks for assets/canopy.png and exits 1 when it is absent, so
#     a flagship install had no icon at all - the launcher, the dock and the window
#     list all fell back to a generic placeholder.
#   * no wallpapers, no bundled fonts, no .desktop entries: the desktop started
#     with whatever the distribution happened to provide.
#   * build-xpkg.sh reads this layout (assets/, config/, compositor/, scripts/) and
#     refused to package the flagship, which is why the canopy xpkg sat at
#     2026.11.28.6 while canopy-go moved on.
#
# Staging them here rather than teaching the packager to reach into the source tree
# means the package is built from exactly what the .run installer installs.
cp -a "$PROJECT_DIR"/assets/. "$STAGE/assets/"
cp -a "$PROJECT_DIR"/config/. "$STAGE/config/"

# The compositor also lives at compositor/canopywc, which is where the xpkg builder
# and the Canopy-Go payload both expect it. bin/canopywc stays: the session launcher
# and the keybinds resolve it from PATH.
mkdir -p "$STAGE/compositor"
install -m755 "$COMPOSITOR" "$STAGE/compositor/canopywc"

# The scripts tree, for the same reason: the packager installs canopy-session,
# canopy-screenshot and canopy-update from here.
mkdir -p "$STAGE/scripts"
for s in canopy-session canopy-screenshot canopy-update canopy-autostart canopy-ipc; do
    [ -f "$PROJECT_DIR/scripts/$s" ] && install -m755 "$PROJECT_DIR/scripts/$s" "$STAGE/scripts/$s"
done

# The effect shader gallery. These are the one thing the shell can do that a shell
# on someone else's compositor cannot, and they used to live only in the source
# tree: no release carried them and no page mentioned them.
if [ -d "$PROJECT_DIR/compositor/examples/effects" ]; then
    mkdir -p "$STAGE/share/effects"
    cp -a "$PROJECT_DIR"/compositor/examples/effects/. "$STAGE/share/effects/"
fi

# The shell's backend, built here from the pinned DMS source. Shipping it is what
# makes the payload self-contained: the launcher runs this binary and never looks
# for a distribution `dms`.
RUNTIME="$PROJECT_DIR/dist/bin/canopy-runtime"
[ -x "$RUNTIME" ] || die "canopy-runtime is not built: run scripts/build-runtime.sh"
install -m755 "$RUNTIME" "$STAGE/bin/canopy-runtime"

# The fork, verbatim. The tree carries its own DCommon, so nothing here is fetched
# from upstream at build time — what is in the repository is what ships.
cp -a "$SHADE/quickshell" "$STAGE/share/canopy/shade/quickshell"
for f in LICENSE VENDOR.md FORK_CHANGES.md PINNED.md VENDOR.sha256; do
    [ -f "$SHADE/$f" ] && cp "$SHADE/$f" "$STAGE/share/canopy/shade/$f"
done

# The shell reports the version it finds next to its own QML tree, and every feature
# that keys on "which release is this" reads it: the welcome window's once-per-release
# marker, the changelog, the About page. Written from the release here rather than left
# to whatever the fork's own copy says - a sync of the upstream tree, or a merge that
# drops this block, silently makes every later release report the same version, and
# then the welcome window shows once and never again.
printf '%s\n' "$VERSION" > "$STAGE/share/canopy/shade/quickshell/VERSION"
# Always written, never left to whatever the fork's own copy says. The source
# tree carries a CODENAME file, so a `[ ! -s ]` guard here meant the staged copy
# kept the previous release's codename and the About page and welcome header
# went on saying "Helium" after the release was renamed.
printf '%s\n' "${CANOPY_CODENAME:-Xenon}" > "$STAGE/share/canopy/shade/quickshell/CODENAME"
if [ "$(cat "$STAGE/share/canopy/shade/quickshell/VERSION")" != "$VERSION" ]; then
    say "error: the staged shell does not report the release version $VERSION" >&2
    exit 1
fi

# A QML error while a child is being created does not fail one widget, it stops the
# rest of the file from being built: the bar is drawn and every widget on it is
# inert, with nothing logged anywhere. Two of those have shipped already, so the
# staged tree is linted here and a build that would do it again stops instead of
# packaging. Missing qmllint is a warning: not every machine has qt6-tools.
if ! sh "$PROJECT_DIR/scripts/check-shell-qml.sh" "$STAGE/share/canopy/shade/quickshell"; then
    printf 'build-shade: refusing to package a shell that cannot build itself\n' >&2
    exit 1
fi

# The launcher looks for the tree next to itself when installed; the session entry
# therefore only has to name the launcher.
#
# The installed path is not one path. A .run payload keeps everything under
# share/canopy/shade-runtime/, an xpkg keeps the tree under share/<product>/shade/,
# and the product name differs (canopy, willow). Rather than bake one of those in
# and break the others, the launcher tries them in order - the same shape
# canopy-ipc already uses, so both helpers resolve the tree the same way.
LAUNCHER="$STAGE/bin/canopy-shade"
python3 - "$LAUNCHER" "$SHADE" <<'PY'
import sys
path, repo = sys.argv[1], sys.argv[2]
src = open(path, encoding="utf-8").read()
old = 'shell_dir="$here/quickshell"'
new = '''shell_dir=""
for _candidate in \\
    "$here/quickshell" \\
    "$here/../share/canopy/shade/quickshell" \\
    "$here/../share/willow/shade/quickshell" \\
    "$here/../share/canopy-go/quickshell" \\
    "$here/../share/canopy-go/shell"
do
    if [ -f "$_candidate/shell.qml" ]; then shell_dir="$_candidate"; break; fi
done
[ -n "$shell_dir" ] || shell_dir="$here/quickshell"'''
assert old in src, "launcher no longer contains the expected shell_dir line"
src = src.replace(old, new)
open(path, "w", encoding="utf-8").write(src)
PY

cat > "$STAGE/share/wayland-sessions/$PRODUCT.desktop" <<EOF
[Desktop Entry]
Name=$PRODUCT_LABEL
Comment=$PRODUCT_LABEL desktop environment — everything the desktop needs, in one session
Exec=env CANOPY_PRODUCT=$PRODUCT /usr/local/bin/$PRODUCT-session
TryExec=/usr/local/bin/$PRODUCT-session
Type=Application
DesktopNames=$PRODUCT_LABEL
EOF

printf '%s\n' "$PRODUCT" > "$STAGE/PRODUCT"
printf '%s\n' "$VERSION" > "$STAGE/VERSION"

# The xpkg manifest and install hook. Written here, not copied in by hand after
# the build: `xpkg-publish add build-shade` packs whatever is in this directory, and
# a manual copy is how a published package ends up carrying the hook from three
# releases ago - including the one that linked /usr/local/share/canopy into itself
# instead of merging, which left an installed shell with no QML tree.
install -m755 "$PROJECT_DIR/packaging/xpkg/post-install.sh" "$STAGE/post-install.sh"
# deps is empty deliberately, and not because there are no dependencies: xpkg's
# `deps` field names other xpkg packages, and a name the repository does not carry
# aborts the install. The compositor, the shell, its runtime and its libraries are
# all inside this payload; the rest - quickshell, the portals, PipeWire, the
# screenshot tools - belongs to the distribution and is declared in
# share/canopy/host-deps/ instead, where it can be checked and named per distro.
cat > "$STAGE/xpkg.json" <<EOF
{
  "name": "canopy",
  "version": "$VERSION",
  "description": "Canopy — Mahogany (Umbriel fork), Shade (Canopy fork of DMS) and canopy-runtime, all built from pinned sources",
  "deps": [],
  "post_install": "post-install.sh"
}
EOF

say ">> bundling canopywc libraries"
ldd "$STAGE/bin/canopywc" 2>/dev/null | awk '/=>/ { print $3 }' | sort -u | while IFS= read -r lib; do
    [ -f "$lib" ] || continue
    case "$lib" in
        # glibc and the loader: bundling them breaks NSS and dlopen.
        */ld-linux*|*/libc.so*|*/libm.so*|*/libpthread.so*|*/librt.so*|*/libdl.so*|*/libresolv.so*|*/libutil.so*) continue ;;
        # The graphics stack must match the kernel and GPU of the target machine.
        #
        # This list has to stay in step with build-release.sh's: it was missing
        # libGLdispatch, libOpenGL, libglvnd, libGLESv1_CM, _drirc and libLLVM, so
        # the flagship payload bundled the dispatcher and the xpkg builder refused
        # it - correctly, because a bundled libglvnd loads a vendor driver built
        # against a different ABI and the compositor then renders nothing.
        */libEGL.so*|*/libGLESv2.so*|*/libGLESv1_CM.so*|*/libGLX.so*|*/libGL.so* \
        |*/libGLdispatch.so*|*/libOpenGL.so*|*/libglvnd.so*|*/libwayland-egl.so* \
        |*/libgbm.so*|*/libdrm.so*|*/libvulkan.so*|*/_drirc*|*/libnvidia* \
        |*/libgallium*|*/libMesa*|*/libLLVM*) continue ;;
    esac
    cp -Ln "$lib" "$STAGE/lib/$(basename "$lib")"
done
BUNDLED="$(find "$STAGE/lib" -maxdepth 1 -type f | wc -l | tr -d ' ')"
say "   $BUNDLED libraries"

# The QML engine and the Qt6 runtime it needs, inside the payload.
#
# Shade is Quickshell + QML, and until now the payload carried the QML tree but
# not the engine that runs it: `canopy-shade` looked for `qs` on PATH and told the
# user to install a distribution package. That made the flagship the one Canopy
# product that could not be installed on a machine whose repositories do not carry
# quickshell - which is every distribution except Arch - and it made "Canopy is
# installed" depend on a package Canopy does not control.
#
# Bundling the binary alone is not enough: a quickshell built against the build
# machine's Qt6 loads that Qt6 at run time, so a payload carrying only `qs` fails
# on a host with a different Qt minor version or a different ICU soname. The
# engine, the Qt6 libraries, the QML modules the shell imports and the plugins Qt
# loads by name all travel together. scripts/bundle-quickshell.sh stages them and
# verifies that every module the tree imports is present.
sh "$PROJECT_DIR/scripts/bundle-quickshell.sh" "$STAGE" "$SHADE/quickshell"

# The small programs the desktop shells out to by name: grim and slurp for a
# screenshot when the shell's own capture is unavailable, wl-copy/wl-paste for the
# clipboard. They are 40-50 KB each and their libraries are almost entirely in the
# bundle already, so leaving them to the distribution was the last reason a
# complete install could still have a dead screenshot key.
sh "$PROJECT_DIR/scripts/bundle-tools.sh" "$STAGE"

# ── The C library floor of the payload ──────────────────────────────────────
# A binary bundle is only as portable as the C library it was linked against. Every
# ELF file here was linked on this build machine, so the oldest GLIBC_x.y any of them
# asks for is the oldest system that can load it - and a distribution whose C library
# predates one versioned symbol cannot run any of it, whatever its package manager
# offers. That is not a missing package and no install can fix it; it is a property of
# the payload, and the installer has to know it before it copies 150 MB into place and
# declares success.
#
# Recorded here, next to the host-deps table, so the installer, canopy-session and
# `canopy-shade --doctor` all read the same number instead of each guessing.
glibc_floor=""
for _f in "$STAGE"/bin/* "$STAGE"/lib/*; do
    [ -f "$_f" ] || continue
    [ -L "$_f" ] && continue
    # Only ELF files carry versioned symbol references; 7f 45 4c 46 is "\177ELF".
    [ "$(od -An -tx1 -N4 "$_f" 2>/dev/null | tr -d ' \n')" = "7f454c46" ] || continue
    _v="$(objdump -T "$_f" 2>/dev/null | grep -o 'GLIBC_[0-9][0-9.]*' \
        | sed 's/^GLIBC_//' | sort -uV | tail -1)"
    [ -n "$_v" ] || continue
    if [ -z "$glibc_floor" ]; then
        glibc_floor="$_v"
    elif [ "$(printf '%s\n%s\n' "$glibc_floor" "$_v" | sort -V | tail -1)" = "$_v" ]; then
        glibc_floor="$_v"
    fi
done
if [ -n "$glibc_floor" ]; then
    mkdir -p "$STAGE/share/canopy/host-deps"
    printf '%s\n' "$glibc_floor" > "$STAGE/share/canopy/host-deps/glibc-requirement"
    say "   C library floor: glibc $glibc_floor"
fi

# A snapshot of the plugin registry, so a machine with no network still has a plugin
# list to show. The runtime clones the registry on first use, and on a machine that is
# offline - or behind a DNS that never answers - that clone fails and the first-run
# wizard says "Couldn't load plugins" with a raw git error. The snapshot is the same
# layout the clone produces (plugins/*.json), and the runtime only uses it when there
# is no cache at all: a stale clone is still better than a bundled one.
if [ -d "$PROJECT_DIR/products/canopy/plugins-registry/plugins" ]; then
    mkdir -p "$STAGE/share/canopy/plugins-registry"
    cp -a "$PROJECT_DIR/products/canopy/plugins-registry/plugins" "$STAGE/share/canopy/plugins-registry/"
    say "   plugin registry snapshot: $(ls "$STAGE/share/canopy/plugins-registry/plugins"/*.json 2>/dev/null | wc -l | tr -d ' ') plugins"
fi

# $ORIGIN/../lib so the compositor finds its bundle wherever it is extracted.
#
# patchelf is not part of a base install, and without it the bundle has no runpaths
# at all: the compositor's libraries cannot find each other, and the Qt6 tree the
# engine dlopens is invisible. bundle-quickshell.sh fetches a static build when it
# is missing, so look for that one before giving up.
CANOPY_PATCHELF="${CANOPY_PATCHELF:-$(command -v patchelf 2>/dev/null || true)}"
if [ -z "$CANOPY_PATCHELF" ] && [ -x "$PROJECT_DIR/build-tools/patchelf" ]; then
    CANOPY_PATCHELF="$PROJECT_DIR/build-tools/patchelf"
fi
if [ -n "$CANOPY_PATCHELF" ] && [ -x "$CANOPY_PATCHELF" ]; then
    "$CANOPY_PATCHELF" --set-rpath '$ORIGIN/../lib' "$STAGE/bin/canopywc"
    for lib in "$STAGE"/lib/*.so*; do
        [ -f "$lib" ] || continue
        [ -L "$lib" ] && continue
        "$CANOPY_PATCHELF" --set-rpath '$ORIGIN' "$lib" 2>/dev/null || true
    done
else
    # canopy-session exports LD_LIBRARY_PATH=<payload>/lib for exactly this case, so
    # the payload still runs; the runpaths are simply not baked in.
    say "   note: patchelf not found; canopy-session will resolve the bundle through LD_LIBRARY_PATH"
fi

mkdir -p "$DIST"
# Named after the product, like the xpkg and the session entry. A hardcoded
# `canopy-` prefix meant a Willow build overwrote the Canopy artifact of the same
# version - two products, one filename, and whichever was built last won.
OUT="$DIST/$PRODUCT-$VERSION.run"

say ">> packing the installer"
cat > "$OUT" <<'HEADER'
#!/bin/sh
# =====================================================================
#  Canopy - the Xytro Labs desktop environment
#
#  One file containing the whole desktop: Mahogany (canopywc) and the
#  Shade shell (Quickshell + QML).
#
#    sh canopy-*.run           install for the current user
#    sudo sh canopy-*.run      install system-wide, register the session
# =====================================================================
set -eu

payload_line=$(awk '/^__CANOPY_PAYLOAD_BELOW__$/ { print NR + 1; exit 0; }' "$0")
work="${TMPDIR:-/tmp}/canopy-install-$$"
mkdir -p "$work"
trap 'rm -rf "$work"' EXIT INT TERM
tail -n +"$payload_line" "$0" | tar -xzf - -C "$work"

say() { printf '%s\n' "$*"; }

# Can this system load these binaries at all?
#
# The payload is a prebuilt bundle: the compositor, the QML engine and the libraries
# beside them were linked on the machine that built the release. A distribution whose
# C library is older than the newest versioned symbol they reference cannot start
# them - the loader stops with "version `GLIBC_2.44' not found" before main() runs. The
# install completes, the session appears at the login screen, and choosing it gives a
# black screen back to the display manager, because a display manager throws away the
# session's stderr.
#
# Checked before anything is written, and the answer is the payload's own number
# (share/canopy/host-deps/glibc-requirement, measured at build time), not a guess
# about distribution names or versions.
if [ "${CANOPY_SKIP_GLIBC_CHECK:-0}" != "1" ]; then
    glibc_floor="$(tr -d ' \t\r\n' < "$work/share/canopy/host-deps/glibc-requirement" 2>/dev/null || true)"
    host_glibc="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $NF}' || true)"
    [ -n "$host_glibc" ] || host_glibc="$(ldd --version 2>/dev/null | head -1 | awk '{print $NF}' | tr -d ')' || true)"
    case "$host_glibc" in
        [0-9]*) ;;
        *) host_glibc="" ;;
    esac
    if [ -n "$glibc_floor" ] && [ -n "$host_glibc" ]; then
        oldest="$(printf '%s\n%s\n' "$glibc_floor" "$host_glibc" | sort -V | head -1)"
        if [ "$oldest" != "$glibc_floor" ]; then
            say ""
            say "Canopy cannot run on this system."
            say ""
            say "  This payload needs glibc $glibc_floor; this system has glibc $host_glibc."
            say ""
            say "  Canopy ships as a prebuilt bundle - the compositor, the QML engine and the"
            say "  libraries beside them - and those binaries were linked against a newer C"
            say "  library than this distribution provides. The loader refuses to start them,"
            say "  so the session would install, appear at the login screen, and hand you a"
            say "  black screen back. No package can change this: the symbols the binaries"
            say "  ask for do not exist in this glibc."
            say ""
            say "  Nothing has been installed."
            say ""
            say "  A build made on this machine uses its own toolchain and has no such floor:"
            say "    https://github.com/xytrolabs/canopy  (BUILDING.md)"
            say ""
            say "  To install anyway, knowing it will not start:"
            say "    CANOPY_SKIP_GLIBC_CHECK=1 sh $0"
            exit 1
        fi
    fi
fi

if [ "$(id -u)" -eq 0 ]; then
    root=/usr/local/share/canopy/shade-runtime
    bindir=/usr/local/bin
    sessiondir=/usr/local/share/wayland-sessions
else
    root="$HOME/.local/share/canopy/shade-runtime"
    bindir="$HOME/.local/bin"
    sessiondir="${XDG_DATA_HOME:-$HOME/.local/share}/wayland-sessions"
fi

say ">> installing to $root"
mkdir -p "$bindir" "$sessiondir"
rm -rf "$root"
mkdir -p "$(dirname "$root")"
cp -a "$work" "$root"

# Symlinks, not copies: the compositor finds its bundled libraries through
# $ORIGIN/../lib, which resolves through proc/self/exe to the real directory.
# canopy-ipc is in this list because the compositor's keybinds spawn it by name.
#
# `qs` is here for the same reason and one more: the runtime spawns the engine by
# bare name, so the payload's own build has to be first on PATH. A symlink is safe
# because Qt resolves qt.conf and $ORIGIN through proc/self/exe, which follows the
# link to the real bin/ inside the payload.
for exe in canopywc canopy-shade canopy-runtime canopy-session canopy-ipc canopy-autostart canopy-stream qs; do
    [ -x "$root/bin/$exe" ] || continue
    ln -sfn "$root/bin/$exe" "$bindir/$exe"
done
# `quickshell` is the same file under the name the upstream project uses, so a
# script or a user typing either name gets this build.
[ -x "$root/bin/qs" ] && ln -sfn "$root/bin/qs" "$bindir/quickshell"
# The name session entries used before the rename. A symlink rather than a copy: it
# must run this build, not a stale one that happened to be written later.
[ -x "$root/bin/canopy-session" ] && ln -sfn "$root/bin/canopy-session" "$bindir/canopy-shade-session"

# The helper scripts. They live in scripts/ inside the payload, but a keybind spawns
# them by bare name - `spawn canopy-screenshot area` is what every screenshot chord
# runs - so they have to be on PATH. They were not, which made every screenshot key a
# no-op on a payload install, and left `canopy-update` as a command that only existed
# in the source tree.
for exe in canopy-screenshot canopy-update canopy-autostart canopy-ipc; do
    [ -x "$root/scripts/$exe" ] || continue
    ln -sfn "$root/scripts/$exe" "$bindir/$exe"
done

# A system install does not remove the user-level install an earlier release left
# under ~/.local, and ~/.local/bin comes before /usr/local/bin in a login shell's
# PATH - so every command typed in a terminal still ran the older build. That is the
# "some things just do nothing" report: the old canopy-ipc answers "No running
# instances for ~/.local/share/canopy/shade-runtime/.../shell.qml", because the shell
# it is looking for is the system one now. Repoint those symlinks at this install; the
# old tree is left alone, nothing points into it any more.
if [ "$(id -u)" -eq 0 ]; then
    _user="${SUDO_USER:-}"
    if [ -n "$_user" ] && [ "$_user" != "root" ]; then
        _home="$(getent passwd "$_user" 2>/dev/null | cut -d: -f6)"
        [ -n "$_home" ] || _home="$(awk -F: -v u="$_user" '$1 == u { print $6 }' /etc/passwd 2>/dev/null)"
        _ubindir="$_home/.local/bin"
        if [ -n "$_home" ] && [ -d "$_ubindir" ]; then
            for exe in canopywc canopy-shade canopy-runtime canopy-session canopy-ipc canopy-autostart canopy-screenshot canopy-update canopy-stream qs quickshell canopy-shade-session; do
                _link="$_ubindir/$exe"
                [ -L "$_link" ] || continue
                case "$(readlink "$_link" 2>/dev/null)" in
                    */.local/share/canopy/shade-runtime/*)
                        if [ -e "$bindir/$exe" ]; then
                            ln -sfn "$bindir/$exe" "$_link"
                            say "   repointed $exe: $_link -> $bindir/$exe"
                        fi
                        ;;
                esac
            done
        fi
    fi
fi

# The icon, where icon themes look for it. The old install put a bitmap in
# hicolor/scalable/apps beside a stale SVG, and a scalable SVG wins over any bitmap -
# so every desktop kept drawing the older icon no matter how new the PNG was.
if [ -x "$root/share/canopy/scripts/install-icon.sh" ]; then
    if [ "$(id -u)" -eq 0 ]; then
        sh "$root/share/canopy/scripts/install-icon.sh" system || true
    else
        sh "$root/share/canopy/scripts/install-icon.sh" user || true
    fi
fi

# The desktop's portal configuration, where xdg-desktop-portal looks for it: next to
# the other XDG data, under the name XDG_CURRENT_DESKTOP carries. Two spellings,
# because the portal matches the desktop name exactly and the session sets
# "Canopy", while every hand-written path in this project uses the lower-case one.
if [ -f "$root/share/xdg-desktop-portal/canopy-portals.conf" ]; then
    if [ "$(id -u)" -eq 0 ]; then
        # `${XDG_DATA_DIRS%%:*}` is fatal under `set -u` when it is unset, and it is
        # unset in exactly the place a system install happens: `sudo sh canopy.run` from
        # a TTY, or a container. The install then died on line 161 having copied the
        # whole tree, with no session entry and no portal configuration - a half install
        # that reads as a failed one.
        _pdir="${XDG_DATA_DIRS:-/usr/local/share}"
        _pdir="${_pdir%%:*}"
        [ -n "$_pdir" ] || _pdir=/usr/local/share
        mkdir -p "$_pdir/xdg-desktop-portal"
        install -m644 "$root/share/xdg-desktop-portal/canopy-portals.conf" "$_pdir/xdg-desktop-portal/Canopy-portals.conf"
        install -m644 "$root/share/xdg-desktop-portal/canopy-portals.conf" "$_pdir/xdg-desktop-portal/canopy-portals.conf"
    else
        _pdir="${XDG_DATA_HOME:-$HOME/.local/share}"
        mkdir -p "$_pdir/xdg-desktop-portal"
        install -m644 "$root/share/xdg-desktop-portal/canopy-portals.conf" "$_pdir/xdg-desktop-portal/Canopy-portals.conf"
        install -m644 "$root/share/xdg-desktop-portal/canopy-portals.conf" "$_pdir/xdg-desktop-portal/canopy-portals.conf"
    fi
    say "   portal configuration: screenshot and screencast go to the wlr backend"
fi

# Xwayland's socket directory, created 1777 before any session runs. A container
# image or an earlier session that left /tmp/.X11-unix 0755 makes Xwayland fail
# with "No display available in the first 33", and a non-root session cannot
# repair a root-owned directory. systemd-tmpfiles is the portable way to set it;
# the compositor also tries, and says what to run when it cannot.
if [ -f "$root/share/tmpfiles.d/canopy-x11.conf" ]; then
    if [ "$(id -u)" -eq 0 ]; then
        mkdir -p /usr/lib/tmpfiles.d
        install -m644 "$root/share/tmpfiles.d/canopy-x11.conf" /usr/lib/tmpfiles.d/canopy-x11.conf
        if command -v systemd-tmpfiles >/dev/null 2>&1; then
            systemd-tmpfiles --create /usr/lib/tmpfiles.d/canopy-x11.conf >/dev/null 2>&1 || true
        fi
        say "   X11 socket directory: /tmp/.X11-unix 1777 (tmpfiles.d)"
    else
        # A user install cannot write /usr/lib/tmpfiles.d, and the directory is
        # shared by every user on the machine. Repair it when this user owns it,
        # and otherwise say the one command that does.
        if [ -d /tmp/.X11-unix ] && [ ! -k /tmp/.X11-unix ] && [ -O /tmp/.X11-unix ]; then
            chmod 1777 /tmp/.X11-unix 2>/dev/null || true
        fi
        if [ -d /tmp/.X11-unix ] && [ ! -k /tmp/.X11-unix ]; then
            say "   X11 socket directory: /tmp/.X11-unix is not 1777; Xwayland needs it."
            say "     sudo chmod 1777 /tmp/.X11-unix"
        fi
    fi
fi

# Keybind defaults. canopywc reads ~/.config/canopywc/config.toml, and an
# install with no binds is a desktop you cannot drive: seed the shipped file
# once, and never replace a config that already exists.
#
# "Never replace" is not the same as "never touch": a release that adds a shortcut
# has to reach the installs that came before it, or the key is shipped and nobody
# has it. The merge adds only chords the existing file has never mentioned and
# leaves every bind the user has, including ones they re-pointed, exactly as it is.
confdir="${XDG_CONFIG_HOME:-$HOME/.config}/canopywc"
mkdir -p "$confdir"
if [ ! -f "$confdir/config.toml" ] && [ -f "$root/share/canopy/compositor.toml" ]; then
    install -m644 "$root/share/canopy/compositor.toml" "$confdir/config.toml"
    say "   keybinds  -> $confdir/config.toml"
elif [ -f "$confdir/config.toml" ] && [ -f "$root/share/canopy/compositor.toml" ]; then
    if [ -x "$root/share/canopy/merge-keybinds.py" ] && command -v python3 >/dev/null 2>&1; then
        python3 "$root/share/canopy/merge-keybinds.py" \
            "$root/share/canopy/compositor.toml" "$confdir/config.toml" || true
    fi
fi

# Which product this payload is, read from the payload itself. The header is a
# quoted heredoc, so nothing here is expanded at build time - and the product has
# to be known before the session entry can be named, because Canopy and Willow
# write different files (canopy.desktop, willow.desktop) and a hardcoded name
# made the install fail with "cannot stat .../canopy.desktop".
PRODUCT="$(tr -d ' \t\r\n' < "$root/PRODUCT" 2>/dev/null || true)"
[ -n "$PRODUCT" ] || PRODUCT=canopy
case "$PRODUCT" in
    canopy)    PRODUCT_LABEL="Canopy" ;;
    willow)    PRODUCT_LABEL="Willow" ;;
    *)         PRODUCT_LABEL="$PRODUCT" ;;
esac

install -m644 "$root/share/wayland-sessions/$PRODUCT.desktop" "$sessiondir/$PRODUCT.desktop"
# Absolute Exec AND TryExec, both pointing at the binary this install just wrote.
#
# TryExec is not resolved through PATH. SDDM's session loader does
# QFileInfo(tryExec).isExecutable(), which is relative to the process's working
# directory - so a bare `TryExec=canopy-session` looks for /canopy-shade-session,
# does not find it, and silently drops the entry from the session list. That is
# why Canopy installed cleanly and then never appeared at the login screen.
sed -i "s|^Exec=.*|Exec=env CANOPY_PRODUCT=$PRODUCT $bindir/$PRODUCT-session|; s|^TryExec=.*|TryExec=$bindir/$PRODUCT-session|" \
    "$sessiondir/$PRODUCT.desktop"

# What this machine still needs from its distribution, asked here rather than left
# to be discovered later: the installer is the one moment the user is watching, and
# a missing Xwayland is exactly what turns "installed" into "a screenshot button
# that does nothing". The checker exits 10 when something blocks the desktop, which
# is not this installer's failure - the payload is complete - so the exit status is
# not propagated.
if [ -f "$root/share/canopy/host-deps/canopy-host-deps" ]; then
    say ""
    sh "$root/share/canopy/host-deps/canopy-host-deps" || true
    # A system install runs as root, which is the one place the installer can act on
    # what the checker just reported instead of printing a command for the user to
    # copy. Best effort: a package manager that fails, or a distribution the table does
    # not know, never aborts an otherwise complete install.
    #
    # The set is what the checker says is missing *plus* `canopy_runtime_pkgs`: Mesa's
    # drivers, libdrm and seatd have no program name to probe, and without them the
    # compositor starts and draws nothing.
    if [ "$(id -u)" -eq 0 ] && [ -f "$root/share/canopy/host-deps/lib-distro.sh" ]; then
        _dep_pkgs="$(sh "$root/share/canopy/host-deps/canopy-host-deps" --json 2>/dev/null | sed -n 's/.*"packages":"\([^"]*\)".*/\1/p')"
        # shellcheck disable=SC1090
        . "$root/share/canopy/host-deps/lib-distro.sh"
        _dep_pkgs="$_dep_pkgs $(canopy_runtime_pkgs)"
        _dep_pkgs="$(printf '%s\n' $_dep_pkgs | sort -u | tr '\n' ' ')"
        if [ -n "$(printf '%s' "$_dep_pkgs" | tr -d ' ')" ]; then
            _dep_cmd="$(canopy_install_cmd)"
            if [ -n "$_dep_cmd" ]; then
                say "   installing host dependencies: $_dep_cmd $_dep_pkgs"
                # The package metadata has to be usable before the first name means
                # anything: on a freshly installed Arch `pacman -S` answers "database
                # file for 'core' does not exist" for every package, which the user sees
                # as "target not found" for all sixteen of them.
                canopy_pkg_refresh || true
                # shellcheck disable=SC2086
                $_dep_cmd $_dep_pkgs || say "   (some packages could not be installed; Canopy itself is installed)"
            fi
        fi
    elif [ -f "$root/share/canopy/host-deps/lib-distro.sh" ]; then
        # A user install cannot run the package manager, and "one and done" means the
        # one thing left to do is printed as a single copyable command rather than
        # discovered later as a screenshot button that does nothing.
        _dep_pkgs="$(sh "$root/share/canopy/host-deps/canopy-host-deps" --json 2>/dev/null | sed -n 's/.*"packages":"\([^"]*\)".*/\1/p')"
        # shellcheck disable=SC1090
        . "$root/share/canopy/host-deps/lib-distro.sh"
        _dep_pkgs="$_dep_pkgs $(canopy_runtime_pkgs)"
        _dep_pkgs="$(printf '%s\n' $_dep_pkgs | sort -u | tr '\n' ' ')"
        _dep_cmd="$(canopy_install_cmd)"
        if [ -n "$(printf '%s' "$_dep_pkgs" | tr -d ' ')" ] && [ -n "$_dep_cmd" ]; then
            say ""
            say "   One more command, with your permission:"
            case "$_dep_cmd" in
                *"sudo"*) say "     $_dep_cmd $_dep_pkgs" ;;
                *) say "     sudo $_dep_cmd $_dep_pkgs" ;;
            esac
        fi
    fi
fi

say ""
say ">> $PRODUCT_LABEL $(cat "$root/VERSION" 2>/dev/null || echo installed) is installed."
say "   Start it with:  canopy-session"
say "   Session entry:  $sessiondir/$PRODUCT.desktop"
if [ "$(id -u)" -ne 0 ]; then
    say ""
    say "   A user install does not appear at the login screen (display managers"
    say "   read the system session directories). For that:"
    say "     sudo sh $0"
fi
exit 0
__CANOPY_PAYLOAD_BELOW__
HEADER

# The DMS QML tree ships timestamps years in the future (2027–2029), which makes
# tar warn on every extraction and makes two builds of the same tree differ.
# Pin every mtime to SOURCE_DATE_EPOCH before packing: the payload is content,
# not history.
stamp="${SOURCE_DATE_EPOCH:-0}"
find "$STAGE" -exec touch -h -d "@$stamp" {} + 2>/dev/null || true

tar -czf - -C "$STAGE" --exclude='./xpkg.json' --exclude='./post-install.sh' . >> "$OUT"
chmod +x "$OUT"

say "built: $OUT ($(du -h "$OUT" | cut -f1))"
say ""
say "install:"
say "  sh $OUT              # this user"
say "  sudo sh $OUT         # system-wide, with a login-screen entry"
