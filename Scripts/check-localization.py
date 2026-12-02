#!/usr/bin/env python3
"""Fails when Orihon's string catalogs are not fully translated.

Checks App/Localizable.xcstrings and App/InfoPlist.xcstrings, for every string that is meant to
be translated, in each of the app's languages (docs/localization-glossary.md):

- there is a translation, for every plural form and substitution it has;
- it is marked translated, not new, needing review or stale;
- its placeholders are those of the English text (same arguments, same types);
- a string that counts something has an English form for one ("1 item", not "1 items"), unless
  it is listed below as never shown for one;
- the catalog has no string the code no longer uses (Xcode marks those stale);
- every privacy purpose string in App/Info.plist is in InfoPlist.xcstrings, in the same words.

With --stringsdata DIR (the derived data folder of a build: `build` after
`xcodebuild -project Orihon.xcodeproj -scheme Orihon -destination 'platform=iOS Simulator,name=iPhone Duo' -derivedDataPath build build`),
it also checks the strings the compiler found in App/ against the catalog: each must be there,
and each string in the catalog must still be found.

Usage: python3 Scripts/check-localization.py [--stringsdata build]
"""

import argparse
import json
import plistlib
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = [ROOT / "App" / "Localizable.xcstrings", ROOT / "App" / "InfoPlist.xcstrings"]
INFO_PLIST = ROOT / "App" / "Info.plist"
SOURCE_LANGUAGE = "en"
TRANSLATIONS = ["ko", "ja", "zh-Hans", "zh-Hant"]

# A printf placeholder as String Catalogs write them: %@, %lld, %1$@, %2$lld, and the %#@name@
# that stands for a substitution. %% is a percent sign, not a placeholder.
PLACEHOLDER = re.compile(
    r"%(?:(?P<position>\d+)\$)?"
    r"(?P<spec>#@[A-Za-z0-9_]+@|[-+ #0']*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j|L)?[@dDuUxXoOfFeEgGcCsSaAp])"
)


# A placeholder that is a whole number, which English may have to word differently for one.
COUNT = re.compile(r"%(?:\d+\$)?(?:lld|ld|d)")

# Strings with a number in them that need no English form for one: the number is a position or a
# fixed bound, or the code shows the string only for two or more and uses another key for one
# (an independent review checked each guard, 2026-11-28). A new counted string must either vary
# by plural in English or be added here with that checked; otherwise "1 items" could ship.
COUNTED_WITHOUT_SINGULAR = {
    # Positions and bounds, not amounts.
    "%lld / %lld",
    "%lld–%lld / %lld",
    "Continues from page %lld of %lld.",
    "Page %lld",
    "Page %lld could not be read.",
    "Page %lld of %lld",
    "Pages %lld and %lld of %lld",
    "Starts at page 1 of %lld.",
    "cell.pageOf",
    "Only the first %lld folders below, up to %lld levels down, were searched.",
    "Showing the first %lld. Type more to narrow the search.",
    # Shown only for two or more; one has its own sentence.
    "%lld items had already been imported and are in the library.",
    "Couldn’t Delete %lld Folders",
    "Delete %lld Items?",
    "Couldn’t Move %lld Folders",
    "Delete %lld Folders?",
    "Deleting %lld Folders",
    "Imported %lld of %lld Items",
    "Moving %lld Folders",
    "Moving %lld Items",
    "The whole folder “%@” moves back to the library unlocked, with all %lld books in it.",
}


def has_english_plural(entry):
    english = entry.get("localizations", {}).get(SOURCE_LANGUAGE, {})
    if "plural" in english.get("variations", {}):
        return {"one", "other"} <= set(english["variations"]["plural"])
    return any(
        {"one", "other"} <= set(substitution.get("variations", {}).get("plural", {}))
        for substitution in english.get("substitutions", {}).values()
    )


def counts_something(key, entry):
    english = entry.get("localizations", {}).get(SOURCE_LANGUAGE, {})
    return bool(COUNT.search(key)) or bool(COUNT.search(json.dumps(english)))


def placeholders(text):
    """The text's placeholders as a multiset of (argument number, type)."""
    found = Counter()
    sequential = 0
    for match in PLACEHOLDER.finditer(text.replace("%%", "")):
        spec = match.group("spec")
        if spec.startswith("#@"):
            spec = "substitution"
        if match.group("position"):
            position = int(match.group("position"))
        else:
            sequential += 1
            position = sequential
        found[(position, spec)] += 1
    return found


def units(localization, path=""):
    """Every (where, stringUnit) in a localization, through its plural or device variations."""
    if "stringUnit" in localization:
        yield path or "value", localization["stringUnit"]
    for kind, cases in localization.get("variations", {}).items():
        for case, nested in cases.items():
            yield from units(nested, f"{path}{kind}.{case} ")
    for name, substitution in localization.get("substitutions", {}).items():
        yield from units(substitution, f"{path}substitution {name} ")


def english_text(key, entry):
    """What the English placeholders are taken from: the English value, or the key."""
    english = entry.get("localizations", {}).get(SOURCE_LANGUAGE, {})
    if "stringUnit" in english and "substitutions" not in english:
        return english["stringUnit"]["value"]
    other = english.get("variations", {}).get("plural", {}).get("other", {}).get("stringUnit")
    if other:
        return other["value"]
    return key


