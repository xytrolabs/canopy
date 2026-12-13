#!/bin/sh
# Canopy — install the desktop environment.
#
#   sh scripts/install.sh              # user install (no root)
#   sudo sh scripts/install.sh         # system install (binary, assets, session)
#   sh scripts/install.sh --dry-run    # show what would happen
#
# A user install puts the shell in ~/.local/bin and keeps configuration in the
# home directory. A system install additionally registers the Wayland session,
# the desktop portal configuration and the session target.
#
# Existing user configuration is never overwritten: defaults are only written
# where nothing exists yet.
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=./lib-distro.sh
. "$PROJECT_DIR/scripts/lib-distro.sh"

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
BUILD_DIR="${CANOPY_BUILD_DIR:-$PROJECT_DIR/build-release}"
VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION" 2>/dev/null || echo dev)"

# Two products ship this desktop: Canopy (the Shade shell) and Canopy-Go (the
# Shade-Go shell). A release payload records which one it is in ./PRODUCT; a
# source checkout has no such file and is Canopy by definition. The marker picks
# the session entry's file name, so the two can sit in a display manager side by
# side instead of one silently overwriting the other's session.
PRODUCT=""
if [ -f "$PROJECT_DIR/PRODUCT" ]; then
    PRODUCT="$(tr -d ' \t\r\n' < "$PROJECT_DIR/PRODUCT")"
fi
[ -n "$PRODUCT" ] || PRODUCT=canopy
case "$PRODUCT" in
    canopy|canopy-go|willow) ;;
    *)
        printf 'error: %s/PRODUCT names an unknown product: %s\n' "$PROJECT_DIR" "$PRODUCT" >&2
        printf '       expected "canopy", "canopy-go" or "willow"\n' >&2
        exit 2
        ;;
esac
# Session entry basename: canopy.desktop or canopy-go.desktop.
SESSION_ID="$PRODUCT"
# Exported so every helper this installer runs - deps.sh, canopy-host-deps,
# canopy-session - answers "which desktop is this?" the same way, instead of each
# one guessing from a path that may not exist yet.
CANOPY_PRODUCT="$PRODUCT"
export CANOPY_PRODUCT
# The program a display manager runs, named after the product exactly like every
# other binary: canopy-session for this desktop, canopy-go-session for Canopy-Go.
SESSION_BIN="$PRODUCT-session"
# The name Shade's session entries used before the rename. Installed as an alias so a
# session entry or script written earlier keeps starting the desktop it meant.
LEGACY_SESSION_BIN=""
[ "$PRODUCT" = "canopy" ] && LEGACY_SESSION_BIN="canopy-shade-session"

# Everything the desktop keeps for itself - its data directory and the shipped
# defaults inside it - carries the product in the name: Canopy-Go uses canopy-go.
# Installing both products then never has one adopt the other's files, and the
# per-user config follows the same rule (see canopy-session).
PRODUCT_SUFFIX=""
[ "$PRODUCT" = "canopy-go" ] && PRODUCT_SUFFIX="-go"
DATA_NAME="canopy$PRODUCT_SUFFIX"
# The shell binary's name follows the product too: `canopy` is the flagship's, so
# Canopy-Go installs `canopy-go` and neither install overwrites the other's shell.
SHELL_BIN="canopy$PRODUCT_SUFFIX"
DRY_RUN=0
REFRESH_CONFIG=0
WITH_GREETER=0
WITH_MANGOWC=0
for a in "$@"; do
    case "$a" in
        --dry-run|-n) DRY_RUN=1 ;;
        --refresh-config) REFRESH_CONFIG=1 ;;
        --with-greeter) WITH_GREETER=1 ;;
        --with-mangowc) WITH_MANGOWC=1 ;;
    esac
done

say() { printf '%s\n' "$*"; }

# Colour for the notes, defined even when empty. `set -u` makes an undefined
# variable fatal, and ${Y} was used below without ever being defined: every user
# install therefore ended with "line 379: Y: unbound variable" after copying
# everything successfully, which reads like a broken install and exits 1.
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    B="$(printf '\033[1m')"; G="$(printf '\033[32m')"; Y="$(printf '\033[33m')"
    R="$(printf '\033[31m')"; D="$(printf '\033[2m')"; N="$(printf '\033[0m')"
else
    B=""; G=""; Y=""; R=""; D=""; N=""
fi

run() {
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  would run: %s\n' "$*"
    else
        "$@"
    fi
}

is_system=0
[ "$(id -u)" -eq 0 ] && is_system=1

# ------------------------------------------------------------- dependencies --
# Canopy should not leave the user to discover that portals or the compositor
# are missing. Missing runtime pieces are installed through the distribution's
# package manager (scripts/lib-distro.sh knows the names).
#
# The payload is already a tarball of everything that can be tarballed: 67
# libraries in the Shade payload, 133 in Canopy-Go's, all found through
# $ORIGIN/../lib. So the first question is not "which packages are missing" but
# "do the binaries actually run". If `ldd` is clean on the payload's own
# compositor and shell, the required tier is satisfied no matter what the
# distribution calls its packages, and nothing is installed.
#
# Only when a binary really cannot load does the package manager get involved,
# and then in two tiers:
#
#   required   the compositor cannot start without it - the GPU driver stack and
#              a seat provider. A failure here is a failed install.
#   optional   a feature stops working, the desktop still starts - portals, the
#              polkit agent, screenshot tools, the network and audio daemons.
#              A failure here is a warning, never a failed install.
#
# That split is what makes the installer survive a distribution that spells one
# package differently. Before it, a single unknown name - polkit-gnome on Debian,
# quickshell anywhere but Arch - aborted the whole apt transaction and the user
# was left with nothing installed and no desktop.

# payload_binaries_run -> 0 when every binary in the payload loads cleanly.
#
# This is the honest test of "are the required dependencies present": it asks the
# dynamic loader, not the package database. A machine with the libraries installed
# under names no package list predicted still passes.
#
# LD_LIBRARY_PATH is set to the payload's own lib/ for the duration of the check,
# because that is what canopy-session does at runtime. Without it ldd resolves
# against the host only, reports every bundled library as missing on a machine
# that does not happen to have the same versions, and the installer goes off to
# install packages it does not need - which is the failure this whole function
# exists to avoid.
payload_binaries_run() {
    command -v ldd >/dev/null 2>&1 || return 1
    _pbr_lib=""
    for _pbr_candidate in "$BUILD_DIR/lib" "$PROJECT_DIR/lib"; do
        [ -d "$_pbr_candidate" ] && { _pbr_lib="$_pbr_candidate"; break; }
    done
    _pbr_checked=0
    for _pbr_bin in "$BUILD_DIR/$SHELL_BIN" "$BUILD_DIR/bin/$SHELL_BIN" \
                    "$BUILD_DIR/canopywc" "$BUILD_DIR/compositor/canopywc" \
                    "$BUILD_DIR/bin/qs"; do
        [ -f "$_pbr_bin" ] || continue
        _pbr_checked=$((_pbr_checked + 1))
        if [ -n "$_pbr_lib" ]; then
            _pbr_out="$(LD_LIBRARY_PATH="$_pbr_lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
                ldd "$_pbr_bin" 2>/dev/null)"
        else
            _pbr_out="$(ldd "$_pbr_bin" 2>/dev/null)"
        fi
        if printf '%s\n' "$_pbr_out" | grep -q 'not found'; then
            return 1
        fi
    done
    # Nothing to check means nothing was proven.
    [ "$_pbr_checked" -gt 0 ]
}

# A seat provider is either the seatd daemon or systemd-logind. libseat is
# bundled and picks whichever it finds at runtime, so requiring seatd on a
# systemd machine - which is every Debian, Fedora and openSUSE install - asks for
# a package that is not needed and, on Debian, is not even installed by default.
seat_provider_present() {
    canopy_pkg_installed seatd && return 0
    canopy_pkg_installed libseat1 && return 0
    canopy_pkg_installed libseat && return 0
    # logind is part of systemd and is what libseat uses when seatd is absent.
    [ -S /run/systemd/seats ] && return 0
    command -v loginctl >/dev/null 2>&1 && return 0
    return 1
}

