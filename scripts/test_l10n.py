"""Tests of scripts/l10n_check.py."""

import contextlib
import io
import json
import pathlib
import sys
import tempfile
import unittest
import unittest.mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import l10n_check  # noqa: E402


def unit(value, state="translated"):
    return {"stringUnit": {"state": state, "value": value}}


def catalog(strings):
    return {"sourceLanguage": "en", "strings": strings, "version": "1.0"}


def plural(one, other, state="translated"):
    return {"variations": {"plural": {"one": unit(one, state), "other": unit(other, state)}}}


class CatalogTests(unittest.TestCase):
    def check(self, strings, languages=("en", "de")):
        return l10n_check.check_catalog("Test.xcstrings", catalog(strings), list(languages), "en")

    def test_a_translated_key_passes(self):
        self.assertEqual(self.check({"Pause": {"localizations": {"de": unit("Pause")}}}), [])

    def test_a_key_without_a_language_fails(self):
        self.assertIn("no de text", self.check({"Pause": {}})[0])

    def test_a_text_that_waits_for_review_fails(self):
        problems = self.check({"Pause": {"localizations": {"de": unit("Pause", "needs_review")}}})
        self.assertIn("not translated", problems[0])

    def test_a_stale_key_fails(self):
        problems = self.check({"Old": {"extractionState": "stale", "localizations": {"de": unit("Alt")}}})
        self.assertIn("stale", problems[0])

    def test_an_empty_text_fails(self):
        self.assertIn("empty", self.check({"Pause": {"localizations": {"de": unit(" ")}}})[0])

    def test_a_missing_specifier_fails(self):
        problems = self.check({"%lld works": {"localizations": {"de": unit("Werke")}}})
        self.assertIn("specifiers", problems[0])

    def test_a_moved_specifier_passes(self):
        strings = {"%@ of %@": {"localizations": {"de": unit("%2$@ von %1$@")}}}
        self.assertEqual(self.check(strings), [])

    def test_a_percent_sign_is_no_specifier(self):
        strings = {"100%% sure": {"localizations": {"de": unit("100%% sicher")}}}
        self.assertEqual(self.check(strings), [])

    def test_every_language_of_the_catalog_is_checked(self):
        strings = {"Pause": {"localizations": {"de": unit("Pause"), "fr": unit("Pause")}}}
        self.assertEqual(self.check(strings, ("en", "de", "fr")), [])
        strings = {"Pause": {"localizations": {"de": unit("Pause")}}}
        self.assertEqual(self.check(strings, ("en", "de", "fr")), ["Test.xcstrings: 'Pause': no fr text"])

    def test_a_plural_needs_the_forms_of_its_language(self):
        def forms(*names):
            return {"variations": {"plural": {name: unit("%lld x") for name in names}}}

        fr = {"localizations": {"en": plural("%lld a", "%lld b"), "fr": forms("one", "other")}}
        self.assertIn("lacks the plural form many", self.check({"%lld a": fr}, ("en", "fr"))[0])
        zh = {"localizations": {"en": plural("%lld a", "%lld b"), "zh": forms("other")}}
        self.assertEqual(self.check({"%lld a": zh}, ("en", "zh")), [])

    def test_plural_keys_need_both_forms_in_both_languages(self):
        good = {"localizations": {"en": plural("%lld work", "%lld works"), "de": plural("%lld Werk", "%lld Werke")}}
        self.assertEqual(self.check({"%lld works": good}), [])
        only_german = {"localizations": {"de": plural("%lld Werk", "%lld Werke")}}
        self.assertIn("no en text", self.check({"%lld works": only_german})[0])
        flat = {"localizations": {"en": plural("%lld work", "%lld works"), "de": unit("%lld Werke")}}
        self.assertIn("no plural forms", self.check({"%lld works": flat})[0])

    def test_the_singular_may_name_the_number_in_words(self):
        strings = {
            "%lld works": {
                "localizations": {"en": plural("one work", "%lld works"), "de": plural("ein Werk", "%lld Werke")}
            }
        }
        self.assertEqual(self.check(strings), [])

    def test_a_catalog_needs_the_source_language(self):
        problems = l10n_check.check_catalog("T", {"sourceLanguage": "fr", "strings": {}}, ["en"], "en")
        self.assertIn("source language", problems[0])

    def test_the_languages_are_the_source_and_every_catalog_language(self):
        strings = {
            "A": {"localizations": {"fr": unit("A"), "de": unit("A")}},
            "B": {"localizations": {"es": unit("B")}},
        }
        self.assertEqual(l10n_check.languages_of({"T": catalog(strings)}), ["en", "de", "es", "fr"])


