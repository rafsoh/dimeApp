#!/usr/bin/env python3
"""Fail when a shipping locale is missing catalog text, a format specifier, or a plural category.

English (app/Localizations/en.lproj) is the source of truth. A translation may reorder the same
specifiers with positions (%1$@, %2$lld) and may add one integer specifier where English hardcodes
the number 1 inside a plural form. Android JSON from tools/strings2json.py must carry the same keys
and the same text. Every locale's strings, stringsdict, InfoPlist, and widget table must be in the
Xcode project, and the widget table must be copied into a target.

Usage: python3 tools/check_localizations.py
"""
import json
import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCS = os.path.join(ROOT, "app", "Localizations")
WIDGETS = os.path.join(ROOT, "app", "ExpenditureWidget")
JSON_DIR = os.path.join(ROOT, "android", "app", "src", "main", "assets", "strings")

ENTRY = re.compile(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')
ESCAPES = {'\\"': '"', "\\n": "\n", "\\t": "\t", "\\\\": "\\"}
SPEC = re.compile(r"%(?:(\d+)\$)?(lld|ld|llu|lu|d|i|u|@|f)")
TOKEN = re.compile(r"\$\{[A-Za-z0-9_]+\}")

# Categories an integer can actually select. Romance "many" is only for millions and falls back to other.
ONLY_OTHER = {"ja", "ko", "zh-Hans", "zh-Hant", "th", "vi", "id", "ms"}
# one / few / many / other. Czech and Slovak use "many" for fractions.
SLAVIC = {"ru", "uk", "pl", "cs", "sk"}
# one / few / other.
FEW = {"hr", "ro"}
INFO_KEYS = (
    "NSFaceIDUsageDescription",
    "NSCameraUsageDescription",
    "NSPhotoLibraryAddUsageDescription",
)


def unescape(text):
    return re.sub(r'\\["nt\\]', lambda m: ESCAPES[m.group(0)], text)


def strings(path):
    text = open(path, encoding="utf-8").read()
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return {unescape(k): unescape(v) for k, v in ENTRY.findall(text)}


def expand(whole, form):
    """The full sentence: the format key with its variable replaced, keeping the variable's position."""
    def filled(match):
        position = match.group(1) or ""
        return re.sub(r"%(?=l{0,2}[diu])", lambda _: "%" + position, form) if position else form
    return re.sub(r"%(\d+\$)?#@\w+@", filled, whole)


def plurals(path):
    if not os.path.exists(path):
        return {}
    result = {}
    for key, entry in plistlib.load(open(path, "rb")).items():
        variables = [v for k, v in entry.items() if k != "NSStringLocalizedFormatKey" and isinstance(v, dict)]
        if len(variables) != 1:
            raise SystemExit(f"{path}: {key!r} has {len(variables)} plural variables; only one is supported")
        whole = entry["NSStringLocalizedFormatKey"]
        forms = {k: expand(whole, v) for k, v in variables[0].items() if k in ("zero", "one", "two", "few", "many", "other")}
        result[key] = forms
    return result


def signature(text):
    """Specifier types in display order. Positional specifiers are ordered by their index."""
    found = []
    i = 0
    while i < len(text):
        if text.startswith("%%", i):
            i += 2
            continue
        match = SPEC.match(text, i)
        if text[i] == "%" and match:
            pos = int(match.group(1)) if match.group(1) else None
            found.append((pos, match.group(2)))
            i = match.end()
            continue
        i += 1
    if any(pos is not None for pos, _ in found):
        placed = sorted((pos, typ) for pos, typ in found if pos is not None)
        rest = [typ for pos, typ in found if pos is None]
        return tuple(typ for _, typ in placed) + tuple(rest)
    return tuple(typ for _, typ in found)


def compatible(source, translated):
    """Same specifiers, or one added integer where the source hardcodes 1."""
    src, dst = signature(source), signature(translated)
    if src == dst:
        return True
    integers = {"lld", "ld", "llu", "lu", "d", "i", "u"}
    if not any(item in integers for item in src) and dst:
        extras = [item for item in dst if item not in src]
        # A plural "one" form may name the number that English writes as the digit 1.
        if extras == [item for item in dst if item in integers] and len([item for item in dst if item in integers]) == 1:
            without = tuple(item for item in dst if item not in integers)
            return without == src
    return False


def required_categories(lang):
    if lang in ONLY_OTHER:
        return {"other"}
    if lang in SLAVIC:
        return {"one", "few", "many", "other"}
    if lang == "ar":
        return {"zero", "one", "two", "few", "many", "other"}
    if lang == "he":
        return {"one", "two", "many", "other"}
    if lang in FEW:
        return {"one", "few", "other"}
    if lang == "sl":
        return {"one", "two", "few", "other"}
    return {"one", "other"}


def missing_pace_strings(keys):
    """Check literal lookups in the Pace card, including interpolated Swift strings."""
    path = os.path.join(ROOT, "app", "dime", "Views", "InsightsView.swift")
    with open(path, encoding="utf-8") as source:
        card = source.read().split("struct InsightsPaceCard: View {", 1)[1].split("struct InsightsPaceMeter:", 1)[0]
    # Interpolations may contain nested calls. Compare the static parts with the
    # catalog; the existing signature checks compare argument types across locales.
    def normalized(key):
        return SPEC.sub("{}", key.replace("%%", "%"))

    available = {normalized(key) for key in keys}
    missing = []
    lookups = r'(?:String\(localized:\s*|(?:Text|InsightsCardTitle|Self\.done)\()"([^"]*)"'
    for literal in re.findall(lookups, card):
        pattern = literal
        while r"\(" in pattern:
            start = pattern.index(r"\(")
            depth = 1
            end = start + 2
            while end < len(pattern) and depth:
                depth += (pattern[end] == "(") - (pattern[end] == ")")
                end += 1
            if depth:
                raise ValueError(f"Unclosed interpolation in Pace string {literal!r}")
            pattern = pattern[:start] + "{}" + pattern[end:]
        if pattern not in available:
            missing.append(f"Pace: missing catalog entry for {literal!r}")
    return sorted(set(missing))


def main():
    errors = []
    langs = sorted(name[:-6] for name in os.listdir(LOCS) if name.endswith(".lproj"))
    if "en" not in langs:
        raise SystemExit("English catalog is missing")
    en = strings(os.path.join(LOCS, "en.lproj", "Localizable.strings"))
    en_pl = plurals(os.path.join(LOCS, "en.lproj", "Localizable.stringsdict"))
    errors.extend(missing_pace_strings(set(en) | set(en_pl)))
    en_widget = strings(os.path.join(WIDGETS, "en.lproj", "WidgetConfiguration.strings"))

    for lang in langs:
        base = os.path.join(LOCS, f"{lang}.lproj")
        table = strings(os.path.join(base, "Localizable.strings"))
        missing = sorted(set(en) - set(table))
        for key in missing:
            errors.append(f"{lang}: missing “{key}”")
        for key, value in en.items():
            if key not in table:
                continue
            if not compatible(value, table[key]):
                errors.append(f"{lang}: format mismatch for “{key}” ({signature(value)} vs {signature(table[key])})")
        forms = plurals(os.path.join(base, "Localizable.stringsdict"))
        need = required_categories(lang)
        for key, source in en_pl.items():
            if key not in forms:
                errors.append(f"{lang}: missing plural “{key}”")
                continue
            gap = sorted(need - set(forms[key]))
            if gap:
                errors.append(f"{lang}: plural “{key}” missing {', '.join(gap)}")
            for cat, src in source.items():
                dst = forms[key].get(cat)
                if dst is not None and not compatible(src, dst):
                    errors.append(f"{lang}: plural format mismatch “{key}” {cat}")
        info_path = os.path.join(base, "InfoPlist.strings")
        if not os.path.exists(info_path):
            errors.append(f"{lang}: missing InfoPlist.strings")
        else:
            info = strings(info_path)
            for key in INFO_KEYS:
                if key not in info or not info[key].strip():
                    errors.append(f"{lang}: InfoPlist.strings missing {key}")
        widget_path = os.path.join(WIDGETS, f"{lang}.lproj", "WidgetConfiguration.strings")
        if not os.path.exists(widget_path):
            errors.append(f"{lang}: missing WidgetConfiguration.strings")
        else:
            widget = strings(widget_path)
            for key in sorted(set(en_widget) - set(widget)):
                errors.append(f"{lang}: widget missing “{key}”")
            for key, value in en_widget.items():
                if key in widget and TOKEN.findall(value) != TOKEN.findall(widget[key]):
                    errors.append(f"{lang}: widget placeholder mismatch “{key}”")

    pbx_path = os.path.join(ROOT, "app", "dime.xcodeproj", "project.pbxproj")
    pbx = open(pbx_path, encoding="utf-8").read()
    regions = re.search(r"knownRegions = \((.*?)\);", pbx, re.S)
    region_body = regions.group(1) if regions else ""
    if "WidgetConfiguration.strings in Resources" not in pbx:
        errors.append("WidgetConfiguration.strings is not in a Copy Bundle Resources phase")
    for lang in langs:
        token = f'"{lang}"' if "-" in lang else lang
        if not re.search(rf"(?m)^\s*{re.escape(token)}\s*,\s*$", region_body):
            errors.append(f"{lang}: not in knownRegions")
        for rel in (
            f"Localizations/{lang}.lproj/Localizable.strings",
            f"Localizations/{lang}.lproj/Localizable.stringsdict",
            f"Localizations/{lang}.lproj/InfoPlist.strings",
            f"{lang}.lproj/WidgetConfiguration.strings",
        ):
            if rel not in pbx:
                errors.append(f"{lang}: {rel} is not in the Xcode project")

    if os.path.isdir(JSON_DIR):
        for lang in langs:
            path = os.path.join(JSON_DIR, f"{lang}.json")
            if not os.path.exists(path):
                errors.append(f"{lang}: missing Android strings JSON")
                continue
            data = json.load(open(path, encoding="utf-8"))
            ios = strings(os.path.join(LOCS, f"{lang}.lproj", "Localizable.strings"))
            ios_pl = plurals(os.path.join(LOCS, f"{lang}.lproj", "Localizable.stringsdict"))
            strings_json = data.get("strings", {})
            if strings_json != ios:
                changed = sorted(k for k in set(ios) & set(strings_json) if strings_json[k] != ios[k])
                errors.append(
                    f"{lang}: Android JSON strings differ from iOS "
                    f"(missing {len(set(ios) - set(strings_json))}, extra {len(set(strings_json) - set(ios))}, changed {len(changed)})"
                )
            if set(data.get("plurals", {})) != set(ios_pl):
                errors.append(f"{lang}: Android JSON plural keys differ from iOS")
            else:
                for key, forms in data.get("plurals", {}).items():
                    if forms != ios_pl[key]:
                        errors.append(f"{lang}: Android JSON plural “{key}” differs from iOS")

    if errors:
        print(f"{len(errors)} localization problem(s):", file=sys.stderr)
        for line in errors[:80]:
            print(line, file=sys.stderr)
        if len(errors) > 80:
            print(f"... and {len(errors) - 80} more", file=sys.stderr)
        return 1
    print(f"Localizations OK: {len(langs)} locales, {len(en)} keys, {len(en_pl)} plurals")
    return 0


if __name__ == "__main__":
    sys.exit(main())