ensure_dependencies() {
    [ "${CANOPY_SKIP_DEPS:-0}" = "1" ] && return 0

    # The payload carries its own libraries. If they all resolve, there is
    # nothing to install and no package name to get wrong.
    if payload_binaries_run; then
        say "the bundled binaries load cleanly; no runtime packages needed"
        return 0
    fi

    _missing=""
    # The shell's name follows the product: canopy for Shade, canopy-go for
    # Shade-Go. Checking for a hardcoded "canopy" made every Canopy-Go install
    # report its own shell as missing and then try to install a package for it.
    #
    # The installed location is checked as well as PATH. install_binary() has
    # already put the shell in ~/.local/bin by the time this runs, and that
    # directory is not on PATH in a fresh shell - so a PATH-only check reported
    # the desktop's own binary as a missing dependency on every user install.
    for b in canopywc "$SHELL_BIN"; do
        _bin="$(command -v "$b" 2>/dev/null || true)"
        if [ -z "$_bin" ]; then
            for _cand in "$HOME/.local/bin/$b" "/usr/local/bin/$b"; do
                [ -x "$_cand" ] && { _bin="$_cand"; break; }
            done
        fi
        if [ -z "$_bin" ]; then
            _missing="$_missing $b"
        elif command -v ldd >/dev/null 2>&1; then
            _libs="$(ldd "$_bin" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
            [ -z "$_libs" ] || _missing="$_missing $b(shared:$_libs)"
        fi
    done

    # The compositor needs a working EGL/Mesa stack and a seat provider. Neither
    # can be bundled in the release payload, so verify both. These are the only
    # genuinely blocking host packages.
    _need_required=0
    if ! seat_provider_present; then
        _missing="$_missing seat"
        _need_required=1
    fi
    if ! canopy_pkg_installed mesa && ! canopy_pkg_installed mesa-dri-drivers \
       && ! canopy_pkg_installed Mesa-libEGL1 && ! canopy_pkg_installed libegl1 \
       && ! canopy_pkg_installed libgl1-mesa-dri; then
        _missing="$_missing mesa"
        _need_required=1
    fi

    # Portals are D-Bus services, not libraries, so they cannot be bundled. They
    # are optional in the sense that the desktop starts without them - file
    # pickers and screen sharing stop working - which is why a failure to install
    # them is reported and not fatal.
    _need_optional=0
    for p in xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-wlr; do
        canopy_pkg_installed "$p" || { _missing="$_missing $p"; _need_optional=1; }
    done

    # Shade runs on quickshell, and the payload carries it: the engine, its Qt6
    # closure, the QML modules the tree imports and the plugins Qt loads by name.
    # Asking the host for a `quickshell` package was the reason a Canopy install
    # failed on every distribution but Arch - the package does not exist there, and
    # on Arch it is a different build from the one this release was tested against.
    # The check is now "did the payload's engine land", which is a fact about this
    # install rather than a guess about the host's repositories.
    if [ "$PRODUCT" = "canopy" ]; then
        _qs_installed=""
        for _cand in "$HOME/.local/bin/qs" "/usr/local/bin/qs"; do
            [ -x "$_cand" ] && { _qs_installed="$_cand"; break; }
        done
        if [ -z "$_qs_installed" ]; then
            _missing="$_missing qs(payload)"
            _need_required=1
        fi
    fi

    [ -n "$_missing" ] || return 0

    say "missing runtime pieces:$_missing"
    if [ "$DRY_RUN" -eq 1 ]; then
        say "would install:"
        canopy_install_hint required | sed 's/^/  /'
        [ "$_need_optional" -eq 1 ] && canopy_install_hint optional | sed 's/^/  /'
        [ "$PRODUCT" = "canopy" ] && canopy_install_hint shade | sed 's/^/  /'
        return 0
    fi

    if [ "$is_system" -eq 1 ]; then
        _sudo=""
    else
        if ! command -v sudo >/dev/null 2>&1; then
            say "install these yourself, then re-run this installer:"
            canopy_install_hint required | sed 's/^/  /'
            [ "$_need_optional" -eq 1 ] && canopy_install_hint optional | sed 's/^/  /'
            # Without sudo nothing can be installed, so only the required set
            # decides whether this is a failure.
            [ "$_need_required" -eq 1 ] && return 1
            return 0
        fi
        _sudo="sudo"
    fi

    # Refresh the package index once, before either tier. A stale index is the
    # other way a name "does not exist": Debian unstable moves fast enough that a
    # week-old cache can miss a package that is in the archive.
    case "$(canopy_family)" in
        debian) $_sudo apt-get update >/dev/null 2>&1 || true ;;
        fedora) $_sudo dnf -q makecache >/dev/null 2>&1 || true ;;
        suse)   $_sudo zypper -q refresh >/dev/null 2>&1 || true ;;
    esac

    # Required first. A failure here is NOT immediately fatal: the honest test of
    # "can the compositor start" is whether its libraries resolve, not whether a
    # package name matched. A distribution that ships the driver under a name no
    # list predicted still gets a working desktop, and the loader check at the end
    # of this function is what decides.
    if [ "$_need_required" -eq 1 ]; then
        _req_pkgs="$(canopy_pkgs required)"
        _req_pkgs="$(printf '%s' "$_req_pkgs" | tr -s ' ' | sed 's/^ *//; s/ *$//')"
        if [ -n "$_req_pkgs" ]; then
            say "installing the compositor's runtime:"
            canopy_pkg_install "$_req_pkgs" "$_sudo" || true
        fi
    fi

    # Optional second, and its failure is a warning. canopy_pkg_install already
    # falls back to one-at-a-time, so a name this distribution does not carry
    # costs that name and nothing else.
    if [ "$_need_optional" -eq 1 ]; then
        _opt_pkgs="$(canopy_pkgs optional)"
        _opt_pkgs="$(canopy_pkgs_available "$_opt_pkgs" | tr '\n' ' ')"
        if [ "$PRODUCT" = "canopy" ]; then
            _shade_pkgs="$(canopy_pkgs shade)"
            _shade_pkgs="$(canopy_pkgs_available "$_shade_pkgs" | tr '\n' ' ')"
            _opt_pkgs="$_opt_pkgs $_shade_pkgs"
        fi
        _opt_pkgs="$(printf '%s' "$_opt_pkgs" | tr -s ' ' | sed 's/^ *//; s/ *$//')"
        if [ -n "$_opt_pkgs" ]; then
            say "installing the optional pieces:"
            canopy_pkg_install "$_opt_pkgs" "$_sudo" || {
                say ""
                say "some optional pieces could not be installed. The desktop will"
                say "start; the features they provide will not work until they are:"
                canopy_install_hint optional | sed 's/^/  /'
            }
        fi
    fi

    # Report what is still absent rather than assuming the install worked. Only
    # the required set decides the outcome here, and the binaries are asked
    # directly: a package database that disagrees with the loader is not the
    # thing that decides whether a session starts.
    if payload_binaries_run; then
        say "runtime dependencies are present."
        return 0
    fi
    # Name the sonames that actually failed to resolve. Guessing at package names
    # here is how the message ended up blaming "mesa" for a library that no
    # package provides.
    _unresolved=""
    _pbr_lib=""
    for _cand in "$BUILD_DIR/lib" "$PROJECT_DIR/lib"; do
        [ -d "$_cand" ] && { _pbr_lib="$_cand"; break; }
    done
    for _bin in "$BUILD_DIR/$SHELL_BIN" "$BUILD_DIR/bin/$SHELL_BIN" \
                "$BUILD_DIR/canopywc" "$BUILD_DIR/compositor/canopywc"; do
        [ -f "$_bin" ] || continue
        if [ -n "$_pbr_lib" ]; then
            _out="$(LD_LIBRARY_PATH="$_pbr_lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ldd "$_bin" 2>/dev/null)"
        else
            _out="$(ldd "$_bin" 2>/dev/null)"
        fi
        _libs="$(printf '%s\n' "$_out" | awk '/not found/ {print $1}')"
        [ -n "$_libs" ] && _unresolved="$_unresolved
$_libs"
    done
    # The shell and the compositor usually miss the same library; list each once.
    _unresolved="$(printf '%s\n' "$_unresolved" | sed '/^$/d' | sort -u | tr '\n' ' ')"
    _unresolved="$(printf '%s' "$_unresolved" | sed 's/ *$//')"

    say ""
    if [ -n "$_unresolved" ]; then
        say "the compositor and shell still cannot load these libraries:" >&2
        say "  $_unresolved" >&2
        say "" >&2
        say "They are not in the payload and no package installed them." >&2
        # Only claim the GPU stack when the missing sonames actually look like it.
        case "$_unresolved" in
            *libEGL*|*libGLES*|*libGL*|*libgbm*|*libdrm*|*libvulkan*)
                say "On most distributions these come from the GPU driver stack:" >&2 ;;
            *)
                say "Install the runtime packages for $(canopy_distro_name):" >&2 ;;
        esac
    else
        say "the compositor and shell still cannot start." >&2
        say "Install the runtime packages for $(canopy_distro_name):" >&2
    fi
    canopy_install_hint required | sed 's/^/  /' >&2
    return 1
}

# --------------------------------------------------------- effect gallery ----
# The shader effects are the one thing Canopy can do that a shell built on someone
# else's compositor cannot: GLSL that runs on the windows themselves. The examples
# used to live only in the source tree, so no installed system could show them to
# anyone. Copy them where they can be found and copied from -- they are meant to be
# read, adapted and included, not used in place.
seed_effects_gallery() {
    _dest="$1"
    _src=""
    for _candidate in "$PROJECT_DIR/share/effects" "$PROJECT_DIR/compositor/examples/effects"; do
        [ -d "$_candidate" ] && { _src="$_candidate"; break; }
    done
    [ -n "$_src" ] || return 0
    run rm -rf "$_dest"
    run mkdir -p "$(dirname "$_dest")"
    run cp -a "$_src" "$_dest"
}

