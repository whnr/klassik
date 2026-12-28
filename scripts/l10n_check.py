#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Checks the localization of the app (sz-odf9).

The catalogs are Klassik/Localizable.xcstrings and Klassik/InfoPlist.xcstrings. The languages of the app are the
languages that the catalogs hold, and the source language is the catalog's `sourceLanguage`. The check fails when:

- a key lacks a text in a language of the catalogs, or a text is not "translated", or the catalog marks a key stale;
- the keys of a catalog are not sorted, a key stands twice, or the file is not in the format of the repository;
- no Swift code of the app and no entry of project.yml names a key;
- a plural key lacks a plural form that its language uses, or a text has other format specifiers than its key;
- `CFBundleLocalizations` in project.yml differs from the languages of the catalogs;
- a tip of Klassik/Tips.json names a title or a text that the catalog does not hold;
- the Swift code draws a literal that the catalog does not hold (Text, Button, L and the other calls below);
- a view truncates text (`lineLimit`, `minimumScaleFactor`, `truncationMode`) without a reason in
  scripts/truncation_allowed.txt.

python3 scripts/l10n_check.py                        runs the check
python3 scripts/l10n_check.py --sort                 sorts the keys of the catalogs and writes them in the
                                                     format of the repository. It changes no text.
python3 scripts/l10n_check.py --table --language xx  prints the source texts and the texts of language xx as a
                                                     Markdown table, for the review of that language
python3 scripts/l10n_check.py --review --language xx shows one text of language xx at a time, with the places of its
                                                     key. Enter accepts it, typed text replaces it in the catalog,
                                                     q stops. The next run continues. The state is
                                                     klassik/l10n-review-xx.json in $XDG_STATE_HOME or
                                                     ~/.local/state. A text that changes later comes again.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import sys
from typing import NamedTuple

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOGS = ("Klassik/Localizable.xcstrings", "Klassik/InfoPlist.xcstrings")
SORT = "python3 scripts/l10n_check.py --sort"
PROJECT = ROOT / "project.yml"
# The tips. The title and the text of each entry are catalog keys.
TIPS = "Klassik/Tips.json"
# The plural categories (CLDR) that a language uses, when they are not "one" and "other".
PLURAL_FORMS = {
    **dict.fromkeys(("fr", "es", "it", "pt", "ca"), ("one", "many", "other")),
    **dict.fromkeys(("ru", "uk", "pl", "cs", "lt", "he"), ("one", "few", "many", "other")),
    **dict.fromkeys(("ja", "ko", "zh", "vi", "th", "id", "ms", "tr"), ("other",)),
}
DEFAULT_PLURAL_FORMS = ("one", "other")
ALLOW = ROOT / "scripts" / "truncation_allowed.txt"

# Generated files hold no listener text.
EXEMPT_FILES = {
    "Klassik/Tokens.swift",
    "Klassik/Layout.swift",
}

# Calls whose first argument is a catalog key. A literal in a nested call is not read: the nested call is its own site.
KEY_CALLS = (
    "Text",
    "Button",
    "Toggle",
    "Picker",
    "Section",
    "LabeledContent",
    "Label",
    "Menu",
    "TextField",
    "SecureField",
    "NavigationLink",
    "InkLabel",
    "SectionHeading",
    "CountedHeading",
    "ContentUnavailableView",
    "Stepper",
    "control",
    "L",
    ".accessibilityLabel",
    ".accessibilityHint",
    ".accessibilityValue",
    ".navigationTitle",
    ".confirmationDialog",
    ".alert",
    ".help",
)
# A named argument that is a catalog key, in any call.
KEY_LABELS = ("title:", "prompt:", "description:", "message:", "label:")
# Modifiers that cut text. Each use needs its line in the allow list, with the reason.
TRUNCATING = re.compile(r"\.(lineLimit|minimumScaleFactor|truncationMode)\(")

SPECIFIER = re.compile(r"%(?:\d+\$)?(?:l|ll|h|hh|z)?[@dDuUxXoOfeEgGcCsSp]|%lld|%lf")
LETTER = re.compile(r"[A-Za-z]")


def specifiers(text: str) -> list[str]:
    """The format specifiers of a text, without position numbers, in order."""
    return [re.sub(r"\d+\$", "", match) for match in SPECIFIER.findall(text.replace("%%", ""))]


def shape(text: str) -> str:
    """A key without its argument types, so that a Swift interpolation matches the catalog key."""
    return SPECIFIER.sub("%@", text.replace("%%", "%"))


