#!/usr/bin/env python3
"""Slim the fonts in app/dime/Fonts without changing how they look. Run it on any font added there.

Every character stays. What goes: hinting, which iOS and macOS ignore, glyph names, and alternate styles
the app never asks for. Geist Pixel's touching pixels are also merged into single outlines.

Usage: pip install fonttools skia-pathops && python3 tools/slim_fonts.py
"""
import glob
import os

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.ttLib.removeOverlaps import removeOverlaps

FONTS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "app", "dime", "Fonts")
FEATURES = ["kern", "mark", "mkmk", "ccmp", "locl", "calt", "liga", "clig", "rvrn", "tnum", "case", "frac", "numr", "dnom"]

for path in sorted(glob.glob(os.path.join(FONTS, "*.ttf"))):
    before = os.path.getsize(path)
    font = TTFont(path)
    options = subset.Options(hinting=False, glyph_names=False, notdef_outline=True, layout_features=FEATURES,
                             name_IDs=["*"], name_languages=["*"])
    options.drop_tables += ["meta"]
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=font.getBestCmap().keys())
    subsetter.subset(font)
    if "GeistPixel" in path:
        removeOverlaps(font, removeHinting=True)
    font.save(path)
    print(f"{os.path.basename(path)}: {before / 1000:.0f} KB to {os.path.getsize(path) / 1000:.0f} KB")