# The plugin registry snapshot: a machine with no network still has a plugin list
# to show. The runtime seeds its cache from it when there is no cache at all
# (findBundleSnapshot() in dux-core probes share/<product>/plugins-registry).
seed_plugin_registry() {
    _dest="$1"
    _src=""
    for _candidate in "$PROJECT_DIR/share/canopy/plugins-registry" \
                      "$PROJECT_DIR/share/plugins-registry"; do
        [ -d "$_candidate" ] && { _src="$_candidate"; break; }
    done
    [ -n "$_src" ] || return 0
    run rm -rf "$_dest"
    run mkdir -p "$(dirname "$_dest")"
    run cp -a "$_src" "$_dest"
}

# ---------------------------------------------------------------- binary -----
install_binary() {    # A release payload keeps the shell in bin/ so its $ORIGIN/../lib rpath finds the
    # bundled lib/; a source checkout or build directory has it at the root.
    #
    # The product's own name is tried first. A Canopy-Go payload carries
    # bin/canopy-go and a root symlink of the same name, and nothing called
    # "canopy" at all, so a lookup that started with the flagship's name found
    # nothing and the install stopped with "no canopy binary found".
    _shell="$BUILD_DIR/$SHELL_BIN"
    [ -x "$_shell" ] || _shell="$BUILD_DIR/bin/$SHELL_BIN"
    [ -x "$_shell" ] || _shell="$BUILD_DIR/canopy"
    [ -x "$_shell" ] || _shell="$BUILD_DIR/bin/canopy"
    if [ "$is_system" -eq 1 ]; then
        if [ -x "$_shell" ]; then
            # A release payload carries a finished binary, not a meson build tree, so
            # `meson install` cannot be used here: it looks for build.ninja and aborts
            # with "Install data not found. Run this command in build directory root."
            # Only reach for meson when BUILD_DIR really is a configured build directory.
            if [ -f "$BUILD_DIR/build.ninja" ]; then
                run meson install --no-rebuild -C "$BUILD_DIR"
            else
                # Release payload: drop the finished binary, its bundled libraries and
                # the assets into place.
                #
                # The binary's RUNPATH is $ORIGIN/../lib. Installed to /usr/local/bin
                # that resolves to /usr/local/lib -- NOT /usr/local/lib/canopy. Putting
                # the libraries in a canopy/ subdirectory left the loader looking in the
                # right place for nothing, so it silently fell back to system libraries
                # and a soname the distro no longer ships (libjxl.so.0.12) made the
                # binary fail to start with "cannot open shared object file".
                run mkdir -p /usr/local/bin /usr/local/share/$DATA_NAME /usr/local/lib
                # Which desktop this is, at a name that does not depend on the
                # answer: canopy-session reads it to pick -go paths.
                #
                # Written twice on purpose. The product's own directory is the one
                # that can never be wrong; the shared canopy/ path is what a bare
                # `canopy-session` falls back to once the payload is gone, and it
                # names whichever product was installed last.
                run mkdir -p /usr/local/share/canopy
                if [ "$DRY_RUN" -eq 0 ]; then
                    printf '%s\n' "$PRODUCT" > /usr/local/share/$DATA_NAME/PRODUCT
                    printf '%s\n' "$PRODUCT" > /usr/local/share/canopy/PRODUCT
                fi
                run install -m755 "$_shell" /usr/local/bin/$SHELL_BIN
                if [ -d "$BUILD_DIR/lib" ]; then
                    run cp -a "$BUILD_DIR/lib/." /usr/local/lib/
                fi
                # The QML engine and its Qt6 runtime. Shade is Quickshell + QML and
                # the engine is a Qt program, so it travels with the payload rather
                # than being taken from the host - see scripts/bundle-quickshell.sh.
                # bin/qt.conf resolves Prefix=.. to /usr/local, which is where the
                # lib/qt6 tree above just landed.
                if [ -x "$BUILD_DIR/bin/qs" ]; then
                    run install -m755 "$BUILD_DIR/bin/qs" /usr/local/bin/qs
                    run ln -sfn qs /usr/local/bin/quickshell
                    [ -f "$BUILD_DIR/bin/qt.conf" ] && run install -m644 "$BUILD_DIR/bin/qt.conf" /usr/local/bin/qt.conf
                fi
                run rm -rf /usr/local/share/$DATA_NAME/assets
                run cp -a "$PROJECT_DIR/assets/." /usr/local/share/$DATA_NAME/assets/
                seed_effects_gallery /usr/local/share/$DATA_NAME/effects
                seed_plugin_registry /usr/local/share/$DATA_NAME/plugins-registry
            fi
        elif [ -x "/usr/local/bin/$SHELL_BIN" ]; then
            say "using the already installed binary in /usr/local/bin/$SHELL_BIN"
        else
            say "error: no build found; run 'just build release' first" >&2
            exit 1
        fi
    else
        [ -x "$_shell" ] || {
            say "error: no canopy binary found in $BUILD_DIR; run 'just build release' first" >&2
            exit 1
        }
        run mkdir -p "$HOME/.local/bin" "$XDG_DATA_HOME/$DATA_NAME" "$HOME/.local/lib"
        run mkdir -p "$XDG_DATA_HOME/canopy"
        if [ "$DRY_RUN" -eq 0 ]; then
            # Both paths, for the same reason as the system install: the product's
            # own directory is authoritative, the shared one is the fallback.
            printf '%s\n' "$PRODUCT" > "$XDG_DATA_HOME/$DATA_NAME/PRODUCT"
            printf '%s\n' "$PRODUCT" > "$XDG_DATA_HOME/canopy/PRODUCT"
        fi
        # The binary's RUNPATH is $ORIGIN/../lib, which for ~/.local/bin/canopy is
        # ~/.local/lib. The libraries must land exactly there: a canopy/ subdirectory
        # is not on the search path, so the loader would ignore the bundle entirely and
        # depend on whatever soname the distro happens to ship.
        if [ -d "$BUILD_DIR/lib" ]; then
            run cp -a "$BUILD_DIR/lib/." "$HOME/.local/lib/"
        fi
        run install -m755 "$_shell" "$HOME/.local/bin/$SHELL_BIN"
        # The QML engine, for the same reason as the system install: it is part of
        # the desktop, not a package the host is expected to provide. qt.conf's
        # Prefix=.. resolves to ~/.local, where lib/qt6 was just copied.
        if [ -x "$BUILD_DIR/bin/qs" ]; then
            run install -m755 "$BUILD_DIR/bin/qs" "$HOME/.local/bin/qs"
            run ln -sfn qs "$HOME/.local/bin/quickshell"
            [ -f "$BUILD_DIR/bin/qt.conf" ] && run install -m644 "$BUILD_DIR/bin/qt.conf" "$HOME/.local/bin/qt.conf"
        fi
        run rm -rf "$XDG_DATA_HOME/$DATA_NAME/assets"
        run cp -a "$PROJECT_DIR/assets" "$XDG_DATA_HOME/$DATA_NAME/assets"
        seed_effects_gallery "$XDG_DATA_HOME/$DATA_NAME/effects"
        seed_plugin_registry "$XDG_DATA_HOME/$DATA_NAME/plugins-registry"
    fi
}

# ------------------------------------------------------------ compositor -----
# Canopy's own compositor, built from compositor/ into build-compositor/. The
# session falls back to labwc when it is missing, so a checkout that has never
# been built still gives you a desktop instead of a black screen.
install_compositor() {
    _bin="${CANOPY_COMPOSITOR_BIN:-}"
    if [ -z "$_bin" ]; then
        # A source tree, a release payload (compositor/canopywc) or a build dir.
        for _candidate in "$PROJECT_DIR/compositor/canopywc" \
                          "$PROJECT_DIR/build-compositor/canopywc"; do
            [ -x "$_candidate" ] && { _bin="$_candidate"; break; }
        done
    fi
    if [ -z "$_bin" ] || [ ! -x "$_bin" ]; then
        say "error: canopywc is not built or packaged; Canopy requires its Mahogany compositor"
        say "      build it with: sh scripts/build-compositor.sh"
        return 1
    fi
    if [ "$is_system" -eq 1 ]; then
        run install -Dm755 "$_bin" /usr/local/bin/canopywc
        run install -Dm644 "$PROJECT_DIR/config/compositor.toml" \
            /usr/local/share/$DATA_NAME/compositor.toml
    else
        run mkdir -p "$HOME/.local/bin" "$XDG_DATA_HOME/$DATA_NAME"
        run install -m755 "$_bin" "$HOME/.local/bin/canopywc"
        run install -m644 "$PROJECT_DIR/config/compositor.toml" \
            "$XDG_DATA_HOME/$DATA_NAME/compositor.toml"
    fi
    say "installed canopywc (Canopy compositor)"

    # Same rule as the shell config: bring an existing compositor config up to
    # the shipped values, touching only keys the user has not changed.
    _user_compositor_config="${XDG_CONFIG_HOME:-$HOME/.config}/canopywc/config.toml"
    if [ "$DRY_RUN" -eq 0 ] && [ -f "$_user_compositor_config" ] && command -v python3 >/dev/null 2>&1; then
        python3 "$PROJECT_DIR/scripts/migrate-config.py" --compositor \
            "$_user_compositor_config" || true
    fi
}