class OrderTests(unittest.TestCase):
    def test_sorted_keys_pass(self):
        strings = dict.fromkeys(["%@ of %@", "Album", "Works", "album", "\u201c%@\u201d"], {})
        self.assertEqual(l10n_check.check_order("T", catalog(strings)), [])

    def test_a_wrong_order_fails_and_names_the_repair(self):
        problems = l10n_check.check_order("T", catalog(dict.fromkeys(["Album", "Works", "Pause", "Clear"], {})))
        self.assertEqual(len(problems), 1)
        self.assertIn("'Pause' stands after 'Works'", problems[0])
        self.assertIn("python3 scripts/l10n_check.py --sort", problems[0])

    def check(self, text):
        """The output of the check on a repository with this catalog file."""
        printed = io.StringIO()
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "Klassik").mkdir()
            (root / l10n_check.CATALOGS[0]).write_text(text, encoding="utf-8")
            (root / l10n_check.TIPS).write_bytes((l10n_check.ROOT / l10n_check.TIPS).read_bytes())
            with unittest.mock.patch.object(l10n_check, "ROOT", root), contextlib.redirect_stdout(printed):
                self.assertEqual(l10n_check.main([]), 1)
        return printed.getvalue()

    def test_the_check_reads_the_order(self):
        printed = self.check(dumped({"Works": {}, "Album": {}}))
        self.assertIn("'Album' stands after 'Works'", printed)
        self.assertNotIn("format of the repository", printed)

    def test_the_check_refuses_the_spacing_of_xcode_and_names_the_repair(self):
        printed = self.check(xcode_spacing(dict(sorted(REVIEW_STRINGS.items()))))
        self.assertIn(f"not in the format of the repository; write it again: {l10n_check.SORT}", printed)
        self.assertNotIn("stands after", printed)

    def test_the_check_refuses_a_key_that_stands_twice(self):
        self.assertIn("'strings' > 'Pause' stands twice", self.check(TWICE))

    def test_a_language_that_stands_twice_is_named_with_its_key(self):
        text = dumped({"Pause": {"localizations": {"de": unit("Anhalten"), "xx": unit("Pause")}}})
        problems = l10n_check.check_doubles("T", text.replace('"xx"', '"de"'))
        self.assertEqual(problems, ["T: 'strings' > 'Pause' > 'localizations' > 'de' stands twice; keep one"])

    def sort(self, text):
        """The catalog file after --sort."""
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "Klassik").mkdir()
            path = root / l10n_check.CATALOGS[0]
            path.write_text(text, encoding="utf-8")
            try:
                l10n_check.sort_catalogs(root)
            finally:
                self.left = path.read_text(encoding="utf-8")
        return self.left

    def test_the_sort_moves_whole_entries_and_nothing_else(self):
        text = self.sort(dumped(REVIEW_STRINGS))
        self.assertEqual(
            text, dumped({key: REVIEW_STRINGS[key] for key in ["%lld works", "Composed\u00a0%@", "Pause"]})
        )
        self.assertEqual(l10n_check.check_order("T", json.loads(text)), [])

    def test_the_sort_writes_the_spacing_of_xcode_in_the_repository_format(self):
        text = self.sort(xcode_spacing(REVIEW_STRINGS))
        self.assertEqual(text, dumped(dict(sorted(REVIEW_STRINGS.items()))))
        self.assertEqual(l10n_check.check_format("T", text), [])

    def test_the_sort_refuses_a_key_that_stands_twice_and_names_it(self):
        with self.assertRaisesRegex(SystemExit, "'Pause' stands twice"):
            self.sort(TWICE)
        self.assertEqual(self.left, TWICE)


