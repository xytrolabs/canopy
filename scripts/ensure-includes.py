#!/usr/bin/env python3
"""Make sure Mahogany's config pulls in the fragments the settings pages write.

The compositor reads ~/.config/canopywc/config.toml, and that file belongs to the
user: the installer seeds it once and never rewrites it. Everything the settings
pages change therefore goes into fragments beside it, and the seeded config has to
include them or the writes go nowhere.

`[include.optional]` is the right table for that. Optional means a missing file is
not an error, so a fresh install with no fragments at all still starts, and the
compositor's own defaults apply until somebody opens a settings page.

This is idempotent and additive: it adds the table when it is absent, adds any
fragment the table does not list yet, and leaves every other line - including a
list the user edited - exactly as it is.

    python3 ensure-includes.py <config.toml> [--dry-run]

Exit status is always 0: this is housekeeping, not a precondition.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# The fragments the shell writes. Order is stable so the file does not churn.
FRAGMENTS = [
    "input.toml",
    "cursor.toml",
    "layout.toml",
    "windowrules.toml",
    "outputs.toml",
    "binds.toml",
    "effects.toml",
]

TABLE = "include.optional"
HEADER = f"[{TABLE}]"


def table_bounds(lines: list[str]) -> tuple[int, int] | None:
    """Line range of the [include.optional] table body, or None when absent."""
    start = None
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if start is not None:
                return start, index
            if stripped[1:-1].strip() == TABLE:
                start = index + 1
    if start is None:
        return None
    return start, len(lines)


def listed_files(lines: list[str], start: int, end: int) -> set[str]:
    """Every fragment path the table already mentions, however it is spelled."""
    found: set[str] = set()
    for line in lines[start:end]:
        for match in re.finditer(r'"([^"]+)"', line):
            found.add(match.group(1).lstrip("./"))
    return found


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: ensure-includes.py <config.toml> [--dry-run]", file=sys.stderr)
        return 0
    path = Path(argv[1])
    dry_run = "--dry-run" in argv[2:]

    if not path.is_file():
        return 0

    text = path.read_text(encoding="utf-8")
    lines = text.splitlines(keepends=True)
    bounds = table_bounds(lines)

    if bounds is None:
        # Append the table. A blank line first, so it cannot fuse with the last
        # statement of whatever table the file ended on.
        block = ["\n", HEADER + "\n", "files = [\n"]
        block += [f'  "./canopy/{name}",\n' for name in FRAGMENTS]
        block += ["]\n"]
        updated = text + "".join(block)
    else:
        start, end = bounds
        present = listed_files(lines, start, end)
        missing = [name for name in FRAGMENTS if name not in present]
        if not missing:
            return 0
        # Rewrite the table's `files` array with the union, keeping the order above.
        merged = [name for name in FRAGMENTS if name in present or name in missing]
        body = ["files = [\n"] + [f'  "./canopy/{name}",\n' for name in merged] + ["]\n"]
        # Drop the old files array (and any continuation lines) from the body.
        kept: list[str] = []
        skipping = False
        for line in lines[start:end]:
            stripped = line.strip()
            if skipping:
                if stripped.endswith("]"):
                    skipping = False
                continue
            if stripped.startswith("files") and "[" in stripped and "]" not in stripped:
                skipping = True
                continue
            if stripped.startswith("files"):
                continue
            kept.append(line)
        updated = "".join(lines[:start] + body + kept + lines[end:])

    if updated == text:
        return 0
    if dry_run:
        print(updated)
        return 0
    path.write_text(updated, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
