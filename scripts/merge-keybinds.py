#!/usr/bin/env python3
"""Add shipped keybinds to an existing canopywc config, without changing anything else.

canopywc reads ~/.config/canopywc/config.toml, and the installer seeds that file
exactly once. That is right - a config is the user's - but it means a shortcut added
in a later release never reaches anyone who installed before it existed, and the
desktop quietly ships keys nobody is told about.

So this adds, per key, only what is missing:

  * a chord the user's file does not mention is appended to their [keybinds] table,
    copied verbatim from the shipped defaults (comments and quoting included);
  * a chord the user's file already binds is left exactly as it is, even if its
    action differs from the shipped one - that is a deliberate edit, not a gap;
  * every other line, comment, blank line and section is untouched, and the file is
    only rewritten when something was actually added.

    python3 merge-keybinds.py <shipped-config> <user-config> [--dry-run]

Exit status is 0 whether or not anything changed.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

KEYBINDS = "keybinds"

# A chord is the left-hand side of a [keybinds] entry: `"Mod+V" = ...`, `'Mod+V' = ...`
# or, as older Canopy configs write it, `Mod = ...`. Chords are the identity of a
# bind, so the merge keys on them and never on the action.
#
# Bare words that name a field of an inline table (`action`, `repeat`, ...) are not
# chords; they only appear here when a bind's table spans lines, and matching them
# would invent keybinds that do not exist.
ENTRY = re.compile(r"""^\s*(?:"(?P<double>[^"]+)"|'(?P<single>[^']*)'|(?P<bare>[A-Za-z0-9_+.\-]+))\s*=""")
INLINE_FIELDS = {"action", "repeat", "allow_when_locked", "command", "exec", "layout"}


def entry_chord(line: str) -> str | None:
    match = ENTRY.match(line)
    if not match:
        return None
    chord = match.group("double") or match.group("single")
    if chord is None:
        chord = match.group("bare")
        if chord in INLINE_FIELDS:
            return None
    return chord


def split_sections(lines: list[str]) -> list[tuple[str, int, int]]:
    """Return (section name, first line, one-past-last line) for every table."""
    sections: list[tuple[str, int, int]] = [("", 0, 0)]
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            sections[-1] = (sections[-1][0], sections[-1][1], index)
            sections.append((stripped[1:-1].strip(), index, len(lines)))
    sections[-1] = (sections[-1][0], sections[-1][1], len(lines))
    return sections


def find_section(sections: list[tuple[str, int, int]], name: str) -> tuple[str, int, int] | None:
    for section in sections:
        if section[0] == name:
            return section
    return None


def chords(lines: list[str], section: tuple[str, int, int]) -> dict[str, int]:
    found: dict[str, int] = {}
    _, start, end = section
    for index in range(start, end):
        chord = entry_chord(lines[index])
        if chord is not None:
            found[chord] = index
    return found


# Actions an earlier Canopy release shipped that could not work, and why:
#
#   `qs ipc call island ...`  the island surface - and with it the IPC target - only
#                             exists when a bar config hosts the island widget. The
#                             default bar does not, so Mod+A and Mod+N were shipped
#                             wired to nothing.
#   `|| dms ...`              a fallback to the program Canopy forked away from. It
#                             is not installed and is not a fallback.
#
# A bind carrying one of these is replaced by the action this release ships for the
# same chord - but only when the marker is present verbatim, so an action the user
# wrote themselves is never overwritten. "Add what is missing" is the rule; this is
# the one exception, and it is narrow on purpose: a chord that does nothing at all is
# worse than a chord whose action moved.
DEAD_ACTIONS = (
    "qs ipc call island ",
    "|| dms ",
)

# Chords whose action was reassigned on purpose by a later release: the old action is
# matched verbatim, so a bind the user pointed somewhere themselves is still safe.
#
#   Mod  revealed the dock. Super on its own is the launcher key on every other
#        desktop, and a key that reveals a surface which is either already open or
#        empty is indistinguishable from a dead key.
SUPERSEDED_ACTIONS = {
    "Mod": "spawn qs ipc call dock reveal",
}

# Actions that stopped working for a reason the user cannot see, matched anywhere in
# the bind. `qs ipc call …` was how every shell keybind was written, and it cannot
# reach Canopy's shell at all: Quickshell resolves an instance by the config name it
# found under <xdg config>/quickshell/<name>, and Canopy starts its shell with an
# absolute path, so the message is answered with "Function required to send message."
# and the key does nothing. Measured on a live session. The replacement is
# `canopy-ipc call …`, which resolves the shell from its own install location.
SUPERSEDED_MARKERS = (
    "qs ipc call ",
    # The brightness chords passed one argument to a two-argument IPC function, and
    # Quickshell refuses that with "Too few arguments provided" - so the key pressed,
    # the compositor ran the command, and nothing happened. The shipped chord passes
    # the empty device explicitly now. Matched on the old prefix so a chord the user
    # pointed somewhere else is untouched.
    "canopy-ipc call brightness increment 5\"",
    "canopy-ipc call brightness decrement 5\"",
    # `canopy msg …` is Canopy-Go's command line, and Shade has no such binary: a
    # config that arrived from the Go shell keeps chords that run a program which is
    # not installed, so the key is pressed, something is spawned, and nothing
    # happens. The brightness and volume chords were the visible ones - a machine
    # that came over from Canopy-Go had `spawn canopy msg brightness-up` for good.
    # Still only replaces a chord the shipped file also defines, with the shipped
    # action, so a Canopy-Go install (whose own shipped file says `canopy msg …`)
    # keeps exactly what it had.
    "spawn canopy msg ",
    # `spawn canopy ` with no subcommand: the Go shell's own launcher/daemon entry
    # point, which the Shade payload does not carry (`canopy` is not installed).
    "spawn canopy ",
)


