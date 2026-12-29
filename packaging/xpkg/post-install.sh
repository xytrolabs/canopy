#!/bin/sh
# Runs inside the installed package root, as root, after `current` is switched.
#
# Links what the desktop needs at fixed absolute paths, pointing at `current`, so
# one rollback moves every path at once. Every link is created with `ln -sfn`
# against an absolute target inside the package, never by copying: the package may
# be swapped underneath while a session is running.
set -eu
ROOT="$(pwd)"
BINDIR="/usr/local/bin"

# Can this base load these binaries at all?
#
# The package is prebuilt, so it only runs on a C library at least as new as the one
# it was linked against. The .run installer checks this before writing anything; the
# xpkg had no copy of the number, so a package installed on an older base linked
# every path and then failed at session start with the loader's message going to a
# stderr nobody reads.
_floor_file="$ROOT/share/canopy/host-deps/glibc-requirement"
if [ -f "$_floor_file" ] && [ "${CANOPY_SKIP_GLIBC_CHECK:-0}" != "1" ]; then
    _floor="$(tr -d ' \t\r\n' < "$_floor_file" 2>/dev/null || true)"
    _host="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $NF}' || true)"
    [ -n "$_host" ] || _host="$(ldd --version 2>/dev/null | head -1 | awk '{print $NF}' | tr -d ')' || true)"
    case "$_host" in
        [0-9]*) ;;
        *) _host="" ;;
    esac
    if [ -n "$_floor" ] && [ -n "$_host" ]; then
        _oldest="$(printf '%s\n%s\n' "$_floor" "$_host" | sort -V | head -1)"
        if [ "$_oldest" != "$_floor" ]; then
            printf 'canopy: this package needs glibc %s; this system has %s\n' "$_floor" "$_host" >&2
            printf '  The package is prebuilt and was linked against a newer C library than\n' >&2
            printf '  this base provides, so the compositor cannot be started.\n' >&2
            printf '  Install a build made for this base, or set CANOPY_SKIP_GLIBC_CHECK=1.\n' >&2
            exit 1
        fi
    fi
fi

mkdir -p "$BINDIR"

