#!/bin/sh
# bundle-quickshell.sh — put the QML engine and the Qt6 runtime it needs inside a
# payload, so Shade never asks the host for either.
#
#   sh scripts/bundle-quickshell.sh <stage-dir> [shell-tree]
#
# Why this exists
# ---------------
# Shade is Quickshell + QML. Quickshell is a Qt program, and until now the payload
# carried the QML tree but not the engine that runs it: `canopy-shade` looked for
# `qs` on PATH and told the user to install a distribution package. That made the
# flagship the one Canopy product that could not be installed on a machine whose
# repositories do not carry quickshell - which is every distribution except Arch -
# and it made "Canopy is installed" depend on a package Canopy does not control.
#
# Bundling the binary alone does not fix it. A quickshell built against the build
# machine's Qt6 loads that Qt6 at run time, so a payload carrying only `qs` fails
# on a host with a different Qt minor version, a different ICU soname, or no Qt at
# all. The engine, the Qt6 libraries, the QML modules the shell imports and the
# plugins Qt loads by name all have to travel together. That is what this stages.
#
# What is deliberately NOT bundled
# --------------------------------
#   * glibc and the dynamic loader - bundling them breaks NSS and dlopen.
#   * the graphics stack (libEGL, libGL, libgbm, libdrm, libvulkan, Mesa, LLVM).
#     These dispatch to whichever vendor driver the machine actually has and are
#     tied to its kernel DRM driver. A payload carrying the build machine's copies
#     renders nothing on hardware from another vendor. install.sh checks for them.
#
# Output layout, under <stage-dir>:
#
#   bin/qs, bin/quickshell        the engine (one file, two names)
#   bin/qt.conf                   tells Qt where the bundled plugins and QML live
#   lib/libQt6*.so, ...           its library closure, with an $ORIGIN runpath
#   lib/qt6/plugins/<group>/...   the plugin groups the shell loads
#   lib/qt6/qml/<module>/...      the QML modules the shell imports
#
# The layout is the same for a user install (~/.local/bin + ~/.local/lib/qt6) and
# a system one (/usr/local/bin + /usr/local/lib/qt6), because qt.conf is written
# relative to the binary: Prefix=.. resolves to whichever prefix it landed in.
set -eu

STAGE="${1:-}"
[ -n "$STAGE" ] || { echo "usage: bundle-quickshell.sh <stage-dir> [shell-tree]" >&2; exit 2; }
[ -d "$STAGE" ] || { echo "bundle-quickshell: no such stage directory: $STAGE" >&2; exit 2; }

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SHELL_TREE="${2:-$PROJECT_DIR/products/canopy/shade/quickshell}"

say() { printf '%s\n' "$*"; }
die() { printf 'bundle-quickshell: %s\n' "$*" >&2; exit 1; }

# ── Where the engine comes from ──────────────────────────────────────────────
# A vendored build wins over the distribution's, so a fork of quickshell can be
# dropped in without touching this script: build it, point CANOPY_QS_BIN at it,
# and the payload carries that instead. Nothing here fetches anything - the
# repository is the source of truth (see products/canopy/shade/PINNED.md).
QS_BIN="${CANOPY_QS_BIN:-}"
if [ -z "$QS_BIN" ]; then
    # Canopy's own build first. The engine is a Canopy component like the
    # compositor and the runtime, built by scripts/build-panels.sh from the
    # vendored source - so the payload carries the build this release was tested
    # against, not whatever the build machine's distribution happens to ship.
    for candidate in \
        "$PROJECT_DIR/build-panels/src/quickshell" \
        "$PROJECT_DIR/products/canopy/shade/vendor/quickshell/build/quickshell" \
        "$PROJECT_DIR/products/canopy/shade/vendor/quickshell/build/bin/quickshell"
    do
        [ -x "$candidate" ] && { QS_BIN="$candidate"; break; }
    done
fi
if [ -z "$QS_BIN" ]; then
    QS_BIN="$(command -v qs 2>/dev/null || command -v quickshell 2>/dev/null || true)"
fi
[ -n "$QS_BIN" ] && [ -x "$QS_BIN" ] || die "no QML engine found: run scripts/build-panels.sh, or set CANOPY_QS_BIN=/path/to/quickshell"

QS_VERSION="$("$QS_BIN" --version 2>/dev/null | head -n 1 || true)"
say ">> bundling the QML engine: ${QS_VERSION:-version unknown}"
say "   from $QS_BIN"

