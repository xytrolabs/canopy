#!/bin/sh
# build-release.sh — package Canopy into a single self-extracting installer.
#
# Produces: dist/canopy-<version>.run
#
#   sh scripts/build-release.sh                 # build + package
#   CANOPY_VERSION=2026.11.04 sh scripts/build-release.sh
#   CANOPY_SKIP_BUILD=1 sh scripts/build-release.sh   # package an existing build
#
# The payload contains the binary, the asset bundle, the session entry, the
# desktop portal config and every script needed to install, update or uninstall
# Canopy offline:
#
#   sh canopy-<version>.run          user install
#   sudo sh canopy-<version>.run     system install + Wayland session
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${CANOPY_VERSION:-$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION" 2>/dev/null || date -u +%Y.%m.%d)}"
VERSION="$(printf '%s' "$VERSION" | sed 's/^v//')"
DIST="$PROJECT_DIR/dist"
STAGE="$DIST/stage"
# Two products ship from this tree and share everything below the shell:
#   canopy     Canopy     - Shade, the DMS-fork shell (QML + Go)
#   canopy-go  Canopy-Go  - Shade-Go, the C++ shell in src/ (this payload today)
# The name is baked into the payload as $STAGE/PRODUCT so the installer and the
# xpkg builder agree on it instead of each hard-coding "canopy".
PRODUCT="${CANOPY_PRODUCT:-canopy}"
case "$PRODUCT" in
    canopy)    SESSION_NAME="Canopy" ;;
    canopy-go) SESSION_NAME="Canopy (Go)" ;;
    # Willow Shell is the xOS desktop: the same Shade shell on the same Mahogany
    # compositor, with Willow's identity and Willow's licence. It is a product of
    # this tree rather than a separate shell, because a second shell would be a
    # second thing to keep in step with the compositor's IPC - and the whole point
    # of the product split is that everything below the shell is shared.
    willow)    SESSION_NAME="Willow" ;;
    *)
        printf 'error: CANOPY_PRODUCT must be "canopy", "canopy-go" or "willow", got "%s"\n' "$PRODUCT" >&2
        exit 2
        ;;
esac
# The shell binary's name follows the product. `canopy` belongs to the flagship,
# so Canopy-Go installs `canopy-go` and the two never overwrite each other in
# /usr/local/bin. Everything that starts or calls the shell by name - the
# compositor's autostart, the keybinds that send it IPC - is rewritten to match
# before the payload is packed.
BIN_NAME="canopy"
[ "$PRODUCT" = "canopy-go" ] && BIN_NAME="canopy-go"
OUT="$DIST/$PRODUCT-$VERSION.run"
BUILD_DIR="${CANOPY_BUILD_DIR:-$PROJECT_DIR/build-release}"

say() { printf '%s\n' "$*"; }

# ---- Build ---------------------------------------------------------------
if [ "${CANOPY_SKIP_BUILD:-0}" != "1" ]; then
    say ">> building $SESSION_NAME $VERSION"
    if command -v just >/dev/null 2>&1; then
        just configure release >/dev/null
        just build release
    else
        meson setup "$BUILD_DIR" --buildtype=release -Dcpp_std=c++23 -Db_lto=true --prefix=/usr/local >/dev/null
        meson compile -C "$BUILD_DIR"
    fi
fi

[ -x "$BUILD_DIR/canopy" ] || { say "error: $BUILD_DIR/canopy is missing" >&2; exit 1; }

# The compositor is part of the desktop, not an optional extra: build it when it
# is missing so a release never ships a session that falls back to labwc.
COMPOSITOR_BUILD="${CANOPY_COMPOSITOR_BUILD:-$PROJECT_DIR/build-compositor}"
if [ "${CANOPY_SKIP_COMPOSITOR:-0}" != "1" ] && [ ! -x "$COMPOSITOR_BUILD/canopywc" ]; then
    say ">> building the compositor (canopywc)"
    if [ -f "$COMPOSITOR_BUILD/build.ninja" ]; then
        meson compile -C "$COMPOSITOR_BUILD"
    else
        meson setup "$COMPOSITOR_BUILD" "$PROJECT_DIR/compositor" --buildtype=release >/dev/null
        meson compile -C "$COMPOSITOR_BUILD"
    fi
