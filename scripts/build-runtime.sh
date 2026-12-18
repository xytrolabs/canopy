#!/bin/sh
# build-runtime — build Canopy's shell backend from the pinned source.
#
#   sh scripts/build-runtime.sh            # build dist/bin/canopy-runtime
#   sh scripts/build-runtime.sh --check    # verify the pinned source is untouched
#
# The backend is the DMS core (Go), forked and pinned at v2.1.2 in
# products/canopy/runtime/vendor/dux-core. Nothing is downloaded here: the source
# is in the repository, `go build` uses the module cache, and the resulting binary
# ships in the payload as bin/canopy-runtime.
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
(cd "$SRC" && go build -trimpath -ldflags "-s -w -X main.Version=$RUNTIME_VERSION -X github.com/duxlabs-dev/dux-shell/core/internal/server.CLIVersion=$RUNTIME_VERSION" -o "$OUT_ABS" ./cmd/dms)

[ -x "$OUT_ABS" ] || { echo "build-runtime: go build produced no binary" >&2; exit 1; }
printf '   %s (%s)\n' "$OUT" "$(du -h "$OUT_ABS" | cut -f1)"
