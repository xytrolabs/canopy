#!/bin/sh
# build-xpkg.sh - package Canopy as a .xpkg for xpkg.xytro.site
#
#   sh scripts/build-xpkg.sh              # stage + pack into the local xpkg repo
#   sh scripts/build-xpkg.sh --index      # ... and re-sign the index
#   sh scripts/build-xpkg.sh --upload     # ... and push to the R2 bucket
#
# The payload is the release payload (scripts/build-release.sh), which is the one
# that carries its own libraries. That is the right choice here: xpkg installs
# into /opt and is not tied to a distribution's package database, so the target
# machine may have none of the libraries Canopy needs. The release build already
# refuses to bundle the GPU driver stack, which is what makes that safe -- a
# bundled libglvnd renders on the machine that built it and on nothing else.
set -eu

PROJECT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
REPO="${CANOPY_XPKG_REPO:-/run/media/raf/Z/xytro-repos/Willow/Breeze}"
PUBLISHER="${CANOPY_XPKG_PUBLISH:-/home/raf/Desktop/XytroLabs/tools/xytro-repo/xpkg-publish}"
STAGE="$PROJECT_DIR/build-xpkg"
DO_INDEX=0
DO_UPLOAD=0

for arg in "$@"; do
    case "$arg" in
        --index) DO_INDEX=1 ;;
        --upload) DO_INDEX=1; DO_UPLOAD=1 ;;
        -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

say() { printf '%s\n' "$*"; }

VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION")"
REL="$PROJECT_DIR/dist/stage"

# The signing key and the R2 credentials live in the XytroLabs .env. Sourcing it
# is how the key path reaches --key; the upload command reads the R2 values
# itself and hands them to rclone through its environment, so nothing is written
# to disk and nothing is passed on a command line.
XYTRO_ENV="${XYTRO_ENV:-/home/raf/Desktop/XytroLabs/.env}"
if [ -f "$XYTRO_ENV" ]; then
    set -a
    # shellcheck disable=SC1090
    . "$XYTRO_ENV"
    set +a
fi

for need in XPKG_SIGNING_KEY XPKG_PUBLIC_KEY; do
    eval "val=\${$need:-}"
    [ -n "$val" ] || { say "error: $need is not set (expected in $XYTRO_ENV)" >&2; exit 1; }
done

[ -x "$REL/bin/canopy" ] || {
    say "error: no release payload at $REL" >&2
    say "       run scripts/build-release.sh first" >&2
    exit 1
}
[ -x "$REL/compositor/canopywc" ] || {
    say "error: the payload has no compositor; a desktop without one will not start" >&2
    exit 1
}

say ">> staging Canopy $VERSION as an xpkg"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/lib" "$STAGE/share/canopy" \
         "$STAGE/etc/xdg/canopy" "$STAGE/var/lib" "$STAGE/lib/systemd/user"

# --- binaries -----------------------------------------------------------------
install -m755 "$REL/bin/canopy"          "$STAGE/bin/canopy"
install -m755 "$REL/compositor/canopywc" "$STAGE/bin/canopywc"
for s in canopy-session canopy-screenshot canopy-update; do
    [ -f "$REL/scripts/$s" ] && install -m755 "$REL/scripts/$s" "$STAGE/bin/$s"
done

