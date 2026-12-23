#!/bin/sh
# build-runtime — build Canopy's shell backend from the pinned source.
#
#   sh scripts/build-runtime.sh            # build dist/bin/canopy-runtime
#   sh scripts/build-runtime.sh --check    # verify the pinned source is untouched
#
# The backend is Canopy's own: the Go core this desktop runs on, kept in
# products/canopy/runtime/vendor/dux-core, renamed to xytro.site/canopy/runtime/core
# and with every dependency vendored inside it. Nothing is downloaded here - not the
# source, not the module graph, not a single package - so a machine with no network
# builds the same binary as one with. It ships in the payload as bin/canopy-runtime.
set -eu

cd "$(dirname "$0")/.."

SRC="products/canopy/runtime/vendor/dux-core"
OUT="dist/bin/canopy-runtime"

[ -d "$SRC" ] || { echo "build-runtime: no pinned backend at $SRC" >&2; exit 1; }
[ -f "$SRC/PINNED" ] || { echo "build-runtime: $SRC is missing its PINNED record" >&2; exit 1; }

if [ "${1:-}" = "--check" ]; then
    cat "$SRC/PINNED"
    echo ""
    echo "source: $(find "$SRC" -type f | wc -l | tr -d ' ') files, $(du -sh "$SRC" | cut -f1)"
    exit 0
fi

command -v go >/dev/null 2>&1 || { echo "build-runtime: go is not on PATH" >&2; exit 1; }

echo ">> building the Canopy runtime from $(sed -n '1p' "$SRC/PINNED")"
mkdir -p dist/bin

# go build runs from the source directory, so the output path has to be absolute;
# a relative one lands wherever the cd happened to point.
OUT_ABS="$(pwd)/$OUT"

# -trimpath keeps build paths out of the binary; -s -w drops symbols nobody ships.
# The version is stamped in from the release VERSION: without it the binary reports
# the fork's default ("dev") and About shows a backend with no version at all.
RUNTIME_VERSION="$(tr -d ' \t\r\n' < VERSION 2>/dev/null || true)"
[ -n "$RUNTIME_VERSION" ] || RUNTIME_VERSION="dev"
(cd "$SRC" && go build -mod=vendor -trimpath -ldflags "-s -w -X main.Version=$RUNTIME_VERSION -X xytro.site/canopy/runtime/core/internal/server.CLIVersion=$RUNTIME_VERSION" -o "$OUT_ABS" ./cmd/canopy-runtime)

[ -x "$OUT_ABS" ] || { echo "build-runtime: go build produced no binary" >&2; exit 1; }
printf '   %s (%s)\n' "$OUT" "$(du -h "$OUT_ABS" | cut -f1)"
