#!/usr/bin/env python3
"""Check the interface text in Resources/*.lproj/Localizable.strings.

English (en.lproj) is the reference: every key the code uses must be there, and every other
language should translate every English key. For each translation it also checks that the value
fills in the same kinds of values (%@, %ld, ...) as the key, since a mismatch can crash the app.

Keys are found by reading literal text passed to Text, Button, Toggle and the like, and to
AppLanguage's text(...) and format(...). Text chosen at run time (enum titles and so on) is not
seen here, so check those screens by eye after adding a language.

Run from the nommeter folder: python3 scripts/check-strings.py
Exits with status 1 when something is missing or mismatched.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"
SOURCES = ROOT / "Sources"
REFERENCE = "en"

ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.M)
LITERAL = r'"((?:[^"\\]|\\.)*)"'
CALLS = re.compile(
    r'(?:\b(?:Text|Button|Toggle|Section|Picker|Label|LabeledContent|Link|Menu)\(\s*'
    r'|\.(?:help|navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue|configurationDisplayName|description)\(\s*'
    r'|\.(?:text|format)\(\s*)' + LITERAL)
SPECIFIER = re.compile(r'%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j|L)?([@dDuUxXoOfFeEgGcCsSaAp%])')


def unescape(text):
    return text.replace('\\"', '"').replace("\\\\", "\\").replace("\\n", "\n")


def read_table(path):
    text = path.read_text(encoding="utf-8")
    table = {}
    for match in ENTRY.finditer(text):
        key = unescape(match.group(1))
        if key in table:
            print(f"{path.relative_to(ROOT)}: duplicate key {key!r}")
        table[key] = unescape(match.group(2))
    return table


def kinds(text):
    """The kinds of values a format string fills in, in key order, ignoring %% and positions."""
    found = []
    for match in SPECIFIER.finditer(text):
        if match.group(2) == "%":
            continue
        found.append((match.group(1) or "") + match.group(2))
    return sorted(found)


def code_keys():
    keys = {}
    for path in sorted(SOURCES.rglob("*.swift")):
        source = path.read_text(encoding="utf-8")
        for match in CALLS.finditer(source):
            literal = match.group(1)
            # Interpolated SwiftUI text becomes a %@ key; other interpolations are not keys.
            if "\\(" in literal:
                if not match.group(0).startswith("Text("):
                    continue
                literal = re.sub(r'\\\((?:[^()]|\([^()]*\))*\)', "%@", literal)
            line = source.count("\n", 0, match.start()) + 1
            keys.setdefault(unescape(literal), f"{path.relative_to(ROOT)}:{line}")
    return keys


def main():
    tables = {p.parent.stem: read_table(p) for p in sorted(RESOURCES.glob("*.lproj/Localizable.strings"))}
    if REFERENCE not in tables:
        sys.exit(f"Missing {REFERENCE}.lproj/Localizable.strings")
    english = tables[REFERENCE]
    problems = 0

    for key, where in sorted(code_keys().items(), key=lambda item: item[1]):
        if key and key not in english and not re.fullmatch(r"[\W\d%@ld]*", key):
            print(f"{where}: {key!r} is not in {REFERENCE}.lproj")
            problems += 1

    for language, table in tables.items():
        if language == REFERENCE:
            continue
        for key, value in english.items():
            if key not in table:
                print(f"{language}.lproj: missing translation for {key!r}")
                problems += 1
            elif kinds(table[key]) != kinds(value):
                print(f"{language}.lproj: {key!r} fills in {kinds(table[key])}, English fills in {kinds(value)}")
                problems += 1
        for key in table.keys() - english.keys():
            print(f"{language}.lproj: {key!r} is not an English key")
            problems += 1

    names = ", ".join(sorted(tables))
    print(f"{len(english)} keys, languages: {names}. " + (f"{problems} problem(s)." if problems else "All good."))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