fi

# ---- Stage ---------------------------------------------------------------
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/assets" "$STAGE/config" "$STAGE/scripts" "$STAGE/share"

cp "$BUILD_DIR/canopy" "$STAGE/bin/$BIN_NAME"
# The session launcher, named after the product the same way every other binary in
# this payload is: canopy-go-session here, canopy-session in the Shade payload. It is
# the same script, and it reads CANOPY_PRODUCT (passed by the session entry) to choose
# which shell to start.
install -m755 "$PROJECT_DIR/scripts/canopy-session" "$STAGE/bin/canopy-go-session"
install -m755 "$PROJECT_DIR/scripts/canopy-autostart" "$STAGE/bin/canopy-autostart"
mkdir -p "$STAGE/share"
install -m755 "$PROJECT_DIR/scripts/upgrade-appearance.py" "$STAGE/share/upgrade-appearance.py"
if [ -x "$COMPOSITOR_BUILD/canopywc" ]; then
    say ">> including canopywc"
    mkdir -p "$STAGE/compositor"
    cp "$COMPOSITOR_BUILD/canopywc" "$STAGE/compositor/canopywc"
else
    say "error: canopywc is required in every Canopy release but is missing" >&2
    exit 1
fi
cp -a "$PROJECT_DIR"/assets/. "$STAGE/assets/"
cp -a "$PROJECT_DIR"/config/. "$STAGE/config/"
# Every command in the shipped compositor config that names the shell follows the
# product: `canopy msg …` in the keybinds and `autostart = ["canopy"]`. Without
# this a Canopy-Go install would start a shell it does not have.
if [ -f "$STAGE/config/compositor.toml" ]; then
    sed -i "s|spawn canopy msg|spawn $BIN_NAME msg|g" "$STAGE/config/compositor.toml"
    sed -i "s|^autostart = \\[\"canopy\"\\]|autostart = [\"$BIN_NAME\"]|" "$STAGE/config/compositor.toml"
fi
# The legacy labwc session (installed for /etc/xdg/labwc) sends the shell the same
# messages, so it follows the same name.
if [ -f "$STAGE/config/labwc/rc.xml" ]; then
    sed -i "s|command=\"canopy msg|command=\"$BIN_NAME msg|g" "$STAGE/config/labwc/rc.xml"
fi
# Which product this payload is, for the installer and the xpkg builder.
printf '%s\n' "$PRODUCT" > "$STAGE/PRODUCT"
# The session entry names the product, so two installs are distinguishable in the
# display manager, and so are their binaries: canopy-session starts this desktop,
# canopy-go-session starts Canopy-Go. One pattern for every name in the payload, so
# "which binary starts which desktop" needs no lookup. The product is still passed
# explicitly, because both scripts read it to choose their shell.
sed -i "s/^Name=.*/Name=$SESSION_NAME/" "$STAGE/config/canopy-session.desktop"
# Both Exec and TryExec, and both with the product's own binary name.
#
# TryExec was never rewritten here, so a Canopy-Go payload shipped
# `TryExec=canopy-session` - a binary Canopy-Go does not install. And TryExec is
# not resolved through PATH: SDDM does QFileInfo(tryExec).isExecutable(), which is
# relative to its working directory, so even the right name has to be absolute or
# the entry is dropped from the session list without a message.
sed -i "s|^Exec=.*|Exec=env CANOPY_PRODUCT=$PRODUCT $BIN_NAME-session|" "$STAGE/config/canopy-session.desktop"
sed -i "s|^TryExec=.*|TryExec=/usr/local/bin/$BIN_NAME-session|" "$STAGE/config/canopy-session.desktop"
cp -a "$PROJECT_DIR"/scripts/. "$STAGE/scripts/"
# The updater carries @@PRODUCT@@ instead of a hardcoded product: it ships inside
# both payloads, and a Canopy-Go install that asks for the newest `canopy-*.run`
# would replace Shade-Go with the other shell on its next update.
if [ -f "$STAGE/scripts/canopy-update" ]; then
    sed -i "s|@@PRODUCT@@|$PRODUCT|g" "$STAGE/scripts/canopy-update"
