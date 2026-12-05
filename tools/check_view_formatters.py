#!/usr/bin/env python3
"""Fail when a screen, widget, or shortcut builds its own DateFormatter or NumberFormatter.

Creating one per row held the main thread for seconds (DIME-IOS-A). Format through
CachedFormatter in app/dime/Data/CurrencyPreferences.swift, which keeps one formatter per
configuration and drops them when the locale or time zone changes.

Usage: python3 tools/check_view_formatters.py [repo_root]
"""

import os
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCOPED = (
    os.path.join("app", "dime", "Views"),
    os.path.join("app", "dime", "Components"),
    os.path.join("app", "ExpenditureWidget"),
    os.path.join("app", "dime", "Shortcuts"),
)
CONSTRUCTOR = ("NumberFormatter()", "DateFormatter()")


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


def check_repo(root: str) -> list[str]:
    violations = []
    for relative in SCOPED:
        directory = os.path.join(root, relative)
        if not os.path.isdir(directory):
            continue
        for dirpath, _, filenames in os.walk(directory):
            for name in sorted(filenames):
                if not name.endswith(".swift"):
                    continue
                path = os.path.join(dirpath, name)
                rel = os.path.relpath(path, root)
                raw = open(path, encoding="utf-8").read()
                cleaned = strip_comments(raw)
                for lineno, (clean_line, raw_line) in enumerate(zip(cleaned.splitlines(), raw.splitlines()), 1):
                    if any(token in clean_line for token in CONSTRUCTOR):
                        violations.append(f"{rel}:{lineno}: {raw_line.strip()}")
    return violations


def main() -> int:
    violations = check_repo(ROOT)
    if violations:
        print(
            f"{len(violations)} uncached formatter(s) in screens, widgets, or shortcuts. "
            "Use CachedFormatter in app/dime/Data/CurrencyPreferences.swift "
            "(a new DateFormatter or NumberFormatter per row hung the main thread, DIME-IOS-A):",
            file=sys.stderr,
        )
        for item in violations:
            print(f"  {item}", file=sys.stderr)
        return 1
    print("View formatter check OK: screens, widgets, and shortcuts use CachedFormatter")
    return 0


if __name__ == "__main__":
    sys.exit(main())
