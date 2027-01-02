"""CI report and warning gate: uv run --script scripts/test_ci_summary.py."""
# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///

import io
import json
import os
import pathlib
import re
import tempfile
import unittest
import zipfile
from unittest.mock import Mock, patch

import ci_summary as ci

MAIN_PUSH = {
    "id": 7,
    "event": "push",
    "head_branch": "main",
    "head_repository": {"full_name": "whnr/klassik"},
}


def main_client():
    client = Mock()
    client.repo = "whnr/klassik"
    return client


def stored_client(*artifacts):
    """A GitHub client whose run holds one ci-summary per (id, created_at, report), in the order of the API list."""
    client = ci.GitHub("whnr/klassik")
    archives = {}
    for number, _, report in artifacts:
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as archive:
            archive.writestr("ci-summary.json", json.dumps(report))
        archives[f"actions/artifacts/{number}/zip"] = data.getvalue()
    listed = [
        {"id": number, "name": "ci-summary", "created_at": created, "expired": False}
        for number, created, _ in artifacts
    ]
    client.pages = Mock(return_value=listed)
    client.raw = Mock(side_effect=archives.__getitem__)
    return client


RUNNER_RETRY = (
    "2026-11-30T17:06:16.4518330Z ##[warning]Simulator or runner failure in screens. Running these tests once more:"
)
RUNNER_REPORT = (
    "| -[KlassikUITests.BrowseScreens testSets] | 2 | recovered | "
    "line 1795: <unknown>:0: error: Failed to terminate de.whnr.klassik |\n"
    """**Runner error, retried** (not a failed test; the retry passed).
- `-[KlassikUITests.BrowseScreens testSets]`: the simulator could not terminate the app
##[notice]Runner error in screens, retried: the simulator or runner failed, not a test. Not a failed test.
"""
)
LAUNCH_RECOVERED = (
    "2026-12-24T02:38:03.0263120Z ##[notice]Runner launch failure in screens, retried: "
    "no test ran before it, and the retry passed every requested test.\n"
    "No failed test attempts recorded.\n"
)
UIKIT_MESSAGE = (
    "-[KlassikUITests.BrowseScreens testChronology] : Adding '_UIGravityWellEffectAnchorView' as a subview of "
    "UIHostingController.view is not supported and may result in a broken view hierarchy. "
    "Add your view above UIHostingController.view in a common superview or insert it into your SwiftUI content "
    "in a UIViewRepresentable instead."
)
UIKIT_WARNING = "2026-11-30T16:55:01.7375400Z ##[warning]" + UIKIT_MESSAGE


