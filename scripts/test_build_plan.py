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
            "Config/Klassik.xcconfig",
            ".github/workflows/test.yml",
            "scripts/screens.sh",
            "scripts/walk_runner.py",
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

    def test_every_design_file_that_the_unit_tests_read_needs_the_build(self):
        names = {path.name for path in (ROOT / "design").glob("*.tokens.json")}
        for source in (ROOT / "KlassikTests").rglob("*.swift"):
            text = source.read_text()
            if "#filePath" in text and '"design"' in text:
                names |= set(re.findall(r'"([\w.-]+\.json)"', text))
        names |= set(re.findall(r'"\$ref": "([\w.-]+)"', (ROOT / "design/klassik.resolver.json").read_text()))
        self.assertIn("klassik.resolver.json", names)
        for name in names:
            self.assertTrue((ROOT / "design" / name).is_file(), name)
            self.assertTrue(build_plan.needs_build([f"design/{name}"]), name)

    def test_every_build_file_exists(self):
        for path in build_plan.BUILD_FILES:
            self.assertTrue((ROOT / path).is_file(), path)


def workflow_jobs():
    text = (ROOT / ".github/workflows/test.yml").read_text()
    jobs = re.split(r"^  ([a-z][a-z0-9-]*):$", text.split("\njobs:\n")[1], flags=re.M)
    return dict(zip(jobs[1::2], jobs[2::2]))


def job_needs(body):
    return re.search(r"^    needs: \[(.*)\]$", body, flags=re.M).group(1).split(", ")


class AudioPlanTests(unittest.TestCase):
    def test_audio_and_harness_changes_enable_measurements(self):
        from unittest.mock import patch

        for path in ["KlassikEngine/StreamDecoder.swift", *build_plan.AUDIO_FILES]:
            with patch.object(build_plan.gate, "git", return_value=path):
                self.assertEqual(build_plan.audio_plan("base", "head"), "1", path)

    def test_unrelated_app_and_docs_changes_skip_measurements(self):
        from unittest.mock import patch

        for path in ["Klassik/LibraryView.swift", "README.md", "KlassikTests/LibraryTests.swift", "project.yml"]:
            with patch.object(build_plan.gate, "git", return_value=path):
                self.assertEqual(build_plan.audio_plan("base", "head"), "0", path)


class TestGateTests(unittest.TestCase):
    """Runs the gate step of the test job with the results of a run that skipped its build."""

    def setUp(self):
        body = workflow_jobs()["test"]
        step = body.split("      - name: Require plan, build, test and release launch jobs\n")[1]
        env, script = step.split("        run: |\n")
        # A folded value (>-) continues on the deeper lines below its key.
        pairs = re.findall(r"^          ([A-Z_]+): (.*)\n((?:            .*\n)*)", env, flags=re.M)
        self.env = {
            key: " ".join(part.strip() for part in rest.splitlines()) if value == ">-" else value
            for key, value, rest in pairs
        }
        self.script = "\n".join(line[10:] for line in script.split("\n\n  ")[0].splitlines())
        self.needs = job_needs(body)
        self.prerequisites = [job for job in job_needs(workflow_jobs()["build"]) if job != "plan"]

    def gate(self, results, outputs):
        def value(match):
            job, kind, name = match.groups()
            return results[job] if kind == "result" else outputs.get(name, "")

        env = {
            key: re.sub(r"\$\{\{ needs\.([\w-]+)\.(result|outputs\.(\w+)) \}\}", value, raw)
            for key, raw in self.env.items()
        }
        return subprocess.run(["bash", "-e", "-c", self.script], env={**os.environ, **env}, capture_output=True)

    def results(self, **failed):
        results = {"plan": "success", "build": "skipped", "walk": "skipped", "release-launch": "skipped"}
        return {**results, **{job: "success" for job in self.prerequisites}, **failed}

    def test_the_gate_waits_for_every_build_prerequisite(self):
        self.assertEqual(set(self.prerequisites) - set(self.needs), set())

    def test_a_planned_skip_passes_when_every_prerequisite_passed(self):
        self.assertEqual(self.gate(self.results(), {"build": "false", "release_launch": "false"}).returncode, 0)

    def test_a_planned_skip_fails_when_a_prerequisite_failed(self):
        for job in self.prerequisites:
            run = self.gate(self.results(**{job: "failure"}), {"build": "false", "release_launch": "false"})
            self.assertNotEqual(run.returncode, 0, job)

    def test_an_unplanned_skip_fails(self):
        self.assertNotEqual(self.gate(self.results(), {"build": "true", "release_launch": "false"}).returncode, 0)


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

    def test_a_tokens_only_change_builds(self):
        head = self.commit("design/accent-plum.tokens.json")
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
