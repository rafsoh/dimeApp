#!/usr/bin/env python3
"""Fail when a sheet sets half-then-full heights by hand.

A page that opens at half height on iPhone has to open at full height on iPad, as a page sheet (#365).
`halfThenFullSheet()` in app/dime/Utilities/ViewExtension.swift does both.

Usage: python3 tools/check_sheet_detents.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ['app/dime']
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


HOME = "app/dime/Utilities/ViewExtension.swift"
BY_HAND = re.compile(r"\.presentationDetents\([^\n]*(?:SheetDetents\.halfThenFull|\[\s*\.medium\s*,\s*\.large\s*\])")


def problems():
    found = []
    for path, raw in sources():
        if path != HOME:
            found += [where(path, raw, m.start()) for m in BY_HAND.finditer(code(raw))]
    return found


def main():
    found = problems()
    if found:
        print(f"{len(found)} sheet(s) that set half-then-full heights by hand:", file=sys.stderr)
        for item in found:
            print(f"  {item}", file=sys.stderr)
        print('Fix: use .halfThenFullSheet() from app/dime/Utilities/ViewExtension.swift, which also opens the sheet at full height on iPad.', file=sys.stderr)
        return 1
    print('Sheet heights check OK')
    return 0


if __name__ == "__main__":
    sys.exit(main())
