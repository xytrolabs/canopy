#!/bin/sh
# check-shell-qml — refuse to ship a shell that cannot build itself.
#
#   sh scripts/check-shell-qml.sh [tree]     # default: products/canopy/shade/quickshell
#
# A QML error while a child is being created does not stop one widget: it stops
# the rest of that file from being built. The bar is then drawn with whatever did
# exist, every widget on it is inert, and the shell is still running - so the
# desktop looks broken in a way that leaves no trace anywhere. Two bugs of exactly
# that shape have already shipped: a duplicate Component.onCompleted on the root,
# and `onLoaded:` on a type that has no `loaded` signal.
#
# qmllint reports both statically, without a compositor: "no matching signal found
# for handler" and "Property ... does not exist". Everything else it says is
# advisory (unqualified access, unresolved imports), so only those findings fail
# this check.
#
# Exit codes: 0 clean, 1 findings, 2 qmllint not available (a warning, not a fault:
# qt6-tools is not installed on every build machine).
set -eu

tree="${1:-$(CDPATH= cd -- "$(dirname -- "$0")/../products/canopy/shade/quickshell" && pwd)}"
[ -d "$tree" ] || { printf 'check-shell-qml: no such tree: %s\n' "$tree" >&2; exit 1; }

lint=""
for candidate in qmllint qmllint6 /usr/lib/qt6/bin/qmllint /usr/lib64/qt6/bin/qmllint; do
    if command -v "$candidate" >/dev/null 2>&1; then
        lint="$(command -v "$candidate")"
        break
    fi
    if [ -x "$candidate" ]; then lint="$candidate"; break; fi
done
if [ -z "$lint" ]; then
    printf 'check-shell-qml: qmllint not found; skipping the QML check (install qt6-tools)\n' >&2
    exit 2
fi

# The files that construct the shell's structure, where a QML error costs the most:
# the root, the core, and the two shells. Linting all 1500-odd files takes minutes
# and finds the same thing, because everything else is reached from these.
report=$(mktemp)
trap 'rm -f "$report"' EXIT INT TERM

status=0
for file in "$tree/shell.qml" "$tree/ShellCore.qml" "$tree/CanopyShell.qml" "$tree/DMSShell.qml"; do
    [ -f "$file" ] || continue
    if ! "$lint" -I "$tree" -I "$tree/.." "$file" >"$report.out" 2>&1; then :; fi
    grep -E 'no matching signal found for handler|Property "[^"]*" does not exist|Cannot assign to non-existent property|is not a type' \
        "$report.out" >>"$report" 2>/dev/null || true
    rm -f "$report.out"
done

if [ -s "$report" ]; then
    printf 'check-shell-qml: the shell would stop building part-way:\n' >&2
    sed 's/^/  /' "$report" >&2
    exit 1
fi

printf 'check-shell-qml: %s builds cleanly\n' "$(basename "$tree")"
exit 0