# MARK: Catalog


def values(localization: dict) -> dict[str, str]:
    """The texts of one language: "" for a plain text, the plural form for a variation."""
    found: dict[str, str] = {}
    unit = localization.get("stringUnit")
    if unit is not None:
        found["state"] = unit.get("state", "")
        found[""] = unit.get("value", "")
    for form, variation in (localization.get("variations", {}).get("plural", {})).items():
        unit = variation.get("stringUnit", {})
        found["state:" + form] = unit.get("state", "")
        found[form] = unit.get("value", "")
    return found


def plural_forms(language: str) -> tuple[str, ...]:
    return PLURAL_FORMS.get(language.split("-")[0], DEFAULT_PLURAL_FORMS)


def source_language(catalogs: dict[str, dict]) -> str:
    sources = {catalog.get("sourceLanguage") for catalog in catalogs.values()}
    return sources.pop() if len(sources) == 1 else ""


def languages_of(catalogs: dict[str, dict]) -> list[str]:
    """The source language first, then every language that a catalog holds."""
    source = source_language(catalogs)
    found = {source} if source else set()
    for catalog in catalogs.values():
        for entry in catalog.get("strings", {}).values():
            found |= set(entry.get("localizations", {}))
    return sorted(found, key=lambda code: (code != source, code))


def check_project(languages: list[str]) -> list[str]:
    match = re.search(r"CFBundleLocalizations:\s*\[([^\]]*)\]", PROJECT.read_text())
    if match is None:
        return [f"{PROJECT.name}: no CFBundleLocalizations"]
    declared = sorted(code.strip() for code in match.group(1).split(",") if code.strip())
    if declared != sorted(languages):
        return [f"{PROJECT.name}: CFBundleLocalizations {declared} differs from the catalogs {sorted(languages)}"]
    return []


def check_catalog(path: str, catalog: dict, languages: list[str], source: str) -> list[str]:
    problems: list[str] = []
    if not source or catalog.get("sourceLanguage") != source:
        problems.append(f"{path}: its source language differs from the other catalogs")
    for key, entry in catalog.get("strings", {}).items():
        where = f"{path}: {key!r}"
        if entry.get("extractionState") == "stale":
            problems.append(f"{where}: stale; no code uses this key")
        localizations = entry.get("localizations", {})
        plural = any("variations" in localizations.get(language, {}) for language in languages)
        for language in languages:
            localization = localizations.get(language)
            if localization is None:
                # The source text is the key itself.
                if language != source or plural:
                    problems.append(f"{where}: no {language} text")
                continue
            texts = values(localization)
            if plural:
                if "variations" not in localization:
                    problems.append(f"{where}: {language} has no plural forms")
                    continue
                for form in plural_forms(language):
                    if form not in texts:
                        problems.append(f"{where}: {language} lacks the plural form {form}")
            elif "" not in texts:
                problems.append(f"{where}: {language} has no text")
                continue
            for name, text in texts.items():
                if name.startswith("state"):
                    if text != "translated":
                        problems.append(f"{where}: {language} {name or 'text'} is {text!r}, not translated")
                    continue
                if not text.strip():
                    problems.append(f"{where}: {language} {name or 'text'} is empty")
                    continue
                wanted = sorted(specifiers(key))
                has = sorted(specifiers(text))
                # The singular form may name the number in words ("one recording").
                if name == "one" and set(has) <= set(wanted):
                    continue
                if has != wanted:
                    problems.append(f"{where}: {language} {name or 'text'} has the specifiers {has}, the key {wanted}")
    return problems


def check_order(path: str, catalog: dict) -> list[str]:
    """The first key out of order.

    Sorted keys let two branches add texts without a conflict, because new keys seldom meet in one place. The order is
    by code point, as `xcstringstool` writes it. The Xcode editor sorts with `localizedStandardCompare`, which only
    Foundation has, and this check runs on Linux.
    """
    keys = list(catalog.get("strings", {}))
    for before, key in zip(keys, keys[1:], strict=False):
        if key < before:
            return [f"{path}: {key!r} stands after {before!r}; sort the keys: {SORT}"]
    return []


