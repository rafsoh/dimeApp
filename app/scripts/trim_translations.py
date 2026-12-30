#!/usr/bin/env python3
"""Build phase: keep only the translations this target can show in its copy of Localizable.strings.

The iPhone app, its widgets, the Watch app and the Mac app share one Localizable.strings per language, and
each bundle gets a full copy. The widgets show about a third of it. This drops, from the built product only,
the lines whose text appears nowhere in the target's own Swift and JSON files.

A line stays when in doubt: single words and names stay whatever the code says, since they can come from
an enum's raw value, and so does text with a ${token}. Text put together at run time from separate pieces
can't be found this way; write it whole in the code, or as a literal with \\(values) in it. If anything about
the project can't be read, everything stays and the build carries on with a warning.

Also: python3 app/scripts/trim_translations.py --list <target> prints what a target would drop.
"""
import os
import plistlib
import re
import subprocess
import sys

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPEC = re.compile(r"%(?:\d+\$)?(?:lld|ld|llu|lu|d|i|u|@|(?:\.\d+)?f)")


class CannotTrim(Exception):
    pass


def target_text(target):
    """The text of every Swift file the target compiles, and of the JSON the app reads its own text from."""
    with open(os.path.join(APP, "dime.xcodeproj", "project.pbxproj"), encoding="utf-8") as file:
        project = file.read()
    phases = None
    for body in re.findall(r"isa = PBXNativeTarget;(.*?)\n\t\t\};", project, re.S):
        if re.search(rf"\n\t\t\tname = \"?{re.escape(target)}\"?;", body):
            phases = re.search(r"(\w{24}) /\* Sources \*/", body)
    if not phases:
        raise CannotTrim(f"no sources for {target} in the project")
    listed = re.search(phases[1] + r" /\* Sources \*/ = \{(.*?)\n\t\t\};", project, re.S)
    names = re.findall(r"/\* (.+?\.swift) in Sources \*/", listed[1]) if listed else []
    if not names:
        raise CannotTrim(f"{target} compiles no Swift files")

    found = {}
    text = []
    for folder, _, files in os.walk(APP):
        for name in files:
            if name.endswith(".swift"):
                found.setdefault(name, []).append(os.path.join(folder, name))
            elif name.endswith(".json") and name != "Contents.json":
                text.append(os.path.join(folder, name))
    for name in names:
        if name not in found:
            raise CannotTrim(f"{name} is in {target} but not on disk")
        text += found[name]
    joined = "\n".join(open(path, encoding="utf-8").read() for path in text)
    # The same letter can be typed or escaped.
    joined = re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda m: chr(int(m[1], 16)), joined)
    # A long literal can be broken over lines with a backslash.
    return re.sub(r"\\\n\s*", "", joined)


def is_used(key, text):
    if " " not in key.strip() or "${" in key:
        return True
    escaped = key.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t")
    pieces = [piece.replace("%%", "%") for piece in SPEC.split(escaped)]
    # Quotes and line breaks are written as they are in a """literal""".
    return all(p in text or p.replace("\n", "\\n") in text or p.replace('\\"', '"') in text for p in pieces)


def main():
    if sys.argv[1:2] == ["--list"]:
        sys.path.insert(0, os.path.join(os.path.dirname(APP), "tools"))
        from check_localizations import strings
        text = target_text(sys.argv[2])
        keys = strings(os.path.join(APP, "Localizations", "en.lproj", "Localizable.strings"))
        dropped = [key for key in keys if not is_used(key, text)]
        print("\n".join(map(repr, dropped)))
        print(f"{sys.argv[2]}: drops {len(dropped)} of {len(keys)}")
        return

    target = os.environ["TARGET_NAME"]
    resources = os.path.join(os.environ["TARGET_BUILD_DIR"], os.environ["UNLOCALIZED_RESOURCES_FOLDER_PATH"])
    text = target_text(target)
    before = after = languages = 0
    known = {}
    for folder in sorted(os.listdir(resources)):
        path = os.path.join(resources, folder, "Localizable.strings")
        if not folder.endswith(".lproj") or not os.path.exists(path):
            continue
        languages += 1
        before += os.path.getsize(path)
        entries = plistlib.loads(subprocess.run(["plutil", "-convert", "binary1", "-o", "-", path],
                                                check=True, capture_output=True).stdout)
        for key in entries:
            if key not in known:
                known[key] = is_used(key, text)
        kept = plistlib.dumps({k: v for k, v in entries.items() if known[k]}, fmt=plistlib.FMT_BINARY)
        with open(path + ".trimmed", "wb") as file:
            file.write(kept)
        os.replace(path + ".trimmed", path)
        after += len(kept)
    print(f"Translations: {target} keeps {sum(known.values())} of {len(known)} lines in {languages} languages, "
          f"{before / 1e6:.2f} MB to {after / 1e6:.2f} MB")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # Untrimmed translations only make the app bigger, so never fail a build for them.
        if len(sys.argv) > 1:
            raise
        print(f"warning: Translations weren't trimmed: {type(error).__name__}: {error}")
