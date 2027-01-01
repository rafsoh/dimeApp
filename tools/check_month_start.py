#!/usr/bin/env python3
"""Fail when a call spells out the start of month that the function already defaults to.

`getStartOfMonth`, `monthPeriodStart(after:)`, `monthPeriodNamedMonth` and `yearMonthBarStarts` in
app/dime/Data/DataController.swift read the start of month setting themselves when `startDay` is left out.

Usage: python3 tools/check_month_start.py [repo_root]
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


SPELLED_OUT = re.compile(r"\bstartDay:\s*monthStartDaySetting\(\)\s*[,)]")
READ_BY_HAND = re.compile(r"\bgetStartOfMonth\(startDay:\s*UserDefaults")
READ_INTO = re.compile(r'let (\w+) = UserDefaults[^\n]*forKey: "firstDayOfMonth"')


def problems():
    found = []
    for path, raw in sources():
        text = code(raw)
        for pattern in (SPELLED_OUT, READ_BY_HAND):
            found += [where(path, raw, m.start()) for m in pattern.finditer(text)]
        for m in READ_INTO.finditer(text):
            call = re.compile(rf"\bgetStartOfMonth\(startDay:\s*{m.group(1)}\)").search(text, m.end(), m.end() + 300)
            if call:
                found.append(where(path, raw, call.start()))
    return found


def main():
    found = problems()
    if found:
        print(f"{len(found)} call(s) that spell out the start of month:", file=sys.stderr)
        for item in found:
            print(f"  {item}", file=sys.stderr)
        print('Fix: leave the argument out, as in getStartOfMonth(). These functions default to monthStartDaySetting() (app/dime/Data/DataController.swift).', file=sys.stderr)
        return 1
    print('Start of month check OK')
    return 0


if __name__ == "__main__":
    sys.exit(main())
