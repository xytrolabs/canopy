#!/usr/bin/env python3
"""Carry a decoration default forward when the user never touched it.

canopywc reads ~/.config/canopywc/config.toml, and the installer seeds that file
exactly once. That is right - a config is the user's - but it means a default this
project improves later never reaches anyone who installed before it, and the desktop
keeps a look that was fixed in a release they already have.

There is no record of "the user chose this" versus "we shipped this", so the rule has
to be narrow enough to be safe:

  only [appearance.shadow], and only when all three of its values are still exactly
  what the previous release shipped: enabled = false, softness = 40, offset_y = 8.

That triple is a fingerprint. Change any one of them and this script does nothing -
the user has an opinion about shadows and it is kept. Nothing else in the file is
read as a setting, nothing else is rewritten, and comments and layout are untouched.

    python3 upgrade-appearance.py <shipped-config> <user-config> [--dry-run]

Exit status is always 0: this is housekeeping, not a precondition.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

SECTION = "appearance.shadow"

# What release 2026.11.30 and earlier wrote, verbatim. A config still carrying all
# three was never edited.
PREVIOUS = {
    "enabled": "false",
    "softness": "40",
    "offset_y": "8",
}

KEY = re.compile(r"^(?P<prefix>\s*)(?P<key>[A-Za-z0-9_]+)(?P<sep>\s*=\s*)(?P<value>[^#\n]*?)(?P<rest>\s*(?:#.*)?)(?P<eol>\n?)$")


def section_bounds(lines: list[str]) -> tuple[int, int] | None:
    start = None
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            name = stripped[1:-1].strip()
            if start is not None:
                return start, index
            if name == SECTION:
                start = index + 1
    if start is None:
        return None
    return start, len(lines)


def shipped_shadow(shipped: list[str]) -> dict[str, str]:
    bounds = section_bounds(shipped)
    values: dict[str, str] = {}
    if bounds is None:
        return values
    for line in shipped[bounds[0] : bounds[1]]:
        match = KEY.match(line)
        if match:
            values[match.group("key")] = match.group("value").strip()
    return values


def main(argv: list[str]) -> int:
    args = [argument for argument in argv[1:] if not argument.startswith("--")]
    dry_run = "--dry-run" in argv
    if len(args) != 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: upgrade-appearance.py <shipped-config> <user-config> [--dry-run]", file=sys.stderr)
        return 2

    shipped_path, user_path = Path(args[0]), Path(args[1])
    if not shipped_path.is_file() or not user_path.is_file():
        return 0

    shipped = shipped_path.read_text(encoding="utf-8").splitlines(keepends=True)
    user = user_path.read_text(encoding="utf-8").splitlines(keepends=True)

    bounds = section_bounds(user)
    if bounds is None:
        return 0
    start, end = bounds

    current: dict[str, str] = {}
    positions: dict[str, int] = {}
    for index in range(start, end):
        match = KEY.match(user[index])
        if match:
            current[match.group("key")] = match.group("value").strip()
            positions[match.group("key")] = index

    if any(current.get(key) != value for key, value in PREVIOUS.items()):
        return 0  # edited, or already upgraded

    wanted = shipped_shadow(shipped)
    changed: list[str] = []
    for key in PREVIOUS:
        if key not in wanted or key not in positions:
            continue
        match = KEY.match(user[positions[key]])
        if match is None or match.group("value").strip() == wanted[key]:
            continue
        user[positions[key]] = (
            match.group("prefix") + match.group("key") + match.group("sep") + wanted[key] + match.group("rest")
            + match.group("eol")
        )
        changed.append(f"{key} = {wanted[key]}")

    if not changed:
        return 0
    if dry_run:
        print("would upgrade [appearance.shadow]: " + ", ".join(changed))
        return 0

    temporary = user_path.with_suffix(user_path.suffix + ".new")
    temporary.write_text("".join(user), encoding="utf-8")
    temporary.replace(user_path)
    print("upgraded [appearance.shadow]: " + ", ".join(changed))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
