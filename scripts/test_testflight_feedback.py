# /// script
# requires-python = ">=3.12"
# dependencies = ["pyjwt[crypto]"]
# ///
"""The public run of testflight-feedback.yml keeps only IDs, counts and generic device data."""

import contextlib
import io
import json
import pathlib
import re
import tempfile
import unittest
from unittest.mock import patch

from testflight_feedback import app_id, crash_log_present, main, select_new

WORKFLOW = pathlib.Path(__file__).resolve().parent.parent / ".github/workflows/testflight-feedback.yml"


class AppLookupTests(unittest.TestCase):
    def test_exact_bundle_id_wins_over_prefix_match(self):
        apps = [
            {"id": "lab", "attributes": {"bundleId": "de.whnr.klassik.lab"}},
            {"id": "app", "attributes": {"bundleId": "de.whnr.klassik"}},
        ]
        with patch("testflight_feedback.get", return_value={"data": apps}):
            self.assertEqual(app_id(), "app")

    def test_missing_app_names_the_bundle_id(self):
        apps = [{"id": "lab", "attributes": {"bundleId": "de.whnr.klassik.lab"}}]
        with patch("testflight_feedback.get", return_value={"data": apps}):
            with self.assertRaisesRegex(SystemExit, r"bundle ID de\.whnr\.klassik$"):
                app_id()


def note(id, created="2026-12-08T05:00:00Z"):
    return {"id": id, "attributes": {"createdDate": created}}


class NewNoteTests(unittest.TestCase):
    def test_only_unseen_notes_are_new_and_all_become_seen(self):
        new, seen = select_new([note("a"), note("b")], seen={"a", "gone"})
        self.assertEqual([n["id"] for n in new], ["b"])
        self.assertEqual(seen, {"a", "b", "gone"})

    def test_without_state_only_notes_after_the_last_manual_filing_are_new(self):
        notes = [note("filed", "2026-12-04T18:00:00Z"), note("later", "2026-12-07T12:00:00Z")]
        new, seen = select_new(notes, seen=None)
        self.assertEqual([n["id"] for n in new], ["later"])
        self.assertEqual(seen, {"filed", "later"})


# Tester data that ASC returns. None of it may reach the log or a file.
SECRETS = (
    "tester@example.invalid",
    "Ada",
    "Lovelace",
    "Player title cut",
    "CrashSecret",
    "Thread 0",
    "Europe/Berlin",
    "screenshot-secret",
)
PERSONAL = {"email": "tester@example.invalid", "firstName": "Ada", "lastName": "Lovelace", "timeZone": "Europe/Berlin"}
GENERIC = {"deviceModel": "iPhone17_1", "osVersion": "27.0", "deviceFamily": "IPHONE", "batteryPercentage": 80}


def fake_api(path, **params):
    if path == "/v1/apps":
        return {"data": [{"id": "app", "attributes": {"bundleId": "de.whnr.klassik"}}]}
    build = {"relationships": {"build": {"data": {"id": "b"}}}}
    included = [{"type": "builds", "id": "b", "attributes": {"version": "92"}}]
    if path.endswith("/betaFeedbackScreenshotSubmissions"):
        old = note("old", "2026-12-04T18:00:00Z") | build
        shot = note("shot", "2026-12-07T20:00:00Z") | build
        shot["attributes"] |= PERSONAL | GENERIC
        shot["attributes"] |= {
            "comment": "Player title cut on the second line",
            "screenshots": [
                {"url": "https://example.invalid/screenshot-secret/1"},
                {"url": "https://example.invalid/2"},
            ],
        }
        return {"data": [old, shot], "included": included}
    if path.endswith("/betaFeedbackCrashSubmissions"):
        crash = note("crash", "2026-12-08T01:00:00Z") | build
        crash["attributes"] |= PERSONAL | GENERIC | {"comment": None}
        return {"data": [crash], "included": included}
    if path.endswith("/crashLog"):
        return {"data": {"attributes": {"logText": "Thread 0 crashed in CrashSecret"}}}
    raise AssertionError(path)


def no_download(*args, **kwargs):
    raise AssertionError("the run downloads no screenshot")