# /usr/local/bin precedes /usr/bin in the default PATH, so these win without
# overwriting anything a distribution owns.
for exe in "$ROOT"/bin/*; do
    [ -f "$exe" ] && [ -x "$exe" ] || continue
    ln -sfn "$exe" "$BINDIR/$(basename "$exe")"
done

# A version unpacks into its own directory, so linking the trees entry by entry
# through `current` keeps one set of paths on disk while the target moves
# atomically. Linking the directory itself would pin the old version.
link_tree() {
    src="$1"; dest="$2"
    [ -d "$src" ] || return 0
    mkdir -p "$dest"
    for d in "$src"/*; do
        [ -e "$d" ] || continue
        ln -sfn "$d" "$dest/$(basename "$d")"
    done
}

link_tree "$ROOT/share" /usr/local/share

if [ -d "$ROOT/etc/xdg" ]; then
    link_tree "$ROOT/etc/xdg" /etc/xdg
fi

# The bundled libraries live in lib/, and the binaries find them by themselves:
# their RUNPATH is $ORIGIN/../lib, and $ORIGIN is the resolved path of the
# executable, so a /usr/local/bin/canopy -> <pkg>/bin/canopy symlink still resolves
# to <pkg>/lib.
#
# The links below are the belt to that braces, for anything that loads a bundled
# library without going through the shell binary.
#
# ONLY regular files and symlinks are linked. `ln -sfn <dir> /usr/lib/<name>` does
# not replace an existing directory, it creates the link INSIDE it, so a
# subdirectory in lib/ would end up somewhere unexpected. Skipping directories
# avoids that entirely; nothing depends on it because the RUNPATH already points
# at lib/.
if [ -d "$ROOT/lib" ]; then
    mkdir -p /usr/lib
    for d in "$ROOT"/lib/*; do
        [ -e "$d" ] || continue
        [ -d "$d" ] && continue
        dest="/usr/lib/$(basename "$d")"
        # Never replace a library the base already provides.
        #
        # On the machine a payload is built on, these links point at the same
        # versions the base ships, so nothing shows. On any other base `ln -sfn`
        # REPLACES the system's file with a path into this package - for every
        # process on the machine, not just ours - and `xpkg remove` then leaves
        # that name dangling where the base's library used to be.
        #
        # The binaries already find their libraries through RUNPATH=$ORIGIN/../lib,
        # so these links only matter for a bundled library the base does NOT have.
        # That is precisely the case that still gets a link.
        if [ -e "$dest" ] || [ -L "$dest" ]; then
            continue
        fi
        ln -sfn "$d" "$dest"
    done
fi

if command -v ldconfig >/dev/null 2>&1; then
    ldconfig 2>/dev/null || true
fi

# The greeter keeps its theme under /var/lib and reads that absolute path, so the
# link has to exist or the login screen comes up unstyled. Link the files, not the
# directory: /var/lib/<name> may need to stay writable by other things later.
if [ -d "$ROOT/var/lib" ]; then
    for d in "$ROOT"/var/lib/*; do
        [ -e "$d" ] || continue
        mkdir -p "/var/lib/$(basename "$d")"
        for f in "$d"/*; do
            [ -e "$f" ] || continue
            ln -sfn "$f" "/var/lib/$(basename "$d")/$(basename "$f")"
        done
    done
fi

# The update check runs in the user's own systemd instance, never the system one:
# it must be able to ask about updates without root, and a system unit running
# checkupdates as root is the partial-upgrade risk the design avoids.
if [ -d "$ROOT/lib/systemd/user" ]; then
    mkdir -p /usr/lib/systemd/user
    for f in "$ROOT"/lib/systemd/user/*; do
        [ -f "$f" ] || continue
        ln -sfn "$f" "/usr/lib/systemd/user/$(basename "$f")"
    done
    systemctl --user daemon-reload >/dev/null 2>&1 || true
fi

# Xwayland's socket directory. wlroots creates /tmp/.X11-unix without the sticky
# bit and then refuses to use it ("No display available in the first 33"), and a
# non-root session cannot chmod a directory root owns. The tmpfiles entry sets the
# mode before any session runs; run it now so the first login after install works.
if [ -d "$ROOT/lib/tmpfiles.d" ]; then
    mkdir -p /usr/lib/tmpfiles.d
    for f in "$ROOT"/lib/tmpfiles.d/*; do
        [ -f "$f" ] || continue
        ln -sfn "$f" "/usr/lib/tmpfiles.d/$(basename "$f")"
        if command -v systemd-tmpfiles >/dev/null 2>&1; then
            systemd-tmpfiles --create "$f" >/dev/null 2>&1 || true
        fi
    done
fi

# Refresh the desktop and icon caches so the launcher and the session list pick
# the package up without waiting for a rebuild of something else.
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t /usr/local/share/icons/hicolor >/dev/null 2>&1 || true
fi
if command -v fc-cache >/dev/null 2>&1; then
    fc-cache -f /usr/local/share/fonts/canopy >/dev/null 2>&1 || true
fi

# What this machine still needs from its own repositories, and whether the quickshell
# it has can run the shell at all. xpkg resolves shared libraries but cannot see a
# program that is spawned rather than linked, and it cannot see a quickshell that was
# built against a different Qt than the system now has - which loads part of the
# shell and stops, leaving a bar whose widgets do nothing. Asking here means the
# packaging tool's own output names it, instead of the user finding it later.
#
# The *required* set is installed, not just listed: xpkg's own `deps` field names other
# xpkg packages, so the distribution packages Canopy cannot run without - seatd for
# input, Mesa's drivers for the compositor's GL context - had no way to arrive. A
# fresh Arch install without them starts a desktop you cannot drive. Optional rows
# (portals, PipeWire, NetworkManager) are still only reported: they change what the
# desktop can do, not whether it works.
for checker in /usr/local/share/canopy/host-deps/canopy-host-deps \
               /usr/share/canopy/host-deps/canopy-host-deps
do
    [ -f "$checker" ] || continue

    _lib=""
    for _cand in /usr/local/share/canopy/host-deps/lib-distro.sh \
                 /usr/share/canopy/host-deps/lib-distro.sh
    do
        [ -f "$_cand" ] && { _lib="$_cand"; break; }
    done

    # `"packages"` in the JSON is the space-separated list of what is missing at the
    # requested level. Empty means there is nothing to install.
    _pkgs="$(CANOPY_LIB_DISTRO="$_lib" sh "$checker" --required --json 2>/dev/null |
             sed -n 's/.*"packages"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    if [ -n "$_lib" ]; then
        # ...plus the layer no program-name probe can see: Mesa's drivers, libdrm and
        # seatd. Without them the compositor starts and draws nothing.
        _rt="$(. "$_lib" >/dev/null 2>&1 && canopy_runtime_pkgs 2>/dev/null || true)"
        _pkgs="$_pkgs $_rt"
        _pkgs="$(printf '%s\n' $_pkgs | sort -u | tr '\n' ' ')"
    fi
    if [ -n "$(printf '%s' "$_pkgs" | tr -d ' ')" ] && [ -n "$_lib" ]; then
        _cmd="$(. "$_lib" >/dev/null 2>&1 && canopy_install_cmd 2>/dev/null || true)"
        if [ -n "$_cmd" ]; then
            printf '   installing required host packages: %s\n' "$_pkgs"
            # shellcheck disable=SC2086
            $_cmd $_pkgs || printf '   (some packages could not be installed; Canopy itself is installed)\n'
        fi
    fi

    CANOPY_LIB_DISTRO="$_lib" sh "$checker" || true
    break
done

exit 0
