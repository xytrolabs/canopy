#!/usr/bin/env python3
"""Rebrand visible copy in the Shade fork: DMS / Dank -> Canopy.

Only quoted display text is touched. Identifiers, file names, config paths,
DBus names and URLs are left alone, because renaming those breaks the fork
without changing anything a person can read on screen.
"""
import re
import sys
from pathlib import Path

ROOT = Path("/run/media/raf/Z/Willow-Canopy/products/canopy/shade/quickshell")

BRANDS = [
    ("DankMaterialShell", "Canopy"),
    ("Dank Linux", "Canopy"),
    ("danklinux", "Canopy"),
    ("DankShell", "Canopy"),
    ("DankBar", "Canopy"),
    ("Dank Dash", "Canopy"),
    ("DankDash", "Canopy"),
    ("Dank", "Canopy"),
    ("dank", "canopy"),
    ("DMS", "Canopy"),
]

# Lines that put text on screen, or source strings for I18n.
VISIBLE = re.compile(
    r'(text|label|title|subtitle|description|name|hint|tooltip|placeholderText'
    r'|message|notes|blurb|summary|header|caption|heading)\s*:\s*"'
    r'|I18n\.tr\('
)

STRING = re.compile(r'"(?:[^"\\]|\\.)*"')


def rebrand_copy(text: str) -> str:
    for old, new in BRANDS:
        text = text.replace(old, new)
    return text


def process_qml_js(path: Path) -> int:
    src = path.read_text(encoding="utf-8")
    out = []
    changed = 0
    for line in src.splitlines(keepends=True):
        if VISIBLE.search(line) and re.search(r"DMS|Dank|dank", line):
            new_line, n = STRING.subn(lambda m: rebrand_copy(m.group(0)), line)
            if n:
                changed += 1
                out.append(new_line)
                continue
        out.append(line)
    if changed:
        path.write_text("".join(out), encoding="utf-8")
    return changed


def process_json(path: Path) -> int:
    src = path.read_text(encoding="utf-8")
    if not re.search(r"DMS|Dank|dank", src):
        return 0
    new = rebrand_copy(src)
    if new != src:
        path.write_text(new, encoding="utf-8")
        return 1
    return 0


def main() -> int:
    qml_files = json_files = qml_lines = json_changed = 0
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        # matugen templates are not copy: `dank16` is the palette name the
        # matugen context exposes, and renaming it makes every template
        # resolve to nothing.
        if "matugen" in path.parts:
            continue
        suffix = path.suffix.lower()
        try:
            if suffix in (".qml", ".js"):
                n = process_qml_js(path)
                if n:
                    qml_files += 1
                    qml_lines += n
            elif suffix == ".json":
                json_files += 1
                json_changed += process_json(path)
        except UnicodeDecodeError:
            continue
    print(f"qml/js files touched: {qml_files} ({qml_lines} lines)")
    print(f"json files: {json_changed} of {json_files} touched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