# ── The engine ───────────────────────────────────────────────────────────────
mkdir -p "$STAGE/bin" "$STAGE/lib"
install -m755 "$QS_BIN" "$STAGE/bin/qs"
ln -sfn qs "$STAGE/bin/quickshell"

# ── Its library closure ──────────────────────────────────────────────────────
# Same exclusion list as build-shade.sh and build-release.sh. It has to stay in
# step with both: a payload that bundles libglvnd loads a vendor driver built
# against a different ABI and the shell never gets a surface.
bundle_closure() {
    _bin="$1"
    _dest="$2"
    [ -x "$_bin" ] || return 0
    ldd "$_bin" 2>/dev/null | awk '/=>/ { print $3 }' | sort -u | while IFS= read -r _lib; do
        [ -f "$_lib" ] || continue
        case "$_lib" in
            # glibc and the loader: bundling them breaks NSS and dlopen.
            */ld-linux*|*/libc.so*|*/libm.so*|*/libpthread.so*|*/librt.so*|*/libdl.so* \
            |*/libresolv.so*|*/libutil.so*|*/libnss_*) continue ;;
            # The graphics stack must match the kernel and GPU of the target.
            */libEGL.so*|*/libGLESv2.so*|*/libGLESv1_CM.so*|*/libGLX.so*|*/libGL.so* \
            |*/libGLdispatch.so*|*/libOpenGL.so*|*/libglvnd.so*|*/libwayland-egl.so* \
            |*/libgbm.so*|*/libdrm.so*|*/libvulkan.so*|*/_drirc*|*/libnvidia* \
            |*/libgallium*|*/libMesa*|*/libLLVM*) continue ;;
        esac
        _name="$(basename "$_lib")"
        [ -f "$_dest/$_name" ] || cp -L "$_lib" "$_dest/$_name" 2>/dev/null || true
    done
}

bundle_closure "$STAGE/bin/qs" "$STAGE/lib"

# ── The QML modules the shell imports ────────────────────────────────────────
# Derived from the tree rather than guessed: every `import X` in the shell is
# resolved against the host's QML import path, and anything that resolves to a
# Qt module has to be carried. A module the shell starts importing later shows up
# in the verification step at the bottom instead of failing on a user's machine.
QT_QML_ROOT=""
for candidate in \
    "$(qtpaths6 --query QT_INSTALL_QML 2>/dev/null || true)" \
    "$(qmake6 -query QT_INSTALL_QML 2>/dev/null || true)" \
    /usr/lib/qt6/qml /usr/lib64/qt6/qml /usr/lib/x86_64-linux-gnu/qt6/qml
do
    [ -n "$candidate" ] && [ -d "$candidate" ] && { QT_QML_ROOT="$candidate"; break; }
done
[ -n "$QT_QML_ROOT" ] || die "cannot find the Qt6 QML import path (install qt6-declarative)"

QT_PLUGIN_ROOT=""
for candidate in \
    "$(qtpaths6 --query QT_INSTALL_PLUGINS 2>/dev/null || true)" \
    "$(qmake6 -query QT_INSTALL_PLUGINS 2>/dev/null || true)" \
    /usr/lib/qt6/plugins /usr/lib64/qt6/plugins /usr/lib/x86_64-linux-gnu/qt6/plugins
do
    [ -n "$candidate" ] && [ -d "$candidate" ] && { QT_PLUGIN_ROOT="$candidate"; break; }
done
[ -n "$QT_PLUGIN_ROOT" ] || die "cannot find the Qt6 plugin path"

say "   Qt6 QML:     $QT_QML_ROOT"
say "   Qt6 plugins: $QT_PLUGIN_ROOT"

QML_DEST="$STAGE/lib/qt6/qml"
PLUGIN_DEST="$STAGE/lib/qt6/plugins"
mkdir -p "$QML_DEST" "$PLUGIN_DEST"

