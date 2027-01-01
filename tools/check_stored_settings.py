#!/usr/bin/env python3
"""Fail when two places in the Mac app spell out the same `@AppStorage` key and default.

Copies drift apart: one view gets a new default or store and the others keep the old one. A setting more than one
view reads is declared once as a `StoredSetting` in app/DimeMac/Theme.swift.

Usage: python3 tools/check_stored_settings.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ['app/DimeMac']
SKIP = {'dimeTests', 'dimeUITests', 'DimeMacUITests', 'dime.xcodeproj', 'Localizations'}


def sources():
    """(path from the repo root, text) of each Swift file."""
    for folder in FOLDERS:
        for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, folder)):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP)
            for filename in sorted(filenames):
                if filename.endswith(".swift"):
                    path = os.path.join(dirpath, filename)
                    with open(path, encoding="utf-8") as file:
                        yield os.path.relpath(path, ROOT).replace(os.sep, "/"), file.read()


def code(text):
    """The text with whole-line and trailing // comments blanked, keeping line numbers."""
    return re.sub(r"(?m)(?:^|(?<=[ \t]))//.*$", lambda m: " " * len(m.group(0)), text)


def where(path, text, offset):
    line = text.count("\n", 0, offset) + 1
    return f"{path}:{line}: {text.splitlines()[line - 1].strip()}"


DECLARED = re.compile(r'@AppStorage\(\s*("[^"]+"|[A-Za-z][\w.]*)')


def problems():
    seen = {}
    for path, raw in sources():
        for m in DECLARED.finditer(code(raw)):
            seen.setdefault(m.group(1), []).append(where(path, raw, m.start()))
    return [f"{key} is declared {len(places)} times:\n    " + "\n    ".join(places) for key, places in sorted(seen.items()) if len(places) > 1]


def main():
    found = problems()
    if found:
        print(f"{len(found)} setting(s) declared more than once:", file=sys.stderr)
        for item in found:
            print(f"  {item}", file=sys.stderr)
        print('Fix: declare each once as a StoredSetting in app/DimeMac/Theme.swift and read it with @AppStorage(.name) private var value: Type. For income tracking use @TracksIncome.', file=sys.stderr)
        return 1
    print('Stored settings check OK')
    return 0


if __name__ == "__main__":
    sys.exit(main())
