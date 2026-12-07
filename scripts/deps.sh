#!/bin/sh
# deps.sh — check and install everything Canopy needs, on any distribution.
#
#   sh scripts/deps.sh plan            # what this machine is missing (default)
#   sh scripts/deps.sh plan --json     # machine-readable
#   sh scripts/deps.sh install         # put it there (needs sudo, asks first)
#   sh scripts/deps.sh build           # show the build dependency command
#
# Package names come from lib-distro.sh, which is the only file that knows about
# distributions. `plan` never changes anything.
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=./lib-distro.sh
. "$PROJECT_DIR/scripts/lib-distro.sh"

MODE="${1:-plan}"
FORMAT="text"
case "${2:-}" in
    --json|json) FORMAT="json" ;;
esac

FAMILY="$(canopy_family)"
DISTRO="$(canopy_distro_name)"
PRODUCT="$(canopy_product)"
RUNTIME="$(canopy_pkgs runtime)"
# Shade runs on quickshell; Shade-Go is a native binary and needs none of it.
if [ "$PRODUCT" = "canopy" ]; then
    _shade_extra="$(canopy_pkgs shade)"
    [ -n "$_shade_extra" ] && RUNTIME="$RUNTIME $_shade_extra"
fi
RUNTIME="$(printf '%s' "$RUNTIME" | tr -s ' ' | sed 's/^ *//; s/ *$//')"

check_bin() { command -v "$1" >/dev/null 2>&1; }

# The payload's own programs. Everything else the desktop needs from the
# distribution is declared once, in lib-distro.sh, and reported by
# scripts/canopy-host-deps - the same script that ships inside the packages and
# that `canopy-shade --doctor` runs. Re-listing it here is how the two lists drift.
#
# The shell's name follows the product: canopy-shade for Shade, canopy-go for
# Shade-Go. Listing both made every install report the other desktop's shell as
# missing, which reads like a broken install and is not.
case "$PRODUCT" in
    canopy-go) SHELL_BIN="canopy-go" ;;
    *)         SHELL_BIN="canopy-shade" ;;
esac
MISSING_BIN=""
PRESENT_BIN=""
for b in canopywc "$SHELL_BIN" canopy-session; do
    if check_bin "$b"; then PRESENT_BIN="$PRESENT_BIN $b"; else MISSING_BIN="$MISSING_BIN $b"; fi
    if check_bin "$b" && command -v ldd >/dev/null 2>&1; then
        _bin_path="$(command -v "$b")"
        _missing_libs="$(ldd "$_bin_path" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
        [ -z "$_missing_libs" ] || MISSING_BIN="$MISSING_BIN $b(shared:$_missing_libs)"
    fi
done

HOST_DEPS="$PROJECT_DIR/scripts/canopy-host-deps"
# An installed copy keeps the checker beside itself, not in a scripts/ directory.
[ -f "$HOST_DEPS" ] || HOST_DEPS="$PROJECT_DIR/canopy-host-deps"
host_report() { sh "$HOST_DEPS" "$@"; }

say() { printf '%s\n' "$*"; }

if [ "$MODE" = "plan" ]; then
    if [ "$FORMAT" = "json" ]; then
        printf '{"family":"%s","distro":"%s","packages":"%s","missing_binaries":"%s","present_binaries":"%s","host":%s}\n' \
            "$FAMILY" "$DISTRO" "$RUNTIME" \
            "$(printf '%s' "$MISSING_BIN" | sed 's/^ *//')" \
            "$(printf '%s' "$PRESENT_BIN" | sed 's/^ *//')" \
            "$(host_report --json)"
        exit 0
    fi

    # The host table first: it is the part a package install cannot fix, and it
    # names the distribution's own packages for the missing programs.
    host_report || true
    say ""
    if [ -n "$PRESENT_BIN" ]; then
        say "installed    :$PRESENT_BIN"
    fi
    if [ -n "$MISSING_BIN" ]; then
        say "not on PATH  :$MISSING_BIN"
    fi
    say ""
    say "the whole runtime, in one command:"
    canopy_install_hint runtime | sed 's/^/  /'
    say ""
    say "build with   :"
    canopy_install_hint build | sed 's/^/  /'
    exit 0
fi

if [ "$MODE" = "build" ]; then
    canopy_install_hint build
    exit 0
fi

if [ "$MODE" != "install" ]; then
    say "usage: $0 {plan|install|build} [--json]" >&2
    exit 2
fi

# ----------------------------------------------------------------- install ---
if [ -z "$MISSING_BIN" ] && host_report --required --quiet >/dev/null 2>&1; then
    say "Nothing to do: the Canopy runtime is already installed."
    exit 0
fi

say "distribution : $DISTRO ($FAMILY)"
say "package list : $RUNTIME"
say ""
if [ "$(id -u)" -eq 0 ]; then
    SUDO=""
else
    SUDO="sudo"
    command -v sudo >/dev/null 2>&1 || { say "need root or sudo to install packages" >&2; exit 1; }
fi

set -x
# Only names this distribution actually carries. `apt-get install -y` aborts the
# whole transaction on one unknown name, and `dnf --skip-unavailable` drops it and
# reports success; filtering first is the only way both behave.
INSTALLABLE="$(canopy_pkgs_available "$RUNTIME" | tr '\n' ' ')"
INSTALLABLE="$(printf '%s' "$INSTALLABLE" | tr -s ' ' | sed 's/^ *//; s/ *$//')"
if [ -z "$INSTALLABLE" ]; then
    set +x
    say "no package names for $FAMILY; install these programs yourself:" >&2
    say "  $RUNTIME" >&2
    exit 1
fi
case "$FAMILY" in
    arch) $SUDO pacman -S --needed --noconfirm $INSTALLABLE ;;
    fedora) $SUDO dnf install -y $INSTALLABLE ;;
    debian)
        $SUDO apt-get update
        $SUDO apt-get install -y $INSTALLABLE ;;
    suse) $SUDO zypper install -y $INSTALLABLE ;;
    *)
        set +x
        say "unknown distribution - install these yourself:" >&2
        say "  $RUNTIME" >&2
        exit 1 ;;
esac

set +x
say ""
say "Done. Re-run 'sh scripts/deps.sh plan' to confirm."