fi
# The effect shader gallery. These are the one thing the shell can do that a
# shell on someone else's compositor cannot, and they used to live only in the
# source tree: no release carried them and no page mentioned them, so the
# feature was effectively invisible. install.sh puts them next to the user's
# config and `canopywc effects` reports on them once loaded.
if [ -d "$PROJECT_DIR/compositor/examples/effects" ]; then
    say ">> including the effect shader gallery"
    mkdir -p "$STAGE/share/effects"
    cp -a "$PROJECT_DIR"/compositor/examples/effects/. "$STAGE/share/effects/"
fi
# The plugin registry snapshot, so a machine with no network still has a plugin
# list to show. The runtime seeds its cache from it when there is no cache at all
# (findBundleSnapshot() probes share/<product>/plugins-registry next to bin/).
if [ -d "$PROJECT_DIR/products/canopy/plugins-registry/plugins" ]; then
    mkdir -p "$STAGE/share/canopy/plugins-registry"
    cp -a "$PROJECT_DIR/products/canopy/plugins-registry/plugins" "$STAGE/share/canopy/plugins-registry/"
    say "   plugin registry snapshot: $(ls "$STAGE/share/canopy/plugins-registry/plugins"/*.json 2>/dev/null | wc -l | tr -d ' ') plugins"
fi
cp "$PROJECT_DIR/README.md" "$STAGE/share/README.md" 2>/dev/null || true
cp "$PROJECT_DIR/LICENSE" "$STAGE/share/LICENSE" 2>/dev/null || true
cp "$PROJECT_DIR/docs/CANOPY_DESIGN.md" "$STAGE/share/CANOPY_DESIGN.md" 2>/dev/null || true
printf '%s\n' "$VERSION" > "$STAGE/VERSION"

# ---- Bundle shared libraries ---------------------------------------------
# A release has to run on a machine that has none of the build-time libraries.
# Copy every .so both binaries link against and point them at the bundle with an
# $ORIGIN rpath, so the payload carries its own copy instead of depending on the
# distribution's versions.
#
# glibc and the dynamic loader are deliberately excluded: bundling them breaks
# NSS and dlopen in ways that are much worse than the problem being solved, and
# every supported distribution has them. Graphics drivers (Mesa, libdrm) are also
# left out here because they must match the running kernel and GPU; the installer
# still checks those.
bundle_libraries() {
    _bin="$1"
    _dest="$2"
    [ -x "$_bin" ] || return 0
    # glibc and the dynamic loader: bundling them breaks NSS and dlopen.
    _exclude='^/(usr/lib64/)?ld-linux|libc\.so|libm\.so|libpthread\.so|librt\.so|libdl\.so|libresolv\.so|libutil\.so'
    # The graphics stack. libglvnd/libEGL/libGLESv2/libGL dispatch to whichever
    # vendor driver the machine actually has (Mesa, NVIDIA, AMD), and libdrm,
    # libgbm and the GBM/EGL backends are tied to the running kernel's DRM
    # driver. Copying the build machine's versions onto a machine with different
    # graphics does not make the bundle portable: the shipped dispatcher loads a
    # vendor driver that expects a different ABI, the GPU is never initialised,
    # and the compositor renders nothing but its own cheatsheet. These must come
    # from the target system; install.sh checks that they are present.
    _exclude="$_exclude|libEGL\.so|libGLESv2\.so|libGLESv1_CM\.so|libGLX\.so|libGL\.so|libGLdispatch\.so|libOpenGL\.so|libglvnd\.so|libwayland-egl\.so|libgbm\.so|libdrm\.so|libvulkan\.so|_drirc|libnvidia|libMesa|libgallium|libLLVM"
    ldd "$_bin" 2>/dev/null \
        | awk '/=>/ { print $3 }' \
        | grep -v '^$' \
        | sort -u \
        | while IFS= read -r _lib; do
            [ -f "$_lib" ] || continue
            # Resolve symlinks so the real soname is copied, then keep the name.
            _name="$(basename "$_lib")"
            printf '%s\n' "$_lib" | grep -Eq "$_exclude" && continue
            [ -f "$_dest/$_name" ] || cp -L "$_lib" "$_dest/$_name" 2>/dev/null || true
        done
}

