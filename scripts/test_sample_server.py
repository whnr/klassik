"""Tests for the sample server login of a build: python3 -m unittest discover -s scripts -p "test_sample_server.py"."""

import contextlib
import io
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import sample_server  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOGIN = dict(zip(sample_server.KEYS, ("https://sample.example.org/a", "listener", "s3cret-pass"), strict=True))


class SampleServerTests(unittest.TestCase):
    def run_main(self, environment, before=None):
        """The exit status, the printed text and the file (None when there is none)."""
        with tempfile.TemporaryDirectory() as folder:
            file = pathlib.Path(folder) / "SampleServer.xcconfig"
            if before is not None:
                file.write_text(before)
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                status = sample_server.main(environment, file)
            return status, output.getvalue(), file.read_text() if file.exists() else None

    def test_all_three_values_reach_the_file(self):
        status, output, text = self.run_main(LOGIN)
        self.assertEqual(status, 0)
        # Xcode drops the empty setting and reads `//` as the start of a comment.
        self.assertNotIn("//", text)
        lines = dict(line.split(" = ", 1) for line in text.replace("$()", "").splitlines())
        self.assertEqual(lines, LOGIN)
        for value in LOGIN.values():
            self.assertNotIn(value, output)

    def test_a_missing_value_gives_no_file_and_removes_an_old_one(self):
        for key in sample_server.KEYS:
            for environment in ({**LOGIN, key: ""}, {k: v for k, v in LOGIN.items() if k != key}):
                status, output, text = self.run_main(environment, before="old")
                self.assertEqual((status, text), (0, None))
                self.assertIn(key, output)

    def test_a_value_that_a_setting_cannot_hold_fails_without_showing_it(self):
        for value in ("s3cret$", "s3 cret", 's3cret"', "s3\ncret", "s3;cret", "s3\\cret", "s3crät"):
            status, output, text = self.run_main({**LOGIN, sample_server.KEYS[2]: value})
            self.assertEqual((status, text), (1, None))
            self.assertIn(sample_server.KEYS[2], output)
            self.assertNotIn(value, output)

    def test_the_repository_holds_names_only_and_ignores_the_file(self):
        config = (ROOT / "Config/Klassik.xcconfig").read_text()
        settings = [line for line in config.splitlines() if line and not line.startswith("//")]
        self.assertEqual(settings, ['#include? "SampleServer.xcconfig"'])
        for key in sample_server.KEYS:
            self.assertIn(f"$({key})", (ROOT / "project.yml").read_text())
            self.assertIn(f"secrets.{key}", (ROOT / ".github/workflows/testflight.yml").read_text())
        self.assertIn("Config/SampleServer.xcconfig", (ROOT / ".gitignore").read_text().splitlines())


if __name__ == "__main__":
    unittest.main()
