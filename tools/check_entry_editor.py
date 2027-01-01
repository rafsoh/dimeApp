#!/usr/bin/env python3
"""Fail when a screen opens the transaction editor or the balance adjustment sheet by hand.

`EntryEditor` picks the right sheet for a transaction: a balance adjustment opened in `TransactionView` would be
edited as an ordinary entry. `balanceAdjustmentSheet(_:account:)` presents a new adjustment. Both are in
app/dime/Views/BalanceAdjustmentView.swift.

Usage: python3 tools/check_entry_editor.py [repo_root]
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


HOME = "app/dime/Views/BalanceAdjustmentView.swift"
BY_HAND = re.compile(r"(?<![\w.])(?:TransactionView\(toEdit:\s*(?!\s*nil\b)|BalanceAdjustmentView\()")


def problems():
    found = []
    for path, raw in sources():
        if path != HOME:
            found += [where(path, raw, m.start()) for m in BY_HAND.finditer(code(raw))]
    return found


def main():
    found = problems()
    if found:
        print(f"{len(found)} editor sheet(s) opened by hand:", file=sys.stderr)
        for item in found:
            print(f"  {item}", file=sys.stderr)
        print('Fix: edit a transaction with EntryEditor(transaction:), and adjust a balance with .balanceAdjustmentSheet(_:account:) (app/dime/Views/BalanceAdjustmentView.swift).', file=sys.stderr)
        return 1
    print('Entry editor check OK')
    return 0


if __name__ == "__main__":
    sys.exit(main())