# The modules Shade imports, plus the ones those depend on. QtQuick pulls in
# QtQml and QtCore; QtQuick.Controls pulls in QtQuick.Templates and the styles.
# Qt5Compat is QtQuick's own compatibility layer and is imported by a few widgets.
#
# Quickshell itself is only taken from the host when the engine is the host's.
# Canopy's own build embeds its QML modules in the binary (they are compiled into
# a Qt resource), so copying /usr/lib/qt6/qml/Quickshell beside it would ship a
# second, different set of modules - the host's - and Qt would load those instead
# of the ones the engine was built with.
QML_MODULES="QtQuick QtQml QtCore QtNetwork QtMultimedia QtWayland Qt5Compat"
case "$QS_BIN" in
    "$PROJECT_DIR"/build-panels/*|"$PROJECT_DIR"/products/canopy/shade/vendor/*)
        say "   QML modules: embedded in the engine (Canopy's own build)" ;;
    *)
        QML_MODULES="$QML_MODULES Quickshell" ;;
esac

for _mod in $QML_MODULES; do
    [ -d "$QT_QML_ROOT/$_mod" ] || { say "   warning: no QML module '$_mod' in $QT_QML_ROOT" >&2; continue; }
    mkdir -p "$QML_DEST/$(dirname "$_mod")"
    cp -a "$QT_QML_ROOT/$_mod" "$QML_DEST/$_mod"
done

# Qt.labs is a directory of small modules, not one module: folderlistmodel is
# imported by the file browser, settings by the settings pages.
if [ -d "$QT_QML_ROOT/Qt/labs" ]; then
    mkdir -p "$QML_DEST/Qt/labs"
    for _lab in folderlistmodel settings platform qmlmodels animation sharedimage wavefrontmesh StyleKit synchronizer; do
        [ -d "$QT_QML_ROOT/Qt/labs/$_lab" ] && cp -a "$QT_QML_ROOT/Qt/labs/$_lab" "$QML_DEST/Qt/labs/$_lab"
    done
fi

# Prune what the shell never loads. VirtualKeyboard alone is 5.3 MB of on-screen
# keyboard that a desktop shell with a physical keyboard does not use, and the
# PDF and Timeline modules are not imported anywhere in the tree.
for _drop in \
    "$QML_DEST/QtQuick/VirtualKeyboard" \
    "$QML_DEST/QtQuick/Pdf" \
    "$QML_DEST/QtQuick/Timeline" \
    "$QML_DEST/QtQuick/LocalStorage" \
    "$QML_DEST/QtQuick/designer" \
    "$QML_DEST/QtQuick/Controls/designer"
do
    [ -e "$_drop" ] && rm -rf "$_drop"
done

# ── The plugin groups Qt loads by name ───────────────────────────────────────
# Qt finds these through QLibraryInfo, which qt.conf points at the bundle. A
# missing group is not a link error: the shell starts and then cannot open a
# window (platforms), cannot draw a Wayland surface (wayland-*), or shows no
# icons (iconengines).
PLUGIN_GROUPS="platforms wayland-shell-integration wayland-decoration-client \
wayland-graphics-integration-client imageformats iconengines platforminputcontexts \
platformthemes styles tls networkinformation multimedia egldeviceintegrations \
xcbglintegrations generic qmltooling"

for _grp in $PLUGIN_GROUPS; do
    [ -d "$QT_PLUGIN_ROOT/$_grp" ] || { say "   warning: no plugin group '$_grp'" >&2; continue; }
    mkdir -p "$PLUGIN_DEST/$_grp"
    cp -a "$QT_PLUGIN_ROOT/$_grp/." "$PLUGIN_DEST/$_grp/"
done

# platforms: only the ones a Wayland session can use. The rest (eglfs, linuxfb,
# vnc, vkkhrdisplay) are for embedded targets and add nothing but size.
if [ -d "$PLUGIN_DEST/platforms" ]; then
    for _p in "$PLUGIN_DEST/platforms"/*; do
        case "$(basename "$_p")" in
            libqwayland.so|libqxcb.so|libqminimal.so|libqoffscreen.so) ;;
            *) rm -f "$_p" ;;
        esac
    done
fi

# imageformats: the formats a desktop actually displays. The KDE-only ones
# (kimg_*) pull in a dozen image libraries each and are for photo applications.
if [ -d "$PLUGIN_DEST/imageformats" ]; then
    for _p in "$PLUGIN_DEST/imageformats"/*; do
        case "$(basename "$_p")" in
            libqjpeg.so|libqsvg.so|libqgif.so|libqico.so|libqicns.so|libqwebp.so|libqtiff.so) ;;
            *) rm -f "$_p" ;;
        esac
    done
fi

# ── qt.conf ──────────────────────────────────────────────────────────────────
# Qt reads <appdir>/qt.conf before anything else. Prefix is relative to the
# binary, so the same file is correct for ~/.local/bin/qs and /usr/local/bin/qs.
cat > "$STAGE/bin/qt.conf" <<'EOF'
[Paths]
Prefix=..
Plugins=lib/qt6/plugins
Qml2Imports=lib/qt6/qml
Translations=lib/qt6/translations
EOF

# ── Runpaths ─────────────────────────────────────────────────────────────────
# The engine finds its bundle through $ORIGIN/../lib. The QML and plugin modules
# are dlopen'd, so they do not inherit the engine's runpath and need their own -
# four levels up from lib/qt6/qml/<Module>/<sub>/<plugin>.so reaches lib/.
CANOPY_PATCHELF="${CANOPY_PATCHELF:-$(command -v patchelf 2>/dev/null || true)}"
if [ -z "$CANOPY_PATCHELF" ]; then
    # Outside the stage directory: build-shade.sh wipes the stage at the start of
    # every build, and re-downloading patchelf each time is pointless.
    _pf_dir="$PROJECT_DIR/build-tools"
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
    "$CANOPY_PATCHELF" --set-rpath '$ORIGIN/../lib' "$STAGE/bin/qs" 2>/dev/null || true
    # Every bundled library needs $ORIGIN: glibc does not inherit RUNPATH, so a
    # bundled libQt6Gui asking for libharfbuzz falls back to the system path and
    # picks up a different soname unless it can look beside itself.
    for _lib in "$STAGE/lib"/*.so*; do
        [ -f "$_lib" ] || continue
        [ -L "$_lib" ] && continue
        "$CANOPY_PATCHELF" --set-rpath '$ORIGIN' "$_lib" 2>/dev/null || true
    done
    # The dlopen'd modules: reach lib/ from wherever they sit under lib/qt6/.
    # A module at lib/qt6/qml/QtQuick/libqtquick2plugin.so is two levels down, so
    # its runpath is $ORIGIN/../..; one at lib/qt6/plugins/platforms/ is three.
    find "$STAGE/lib/qt6" -name '*.so' -type f 2>/dev/null | while IFS= read -r _so; do
        _rel="${_so#$STAGE/lib/}"
        _dir="${_rel%/*}"
        _depth="$(printf '%s' "$_dir" | tr -cd '/' | wc -c | tr -d ' ')"
        _up=""
        _i=0
        while [ "$_i" -le "$_depth" ]; do
            _up="$_up/.."
            _i=$((_i + 1))
        done
        "$CANOPY_PATCHELF" --set-rpath "\$ORIGIN$_up" "$_so" 2>/dev/null || true
    done
else
    say "   warning: no patchelf, so the bundled Qt6 will not find itself." >&2
    say "            The launcher sets LD_LIBRARY_PATH as a fallback, but the" >&2
    say "            dlopen'd QML modules will only work through it." >&2
fi

# ── Verification ─────────────────────────────────────────────────────────────
# Two things can silently go wrong here and both look like "the shell is broken"
# rather than "the bundle is incomplete": a Qt module the tree imports that was
# not carried, and a library the engine needs that the loader cannot find.
_missing_mods=""
if [ -d "$SHELL_TREE" ]; then
    for _imp in $(grep -rhoE '^[[:space:]]*import[[:space:]]+[A-Za-z][A-Za-z0-9_.]*' \
                    --include='*.qml' "$SHELL_TREE" 2>/dev/null \
                  | sed 's/^[[:space:]]*import[[:space:]]*//' | sort -u); do
        case "$_imp" in
            qs.*) continue ;;                # the shell's own tree
            Quickshell*)
                # The engine's own modules. Canopy's build embeds them in the
                # binary, so there is no directory to look for - and asking for
                # one reported every module as missing.
                case "$QS_BIN" in
                    "$PROJECT_DIR"/build-panels/*|"$PROJECT_DIR"/products/canopy/shade/vendor/*) continue ;;
                esac
                ;;
        esac
        _path="$(printf '%s' "$_imp" | tr '.' '/')"
        [ -d "$QML_DEST/$_path" ] || _missing_mods="$_missing_mods $_imp"
    done
fi
if [ -n "$_missing_mods" ]; then
    say "   warning: the shell imports QML modules the bundle does not carry:$_missing_mods" >&2
    say "            add them to QML_MODULES in scripts/bundle-quickshell.sh" >&2
fi

_unresolved="$(LD_LIBRARY_PATH="$STAGE/lib" ldd "$STAGE/bin/qs" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
if [ -n "$_unresolved" ]; then
    say "   warning: the bundled engine still needs:$_unresolved" >&2
    say "            these are expected to come from the host (the GPU stack)." >&2
fi

_libs="$(find "$STAGE/lib" -maxdepth 1 -type f -name '*.so*' | wc -l | tr -d ' ')"
say "   $_libs libraries, $(du -sh "$STAGE/lib/qt6" 2>/dev/null | cut -f1) of Qt6 runtime"
say "   total: $(du -sh "$STAGE/lib" 2>/dev/null | cut -f1)"