# ------------------------------------------------------- session + portals ---
install_session() {
    if [ "$is_system" -eq 1 ]; then
        run install -Dm755 "$PROJECT_DIR/scripts/canopy-session" "/usr/local/bin/$SESSION_BIN"
        if [ -n "$LEGACY_SESSION_BIN" ] && [ "$DRY_RUN" -eq 0 ]; then
            ln -sfn "$SESSION_BIN" "/usr/local/bin/$LEGACY_SESSION_BIN"
        fi
        run install -Dm755 "$PROJECT_DIR/scripts/canopy-autostart" /usr/local/bin/canopy-autostart
        run install -Dm644 "$PROJECT_DIR/config/canopy-session.desktop" \
            "/usr/local/share/wayland-sessions/$SESSION_ID.desktop"
        # Absolute Exec/TryExec: the display manager runs this entry with its own
        # PATH, and a bare name can resolve to a stale copy of the script.
        if [ "$DRY_RUN" -eq 0 ]; then
            sed -i -e "s|^Exec=.*|Exec=env CANOPY_PRODUCT=$PRODUCT /usr/local/bin/$SESSION_BIN|" \
                   -e "s|^TryExec=.*|TryExec=/usr/local/bin/$SESSION_BIN|" \
                   "/usr/local/share/wayland-sessions/$SESSION_ID.desktop"
        fi
        # Second, beta session: the same shell on MangoWC. Installed alongside
        # the labwc entry, never instead of it.
        if [ "$WITH_MANGOWC" -eq 1 ]; then
            run install -Dm644 "$PROJECT_DIR/config/canopy-session-mangowc.desktop" \
                "/usr/local/share/wayland-sessions/$SESSION_ID-mangowc.desktop"
            run install -Dm644 "$PROJECT_DIR/config/mangowc/config.conf" \
                /usr/local/share/$DATA_NAME/mangowc/config.conf
        fi
        if [ -d /usr/share/xdg-desktop-portal ]; then
            run install -Dm644 "$PROJECT_DIR/config/xdg-desktop-portal/canopy-portals.conf" \
                /usr/share/xdg-desktop-portal/canopy-portals.conf
        fi
        run install -Dm644 "$PROJECT_DIR/config/xdg-desktop-portal/canopy-portals.conf" \
            /usr/local/share/xdg-desktop-portal/canopy-portals.conf

        # Defaults for accounts that have never run a session: labwc reads
        # /etc/xdg/labwc when ~/.config/labwc does not exist. Never clobber a
        # file the distribution already ships.
        for f in rc.xml menu.xml environment autostart; do
            if [ -f "$PROJECT_DIR/config/labwc/$f" ] && [ ! -f "/etc/xdg/labwc/$f" ]; then
                run install -Dm644 "$PROJECT_DIR/config/labwc/$f" "/etc/xdg/labwc/$f"
            fi
        done
        if [ -d "$PROJECT_DIR/config/labwc/themes/canopy" ] && [ ! -d /usr/share/themes/canopy ]; then
            run cp -a "$PROJECT_DIR/config/labwc/themes/canopy" /usr/share/themes/canopy
        fi

        # The shell only reads config.toml from the user's config directory, so
        # a system install must ship the Canopy defaults somewhere a *new*
        # account can find them. canopy-session seeds the user copy from here
        # on first login; /etc/xdg/$DATA_NAME is the conventional place for it and
        # is what image builders/greeters look at.
        if [ -f "$PROJECT_DIR/config/canopy/config.toml" ]; then
            run install -Dm644 "$PROJECT_DIR/config/canopy/config.toml" \
                /usr/local/share/$DATA_NAME/config.toml
            if [ ! -f /etc/xdg/$DATA_NAME/config.toml ]; then
                run install -Dm644 "$PROJECT_DIR/config/canopy/config.toml" \
                    /etc/xdg/$DATA_NAME/config.toml
            fi
        fi

        # Wallpapers and the mark, for accounts that never ran the user path.
        if [ -d "$PROJECT_DIR/assets/wallpapers" ]; then
            for w in "$PROJECT_DIR"/assets/wallpapers/*.png; do
                [ -f "$w" ] || continue
                run install -Dm644 "$w" "/usr/local/share/backgrounds/$(basename "$w")"
            done
        fi
        [ -f "$PROJECT_DIR/assets/canopy-wallpaper.png" ] && \
            run install -Dm644 "$PROJECT_DIR/assets/canopy-wallpaper.png" \
                /usr/local/share/backgrounds/canopy-wallpaper.png
        [ -f "$PROJECT_DIR/assets/canopy-mark.svg" ] && \
            run install -Dm644 "$PROJECT_DIR/assets/canopy-mark.svg" \
                /usr/local/share/icons/hicolor/scalable/apps/canopy-mark.svg
        # The icon goes through one helper, shared with the packaged installers, which
        # puts the bitmap in the sized directories and makes the scalable entry the
        # same artwork. Installing a PNG into scalable/apps - which this used to do -
        # leaves the desktop drawing whichever old SVG answers to the name.
        if [ "$DRY_RUN" -eq 1 ]; then
            say "   would install the Canopy icon into /usr/local/share/icons/hicolor"
        else
            sh "$PROJECT_DIR/scripts/install-icon.sh" system || true
        fi
        if [ "$DRY_RUN" -eq 0 ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
            gtk-update-icon-cache -q -t /usr/local/share/icons/hicolor 2>/dev/null || true
        fi
        if [ "$DRY_RUN" -eq 0 ] && command -v update-desktop-database >/dev/null 2>&1; then
            update-desktop-database /usr/local/share/applications 2>/dev/null || true
        fi
        if [ "$DRY_RUN" -eq 0 ] && command -v fc-cache >/dev/null 2>&1; then
            fc-cache -f /usr/local/share/fonts/canopy >/dev/null 2>&1 || true
        fi
    else
        run mkdir -p "$HOME/.local/bin" "$XDG_DATA_HOME/wayland-sessions"
        run install -m755 "$PROJECT_DIR/scripts/canopy-session" "$HOME/.local/bin/$SESSION_BIN"
        if [ -n "$LEGACY_SESSION_BIN" ] && [ "$DRY_RUN" -eq 0 ]; then
            ln -sfn "$SESSION_BIN" "$HOME/.local/bin/$LEGACY_SESSION_BIN"
        fi
        run install -m755 "$PROJECT_DIR/scripts/canopy-autostart" "$HOME/.local/bin/canopy-autostart"
        # Absolute Exec: a display manager resolves a bare command name against its
        # own PATH, which puts /usr/local/bin first and can find an older system
        # install of this script instead of the one we just wrote. When that old
        # copy only knows labwc, every login starts labwc no matter what the new
        # script defaults to.
        if [ "$DRY_RUN" -eq 0 ]; then
            sed -e "s|^Exec=.*|Exec=env CANOPY_PRODUCT=$PRODUCT $HOME/.local/bin/$SESSION_BIN|" \
                -e "s|^TryExec=.*|TryExec=$HOME/.local/bin/$SESSION_BIN|" \
                "$PROJECT_DIR/config/canopy-session.desktop" \
                > "$XDG_DATA_HOME/wayland-sessions/$SESSION_ID.desktop"
        fi
        # A system-wide install shadows this one; say so instead of letting the
        # next login quietly start the wrong compositor.
        if [ -f "/usr/local/bin/$SESSION_BIN" ] && \
           ! grep -q 'CANOPY_COMPOSITOR' "/usr/local/bin/$SESSION_BIN" 2>/dev/null; then
            say "note: /usr/local/bin/$SESSION_BIN is an older system install and takes"
            say "      precedence over this one in a display manager's PATH. Replace it with:"
            say "        sudo install -m755 '$PROJECT_DIR/scripts/canopy-session' /usr/local/bin/$SESSION_BIN"
        fi
        if [ "$WITH_MANGOWC" -eq 1 ]; then
            run install -m644 "$PROJECT_DIR/config/canopy-session-mangowc.desktop" \
                "$XDG_DATA_HOME/wayland-sessions/$SESSION_ID-mangowc.desktop"
        fi

        # SDDM, GDM and LightDM read only the system session directories. A user
        # install therefore never appears at the login screen, however well it
        # starts from a terminal. Say so here instead of at the next reboot.
        _dm_entry=""
        for _d in /usr/local/share/wayland-sessions /usr/share/wayland-sessions; do
            [ -f "$_d/$SESSION_ID.desktop" ] && _dm_entry="$_d/$SESSION_ID.desktop"
        done
        if [ -z "$_dm_entry" ]; then
            say ""
            say "${Y}note${N}: this is a user install, and display managers only read system"
            say "      session directories - Canopy will not be listed at the login"
            say "      screen. Install the session entry system-wide to get it there:"
            say "        sudo sh '$PROJECT_DIR/scripts/install.sh'"
            say "      or just the entry:"
            say "        sudo install -Dm644 '$XDG_DATA_HOME/wayland-sessions/$SESSION_ID.desktop' \\"
            say "             /usr/local/share/wayland-sessions/$SESSION_ID.desktop"
        fi
    fi
}

# --------------------------------------------------------------- user config -
seed_config() {
    run mkdir -p "$XDG_CONFIG_HOME/canopy"
    if [ -f "$XDG_CONFIG_HOME/canopy/config.toml" ]; then
        if [ "$REFRESH_CONFIG" -eq 1 ]; then
            _backup="$XDG_CONFIG_HOME/canopy/config.toml.bak-$(date +%Y%m%d-%H%M%S)"
            run cp "$XDG_CONFIG_HOME/canopy/config.toml" "$_backup"
            say "backed up existing config -> $_backup"
            run cp "$PROJECT_DIR/config/canopy/config.toml" "$XDG_CONFIG_HOME/canopy/config.toml"
            say "refreshed $XDG_CONFIG_HOME/canopy/config.toml from Canopy defaults"
        else
            say "keeping existing $XDG_CONFIG_HOME/canopy/config.toml (use --refresh-config to replace it)"
            # ...but keep it current: shipped design changes only reach a user
            # whose config still holds the old value for a key. Anything edited
            # by hand is left alone.
            if [ "$DRY_RUN" -eq 0 ] && command -v python3 >/dev/null 2>&1; then
                python3 "$PROJECT_DIR/scripts/migrate-config.py" \
                    "$XDG_CONFIG_HOME/canopy/config.toml" || \
                    say "warning: could not update defaults in the existing config"
            fi
        fi
    else
        run cp "$PROJECT_DIR/config/canopy/config.toml" "$XDG_CONFIG_HOME/canopy/config.toml"
        say "installed Canopy defaults -> $XDG_CONFIG_HOME/canopy/config.toml"
    fi
    if [ "$DRY_RUN" -eq 0 ]; then
        printf '%s\n' "$VERSION" > "$XDG_CONFIG_HOME/canopy/VERSION"
    fi

    # A colour scheme picked in the UI is stored in the app overlay, which wins
    # over config.toml. Say so instead of leaving a "why is it not Canopy?" mystery.
    _overlay="${XDG_STATE_HOME:-$HOME/.local/state}/canopy/settings.toml"
    if [ -f "$_overlay" ] && grep -q '^builtin = "Canopy"' "$_overlay" 2>/dev/null; then
        :
    elif [ -f "$_overlay" ] && grep -q '^builtin = ' "$_overlay" 2>/dev/null; then
        say "note: $_overlay overrides the palette; reset with:"
        say "        canopy msg config-set theme.builtin Canopy"
    fi
}

seed_labwc() {
    [ -d "$PROJECT_DIR/config/labwc" ] || return 0
    run mkdir -p "$XDG_CONFIG_HOME/labwc"
    for f in rc.xml menu.xml environment autostart; do
        [ -f "$PROJECT_DIR/config/labwc/$f" ] || continue
        if [ -f "$XDG_CONFIG_HOME/labwc/$f" ]; then
            if [ "$REFRESH_CONFIG" -eq 1 ]; then
                # The window decorations (titlebar layout, corner radius) live in
                # rc.xml, so a refreshed install has to take the new file or the
                # decorations keep looking like the previous release.
                _backup="$XDG_CONFIG_HOME/labwc/$f.bak-$(date +%Y%m%d-%H%M%S)"
                run cp "$XDG_CONFIG_HOME/labwc/$f" "$_backup"
                run cp "$PROJECT_DIR/config/labwc/$f" "$XDG_CONFIG_HOME/labwc/$f"
                say "refreshed labwc/$f (backup: $_backup)"
            else
                say "keeping existing labwc/$f (use --refresh-config to update)"
            fi
        else
            run cp "$PROJECT_DIR/config/labwc/$f" "$XDG_CONFIG_HOME/labwc/$f"
        fi
    done
    run chmod +x "$XDG_CONFIG_HOME/labwc/autostart"

    if [ -d "$PROJECT_DIR/config/labwc/themes/canopy" ]; then
        run mkdir -p "$XDG_DATA_HOME/themes"
        run rm -rf "$XDG_DATA_HOME/themes/canopy"
        run cp -a "$PROJECT_DIR/config/labwc/themes/canopy" "$XDG_DATA_HOME/themes/canopy"
        # Older Canopy installs wrote the theme to ~/.themes. labwc reads that
        # location when the XDG data copy is missing, and a leftover copy keeps
        # the old, never-loaded button images alive, which is why decorations
        # could look unchanged after an upgrade.
        if [ -d "$HOME/.themes/canopy" ]; then
            run rm -rf "$HOME/.themes/canopy"
            run cp -a "$PROJECT_DIR/config/labwc/themes/canopy" "$HOME/.themes/canopy"
            say "refreshed the legacy theme copy in ~/.themes/canopy"
        fi
    fi
}

# The toolkit layer: GTK, Qt, default applications, icon and cursor theme.
seed_toolkits() {
    ICON_THEME="$(canopy_icon_theme)"
    CURSOR_THEME="$(canopy_cursor_theme)"

    for v in 3.0 4.0; do
        run mkdir -p "$XDG_CONFIG_HOME/gtk-$v"
        if [ -f "$XDG_CONFIG_HOME/gtk-$v/settings.ini" ] && [ "$REFRESH_CONFIG" -eq 0 ]; then
            say "keeping existing gtk-$v/settings.ini (use --refresh-config to update)"
        elif [ "$DRY_RUN" -eq 1 ]; then
            say "would write gtk-$v/settings.ini (icons: $ICON_THEME, cursor: $CURSOR_THEME)"
        else
            # Keep anything the user set that we do not own; only the icon and
            # cursor theme are Canopy's to choose.
            _existing="$XDG_CONFIG_HOME/gtk-$v/settings.ini"
            _base="$PROJECT_DIR/config/gtk-$v/settings.ini"
            if [ -f "$_existing" ] && [ "$REFRESH_CONFIG" -eq 1 ]; then
                sed -e "s/^gtk-icon-theme-name=.*/gtk-icon-theme-name=$ICON_THEME/" \
                    -e "s/^gtk-cursor-theme-name=.*/gtk-cursor-theme-name=$CURSOR_THEME/" \
                    "$_existing" > "$_existing.canopy-new"
                mv "$_existing.canopy-new" "$_existing"
            else
                sed -e "s/^gtk-icon-theme-name=.*/gtk-icon-theme-name=$ICON_THEME/" \
                    -e "s/^gtk-cursor-theme-name=.*/gtk-cursor-theme-name=$CURSOR_THEME/" \
                    "$_base" > "$_existing"
            fi
            say "icon theme -> $ICON_THEME (gtk-$v)"
        fi
    done

    run mkdir -p "$XDG_CONFIG_HOME/qt6ct"
    if [ -f "$PROJECT_DIR/config/qt6ct/qt6ct.conf" ] && [ "$DRY_RUN" -eq 0 ]; then
        sed "s/^icon_theme=.*/icon_theme=$ICON_THEME/" \
            "$PROJECT_DIR/config/qt6ct/qt6ct.conf" \
            > "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
    fi

    # Applications that draw their own decorations do not use the openbox
    # theme, so their headerbar is styled here. Without this the windows of
    # libadwaita/GTK apps keep the stock titlebar and the desktop looks like
    # two different systems.
    for v in 3.0 4.0; do
        if [ -f "$PROJECT_DIR/config/gtk-$v/gtk.css" ]; then
            run mkdir -p "$XDG_CONFIG_HOME/gtk-$v"
            if [ -f "$XDG_CONFIG_HOME/gtk-$v/gtk.css" ] && [ "$REFRESH_CONFIG" -eq 0 ]; then
                say "keeping existing gtk-$v/gtk.css (use --refresh-config to update)"
            else
                run cp -f "$PROJECT_DIR/config/gtk-$v/gtk.css" "$XDG_CONFIG_HOME/gtk-$v/gtk.css"
                say "headerbar style -> gtk-$v/gtk.css"
            fi
        fi
    done

    if [ -f "$XDG_CONFIG_HOME/mimeapps.list" ]; then
        say "keeping existing mimeapps.list"
    else
        run cp "$PROJECT_DIR/config/mimeapps.list" "$XDG_CONFIG_HOME/mimeapps.list"
    fi

    # Steam launches games by URL (steam://rungameid/<id>), and with no handler registered the
    # request went nowhere: clicking a Steam game did nothing. Register the scheme for this
    # session even when the user already has a mimeapps.list, and never overwrite their choices.
    if command -v steam >/dev/null 2>&1 && [ -f "$XDG_CONFIG_HOME/mimeapps.list" ]; then
        if grep -q '^x-scheme-handler/steam=' "$XDG_CONFIG_HOME/mimeapps.list"; then
            say "steam:// handler already registered"
        elif [ "$DRY_RUN" -eq 0 ]; then
            printf 'x-scheme-handler/steam=steam.desktop\nx-scheme-handler/steamlink=steam.desktop\n' \
                >>"$XDG_CONFIG_HOME/mimeapps.list"
            say "registered the steam:// handler (Steam games can now launch)"
        else
            say "would register the steam:// handler"
        fi
    fi
}

