#!/bin/sh
# vendor-dux.sh — refresh products/canopy/shade/ from upstream Dux.
#
#   sh scripts/vendor-dux.sh              # upstream master
#   sh scripts/vendor-dux.sh v1.2.3       # a tag or commit
#
# What this does, in the order that matters:
#
#   1. clone upstream shallow, WITH its two submodules. `quickshell/` imports its
#      shared library through the symlink `quickshell/DCommon -> ../dux-qml-common/
#      DCommon`; without the submodule every import is "unresolvable" and the shell
#      fails to load.
#   2. replace quickshell/ and dux-qml-common/ wholesale. Any local edit inside them
#      is discarded — that is the point, and it is why everything we change is
#      listed in products/canopy/shade/FORK_CHANGES.md.
#   3. print the commit that was vendored, so VENDOR.md can be updated in the same
#      commit as the new tree.
#
# Not vendored: dux-qt-base (native Qt module, no QML imports it), core/ (upstream's
# Go daemon — Canopy has its own in products/canopy/src), assets/ and docs.
set -eu

UPSTREAM="${DUX_UPSTREAM:-https://github.com/duxlabs-dev/dux-shell}"
REF="${1:-master}"

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$repo_root/products/canopy/shade"

say() { printf '%s\n' "$*"; }
die() { printf 'vendor-dux: %s\n' "$*" >&2; exit 1; }

command -v git >/dev/null 2>&1 || die "git is required"
[ -d "$dest" ] || die "no $dest — run this from the Canopy repository"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/vendor-dux.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT INT TERM

say ">> cloning $UPSTREAM ($REF)"
git clone --depth 1 --branch "$REF" "$UPSTREAM" "$tmp/dux" >/dev/null 2>&1 || \
    die "clone failed — check the ref '$REF' and the network"

say ">> fetching submodules"
git -C "$tmp/dux" submodule update --init --depth 1 >/dev/null 2>&1 || \
    die "submodules failed — quickshell/ cannot resolve DCommon without them"

[ -d "$tmp/dux/dux-qml-common/DCommon" ] || \
    die "dux-qml-common/DCommon is missing; refusing to vendor a tree that cannot load"

commit="$(git -C "$tmp/dux" rev-parse --short HEAD)"
say ">> vendoring $commit"

for tree in quickshell dux-qml-common; do
    rm -rf "${dest:?}/$tree"
    cp -a "$tmp/dux/$tree" "$dest/$tree"
    # The submodule's .git is a file pointer into the temp clone; keeping it would
    # leave every file in the target looking deleted to this repository.
    find "$dest/$tree" -maxdepth 2 -name .git -exec rm -rf {} + 2>/dev/null || true
done

cp -a "$tmp/dux/LICENSE" "$dest/LICENSE"

say ""
say "vendored Dux $commit"
say "  quickshell      $(find "$dest/quickshell" -name '*.qml' | wc -l | tr -d ' ') qml files"
say "  dux-qml-common  $(find "$dest/dux-qml-common" -name '*.qml' | wc -l | tr -d ' ') qml files"
say "  size            $(du -sh "$dest" | cut -f1)"
say ""
say "next:"
say "  1. update the commit in products/canopy/shade/VENDOR.md"
say "  2. re-apply every entry in products/canopy/shade/FORK_CHANGES.md"
say "  3. dms run -c products/canopy/shade/quickshell   # it must still load"
