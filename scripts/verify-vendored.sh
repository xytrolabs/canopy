#!/bin/sh
# verify-vendored — check the vendored shell tree against its pinned hashes.
#
#   sh scripts/verify-vendored.sh            # report drift, exit 1 if any
#   sh scripts/verify-vendored.sh --update   # re-pin after an intentional change
#
# The pin exists because the shell is a fork, not a dependency: if a file changes
# without somebody deciding it should, the build is shipping something nobody
# reviewed. Run this after editing products/canopy/shade/quickshell.
set -eu

cd "$(dirname "$0")/../products/canopy/shade"

PIN=VENDOR.sha256

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

# Same file set and ordering the pin was generated with.
find quickshell -type f \( -name '*.qml' -o -name '*.js' -o -name '*.json' \) -print0 \
    | sort -z \
    | xargs -0 sha256sum > "$tmp"

if [ "${1:-}" = "--update" ]; then
    mv "$tmp" "$PIN"
    trap - EXIT
    echo "verify-vendored: pinned $(wc -l < "$PIN" | tr -d ' ') files"
    exit 0
fi

[ -f "$PIN" ] || { echo "verify-vendored: no $PIN — run with --update to create it" >&2; exit 1; }

if diff -q "$PIN" "$tmp" >/dev/null 2>&1; then
    echo "verify-vendored: $(wc -l < "$PIN" | tr -d ' ') shell files match the pin"
else
    echo "verify-vendored: the vendored shell tree differs from $PIN" >&2
    diff "$PIN" "$tmp" | sed -n '1,40p' >&2
    echo "" >&2
    echo "If the change was intended: sh scripts/verify-vendored.sh --update" >&2
    exit 1
fi

# The backend is forked too, so it gets the same treatment: the Go source that
# builds bin/canopy-runtime is pinned file by file, and a change nobody made on
# purpose shows up here instead of in a release.
RT="../runtime/vendor/dux-core"
if [ -d "$RT" ] && [ -f "$RT/PINNED.sha256" ]; then
    ( cd "$RT" && find . -type f \( -name '*.go' -o -name 'go.mod' -o -name 'go.sum' \) -print0 \
        | sort -z | xargs -0 sha256sum > "$tmp" )
    if diff -q "$RT/PINNED.sha256" "$tmp" >/dev/null 2>&1; then
        echo "verify-vendored: $(wc -l < "$RT/PINNED.sha256" | tr -d ' ') runtime files match the pin"
    else
        echo "verify-vendored: the runtime source differs from $RT/PINNED.sha256" >&2
        diff "$RT/PINNED.sha256" "$tmp" | sed -n '1,20p' >&2
        exit 1
    fi
fi