seed_assets() {
    # Canopy ships its own typefaces so the desktop looks the same everywhere:
    # Space Grotesk (display), Inter (body), JetBrains Mono (numerals). The icon
    # font stays in the asset bundle - installing it as a text font would make
    # it selectable in every application's font picker.
    if [ -d "$PROJECT_DIR/assets/fonts" ]; then
        run mkdir -p "$XDG_DATA_HOME/fonts/canopy"
        for f in "$PROJECT_DIR"/assets/fonts/*.ttf; do
            case "$f" in
                *canopy-tabler.ttf) continue ;;
            esac
            run cp -f "$f" "$XDG_DATA_HOME/fonts/canopy/"
        done
        if [ "$DRY_RUN" -eq 0 ] && command -v fc-cache >/dev/null 2>&1; then
            fc-cache -f "$XDG_DATA_HOME/fonts/canopy" >/dev/null 2>&1 || true
        fi
    fi

    if [ -d "$PROJECT_DIR/assets/wallpapers" ]; then
        run mkdir -p "$XDG_DATA_HOME/backgrounds"
        for w in "$PROJECT_DIR"/assets/wallpapers/*.png; do
            [ -f "$w" ] || continue
            run cp -n "$w" "$XDG_DATA_HOME/backgrounds/"
        done
    fi
    if [ -f "$PROJECT_DIR/assets/canopy-wallpaper.png" ]; then
        run mkdir -p "$XDG_DATA_HOME/backgrounds"
        run cp -n "$PROJECT_DIR/assets/canopy-wallpaper.png" \
            "$XDG_DATA_HOME/backgrounds/canopy-wallpaper.png"
    fi
    if [ -f "$PROJECT_DIR/assets/canopy-mark.svg" ]; then
        run mkdir -p "$XDG_DATA_HOME/icons/hicolor/scalable/apps"
        run cp -f "$PROJECT_DIR/assets/canopy-mark.svg" \
            "$XDG_DATA_HOME/icons/hicolor/scalable/apps/canopy-mark.svg"
    fi
    # One helper for the main icon, shared with the package installers: the bitmap in
    # the sized directories, and the scalable entry made from that same artwork. A
    # stale canopy.svg wins over any bitmap a theme can choose, and copying the PNG
    # into scalable/apps - which this used to do - is the other half of that bug.
    if [ "$DRY_RUN" -eq 0 ]; then
        run sh "$PROJECT_DIR/scripts/install-icon.sh" user || true
    fi
    # The launcher widget points at the PNG mark; the vector stays for the menu
    # entry and window icons.
    if [ "$DRY_RUN" -eq 0 ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -q -t "$XDG_DATA_HOME/icons/hicolor" 2>/dev/null || true
    fi
    # A system install also seeds the desktop-wide defaults used by accounts
    # that have never logged into Canopy before.
    if [ "$is_system" -eq 1 ] && [ "$DRY_RUN" -eq 0 ]; then
        for f in mimeapps.list; do
            [ -f "$PROJECT_DIR/config/$f" ] && [ ! -f "/etc/xdg/$f" ] \
                && install -Dm644 "$PROJECT_DIR/config/$f" "/etc/xdg/$f"
        done
        for v in 3.0 4.0; do
            [ -f "/etc/xdg/gtk-$v/settings.ini" ] || \
                install -Dm644 "$PROJECT_DIR/config/gtk-$v/settings.ini" "/etc/xdg/gtk-$v/settings.ini"
        done
    fi
    if [ "$DRY_RUN" -eq 0 ] && command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$XDG_DATA_HOME/applications" 2>/dev/null || true
    fi
}

# ---------------------------------------------------------------- mangowc ----
# MangoWC is Canopy's second, beta compositor: a tiling dwl derivative. It is
# installed *next to* labwc - its own session entry, its own config, its own
# package - so testing it can never change or break the default session.
install_mangowc() {
    [ "$WITH_MANGOWC" -eq 1 ] || return 0

    # Files first. They need no root and must land even when the package cannot
    # be installed (not packaged for this distribution, no sudo password, no
    # network) - otherwise --with-mangowc looks like it did nothing.
    if [ "$is_system" -eq 1 ]; then
        run install -Dm644 "$PROJECT_DIR/config/canopy-session-mangowc.desktop" \
            "/usr/local/share/wayland-sessions/$SESSION_ID-mangowc.desktop"
        run install -Dm644 "$PROJECT_DIR/config/mangowc/config.conf" \
            /usr/local/share/$DATA_NAME/mangowc/config.conf
    else
        run mkdir -p "$XDG_DATA_HOME/wayland-sessions" "$XDG_DATA_HOME/$DATA_NAME/mangowc"
        run install -m644 "$PROJECT_DIR/config/canopy-session-mangowc.desktop" \
            "$XDG_DATA_HOME/wayland-sessions/$SESSION_ID-mangowc.desktop"
        run cp -f "$PROJECT_DIR/config/mangowc/config.conf" \
            "$XDG_DATA_HOME/$DATA_NAME/mangowc/config.conf"
    fi

    # The config MangoWC itself reads, seeded once and never overwritten.
    _mango_cfg="$XDG_CONFIG_HOME/mango/config.conf"
    if [ -f "$_mango_cfg" ]; then
        say "mangowc: keeping existing $_mango_cfg"
    else
        run mkdir -p "$XDG_CONFIG_HOME/mango"
        run cp "$PROJECT_DIR/config/mangowc/config.conf" "$_mango_cfg"
        say "mangowc: wrote $_mango_cfg"
    fi

    say "mangowc: session entry installed (Canopy (MangoWC, beta) at login)"

    # Package last, and never fatal: a missing package must not abort the rest
    # of the install or leave the session entry half-registered.
    if command -v mangowc >/dev/null 2>&1; then
        say "mangowc: mangowc already installed"
        return 0
    fi

    _pkgs="$(canopy_pkgs mangowc)"
    if [ -z "$_pkgs" ]; then
        say "mangowc: no package for $(canopy_family); build it from https://github.com/mangowm/mango"
        say "         the session entry and config are installed and will work once it is on PATH"
        return 0
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        say "mangowc: would install $_pkgs"
        return 0
    fi

    _sudo=""
    if [ "$is_system" -eq 0 ]; then
        if ! command -v sudo >/dev/null 2>&1; then
            say "mangowc: run 'pacman -S $_pkgs' (or your package manager) to finish the beta session"
            return 0
        fi
        # Only install the package when sudo would not have to ask for a
        # password: an installer must never leave a session half-done because a
        # prompt nobody can answer appeared halfway through.
        if ! sudo -n true 2>/dev/null; then
            say "mangowc: the session and config are installed; to add the compositor run:"
            say "         sudo $(canopy_install_cmd) $_pkgs"
            return 0
        fi
        _sudo="sudo"
    fi

    say "mangowc: installing $_pkgs"
    if ! case "$(canopy_family)" in
        arch)   $_sudo pacman -S --needed --noconfirm $_pkgs ;;
        fedora) $_sudo dnf install -y --skip-unavailable $_pkgs ;;
        debian) $_sudo apt-get update && $_sudo apt-get install -y $_pkgs ;;
        suse)   $_sudo zypper install -y $_pkgs ;;
    esac; then
        say "mangowc: installing $_pkgs failed; the session is installed but needs the compositor"
    fi
}

# ---------------------------------------------------------------- greeter ----
# The login screen is Canopy Greeter (the vendored fork in greeter/). It needs
# greetd and its own compositor, so it is opt-in per install and never replaces
# a display manager silently.
install_greeter() {
    [ "$WITH_GREETER" -eq 1 ] || return 0

    GREETER_BUILD="${CANOPY_GREETER_BUILD:-$PROJECT_DIR/greeter/build}"
    [ -x "$GREETER_BUILD/canopy-greeter" ] || {
        say "greeter: $GREETER_BUILD/canopy-greeter is missing; build it with:"
        say "  meson setup greeter/build --buildtype=release && meson compile -C greeter/build"
        return 0
    }

    if [ "$is_system" -eq 1 ]; then
        for b in canopy-greeter canopy-greeter-compositor canopy-greeter-apply-appearance; do
            run install -Dm755 "$GREETER_BUILD/$b" "/usr/local/bin/$b"
        done
        run install -Dm755 "$PROJECT_DIR/greeter/scripts/canopy-greeter-session" \
            /usr/local/bin/canopy-greeter-session
        run mkdir -p /usr/local/share/$DATA_NAME-greeter
        run cp -a "$PROJECT_DIR/greeter/assets" /usr/local/share/$DATA_NAME-greeter/assets

        if [ -d /etc/greetd ]; then
            if [ -f /etc/greetd/config.toml ]; then
                say "greeter: /etc/greetd/config.toml exists; leaving it alone"
                say "         point its [default_session] command at /usr/local/bin/canopy-greeter-session"
            else
                run install -Dm644 "$PROJECT_DIR/config/greetd-config.toml" /etc/greetd/config.toml
                say "greeter: configured /etc/greetd/config.toml"
            fi
        else
            say "greeter: greetd is not installed; install it and point it at canopy-greeter-session"
        fi
    else
        say "greeter: a login screen must be installed system-wide; run 'sudo sh scripts/install.sh --with-greeter'"
    fi
}

seed_icon_theme() {
    # The session advertises XDG_CURRENT_DESKTOP=Canopy, so libsfdo looks for an
    # icon theme literally named "canopy". Without a theme by that name Labwc
    # logs "Failed to initialize icon loader" and every window icon is blank.
    #
    # The alias is a *symlink* to the real theme, not a stub with its own
    # index.theme: a stub that declares a directory shadows that theme for
    # lookups, so applications whose icons live in an inherited theme (Apollo's
    # `apollo` icon sits in hicolor, Kora only ships `apollo-studio`) render
    # blank. A symlink resolves every lookup through the real theme, inherits
    # included, and costs no generated file to keep in sync.
    _parent="$(canopy_icon_theme)"
    _parent_dir=""
    for _dir in "$XDG_DATA_HOME/icons" /usr/local/share/icons /usr/share/icons; do
        if [ -d "$_dir/$_parent" ]; then
            _parent_dir="$_dir/$_parent"
            break
        fi
    done

    for _dir in "$XDG_DATA_HOME/icons" /usr/local/share/icons /usr/share/icons; do
        [ -w "$_dir" ] || [ "$is_system" -eq 1 ] || continue
        _target="$_dir/canopy"
        if [ -n "$_parent_dir" ]; then
            if [ "$DRY_RUN" -eq 0 ]; then
                # Replace a stub written by an older Canopy, but never a real
                # theme directory the user put there themselves.
                if [ -d "$_target" ] && [ ! -L "$_target" ] \
                   && grep -qx 'Name=Canopy' "$_target/index.theme" 2>/dev/null; then
                    rm -rf "$_target"
                fi
                [ -e "$_target" ] || ln -s "$_parent_dir" "$_target"
            fi
            say "icon theme -> $_target (symlink to $_parent)"
            return 0
        fi
        # No real theme to point at: fall back to a valid stub, which at least
        # keeps libsfdo's loader working.
        run mkdir -p "$_target/scalable/apps"
        if [ "$DRY_RUN" -eq 0 ]; then
            cat > "$_target/index.theme" <<EOF
[Icon Theme]
Name=Canopy
Comment=Canopy desktop icon theme (inherits the installed theme)
Inherits=$_parent
Directories=scalable/apps

[scalable/apps]
Size=64
MinSize=8
MaxSize=512
Type=Scalable
EOF
        fi
        say "icon theme -> $_target (stub inheriting $_parent)"
        return 0
    done
    return 0
}

# A malformed index.theme breaks libsfdo for *every* theme that inherits it, and
# hicolor is inherited by nearly everything. The common breakage is a wrapped
# `Directories=` value (the list ends up on the next line, which libsfdo rejects
# with "Invalid key character"), leaving the whole icon loader dead.
repair_icon_theme_index() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    for _f in "$XDG_DATA_HOME/icons/hicolor/index.theme" \
              /usr/local/share/icons/hicolor/index.theme; do
        [ -f "$_f" ] || continue
        _tmp="$_f.canopy-tmp"
        if awk '
            /^[[:space:]]*Directories=[[:space:]]*$/ {
                if ((getline nxt) > 0) {
                    if (nxt ~ /^[0-9]+x[0-9]+\//) { print "Directories=" nxt; fixed = 1; next }
                    print; print nxt; next
                }
            }
            { print }
            END { exit fixed ? 0 : 1 }
        ' "$_f" > "$_tmp"; then
            cp "$_f" "$_f.bak-$(date +%Y%m%d-%H%M%S)"
            mv "$_tmp" "$_f"
            say "repaired malformed $_f (Directories value was wrapped onto its own line)"
        else
            rm -f "$_tmp"
        fi
    done

    # A user-level hicolor theme shadows the system one, so every directory its
    # index forgets is invisible to every application. Complete the index from
    # the system theme: that is what makes tray icons in status/ resolve.
    if command -v python3 >/dev/null 2>&1; then
        python3 "$PROJECT_DIR/scripts/repair-icon-index.py" || \
            say "warning: could not complete the hicolor index"
    fi
}

# ---------------------------------------------------------------- helpers ----
install_helpers() {
    run mkdir -p "$HOME/.local/bin"
    # The session launcher is already installed under its product name by
    # install_session; this loop is for the helpers that only exist per user.
    for helper in canopy-screenshot canopy-autostart canopy-update; do
        [ -f "$PROJECT_DIR/scripts/$helper" ] || continue
        # canopy-update lives in /usr/local/bin for image installs; symlinking a
        # copy into ~/.local/bin is what lets the timer and the menu entry call
        # it without depending on PATH order.
        run install -m755 "$PROJECT_DIR/scripts/$helper" "$HOME/.local/bin/$helper"
    done

    # Daily update check (systemd user timer), plus a launcher entry so the
    # check is discoverable from the application menu.
    if [ -d "$PROJECT_DIR/config/systemd/user" ] && \
       [ "${XDG_DATA_HOME:-$HOME/.local/share}/systemd/user" != "/" ]; then
        run mkdir -p "$XDG_CONFIG_HOME/systemd/user"
        for u in canopy-update.service canopy-update.timer; do
            run cp -f "$PROJECT_DIR/config/systemd/user/$u" "$XDG_CONFIG_HOME/systemd/user/$u"
        done
        # Copying a timer without enabling it is how update checks silently
        # never run. As root there is no user session to load it into, so the
        # command is only attempted for a user install.
        if [ "$is_system" -eq 0 ] && command -v systemctl >/dev/null 2>&1; then
            systemctl --user daemon-reload >/dev/null 2>&1 || true
            systemctl --user enable --now canopy-update.timer >/dev/null 2>&1 \
                && say "update timer enabled (canopy-update.timer)" \
                || say "note: enable the update check with: systemctl --user enable --now canopy-update.timer"
        fi
    fi
    if [ -f "$PROJECT_DIR/assets/canopy-update.desktop" ]; then
        run mkdir -p "$XDG_DATA_HOME/applications"
        run cp -f "$PROJECT_DIR/assets/canopy-update.desktop" \
            "$XDG_DATA_HOME/applications/canopy-update.desktop"
    fi
    # The application launcher itself. verify_install() checks for it under
    # /usr/local/share/applications on a system install, but nothing ever put it
    # there: only canopy-update.desktop was installed, so the check could never
    # pass and every system install reported an incomplete desktop.
    for _app in "$PROJECT_DIR"/assets/dev.canopy.Canopy*.desktop; do
        [ -f "$_app" ] || continue
        if [ "$is_system" -eq 1 ]; then
            run install -Dm644 "$_app" "/usr/local/share/applications/$(basename "$_app")"
        else
            run mkdir -p "$XDG_DATA_HOME/applications"
            run cp -f "$_app" "$XDG_DATA_HOME/applications/$(basename "$_app")"
        fi
    done
    if [ "$DRY_RUN" -eq 0 ] && command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$XDG_DATA_HOME/applications" >/dev/null 2>&1 || true
    fi
    # Helper copies of the distribution knowledge, so `deps.sh` still works
    # after the release payload has been extracted to a temporary directory.
    #
    # canopy-host-deps is in this list because deps.sh runs it: without the copy,
    # an installed `deps.sh plan` printed "No such file or directory" and then
    # reported every host dependency as satisfied, because the checker that would
    # have found them was the missing file.
    run mkdir -p "$XDG_DATA_HOME/$DATA_NAME/scripts"
    for f in lib-distro.sh deps.sh canopy-host-deps build-release.sh uninstall.sh; do
        [ -f "$PROJECT_DIR/scripts/$f" ] || continue
        run cp -f "$PROJECT_DIR/scripts/$f" "$XDG_DATA_HOME/$DATA_NAME/scripts/$f"
    done
}

# ----------------------------------------------------------------- verify ----
# "Installed" should be checkable, not assumed. Every component the shell needs
# at runtime is listed here, so a half-install (missing icon theme, missing
# config seed, missing greeter assets) shows up here instead of as a blank
# panel or a stock palette later.
verify_install() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    _fail=0
    _check() {
        if [ -e "$2" ]; then
            say "  ok    $1"
        else
            say "  MISS  $1 ($2)"
            _fail=$((_fail + 1))
        fi
    }

    # A file existing is not a binary that runs. A missing libseat (or a
    # wlroots built against a different soname) leaves the compositor unable
    # to load, and the only symptom is a session that dies before it paints:
    # SDDM bounces back to the greeter and a terminal prints nothing useful.
    # Name the missing libraries here instead.
    _check_runs() {
        _bin="$1"
        _label="$2"
        if [ ! -x "$_bin" ]; then
            say "  MISS  $_label ($_bin)"
            _fail=$((_fail + 1))
            return
        fi
        _missing="$(ldd "$_bin" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
        if [ -n "$_missing" ]; then
            say "  BROKEN $_label - missing libraries: $_missing"
            _fail=$((_fail + 1))
            return
        fi
        # Never execute the compositor or the shell while somebody is using a
        # session. `canopywc --version` is harmless on its own, but the same
        # binary is what a session runs: a nested or seat-taking start from an
        # installer has talked people's desktops out from under them. Presence
        # plus a clean `ldd` is the whole check when a session is live.
        if [ -n "${WAYLAND_DISPLAY:-}" ] || pgrep -x canopywc >/dev/null 2>&1; then
            say "  ok    $_label present (not started: a session is live)"
            return
        fi
        if ! "$_bin" --version >/dev/null 2>&1 && ! "$_bin" -v >/dev/null 2>&1; then
            say "  BROKEN $_label - will not start"
            _fail=$((_fail + 1))
            return
        fi
        say "  ok    $_label starts"
    }

    say ""
    say "verifying the install:"
    if [ "$is_system" -eq 1 ]; then
        _check "shell binary" "/usr/local/bin/$SHELL_BIN"
        _check "runtime assets" /usr/local/share/$DATA_NAME/assets
        _check "session entry" "/usr/local/share/wayland-sessions/$SESSION_ID.desktop"
        _check "session launcher" "/usr/local/bin/$SESSION_BIN"
        _check "default config" /usr/local/share/$DATA_NAME/config.toml
        _check "desktop entry" /usr/local/share/applications/dev.canopy.Canopy.desktop
        _check "portal config" /usr/local/share/xdg-desktop-portal/canopy-portals.conf
        _check "window theme" /usr/share/themes/canopy
        _check "icon font" /usr/local/share/$DATA_NAME/assets/fonts/canopy-tabler.ttf
        _check "wallpaper" /usr/local/share/backgrounds/canopy-wallpaper.png
        [ "$PRODUCT" = "canopy" ] && _check "QML engine" /usr/local/bin/qs
        [ "$PRODUCT" = "canopy" ] && _check "Qt6 runtime" /usr/local/lib/qt6/qml/QtQuick
        [ "$WITH_GREETER" -eq 1 ] && _check "greeter" /usr/local/bin/canopy-greeter-session
        if [ "$WITH_MANGOWC" -eq 1 ]; then
            _check "mangowc session" "/usr/local/share/wayland-sessions/$SESSION_ID-mangowc.desktop"
            _check "mangowc config" /usr/local/share/$DATA_NAME/mangowc/config.conf
        fi
    else
        _check "shell binary" "$HOME/.local/bin/$SHELL_BIN"
        _check "runtime assets" "$XDG_DATA_HOME/$DATA_NAME/assets"
        _check "session launcher" "$HOME/.local/bin/$SESSION_BIN"
        _check "user config" "$XDG_CONFIG_HOME/canopy/config.toml"
        _check "compositor binary" "$HOME/.local/bin/canopywc"
        _check "compositor config" "$XDG_DATA_HOME/$DATA_NAME/compositor.toml"
        _check "icon theme alias" "$XDG_DATA_HOME/icons/canopy/index.theme"
        _check "theme" "$XDG_DATA_HOME/themes/canopy"
        _check "fonts" "$XDG_DATA_HOME/fonts/canopy/SpaceGrotesk-Regular.ttf"
        [ "$PRODUCT" = "canopy" ] && _check "QML engine" "$HOME/.local/bin/qs"
        [ "$PRODUCT" = "canopy" ] && _check "Qt6 runtime" "$HOME/.local/lib/qt6/qml/QtQuick"
    fi
    # The two binaries the session actually executes.
    if [ "$is_system" -eq 1 ]; then
        _check_runs /usr/local/bin/canopywc "compositor"
        _check_runs "/usr/local/bin/$SHELL_BIN" "shell"
    else
        _check_runs "$HOME/.local/bin/canopywc" "compositor"
        _check_runs "$HOME/.local/bin/$SHELL_BIN" "shell"
    fi

    # The session entry the display manager reads. A user install cannot provide
    # it: every display manager ignores $XDG_DATA_HOME/wayland-sessions.
    _dm_entry=""
    for _d in /usr/local/share/wayland-sessions /usr/share/wayland-sessions; do
        [ -f "$_d/$SESSION_ID.desktop" ] && _dm_entry="$_d/$SESSION_ID.desktop"
    done
    if [ -n "$_dm_entry" ]; then
        say "  ok    display-manager session ($_dm_entry)"
        # A session entry that exists is not a session entry that is listed.
        # SDDM resolves TryExec with QFileInfo(tryExec).isExecutable(), which is
        # relative to its working directory and NOT a PATH lookup - so a bare
        # `TryExec=canopy-session` looks for /canopy-session, fails, and the entry
        # is dropped from the login screen without a word. That is exactly how
        # Canopy installed cleanly and then never appeared in the session list.
        _tryexec="$(sed -n 's/^TryExec=//p' "$_dm_entry" | head -n 1)"
        case "$_tryexec" in
            /*)
                if [ -x "$_tryexec" ]; then
                    say "  ok    session TryExec resolves ($_tryexec)"
                else
                    say "  BROKEN session TryExec ($_tryexec) - the login screen will not list Canopy"
                    _fail=$((_fail + 1))
                fi ;;
            "")
                say "  ok    session has no TryExec" ;;
            *)
                say "  BROKEN session TryExec is not an absolute path ($_tryexec)"
                say "         SDDM resolves it against its working directory, not PATH,"
                say "         so the entry is dropped from the login screen."
                _fail=$((_fail + 1)) ;;
        esac
    else
        say "  WARN  no display-manager session entry"
        say "        Canopy starts from a terminal, but no login screen will list it."
        say "        Fix: sudo sh scripts/install.sh   (system install)"
    fi

    if [ "$_fail" -gt 0 ]; then
        say ""
        say "  $_fail check(s) failed."
        if [ -n "${_missing:-}" ]; then
            say "  Missing shared libraries mean the session cannot start."
            say "  Install the runtime packages for $(canopy_distro_name):"
            canopy_install_hint | sed 's/^/    /'
            say "    (libseat comes from seatd on Arch/Fedora; Debian and openSUSE ship libseat1)"
        fi
        return 1
    fi
    say "  all components present and the binaries start"
    return 0
}

install_binary
install_compositor
install_session
install_helpers
install_greeter
install_mangowc
seed_config
seed_labwc
seed_toolkits
seed_assets
seed_icon_theme
repair_icon_theme_index
ensure_dependencies || _deps_failed=1
if [ "${_deps_failed:-0}" -eq 1 ]; then
    say ""
    say "Canopy $VERSION is installed, but its runtime dependencies could not be"
    say "installed automatically. Install them by hand and re-run this installer:"
    canopy_install_hint runtime | sed 's/^/  /'
    exit 1
fi
if ! verify_install; then
    say ""
    say "Canopy $VERSION is installed but incomplete: the session will not start."
    say "Install the packages listed above and re-run this installer."
    exit 1
fi

say ""
if [ "$is_system" -eq 1 ]; then
    say "Canopy $VERSION installed system-wide."
    say "Log out and choose \"Canopy\" in the display manager, or run: $SESSION_BIN"
else
    say "Canopy $VERSION installed for $(id -un)."
    say "Start it:  $SESSION_BIN"
    say "Nested:    $SESSION_BIN --nested   (inside a running Wayland session)"
    if [ -x "/usr/local/bin/$SHELL_BIN" ] && [ -x "$HOME/.local/bin/$SHELL_BIN" ] \
       && [ "/usr/local/bin/$SHELL_BIN" -nt "$HOME/.local/bin/$SHELL_BIN" ]; then
        say "note: /usr/local/bin/$SHELL_BIN shadows ~/.local/bin on PATH; run 'sudo sh scripts/install.sh' to refresh it"
    fi
fi