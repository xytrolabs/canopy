#!/bin/sh
# canopy-icon — install Canopy's icon where icon themes will actually find it.
#
#   sh scripts/install-icon.sh user      # ~/.local/share/icons
#   sudo sh scripts/install-icon.sh system # /usr/local/share/icons
#   sh scripts/install-icon.sh <prefix>  # <prefix>/share/icons
#
# Two things were wrong with the old install, and between them they are why devices
# kept showing an older icon than the one this repository ships:
#
#   1. A bitmap was installed into hicolor/scalable/apps. `scalable` is defined as
#      the directory for vector images; a PNG there is either ignored or used at a
#      size nothing asked for, so the lookup falls through to whatever else answers
#      to the name.
#   2. assets/canopy.svg - an old 128x128 drawing - was installed beside it. When a
#      theme can choose, a scalable SVG wins over any bitmap, so *that* is what every
#      desktop on the machine drew, no matter how new the PNG was.
#
# So: the corrected artwork goes into the sized directories as a bitmap, and the
# scalable entry is rewritten to be the same artwork, wrapped in an SVG. Both paths
# then resolve to the current icon, and a stale file in either one cannot win.
set -eu

mode="${1:?usage: canopy-icon user|system|<prefix>}"
here="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"

case "$mode" in
user) icons="${XDG_DATA_HOME:-$HOME/.local/share}/icons" ;;
system) icons="/usr/local/share/icons" ;;
*) icons="$mode/share/icons" ;;
esac

png=""
# The script lives at three different depths depending on how it was shipped, so
# the artwork is looked for at each of them rather than assuming one:
#
#   <checkout>/scripts/install-icon.sh            -> <checkout>/assets/
#   <payload>/share/canopy/scripts/install-icon.sh -> <payload>/assets/
#   <root>/share/canopy/scripts/install-icon.sh    -> <root>/assets/
#
# The payload case is the one that broke: `here` is share/canopy, the assets are at
# the payload root two levels up, and every candidate pointed somewhere else - so a
# release installed without an icon and printed "no assets/canopy.png found".
for candidate in "$here/assets/canopy.png" \
                 "$here/../assets/canopy.png" \
                 "$here/../../assets/canopy.png" \
                 "$here/../../../assets/canopy.png" \
                 "$here/../share/canopy/assets/canopy.png" \
                 "/usr/local/share/canopy/assets/canopy.png" \
                 "/usr/local/share/canopy-go/assets/canopy.png"; do
    if [ -f "$candidate" ]; then png="$candidate"; break; fi
done
[ -n "$png" ] || { printf 'canopy-icon: no assets/canopy.png found\n' >&2; exit 1; }

theme="$icons/hicolor"
mkdir -p "$theme/scalable/apps"

# The bitmap, in the directories a theme searches by size. The same 500x500 file is
# installed at each size on purpose: themes pick the nearest entry, and handing them
# a downscaled copy made by us would only add one more thing to keep in step.
for size in 64 128 256 512; do
    mkdir -p "$theme/${size}x${size}/apps"
    cp -f "$png" "$theme/${size}x${size}/apps/canopy.png"
done

# The scalable entry, made from the same artwork. A theme that prefers vectors now
# prefers the current drawing rather than the old one. If base64 is unavailable the
# stale file is removed instead, so the sized bitmap is what gets found.
if command -v base64 >/dev/null 2>&1; then
    {
        printf '<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">\n'
        printf '  <!-- Generated from assets/canopy.png; the bitmap is the artwork. -->\n'
        printf '  <image width="512" height="512" href="data:image/png;base64,'
        base64 -w0 <"$png" 2>/dev/null || base64 <"$png" | tr -d '\n'
        printf '"/>\n</svg>\n'
    } >"$theme/scalable/apps/canopy.svg"
else
    rm -f "$theme/scalable/apps/canopy.svg"
fi

# The misplaced bitmap from earlier installs. Left behind, it is a third copy of the
# icon at a size the theme never asks for; removing it keeps one answer per name.
rm -f "$theme/scalable/apps/canopy.png" 2>/dev/null || true

if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t "$theme" >/dev/null 2>&1 || true
fi

printf 'canopy-icon: installed %s into %s\n' "$(basename "$png")" "$theme"