def check_doubles(path: str, text: str) -> list[str]:
    """The keys that stand twice in one object. `json` keeps only the last one, so a write would drop a text."""
    problems: list[str] = []

    def walk(pairs: tuple, parents: list[str]) -> None:
        seen: set[str] = set()
        for key, value in pairs:
            place = [*parents, repr(key)]
            if key in seen:
                problems.append(f"{path}: {' > '.join(place)} stands twice; keep one")
            seen.add(key)
            if isinstance(value, tuple):
                walk(value, place)

    walk(json.loads(text, object_pairs_hook=tuple), [])
    return problems


def check_format(path: str, text: str) -> list[str]:
    """What a write by this script would change in the file besides the order.

    Xcode writes another spacing. The next write by this script would then change every line, and conflict with every
    branch that adds a text.
    """
    problems = check_doubles(path, text)
    if not problems and dump(json.loads(text)) != text:
        problems.append(f"{path}: not in the format of the repository; write it again: {SORT}")
    return problems


# MARK: Swift literals


def read_literal(text: str, start: int) -> tuple[str, int]:
    """The string literal that begins at text[start] == '"', as the key it makes, and the index after it."""
    assert text[start] == '"'
    out: list[str] = []
    i = start + 1
    while i < len(text):
        c = text[i]
        if c == '"':
            return "".join(out), i + 1
        if c == "\\":
            n = text[i + 1]
            if n == "(":
                depth, i = 1, i + 2
                while depth:
                    if text[i] == '"':
                        _, i = read_literal(text, i)
                        continue
                    depth += {"(": 1, ")": -1}.get(text[i], 0)
                    i += 1
                out.append("%@")
                continue
            if n == "u":
                end = text.index("}", i)
                out.append(chr(int(text[i + 3 : end], 16)))
                i = end + 1
                continue
            out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'"}.get(n, n))
            i += 2
            continue
        out.append(c)
        i += 1
    raise ValueError("unterminated string literal")


def skip_string(text: str, start: int) -> int:
    return read_literal(text, start)[1]


def argument(text: str, start: int) -> tuple[str, int]:
    """The text of the call argument list that starts after text[start - 1] == '(', up to its matching ')'."""
    depth, i = 1, start
    while i < len(text):
        c = text[i]
        if c == '"':
            i = skip_string(text, i)
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return text[start:i], i + 1
        i += 1
    return text[start:], len(text)


def direct_literals(arguments: str, first_only: bool) -> list[str]:
    """The literals of the first argument that no nested call holds, such as both branches of a ternary."""
    found: list[str] = []
    i, depth = 0, 0
    # Parentheses of a call hide their literals. Parentheses that only group do not.
    stack: list[bool] = []
    while i < len(arguments):
        c = arguments[i]
        if c == '"':
            literal, after = read_literal(arguments, i)
            # A literal that a comparison reads is no text to draw.
            if not any(stack) and not arguments[:i].rstrip().endswith(("==", "!=")):
                found.append(literal)
            i = after
            continue
        if c == "(":
            before = arguments[:i].rstrip()
            call = bool(before) and (before[-1].isalnum() or before[-1] in "_.>?!")
            stack.append(call)
            depth += 1
        elif c == ")":
            if stack:
                stack.pop()
            depth -= 1
        elif c == "," and depth == 0 and first_only:
            break
        i += 1
    return found


def swift_keys(text: str) -> list[tuple[int, str]]:
    """(line, key) for each literal that the code draws through a catalog call."""
    found: list[tuple[int, str]] = []
    pattern = re.compile(r"(?<![\w])(" + "|".join(re.escape(call) for call in KEY_CALLS) + r")\(")
    for match in pattern.finditer(text):
        call = match.group(1)
        # `.accessibilityLabel` is a modifier: its dot belongs to the call. A bare name must not follow a dot.
        if not call.startswith(".") and match.start() > 0 and text[match.start() - 1] == ".":
            continue
        arguments, _ = argument(text, match.end())
        if arguments.lstrip().startswith("verbatim:"):
            continue
        line = text.count("\n", 0, match.start()) + 1
        for key in direct_literals(arguments, first_only=True):
            found.append((line, key))
    label = re.compile(r"\b(" + "|".join(re.escape(name) for name in KEY_LABELS) + r")\s*\"")
    for match in label.finditer(text):
        # `title:` of an Item, a CapsuleLabel and the like take a key. A struct field of a plain String does not
        # draw: it appears in a call that is read above, or in an `L(`.
        quote = match.end() - 1
        key, _ = read_literal(text, quote)
        line = text.count("\n", 0, match.start()) + 1
        start = text.rfind("\n", 0, match.start()) + 1
        # A dispatch queue label and a role label are identities. A listener reads a role through `displayLabel`.
        if any(name in text[start : match.start()] for name in ("DispatchQueue(", "Line(", "Entry(", "Roles.")):
            continue
        found.append((line, key))
    return found