say ">> bundling shared libraries"
mkdir -p "$STAGE/lib"
bundle_libraries "$STAGE/bin/$BIN_NAME" "$STAGE/lib"
bundle_libraries "$STAGE/compositor/canopywc" "$STAGE/lib"
_BUNDLED="$(find "$STAGE/lib" -type f 2>/dev/null | wc -l)"
say "   $_BUNDLED libraries ($(du -sh "$STAGE/lib" 2>/dev/null | cut -f1))"

# Refuse to ship a GPU/vendor driver library.
#
# This is the failure that shipped as 2026.11.18 and earlier: the payload
# carried libEGL/libGLESv2/libwayland-egl built against the build machine's
# NVIDIA stack. On a machine with an Intel or AMD GPU libglvnd then could not
# load the vendor driver, the shell never got a surface, and the user saw a
# black screen with only the compositor's keybind cheatsheet. Nothing in the
# build failed, and install.sh reported "shell starts: ok" because the binary
# loaded fine -- it just could not render.
#
# Checked rather than trusted to the exclusion regex above: a pattern typo or a
# future refactor would otherwise reintroduce it silently.
_gpu_leak="$(find "$STAGE/lib" -maxdepth 1 -type f \
    \( -name 'libEGL.so*' -o -name 'libGLESv2.so*' -o -name 'libGLX.so*' \
       -o -name 'libGL.so*' -o -name 'libglvnd.so*' -o -name 'libwayland-egl.so*' \
       -o -name 'libgbm.so*' -o -name 'libdrm.so*' -o -name 'libvulkan.so*' \
       -o -name 'libnvidia*' -o -name 'libgallium*' -o -name 'libMesa*' \) 2>/dev/null)"
if [ -n "$_gpu_leak" ]; then
    say "error: the graphics driver stack must not be bundled:" >&2
    printf '%s\n' "$_gpu_leak" | sed 's/^/  /' >&2
    say "  these load the target machine's vendor driver and are tied to its" >&2
    say "  kernel DRM driver. A payload carrying the build machine's copies" >&2
    say "  renders nothing on hardware from a different vendor." >&2
    exit 1
fi