class SummaryTests(unittest.TestCase):
    def test_uikit_annotation_from_run_46487482243_does_not_fail_gate(self):
        client = Mock()
        client.pages.return_value = [
            {
                "path": "<unknown>",
                "blob_href": "https://github.com/whnr/klassik/blob/1588c8275f6f97b00627228dcb4f729882b03587/<unknown>",
                "start_line": 0,
                "start_column": None,
                "end_line": 0,
                "end_column": None,
                "annotation_level": "warning",
                "title": "",
                "message": UIKIT_MESSAGE,
                "raw_details": "",
            }
        ]
        job = {"check_run_url": "https://api.github.com/repos/whnr/klassik/check-runs/142105592841"}
        self.assertEqual(ci.compare(ci.job_warnings(client, job, UIKIT_WARNING), [])["result"], "success")

    def test_unknown_annotation_path_uses_only_named_exceptions(self):
        retry = ci.clean(RUNNER_RETRY).removeprefix("##[warning]")
        for log, messages in ((RUNNER_REPORT, (retry, UIKIT_MESSAGE)), ("", (UIKIT_MESSAGE,))):
            with self.subTest(log=log):
                client = Mock()
                client.pages.return_value = [
                    {"annotation_level": "warning", "path": "<unknown>", "start_line": 0, "message": message}
                    for message in (retry, UIKIT_MESSAGE, "another runtime warning")
                ]
                found = ci.job_warnings(client, {"check_run_url": "https://api.github.com/check-runs/1"}, log)
                expected = sorted(set((retry, UIKIT_MESSAGE, "another runtime warning")) - set(messages))
                self.assertEqual(found, [{"file": "<unknown>", "message": message} for message in expected])

    def test_classified_runner_retry_notice_does_not_fail_gate(self):
        found = ci.warnings(RUNNER_RETRY + "\n" + RUNNER_REPORT)
        self.assertEqual(ci.compare(found, [])["result"], "success")
        self.assertEqual(ci.retry_details(RUNNER_REPORT, True)[0]["kind"], "runner_error")

    def test_unclassified_retry_and_flaky_warning_still_fail(self):
        for log in (
            RUNNER_RETRY,
            RUNNER_RETRY + "\n" + RUNNER_REPORT.replace("recovered", "failed"),
            RUNNER_RETRY + "\n**Manual rerun: run attempt 2.**\n" + RUNNER_REPORT,
            RUNNER_RETRY + "\n" + RUNNER_REPORT.replace("Runner error in screens", "Runner error in unit"),
            RUNNER_RETRY + "\n" + RUNNER_REPORT + "| Screens/testTwo | 2 | recovered | assertion failed |",
            "##[warning]Flaky test in screens: it failed and passed on the retry.",
        ):
            with self.subTest(log=log):
                self.assertEqual(ci.compare(ci.warnings(log), [])["result"], "failure")

    def test_recovered_launch_failure_does_not_fail_gate(self):
        log = RUNNER_RETRY + "\n" + LAUNCH_RECOVERED
        self.assertEqual(ci.warnings(log), [])
        client = Mock()
        client.pages.return_value = [
            {
                "annotation_level": "warning",
                "path": ".github",
                "start_line": 1,
                "message": ci.clean(RUNNER_RETRY).removeprefix("##[warning]"),
            }
        ]
        self.assertEqual(ci.job_warnings(client, {"check_run_url": "https://api.github.com/check-runs/1"}, log), [])

    def test_launch_notice_excuses_only_its_own_first_attempt(self):
        flaky = "| Screens/testTwo | 2 | recovered | assertion failed |"
        for log in (
            RUNNER_RETRY + "\n" + LAUNCH_RECOVERED.replace("in screens", "in unit"),
            RUNNER_RETRY + "\n**Manual rerun: run attempt 2.**\n" + LAUNCH_RECOVERED,
            RUNNER_RETRY + "\n" + LAUNCH_RECOVERED + flaky,
            RUNNER_RETRY + "\n" + LAUNCH_RECOVERED + "##[warning]another runtime warning",
        ):
            with self.subTest(log=log):
                self.assertEqual(ci.compare(ci.warnings(log), [])["result"], "failure")

    def rerun_result(self, attempts, ran=2, name="walk (playback-overlay, playback)", log=RUNNER_REPORT, **fields):
        """The gate result for a runner retry in run attempt `ran`. `attempts` holds the jobs of each earlier one."""
        retry = ci.clean(RUNNER_RETRY).removeprefix("##[warning]")
        responses = {
            "check-runs/9/annotations?per_page=100": [
                {"annotation_level": "warning", "path": ".github", "start_line": 1, "message": retry}
            ]
        }
        for number, jobs in attempts.items():
            responses[f"actions/runs/42/attempts/{number}/jobs?per_page=100"] = jobs
        client = Mock()
        client.pages.side_effect = lambda path, key: responses[path]
        job = {"name": name, "run_id": 42, "run_attempt": ran, "check_run_url": "https://api.github.com/check-runs/9"}
        log = f"{RUNNER_RETRY}\n**Manual rerun: run attempt {ran}.** A manual rerun counts as a retry.\n{log}"
        return ci.compare(ci.job_warnings(client, {**job, **fields}, log), [])["result"]

    def test_rerun_after_attempts_without_a_runner_is_the_first_try(self):
        waiting = {"name": "walk (playback-overlay, playback)", "conclusion": "cancelled", "steps": [], "runner_id": 0}
        # GitHub copies a cancelled job that a rerun leaves out, and gives the copy no runner ID.
        copied = {**waiting, "runner_id": None}
        # A matrix job has its bare name while the build that it needs did not pass.
        skipped = {**waiting, "name": "walk", "conclusion": "skipped", "runner_id": None}
        other = {"name": "lint", "conclusion": "success", "steps": [{"name": "run"}], "runner_id": 7}
        for attempts, ran, fields in (
            ({1: [other, waiting]}, 2, {}),
            ({1: [other, skipped]}, 2, {}),
            ({1: [skipped], 2: [waiting], 3: [copied]}, 4, {}),
            # A later attempt copies the finished job. Its log still names the attempt that ran it.
            ({1: [skipped]}, 2, {"run_attempt": 3}),
            ({1: [waiting]}, 2, {"log": LAUNCH_RECOVERED}),
        ):
            with self.subTest(attempts=attempts, fields=fields):
                self.assertEqual(self.rerun_result(attempts, ran, **fields), "success")

    def test_rerun_without_proof_that_no_step_ran_still_fails(self):
        waiting = {"name": "walk (playback-overlay, playback)", "conclusion": "cancelled", "steps": [], "runner_id": 0}
        ran = {**waiting, "conclusion": "failure", "steps": [{"name": "Set up job"}], "runner_id": 7}
        for attempts, number, fields in (
            ({1: [ran]}, 2, {}),
            ({1: [{**ran, "conclusion": "cancelled"}]}, 2, {}),
            ({1: [ran], 2: [waiting]}, 3, {}),
            ({1: [waiting], 2: [ran]}, 3, {}),
            ({1: [waiting, ran]}, 2, {}),
            ({1: [{**waiting, "runner_id": 7}]}, 2, {}),
            ({1: [{**waiting, "conclusion": "failure"}]}, 2, {}),
            ({1: [{**waiting, "conclusion": None}]}, 2, {}),
            ({1: [{k: v for k, v in waiting.items() if k != "steps"}]}, 2, {}),
            ({1: [{k: v for k, v in waiting.items() if k != "runner_id"}]}, 2, {}),
            ({1: [{**waiting, "name": "walk (browse-pages, browse)"}]}, 2, {}),
            ({1: []}, 2, {}),
            ({1: [waiting]}, 2, {"run_id": None}),
            ({1: [waiting]}, 2, {"log": "**Manual rerun: run attempt 3.**\n" + RUNNER_REPORT}),
            ({1: [waiting]}, 2, {"log": RUNNER_REPORT + "| Screens/testTwo | 2 | recovered | assertion failed |"}),
        ):
            with self.subTest(attempts=attempts, fields=fields):
                self.assertEqual(self.rerun_result(attempts, number, **fields), "failure")

    def test_unreadable_earlier_attempt_is_a_report_error(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 2}
        job = {"id": 1, "name": "walk", "run_id": 42, "conclusion": "success", "steps": []}

        def pages(path, key):
            if "/attempts/" in path:
                raise RuntimeError("gh: HTTP 502")
            return [job] if key == "jobs" else []

        client.pages.side_effect = pages
        client.log.return_value = f"{RUNNER_RETRY}\n**Manual rerun: run attempt 2.**\n{RUNNER_REPORT}"
        _, report = ci.collect(client, 42)
        self.assertEqual(report["errors"], ["Cannot read job walk: gh: HTTP 502"])

    def test_source_free_uikit_hierarchy_warning_does_not_fail_gate(self):
        for log in (UIKIT_WARNING, "<unknown>:0: warning: " + UIKIT_MESSAGE):
            with self.subTest(log=log):
                self.assertEqual(ci.compare(ci.warnings(log), [])["result"], "success")

    def test_app_compiler_warning_still_fails_gate(self):
        for message in ("unused value", UIKIT_MESSAGE, ci.clean(RUNNER_RETRY).removeprefix("##[warning]")):
            log = "Klassik/LibraryView.swift:12:3: warning: " + message
            with self.subTest(message=message):
                found = ci.warnings(log + "\n" + RUNNER_REPORT)
                self.assertEqual(ci.compare(found, [])["result"], "failure")
                self.assertEqual(found, [{"file": "Klassik/LibraryView.swift", "message": message}])

    def test_unrelated_source_free_warning_still_counts(self):
        self.assertEqual(
            ci.compare(ci.warnings("<unknown>:0: warning: another runtime warning"), [])["result"], "failure"
        )

    def test_annotations_use_same_exceptions_and_keep_source_locations(self):
        retry = ci.clean(RUNNER_RETRY).removeprefix("##[warning]")
        client = Mock()
        client.pages.return_value = [
            {"annotation_level": "warning", "path": path, "start_line": 1, "message": message}
            for path in (".github", "Klassik/LibraryView.swift")
            for message in (retry, UIKIT_MESSAGE)
        ]
        found = ci.job_warnings(client, {"check_run_url": "https://api.github.com/check-runs/1"}, RUNNER_REPORT)
        self.assertEqual(
            found, [{"file": "Klassik/LibraryView.swift", "message": m} for m in sorted((retry, UIKIT_MESSAGE))]
        )

    def test_warning_identity_ignores_runner_root_and_line_changes(self):
        before = ci.warnings("/Users/runner/work/klassik/klassik/Klassik/A.swift:10:2: warning: unused value")
        after = ci.warnings("/home/runner/work/klassik/klassik/Klassik/A.swift:22:2: warning: unused value")
        self.assertEqual(before, after)
        self.assertEqual(before, [{"file": "Klassik/A.swift", "message": "unused value"}])

    def test_repeated_compiler_summary_counts_once_but_ci_warnings_count(self):
        line = "Klassik/A.swift:10:2: warning: unused value"
        self.assertEqual(len(ci.warnings(f"{line}\n{line}\n##[warning]Cache failed")), 2)

    def test_xcbeautify_warning_and_markdown_report_count_as_one_source_warning(self):
        found = ci.warnings(
            "##[warning]unused value\n- `/Users/runner/work/klassik/klassik/Klassik/A.swift:1:2: warning: unused value`"
        )
        self.assertEqual(found, [{"file": "Klassik/A.swift", "message": "unused value"}])

    def test_annotations_keep_compiler_file_identity(self):
        self.assertEqual(
            ci.warnings("##[warning]Klassik/A.swift:1: warning: unused"),
            [{"file": "Klassik/A.swift", "message": "unused"}],
        )

    def test_added_occurrence_of_the_same_warning_fails(self):
        old = ci.warnings("Klassik/A.swift:1: warning: unused")
        current = ci.warnings("Klassik/A.swift:1: warning: unused\nKlassik/A.swift:2: warning: unused")
        self.assertEqual(len(current), 2)
        self.assertEqual(ci.compare(current, old)["result"], "failure")

    def test_same_count_with_different_warning_fails(self):
        report = ci.compare(
            ci.warnings("Klassik/A.swift:1: warning: new"), ci.warnings("Klassik/A.swift:1: warning: old")
        )
        self.assertEqual(report["result"], "failure")
        self.assertEqual(report["added"], [{"file": "Klassik/A.swift", "message": "new"}])

    def test_removed_warnings_pass(self):
        self.assertEqual(ci.compare([], ci.warnings("##[warning]old"))["result"], "success")

    def test_aggregate_preserves_occurrences_without_counting_debug_and_release_twice(self):
        old = ci.warnings("Klassik/A.swift:1: warning: unused")
        added = ci.warnings("Klassik/A.swift:2: warning: unused\nKlassik/A.swift:3: warning: unused")
        self.assertEqual(len(ci.combine([old, added])), 2)
        self.assertEqual(ci.compare(added, old)["added"], old)

    def test_ci_warning_annotation_keeps_its_file(self):
        self.assertEqual(
            ci.warnings("::warning file=scripts/check.py,line=10::old input"),
            [{"file": "scripts/check.py", "message": "old input"}],
        )

    def test_annotations_restore_paths_and_warnings_beyond_the_twenty_line_report(self):
        client = Mock()
        client.pages.return_value = [
            {"annotation_level": "warning", "path": "A.swift", "start_line": i, "message": f"unused {i}"}
            for i in range(25)
        ]
        job = {"check_run_url": "https://api.github.com/repos/whnr/klassik/check-runs/10"}
        found = ci.job_warnings(client, job, "##[warning]unused 1\nA.swift:1: warning: unused 1")
        self.assertEqual(len(found), 25)
        self.assertEqual({w["file"] for w in found}, {"A.swift"})

    def test_repeated_annotations_count_once_and_keep_source_paths(self):
        client = Mock()
        annotation = {"annotation_level": "warning", "path": "A.swift", "start_line": 1, "message": "warning: unused"}
        client.pages.return_value = [annotation, annotation]
        found = ci.job_warnings(client, {"check_run_url": "https://api.github.com/check-runs/1"}, "")
        self.assertEqual(found, [{"file": "A.swift", "message": "unused"}])

    def test_failed_step_uses_its_own_time_window_and_bounds_errors(self):
        job = {
            "id": 1,
            "name": "build",
            "conclusion": "failure",
            "steps": [
                {
                    "name": "Compile",
                    "conclusion": "success",
                    "started_at": "2026-11-29T00:00:00Z",
                    "completed_at": "2026-11-29T00:00:01Z",
                },
                {
                    "name": "Tests",
                    "conclusion": "failure",
                    "started_at": "2026-11-29T00:00:02Z",
                    "completed_at": "2026-11-29T00:00:03Z",
                },
            ],
        }
        log = "2026-11-29T00:00:00.1Z error: unrelated\n" + "\n".join(
            f"2026-11-29T00:00:02.{i}Z error: failed {i}" for i in range(8)
        )
        result = ci.job_summary(job, log)
        self.assertEqual(result["result"], "failure")
        self.assertEqual(result["failed_steps"], [{"name": "Tests", "lines": [f"error: failed {i}" for i in range(4)]}])

    def test_runner_error_retry_does_not_fail_summary(self):
        report = ci.retry_details(
            """### Failed-test attempts
| Test | Attempts | Outcome | First failure |
|---|---|---|---|
| Screens/testOne | 2 | recovered | line 3: Failed to terminate app |
**Runner error, retried** (not a failed test; the retry passed).
- `Screens/testOne`: the simulator could not terminate the app
""",
            required=True,
        )
        self.assertEqual(report[0]["kind"], "runner_error")
        self.assertEqual(report[0]["required"], True)
        self.assertEqual(report[0]["outcome"], "recovered")

    def test_failed_step_ignores_command_echoes_and_keeps_python_exception(self):
        job = {
            "name": "scripts",
            "conclusion": "failure",
            "steps": [
                {
                    "name": "Check",
                    "conclusion": "failure",
                    "started_at": "2026-11-29T00:00:00Z",
                    "completed_at": "2026-11-29T00:00:02Z",
                }
            ],
        }
        output = [
            "##[group]Run echo '::error::template'",
            "echo '::error::template'",
            "##[endgroup]",
            "Traceback (most recent call last):",
            "  File check.py, line 1",
            "ValueError: bad input",
        ]
        log = "\n".join(f"2026-11-29T00:00:01.{i}Z {line}" for i, line in enumerate(output))
        self.assertEqual(ci.job_summary(job, log)["failed_steps"][0]["lines"], ["ValueError: bad input"])

    def test_recovered_assertion_remains_flaky(self):
        report = ci.retry_details(
            """| Screens/testOne | 2 | recovered | line 3: assertion failed |
**Flaky** (failed once, passed on the retry).
- `Screens/testOne`
""",
            required=False,
        )
        self.assertEqual(report[0]["kind"], "flaky")
        self.assertFalse(report[0]["required"])

    def test_baseline_uses_latest_green_run_and_legacy_logs(self):
        client = main_client()
        client.summary.return_value = None
        client.json.side_effect = [
            {"workflow_runs": [MAIN_PUSH]},
        ]
        client.pages.return_value = [{"id": 10, "name": "build", "conclusion": "success", "steps": []}]
        client.log.return_value = "Klassik/A.swift:1: warning: old"
        run, found = ci.baseline(client, 42)
        self.assertEqual(run, 7)
        self.assertEqual(found, ci.warnings(client.log.return_value))
        self.assertIn("branch=main&event=push&status=success", client.json.call_args_list[0].args[0])

    def test_baseline_refuses_a_fork_pull_request_on_a_branch_named_main(self):
        client = main_client()
        fork = {
            "id": 9,
            "event": "pull_request",
            "head_branch": "main",
            "head_repository": {"full_name": "someone/klassik"},
        }
        client.json.return_value = {"workflow_runs": [fork]}
        client.summary.return_value = {"errors": [], "warnings": []}
        with self.assertRaisesRegex(RuntimeError, "not a push to main"):
            ci.baseline(client, 42)
        client.summary.assert_not_called()

    def test_baseline_refuses_a_push_run_of_another_repository(self):
        client = main_client()
        client.json.return_value = {
            "workflow_runs": [{**MAIN_PUSH, "head_repository": {"full_name": "someone/klassik"}}]
        }
        with self.assertRaisesRegex(RuntimeError, "not a push to main"):
            ci.baseline(client, 42)

    def test_unreadable_baseline_raises_instead_of_accepting_zero(self):
        client = Mock()
        client.json.return_value = {"workflow_runs": []}
        with self.assertRaisesRegex(RuntimeError, "green main"):
            ci.baseline(client, 42)

    def test_cache_restore_timeout_is_infrastructure_not_a_warning(self):
        log = "##[warning]Failed to restore: The operation cannot be completed in timeout.\n"
        self.assertEqual(ci.warnings(log), [])
        self.assertEqual(ci.warnings("::warning ::Failed to save: timeout"), [])

    def test_cache_restore_annotation_is_skipped_but_code_annotation_stays(self):
        client = Mock()
        client.pages.return_value = [
            {
                "annotation_level": "warning",
                "path": ".github",
                "start_line": 1,
                "message": "Failed to restore: The operation cannot be completed in timeout.",
            },
            {"annotation_level": "warning", "path": "KlassikTests/A.swift", "start_line": 3, "message": "unused value"},
        ]
        job = {"check_run_url": "https://api.github.com/repos/o/r/check-runs/7"}
        found = ci.job_warnings(client, job, "")
        self.assertEqual(found, [{"file": "KlassikTests/A.swift", "message": "unused value"}])

    def test_cache_text_on_a_compiler_warning_still_counts(self):
        self.assertEqual(
            ci.warnings("Klassik/A.swift:1: warning: Failed to save: disk full"),
            [{"file": "Klassik/A.swift", "message": "Failed to save: disk full"}],
        )

    def test_cache_text_on_a_plain_warning_line_still_counts(self):
        self.assertEqual(
            ci.warnings("warning: Failed to restore: timeout"), [{"file": "", "message": "Failed to restore: timeout"}]
        )

    def test_cache_text_on_an_annotation_with_a_source_file_still_counts(self):
        client = Mock()
        client.pages.return_value = [
            {
                "annotation_level": "warning",
                "path": "KlassikTests/A.swift",
                "start_line": 3,
                "message": "Failed to save: disk full",
            }
        ]
        job = {"check_run_url": "https://api.github.com/repos/o/r/check-runs/7"}
        self.assertEqual(
            ci.job_warnings(client, job, ""),
            [{"file": "KlassikTests/A.swift", "message": "Failed to save: disk full"}],
        )

    def test_summary_file_bounds_warning_lists_and_keeps_full_counts(self):
        warnings = [{"file": "A.swift", "message": f"unused {i}"} for i in range(ci.WARNING_LIST_LIMIT + 10)]
        run = {"workflow_id": 1}
        report = {
            "jobs": [{"name": "build", "warnings": warnings, "warning_count": len(warnings)}],
            "errors": [],
            "warnings": warnings,
            "warning_count": len(warnings),
        }
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "ci-summary.json"
            with (
                patch.dict(
                    os.environ,
                    GITHUB_REPOSITORY="whnr/klassik",
                    GITHUB_RUN_ID="1",
                    GITHUB_EVENT_NAME="pull_request",
                    GITHUB_STEP_SUMMARY=os.devnull,
                ),
                patch.object(ci, "collect", return_value=(run, report)),
                patch.object(ci, "baseline", return_value=(7, [])),
                patch("builtins.print"),
            ):
                self.assertEqual(ci.main(path), 1)
            data = json.loads(path.read_text())
        self.assertEqual(data["warning_count"], len(warnings))
        self.assertEqual(len(data["warnings"]), ci.WARNING_LIST_LIMIT)
        self.assertEqual(data["jobs"][0]["warning_count"], len(warnings))
        self.assertEqual(len(data["jobs"][0]["warnings"]), ci.WARNING_LIST_LIMIT)
        self.assertEqual(data["new_warnings"]["added_count"], len(warnings))
        self.assertEqual(len(data["new_warnings"]["added"]), ci.WARNING_LIST_LIMIT)


