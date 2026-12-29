#!/bin/sh
# build-xpkg.sh - package Canopy as a .xpkg for xpkg.xytro.site
#
#   sh scripts/build-xpkg.sh                  # package whichever payload is built
#   sh scripts/build-xpkg.sh --payload shade  # the flagship (Shade)
#   sh scripts/build-xpkg.sh --payload go     # Canopy-Go (Shade-Go)
#   sh scripts/build-xpkg.sh --index          # ... and re-sign the index
#   sh scripts/build-xpkg.sh --upload         # ... and push to the R2 bucket
#
# Two products, two payload layouts, one packager:
#
#   build-shade   build-shade.sh    Canopy:    bin/canopy-shade + bin/canopy-runtime
#   dist/stage    build-release.sh  Canopy-Go: bin/canopy-go
#
# Both carry their own libraries, which is what makes them safe to install into
# /opt: xpkg is not tied to a distribution's package database, so the target
# machine may have none of the libraries Canopy needs. The release builds already
# refuse to bundle the GPU driver stack, which is what makes that safe -- a
# bundled libglvnd renders on the machine that built it and on nothing else.
set -eu

PROJECT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
REPO="${CANOPY_XPKG_REPO:-/run/media/raf/Z/xytro-repos/Willow/Breeze}"
PUBLISHER="${CANOPY_XPKG_PUBLISH:-/home/raf/Desktop/XytroLabs/tools/xytro-repo/xpkg-publish}"
STAGE="$PROJECT_DIR/build-xpkg"
DO_INDEX=0
DO_UPLOAD=0
PAYLOAD=""

while [ $# -gt 0 ]; do
    case "$1" in
        --index) DO_INDEX=1 ;;
        --upload) DO_INDEX=1; DO_UPLOAD=1 ;;
        --payload) shift; PAYLOAD="${1:-}" ;;
        --payload=*) PAYLOAD="${1#--payload=}" ;;
        -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        shade|canopy) PAYLOAD=shade ;;
        go|canopy-go) PAYLOAD=go ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

say() { printf '%s\n' "$*"; }

VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION")"

# Pick the payload. An explicit --payload wins; otherwise use whichever layout is
# present, preferring the flagship, because that is the product the site's
# `latest` points at.
if [ -z "$PAYLOAD" ]; then
    if [ -x "$PROJECT_DIR/build-shade/bin/canopy-shade" ]; then
        PAYLOAD=shade
    elif [ -x "$PROJECT_DIR/dist/stage/bin/canopy-go" ]; then
        PAYLOAD=go
    else
        say "error: no payload found" >&2
        say "       run scripts/build-shade.sh (flagship) or scripts/build-release.sh (Canopy-Go)" >&2
        exit 1
    fi
fi

case "$PAYLOAD" in
    shade) REL="$PROJECT_DIR/build-shade" ;;
    go) REL="$PROJECT_DIR/dist/stage" ;;
    *) say "error: unknown payload '$PAYLOAD' (shade|go)" >&2; exit 2 ;;
esac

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

# The flagship has no single shell binary: `canopy-shade` is a launcher that runs
# `canopy-runtime`, which in turn starts Quickshell on the QML tree. Canopy-Go is
# one executable. Both are "the shell" as far as the package is concerned.
if [ "$PAYLOAD" = shade ]; then
    [ -x "$REL/bin/canopy-shade" ] || {
        say "error: no flagship payload at $REL" >&2
        say "       run scripts/build-shade.sh first" >&2
        exit 1
    }
else
    [ -x "$REL/bin/canopy-go" ] || {
        say "error: no Canopy-Go payload at $REL" >&2
        say "       run scripts/build-release.sh first" >&2
        exit 1
    }
fi
[ -x "$REL/compositor/canopywc" ] || [ -x "$REL/bin/canopywc" ] || {
    say "error: the payload has no compositor; a desktop without one will not start" >&2
    exit 1
}

# The payload records which product it is (Canopy or Canopy-Go); honour it so the
# package name, description and session entry match what the .run installer did.
PRODUCT="$(tr -d ' \t\r\n' < "$REL/PRODUCT" 2>/dev/null || true)"
[ -n "$PRODUCT" ] || PRODUCT=canopy
case "$PRODUCT" in
    canopy)
        PRODUCT_DESC="Canopy desktop environment - panel, dock, launcher, settings and session"
        ;;
    canopy-go)
        PRODUCT_DESC="Canopy-Go desktop environment - Shade-Go (C++ shell), Mahogany compositor, session and greeter"
        ;;
    willow)
        PRODUCT_DESC="Willow Shell - the xOS desktop: Shade shell, Mahogany compositor, session and greeter"
        ;;
    *)
        say "error: payload PRODUCT '$PRODUCT' is not canopy, canopy-go or willow" >&2
        exit 2
        ;;