# Point both binaries at the bundle, and give every bundled library $ORIGIN so
# the libraries can find each other.
#
# The second half matters more than it looks: glibc does not inherit RUNPATH.
# The shell's own RUNPATH finds libjxl.so.0.12 in the bundle, but when that
# library asks for libjxl_cms.so.0.12 the search falls back to the default
# system paths -- so the bundled copy is ignored and a distro that ships a
# different soname breaks startup. Each bundled library therefore needs its own
# $ORIGIN, which is what this loop sets.
#
# patchelf is the only reliable way to do that on an existing ELF (objcopy has
# no --add-rpath, and hand-editing the dynamic section corrupts the file). It is
# not part of a base install, so fetch a static build when it is missing rather
# than shipping a payload whose bundle silently does not work.
CANOPY_PATCHELF="${CANOPY_PATCHELF:-$(command -v patchelf 2>/dev/null || true)}"
if [ -z "$CANOPY_PATCHELF" ]; then
    _pf_dir="$PROJECT_DIR/build-release/.tools"
    _pf_bin="$_pf_dir/patchelf"
    if [ ! -x "$_pf_bin" ]; then
        mkdir -p "$_pf_dir"
        _pf_url="https://github.com/NixOS/patchelf/releases/download/0.18.0/patchelf-0.18.0-x86_64.tar.gz"
        say ">> patchelf not found; fetching a static build"
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL -o "$_pf_dir/patchelf.tar.gz" "$_pf_url" 2>/dev/null || true
        elif command -v wget >/dev/null 2>&1; then
            wget -qO "$_pf_dir/patchelf.tar.gz" "$_pf_url" 2>/dev/null || true
        fi
        if [ -s "$_pf_dir/patchelf.tar.gz" ] &&
           tar -xzf "$_pf_dir/patchelf.tar.gz" -C "$_pf_dir" 2>/dev/null &&
           [ -x "$_pf_dir/bin/patchelf" ]; then
            mv "$_pf_dir/bin/patchelf" "$_pf_bin"
            rm -rf "$_pf_dir/bin" "$_pf_dir/share" "$_pf_dir/patchelf.tar.gz"
        fi
    fi
    [ -x "$_pf_bin" ] && CANOPY_PATCHELF="$_pf_bin"
fi