def check_swift(catalog_keys: set[str]) -> list[str]:
    shapes = {shape(key) for key in catalog_keys}
    problems: list[str] = []
    for path in sorted((ROOT / "Klassik").rglob("*.swift")):
        relative = path.relative_to(ROOT).as_posix()
        if relative in EXEMPT_FILES:
            continue
        text = path.read_text()
        for line, key in swift_keys(text):
            if not LETTER.search(SPECIFIER.sub("", key)) or shape(key) in shapes:
                continue
            problems.append(f"{relative}:{line}: {key!r} is not in the catalog")
    return problems


# MARK: Tips


def tip_keys(root: pathlib.Path) -> list[tuple[int, str]]:
    """(line, key) for the title and the text of each tip."""
    path = root / TIPS
    if not path.exists():
        return []
    source = path.read_text(encoding="utf-8")
    lines = source.splitlines()
    found: list[tuple[int, str]] = []
    for tip in json.loads(source):
        for name in ("title", "text"):
            entry = f'"{name}": {json.dumps(tip[name], ensure_ascii=False)}'
            found.append((next((n for n, line in enumerate(lines, 1) if entry in line), 1), tip[name]))
    return found


def check_tips(root: pathlib.Path, catalog_keys: set[str]) -> list[str]:
    return [f"{TIPS}:{line}: {key!r} is not in the catalog" for line, key in tip_keys(root) if key not in catalog_keys]


# MARK: Truncation


def allowed() -> dict[str, set[str]]:
    """The lines that may truncate, by file. A line of the list is "path: code  # reason"."""
    found: dict[str, set[str]] = {}
    if not ALLOW.exists():
        return found
    for raw in ALLOW.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        entry, _, reason = line.partition("  # ")
        path, _, code = entry.partition(": ")
        if not reason.strip():
            raise SystemExit(f"{ALLOW.name}: the line has no reason: {line}")
        found.setdefault(path.strip(), set()).add(code.strip())
    return found


def check_truncation() -> list[str]:
    listed = allowed()
    problems: list[str] = []
    for path in sorted((ROOT / "Klassik").rglob("*.swift")):
        relative = path.relative_to(ROOT).as_posix()
        if relative in EXEMPT_FILES:
            continue
        for number, line in enumerate(path.read_text().splitlines(), 1):
            code = line.strip()
            if code.startswith("//") or not TRUNCATING.search(code):
                continue
            if code not in listed.get(relative, set()):
                problems.append(f"{relative}:{number}: {code} truncates text; wrap it, or list it with a reason")
    return problems


# MARK: Table


def table(catalogs: dict[str, dict], language: str) -> str:
    """The source texts against the texts of `language`."""
    source = source_language(catalogs)
    rows = [f"| {source} | {language} |", "| --- | --- |"]

    def cell(text: str) -> str:
        return text.replace("|", "\\|").replace("\n", " ").replace("\u00a0", "~")

    for catalog in catalogs.values():
        for key, entry in sorted(catalog.get("strings", {}).items()):
            localizations = entry.get("localizations", {})
            other = values(localizations.get(language, {}))
            original = values(localizations.get(source, {}))
            if "" in other:
                rows.append(f"| {cell(original.get('', key))} | {cell(other[''])} |")
            else:
                for form in plural_forms(language):
                    rows.append(f"| {cell(original.get(form, key))} ({form}) | {cell(other.get(form, ''))} ({form}) |")
    return "\n".join(rows)


def read(root: pathlib.Path, path: str) -> str:
    """The text of a catalog with its line ends as they are."""
    return (root / path).read_bytes().decode("utf-8")


def load(root: pathlib.Path = ROOT) -> dict[str, dict]:
    return {path: json.loads((root / path).read_text(encoding="utf-8")) for path in CATALOGS if (root / path).exists()}


# MARK: Review


class Term(NamedTuple):
    """One text to review: a plain text, or one plural form of a key."""

    catalog: str
    key: str
    form: str
    source: str
    text: str

    @property
    def id(self) -> str:
        return json.dumps([self.catalog, self.key, self.form], ensure_ascii=False)