esac

# The shell binary is named after the product: bin/canopy for the flagship,
# bin/canopy-go for Canopy-Go.
BIN_NAME="canopy"
[ "$PRODUCT" = "canopy-go" ] && BIN_NAME="canopy-go"

# Every path the package owns carries the product too, matching what the .run
# installer does: /etc/xdg/canopy-go/config.toml, share/canopy-go/... A Canopy-Go
# package that wrote to /etc/xdg/canopy shipped its defaults to a directory its own
# session never reads, so the desktop started with no config at all.
DATA_NAME="canopy"
[ "$PRODUCT" = "canopy-go" ] && DATA_NAME="canopy-go"
# Willow Shell keeps its own config directory for the same reason Canopy-Go does:
# an xOS install and a Canopy install on one machine must not adopt each other's
# settings. The payload's data still lives under share/canopy (that is where the
# Shade tree and the compositor config are), so only the config path is suffixed.
[ "$PRODUCT" = "willow" ] && DATA_NAME="willow"

say ">> staging $PRODUCT $VERSION as an xpkg"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/lib" "$STAGE/share/$DATA_NAME" \
         "$STAGE/etc/xdg/$DATA_NAME" "$STAGE/var/lib" "$STAGE/lib/systemd/user" \
         "$STAGE/lib/tmpfiles.d"

# Xwayland's socket directory, created 1777 before any session runs. wlroots
# creates /tmp/.X11-unix without the sticky bit and then refuses to use it, and a
# non-root session cannot chmod a directory root owns.
if [ -f "$PROJECT_DIR/packaging/tmpfiles.d/canopy-x11.conf" ]; then
    install -m644 "$PROJECT_DIR/packaging/tmpfiles.d/canopy-x11.conf" \
        "$STAGE/lib/tmpfiles.d/canopy-x11.conf"
fi

# --- binaries -----------------------------------------------------------------
if [ "$PAYLOAD" = shade ]; then
    # The launcher and the runtime it starts, plus the IPC helper the keybinds call
    # by name. All three are what "the shell" is on this product.
    for b in canopy-shade canopy-runtime canopy-ipc canopy-stream; do
        [ -x "$REL/bin/$b" ] && install -m755 "$REL/bin/$b" "$STAGE/bin/$b"
    done
    # The QML engine and its Qt6 runtime. Shade is Quickshell + QML, and the engine
    # is a Qt program: a build made against one Qt6 fails on a host with a different
    # Qt minor version, a different ICU soname, or no Qt at all. It ships here for
    # the same reason the compositor does - so "Canopy is installed" does not depend
    # on a package Canopy does not control.
    if [ -x "$REL/bin/qs" ]; then
        install -m755 "$REL/bin/qs" "$STAGE/bin/qs"
        ln -sfn qs "$STAGE/bin/quickshell"
        [ -f "$REL/bin/qt.conf" ] && install -m644 "$REL/bin/qt.conf" "$STAGE/bin/qt.conf"
    fi
else
    install -m755 "$REL/bin/$BIN_NAME" "$STAGE/bin/$BIN_NAME"
fi
if [ -x "$REL/compositor/canopywc" ]; then
    install -m755 "$REL/compositor/canopywc" "$STAGE/bin/canopywc"
else
    install -m755 "$REL/bin/canopywc" "$STAGE/bin/canopywc"
fi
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
        # The greeter is one program shared by both products and it looks for its
        # assets at a fixed share/canopy-greeter path, so this one stays unsuffixed.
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
cp -a "$REL/assets" "$STAGE/share/$DATA_NAME/assets"
if [ -d "$REL/share/effects" ]; then
    cp -a "$REL/share/effects" "$STAGE/share/$DATA_NAME/effects"
fi

# The flagship's shell is a QML tree, not a binary: without it the launcher starts
# Quickshell on a directory that does not exist and the desktop is a black screen.
# It ships verbatim, including the vendored DCommon, because the tree is
# self-contained by design (see PINNED.md).
if [ "$PAYLOAD" = shade ] && [ -d "$REL/share/canopy/shade" ]; then
    mkdir -p "$STAGE/share/$DATA_NAME"
    cp -a "$REL/share/canopy/shade" "$STAGE/share/$DATA_NAME/shade"
fi

