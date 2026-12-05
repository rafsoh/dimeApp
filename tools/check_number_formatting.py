#!/usr/bin/env python3
"""Fail when user-facing iOS code formats numbers with C-style `%f` format specifiers.

C-style `specifier: "%.2f"` and `String(format: "%.2f", ...)` hardcode `.` as the decimal separator
and omit locale grouping (e.g. showing `767.31` instead of `767,31` in Spain, Germany, or France).
Use `.formatted(.number.precision(.fractionLength(...)))`, `CachedFormatter.decimal(...)`, or
`MoneyFormatter.string(...)` instead.

Machine-format files that intentionally require ASCII `.` decimals (CSV export and the internal
number-pad/calculator digit buffer) are allowlisted explicitly below.

Usage: python3 tools/check_number_formatting.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP_DIR = os.path.join(ROOT, "app")
SKIP_DIRS = {"dimeTests", "dime.xcodeproj", "Localizations"}

# Files that intentionally produce ASCII "." decimals for machine formats or internal digit buffers.
ALLOWED_STRING_FORMAT_FILES = {
    os.path.join("app", "dime", "Utilities", "CSVImport.swift"),
    os.path.join("app", "dime", "Data", "CurrencyPreferences.swift"),
}

# SwiftUI interpolation specifier (e.g. `Text("\(n, specifier: "%.2f")")`).
SPECIFIER_FLOAT = re.compile(r"\bspecifier\s*:\s*[^\n]*%[0-9.*\\()A-Za-z_]*[fFeEgGaA]")
# String(format: "%.2f", ...) or String(format: "%.\(digits)f", ...).
STRING_FORMAT_FLOAT = re.compile(r"\bString\s*\(\s*format\s*:\s*\"[^\"]*%[0-9.*\\()A-Za-z_]*[fFeEgGaA][^\"]*\"")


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
                if SPECIFIER_FLOAT.search(clean_line):
                    violations.append(f"{rel}:{lineno}: {raw_line.strip()}")
                elif rel not in ALLOWED_STRING_FORMAT_FILES and STRING_FORMAT_FLOAT.search(clean_line):
                    violations.append(f"{rel}:{lineno}: {raw_line.strip()}")
    return violations


def main() -> int:
    violations = check_repo(APP_DIR)
    if violations:
        print(
            f"{len(violations)} unlocalized float format(s) found. "
            "Use .formatted(.number.precision(.fractionLength(...))), CachedFormatter.decimal(...), "
            "or MoneyFormatter.string(...) so decimals follow the user's locale:",
            file=sys.stderr,
        )
        for item in violations:
            print(f"  {item}", file=sys.stderr)
        return 1
    print("Number formatting check OK: 0 violations")
    return 0


if __name__ == "__main__":
    sys.exit(main())
