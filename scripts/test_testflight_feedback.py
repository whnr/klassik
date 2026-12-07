# /// script
# requires-python = ">=3.12"
# dependencies = ["pyjwt[crypto]"]
# ///
"""Crash exports must contain evidence, and failed writes must fail the run."""

import contextlib
import io
import json
import pathlib
import tempfile
import unittest
from unittest.mock import patch

from testflight_feedback import app_id, export_crash, main, select_new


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


def fake_api(path, **params):
    if path == "/v1/apps":
        return {"data": [{"id": "app", "attributes": {"bundleId": "de.whnr.klassik"}}]}
    build = {"relationships": {"build": {"data": {"id": "b"}}}}
    included = [{"type": "builds", "id": "b", "attributes": {"version": "92"}}]
    if path.endswith("/betaFeedbackScreenshotSubmissions"):
        old = note("old", "2026-12-04T18:00:00Z") | build
        shot = note("shot", "2026-12-07T20:00:00Z") | build
        shot["attributes"] |= {"comment": "Player title cut", "screenshots": [{"url": "https://example.invalid/s"}]}
        return {"data": [old, shot], "included": included}
    if path.endswith("/betaFeedbackCrashSubmissions"):
        return {"data": [note("crash", "2026-12-08T01:00:00Z") | build], "included": included}
    if path.endswith("/crashLog"):
        return {"data": {"attributes": {"logText": "Thread 0 crashed"}}}
    raise AssertionError(path)


class DailyRunTests(unittest.TestCase):
    def run_once(self, folder, state):
        out = pathlib.Path(folder) / "out"
        with (
            patch("testflight_feedback.token", return_value="t"),
            patch("testflight_feedback.get", side_effect=fake_api),
            patch("urllib.request.urlretrieve", side_effect=lambda url, name: pathlib.Path(name).write_bytes(b"png")),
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
            self.assertEqual(new[0]["comment"], "Player title cut")
            self.assertNotIn("'old'", log)
            self.assertEqual(
                sorted(p.name for p in out.iterdir() if p.suffix != ".json"), sorted(new[0]["files"] + new[1]["files"])
            )

            state = pathlib.Path(folder) / "seen.json"
            state.write_text((out / "seen.json").read_text())
            new, out, log = self.run_once(folder + "/second", state)
            self.assertEqual(new, [])
            self.assertIn("no new TestFlight note", log)
            self.assertEqual(sorted(json.loads((out / "seen.json").read_text())), ["crash", "old", "shot"])


class PublicLogTests(unittest.TestCase):
    """The Actions log of a public repository holds no tester data."""

    def test_log_holds_only_the_allow_list(self):
        def api(path, **params):
            data = fake_api(path, **params)
            if path.endswith("/crashLog"):
                data["data"]["attributes"]["logText"] = "Thread 0 crashed in CrashSecret"
            elif path.endswith("Submissions"):
                for item in data["data"]:
                    item["attributes"] |= {
                        "email": "tester@example.invalid",
                        "firstName": "Ada",
                        "deviceModel": "iPhone17_1",
                        "osVersion": "27.0",
                    }
            return data

        with tempfile.TemporaryDirectory() as folder:
            out = pathlib.Path(folder) / "out"
            with (
                patch("testflight_feedback.token", return_value="t"),
                patch("testflight_feedback.get", side_effect=api),
                patch(
                    "urllib.request.urlretrieve", side_effect=lambda url, name: pathlib.Path(name).write_bytes(b"png")
                ),
                contextlib.redirect_stdout(io.StringIO()) as output,
            ):
                main(state=pathlib.Path(folder) / "missing.json", out=out)
            log = output.getvalue()
            for secret in ("tester@example.invalid", "Ada", "Player title cut", "CrashSecret", "Thread 0"):
                self.assertNotIn(secret, log)
            for shown in ("2026-12-07T20:00:00Z", "92", "iPhone17_1 iOS 27.0"):
                self.assertIn(shown, log)
            self.assertIn("Player title cut", (out / "new.json").read_text())


class CrashExportTests(unittest.TestCase):
    item = {"id": "fixture", "attributes": {"createdDate": "2026-11-17T10:20:30Z"}}

    def export(self, attributes, out):
        with patch("testflight_feedback.get", return_value={"data": {"attributes": attributes}}):
            export_crash(self.item, out)

    def test_empty_logs_create_no_artifact(self):
        for attributes in ({}, {"logText": None}, {"logText": ""}, {"logText": " \n\t"}):
            with self.subTest(attributes=attributes), tempfile.TemporaryDirectory() as folder:
                out = pathlib.Path(folder)
                self.export(attributes, out)
                self.assertEqual(list(out.iterdir()), [])

    def test_full_log_survives_export(self):
        log = "\n".join(f"Thread {index}: fixture é" for index in range(150))
        with tempfile.TemporaryDirectory() as folder:
            out = pathlib.Path(folder)
            self.export({"logText": log}, out)
            files = list(out.iterdir())
            self.assertEqual([file.name for file in files], ["2026-11-17T102030-fixture.crash"])
            self.assertEqual(files[0].read_text(encoding="utf-8"), log)

    def test_write_failure_propagates_without_success_message(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()) as output:
            with patch.object(pathlib.Path, "write_text", side_effect=OSError("disk full")):
                with self.assertRaisesRegex(OSError, "disk full"):
                    self.export({"logText": "Thread 1: fixture"}, pathlib.Path(folder))
            self.assertNotIn("crash log: ", output.getvalue())

    def test_unprocessed_log_creates_no_artifact(self):
        with tempfile.TemporaryDirectory() as folder:
            with patch("testflight_feedback.get", side_effect=RuntimeError("not processed")):
                export_crash(self.item, pathlib.Path(folder))
            self.assertEqual(list(pathlib.Path(folder).iterdir()), [])


if __name__ == "__main__":
    unittest.main()
