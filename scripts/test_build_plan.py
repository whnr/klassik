"""Tests for the app build plan of pull requests: python3 -m unittest discover -s scripts -p "test_build_plan.py"."""

import os
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import build_plan  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
MACOS_JOBS = ("compiler-baseline", "build", "walk", "measure", "release-launch")
# The files of PR #371: a TestFlight feedback change that the app build does not read.
PR_371 = [
    ".github/workflows/testflight-feedback.yml",
    "docs/agents/ci.md",
    "scripts/test_testflight_feedback.py",
    "scripts/testflight_feedback.py",
]


def git(cwd, *args):
    env = {
        **os.environ,
        "GIT_AUTHOR_NAME": "t",
        "GIT_AUTHOR_EMAIL": "t@example.invalid",
        "GIT_COMMITTER_NAME": "t",
        "GIT_COMMITTER_EMAIL": "t@example.invalid",
    }
    return subprocess.run(["git", *args], cwd=cwd, env=env, check=True, capture_output=True, text=True).stdout.strip()


class NeedsBuildTests(unittest.TestCase):
    def test_pr_371_needs_no_build(self):
        self.assertFalse(build_plan.needs_build(PR_371))

    def test_documentation_design_and_lab_need_no_build(self):
        paths = ["README.md", "design/specimen/library.html", "KlassikLab/LabModel.swift", "scripts/lab_plan.py"]
        self.assertFalse(build_plan.needs_build(paths))

    def test_app_sources_tests_project_and_workflow_need_the_build(self):
        for path in (
            "Klassik/App.swift",
            "KlassikTests/Fixtures/Backup/valid.yaml",
            "KlassikUITests/ScreensTests.swift",
            "KlassikEngine/GaplessEngine.swift",
            "TaskRegistry/TaskRegistry.swift",
            "project.yml",
            ".github/workflows/test.yml",
            "scripts/screens.sh",
        ):
            self.assertTrue(build_plan.needs_build([*PR_371, path]), path)

    def test_every_script_that_a_macos_job_runs_is_a_build_file(self):
        text = (ROOT / ".github/workflows/test.yml").read_text()
        jobs = re.split(r"^  ([a-z][a-z0-9-]*):$", text.split("\njobs:\n")[1], flags=re.M)
        bodies = {name: re.sub(r"^ *#.*$", "", body, flags=re.M) for name, body in zip(jobs[1::2], jobs[2::2])}
        pending = {name for job in MACOS_JOBS for name in re.findall(r"scripts/[\w.-]+", bodies[job])}
        seen = set()
        while pending:
            path = pending.pop()
            seen.add(path)
            # The shell scripts call the others. A Python script names other scripts only in its comments.
            if path.endswith(".sh"):
                pending |= set(re.findall(r"scripts/[\w.-]+", (ROOT / path).read_text())) - seen
        self.assertEqual(seen - set(build_plan.BUILD_FILES), set())

    def test_every_build_file_exists(self):
        for path in build_plan.BUILD_FILES:
            self.assertTrue((ROOT / path).is_file(), path)


class PlanTests(unittest.TestCase):
    """A dry run on a real repository: the same git call as the plan job of test.yml."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.repo = self.directory.name
        git(self.repo, "init", "-q")
        self.commit("README.md")
        self.base = git(self.repo, "rev-parse", "HEAD")

    def tearDown(self):
        self.directory.cleanup()

    def commit(self, *paths):
        for path in paths:
            file = pathlib.Path(self.repo, path)
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(path)
        git(self.repo, "add", ".")
        git(self.repo, "commit", "-q", "-m", "change")
        return git(self.repo, "rev-parse", "HEAD")

    def test_a_scripts_only_change_skips_the_build(self):
        head = self.commit(*PR_371)
        self.assertEqual(build_plan.plan(self.base, head, cwd=self.repo), "false")

    def test_an_app_change_builds(self):
        head = self.commit("Klassik/App.swift")
        self.assertEqual(build_plan.plan(self.base, head, cwd=self.repo), "true")

    def test_a_release_or_a_requested_walk_builds(self):
        head = self.commit(*PR_371)
        self.assertEqual(build_plan.plan(self.base, head, "false", "true", cwd=self.repo), "true")
        self.assertEqual(build_plan.plan(self.base, head, "browse", "false", cwd=self.repo), "true")

    def test_a_missing_base_or_an_unreadable_range_builds(self):
        self.assertEqual(build_plan.plan("", "abc"), "true")
        self.assertEqual(build_plan.plan("0" * 40, "abc"), "true")
        self.assertEqual(build_plan.plan("nonexistent1", "nonexistent2", cwd=self.repo), "true")


if __name__ == "__main__":
    unittest.main()