def terms(catalogs: dict[str, dict], language: str) -> list[Term]:
    """The texts of `language`, in the order of the catalogs."""
    source = source_language(catalogs)
    found: list[Term] = []
    for path, catalog in catalogs.items():
        for key, entry in catalog.get("strings", {}).items():
            localizations = entry.get("localizations", {})
            original = values(localizations.get(source, {}))
            for form, text in values(localizations.get(language, {})).items():
                if not form.startswith("state"):
                    english = original.get(form) or original.get("other") or original.get("") or key
                    found.append(Term(path, key, form, english, text))
    return found


def pending(found: list[Term], done: dict[str, list[str]]) -> list[Term]:
    """The terms without a review of their current source and text."""
    return [term for term in found if done.get(term.id) != [term.source, term.text]]


def state_path(language: str) -> pathlib.Path:
    state = os.environ.get("XDG_STATE_HOME") or pathlib.Path.home() / ".local" / "state"
    return pathlib.Path(state) / "klassik" / f"l10n-review-{language}.json"


def dump(catalog: dict) -> str:
    """A catalog in the format of the repository."""
    return json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"


def replace_file(path: pathlib.Path, text: str) -> None:
    """Writes the whole file or nothing, so that a closed terminal leaves no half file."""
    draft = path.with_name(path.name + ".tmp")
    draft.write_bytes(text.encode("utf-8"))
    draft.replace(path)


def stop_on(problems: list[str]) -> None:
    if problems:
        raise SystemExit("\n".join(problems))


def sort_catalogs(root: pathlib.Path) -> None:
    """Writes every catalog sorted and in the format of the repository, or none when a key stands twice."""
    catalogs = load(root)
    stop_on([problem for path in catalogs for problem in check_doubles(path, read(root, path))])
    for path, catalog in catalogs.items():
        catalog["strings"] = dict(sorted(catalog["strings"].items()))
        replace_file(root / path, dump(catalog))


def write_text(root: pathlib.Path, term: Term, language: str, text: str) -> None:
    path = root / term.catalog
    catalog = json.loads(path.read_text(encoding="utf-8"))
    localization = catalog["strings"][term.key]["localizations"][language]
    holder = localization["variations"]["plural"][term.form] if term.form else localization
    holder["stringUnit"].update(state="translated", value=text)
    replace_file(path, dump(catalog))


def literals(line: str) -> list[str]:
    """The string literals of one line of Swift, without those of a comment."""
    found: list[str] = []
    i = 0
    while i < len(line) and not line.startswith("//", i):
        if line[i] != '"':
            i += 1
            continue
        try:
            literal, i = read_literal(line, i)
        except (ValueError, IndexError):
            break
        found.append(literal)
    return found


def usages(root: pathlib.Path) -> list[tuple[str, str]]:
    """(text, place) for each place that can name a catalog key. A call that draws the key has a bare place."""
    found: list[tuple[str, str]] = []
    for path in sorted((root / "Klassik").rglob("*.swift")):
        relative = path.relative_to(root).as_posix()
        if relative in EXEMPT_FILES:
            continue
        text = path.read_text(encoding="utf-8")
        drawn = set(swift_keys(text))
        found += [(key, f"{relative}:{line}") for line, key in sorted(drawn)]
        for number, line in enumerate(text.splitlines(), 1):
            for literal in literals(line):
                if (number, literal) not in drawn:
                    found.append((literal, f"{relative}:{number} (literal)"))
    found += [(key, f"{TIPS}:{line}") for line, key in tip_keys(root)]
    # The keys of InfoPlist.xcstrings are the names of Info.plist entries.
    project = root / PROJECT.name
    if project.exists():
        for number, line in enumerate(project.read_text(encoding="utf-8").splitlines(), 1):
            name = line.strip().partition(":")[0]
            found.append((name, f"{PROJECT.name}:{number}"))
    return found


def places_of(found: list[tuple[str, str]], key: str) -> list[str]:
    """The places of a key. An interpolation hides its argument type, so that only the shape can match."""
    exact = [place for text, place in found if text == key]
    return list(dict.fromkeys(exact or [place for text, place in found if shape(text) == shape(key)]))


def check_unused(root: pathlib.Path, catalogs: dict[str, dict]) -> list[str]:
    """The keys that nothing names. A literal of the same text counts as a use, because code can pass a key on."""
    texts = {text for text, _ in usages(root)}
    shapes = {shape(text) for text in texts}
    return [
        f"{path}: {key!r}: no code uses this key; delete it"
        for path, catalog in catalogs.items()
        for key in catalog.get("strings", {})
        if key not in texts and shape(key) not in shapes
    ]