# The greeter, when the payload carries one. It is part of the desktop: without it
# a machine logs in through whatever greeter the distribution happens to have,
# and the login screen stops matching the desktop behind it.
if [ -d "$REL/greeter" ]; then
    for g in "$REL"/greeter/build/*; do
        [ -f "$g" ] && [ -x "$g" ] && install -m755 "$g" "$STAGE/bin/$(basename "$g")"
    done
    if [ -d "$REL/greeter/scripts" ]; then
        for s in "$REL"/greeter/scripts/*; do
            [ -f "$s" ] && install -m755 "$s" "$STAGE/bin/$(basename "$s")"
        done
    fi
    if [ -d "$REL/greeter/assets" ]; then
        mkdir -p "$STAGE/share/canopy-greeter"
        cp -a "$REL/greeter/assets/." "$STAGE/share/canopy-greeter/assets/"
    fi
fi

# --- bundled libraries --------------------------------------------------------
# The release build has already refused to include the GPU stack, so whatever is
# here is safe to relocate.
if [ -d "$REL/lib" ]; then
    cp -a "$REL/lib/." "$STAGE/lib/"
fi

# --- assets, effects, toolkits ------------------------------------------------
cp -a "$REL/assets" "$STAGE/share/canopy/assets"
if [ -d "$REL/share/effects" ]; then
    cp -a "$REL/share/effects" "$STAGE/share/canopy/effects"
fi

# Toolkit and desktop-integration trees. These have to sit at share/ top level
# because the shell, fontconfig, the icon cache and the display manager all look
# there, not under share/canopy.
mkdir -p "$STAGE/share/applications" "$STAGE/share/icons/hicolor/scalable/apps" \
         "$STAGE/share/fonts" "$STAGE/share/wayland-sessions" \
         "$STAGE/share/xdg-desktop-portal" "$STAGE/share/backgrounds"
for f in "$REL"/assets/dev.canopy.Canopy*.desktop; do
    [ -f "$f" ] && install -m644 "$f" "$STAGE/share/applications/"
done
[ -f "$REL/assets/canopy.svg" ] && install -m644 "$REL/assets/canopy.svg" \
    "$STAGE/share/icons/hicolor/scalable/apps/canopy.svg"
[ -f "$REL/assets/canopy-mark.svg" ] && install -m644 "$REL/assets/canopy-mark.svg" \
    "$STAGE/share/icons/hicolor/scalable/apps/canopy-mark.svg"
if [ -d "$REL/assets/fonts" ]; then
    mkdir -p "$STAGE/share/fonts/canopy"
    for f in "$REL"/assets/fonts/*.ttf; do
        [ -f "$f" ] && install -m644 "$f" "$STAGE/share/fonts/canopy/"
    done
fi
for w in "$REL"/assets/wallpapers/*.png "$REL"/assets/canopy-wallpaper.png; do
    [ -f "$w" ] && install -m644 "$w" "$STAGE/share/backgrounds/"
done
[ -f "$REL/config/canopy-session.desktop" ] && install -m644 \
    "$REL/config/canopy-session.desktop" "$STAGE/share/wayland-sessions/canopy.desktop"
[ -f "$REL/config/xdg-desktop-portal/canopy-portals.conf" ] && install -m644 \
    "$REL/config/xdg-desktop-portal/canopy-portals.conf" "$STAGE/share/xdg-desktop-portal/"

# --- configuration ------------------------------------------------------------
install -m644 "$REL/config/canopy/config.toml" "$STAGE/etc/xdg/canopy/config.toml"
install -m644 "$REL/config/compositor.toml"    "$STAGE/etc/xdg/canopy/compositor.toml"
[ -f "$REL/config/mimeapps.list" ] && install -m644 "$REL/config/mimeapps.list" \
    "$STAGE/etc/xdg/mimeapps.list"

# --- systemd user unit --------------------------------------------------------
for u in "$REL"/config/systemd/user/*; do
    [ -f "$u" ] && install -m644 "$u" "$STAGE/lib/systemd/user/$(basename "$u")"
done

# --- install hook and manifest ------------------------------------------------
install -m755 "$PROJECT_DIR/packaging/xpkg/post-install.sh" "$STAGE/post-install.sh"

# deps is empty on purpose: xpkg deps name other xpkg packages, not distribution
# packages, and Canopy depends on no other xpkg. Its library needs are satisfied
# by the bundle in lib/.
cat > "$STAGE/xpkg.json" <<EOF
{
  "name": "canopy",
  "version": "$VERSION",
  "description": "Canopy desktop environment - native Wayland shell, Mahogany compositor, session and greeter",
  "deps": [],
  "post_install": "post-install.sh"
}
EOF

say "   binaries : $(ls -1 "$STAGE/bin" | tr '\n' ' ')"
say "   libraries: $(find "$STAGE/lib" -maxdepth 1 -type f | wc -l)"
say "   shaders  : $(find "$STAGE/share/canopy/effects" -name '*.glsl' 2>/dev/null | wc -l)"

# Fixed timestamps, so the same sources produce the same package.
#
# xpkg-publish packs with `tar --sort=name --owner=0 --group=0`, which fixes the
# entry order and the ownership but not the mtimes. Without this, two builds of
# identical content produced different archives and therefore different
# content-addressed names -- observed as 126e8609 and then 0567de2e from the same
# tree in one session. The name still matches the bytes, so nothing breaks, but a
# no-op rebuild churns the bucket, retires a package nobody asked to retire, and
# makes "is this the build that was tested?" impossible to answer. Epoch 0 rather
# than the commit time, so the output does not depend on when it was built.
find "$STAGE" -exec touch -h -d @0 {} + 2>/dev/null || true

# A payload carrying a GPU driver library renders on the build machine and
# nowhere else. Refuse rather than publish that.
GPU_LEAK="$(find "$STAGE/lib" -maxdepth 1 -type f \
    \( -name 'libEGL.so*' -o -name 'libGLESv2.so*' -o -name 'libGLX.so*' \
       -o -name 'libGL.so*' -o -name 'libglvnd.so*' -o -name 'libwayland-egl.so*' \
       -o -name 'libgbm.so*' -o -name 'libdrm.so*' -o -name 'libvulkan.so*' \
       -o -name 'libnvidia*' -o -name 'libgallium*' -o -name 'libMesa*' \) 2>/dev/null)"
if [ -n "$GPU_LEAK" ]; then
    say "error: the GPU driver stack must not be bundled:" >&2
    printf '%s\n' "$GPU_LEAK" | sed 's|.*/|  |' >&2
    exit 1