def check_catalog(path, problems):
    catalog = json.loads(path.read_text(encoding="utf-8"))
    if catalog.get("sourceLanguage") != SOURCE_LANGUAGE:
        problems.append(f"{path.name}: the source language is not {SOURCE_LANGUAGE}")
    strings = catalog.get("strings", {})
    for key, entry in sorted(strings.items()):
        where = f"{path.name}: {key!r}"
        if entry.get("extractionState") == "stale":
            problems.append(f"{where}: no longer used by the code (stale); remove it")
            continue
        if entry.get("shouldTranslate") is False:
            continue
        localizations = entry.get("localizations", {})
        if path.name == "Localizable.xcstrings":
            if counts_something(key, entry) and not has_english_plural(entry) and key not in COUNTED_WITHOUT_SINGULAR:
                problems.append(
                    f"{where}: counts something but has no English form for one; add a plural variation, "
                    "or list it in COUNTED_WITHOUT_SINGULAR once the code is known never to show it for one"
                )
        for language, unit_path, unit in (
            (language, unit_path, unit)
            for language in [SOURCE_LANGUAGE] + TRANSLATIONS
            for unit_path, unit in units(localizations.get(language, {}))
        ):
            state = unit.get("state")
            # Xcode writes the source language's own values as "new"; that is not a gap.
            allowed = {"translated", "new"} if language == SOURCE_LANGUAGE else {"translated"}
            if state not in allowed:
                problems.append(f"{where} [{language}] {unit_path}: marked {state!r}")
            if not unit.get("value", "").strip():
                problems.append(f"{where} [{language}] {unit_path}: empty")
        expected = placeholders(english_text(key, entry))
        for language in TRANSLATIONS:
            localization = localizations.get(language)
            if not localization:
                problems.append(f"{where} [{language}]: no translation")
                continue
            found_units = list(units(localization))
            if not found_units:
                problems.append(f"{where} [{language}]: no translation")
            if "substitutions" in localization:
                continue  # Placeholders are spread over the substitutions; Xcode checks those.
            for unit_path, unit in found_units:
                # A plural case other than "other" may leave the number out ("One other folder").
                is_other = unit_path == "value" or unit_path.endswith(".other ")
                got = placeholders(unit.get("value", ""))
                if (got != expected) if is_other else not set(got) <= set(expected):
                    problems.append(
                        f"{where} [{language}] {unit_path}: placeholders {sorted(got)} differ from the English {sorted(expected)}"
                    )
    return strings


def check_info_plist(problems):
    info = plistlib.loads(INFO_PLIST.read_bytes())
    catalog = json.loads(CATALOGS[1].read_text(encoding="utf-8")).get("strings", {})
    for key, value in info.items():
        if not key.endswith("UsageDescription"):
            continue
        entry = catalog.get(key)
        if entry is None:
            problems.append(f"InfoPlist.xcstrings: {key} from Info.plist is missing")
            continue
        english = entry.get("localizations", {}).get(SOURCE_LANGUAGE, {}).get("stringUnit", {}).get("value")
        if english != value:
            problems.append(f"InfoPlist.xcstrings: {key} reads {english!r} in English, Info.plist {value!r}")


def check_against_code(derived_data, strings, problems):
    used = set()
    files = 0
    for stringsdata in Path(derived_data).rglob("*.stringsdata"):
        data = json.loads(stringsdata.read_text(encoding="utf-8"))
        # Resolved like ROOT, or a checkout reached through a link (/tmp on a Mac) matches nothing.
        source = Path(data.get("source", "")).resolve()
        if (ROOT / "App") not in source.parents:
            continue
        files += 1
        for table, entries in data.get("tables", {}).items():
            for item in entries:
                if table == "Localizable":
                    used.add(item["key"])
                else:
                    problems.append(f"{source.name}: {item['key']!r} uses table {table!r}, which has no catalog")
    if files == 0:
        problems.append(f"no .stringsdata for App/ under {derived_data}: build with SWIFT_EMIT_LOC_STRINGS (project.yml sets it)")
        return
    for key in sorted(used - set(strings)):
        problems.append(f"Localizable.xcstrings: {key!r} is used by the code but not in the catalog; run xcstringstool sync")
    for key in sorted(set(strings) - used):
        problems.append(f"Localizable.xcstrings: {key!r} is no longer used by the code; remove it")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--stringsdata", metavar="DIR", help="derived data folder of a build, to compare with the code")
    args = parser.parse_args()
    problems = []
    strings = check_catalog(CATALOGS[0], problems)
    check_catalog(CATALOGS[1], problems)
    check_info_plist(problems)
    if args.stringsdata:
        check_against_code(args.stringsdata, strings, problems)
    if problems:
        print("\n".join(problems))
        print(f"\n{len(problems)} localization problem(s).", file=sys.stderr)
        return 1
    print(f"Localization complete: {len(strings)} strings in {', '.join([SOURCE_LANGUAGE] + TRANSLATIONS)}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
