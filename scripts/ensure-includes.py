#!/usr/bin/env python3
"""Make sure Mahogany's config pulls in the fragments the settings pages write.

The compositor reads ~/.config/canopywc/config.toml, and that file belongs to the
user: the installer seeds it once and never rewrites it. Everything the settings
pages change therefore goes into fragments beside it, and the seeded config has to
include them or the writes go nowhere.

Two tables, because the merge order matters:

  [include.optional]  fragments that only add tables the seeded config never sets.
                      Optional means a missing file is not an error, so a fresh
                      install with no fragments still starts.

  [include.override]  fragments that write keys the seeded config.toml also sets -
                      layout.gap, appearance.corner_radius, appearance.border_width,
                      colors.*. An ordinary include is merged *before* the including
                      file, so the seeded value won and every control that wrote one
                      of these did nothing. Overrides are merged after it.

This is idempotent and additive: it adds the tables when absent, adds any fragment
a table does not list yet, moves a fragment from optional to override when it
belongs there, and leaves every other line - including a list the user edited -
exactly as it is.

    python3 ensure-includes.py <config.toml> [--dry-run]

Exit status is always 0: this is housekeeping, not a precondition.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# Fragments that only add tables the seeded config never sets.
OPTIONAL_FRAGMENTS = [
    "windowrules.toml",
    "binds.toml",
    "desktopicons.toml",
]

# Fragments that write keys the seeded config.toml also sets. These have to be
# merged after the including file, or the seeded value wins and the control that
# wrote the fragment does nothing.
OVERRIDE_FRAGMENTS = [
    "input.toml",
    "cursor.toml",
    "layout.toml",
    "outputs.toml",
    "effects.toml",
    "colors.toml",
]

# table name -> (fragments it must list, fragments that belong in another table)
TABLES = [
    ("include.optional", OPTIONAL_FRAGMENTS, OVERRIDE_FRAGMENTS),
    ("include.override", OVERRIDE_FRAGMENTS, OPTIONAL_FRAGMENTS),
]


def table_bounds(lines: list[str], name: str) -> tuple[int, int] | None:
    """Line range of a table's body, or None when the table is absent."""
    start = None
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if start is not None:
                return start, index
            if stripped[1:-1].strip() == name:
                start = index + 1
    if start is None:
        return None
    return start, len(lines)


def listed_files(lines: list[str], start: int, end: int) -> set[str]:
    """Every fragment name the table already mentions, however it is spelled."""
    found: set[str] = set()
    for line in lines[start:end]:
        for match in re.finditer(r'"([^"]+)"', line):
            name = match.group(1)
            if name.startswith("./"):
                name = name[2:]
            if name.startswith("canopy/"):
                name = name[len("canopy/"):]
            found.add(name)
    return found


def ensure_table(lines: list[str], name: str, fragments: list[str], drop: tuple[str, ...]) -> list[str]:
    """Make `name` list every fragment, and drop any that belong in another table."""
    bounds = table_bounds(lines, name)
    if bounds is None:
        block = ["\n", f"[{name}]\n", "files = [\n"]
        block += [f'  "./canopy/{fragment}",\n' for fragment in fragments]
        block += ["]\n"]
        return lines + block

    start, end = bounds
    present = listed_files(lines, start, end)
    merged = [fragment for fragment in fragments if fragment in present or fragment not in drop]
    merged += sorted(fragment for fragment in present if fragment not in fragments and fragment not in drop)

    body = ["files = [\n"] + [f'  "./canopy/{fragment}",\n' for fragment in merged] + ["]\n"]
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
    return lines[:start] + body + kept + lines[end:]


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
    for name, fragments, drop in TABLES:
        lines = ensure_table(lines, name, fragments, drop)
    updated = "".join(lines)

    if updated == text:
        return 0
    if dry_run:
        print(updated)
        return 0
    path.write_text(updated, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
