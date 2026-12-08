#!/usr/bin/env python3
"""Fail when production iOS code swallows Core Data fetch or count errors with `try?`.

Silent `try? context.fetch(...)` and `try? context.count(for:)` turn a broken read into [] or 0,
making a store error look like missing data and hiding it from Sentry. Use
`NSManagedObjectContext.fetchReportingFailure(_:)`, `NSManagedObjectContext.countReportingFailure(for:)`,
or `DataController.results(for:)` (defined in app/dime/Data/DataIntegrityLog.swift and DataController.swift).

Usage: python3 tools/check_silent_fetches.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP_DIR = os.path.join(ROOT, "app")
SKIP_DIRS = {"dimeTests", "dime.xcodeproj", "Localizations"}

SILENT_READ = re.compile(r"\btry\?\s+[^;\n]*?\.(?:fetch\s*\(|count\s*\(\s*for:)")


def strip_comments(source: str) -> str:
    """Remove Swift // and /* */ comments while preserving newlines for line numbers."""
    out = []
    i = 0
    n = len(source)
    in_string = False
    block_depth = 0
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                out.append("  ")
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                out.append("  ")
                i += 2
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
        elif in_string:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(nxt)
                i += 2
            else:
                if ch == '"':
                    in_string = False
                i += 1
        else:
            if ch == '"':
                in_string = True
                out.append(ch)
                i += 1
            elif ch == "/" and nxt == "/":
                while i < n and source[i] != "\n":
                    out.append(" ")
                    i += 1
            elif ch == "/" and nxt == "*":
                block_depth = 1
                out.append("  ")
                i += 2
            else:
                out.append(ch)
                i += 1
    return "".join(out)


def check_repo(app_dir: str) -> list[str]:
    violations = []
    if not os.path.isdir(app_dir):
        raise SystemExit(f"Directory not found: {app_dir}")
    for dirpath, dirnames, filenames in os.walk(app_dir):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            if not name.endswith(".swift"):
                continue
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, ROOT)
            raw = open(path, encoding="utf-8").read()
            cleaned = strip_comments(raw)
            for lineno, (clean_line, raw_line) in enumerate(zip(cleaned.splitlines(), raw.splitlines()), 1):
                if SILENT_READ.search(clean_line):
                    violations.append(f"{rel}:{lineno}: {raw_line.strip()}")
    return violations


def main() -> int:
    violations = check_repo(APP_DIR)
    if violations:
        print(
            f"{len(violations)} silent Core Data read(s) found. "
            "Use context.fetchReportingFailure(_:), context.countReportingFailure(for:), "
            "or DataController.results(for:) instead (see app/dime/Data/DataIntegrityLog.swift):",
            file=sys.stderr,
        )
        for item in violations:
            print(f"  {item}", file=sys.stderr)
        return 1
    print("Silent Core Data reads check OK: 0 violations")
    return 0


if __name__ == "__main__":
    sys.exit(main())