class DailyRunTests(unittest.TestCase):
    def run_once(self, folder, state, api=fake_api):
        out = pathlib.Path(folder) / "out"
        with (
            patch("testflight_feedback.token", return_value="t"),
            patch("testflight_feedback.get", side_effect=api),
            patch("urllib.request.urlretrieve", side_effect=no_download),
            patch("urllib.request.urlopen", side_effect=no_download),
            contextlib.redirect_stdout(io.StringIO()) as output,
        ):
            main(state=state, out=out)
        new = json.loads((out / "new.json").read_text())
        return new, out, output.getvalue()

    def test_a_note_is_reported_once(self):
        with tempfile.TemporaryDirectory() as folder:
            new, out, log = self.run_once(folder, pathlib.Path(folder) / "missing.json")
            self.assertEqual(
                [(n["kind"], n["id"], n["build"]) for n in new],
                [("screenshot", "shot", "92"), ("crash", "crash", "92")],
            )
            self.assertNotIn("'old'", log)

            state = pathlib.Path(folder) / "seen.json"
            state.write_text((out / "seen.json").read_text())
            new, out, log = self.run_once(folder + "/second", state)
            self.assertEqual(new, [])
            self.assertIn("no new TestFlight note", log)
            self.assertEqual(sorted(json.loads((out / "seen.json").read_text())), ["crash", "old", "shot"])

    def test_report_holds_ids_counts_and_generic_data(self):
        with tempfile.TemporaryDirectory() as folder:
            new, _, _ = self.run_once(folder, pathlib.Path(folder) / "missing.json")
        device = {"deviceModel": "iPhone17_1", "osVersion": "27.0", "deviceFamily": "IPHONE", "batteryPercentage": 80}
        self.assertEqual(
            new,
            [
                {
                    "id": "shot",
                    "kind": "screenshot",
                    "created": "2026-12-07T20:00:00Z",
                    "build": "92",
                    "words": 7,
                    "screenshots": 2,
                    "crash_log": False,
                    "device": device,
                },
                {
                    "id": "crash",
                    "kind": "crash",
                    "created": "2026-12-08T01:00:00Z",
                    "build": "92",
                    "words": 0,
                    "screenshots": 0,
                    "crash_log": True,
                    "device": device,
                },
            ],
        )

    def test_no_file_and_no_log_line_holds_tester_data(self):
        with tempfile.TemporaryDirectory() as folder:
            _, out, log = self.run_once(folder, pathlib.Path(folder) / "missing.json")
            self.assertEqual(sorted(p.name for p in out.iterdir()), ["new.json", "seen.json"])
            files = {p.name: p.read_text(encoding="utf-8") for p in out.iterdir()}
        for secret in SECRETS:
            self.assertNotIn(secret, log)
            for name, text in files.items():
                self.assertNotIn(secret, text, name)
        for shown in ("2026-12-07T20:00:00Z", "build 92", "iPhone17_1 iOS 27.0", "7 words", "2 screenshots"):
            self.assertIn(shown, log)

    def test_failed_crash_log_request_prints_no_error_text(self):
        def api(path, **params):
            if path.endswith("/crashLog"):
                raise RuntimeError("tester@example.invalid CrashSecret")
            return fake_api(path, **params)

        with tempfile.TemporaryDirectory() as folder:
            new, out, log = self.run_once(folder, pathlib.Path(folder) / "missing.json", api)
            report = (out / "new.json").read_text()
        self.assertFalse(new[1]["crash_log"])
        for secret in SECRETS:
            self.assertNotIn(secret, log)
            self.assertNotIn(secret, report)


class CrashLogTests(unittest.TestCase):
    item = {"id": "fixture", "kind": "crash", "attributes": {}}

    def present(self, attributes):
        with patch("testflight_feedback.get", return_value={"data": {"attributes": attributes}}):
            return crash_log_present(self.item)

    def test_empty_logs_are_absent(self):
        for attributes in ({}, {"logText": None}, {"logText": ""}, {"logText": " \n\t"}):
            with self.subTest(attributes=attributes):
                self.assertFalse(self.present(attributes))

    def test_a_log_with_text_is_present(self):
        self.assertTrue(self.present({"logText": "Thread 1: fixture"}))

    def test_an_unprocessed_log_is_absent(self):
        with patch("testflight_feedback.get", side_effect=RuntimeError("not processed")):
            self.assertFalse(crash_log_present(self.item))

    def test_a_screenshot_note_asks_for_no_crash_log(self):
        with patch("testflight_feedback.get", side_effect=AssertionError("no request")):
            self.assertFalse(crash_log_present({"id": "s", "kind": "screenshot", "attributes": {}}))


class WorkflowTests(unittest.TestCase):
    """Artifacts of a public repository are readable by any signed-in GitHub user."""

    def test_only_the_report_and_the_seen_state_are_uploaded(self):
        text = WORKFLOW.read_text()
        self.assertEqual(text.count("actions/upload-artifact"), 1)
        paths = re.search(r"path: \|\n((?: {12}\S.*\n)+)", text).group(1).split()
        self.assertEqual(paths, ["feedback/new.json", "feedback/seen.json"])


if __name__ == "__main__":
    unittest.main()
