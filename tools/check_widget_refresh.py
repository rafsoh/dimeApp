#!/usr/bin/env python3
"""Fail when a data-backed widget provider forgets to call `refreshRecordsForWidget()`.

iOS keeps the widget extension process alive between timeline reloads, so `DataController.shared`'s
view context keeps stale in-memory objects after the main app adds or edits records unless
`DataController.shared.refreshRecordsForWidget()` runs before loading widget entries.

Usage: python3 tools/check_widget_refresh.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WIDGET_DIR = os.path.join(ROOT, "app", "ExpenditureWidget")

PROVIDER_DECL = re.compile(r"\b(?:struct|class|actor)\s+(\w+)\s*:\s*[^{]*\b(?:AppIntentTimelineProvider|IntentTimelineProvider|TimelineProvider)\b")
USES_STORE = re.compile(r"\bDataController\.shared\b|\bBudgetWidgetData\.(?:category|overall)\b")
CALLS_REFRESH = re.compile(r"\.refreshRecordsForWidget\s*\(\s*\)")


def strip_comments(source: str) -> str:
    """Remove Swift // and /* */ comments while preserving newlines."""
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


def check_widgets(widget_dir: str) -> tuple[list[str], int]:
    violations = []
    checked = 0
    if not os.path.isdir(widget_dir):
        raise SystemExit(f"Directory not found: {widget_dir}")
    for name in sorted(os.listdir(widget_dir)):
        if not name.endswith(".swift"):
            continue
        path = os.path.join(widget_dir, name)
        rel = os.path.relpath(path, ROOT)
        cleaned = strip_comments(open(path, encoding="utf-8").read())
        providers = PROVIDER_DECL.findall(cleaned)
        if not providers:
            continue
        if not USES_STORE.search(cleaned):
            continue
        checked += len(providers)
        if not CALLS_REFRESH.search(cleaned):
            violations.append(f"{rel} ({', '.join(providers)}): reads DataController without calling refreshRecordsForWidget()")
    return violations, checked


def main() -> int:
    violations, checked = check_widgets(WIDGET_DIR)
    if violations:
        print(
            f"{len(violations)} data-backed widget provider(s) do not refresh the Core Data context. "
            "Call DataController.shared.refreshRecordsForWidget() before reading records "
            "(see app/dime/Data/DataController.swift):",
            file=sys.stderr,
        )
        for item in violations:
            print(f"  {item}", file=sys.stderr)
        return 1
    print(f"Widget refresh check OK: {checked} data-backed provider(s) refresh Core Data")
    return 0


if __name__ == "__main__":
    sys.exit(main())