class SwiftTests(unittest.TestCase):
    def keys(self, code):
        return [key for _, key in l10n_check.swift_keys(code)]

    def test_view_calls_give_their_first_literal(self):
        code = 'Text("Library")\nButton("Done", action: done)\nSection("Result") { Text(item.title) }'
        self.assertEqual(self.keys(code), ["Library", "Done", "Result"])

    def test_both_branches_of_a_ternary_count(self):
        self.assertEqual(self.keys('Text(on ? "Yes" : "No")'), ["Yes", "No"])

    def test_a_nested_call_is_its_own_site(self):
        self.assertEqual(self.keys('Text(L("Inner"))'), ["Inner"])

    def test_interpolations_become_specifiers(self):
        self.assertEqual(self.keys('L("\\(count) works in \\(name.uppercased())")'), ["%@ works in %@"])

    def test_a_comparison_is_no_text(self):
        self.assertEqual(self.keys('Text(kind == "composer" ? "A" : "B")'), ["A", "B"])

    def test_verbatim_and_values_are_no_keys(self):
        self.assertEqual(self.keys('Text(verbatim: "raw")\nLabeledContent("Name", value: "x")'), ["Name"])

    def test_modifiers_with_text(self):
        self.assertEqual(self.keys('.accessibilityLabel("Close")\n.navigationTitle("Title")'), ["Close", "Title"])

    def test_escapes_decode(self):
        self.assertEqual(self.keys('L("A\\u{00A0}B \\"q\\"")'), ['A\u00a0B "q"'])

    def test_a_dispatch_queue_label_is_no_key(self):
        self.assertEqual(self.keys('DispatchQueue(label: "de.whnr.queue")'), [])

    def test_shapes_ignore_the_argument_type(self):
        self.assertEqual(l10n_check.shape("%lld of %@ on 100%%"), l10n_check.shape("%@ of %@ on 100%%"))


class TipTests(unittest.TestCase):
    def root(self, directory, *tips):
        root = pathlib.Path(directory)
        (root / "Klassik").mkdir()
        (root / "Klassik" / "Tips.json").write_text(json.dumps(tips, indent=2), encoding="utf-8")
        return root

    def test_a_tip_text_without_a_catalog_key_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.root(directory, {"id": "rows", "title": "Known", "text": "Unknown"})
            problems = l10n_check.check_tips(root, {"Known"})
        self.assertEqual(problems, ["Klassik/Tips.json:5: 'Unknown' is not in the catalog"])

    def test_a_tip_names_its_keys_and_nothing_else(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.root(directory, {"id": "rows", "symbol": "star", "title": "Title", "text": "Text"})
            strings = catalog(dict.fromkeys(["Title", "Text", "star"], {}))
            problems = l10n_check.check_unused(root, {"T": strings})
        self.assertEqual(problems, ["T: 'star': no code uses this key; delete it"])

    def test_the_tips_of_the_app_are_read(self):
        self.assertGreaterEqual(len(l10n_check.tip_keys(l10n_check.ROOT)), 14)


class UnusedKeyTests(unittest.TestCase):
    def unused(self, strings, code, project=""):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "Klassik").mkdir()
            (root / "Klassik" / "A.swift").write_text(code, encoding="utf-8")
            (root / "project.yml").write_text(project, encoding="utf-8")
            return l10n_check.check_unused(root, {"T": catalog(dict.fromkeys(strings, {}))})

    def test_a_key_that_no_code_names_fails(self):
        problems = self.unused(["Pause", "Old"], 'Text("Pause")')
        self.assertEqual(problems, ["T: 'Old': no code uses this key; delete it"])

    def test_a_key_in_a_comment_only_fails(self):
        self.assertEqual(len(self.unused(["Old"], '// "Old"\n')), 1)

    def test_an_interpolation_uses_its_key(self):
        self.assertEqual(self.unused(["%lld of %@ match"], 'L("\\(count) of \\(total) match")'), [])

    def test_a_literal_that_code_passes_on_is_a_use(self):
        self.assertEqual(self.unused(["No matches"], 'let title = "No matches"'), [])

    def test_an_entry_of_the_project_is_a_use(self):
        self.assertEqual(self.unused(["NSUsage"], "", "  NSUsage: text\n"), [])


