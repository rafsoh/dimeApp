#!/usr/bin/env python3
"""Fail when anything but the singleton constructs DataController.

A second DataController opens the store again. The app, widgets, and shortcuts share
DataController.shared. init is private; this check also rejects the constructor left in a
comment, which is how it keeps getting copied back.

The one allowed call is `static let shared = DataController()` in DataController.swift.

Usage: python3 tools/check_data_controller.swift.py [repo_root]
"""

import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CALL = re.compile(r"\bDataController\s*(?:\(\s*\)|\.\s*init\s*\()")
ALLOWED = "static let shared = DataController()"


def code_without_comments(line: str) -> str:
    """Drop a trailing // comment. Block comments are not expected on one constructor line."""
    out = []
    in_string = False
    i = 0
    while i < len(line):
        ch = line[i]
        nxt = line[i + 1] if i + 1 < len(line) else ""
        if in_string:
            out.append(ch)
            if ch == "\\" and nxt:
                out.append(nxt)
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
            continue
        if ch == "/" and nxt == "/":
            break
        out.append(ch)
        i += 1
    return "".join(out).strip()


def check_repo(root: str) -> list[str]:
    violations = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [name for name in dirnames if name not in {".git", "build", ".build"}]
        for name in sorted(filenames):
            if not name.endswith(".swift"):
                continue
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root)
            for lineno, line in enumerate(open(path, encoding="utf-8"), 1):
                if not CALL.search(line):
                    continue
                if name == "DataController.swift" and code_without_comments(line) == ALLOWED:
                    continue
                violations.append(f"{rel}:{lineno}: {line.strip()}")
    return violations


def main() -> int:
    violations = check_repo(ROOT)
    if violations:
        print(
            f"{len(violations)} DataController() call(s). "
            "Use DataController.shared. A second DataController opens the store again, "
            "and init is private. The one constructor is "
            "`static let shared = DataController()` in DataController.swift:",
            file=sys.stderr,
        )
        for item in violations:
            print(f"  {item}", file=sys.stderr)
        return 1
    print("Data store check OK: only DataController.shared constructs the store")
    return 0


if __name__ == "__main__":
    sys.exit(main())