fi

# --- pack into the repository -------------------------------------------------
[ -x "$PUBLISHER" ] || { say "error: no xpkg-publish at $PUBLISHER" >&2; exit 1; }
[ -d "$REPO/xpkg" ] || { say "error: no xpkg repository at $REPO/xpkg" >&2; exit 1; }

say ""
say ">> importing into $REPO/xpkg"
"$PUBLISHER" --repo "$REPO" --key "$XPKG_SIGNING_KEY" --pubkey "$XPKG_PUBLIC_KEY" \
    add "$STAGE"

if [ "$DO_INDEX" -eq 1 ]; then
    say ""
    say ">> re-signing the index"
    "$PUBLISHER" --repo "$REPO" --key "$XPKG_SIGNING_KEY" --pubkey "$XPKG_PUBLIC_KEY" \
        index
fi

if [ "$DO_UPLOAD" -eq 1 ]; then
    say ""
    say ">> verifying the repository is internally consistent"
    "$PUBLISHER" --repo "$REPO" --key "$XPKG_SIGNING_KEY" --pubkey "$XPKG_PUBLIC_KEY" \
        status

    say ""
    say ">> uploading"
    # --prefix "" on purpose. The bucket holds index.json at its ROOT, which is
    # what https://xpkg.xytro.site/ serves; the tool's default prefix is "xpkg",
    # which would publish to https://xpkg.xytro.site/xpkg/ and 404. Verified:
    # the root path answers 200 and /xpkg/ answers 404.
    "$PUBLISHER" --repo "$REPO" --key "$XPKG_SIGNING_KEY" --pubkey "$XPKG_PUBLIC_KEY" \
        upload --prefix "" --public-url "https://xpkg.xytro.site/index.json"
fi

say ""
say ">> done: Canopy $VERSION"
say "   staging kept at $STAGE"
