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
    # `local` because this recurses: without it the nested call would overwrite the
    # caller's loop variables and the next entry would be linked into the wrong
    # directory. dash, bash and busybox ash all implement it.
    local _lt_src="$1" _lt_dest="$2" _lt_entry _lt_target
    [ -d "$_lt_src" ] || return 0
    mkdir -p "$_lt_dest"
    for _lt_entry in "$_lt_src"/*; do
        [ -e "$_lt_entry" ] || continue
        _lt_target="$_lt_dest/$(basename "$_lt_entry")"
        # A link left behind by an earlier version points into a directory that has
        # since been removed. `ln -sfn` would not replace it (for a directory it
        # creates the link *inside* the target), so a stale entry from a previous
        # naming scheme would shadow this one forever - and a session reading it
        # finds no config at all. Drop dead links only; live ones are replaced below
        # as usual.
        if [ -L "$_lt_target" ] && [ ! -e "$_lt_target" ]; then
            rm -f "$_lt_target"
        fi
        # A real directory already sitting at the target - left by a .run install of
        # the same product, by a sibling package, or by a distribution package - is
        # the other way `ln -sfn` nests instead of linking: it would create
        # <target>/<name> and leave the expected path missing, which is exactly an
        # installed shell with no QML tree and an empty /etc/xdg/canopy. Merge into
        # the directory one entry at a time so both layouts keep working.
        if [ -d "$_lt_entry" ] && [ -d "$_lt_target" ] && [ ! -L "$_lt_target" ]; then
            link_tree "$_lt_entry" "$_lt_target"
            continue
        fi
        ln -sfn "$_lt_entry" "$_lt_target"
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

# The package's own dependency declaration, and the only place it can be honoured.
#
# xpkg's `deps` field cannot carry this: verified in the client (install_one), it
# names other xpkg packages and an unresolvable name aborts the install - so
# "quickshell" there would break the package instead of declaring anything. xpkg
# does check shared libraries (ldd over the payload, resolved through pacman -F),
# but the programs the shell spawns - qs, grim, nmcli, the portals - are not linked
# and are invisible to that scan. They are listed in lib-distro.sh, shipped beside
# the checker below, and this is the point where an installed machine can see them.
#
# Not fatal on purpose: the hook's exit status is only a warning to the client, and
# a missing screenshot tool should not make a working install look broken.
for _dep_check in "$ROOT"/share/*/host-deps/canopy-host-deps; do
    [ -f "$_dep_check" ] || continue
    sh "$_dep_check" --quiet || true
done

exit 0
