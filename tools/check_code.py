#!/usr/bin/env python3
"""Fail when app code writes by hand something Dime has one shared way to do. Each rule's message says what to write.

Usage: python3 tools/check_code.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"dimeTests", "dimeUITests", "DimeMacUITests", "dime.xcodeproj", "Localizations"}


def sources(folder):
    """(path from the repo root, text without // comments) of each Swift file. Line numbers are kept."""
    for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, folder)):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP)
        for filename in sorted(filenames):
            if filename.endswith(".swift"):
                path = os.path.join(dirpath, filename)
                with open(path, encoding="utf-8") as file:
                    text = re.sub(r"(?m)(?:^|(?<=[ \t]))//.*$", lambda m: " " * len(m.group(0)), file.read())
                yield os.path.relpath(path, ROOT).replace(os.sep, "/"), text


def where(path, text, offset):
    line = text.count("\n", 0, offset) + 1
    return f"{path}:{line}: {text.splitlines()[line - 1].strip()}"


def matches(folder, pattern, home=None):
    """Everywhere `pattern` is used in `folder`, other than in `home`, where the shared way is written."""
    return [where(path, text, m.start()) for path, text in sources(folder) if path != home for m in re.finditer(pattern, text)]


def spelled_out_month_starts():
    found = matches("app", r"\bstartDay:\s*monthStartDaySetting\(\)\s*[,)]|\bgetStartOfMonth\(startDay:\s*UserDefaults")
    for path, text in sources("app"):
        for m in re.finditer(r'let (\w+) = UserDefaults[^\n]*forKey: "firstDayOfMonth"', text):
            call = re.compile(rf"\bgetStartOfMonth\(startDay:\s*{m.group(1)}\)").search(text, m.end(), m.end() + 300)
            if call:
                found.append(where(path, text, call.start()))
    return found


def repeated_settings():
    seen = {}
    for path, text in sources("app/DimeMac"):
        for m in re.finditer(r'@AppStorage\(\s*("[^"]+"|[A-Za-z][\w.]*)', text):
            seen.setdefault(m.group(1), []).append(where(path, text, m.start()))
    return [place for places in seen.values() if len(places) > 1 for place in places]


RULES = [
    ("try! crashes the app on an error. Use do/catch, or guard let ... = try? with a safe fallback.",
     lambda: matches("app", r"\btry!\s")),
    ("Leave startDay out, as in getStartOfMonth(): it defaults to the start of month setting.",
     spelled_out_month_starts),
    ("Use .halfThenFullSheet(), which also opens the sheet at full height on iPad.",
     lambda: matches("app/dime", r"\.presentationDetents\([^\n]*(?:SheetDetents\.halfThenFull|\[\s*\.medium\s*,\s*\.large\s*\])", home="app/dime/Utilities/ViewExtension.swift")),
    ("Edit a transaction with EntryEditor(transaction:), which opens balance adjustments in their own sheet, and adjust a balance with .balanceAdjustmentSheet(_:account:).",
     lambda: matches("app/dime", r"(?<![\w.])(?:TransactionView\(toEdit:\s*(?!\s*nil\b)|BalanceAdjustmentView\()", home="app/dime/Views/BalanceAdjustmentView.swift")),
    ("Declare a setting several Mac views read once, as a StoredSetting in app/DimeMac/Theme.swift, and read it with @AppStorage(.name). For income tracking use @TracksIncome.",
     repeated_settings),
]


def main():
    failed = False
    for fix, find in RULES:
        found = find()
        if found:
            failed = True
            print(fix, *(f"  {item}" for item in found), sep="\n", file=sys.stderr)
    if not failed:
        print("Code checks OK")
    return failed


if __name__ == "__main__":
    sys.exit(main())
