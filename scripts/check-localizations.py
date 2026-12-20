#!/usr/bin/env python3
"""Every translatable key of the string catalogs has a translation in all six languages.

Keys marked shouldTranslate=false are skipped. A key with plural or device variations counts as
translated when every variation has a value. A translation must use the same placeholders as the key.
Usage: check-localizations.py [catalog ...]   (default: app/Localizable.xcstrings, app/InfoPlist.xcstrings)
"""
import json
import os
import re
import sys

LANGUAGES = ["cs", "de", "es", "fr", "it", "pl"]
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:l{1,2}d|ld|d|u|@|f|\.\d+f|%)")


def values(localization):
    """All strings a localization holds, including those of plural and device variations."""
    if "stringUnit" in localization:
        yield localization["stringUnit"].get("value", "")
    for group in localization.get("variations", {}).values():
        for variation in group.values():
            yield from values(variation)


def placeholders(text):
    found = [re.sub(r"^%\d+\$", "%", p) for p in PLACEHOLDER.findall(text) if p != "%%"]
    return sorted(found)


def check(path):
    with open(path, encoding="utf-8") as f:
        strings = json.load(f)["strings"]
    problems = []
    for key, entry in strings.items():
        if key == "" or entry.get("shouldTranslate") is False:
            continue
        localizations = entry.get("localizations", {})
        for language in LANGUAGES:
            texts = list(values(localizations[language])) if language in localizations else []
            if not texts or not all(t.strip() for t in texts):
                problems.append(f"{os.path.basename(path)}: {key!r} has no {language} translation")
                continue
            if not entry.get("localizations", {}).get("en") and "variations" not in localizations[language]:
                if placeholders(key) != placeholders(texts[0]):
                    problems.append(f"{os.path.basename(path)}: {key!r}: {language} uses other placeholders")
    return problems


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    paths = sys.argv[1:] or [os.path.join(root, "app", name) for name in ("Localizable.xcstrings", "InfoPlist.xcstrings")]
    problems = [p for path in paths for p in check(path)]
    for p in problems:
        print(p)
    if problems:
        print(f"{len(problems)} problem(s)")
        return 1
    print("localizations: every translatable key has all six languages")
    return 0


sys.exit(main())