def visible(text: str) -> str:
    """A text on one terminal line. `table` shows a no-break space as "~" too."""
    return text.replace(" ", "~").replace("\n", "\\n")


def typed(answer: str, current: str) -> str:
    """The text that an answer means. It keeps the outer spaces of the current text."""
    lead = current[: len(current) - len(current.lstrip())]
    trail = current[len(current.rstrip()) :]
    return lead + answer.strip().replace("~", " ").replace("\\n", "\n") + trail


def review(root: pathlib.Path, language: str, state: pathlib.Path, ask=input, say=print) -> None:
    """Shows one term at a time. Each answer is saved before the next term."""
    catalogs = load(root)
    # A fix writes the whole file, so it must change no other line.
    stop_on([problem for path in catalogs for problem in check_format(path, read(root, path))])
    source = source_language(catalogs)
    found = terms(catalogs, language)
    done = json.loads(state.read_text(encoding="utf-8")) if state.exists() else {}
    waiting = pending(found, done)
    places = usages(root)
    count = len(found) - len(waiting)
    changed = 0
    say(f"Enter accepts, typed text replaces, q stops. ~ is a no-break space.\nState: {state}")
    for term in waiting:
        form = f"  (plural: {term.form})" if term.form else ""
        say(f"\n[{found.index(term) + 1}/{len(found)}] {term.catalog}{form}")
        for place in places_of(places, term.key) or ["no place found"]:
            say(f"  {place}")
        say(f"{source}: {visible(term.source)}\n{language}: {visible(term.text)}")
        while True:
            try:
                answer = ask("> ")
            except (EOFError, KeyboardInterrupt):
                answer = "q"
            if answer.strip() == "q":
                break
            text = typed(answer, term.text) if answer.strip() else term.text
            wanted, has = sorted(specifiers(term.key)), sorted(specifiers(text))
            # The singular form may name the number in words, as check_catalog allows.
            if has == wanted or (term.form == "one" and set(has) <= set(wanted)):
                break
            say(f"The text needs the specifiers {wanted}, not {has}.")
        if answer.strip() == "q":
            break
        if text != term.text:
            write_text(root, term, language, text)
            changed += 1
        done[term.id] = [term.source, text]
        state.parent.mkdir(parents=True, exist_ok=True)
        replace_file(state, json.dumps(done, ensure_ascii=False, indent=1) + "\n")
        count += 1
    say(f"\n{count} of {len(found)} terms reviewed, {changed} changed now.")
    if changed:
        say("Commit the changed catalog.")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Checks the localization of the app.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--sort", action="store_true", help="sort the catalogs and write the repository format")
    mode.add_argument("--table", action="store_true", help="print the texts of one language for review")
    mode.add_argument("--review", action="store_true", help="review one language term by term, and fix texts")
    parser.add_argument("--language", help="the language of --table and --review (required with them)")
    args = parser.parse_args(argv)
    catalogs = load(ROOT)
    languages = languages_of(catalogs)
    if args.table or args.review:
        if args.language is None:
            name = "--table" if args.table else "--review"
            parser.error(f"{name} needs --language, one of: " + ", ".join(languages[1:]))
        if args.language not in languages[1:]:
            parser.error(f"{args.language!r} is not a language of the catalogs: " + ", ".join(languages[1:]))
        if args.table:
            print(table(catalogs, args.language))
        else:
            import readline  # noqa: F401  Line editing for input().

            review(ROOT, args.language, state_path(args.language))
        return 0
    if args.language:
        parser.error("--language belongs to --table and --review")
    if args.sort:
        sort_catalogs(ROOT)
        return 0
    source = source_language(catalogs)
    problems: list[str] = []
    keys: set[str] = set()
    for path, catalog in catalogs.items():
        problems += check_catalog(path, catalog, languages, source)
        problems += check_format(path, read(ROOT, path))
        problems += check_order(path, catalog)
        keys |= set(catalog.get("strings", {}))
    if not catalogs:
        problems.append("no catalog: " + ", ".join(CATALOGS))
    problems += check_project(languages)
    problems += check_swift(keys)
    problems += check_tips(ROOT, keys)
    problems += check_unused(ROOT, catalogs)
    problems += check_truncation()
    for problem in problems:
        print(f"::error::{problem}" if "GITHUB_ACTIONS" in os.environ else problem)
    print(f"{len(keys)} keys, {len(languages)} languages, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