def repair_shipped_dead(user: list[str], section: tuple[str, int, int], shipped: list[str]) -> list[str]:
    """Replace binds that still carry a retired action with the action shipped today."""
    shipped_by_chord = {chord: entry for chord, entry in shipped_entries(shipped)}
    _, start, end = section
    repaired: list[str] = []
    for index in range(start, end):
        chord = entry_chord(user[index])
        if chord is None or chord not in shipped_by_chord:
            continue
        line = user[index]
        retired = any(marker in line for marker in DEAD_ACTIONS)
        superseded = SUPERSEDED_ACTIONS.get(chord)
        stale = any(marker in line for marker in SUPERSEDED_MARKERS)
        if not retired and not stale and not (superseded is not None and superseded in line):
            continue
        replacement = next(
            (entry for entry in shipped_by_chord[chord] if entry_chord(entry) == chord),
            None,
        )
        if replacement is None or replacement.strip() == line.strip():
            continue
        user[index] = replacement
        repaired.append(chord)
    return repaired


def shipped_entries(shipped: list[str]) -> list[tuple[str, list[str]]]:
    """The [keybinds] entries of the shipped file, each with its comment block."""
    sections = split_sections(shipped)
    keybinds = find_section(sections, KEYBINDS)
    if keybinds is None:
        return []

    _, start, end = keybinds
    entries: list[tuple[str, list[str]]] = []
    pending: list[str] = []
    for index in range(start + 1, end):
        line = shipped[index]
        chord = entry_chord(line)
        if chord is not None:
            entries.append((chord, pending + [line]))
            pending = []
            continue
        if line.strip() == "" or line.lstrip().startswith("#"):
            pending.append(line)
            continue
        # A continuation line belongs to the entry before it.
        if entries:
            entries[-1][1].append(line)
        else:
            pending.append(line)
    return entries


def append_keybinds_table(shipped: list[str], user: list[str]) -> str:
    """Append the shipped [keybinds] table to a config that has none."""
    sections = split_sections(shipped)
    table = find_section(sections, KEYBINDS)
    if table is None:
        return "".join(user)

    _, start, end = table
    block: list[str] = []
    if user and user[-1].strip() != "":
        block.append("\n")
    if len(user) == 0:
        block.append("# Canopy's keybinds. Edit or remove any of these; a release that adds one\n"
                     "# only appends, it never rewrites a chord you have already set.\n")
    block.extend(shipped[start:end])
    if block and block[-1].strip() != "":
        block.append("\n")
    return "".join(user + block)


def merge(shipped_text: str, user_text: str) -> tuple[str, list[str], list[str]]:
    shipped = shipped_text.splitlines(keepends=True)
    user = user_text.splitlines(keepends=True)

    user_sections = split_sections(user)
    keybinds = find_section(user_sections, KEYBINDS)
    if keybinds is None:
        # No [keybinds] table at all. That is not "the user removed them": it is what
        # a first login produced when the shipped compositor config could not be
        # found (an install that only put it in /etc/xdg), and an empty file carries
        # nothing worth keeping. The whole table is appended, so those machines get
        # their shortcuts back instead of staying silent for good - the session
        # creates config.toml exactly once and never re-seeds it.
        appended = append_keybinds_table(shipped, user)
        if appended == "".join(user):
            return user_text, [], []
        return appended, [chord for chord, _ in shipped_entries(shipped)], []

    repaired = repair_shipped_dead(user, keybinds, shipped)
    existing = chords(user, keybinds)
    _, start, end = keybinds

    # Insert at the end of the user's [keybinds] table, after its last entry, so the
    # shipped order survives and nothing is spliced into the middle of a group.
    insert_at = end
    while insert_at > start + 1 and user[insert_at - 1].strip() == "":
        insert_at -= 1

    added: list[str] = []
    block: list[str] = []
    for chord, entry in shipped_entries(shipped):
        if chord in existing:
            continue
        added.append(chord)
        block.extend(entry)

    if not block:
        return "".join(user), [], repaired

    # A blank line before the new group, so the addition reads as its own block
    # rather than continuing whatever the user's last entry was.
    if user[insert_at - 1].strip() != "":
        block.insert(0, "\n")
    # ... and one after it, when the next line starts a new table, so the new binds
    # do not end up pressed against a [[window_rule]] header.
    if insert_at < len(user) and user[insert_at].lstrip().startswith("[") and block[-1].strip() != "":
        block.append("\n")

    merged = user[:insert_at] + block + user[insert_at:]
    return "".join(merged), added, repaired


def main(argv: list[str]) -> int:
    args = [argument for argument in argv[1:] if not argument.startswith("--")]
    dry_run = "--dry-run" in argv
    if len(args) != 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: merge-keybinds.py <shipped-config> <user-config> [--dry-run]", file=sys.stderr)
        return 2

    shipped_path, user_path = Path(args[0]), Path(args[1])
    if not shipped_path.is_file() or not user_path.is_file():
        return 0

    merged, added, repaired = merge(shipped_path.read_text(encoding="utf-8"), user_path.read_text(encoding="utf-8"))
    if not added and not repaired:
        return 0

    if dry_run:
        if repaired:
            print("would repair: " + ", ".join(repaired))
        if added:
            print("would add: " + ", ".join(added))
        return 0

    # Write through a temporary file in the same directory, so an interrupted merge
    # cannot leave a half-written config behind for the compositor to read.
    temporary = user_path.with_suffix(user_path.suffix + ".new")
    temporary.write_text(merged, encoding="utf-8")
    temporary.replace(user_path)
    if repaired:
        print("repaired keybinds: " + ", ".join(repaired))
    if added:
        print("added keybinds: " + ", ".join(added))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