# The helpers the session and the settings pages run by name. They live beside the
# shell tree in the payload, and the session resolves them relative to itself.
for f in merge-keybinds.py upgrade-appearance.py ensure-includes.py; do
    [ -f "$REL/share/canopy/$f" ] && install -m755 "$REL/share/canopy/$f" "$STAGE/share/$DATA_NAME/$f"
done
if [ -d "$REL/share/canopy/scripts" ]; then
    mkdir -p "$STAGE/share/$DATA_NAME/scripts"
    cp -a "$REL/share/canopy/scripts/." "$STAGE/share/$DATA_NAME/scripts/"
fi

# The plugin registry snapshot. The runtime clones the registry from GitHub on
# first use, and seeds its cache from this snapshot when there is no cache at all
# (findBundleSnapshot() in dux-core/internal/plugins/registry.go) - without it a
# machine with no network shows an empty plugin list and a git error. The .run
# payload carries it; the xpkg has to as well, at the same share path the runtime
# probes: share/<product>/plugins-registry next to bin/. The two payload layouts
# stage it differently (the flagship under share/canopy/, Canopy-Go at share/), so
# accept either and normalise it to the probed path.
for _snap in "$REL/share/canopy/plugins-registry" "$REL/share/plugins-registry"; do
    if [ -d "$_snap" ]; then
        cp -a "$_snap" "$STAGE/share/$DATA_NAME/plugins-registry"
        break
    fi
done

# Toolkit and desktop-integration trees. These have to sit at share/ top level
# because the shell, fontconfig, the icon cache and the display manager all look
# there, not under the package's own share directory.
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
# The session entry is named after the product (canopy.desktop / canopy-go.desktop)
# so an installed Canopy-Go never overwrites an installed Canopy's session. What
# else distinguishes them is the entry's Name= label, which build-release.sh has
# already rewritten inside the payload, and the package name.
#
# The Shade payload writes its own entry, already carrying the right Name= and
# CANOPY_PRODUCT for whichever product built it. Copying config/canopy-session.desktop
# over it would relabel a Willow payload as Canopy — the entry is the one file a
# user reads at the login screen, so the payload's own copy wins when it exists.
if [ "$PAYLOAD" = shade ] && [ -f "$REL/share/wayland-sessions/$PRODUCT.desktop" ]; then
    install -m644 "$REL/share/wayland-sessions/$PRODUCT.desktop" \
        "$STAGE/share/wayland-sessions/$PRODUCT.desktop"
elif [ -f "$REL/config/canopy-session.desktop" ]; then
    install -m644 "$REL/config/canopy-session.desktop" \
        "$STAGE/share/wayland-sessions/$PRODUCT.desktop"
fi
[ -f "$REL/config/xdg-desktop-portal/canopy-portals.conf" ] && install -m644 \
    "$REL/config/xdg-desktop-portal/canopy-portals.conf" "$STAGE/share/xdg-desktop-portal/"

# --- configuration ------------------------------------------------------------
install -m644 "$REL/config/canopy/config.toml" "$STAGE/etc/xdg/$DATA_NAME/config.toml"
# The flagship ships its own compositor config beside the shell tree (it carries
# the Shade keybinds); Canopy-Go's is in config/. Prefer whichever the payload has.
if [ -f "$REL/share/canopy/compositor.toml" ]; then
    install -m644 "$REL/share/canopy/compositor.toml" "$STAGE/etc/xdg/$DATA_NAME/compositor.toml"
else
    install -m644 "$REL/config/compositor.toml" "$STAGE/etc/xdg/$DATA_NAME/compositor.toml"
fi
# ... and also at the path the session looks in first, which is where the .run
# payload keeps it. A package install used to have the config in /etc/xdg only, and
# canopy-session did not look there - so a fresh Arch install seeded an empty
# ~/.config/canopywc/config.toml and the compositor started with no [keybinds] table
# at all. Every shortcut was dead and nothing was logged. Both paths exist now: the
# session finds this one, /etc/xdg stays for anything that reads XDG config dirs.
#
# Copied from the staged file, never from config/: config/compositor.toml is
# Canopy-Go's (it autostarts `canopy` and binds `spawn canopy msg`), and putting that
# in a Shade payload is the bug a previous release had to fix.
install -m644 "$STAGE/etc/xdg/$DATA_NAME/compositor.toml" "$STAGE/share/$DATA_NAME/compositor.toml"
[ -f "$REL/config/mimeapps.list" ] && install -m644 "$REL/config/mimeapps.list" \
    "$STAGE/etc/xdg/mimeapps.list"