class RepositoryTests(unittest.TestCase):
    def test_the_app_passes_its_own_check(self):
        self.assertEqual(l10n_check.main([]), 0)

    def test_each_catalog_is_in_the_format_that_the_review_writes(self):
        # The review refuses a catalog in another format, such as one without the final newline.
        for path, data in l10n_check.load().items():
            with self.subTest(path=path):
                self.assertEqual((l10n_check.ROOT / path).read_text(encoding="utf-8"), l10n_check.dump(data))

    def test_the_table_prints_the_source_against_the_chosen_language(self):
        catalogs = l10n_check.load()
        language = l10n_check.languages_of(catalogs)[1]
        rows = l10n_check.table(catalogs, language).splitlines()
        self.assertEqual(rows[0], f"| en | {language} |")
        self.assertGreater(len(rows), 300)

    def test_the_table_needs_a_language_of_the_catalogs(self):
        with self.assertRaises(SystemExit):
            l10n_check.main(["--table"])
        with self.assertRaises(SystemExit):
            l10n_check.main(["--table", "--language", "xx"])


REVIEW_STRINGS = {
    "Pause": {"localizations": {"de": unit("Anhalten")}},
    "%lld works": {"localizations": {"en": plural("%lld work", "%lld works"), "de": plural("%lld Werk", "%lld Werke")}},
    "Composed %@": {"localizations": {"de": unit("Komponiert %@")}},
}


def dumped(strings):
    return json.dumps(catalog(strings), ensure_ascii=False, indent=2) + "\n"


def xcode_spacing(strings):
    """The spacing of a save in Xcode: a space before the colon, and no line end after the last brace."""
    return json.dumps(catalog(strings), ensure_ascii=False, indent=2, separators=(",", " : "))


# A merge that keeps both sides can leave the same key twice.
TWICE = dumped({"Pause": {}, "Other": {}}).replace("Other", "Pause")


class ReviewTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = pathlib.Path(directory.name)
        (self.root / "Klassik").mkdir()
        self.path = self.root / l10n_check.CATALOGS[0]
        self.path.write_text(dumped(REVIEW_STRINGS), encoding="utf-8")
        (self.root / "Klassik" / "A.swift").write_text('// "Pause"\nText("Pause")\nlet name = "Pause"\n')
        self.state = self.root / "state" / "review.json"

    def review(self, *answers):
        """Runs a review that gets these answers, then the end of input. Returns what it printed."""
        waiting = list(answers)
        printed = []

        def ask(prompt):
            if not waiting:
                raise EOFError
            return waiting.pop(0)

        l10n_check.review(self.root, "de", self.state, ask=ask, say=printed.append)
        self.assertEqual(waiting, [])
        return "\n".join(printed)

    def text(self):
        return self.path.read_text(encoding="utf-8")

    def terms(self):
        return l10n_check.terms({l10n_check.CATALOGS[0]: json.loads(self.text())}, "de")

    def test_terms_keep_the_catalog_order_with_one_term_per_plural_form(self):
        self.assertEqual(
            [(term.key, term.form, term.source, term.text) for term in self.terms()],
            [
                ("Pause", "", "Pause", "Anhalten"),
                ("%lld works", "one", "%lld work", "%lld Werk"),
                ("%lld works", "other", "%lld works", "%lld Werke"),
                ("Composed %@", "", "Composed %@", "Komponiert %@"),
            ],
        )

    def test_a_done_term_is_not_pending(self):
        terms = self.terms()
        done = {terms[0].id: [terms[0].source, terms[0].text]}
        self.assertEqual(l10n_check.pending(terms, done), terms[1:])

    def test_a_term_that_changed_after_its_review_is_pending_again(self):
        terms = self.terms()
        done = {terms[0].id: [terms[0].source, "Pausieren"]}
        self.assertEqual(l10n_check.pending(terms, done), terms)

    def test_a_stopped_review_resumes_at_the_next_term(self):
        self.assertIn("Anhalten", self.review("", "q"))
        printed = self.review("q")
        self.assertNotIn("Anhalten", printed)
        self.assertIn("%lld Werk", printed)
        self.assertEqual(self.text(), dumped(REVIEW_STRINGS))

    def test_the_end_of_input_stops_like_q(self):
        self.review("")
        self.assertNotIn("Anhalten", self.review())

    def test_a_fix_changes_only_its_line(self):
        before = self.text().splitlines(keepends=True)
        self.review("Pausieren", "q")
        after = self.text().splitlines(keepends=True)
        self.assertEqual(len(before), len(after))
        changed = [(old, new) for old, new in zip(before, after) if old != new]
        self.assertEqual(changed, [(changed[0][0], changed[0][0].replace("Anhalten", "Pausieren"))])
        self.assertIn("Anhalten", changed[0][0])

    def test_a_fix_of_a_plural_form_changes_only_that_form(self):
        self.review("", "", "%lld Stücke", "q")
        self.assertEqual(self.text(), dumped(REVIEW_STRINGS).replace('"%lld Werke"', '"%lld Stücke"'))

    def test_a_tilde_stands_for_a_no_break_space(self):
        printed = self.review("", "", "", "Entstanden~%@")
        self.assertIn("Komponiert~%@", printed)
        self.assertEqual(self.terms()[-1].text, "Entstanden %@")

    def test_a_fix_with_other_specifiers_is_asked_again(self):
        printed = self.review("", "", "Werk", "%d Werke", "", "q")
        self.assertIn("specifiers", printed)
        self.assertEqual(self.text(), dumped(REVIEW_STRINGS))

    def test_the_review_shows_where_the_key_is_used(self):
        printed = self.review("q")
        self.assertIn("Klassik/A.swift:2", printed)
        self.assertIn("Klassik/A.swift:3", printed)
        self.assertNotIn("Klassik/A.swift:1", printed)

    def test_a_finished_review_says_so(self):
        self.assertIn("4 of 4", self.review("", "", "", ""))
        self.assertIn("4 of 4", self.review())

    def test_a_catalog_in_another_format_is_not_rewritten(self):
        other = json.dumps(catalog(REVIEW_STRINGS), indent=4)
        self.path.write_text(other, encoding="utf-8")
        with self.assertRaises(SystemExit):
            self.review("Pausieren")
        self.assertEqual(self.text(), other)

    def test_the_state_is_under_the_state_folder_of_the_user(self):
        with unittest.mock.patch.dict("os.environ", {"XDG_STATE_HOME": "/somewhere"}):
            self.assertEqual(l10n_check.state_path("de"), pathlib.Path("/somewhere/klassik/l10n-review-de.json"))

    def test_the_review_needs_a_language_of_the_catalogs(self):
        for arguments in (["--review"], ["--review", "--language", "xx"], ["--review", "--table", "--language", "de"]):
            with self.assertRaises(SystemExit):
                l10n_check.main(arguments)

    def test_a_failure_text_and_a_key_of_the_info_plist_have_a_place_of_use(self):
        places = l10n_check.usages(l10n_check.ROOT)
        for key, file in (
            ("This iPhone could not read the track.", "Klassik/PlaybackFailureText.swift"),
            ("NSLocalNetworkUsageDescription", "project.yml"),
        ):
            self.assertIn(file, " ".join(l10n_check.places_of(places, key)))

    def test_the_app_catalogs_have_the_format_that_the_review_writes(self):
        for path, data in l10n_check.load().items():
            self.assertEqual(l10n_check.dump(data), (l10n_check.ROOT / path).read_bytes().decode(), path)


if __name__ == "__main__":
    unittest.main()
