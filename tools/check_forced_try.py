#!/usr/bin/env python3
"""Fail when app code uses `try!`, which crashes the app on any error.

Handle the error with `do`/`catch` or `guard let ... = try?`, as ReceiptScanner.swift and
TransactionSearchQuery.swift do for regular expressions. Tests may use `try!`.

Usage: python3 tools/check_forced_try.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ['app']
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


FORCED = re.compile(r"\btry!\s")


def problems():
    return [where(path, raw, m.start()) for path, raw in sources() for m in FORCED.finditer(code(raw))]


def main():
    found = problems()
    if found:
        print(f"{len(found)} use(s) of try!, which crashes the app on an error:", file=sys.stderr)
        for item in found:
            print(f"  {item}", file=sys.stderr)
        print('Fix: handle the error with do/catch, or with guard let ... = try? and a safe fallback (see ReceiptScanner.swift).', file=sys.stderr)
        return 1
    print('Forced try check OK')
    return 0


if __name__ == "__main__":
    sys.exit(main())
