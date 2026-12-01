#!/usr/bin/env python3
"""Carry an improved default forward when the user never touched it.

canopywc reads ~/.config/canopywc/config.toml, and the installer seeds that file
exactly once. That is right - a config is the user's - but it means a default this
project improves later never reaches anyone who installed before it, and the desktop
keeps a look that was fixed in a release they already have.

There is no record of "the user chose this" versus "we shipped this", so every
migration below is fingerprinted: it applies only when the values it touches are
still *exactly* what an earlier release wrote. Change any one of them and that
section is left alone, because that is an opinion about the thing being changed.

Nothing outside a matching section is read as a setting, and comments, layout and
every other line survive untouched.

    python3 upgrade-appearance.py <shipped-config> <user-config> [--dry-run]

Exit status is always 0: this is housekeeping, not a precondition.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# section -> the values an earlier release shipped. All must still be present, and
# equal, for that migration to run.
MIGRATIONS: dict[str, dict[str, str]] = {
    # Shadows: shipped off (softness 40, offset 8) up to 2026.11.30. Flat windows read
    # as pasted onto the wallpaper, so they are on now.
    "appearance.shadow": {
        "enabled": "false",
        "softness": "40",
        "offset_y": "8",
    },
    # Blur: also off, and with a third pass. Two passes is the same look for one render
    # target less, and the mica effect is the point of the theme.
    "appearance.blur": {
        "enabled": "false",
        "passes": "3",
        "radius": "8",
    },
    # Title bar: an opaque fill cannot show the blur behind it.
    "colors.title_bar": {
        "background": "#1E1C29FF",
    },
}

# A value is either a quoted string - which may contain '#', because hex colours do -
# or bare text up to the comment marker. Without the quoted branch the parser stops at
# the first '#' and reads `#1E1C29FF` as a comment.
KEY = re.compile(
    r'^(?P<prefix>\s*)(?P<key>[A-Za-z0-9_]+)(?P<sep>\s*=\s*)'
    r'(?P<value>"[^"]*"|\'[^\']*\'|[^#\n]*?)(?P<rest>\s*(?:#.*)?)(?P<eol>\n?)$'
)


def section_bounds(lines: list[str], name: str) -> tuple[int, int] | None:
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


def unquote(value: str) -> str:
    """`"#1E1C29FF"` and `#1E1C29FF` are the same setting; compare the value, not its syntax."""
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return value


def values_in(lines: list[str], bounds: tuple[int, int]) -> tuple[dict[str, str], dict[str, int]]:
    values: dict[str, str] = {}
    positions: dict[str, int] = {}
    for index in range(bounds[0], bounds[1]):
        match = KEY.match(lines[index])
        if match:
            values[match.group("key")] = unquote(match.group("value").strip())
            positions[match.group("key")] = index
    return values, positions


def migrate_section(shipped: list[str], user: list[str], section: str, previous: dict[str, str]) -> list[str]:
    """Rewrite one section in place; returns the "section.key = value" strings changed."""
    bounds = section_bounds(user, section)
    if bounds is None:
        return []
    current, positions = values_in(user, bounds)
    if any(current.get(key) != value for key, value in previous.items()):
        return []  # edited, migrated already, or never ours

    shipped_bounds = section_bounds(shipped, section)
    if shipped_bounds is None:
        return []
    wanted, _ = values_in(shipped, shipped_bounds)

    changed: list[str] = []
    for key in previous:
        if key not in wanted or key not in positions:
            continue
        match = KEY.match(user[positions[key]])
        if match is None or unquote(match.group("value").strip()) == wanted[key]:
            continue
        # Keep the quoting the file already used: a hex colour has to stay in quotes.
        raw = match.group("value").strip()
        token = (raw[0] + wanted[key] + raw[0]) if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in "\"'" else wanted[key]
        user[positions[key]] = (
            match.group("prefix")
            + match.group("key")
            + match.group("sep")
            + token
            + match.group("rest")
            + match.group("eol")
        )
        changed.append(f"{section}.{key} = {wanted[key]}")
    return changed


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

    changed: list[str] = []
    for section, previous in MIGRATIONS.items():
        changed.extend(migrate_section(shipped, user, section, previous))

    if not changed:
        return 0
    if dry_run:
        print("would upgrade: " + ", ".join(changed))
        return 0

    temporary = user_path.with_suffix(user_path.suffix + ".new")
    temporary.write_text("".join(user), encoding="utf-8")
    temporary.replace(user_path)
    print("upgraded: " + ", ".join(changed))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
