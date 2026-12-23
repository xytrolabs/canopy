#!/bin/sh
# test-install-containers.sh — run the shipped installer on each base distribution.
#
#   sh scripts/test-install-containers.sh [payload.run] [outdir]
#
# "Does Canopy install" is a question about a *distribution*, not about the machine it
# was built on. This runs the real .run in a container per family - Debian, Fedora,
# Arch, Gentoo - does a user install into a throwaway HOME, and records what the
# installer said, what landed on disk, and whether the binaries can load at all.
#
# It cannot start a session: no seat, no DRM, no display manager. What it can prove is
# everything up to the point where the compositor opens a GPU, which is where the
# interesting failures live (a C library floor, a missing runtime library, a package
# name the distribution spells differently).
#
# Containers are pulled fresh each run; nothing is installed on the host.
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION")"
RUN="${1:-$PROJECT_DIR/dist/canopy-$VERSION.run}"
OUT="${2:-/tmp/canopy-matrix}"

[ -f "$RUN" ] || { echo "no payload at $RUN" >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "docker is required" >&2; exit 1; }

mkdir -p "$OUT"
rm -f "$OUT"/*.log

IMAGES="debian:12 debian:13 fedora:42 archlinux:latest gentoo/stage3:latest"

for image in $IMAGES; do
    name="$(printf '%s' "$image" | tr '/:' '__')"
    log="$OUT/$name.log"
    printf '>> %s\n' "$image"
    docker run --rm \
        -v "$RUN:/payload.run:ro" \
        -v "$OUT:/out" \
        "$image" sh -c '
        set -u
        export HOME=/root
        echo "== image: '"$image"'"
        echo "-- libc: $( (getconf GNU_LIBC_VERSION || ldd --version | head -1) 2>/dev/null | head -1)"

        # A minimal container has no curl/wget; the installer must not need them.
        echo "-- tools: tar=$(command -v tar >/dev/null && echo y || echo n) gzip=$(command -v gzip >/dev/null && echo y || echo n) python3=$(command -v python3 >/dev/null && echo y || echo n) sudo=$(command -v sudo >/dev/null && echo y || echo n)"

        echo "-- install:"
        sh /payload.run > /tmp/install.log 2>&1
        rc=$?
        sed "s/^/   /" /tmp/install.log
        echo "-- install exit: $rc"

        # Which install did it choose? Running as root gives a system install under
        # /usr/local, which is the path that also registers the session entry.
        root="$(sed -n "s/^>> installing to //p" /tmp/install.log | head -1)"
        [ -n "$root" ] || root="$HOME/.local/share/canopy/shade-runtime"
        if [ "$(id -u)" -eq 0 ]; then bindir=/usr/local/bin; sessdir=/usr/local/share/wayland-sessions
        else bindir="$HOME/.local/bin"; sessdir="$HOME/.local/share/wayland-sessions"; fi
        echo "-- tree: $([ -d "$root" ] && echo present || echo absent)"
        for f in bin/canopywc bin/qs bin/canopy-runtime bin/canopy-session scripts/canopy-update scripts/canopy-screenshot share/canopy/VERSION share/canopy/compositor.toml share/canopy/licenses/LICENSE share/xdg-desktop-portal/canopy-portals.conf; do
            [ -e "$root/$f" ] && echo "   ok   $f" || echo "   MISS $f"
        done
        echo "-- PATH links: $(ls -1 "$bindir" 2>/dev/null | tr "\n" " ")"

        if [ -x "$root/bin/canopy-runtime" ]; then
            echo "-- runtime version: $(HOME=$HOME "$root/bin/canopy-runtime" version 2>&1 | head -1)"
            echo "-- update check: $(HOME=$HOME sh "$root/scripts/canopy-update" check 2>&1 | head -3 | tr "\n" " ")"
        fi

        # The loader is the honest test of "can this desktop start here".
        if [ -x "$root/bin/canopywc" ]; then
            missing=$(LD_LIBRARY_PATH="$root/lib" ldd "$root/bin/canopywc" 2>&1 | grep -E "not found" | head -4)
            if [ -n "$missing" ]; then
                echo "-- canopywc loader problems:"
                printf "%s\n" "$missing" | sed "s/^/   /"
            else
                echo "-- canopywc: all libraries resolve"
            fi
        fi
        if [ -x "$root/bin/qs" ]; then
            missing=$(LD_LIBRARY_PATH="$root/lib" ldd "$root/bin/qs" 2>&1 | grep -E "not found" | head -4)
            [ -n "$missing" ] && { echo "-- qs loader problems:"; printf "%s\n" "$missing" | sed "s/^/   /"; }
        fi

        echo "-- session entry: $(ls -1 "$sessdir" 2>/dev/null | tr "\n" " ")"
        echo "-- icons: $(ls -1 "$HOME/.local/share/icons/hicolor"/*/apps /usr/local/share/icons/hicolor/*/apps 2>/dev/null | head -3 | tr "\n" " ")"
        ' > "$log" 2>&1 || echo "   container exited non-zero (see $log)"
done

printf '\n== summary\n'
for image in $IMAGES; do
    name="$(printf '%s' "$image" | tr '/:' '__')"
    log="$OUT/$name.log"
    [ -f "$log" ] || continue
    libc="$(sed -n 's/^-- libc: //p' "$log" | head -1)"
    rc="$(sed -n 's/^-- install exit: //p' "$log" | head -1)"
    tree="$(sed -n 's/^-- tree: //p' "$log" | head -1)"
    printf '%-22s libc=%-28s install=%-3s tree=%s\n' "$image" "${libc:-?}" "${rc:-?}" "${tree:-?}"
done