if [ -n "$CANOPY_PATCHELF" ] && [ -x "$CANOPY_PATCHELF" ]; then
    for _target in "$STAGE/bin/$BIN_NAME" "$STAGE/compositor/canopywc"; do
        [ -x "$_target" ] || continue
        "$CANOPY_PATCHELF" --set-rpath '$ORIGIN/../lib' "$_target" 2>/dev/null || true
    done
    # Libraries load each other; each needs $ORIGIN to look in the bundle first.
    _rpath_fail=0
    for _lib in "$STAGE/lib"/*.so*; do
        [ -f "$_lib" ] || continue
        [ -L "$_lib" ] && continue
        "$CANOPY_PATCHELF" --set-rpath '$ORIGIN' "$_lib" 2>/dev/null || _rpath_fail=$((_rpath_fail + 1))
    done
    if [ "$_rpath_fail" -gt 0 ]; then
        say "   warning: could not set RUNPATH on $_rpath_fail bundled libraries" >&2
    fi
else
    say "   WARNING: no patchelf available, so the bundled libraries will not" >&2
    say "            find each other. The payload will work only on a machine" >&2
    say "            whose system libraries match the build host." >&2
    say "            Install patchelf or set CANOPY_PATCHELF=/path/to/patchelf." >&2
fi

# The login greeter is part of the desktop, so it ships in the same payload when
# it has been built. `install.sh --with-greeter` picks it up from greeter/build.
GREETER_BUILD="${CANOPY_GREETER_BUILD:-$PROJECT_DIR/greeter/build}"
if [ -x "$GREETER_BUILD/canopy-greeter" ]; then
    say ">> including Canopy Greeter"
    mkdir -p "$STAGE/greeter/build"
    for b in canopy-greeter canopy-greeter-compositor canopy-greeter-apply-appearance; do
        [ -x "$GREETER_BUILD/$b" ] && cp "$GREETER_BUILD/$b" "$STAGE/greeter/build/$b"
    done
    mkdir -p "$STAGE/greeter/scripts" "$STAGE/greeter/assets"
    cp "$PROJECT_DIR/greeter/scripts/canopy-greeter-session" "$STAGE/greeter/scripts/" 2>/dev/null || true
    cp -a "$PROJECT_DIR"/greeter/assets/. "$STAGE/greeter/assets/" 2>/dev/null || true
fi

# The payload keeps bin/<product shell> in place: the binary's RUNPATH is
# $ORIGIN/../lib, which only resolves to the bundled lib/ from inside bin/.
# Flattening it to the root made the loader look one directory too high and fall
# back to system libraries, which is exactly what the bundle exists to avoid.
ln -sf "bin/$BIN_NAME" "$STAGE/$BIN_NAME" 2>/dev/null || true

# ---- Header --------------------------------------------------------------
# The header is a quoted heredoc, so shell variables in it stay literal. The
# product name is inserted afterwards through @@NAME@@: Canopy and Canopy-Go
# share every line of this script, and a payload that announces itself as the
# other product is the kind of thing nobody notices until it is installed.
cat > "$OUT" <<'HEADER'
#!/bin/sh
# =====================================================================
#  @@NAME@@ - the Xytro Labs desktop environment
#
#  One file containing the whole desktop: the shell, its assets, the
#  compositor session configuration, the desktop portal setup and the
#  install / update / uninstall scripts.
#
#    sh @@FILE@@           install for the current user
#    sudo sh @@FILE@@      install system-wide, register the session
# =====================================================================
set -e

PAYLOAD_LINE=$(awk '/^__CANOPY_PAYLOAD_BELOW__$/ { print NR + 1; exit 0; }' "$0")
WORKDIR="${TMPDIR:-/tmp}/canopy-install-$$"
mkdir -p "$WORKDIR"
trap 'rm -rf "$WORKDIR"' EXIT

echo ">> extracting @@NAME@@..."
tail -n +"$PAYLOAD_LINE" "$0" | tar -xzf - -C "$WORKDIR"

# install.sh locates the binaries through CANOPY_BUILD_DIR and expects them at the root of
# that directory, while the payload stages them under bin/ and compositor/. Copy (not
# symlink) so the layout survives the system install's relocation to /usr/local/share.
#
# The staged tree also carries $STAGE/canopy as a symlink to bin/canopy, so that a
# directly-executed payload still finds its RUNPATH ($ORIGIN/../lib). After extraction
# that symlink is present, and copying bin/canopy onto it is copying a file onto itself:
# cp aborts with "are the same file" and the install stops. Materialise the real file by
# resolving the link first, and leave an already-correct layout alone.
materialise_root_binary() {
    _src="$1"
    _dst="$2"
    [ -x "$_src" ] || return 0
    if [ -e "$_dst" ] && [ "$_src" -ef "$_dst" ]; then
        # Already the same inode through the symlink. Replace the link with a real
        # copy so relocation to /usr/local/share cannot leave a dangling target.
        rm -f "$_dst" || return 1
    fi
    cp -f "$_src" "$_dst"
}

materialise_root_binary "$WORKDIR/bin/@@BIN@@" "$WORKDIR/@@BIN@@" || {
    echo "error: could not place the shell binary at the payload root." >&2
    exit 1
}
if [ ! -x "$WORKDIR/canopywc" ]; then
    materialise_root_binary "$WORKDIR/compositor/canopywc" "$WORKDIR/canopywc" || {
        echo "error: could not place the compositor at the payload root." >&2
        exit 1
    }
fi

# Fail loudly and specifically if the payload is malformed, rather than letting a
# generic error from a deeper script appear after a successful checksum. Test for a
# regular file, not merely something executable: a dangling symlink must not pass.
#
# The name is @@BIN@@, not "canopy": Canopy-Go stages bin/canopy-go, and a check
# written against the flagship's name rejected every Canopy-Go payload as
# "no canopy binary" even though the binary was right there. That is what made
# 2026.11.28.x uninstallable.
if [ ! -f "$WORKDIR/@@BIN@@" ] || [ -L "$WORKDIR/@@BIN@@" ]; then
    echo "error: this payload has no @@BIN@@ binary; it is not a complete @@NAME@@ release." >&2
    exit 1
fi

# The payload is laid out like a source tree, which is what install.sh expects.
if [ "$(id -u)" -eq 0 ]; then
    DEST=/usr/local/share/canopy-src
    mkdir -p "$DEST"
    cp -a "$WORKDIR"/. "$DEST"/
    CANOPY_BUILD_DIR="$DEST" sh "$DEST/scripts/install.sh"
    # The shell runs from the user's own session, so a system install also
    # refreshes that user's copy of the configuration and helpers.
    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
        USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
        if [ -n "$USER_HOME" ] && [ -d "$USER_HOME" ]; then
            echo ">> refreshing $SUDO_USER's @@NAME@@ configuration"
            su "$SUDO_USER" -s /bin/sh -c \
                "HOME='$USER_HOME' CANOPY_BUILD_DIR='$DEST' sh '$DEST/scripts/install.sh'" || true
        fi
    fi
    rm -rf "$DEST"
    echo
    echo ">> @@NAME@@ installed system-wide."
    echo "   Log out and pick \"@@NAME@@\" in your display manager,"
    echo "   or start it from a TTY with:  canopy-go-session"
else
    CANOPY_BUILD_DIR="$WORKDIR" sh "$WORKDIR/scripts/install.sh"
    echo
    echo ">> @@NAME@@ installed for $(id -un)."
fi

echo
echo "## helpers"
echo "  canopy-update check          # is there a newer release?"
echo "  canopy-go-session            # start the desktop"
echo "  sh scripts/uninstall.sh      # remove it again"

# Runtime dependencies come from the distribution's own package manager, so this
# is one command rather than a "now go install these 20 packages" list. It only
# runs when something is actually missing, and stops at the first failure rather
# than leaving a half-working desktop.
if [ "${CANOPY_SKIP_DEPS:-0}" != "1" ] && [ -x "$WORKDIR/scripts/deps.sh" ]; then
    echo ""
    echo ">> checking runtime dependencies"
    # Ask the host-deps checker, which exits 10 when something genuinely blocks
    # the desktop. This used to grep deps.sh's report for a line it never printed
    # ("missing      : nothing on this machine"), so every install - including a
    # complete one - announced missing pieces and then prompted for a package
    # manager run. The exit status is the answer; the report is for the user.
    if [ -x "$WORKDIR/scripts/canopy-host-deps" ]; then
        _host_report="$(sh "$WORKDIR/scripts/canopy-host-deps" 2>/dev/null || true)"
        if sh "$WORKDIR/scripts/canopy-host-deps" --required --quiet >/dev/null 2>&1; then
            echo "   all required runtime pieces present"
        else
            echo "   some runtime pieces are missing."
            printf '%s\n' "$_host_report" | sed 's/^/   /'
            if [ "$(id -u)" -eq 0 ] || command -v sudo >/dev/null 2>&1; then
                printf '   install them now with the system package manager? [Y/n] '
                read -r _answer </dev/tty 2>/dev/null || _answer=y
                case "${_answer:-y}" in
                    [Nn]*) echo "   skipped: run 'sh scripts/deps.sh install' yourself." ;;
                    *)     sh "$WORKDIR/scripts/deps.sh" install || {
                               echo "error: dependency install failed; fix the packages above and re-run." >&2
                               exit 1
                           } ;;
                esac
            else
                echo "   install them with: sh scripts/deps.sh install"
            fi
        fi
    fi
fi

_missing_deps=""
command -v canopywc >/dev/null 2>&1 || _missing_deps="$_missing_deps canopywc"
command -v xdg-desktop-portal >/dev/null 2>&1 || _missing_deps="$_missing_deps xdg-desktop-portal"
if [ -n "$_missing_deps" ]; then
    echo ""
    echo "missing runtime pieces:$_missing_deps"
    echo "  sh scripts/deps.sh install   # install them now"
fi
echo ""
echo "Done."
exit 0
__CANOPY_PAYLOAD_BELOW__
HEADER

# Stamp the product name and the shell binary name into the header. The payload
# (appended below) is untouched by this: it carries $STAGE/PRODUCT, which is what
# the installer reads.
sed -i -e "s|@@NAME@@|$SESSION_NAME|g" \
       -e "s|@@BIN@@|$BIN_NAME|g" \
       -e "s|@@FILE@@|$PRODUCT-$VERSION.run|g" "$OUT"

tar -czf - -C "$STAGE" . >> "$OUT"
chmod +x "$OUT"

say "built: $OUT ($(du -h "$OUT" | cut -f1))"