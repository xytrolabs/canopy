#!/bin/sh
# build-package.sh - build Canopy as a pacman package, and optionally publish it
# to the [willow] repository the website serves.
#
#   sh scripts/build-package.sh                 # build only
#   sh scripts/build-package.sh --publish       # build, then repo-add
#   CANOPY_PKGREL=2 sh scripts/build-package.sh # rebuild for a packaging fix
#
# The package is built from this checkout against the system's libraries, which
# is the difference between this and scripts/build-release.sh: the release is a
# self-contained payload for machines that have nothing installed, the package is
# for machines that use their distribution's libraries.
set -eu

PROJECT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
REPO_DIR="${CANOPY_REPO_DIR:-/run/media/raf/Z/xytro-repos/Willow/Breeze/packages/x86_64}"
PUBLISH=0
for arg in "$@"; do
    case "$arg" in
        --publish) PUBLISH=1 ;;
        -h|--help)
            sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
    esac
done

say() { printf '%s\n' "$*"; }

# pkgver must come from VERSION, never from whatever is in the PKGBUILD by hand:
# pacman upgrades by comparing it, so a stale value means the package silently
# never updates.
VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION" 2>/dev/null || date -u +%Y.%m.%d)"
VERSION="${VERSION#v}"

PKGREL="${CANOPY_PKGREL:-1}"
WORK="${CANOPY_PKG_WORK:-$PROJECT_DIR/build-pkg}"

say ">> Canopy $VERSION-$PKGREL"

# makepkg refuses to run as root, and building as root would bake root ownership
# and the wrong library paths into the package.
if [ "$(id -u)" -eq 0 ]; then
    say "error: run this as your user, not root; makepkg refuses to build as root" >&2
    exit 1
fi

for tool in makepkg meson ninja; do
    command -v "$tool" >/dev/null 2>&1 || {
        say "error: $tool is required" >&2
        exit 1
    }
done

rm -rf "$WORK"
mkdir -p "$WORK"
cp "$PROJECT_DIR/packaging/arch/PKGBUILD" "$WORK/PKGBUILD"

# Fill in the version rather than editing the file in place.
sed -i \
    -e "s/^pkgver=.*/pkgver=$VERSION/" \
    -e "s/^pkgrel=.*/pkgrel=$PKGREL/" \
    "$WORK/PKGBUILD"

say ">> building from $PROJECT_DIR"
say "   this compiles both projects and takes a few minutes"

if ! ( cd "$WORK" && CANOPY_SRC="$PROJECT_DIR" makepkg --force --cleanbuild --nodeps ) > "$WORK/build.log" 2>&1; then
    say "error: the build failed. Tail of $WORK/build.log:" >&2
    tail -30 "$WORK/build.log" >&2
    exit 1
fi

PKG="$(find "$WORK" -maxdepth 1 -name '*.pkg.tar.zst' | head -1)"
if [ -z "$PKG" ]; then
    say "error: makepkg reported success but produced no package" >&2
    exit 1
fi

say ""
say ">> built $(basename "$PKG") ($(du -h "$PKG" | cut -f1))"
say "   contents: $(bsdtar -tf "$PKG" | wc -l) files"

if [ "$PUBLISH" -eq 0 ]; then
    say ""
    say "   install it with: sudo pacman -U '$PKG'"
    say "   publish it with: sh scripts/build-package.sh --publish"
    exit 0
fi

# Publishing. The repository is served through a CDN that caches package file
# names, so a rebuilt package under the same name would be fetched stale and fail
# the checksum. Bump the release number instead, which changes the file name.
if [ ! -d "$REPO_DIR" ]; then
    say "error: no repository at $REPO_DIR (set CANOPY_REPO_DIR)" >&2
    exit 1
fi

DEST="$REPO_DIR/$(basename "$PKG")"
if [ -e "$DEST" ]; then
    say "error: $(basename "$PKG") is already published" >&2
    say "       bump the package release number: CANOPY_PKGREL=$((PKGREL + 1)) sh scripts/build-package.sh --publish" >&2
    exit 1
fi

cp "$PKG" "$DEST"
say ">> copied to $DEST"

# repo-add rewrites the database; it must run from inside the repository so the
# relative paths in the database stay correct.
(
    cd "$REPO_DIR"
    existing="$(ls -1 *.pkg.tar.zst 2>/dev/null || true)"
    rm -f willow.db willow.db.tar.gz willow.files willow.files.tar.gz
    # shellcheck disable=SC2086
    repo-add -n -R willow.db.tar.gz $existing
) > "$WORK/repo-add.log" 2>&1 || {
    say "error: repo-add failed; see $WORK/repo-add.log" >&2
    tail -20 "$WORK/repo-add.log" >&2
    exit 1
}

rm -f "$REPO_DIR"/willow.db "$REPO_DIR"/willow.files
say ">> repository database refreshed"

# The ISO build reads the same packages from a second location, and the two
# drifting apart is how an image ends up shipping an older desktop than the repo.
PKGREPO="${CANOPY_ISO_PKGREPO:-/run/media/raf/Z/Willow_Linux/pkgrepo/x86_64}"
if [ -d "$PKGREPO" ]; then
    cp "$DEST" "$PKGREPO/" 2>/dev/null && say ">> mirrored to $PKGREPO" || true
    cp "$REPO_DIR"/willow.db.tar.gz "$REPO_DIR"/willow.files.tar.gz "$PKGREPO/" 2>/dev/null || true
fi

say ""
say ">> published. Clients get it on their next \`pacman -Sy\`:"
say "     sudo pacman -S canopy"
