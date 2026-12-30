#!/usr/bin/env python3
"""Print what a built iPhone app weighs, by part, as one iPhone would download it.

The asset catalogs are thinned to a 3x iPhone first, like the App Store does. The App Store's own number
differs a little: it adds the signature and encrypts the binaries.

Usage (on a Mac): python3 tools/app_size.py <path to dime.app> [link map]
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections import Counter


def files(root):
    for folder, _, names in os.walk(root):
        for name in names:
            path = os.path.join(folder, name)
            if not os.path.islink(path):
                yield path


def megabytes(size):
    return f"{size / 1e6:8.2f} MB"


def kind(path, bundle):
    relative = os.path.relpath(path, bundle)
    if ".lproj/" in relative:
        return "Translations"
    if relative.endswith("Assets.car"):
        return "Images and colours"
    if relative.endswith((".ttf", ".otf")):
        return "Fonts"
    if relative.startswith("AppIcon"):
        return "Loose app icons"
    if relative.startswith("Frameworks/"):
        return "Frameworks"
    if relative == os.path.splitext(os.path.basename(bundle))[0]:
        return "Code"
    return "Other"


def thin(path):
    thinned = path + ".thin"
    subprocess.run(["xcrun", "assetutil", "--idiom", "phone", "--scale", "3", "--display-gamut", "P3",
                    "--output", thinned, path], check=True)
    shutil.move(thinned, path)


def renditions(path):
    """The heaviest images in a catalog."""
    info = json.loads(subprocess.run(["xcrun", "assetutil", "--info", path], check=True, capture_output=True).stdout)
    sizes = [(r.get("SizeOnDisk", 0), r.get("Name", "?"), r.get("PixelWidth"), r.get("Compression"), r.get("Idiom"))
             for r in info]
    for size, *rest in sorted(sizes, key=lambda s: -s[0])[:16]:
        print(f"      {megabytes(size)}  {' '.join(map(str, rest))}")


def link_map(path):
    """Code size by module, from the linker's map."""
    objects, sizes, section = {}, Counter(), None
    for line in open(path, encoding="utf-8", errors="replace"):
        if line.startswith("# "):
            section = line[2:].strip().rstrip(":")
        elif section == "Object files" and (match := re.match(r"\[\s*(\d+)\] (.*)", line)):
            objects[match[1]] = match[2]
        elif section.startswith("Address") if section else False:
            if match := re.match(r"0x\w+\s+0x(\w+)\s+\[\s*(\d+)\]", line):
                sizes[match[2]] += int(match[1], 16)
    modules = Counter()
    for number, size in sizes.items():
        name = objects.get(number, "?").strip()
        module = re.search(r"/([^/]+)\.build/Objects", name)
        modules[module[1] if module else os.path.basename(name).split("(")[0]] += size
    print("\nCode by module")
    for name, size in modules.most_common(20):
        print(f"  {megabytes(size)}  {name}")


def symbols(bundle):
    """How much of a binary is symbol tables and other link data rather than code."""
    binary = os.path.join(bundle, os.path.splitext(os.path.basename(bundle))[0])
    segments = subprocess.run(["xcrun", "size", "-m", binary], check=True, capture_output=True, text=True).stdout
    match = re.search(r"Segment __LINKEDIT: (\d+)", segments)
    return int(match[1]) if match else 0


def main():
    source = sys.argv[1].rstrip("/")
    with tempfile.TemporaryDirectory() as work:
        app = os.path.join(work, os.path.basename(source))
        shutil.copytree(source, app, symlinks=True)
        full = sum(map(os.path.getsize, files(app)))
        catalogs = [p for p in files(app) if p.endswith("Assets.car") and "/Watch/" not in p]
        for path in catalogs:
            thin(path)

        bundles = [app] + sorted((os.path.join(f, d) for f, ds, _ in os.walk(app) for d in ds
                                  if d.endswith((".appex", ".app"))), key=len)
        totals = {b: Counter() for b in bundles}
        for path in files(app):
            owner = max((b for b in bundles if path.startswith(b + "/")), key=len)
            totals[owner][kind(path, owner)] += os.path.getsize(path)

        total = sum(sum(t.values()) for t in totals.values())
        print(f"APP SIZE {megabytes(total).strip()} on an iPhone ({megabytes(full).strip()} before thinning)")
        archive = shutil.make_archive(os.path.join(work, "download"), "zip", app)
        print(f"DOWNLOAD about {megabytes(os.path.getsize(archive)).strip()} zipped")
        for bundle, parts in totals.items():
            print(f"\n{megabytes(sum(parts.values()))}  {os.path.relpath(bundle, work)}")
            for name, size in parts.most_common():
                note = f" ({megabytes(symbols(bundle)).strip()} of it link data)" if name == "Code" else ""
                print(f"  {megabytes(size)}  {name}{note}")
        for path in catalogs:
            print(f"\nHeaviest images in {os.path.relpath(path, work)}")
            renditions(path)
    if len(sys.argv) > 2:
        link_map(sys.argv[2])


if __name__ == "__main__":
    main()