# --- systemd user unit --------------------------------------------------------
for u in "$REL"/config/systemd/user/*; do
    [ -f "$u" ] && install -m644 "$u" "$STAGE/lib/systemd/user/$(basename "$u")"
done

# --- install hook and manifest ------------------------------------------------
install -m755 "$PROJECT_DIR/packaging/xpkg/post-install.sh" "$STAGE/post-install.sh"

# The host dependencies the package cannot install, shipped with it: the table in
# lib-distro.sh plus the checker that reads it. An installed machine has no source
# tree, and this is how `canopy-session`, the install hook and the shell's doctor
# still know what the distribution has to provide.
mkdir -p "$STAGE/share/$DATA_NAME/host-deps"
install -m644 "$PROJECT_DIR/scripts/lib-distro.sh" "$STAGE/share/$DATA_NAME/host-deps/lib-distro.sh"
install -m755 "$PROJECT_DIR/scripts/canopy-host-deps" "$STAGE/share/$DATA_NAME/host-deps/canopy-host-deps"

# The C library floor the payload was linked against, measured by build-shade.sh.
# The .run installer refuses to install below it; the xpkg had no copy of the number
# at all, so the post-install hook could not check it and a package installed on an
# older base linked nothing and started nothing.
if [ -f "$REL/share/canopy/host-deps/glibc-requirement" ]; then
    install -m644 "$REL/share/canopy/host-deps/glibc-requirement" \
        "$STAGE/share/$DATA_NAME/host-deps/glibc-requirement"
fi

# The licence texts. The package bundles Qt6 (LGPL-3.0) and the Quickshell engine
# (LGPL-3.0/GPL-3.0), and those licences require their text to travel with the
# binaries. The .run payload carries them; the xpkg did not, so an xpkg install was
# distributing LGPL code with no licence beside it.
if [ -d "$REL/share/canopy/licenses" ]; then
    mkdir -p "$STAGE/share/$DATA_NAME/licenses"
    cp -a "$REL/share/canopy/licenses/." "$STAGE/share/$DATA_NAME/licenses/"
fi

# Which desktop this package is, at the path the installed scripts look at.
#
# Without it an installed package cannot answer "am I Canopy or Canopy-Go?", and
# the answer decides whether quickshell is a required dependency (Shade needs it,
# Shade-Go links nothing from Qt) and which shell binary the session starts. The
# .run payloads carry the marker; the xpkg did not, so an installed Canopy-Go
# reported itself as Canopy and asked for a package it does not use.
#
# Only the product's own directory gets one. /usr/local/share/canopy/PRODUCT is
# shared, so writing it from both packages would make the two own the same file
# and the last install would silently relabel the other. canopy_product() walks up
# from the script that sourced it, which lands in share/<product>/ either way.
printf '%s\n' "$PRODUCT" > "$STAGE/share/$DATA_NAME/PRODUCT"

# The keybind merge. The .run installer runs it after copying a config; an xpkg
# install has no such step, so the session runs it instead and this is what it
# needs to find. Without it a package install keeps the [keybinds] table it was
# first given and never learns about a shortcut added afterwards.
if [ -f "$PROJECT_DIR/scripts/merge-keybinds.py" ]; then
    install -m755 "$PROJECT_DIR/scripts/merge-keybinds.py" "$STAGE/share/$DATA_NAME/merge-keybinds.py"
fi

# deps stays empty, deliberately. It is not "this package has no dependencies": it
# is that xpkg's `deps` field can only name other xpkg packages - install_one()
# aborts with "needs 'x', which the repository does not carry" - so distribution
# packages cannot be declared there. The payload's library needs are satisfied by
# the bundle in lib/, and everything else is declared in share/$DATA_NAME/host-deps/
# and reported by the hook above and by the session launcher.
cat > "$STAGE/xpkg.json" <<EOF
{
  "name": "$PRODUCT",
  "version": "$VERSION",
  "description": "$PRODUCT_DESC",
  "deps": [],
  "post_install": "post-install.sh"
}
EOF

say "   binaries : $(ls -1 "$STAGE/bin" | tr '\n' ' ')"
say "   libraries: $(find "$STAGE/lib" -maxdepth 1 -type f | wc -l)"
say "   shaders  : $(find "$STAGE/share/$DATA_NAME/effects" -name '*.glsl' 2>/dev/null | wc -l)"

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
    \( -name 'libEGL.so*' -o -name 'libGLESv2.so*' -o -name 'libGLESv1_CM.so*' \
       -o -name 'libGLX.so*' -o -name 'libGL.so*' -o -name 'libGLdispatch.so*' \
       -o -name 'libOpenGL.so*' -o -name 'libglvnd.so*' -o -name 'libwayland-egl.so*' \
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
say ">> done: $PRODUCT $VERSION"
say "   staging kept at $STAGE"