class FreshBaselineTests(unittest.TestCase):
    def check_gate(self, current, reference, expected, previous=None):
        run = {"workflow_id": 1, "path": ".github/workflows/test.yml"}
        report = {
            "jobs": [],
            "errors": [],
            "warnings": current,
            "warning_count": len(current),
            "compiler_baseline": reference,
        }
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "summary.json"
            with (
                patch.dict(
                    os.environ,
                    GITHUB_REPOSITORY="whnr/klassik",
                    GITHUB_RUN_ID="1",
                    GITHUB_EVENT_NAME="pull_request",
                    GITHUB_STEP_SUMMARY=os.devnull,
                ),
                patch.object(ci, "collect", return_value=(run, report)),
                patch.object(ci, "baseline", return_value=(7, previous or [])),
                patch("builtins.print"),
            ):
                self.assertEqual(ci.main(path), expected)
            return json.loads(path.read_text())

    def test_cached_main_and_fresh_pr_keep_existing_warning(self):
        warning = ci.warnings("KlassikTests/RecordingOrderTests.swift:98: warning: unused value")
        report = self.check_gate(warning, warning, 0)
        self.assertEqual(report["new_warnings"]["added_count"], 0)

    def test_new_warning_in_changed_file_still_fails(self):
        before = ci.warnings("KlassikTests/RecordingOrderTests.swift:98: warning: unused value")
        after = ci.warnings("KlassikTests/RecordingOrderTests.swift:99: warning: another unused value")
        report = self.check_gate(after, before, 1)
        self.assertEqual(report["new_warnings"]["added"], after)

    def test_removed_warning_stays_removed(self):
        before = ci.warnings("KlassikTests/RecordingOrderTests.swift:98: warning: unused value")
        self.assertEqual(self.check_gate([], before, 0)["warning_count"], 0)

    def test_ci_warning_addition_still_fails_with_fresh_compiler_baseline(self):
        warning = [{"file": "", "message": "new CI warning"}]
        self.assertEqual(self.check_gate(warning, [], 1)["new_warnings"]["added"], warning)

    def test_fresh_baseline_replaces_stale_main_source_warning(self):
        before = ci.warnings("A.swift:1: warning: stale")
        current = ci.warnings("A.swift:1: warning: stale")
        self.assertEqual(self.check_gate(current, [], 1, previous=before)["new_warnings"]["added"], current)

    def test_missing_test_reference_fails_closed(self):
        run = {"workflow_id": 1, "path": ".github/workflows/test.yml"}
        report = {"jobs": [], "errors": [], "warnings": [], "warning_count": 0}
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "summary.json"
            with (
                patch.dict(
                    os.environ,
                    GITHUB_REPOSITORY="whnr/klassik",
                    GITHUB_RUN_ID="1",
                    GITHUB_EVENT_NAME="pull_request",
                    GITHUB_STEP_SUMMARY=os.devnull,
                ),
                patch.object(ci, "collect", return_value=(run, report)),
                patch.object(ci, "baseline", return_value=(7, [])),
                patch("builtins.print"),
            ):
                self.assertEqual(ci.main(path), 1)
            self.assertIn("The Test run has no fresh compiler baseline", json.loads(path.read_text())["errors"])

    def test_unbuilt_pull_request_needs_no_compiler_baseline(self):
        run = {"workflow_id": 1, "path": ".github/workflows/test.yml"}
        report = {"jobs": [], "errors": [], "warnings": [], "warning_count": 0, "unbuilt": True}
        previous = ci.warnings("Klassik/A.swift:1: warning: old")
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "summary.json"
            with (
                patch.dict(
                    os.environ,
                    GITHUB_REPOSITORY="whnr/klassik",
                    GITHUB_RUN_ID="1",
                    GITHUB_EVENT_NAME="pull_request",
                    GITHUB_STEP_SUMMARY=os.devnull,
                ),
                patch.object(ci, "collect", return_value=(run, report)),
                patch.object(ci, "baseline", return_value=(7, previous)),
                patch("builtins.print"),
            ):
                self.assertEqual(ci.main(path), 0)
            self.assertEqual(json.loads(path.read_text())["errors"], [])

    def test_full_reference_comparison_precedes_report_limit(self):
        warnings = [{"file": "A.swift", "message": f"unused {i}"} for i in range(60)]
        report = self.check_gate(warnings, warnings, 0)
        self.assertEqual(report["compiler_baseline_count"], 60)
        self.assertEqual(len(report["compiler_baseline"]), ci.WARNING_LIST_LIMIT)
        self.assertEqual(report["new_warnings"]["added_count"], 0)


class CollectionTests(unittest.TestCase):
    def test_unacquired_mac_job_names_the_cause_and_keeps_the_gate_red(self):
        message = "The job was not acquired by Runner of type hosted even after multiple attempts"
        for annotation in (message, f" \n{message}\t "):
            with self.subTest(annotation=annotation):
                client = Mock()
                client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
                responses = {
                    "actions/runs/42/jobs?per_page=100": [
                        {
                            "id": 1,
                            "name": "build",
                            "conclusion": "cancelled",
                            "steps": [],
                            "check_run_url": "https://api.github.com/repos/whnr/klassik/check-runs/1",
                        }
                    ],
                    "check-runs/1/annotations?per_page=100": [
                        {
                            "annotation_level": "failure",
                            "message": annotation,
                        }
                    ],
                    "actions/runs/42/artifacts?per_page=100": [],
                }
                client.pages.side_effect = lambda path, key, responses=responses: responses[path]
                client.log.side_effect = RuntimeError("gh: HTTP 404")
                with tempfile.TemporaryDirectory() as directory:
                    path = pathlib.Path(directory) / "ci-summary.json"
                    summary = pathlib.Path(directory) / "summary.md"
                    with (
                        patch.dict(
                            os.environ,
                            GITHUB_REPOSITORY="whnr/klassik",
                            GITHUB_RUN_ID="42",
                            GITHUB_EVENT_NAME="push",
                            GITHUB_STEP_SUMMARY=str(summary),
                        ),
                        patch.object(ci, "GitHub", return_value=client),
                        patch("builtins.print") as output,
                    ):
                        self.assertEqual(ci.main(path), 1)
                    report = json.loads(path.read_text())
                    self.assertEqual(report["jobs"][0]["result"], "cancelled")
                    self.assertEqual(report["new_warnings"]["result"], "failure")
                    error = "Cannot read job build: no Mac runner, GitHub cancelled the job"
                    self.assertEqual(report["errors"], [error])
                    self.assertIn(error, summary.read_text())
                    output.assert_any_call(f"::error::{error}")
                    self.assertNotIn("HTTP 404", path.read_text())

    def test_near_match_runner_annotations_keep_the_missing_log_error(self):
        message = "The job was not acquired by Runner of type hosted even after multiple attempts"
        for annotation in (f"Earlier: {message}", f"{message}; another failure", f"Not true: {message}", f"{message}."):
            with self.subTest(annotation=annotation):
                client = Mock()
                client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
                responses = {
                    "actions/runs/42/jobs?per_page=100": [
                        {
                            "id": 1,
                            "name": "build",
                            "conclusion": "cancelled",
                            "steps": [],
                            "check_run_url": "https://api.github.com/repos/whnr/klassik/check-runs/1",
                        }
                    ],
                    "check-runs/1/annotations?per_page=100": [{"annotation_level": "failure", "message": annotation}],
                    "actions/runs/42/artifacts?per_page=100": [],
                }
                client.pages.side_effect = lambda path, key, responses=responses: responses[path]
                client.log.side_effect = RuntimeError("gh: HTTP 404")
                _, report = ci.collect(client, 42)
                self.assertEqual(report["jobs"][0]["result"], "cancelled")
                self.assertEqual(report["errors"], ["Cannot read job build: gh: HTTP 404"])

    def test_job_cancelled_for_another_reason_keeps_the_missing_log_error(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        responses = {
            "actions/runs/42/jobs?per_page=100": [
                {
                    "id": 1,
                    "name": "release-launch",
                    "conclusion": "cancelled",
                    "steps": [],
                    "check_run_url": "https://api.github.com/repos/whnr/klassik/check-runs/1",
                }
            ],
            "check-runs/1/annotations?per_page=100": [
                {"annotation_level": "failure", "message": "The job exceeded the maximum execution time of 40m0s"}
            ],
            "actions/runs/42/artifacts?per_page=100": [],
        }
        client.pages.side_effect = lambda path, key, responses=responses: responses[path]
        client.log.side_effect = RuntimeError("gh: HTTP 404")
        _, report = ci.collect(client, 42)
        self.assertEqual(report["jobs"][0]["result"], "cancelled")
        self.assertEqual(report["errors"], ["Cannot read job release-launch: gh: HTTP 404"])

    def test_missing_log_without_a_runner_annotation_keeps_the_error(self):
        for conclusion, steps in (("cancelled", []), ("failure", []), ("cancelled", [{"conclusion": "success"}])):
            with self.subTest(conclusion=conclusion, steps=steps):
                client = Mock()
                client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
                responses = {
                    "actions/runs/42/jobs?per_page=100": [
                        {
                            "id": 1,
                            "name": "build",
                            "conclusion": conclusion,
                            "steps": steps,
                            "check_run_url": "https://api.github.com/repos/whnr/klassik/check-runs/1",
                        }
                    ],
                    "check-runs/1/annotations?per_page=100": [],
                    "actions/runs/42/artifacts?per_page=100": [],
                }
                client.pages.side_effect = lambda path, key, responses=responses: responses[path]
                client.log.side_effect = RuntimeError("gh: HTTP 404")
                _, report = ci.collect(client, 42)
                self.assertEqual(report["jobs"][0]["result"], conclusion)
                self.assertEqual(report["errors"], ["Cannot read job build: gh: HTTP 404"])

    def test_modern_cli_reads_raw_logs_without_rendering_them(self):
        client = ci.GitHub("whnr/klassik")
        client.call = Mock(side_effect=[b"--allow-escape-sequences", b"\x1b[31merror: failed\x1b[0m"])
        self.assertEqual(ci.clean(client.log(1)), "error: failed")
        client.call.assert_called_with("api", "--allow-escape-sequences", "repos/whnr/klassik/actions/jobs/1/logs")

    def test_older_cli_reads_logs_without_an_unsupported_flag(self):
        client = ci.GitHub("whnr/klassik")
        client.call = Mock(side_effect=[b"old api help", b"error: failed"])
        self.assertEqual(client.log(1), "error: failed")
        client.call.assert_called_with("api", "repos/whnr/klassik/actions/jobs/1/logs")

    def test_collect_preserves_failures_skips_screens_and_runner_retries(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 2}
        client.pages.side_effect = [
            [
                {"id": 1, "name": "walk (playback)", "conclusion": "success", "steps": []},
                {"id": 2, "name": "build", "conclusion": "failure", "steps": []},
                {"id": 3, "name": "measure", "conclusion": "skipped", "steps": []},
                {"id": 4, "name": "ci-summary / new-warnings-vs-main", "conclusion": None},
            ],
            [{"name": "screens", "expired": False}],
        ]
        client.log.side_effect = [
            "2026-11-29T00:00:00Z ##[error]UI tests failed, and UI_TESTS_REQUIRED is true.\n"
            "2026-11-29T00:00:00Z | Screens/testOne | 2 | recovered | runner failed |\n"
            "2026-11-29T00:00:00Z - `Screens/testOne`: the simulator could not terminate the app",
            "Klassik/A.swift:1: warning: old",
        ]
        _, report = ci.collect(client, 42)
        self.assertEqual([j["result"] for j in report["jobs"]], ["success", "failure", "skipped"])
        self.assertEqual(report["screens_artifact"], "screens")
        self.assertEqual(report["warning_count"], 1)
        self.assertEqual(report["walk"][0]["kind"], "runner_error")
        self.assertTrue(report["walk"][0]["required"])
        self.assertEqual(report["run_attempt"], 2)
        self.assertEqual(report["errors"], [])

    def test_walk_required_flag_matches_only_the_required_failure_line(self):
        # Real lines from scripts/screens.sh: the error is printed for a required walk, the warning otherwise.
        self.assertIn(ci.REQUIRED_WALK, "2026-11-29T00:00:00Z ##[error]UI tests failed, and UI_TESTS_REQUIRED is true.")
        self.assertNotIn(
            ci.REQUIRED_WALK,
            "2026-11-29T00:00:00Z ##[warning]UI tests failed. UI_TESTS_REQUIRED is not true, so the run goes on.",
        )

    def test_missing_job_log_is_a_report_error(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[{"id": 1, "name": "build", "conclusion": "success"}], []]
        client.log.side_effect = RuntimeError("missing log")
        _, report = ci.collect(client, 42)
        self.assertIn("Cannot read job build", report["errors"][0])

    def test_covered_main_merge_inherits_pr_warnings(self):
        client = main_client()
        client.summary.return_value = None
        sha = "a" * 40
        client.json.side_effect = [
            {"workflow_runs": [MAIN_PUSH]},
            {"workflow_runs": [{"id": 6}]},
        ]
        client.pages.side_effect = [
            [{"id": 1, "name": "plan", "conclusion": "success"}],
            [{"id": 2, "name": "build", "conclusion": "success"}],
        ]
        client.log.side_effect = [f"The green Test run of PR head {sha} covers", "Klassik/A.swift:1: warning: old"]
        run, found = ci.baseline(client, 42)
        self.assertEqual(run, 7)
        self.assertEqual(found, [{"file": "Klassik/A.swift", "message": "old"}])

    def test_baseline_reads_summary_without_job_logs(self):
        client = main_client()
        client.json.return_value = {"workflow_runs": [MAIN_PUSH]}
        client.summary.return_value = {"errors": [], "warnings": [{"file": "A.swift", "message": "old"}]}
        self.assertEqual(ci.baseline(client, 42), (7, client.summary.return_value["warnings"]))
        client.log.assert_not_called()

    def test_truncated_baseline_summary_keeps_every_unchanged_warning(self):
        warnings = [{"file": "A.swift", "message": f"unused {i}"} for i in range(ci.WARNING_LIST_LIMIT + 10)]
        report = {
            "errors": [],
            "jobs": [],
            "new_warnings": {"result": "not_applicable", "added": [], "added_count": 0},
            "warnings": warnings,
            "warning_count": len(warnings),
        }
        stored = json.loads(json.dumps(ci.bounded(report)))
        client = main_client()
        client.summary.return_value = stored
        client.json.return_value = {"workflow_runs": [MAIN_PUSH]}
        client.pages.return_value = [{"id": 10, "name": "build", "conclusion": "success", "steps": []}]
        client.log.return_value = "\n".join(f"A.swift:{i}: warning: unused {i}" for i in range(len(warnings)))
        run, previous = ci.baseline(client, 42)
        self.assertEqual(len(previous), len(warnings))
        self.assertEqual(ci.compare(warnings, previous)["added_count"], 0)

    def test_truncated_covered_baseline_summary_keeps_every_inherited_warning(self):
        warnings = [{"file": "A.swift", "message": f"unused {i}"} for i in range(ci.WARNING_LIST_LIMIT + 10)]
        report = {
            "errors": [],
            "jobs": [],
            "new_warnings": {"result": "not_applicable", "added": [], "added_count": 0},
            "warnings": warnings,
            "warning_count": len(warnings),
        }
        client = main_client()
        client.summary.side_effect = [None, json.loads(json.dumps(ci.bounded(report)))]
        client.pages.side_effect = [
            [{"id": 1, "name": "build", "conclusion": "skipped"}],
            [{"id": 2, "name": "build", "conclusion": "success", "steps": []}],
        ]
        client.json.side_effect = [
            {"workflow_runs": [MAIN_PUSH]},
            {"head_sha": "merge"},
            {"parents": [{"sha": "base"}, {"sha": "head"}]},
            {"workflow_runs": [{"id": 6}]},
        ]
        client.log.return_value = "\n".join(f"A.swift:{i}: warning: unused {i}" for i in range(len(warnings)))
        run, previous = ci.baseline(client, 42)
        self.assertEqual(len(previous), len(warnings))
        self.assertEqual(ci.compare(warnings, previous)["added_count"], 0)

    def test_legacy_skipped_main_build_reads_merged_pr_head(self):
        client = main_client()
        client.summary.return_value = None
        client.pages.side_effect = [
            [{"id": 1, "name": "build", "conclusion": "skipped"}],
            [{"id": 2, "name": "build", "conclusion": "success"}],
        ]
        client.json.side_effect = [
            {"workflow_runs": [MAIN_PUSH]},
            {"head_sha": "merge"},
            {"parents": [{"sha": "base"}, {"sha": "head"}]},
            {"workflow_runs": [{"id": 6}]},
        ]
        client.log.return_value = "Klassik/A.swift:1: warning: old"
        self.assertEqual(ci.baseline(client, 42)[1], [{"file": "Klassik/A.swift", "message": "old"}])

    # Lab run 51678223741: attempt 1 got no Mac runner, attempt 2 passed. The API lists attempt 1 first.
    NO_RUNNER = {
        "run_attempt": 1,
        "errors": ["Cannot read job lab: no Mac runner, GitHub cancelled the job"],
        "warnings": [],
    }
    OLD_WARNING = [{"file": "A.swift", "message": "old"}]

    def test_baseline_of_a_rerun_reads_the_newest_attempt(self):
        rerun = {"run_attempt": 2, "errors": [], "warnings": self.OLD_WARNING}
        for name, first in (
            ("incomplete first attempt", self.NO_RUNNER),
            ("complete first attempt", {"run_attempt": 1, "errors": [], "warnings": []}),
        ):
            artifacts = [
                (17806576360, "2026-12-24T22:42:25Z", first),
                (17806503332, "2026-12-24T22:52:07Z", rerun),
            ]
            for order in (artifacts, artifacts[::-1]):
                with self.subTest(name, first=order[0][0]):
                    self.assertEqual(ci.baseline_warnings(stored_client(*order), 7, 42), self.OLD_WARNING)

    def test_baseline_skips_a_newer_incomplete_attempt(self):
        client = stored_client(
            (1, "2026-12-24T22:42:25Z", {"run_attempt": 1, "errors": [], "warnings": self.OLD_WARNING}),
            (2, "2026-12-24T22:52:07Z", {"run_attempt": 2, "errors": ["Missing log"], "warnings": []}),
        )
        self.assertEqual(ci.baseline_warnings(client, 7, 42), self.OLD_WARNING)

    def test_baseline_without_a_complete_attempt_is_refused(self):
        client = stored_client(
            (1, "2026-12-24T22:42:25Z", self.NO_RUNNER),
            (2, "2026-12-24T22:52:07Z", {"run_attempt": 2, "errors": []}),
        )
        with self.assertRaises(RuntimeError) as refused:
            ci.baseline_warnings(client, 7, 42)
        self.assertEqual(
            str(refused.exception),
            "Baseline run 7 has no complete ci-summary. Attempt 2: no warning list. "
            "Attempt 1: Cannot read job lab: no Mac runner, GitHub cancelled the job.",
        )

    def test_skipped_lab_build_inherits_previous_green_main_warnings(self):
        client = main_client()
        client.summary.side_effect = [None, {"errors": [], "warnings": [{"file": "A.swift", "message": "old"}]}]
        client.pages.return_value = [{"id": 1, "name": "lab", "conclusion": "skipped"}]
        client.json.side_effect = [
            {"workflow_runs": [MAIN_PUSH]},
            {"created_at": "2026-11-29T00:00:00Z"},
            {"workflow_runs": [{**MAIN_PUSH, "id": 6}]},
        ]
        self.assertEqual(ci.baseline(client, 42)[1], [{"file": "A.swift", "message": "old"}])
        self.assertIn("event=push", client.json.call_args_list[2].args[0])

    def test_main_collection_carries_compiler_warnings_from_skipped_merge(self):
        client = Mock()
        client.json.side_effect = [
            {"head_sha": "merge", "run_attempt": 1, "workflow_id": 42},
            {"head_sha": "merge"},
            {"parents": [{"sha": "base"}, {"sha": "head"}]},
            {"workflow_runs": [{"id": 6}]},
        ]
        client.pages.side_effect = [[{"id": 1, "name": "build", "conclusion": "skipped"}], []]
        client.summary.return_value = {"errors": [], "warnings": [{"file": "A.swift", "message": "old"}]}
        _, report = ci.collect(client, 7)
        self.assertEqual(report["warning_count"], 1)
        self.assertEqual(report["covered_run_id"], 6)

    def unbuilt_collection(self, build):
        client = Mock()
        client.json.return_value = {"head_sha": "head", "run_attempt": 1, "workflow_id": 42}
        client.pages.side_effect = [
            [
                {"id": 1, "name": "plan", "conclusion": "success"},
                {"id": 2, "name": "compiler-baseline", "conclusion": "skipped"},
                {"id": 3, "name": "build", "conclusion": build},
            ],
            [],
        ]
        client.log.return_value = f"2026-12-07T17:21:59Z {ci.UNBUILT}"
        return client, ci.collect(client, 7)[1]

    def test_pull_request_without_app_build_inherits_no_warnings(self):
        client, report = self.unbuilt_collection("skipped")
        self.assertTrue(report["unbuilt"])
        self.assertEqual(report["errors"], [])
        self.assertNotIn("covered_run_id", report)
        client.json.assert_called_once()

    def test_unbuilt_line_with_a_build_that_ran_still_needs_the_baseline(self):
        self.assertFalse(self.unbuilt_collection("success")[1]["unbuilt"])

    def test_unbuilt_line_matches_the_build_plan(self):
        import build_plan

        self.assertEqual(ci.UNBUILT, build_plan.SKIPPED)

    def test_fresh_base_warnings_do_not_pollute_current_warnings(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [
            [
                {"id": 1, "name": "compiler-baseline", "conclusion": "success"},
                {"id": 2, "name": "build", "conclusion": "success"},
            ],
            [],
        ]
        client.log.side_effect = ["A.swift:1: warning: old\nwarning: baseline CI warning", "build passed"]
        _, report = ci.collect(client, 42)
        self.assertIn({"file": "A.swift", "message": "old"}, report["compiler_baseline"])
        self.assertEqual(report["warnings"], [])
        self.assertEqual(report["warning_count"], 0)

    def test_release_base_uses_max_count_across_configurations(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[{"id": 1, "name": "compiler-baseline", "conclusion": "success"}], []]
        client.log.return_value = (
            "Compiler baseline configuration: Debug\n"
            "A.swift:1: warning: unused\n"
            "Compiler baseline configuration: Release\n"
            "A.swift:2: warning: unused\n"
        )
        _, report = ci.collect(client, 42)
        current = ci.warnings("A.swift:1: warning: unused\nA.swift:3: warning: unused")
        self.assertEqual(len(report["compiler_baseline"]), 1)
        gate = FreshBaselineTests().check_gate(current, report["compiler_baseline"], 1)
        self.assertEqual(gate["new_warnings"]["added_count"], 1)

    def test_failed_fresh_base_fails_closed(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[{"id": 1, "name": "compiler-baseline", "conclusion": "failure"}], []]
        client.log.return_value = "error: compile failed"
        _, report = ci.collect(client, 42)
        self.assertIn("The fresh compiler baseline did not pass", report["errors"])

    def test_missing_log_still_lists_the_job_and_its_result(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[{"id": 1, "name": "build", "conclusion": "failure", "steps": []}], []]
        client.log.side_effect = RuntimeError("missing log")
        _, report = ci.collect(client, 42)
        self.assertEqual(report["jobs"][0]["result"], "failure")
        self.assertTrue(report["errors"])

    def test_empty_log_of_a_completed_job_is_a_report_error(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[{"id": 1, "name": "build", "conclusion": "success", "steps": []}], []]
        client.log.return_value = ""
        _, report = ci.collect(client, 42)
        self.assertIn("Cannot read job build", report["errors"][0])

    def test_skipped_job_with_an_empty_log_is_not_an_error(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[{"id": 1, "name": "measure", "conclusion": "skipped", "steps": []}], []]
        _, report = ci.collect(client, 42)
        self.assertEqual(report["errors"], [])
        client.log.assert_not_called()

    def collect_unfinished(self, *conclusions):
        """Collects a run whose job `test` has one of the conclusions at each read, without a real wait."""
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        reads = [
            [
                {"id": 1, "name": "test", "conclusion": conclusion, "steps": []},
                {"id": 2, "name": "ci-summary / new-warnings-vs-main", "conclusion": None},
            ]
            for conclusion in conclusions
        ]
        client.pages.side_effect = [*reads, []]
        client.log.return_value = "2027-01-02T04:58:16Z done"
        with patch.object(ci.time, "sleep") as sleep:
            _, report = ci.collect(client, 42)
        return client, report, [call.args[0] for call in sleep.call_args_list]

    def test_job_that_github_still_shows_as_running_is_read_again(self):
        client, report, waits = self.collect_unfinished(None, "success")
        self.assertEqual(report["jobs"][0]["result"], "success")
        self.assertEqual(report["errors"], [])
        self.assertEqual(waits, [ci.JOB_WAIT_SECONDS])
        client.log.assert_called_once_with(1)

    def test_job_that_never_ends_fails_after_one_minute(self):
        client, report, waits = self.collect_unfinished(*[None] * (ci.JOB_REREADS + 1))
        self.assertIsNone(report["jobs"][0]["result"])
        self.assertEqual(report["errors"], ["Cannot read job test: Job test is not complete"])
        self.assertEqual(sum(waits), 60)
        client.log.assert_not_called()

    def test_finished_jobs_are_read_once_without_a_wait(self):
        _, report, waits = self.collect_unfinished("success")
        self.assertEqual(report["errors"], [])
        self.assertEqual(waits, [])

    def test_zero_jobs_read_is_a_report_error(self):
        client = Mock()
        client.json.return_value = {"head_sha": "abc", "run_attempt": 1}
        client.pages.side_effect = [[], []]
        _, report = ci.collect(client, 42)
        self.assertEqual(len(report["errors"]), 1)
        self.assertIn("No jobs", report["errors"][0])

    def test_pagination_keeps_all_jobs(self):
        client = ci.GitHub("whnr/klassik")
        client.json = Mock(side_effect=[{"jobs": list(range(100))}, {"jobs": [100]}])
        self.assertEqual(client.pages("actions/runs/1/jobs?per_page=100", "jobs"), list(range(101)))

    def test_baseline_failure_still_writes_json_and_fails(self):
        run = {"workflow_id": 1}
        report = {"jobs": [], "errors": [], "warnings": [], "warning_count": 0}
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "ci-summary.json"
            with (
                patch.dict(
                    os.environ,
                    GITHUB_REPOSITORY="whnr/klassik",
                    GITHUB_RUN_ID="1",
                    GITHUB_EVENT_NAME="pull_request",
                    GITHUB_STEP_SUMMARY=os.devnull,
                ),
                patch.object(ci, "collect", return_value=(run, report)),
                patch.object(ci, "baseline", side_effect=RuntimeError("No green main run")),
                patch("builtins.print"),
            ):
                self.assertEqual(ci.main(path), 1)
            self.assertEqual(json.loads(path.read_text())["new_warnings"]["result"], "failure")
            self.assertEqual(
                json.loads(path.read_text())["jobs"][-1]["failed_steps"],
                [{"name": "Collect results and reject new warnings", "lines": ["No green main run"]}],
            )


class WorkflowTests(unittest.TestCase):
    def test_every_workflow_collects_after_all_its_jobs_even_on_failure(self):
        root = pathlib.Path(__file__).resolve().parent.parent
        for path in (root / ".github/workflows").glob("*.yml"):
            if path.name == "ci-summary.yml":
                continue
            with self.subTest(workflow=path.name):
                jobs = path.read_text().split("\njobs:\n")[1]
                names = set(re.findall(r"^  ([a-z][a-z0-9-]*):$", jobs, re.M)) - {"ci-summary"}
                final = jobs.split("  ci-summary:\n")[1]
                needs = set(re.search(r"needs: \[(.+)\]", final)[1].split(", "))
                self.assertEqual(names, needs)
                self.assertIn("if: always()", final)
                self.assertIn("uses: ./.github/workflows/ci-summary.yml", final)

    def test_test_workflow_compiles_both_sides_without_build_cache(self):
        root = pathlib.Path(__file__).resolve().parent.parent
        text = (root / ".github/workflows/test.yml").read_text()
        baseline = text.split("  compiler-baseline:\n")[1].split("  build:\n")[0]
        head = text.split("  build:\n")[1].split("  walk:\n")[0]
        self.assertIn("github.event.pull_request.base.sha", baseline)
        self.assertIn("xcodebuild build-for-testing", baseline)
        self.assertIn("KlassikRelease", baseline)
        self.assertIn('echo "Compiler baseline configuration: Debug"', baseline)
        self.assertIn('echo "Compiler baseline configuration: Release"', baseline)
        self.assertIn("needs.plan.outputs.release_launch == 'true'", baseline)
        self.assertIn("rm -rf build/DerivedData", baseline)
        self.assertIn("rm -rf build/DerivedData", head)
        self.assertNotIn("actions/cache", head)

    def test_optimized_measurement_keeps_the_conditions_of_each_package(self):
        root = pathlib.Path(__file__).resolve().parent.parent
        text = (root / ".github/workflows/test.yml").read_text()
        step = text.split("- name: Measure filters with optimization\n")[1].split("- name: ")[0]
        self.assertIn("-configuration Debug", step)
        self.assertIn("ENABLE_TESTABILITY=YES SWIFT_OPTIMIZATION_LEVEL=-O", step)
        # A value on the command line replaces the conditions of every package. Yams needs its own SWIFT_PACKAGE.
        self.assertNotIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=", step)

    def test_summary_upload_runs_after_a_failed_warning_check(self):
        root = pathlib.Path(__file__).resolve().parent.parent
        text = (root / ".github/workflows/ci-summary.yml").read_text()
        self.assertIn("if: always()", text)
        self.assertIn("path: ci-summary.json", text)
        self.assertIn("if-no-files-found: error", text)
        self.assertIn("checks: read", text)


if __name__ == "__main__":
    unittest.main()
