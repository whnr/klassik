"""Tests for the screenshot scripts: python3 -m unittest discover -s scripts -p "test_screens.py"."""

import contextlib
import datetime
import io
import json
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import ci_summary  # noqa: E402
import screen_baseline  # noqa: E402
import screen_report  # noqa: E402
import walk_runner  # noqa: E402

WALK = """
final class PlacesScreens: ScreensTestCase {
    func testLibrary() throws {
        launch()
    }
}
final class BrowseScreens: ScreensTestCase {
    func testHome() throws {
        snap(app, "02-home")
    }
}
final class SettingsScreens: ScreensTestCase {
    func testFilter() throws {
        snap(app, "09-filter")
        snap(app, "10-albums")
    }
}
class ScreensTestCase: XCTestCase {
    func launch() {
        if connect { snap(app, "01-connect") }
    }
    func snap(_ app: XCUIApplication, _ name: String) {}
}
"""


def case_tree(result, messages, extra=None):
    """`xcresulttool get test-results tests` output with one failed case, and optionally a second."""

    def case(name, outcome, texts):
        return {
            "nodeType": "Test Case",
            "name": f"{name}()",
            "nodeIdentifier": f"PlayTests/{name}()",
            "result": outcome,
            "children": [{"nodeType": "Failure Message", "name": text} for text in texts],
        }

    cases = [case("testPlay", result, messages)]
    if extra:
        cases.append(case(extra[0], "Failed", extra[1]))
    suite = {"nodeType": "Test Suite", "name": "PlayTests", "children": cases}
    bundle = {"nodeType": "Unit test bundle", "name": "KlassikTests", "children": [suite]}
    return {"testNodes": [{"nodeType": "Test Plan", "name": "Klassik", "children": [bundle]}]}


AUDIO_RPC_STACK = (
    ("libsystem_kernel.dylib", "__pthread_kill"),
    ("libsystem_c.dylib", "abort"),
    ("AudioToolboxCore", "_ReportRPCTimeout(char const*, int)"),
    ("AudioToolboxCore", "_CheckRPCError(char const*, int, int)"),
    ("libEmbeddedSystemAUs.dylib", "AURemoteIO::Initialize()"),
    ("AVFAudio", "-[AVAudioEngine mainMixerNode]"),
    ("Klassik", "GaplessEngine.connect(_:generation:)"),
)
APP_ABORT_STACK = (
    ("libsystem_kernel.dylib", "__pthread_kill"),
    ("libsystem_c.dylib", "abort"),
    ("Klassik", "GaplessEngine.connect(_:generation:)"),
)
CRASH = "Crash: Klassik at GaplessEngine.connect(_:generation:)"


def attachments(directory, stack, test="PlayTests/testPlay()"):
    """An `xcresulttool export attachments` folder with one crash report of `stack` for `test`, as the bundle of
    run 48127614017 held it: a JSON header line, then the JSON report."""
    folder = pathlib.Path(directory)
    folder.mkdir(parents=True, exist_ok=True)
    images = sorted({image for image, _ in stack})
    report = {
        "usedImages": [{"name": image} for image in images],
        "threads": [
            {"queue": "com.apple.audio.IOThread.client", "frames": [{"imageIndex": 0, "symbol": "mach_msg"}]},
            {
                "triggered": True,
                "queue": "com.apple.main-thread",
                "frames": [{"imageIndex": images.index(image), "symbol": symbol} for image, symbol in stack],
            },
        ],
    }
    (folder / "751D7689.ips").write_text(json.dumps({"app_name": "Klassik"}) + "\n" + json.dumps(report))
    manifest = [
        {
            "testIdentifier": test,
            "attachments": [
                {"exportedFileName": "751D7689.ips", "suggestedHumanReadableName": "Crash Log 06.40.47 PM.ips"}
            ],
        }
    ]
    (folder / "manifest.json").write_text(json.dumps(manifest))
    return folder


LAUNCH_FAILURE = (
    "Failed to install or launch the test runner. (Underlying Error: Simulator device failed to launch "
    "de.whnr.KlassikUITests.xctrunner. The request was denied by service delegate (SBMainWorkspace) for reason: "
    'NotFound ("Application "de.whnr.KlassikUITests.xctrunner" is unknown to FrontBoard").)'
)


def launch_failure_tree(message=LAUNCH_FAILURE):
    """The bundle of run 51482144632: no test ran, and Xcode records the runner itself as one failed case."""
    name = "KlassikUITests-Runner encountered an error"
    case = {
        "nodeType": "Test Case",
        "name": name,
        "nodeIdentifier": name,
        "result": "Failed",
        "children": [{"nodeType": "Failure Message", "name": message}],
    }
    suite = {"nodeType": "Test Suite", "name": "System Failures", "children": [case]}
    bundle = {"nodeType": "UI test bundle", "name": "KlassikUITests", "children": [suite]}
    return {"testNodes": [{"nodeType": "Test Plan", "name": "Klassik", "children": [bundle]}]}


def run(run_id, branch="main"):
    return {"id": run_id, "head_sha": "abcdef123456", "head_branch": branch}


class ExpectedTests(unittest.TestCase):
    def test_no_walk_expects_nothing(self):
        self.assertEqual(screen_report.expected(WALK, "false"), [])
        self.assertEqual(screen_report.expected(WALK, ""), [])

    def test_all_areas(self):
        self.assertEqual(screen_report.expected(WALK, "all"), ["01-connect", "02-home", "09-filter", "10-albums"])
        self.assertEqual(screen_report.expected(WALK, "true"), ["01-connect", "02-home", "09-filter", "10-albums"])

    def test_named_areas(self):
        self.assertEqual(screen_report.expected(WALK, "settings"), ["09-filter", "10-albums"])
        self.assertEqual(screen_report.expected(WALK, "browse, settings"), ["02-home", "09-filter", "10-albums"])

    def test_the_real_walk_has_every_area(self):
        source = screen_report.WALK.read_text()
        self.assertTrue(screen_report.expected(source, "all"))
        for area in ("browse", "playback", "settings"):
            self.assertTrue(screen_report.expected(source, area), area)


class RetryReportTests(unittest.TestCase):
    def test_scripts_report_retries_and_preserve_test_exit_status(self):
        root = screen_report.ROOT
        for script in ("release-launch.sh",):
            for status in (0, 65):
                with self.subTest(script=script, status=status), tempfile.TemporaryDirectory() as directory:
                    temporary = pathlib.Path(directory)
                    for name in ("xcodegen", "xcrun"):
                        path = temporary / name
                        path.write_text('#!/bin/bash\necho "${2:-$1}" >> "$TEST_COMMANDS"\nexit 0\n')
                        path.chmod(0o755)
                    xcodebuild = temporary / "xcodebuild"
                    xcodebuild.write_text(
                        "#!/bin/bash\n"
                        'echo "$1" >> "$TEST_COMMANDS"\n'
                        '[ "$1" != build-for-testing ] || exit 0\n'
                        "echo \"Test Case '-[Tests testPlay]' failed (1.0 seconds).\"\n"
                        'if [ "$TEST_STATUS" = 0 ]; then state=passed; else state=failed; fi\n'
                        "echo \"Test Case '-[Tests testPlay]' $state (1.0 seconds).\"\n"
                        'exit "$TEST_STATUS"\n'
                    )
                    xcodebuild.chmod(0o755)
                    env = {
                        **os.environ,
                        "PATH": f"{temporary}:{os.environ['PATH']}",
                        "KLASSIK_PHASE": "all",
                        "KLASSIK_UI": "false",
                        "KLASSIK_SIMULATOR_UDID": "fixture",
                        "TEST_STATUS": str(status),
                        "TEST_COMMANDS": str(temporary / "commands"),
                        "GITHUB_STEP_SUMMARY": str(temporary / "summary"),
                    }
                    out = temporary / "out"
                    run = subprocess.run(
                        ["bash", str(root / "scripts" / script), str(out)],
                        env=env,
                        capture_output=True,
                        text=True,
                    )
                    self.assertEqual(run.returncode, status, run.stdout + run.stderr)
                    reports = list(out.glob("*-retries.txt"))
                    self.assertEqual(len(reports), 1)
                    outcome = "recovered" if status == 0 else "failed"
                    self.assertIn(f"| 2 | {outcome} |", reports[0].read_text())
                    self.assertTrue(list(out.glob("*.log")))
                    commands = (temporary / "commands").read_text().splitlines()
                    self.assertLess(commands.index("bootstatus"), commands.index("build-for-testing"))

    def run_screens(
        self,
        tests_json,
        fail_first=True,
        always_fail=False,
        phase="unit",
        extra_env=None,
        retry_json=None,
        expected=("PlayTests/testPlay",),
    ):
        """Runs scripts/screens.sh with a fake xcodebuild whose first run fails (and whose later runs pass unless
        `always_fail`), and a fake xcresulttool that prints `tests_json` for the first bundle and `retry_json`
        (default: the test passes) for the retry bundle. `expected` is what -enumerate-tests lists; None makes it
        fail. Returns (result, out dir, commands)."""
        temporary = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(temporary, ignore_errors=True))
        for name in ("xcodegen", "xcrun"):
            path = temporary / name
            path.write_text(
                "#!/bin/bash\n"
                'if [ "$1" = xcresulttool ] && [ "$3" = test-results ]; then\n'
                '  case "$*" in *-retry.xcresult*) cat "$TEST_JSON_RETRY" ;; *) cat "$TEST_JSON" ;; esac; exit 0; fi\n'
                'if [ "$1" = xcresulttool ] && [ "$2" = export ]; then dest="${@: -1}"; mkdir -p "$dest"; '
                'echo "[]" > "$dest/manifest.json"\n'
                '  case "$*" in *-retry.xcresult*) ;; '
                '*) [ -z "$TEST_ATTACHMENTS" ] || cp "$TEST_ATTACHMENTS"/* "$dest" ;; esac; exit 0; fi\n'
                'if [ "$1" = xcresulttool ]; then exit 0; fi\n'
                'if [ "$1 $2" = "simctl list" ]; then '
                'echo \'{"devices":{"runtime":[{"udid":"fixture","deviceTypeIdentifier":"type"}]}}\'; exit 0; fi\n'
                'if [ "$1 $2" = "simctl create" ]; then echo fresh; exit 0; fi\n'
                'echo "${2:-$1}" >> "$TEST_COMMANDS"\n'
                "exit 0\n"
            )
            path.chmod(0o755)
        (temporary / "tests.json").write_text(tests_json if isinstance(tests_json, str) else json.dumps(tests_json))
        (temporary / "retry.json").write_text(json.dumps(retry_json or case_tree("Passed", [])))
        enumeration = {"values": [{"enabledTests": [{"identifier": name} for name in expected or []]}]}
        (temporary / "enumeration.json").write_text(json.dumps(enumeration))
        xcodebuild = temporary / "xcodebuild"
        xcodebuild.write_text(
            "#!/bin/bash\n"
            'case "$*" in *-enumerate-tests*)\n'
            '  [ "$ENUMERATE_FAILS" != 1 ] || exit 1\n'
            "  while [ $# -gt 0 ]; do\n"
            '    [ "$1" != -test-enumeration-output-path ] || cp "$ENUMERATION" "$2"; shift\n'
            "  done\n"
            "  exit 0 ;;\nesac\n"
            'echo "$*" >> "$TEST_COMMANDS"\n'
            '[ "$1" != build-for-testing ] || { echo "SwiftDriver Klassik"; exit 0; }\n'
            'while [ $# -gt 0 ]; do if [ "$1" = -resultBundlePath ]; then result=$2; mkdir -p "$2"; fi; shift; done\n'
            'n=$(grep -c "^test-without-building" "$TEST_COMMANDS")\n'
            'if [ "$HANG_WALK" = "$n" ]; then\n'
            '  if [ "$HANG_IGNORE_INT" = 1 ]; then trap "" INT; fi\n'
            "  echo \"Test Case '-[KlassikUITests.PlayTests testPlay]' started.\"\n"
            "  while :; do sleep 1; done; fi\n"
            'if [ "$n" = 1 ] && [ -n "$DYLD_FIXTURE" ]; then\n'
            '  if [ "$DYLD_PRIOR_FAILURE" = 1 ]; then\n'
            "    echo \"Test Case '-[KlassikUITests.PlayTests testPlay]' started.\"\n"
            '    echo "<unknown>:0: error: Failed to application de.whnr.klassik is not running"\n'
            "    echo \"Test Case '-[KlassikUITests.PlayTests testPlay]' failed (1.0 seconds).\"\n"
            "  else\n"
            "    echo \"Test Case '-[KlassikUITests.PlayTests testPlay]' passed (1.0 seconds).\"\n"
            "  fi\n"
            "  echo \"Test Case '-[KlassikUITests.PlayTests testBroken]' started.\"\n"
            '  echo "    t =     0.00s Start Test at 2026-12-28 23:55:36.897"\n'
            '  mkdir -p "$result/Staging/1_Test/Diagnostics"\n'
            '  cp "$DYLD_FIXTURE" '
            '"$result/Staging/1_Test/Diagnostics/StandardOutputAndStandardError-de.whnr.klassik.txt"\n'
            "  sleep 30; exit 65; fi\n"
            'if [ "$n" = 2 ] && [ -n "$DYLD_FIXTURE" ]; then\n'
            "  echo \"Test Case '-[KlassikUITests.PlayTests testBroken]' passed (1.0 seconds).\"\n"
            "  echo \"Test Case '-[KlassikUITests.PlayTests testUnrun]' passed (1.0 seconds).\"\n"
            "  exit 0; fi\n"
            'if [ "$n" = 1 ] && [ "$LAUNCH_FAILS" = 1 ]; then echo "Testing failed:"; exit 65; fi\n'
            'if [ "$n" = 1 ] || [ "$ALWAYS_FAIL" = 1 ]; then state=failed; code=65; else state=passed; code=0; fi\n'
            "echo \"Test Case '-[Tests testPlay]' $state (1.0 seconds).\"\n"
            'exit "$code"\n'
        )
        xcodebuild.chmod(0o755)
        env = {
            **os.environ,
            "PATH": f"{temporary}:{os.environ['PATH']}",
            "KLASSIK_PHASE": phase,
            "KLASSIK_UI": "false",
            "KLASSIK_SIMULATOR_UDID": "fixture",
            "TEST_COMMANDS": str(temporary / "commands"),
            "TEST_JSON": str(temporary / "tests.json"),
            "TEST_JSON_RETRY": str(temporary / "retry.json"),
            "TEST_ATTACHMENTS": "",
            "ENUMERATION": str(temporary / "enumeration.json"),
            "ENUMERATE_FAILS": "0" if expected is not None else "1",
            "ALWAYS_FAIL": "1" if always_fail else "0",
            "LAUNCH_FAILS": "0",
            "DYLD_FIXTURE": "",
            "DYLD_PRIOR_FAILURE": "0",
            "GITHUB_STEP_SUMMARY": str(temporary / "summary"),
            **(extra_env or {}),
        }
        (temporary / "commands").write_text("")
        out = temporary / "out"
        run = subprocess.run(
            ["bash", str(screen_report.ROOT / "scripts" / "screens.sh"), str(out)],
            env=env,
            capture_output=True,
            text=True,
            timeout=80 if (extra_env or {}).get("HANG_IGNORE_INT") else 20,
        )
        commands = (temporary / "commands").read_text().splitlines()
        return run, out, commands

    def test_assertion_failure_runs_once_and_fails(self):
        tests = case_tree("Failed", ["XCTAssertEqual failed: (1) is not equal to (2)"])
        run, out, commands = self.run_screens(tests)
        self.assertEqual(run.returncode, 65, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 1)
        self.assertNotIn("Flaky", (out / "unit-retries.txt").read_text())

    def test_launch_without_process_id_is_infrastructure(self):
        message = "Application 'de.whnr.klassik' does not have a process ID"
        self.assertTrue(screen_report.infrastructure_failure([message]))
        self.assertFalse(screen_report.infrastructure_failure(["Application 'de.whnr.klassik' crashed"]))

    def test_runner_crash_retries_only_the_failed_test_and_reports_it_flaky(self):
        tests = case_tree("Failed", ["Test runner crashed: lost connection to the test host"])
        run, out, commands = self.run_screens(tests)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        runs = [c for c in commands if c.startswith("test-without-building")]
        self.assertEqual(len(runs), 2)
        self.assertIn("-only-testing:KlassikTests/PlayTests/testPlay", runs[1])
        self.assertNotIn("-only-testing:KlassikTests ", runs[1])
        report = (out / "unit-retries.txt").read_text()
        self.assertIn("recovered", report)
        self.assertIn("**Flaky**", report)
        self.assertIn("::warning::Flaky test", run.stdout)

    def test_crash_of_the_app_under_test_is_not_retried(self):
        tests = case_tree("Failed", ["Crash: Klassik (1234) crashed", "Application com.klassik.app is not running"])
        run, _, commands = self.run_screens(tests)
        self.assertEqual(run.returncode, 65, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 1)
        self.assertIsNone(screen_report.retry_plan(tests))

    def test_walk_deadline_fails_and_keeps_results_without_retry(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        raw = pathlib.Path(temporary.name)
        (raw / "01-connect.png").write_bytes(b"fixture screenshot")
        (raw / "manifest.json").write_text(json.dumps([{"attachments": [{"exportedFileName": "01-connect.png"}]}]))
        run, out, commands = self.run_screens(
            case_tree("Failed", [LAUNCH_FAILURE]),
            phase="ui",
            extra_env={
                "KLASSIK_UI": "play",
                "UI_TESTS_REQUIRED": "true",
                "KLASSIK_WALK_SECONDS": "1",
                "HANG_WALK": "1",
                "HANG_IGNORE_INT": "1",
                "TEST_ATTACHMENTS": str(raw),
            },
        )
        self.assertEqual(run.returncode, 124, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 1)
        self.assertIn("ui=failed", (out / "results.txt").read_text())
        self.assertIn("export", (out / "timings.txt").read_text())
        self.assertTrue((out / "screens.xcresult").is_dir())
        self.assertEqual((out / "01-connect.png").read_bytes(), b"fixture screenshot")
        self.assertIn("| Walk group deadline exceeded | 1 | failed |", (out / "screens-retries.txt").read_text())
        failures = ci_summary.retry_details((out / "screens-retries.txt").read_text(), True)
        self.assertEqual([(f["test"], f["kind"]) for f in failures], [("Walk group deadline exceeded", "failed")])
        for file in ("screens.log", "screens-retries.txt"):
            report = (out / file).read_text()
            self.assertIn("Walk group deadline exceeded", report)
            self.assertRegex(report, r"testPlay.*running for [0-9.]+ s")

    def test_walk_deadline_allows_bundle_finalization(self):
        with tempfile.TemporaryDirectory() as directory:
            result = pathlib.Path(directory) / "finished"
            command = [
                sys.executable,
                "-c",
                "import pathlib, signal, sys, time\n"
                "def finish(*args):\n"
                "    time.sleep(11)\n"
                "    pathlib.Path(sys.argv[1]).touch()\n"
                "    sys.exit(0)\n"
                "signal.signal(signal.SIGINT, finish)\n"
                "time.sleep(120)\n",
                str(result),
            ]
            self.assertEqual(walk_runner.run(result, result, "fixture", 1, command), 124)
            self.assertTrue(result.exists())

    def test_walk_deadline_tolerates_permission_error_when_group_ends(self):
        with tempfile.TemporaryDirectory() as directory:
            result = pathlib.Path(directory) / "result"
            killpg = os.killpg

            def signal_group(pid, sig):
                if sig == signal.SIGKILL:
                    raise PermissionError
                killpg(pid, sig)

            with patch.object(walk_runner.os, "killpg", side_effect=signal_group) as signals:
                self.assertEqual(
                    walk_runner.run(
                        result, result, "fixture", 1, [sys.executable, "-c", "import time; time.sleep(120)"]
                    ),
                    124,
                )
            self.assertIn(signal.SIGKILL, [call.args[1] for call in signals.call_args_list])

    def test_walk_deadline_ends_child_after_leader_exits(self):
        with tempfile.TemporaryDirectory() as directory:
            result = pathlib.Path(directory) / "child-finished"
            command = [
                sys.executable,
                "-c",
                "import subprocess, sys, time\n"
                "subprocess.Popen([sys.executable, '-c', "
                "'import pathlib, signal, sys, time; signal.signal(signal.SIGINT, signal.SIG_IGN); "
                "time.sleep(3); pathlib.Path(sys.argv[1]).touch()', sys.argv[1]], "
                "stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n"
                "time.sleep(120)\n",
                str(result),
            ]
            self.assertEqual(walk_runner.run(result, result, "fixture", 1, command), 124)
            # The child has no output pipe. It must still stop when the leader exits.
            time.sleep(3)
            self.assertFalse(result.exists())

    def test_walk_deadline_on_retry_still_fails(self):
        run, out, commands = self.run_screens(
            case_tree("Failed", ["Application 'de.whnr.klassik' does not have a process ID"]),
            phase="ui",
            extra_env={
                "KLASSIK_UI": "play",
                "UI_TESTS_REQUIRED": "true",
                "KLASSIK_WALK_SECONDS": "3",
                "HANG_WALK": "2",
            },
        )
        self.assertEqual(run.returncode, 124, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 2)
        self.assertIn("ui=failed", (out / "results.txt").read_text())
        self.assertIn("| Walk group deadline exceeded | 2 | failed |", (out / "screens-retries.txt").read_text())

    def test_interrupted_walk_retries_only_the_broken_and_unrun_tests_on_a_fresh_simulator(self):
        tests = case_tree("Passed", [])
        tests["testNodes"][0]["children"][0]["children"][0]["children"][0]["nodeIdentifier"] = "PlayTests/testBroken()"
        tests["testNodes"][0]["children"][0]["children"][0]["children"].append(
            {"nodeType": "Test Case", "nodeIdentifier": "PlayTests/testUnrun()", "result": "Passed"}
        )
        options = dict(
            phase="ui",
            retry_json=tests,
            expected=("PlayTests/testPlay", "PlayTests/testBroken", "PlayTests/testUnrun"),
            extra_env={
                "KLASSIK_UI": "play",
                "KLASSIK_UI_TESTS": "PlayTests",
                "UI_TESTS_REQUIRED": "true",
                "DYLD_FIXTURE": str(pathlib.Path(__file__).parent / "fixtures/dyld-launch.txt"),
            },
        )
        run, out, commands = self.run_screens("unreadable", **options)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        runs = [c for c in commands if c.startswith("test-without-building")]
        self.assertEqual(len(runs), 2)
        self.assertIn("id=fresh", runs[1])
        self.assertIn("-only-testing:KlassikUITests/PlayTests/testBroken", runs[1])
        self.assertIn("-only-testing:KlassikUITests/PlayTests/testUnrun", runs[1])
        self.assertNotIn("-only-testing:KlassikUITests/PlayTests/testPlay", runs[1])
        self.assertIn("Simulator missing dyld cache", (out / "screens.log").read_text())
        self.assertIn("**Runner error, retried**", run.stdout)
        self.assertEqual(ci_summary.warnings(run.stdout), [])
        cancelled = case_tree("Passed", [])
        cancelled["testNodes"][0]["children"][0]["children"][0]["children"].append(
            {"nodeType": "Test Case", "nodeIdentifier": "PlayTests/testUnrun()", "result": "Skipped"}
        )
        run, _, commands = self.run_screens(cancelled, **options)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertIn("-only-testing:KlassikUITests/PlayTests/testUnrun", "\n".join(commands))
        options["extra_env"]["DYLD_PRIOR_FAILURE"] = "1"
        run, _, commands = self.run_screens("unreadable", **options)
        self.assertNotEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertIn("PlayTests/testPlay", run.stdout)

    def test_app_crash_before_the_dyld_proof_in_the_same_test_still_blocks(self):
        # The interruption leaves no readable bundle, so only the report on the host shows the crash.
        name = "-[KlassikUITests.PlayTests testPlay]"
        log = f"Test Case '{name}' started.\n"
        started = datetime.datetime(2026, 12, 28, 23, 55, 36, tzinfo=datetime.timezone.utc)
        for image, seconds, crashed in (("Klassik", 40, True), ("dyld", 40, False), ("Klassik", 10, False)):
            with self.subTest(image=image, seconds=seconds), tempfile.TemporaryDirectory() as directory:
                result = pathlib.Path(directory) / "screens.xcresult"
                path = attachments(result / "Staging", ((image, "start"),)) / "751D7689.ips"
                body = json.loads(path.read_text().split("\n", 1)[1])
                body |= {"procName": "Klassik", "captureTime": f"2026-12-28 23:55:{seconds}.1234 +0000"}
                path.write_text("{}\n" + json.dumps(body))
                self.assertEqual(walk_runner.app_crashed(result, started, "no-device"), crashed)
                tests = walk_runner.interrupted_results(log, name, {}, crashed)
                blocks = ["KlassikUITests/PlayTests/testPlay"] if crashed else []
                self.assertEqual(screen_report.assertion_failures(tests), blocks)

    def test_dyld_crash_report_is_live_proof(self):
        output = (pathlib.Path(__file__).parent / "fixtures/dyld-launch.txt").read_text()
        started = datetime.datetime(2026, 12, 28, 23, 55, 36, tzinfo=datetime.timezone.utc)
        with tempfile.TemporaryDirectory() as directory:
            result = pathlib.Path(directory) / "screens.xcresult"
            path = attachments(result / "Staging", (("dyld", "start"),)) / "751D7689.ips"
            body = json.loads(path.read_text().split("\n", 1)[1])
            body |= {
                "procName": "Klassik",
                "captureTime": "2026-12-28 23:55:41.1234 +0000",
                "termination": {"namespace": "DYLD", "reasons": [output]},
            }
            path.write_text("{}\n" + json.dumps(body))
            self.assertIsNotNone(walk_runner.live_proof(result, "", started, "no-device"))

    def test_an_empty_array_never_expands_bare(self):
        # The unit tests run without the walk runner, and bash 3.2 of macOS stops at a bare empty array.
        script = (pathlib.Path(__file__).parent / "screens.sh").read_text()
        self.assertIn('${runner[@]+"${runner[@]}"} xcodebuild', script)

    def test_dyld_launch_proof_names_the_runner_error(self):
        output = (pathlib.Path(__file__).parent / "fixtures/dyld-launch.txt").read_text()
        self.assertTrue(screen_report.missing_dyld_cache(output))
        self.assertFalse(screen_report.missing_dyld_cache(output.replace("no dyld cache", "no such file")))
        self.assertFalse(screen_report.missing_dyld_cache("Application de.whnr.klassik is not running"))
        self.assertFalse(screen_report.missing_dyld_cache(output.replace("/System/Library/", "@rpath/")))

    def test_dyld_crash_with_app_frame_stays_a_fault(self):
        output = (pathlib.Path(__file__).parent / "fixtures/dyld-launch.txt").read_text()
        for image in ("Klassik", "KlassikEngine", "dyld"):
            with self.subTest(image=image), tempfile.TemporaryDirectory() as directory:
                folder = attachments(directory, ((image, "start"),))
                path = folder / "751D7689.ips"
                header, body = path.read_text().split("\n", 1)
                report = json.loads(body)
                report["termination"] = {"namespace": "DYLD", "reasons": [output]}
                path.write_text(header + "\n" + json.dumps(report))
                causes = screen_report.crash_causes(folder)
                self.assertEqual(
                    causes["PlayTests/testPlay"],
                    screen_report.DYLD_CACHE if image == "dyld" else screen_report.APP_CRASH,
                )

    def test_app_crash_with_process_loss_still_blocks(self):
        tests = case_tree("Failed", ["Application 'de.whnr.klassik' does not have a process ID"])
        with tempfile.TemporaryDirectory() as directory:
            causes = screen_report.crash_causes(attachments(directory, APP_ABORT_STACK))
        self.assertIsNone(screen_report.retry_plan(tests, causes))
        self.assertEqual(screen_report.assertion_failures(tests, causes), ["KlassikTests/PlayTests/testPlay"])

    def test_dyld_proof_with_an_assertion_still_blocks(self):
        tests = case_tree("Failed", [screen_report.DYLD_CACHE, "XCTAssertTrue failed"])
        self.assertIsNone(screen_report.retry_plan(tests))
        self.assertEqual(screen_report.assertion_failures(tests), ["KlassikTests/PlayTests/testPlay"])

    def test_audio_service_deadlock_is_a_named_runner_error(self):
        # Run 48127614017: AudioToolbox aborted the app because the simulator audio service gave no answer.
        tests = case_tree("Failed", [CRASH])
        with tempfile.TemporaryDirectory() as directory:
            causes = screen_report.crash_causes(attachments(directory, AUDIO_RPC_STACK))
        self.assertEqual(screen_report.retry_plan(tests, causes), ["KlassikTests/PlayTests/testPlay"])
        self.assertEqual(screen_report.assertion_failures(tests, causes), [])
        (_, messages), *_ = screen_report.failed_cases(tests, causes)
        self.assertIn("AURemoteIO::Initialize()", messages[0])
        self.assertIn("simulator audio service", screen_report.runner_error_reason(messages))

    def test_app_crash_without_the_audio_rpc_timeout_stays_a_fault(self):
        tests = case_tree("Failed", [CRASH])
        self.assertIsNone(screen_report.retry_plan(tests, {}))
        with tempfile.TemporaryDirectory() as directory:
            causes = screen_report.crash_causes(attachments(directory, APP_ABORT_STACK))
            self.assertEqual(causes, {"PlayTests/testPlay": screen_report.APP_CRASH})
            other = screen_report.crash_causes(attachments(directory, AUDIO_RPC_STACK, "PlayTests/testOther()"))
        self.assertIsNone(screen_report.retry_plan(tests, other))
        self.assertEqual(screen_report.assertion_failures(tests, other), ["KlassikTests/PlayTests/testPlay"])

    def test_check_failure_before_the_audio_deadlock_is_no_runner_error(self):
        tests = case_tree("Failed", ["Expectation failed: failure == nil", CRASH])
        with tempfile.TemporaryDirectory() as directory:
            causes = screen_report.crash_causes(attachments(directory, AUDIO_RPC_STACK))
        self.assertEqual(screen_report.assertion_failures(tests, causes), ["KlassikTests/PlayTests/testPlay"])
        self.assertIsNone(screen_report.retry_plan(tests, causes))
        (_, messages), *_ = screen_report.failed_cases(tests, causes)
        self.assertIsNone(screen_report.runner_error_reason(messages))

    def test_crash_report_without_an_abort_frame_proves_nothing(self):
        # A Swift trap or a watchdog kill: the crashed thread has no abort frame, or no thread is marked as crashed.
        tests = case_tree("Failed", [CRASH], extra=("testOther", ["Test runner crashed: lost connection"]))
        trap = (("libswiftCore.dylib", "_assertionFailure(_:_:file:line:flags:)"),) + APP_ABORT_STACK[2:]
        with tempfile.TemporaryDirectory() as directory:
            folder = attachments(directory, trap)
            self.assertEqual(screen_report.crash_causes(folder), {"PlayTests/testPlay": screen_report.APP_CRASH})
            report = json.loads((folder / "751D7689.ips").read_text().split("\n", 1)[1])
            for thread in report["threads"]:
                thread.pop("triggered", None)
            (folder / "751D7689.ips").write_text("{}\n" + json.dumps(report))
            causes = screen_report.crash_causes(folder)
        self.assertEqual(causes, {"PlayTests/testPlay": screen_report.APP_CRASH})
        self.assertEqual(screen_report.retry_plan(tests, causes), ["KlassikTests/PlayTests/testOther"])
        self.assertEqual(screen_report.assertion_failures(tests, causes), ["KlassikTests/PlayTests/testPlay"])

    def test_unreadable_crash_report_proves_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = attachments(directory, AUDIO_RPC_STACK)
            (folder / "751D7689.ips").write_text("{ not json")
            self.assertEqual(screen_report.crash_causes(folder), {})
            self.assertEqual(screen_report.crash_causes(pathlib.Path(directory) / "missing"), {})

    def test_audio_service_deadlock_is_retried_and_reported_as_a_runner_error(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = attachments(directory, AUDIO_RPC_STACK)
            run, out, commands = self.run_screens(
                case_tree("Failed", [CRASH]), extra_env={"TEST_ATTACHMENTS": str(folder)}
            )
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        runs = [c for c in commands if c.startswith("test-without-building")]
        self.assertEqual(len(runs), 2)
        self.assertIn("-only-testing:KlassikTests/PlayTests/testPlay", runs[1])
        report = (out / "unit-retries.txt").read_text()
        self.assertIn("**Runner error, retried**", report)
        self.assertIn("`KlassikTests/PlayTests/testPlay`: the simulator audio service", report)
        self.assertIn("::notice::Runner error in unit", run.stdout)

    def run_walk(self, tests, **options):
        """Runs the walk phase of scripts/screens.sh for one class. The log of the first run names no test, as after a
        launch failure. Returns (result, warnings of the CI summary)."""
        env = {"KLASSIK_UI": "play", "KLASSIK_UI_TESTS": "PlayTests", "GITHUB_RUN_ATTEMPT": "1"}
        env |= {"UI_TESTS_REQUIRED": "true", "LAUNCH_FAILS": "1"}
        run, _, _ = self.run_screens(tests, phase="ui", extra_env=env, **options)
        return run, [warning["message"] for warning in ci_summary.warnings(run.stdout)]

    def test_recovered_launch_failure_passes_the_warning_gate(self):
        run, warnings = self.run_walk(launch_failure_tree())
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertIn("::warning::Simulator or runner failure in screens.", run.stdout)
        self.assertIn("::notice::Runner launch failure in screens, retried", run.stdout)
        self.assertEqual(warnings, [])

    def test_launch_failure_that_is_not_recovered_gets_no_notice(self):
        for options in ({"always_fail": True}, {"expected": ("PlayTests/testPlay", "PlayTests/testOther")}):
            with self.subTest(options=options):
                run, warnings = self.run_walk(launch_failure_tree(), **options)
                self.assertNotEqual(run.returncode, 0, run.stdout + run.stderr)
                self.assertNotIn("::notice::Runner launch failure", run.stdout)
                self.assertTrue(warnings)

    def test_other_recovered_runner_failures_get_no_launch_notice(self):
        exited = "Early unexpected exit, operation never finished bootstrapping"
        for tests in (launch_failure_tree(exited), case_tree("Failed", [LAUNCH_FAILURE]), {"testNodes": []}):
            with self.subTest(tests=tests):
                run, warnings = self.run_walk(tests)
                self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
                self.assertNotIn("::notice::Runner launch failure", run.stdout)
                self.assertTrue(warnings)

    def test_unit_host_unknown_to_frontboard_retries_the_original_selection(self):
        message = LAUNCH_FAILURE.replace("de.whnr.KlassikUITests.xctrunner", "de.whnr.klassik")
        tests = launch_failure_tree(message)
        bundle = tests["testNodes"][0]["children"][0]
        bundle.update(nodeType="Unit test bundle", name="KlassikTests")
        case = bundle["children"][0]["children"][0]
        case.update(name="Klassik encountered an error", nodeIdentifier="Klassik encountered an error")
        retry_json = case_tree("Passed", [])
        passed = retry_json["testNodes"][0]["children"][0]["children"][0]["children"][0]
        passed.update(name="aPickTellsItsObservers()", nodeIdentifier="PlayTests/aPickTellsItsObservers()")
        expected = ("PlayTests/aPickTellsItsObservers()",)
        run, _, commands = self.run_screens(
            tests, extra_env={"LAUNCH_FAILS": "1"}, retry_json=retry_json, expected=expected
        )
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        first, retry = [command for command in commands if command.startswith("test-without-building")]
        self.assertIn("-only-testing:KlassikTests ", retry)
        self.assertNotIn("-only-testing:KlassikTests/PlayTests/aPickTellsItsObservers", retry)
        self.assertNotIn("encountered an error", retry)
        self.assertIn("-skip-testing:KlassikTests/EarlyPlaybackMeasurementTests", first)
        self.assertIn("-skip-testing:KlassikTests/EarlyPlaybackMeasurementTests", retry)
        self.assertIn("::notice::Runner launch failure in unit, retried", run.stdout)
        run, _, _ = self.run_screens(tests, extra_env={"LAUNCH_FAILS": "1"}, expected=expected)
        self.assertNotEqual(run.returncode, 0)
        self.assertIn("No passed result after the retry in unit", run.stdout)
        self.assertNotIn("::notice::Runner launch failure", run.stdout)

    def test_launch_failure_needs_a_run_without_any_test(self):
        expected = ["PlayTests/testPlay"]
        self.assertTrue(screen_report.launch_failure(expected, launch_failure_tree()))
        ran = launch_failure_tree()
        ran["testNodes"] += case_tree("Passed", [])["testNodes"]
        self.assertFalse(screen_report.launch_failure(expected, ran))
        # A host app that does not launch can be a fault of the app.
        app = "Simulator device failed to launch de.whnr.klassik."
        self.assertFalse(screen_report.launch_failure(expected, launch_failure_tree(app)))
        self.assertFalse(screen_report.launch_failure(expected, {"testNodes": []}))

    def test_runner_crash_that_fails_again_fails_the_run(self):
        tests = case_tree("Failed", ["Test runner crashed: lost connection to the test host"])
        run, _, commands = self.run_screens(tests, always_fail=True)
        self.assertEqual(run.returncode, 65, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 2)

    def test_crash_does_not_hide_an_assertion_failure_of_the_same_run(self):
        tests = case_tree(
            "Failed", ["Test runner crashed: lost connection"], extra=("testOther", ["XCTAssertTrue failed"])
        )
        run, _, _ = self.run_screens(tests)
        self.assertEqual(run.returncode, 1, run.stdout + run.stderr)

    def test_unreadable_bundle_is_not_retried(self):
        run, _, commands = self.run_screens({}, phase="unit")
        # No test case at all in a readable bundle: nothing ran, so the selection runs once more.
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 2)

    def test_tests_that_never_ran_are_run_in_the_retry(self):
        # The runner exited early: testOther has no result in the first bundle.
        tests = case_tree("Failed", ["Early unexpected exit, operation never finished bootstrapping"])
        both = case_tree("Passed", [])
        both["testNodes"][0]["children"][0]["children"][0]["children"].append(
            {
                "nodeType": "Test Case",
                "name": "testOther()",
                "nodeIdentifier": "PlayTests/testOther()",
                "result": "Passed",
            }
        )
        expected = ("PlayTests/testPlay", "PlayTests/testOther")
        run, _, commands = self.run_screens(tests, retry_json=both, expected=expected)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        retry = [c for c in commands if c.startswith("test-without-building")][1]
        self.assertIn("-only-testing:KlassikTests/PlayTests/testPlay", retry)
        self.assertIn("-only-testing:KlassikTests/PlayTests/testOther", retry)

    def test_partial_unit_retry_uses_the_enumerated_identifiers(self):
        message = "Early unexpected exit, operation never finished bootstrapping"
        tests = case_tree("Passed", [], extra=("testOther", [message]))
        cases = tests["testNodes"][0]["children"][0]["children"][0]["children"]
        cases.append(
            {
                "nodeType": "Test Case",
                "nodeIdentifier": "Klassik encountered an error",
                "result": "Failed",
                "children": [{"nodeType": "Failure Message", "name": message}],
            }
        )
        expected = (
            "KlassikTests/PlayTests/testPlay",
            "KlassikTests/PlayTests/zero()",
            "KlassikTests/PlayTests/arg(x:)",
            "KlassikTests/PlayTests/testOther",
            "KlassikTests/PlayTests/testUnrun",
            "KlassikTests/Outer/PlayTests/zero()",
        )
        retry_json = case_tree("Passed", [])
        retry_cases = retry_json["testNodes"][0]["children"][0]["children"][0]["children"]
        retry_cases[:] = [
            {"nodeType": "Test Case", "nodeIdentifier": name.removeprefix("KlassikTests/"), "result": "Passed"}
            for name in expected[1:]
        ]
        run, _, commands = self.run_screens(tests, retry_json=retry_json, expected=expected)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        retry = [c for c in commands if c.startswith("test-without-building")][1]
        selectors = {arg for arg in retry.split() if arg.startswith("-only-testing:")}
        self.assertEqual(selectors, {f"-only-testing:{name}" for name in expected[1:]})
        self.assertNotIn("encountered an error", retry)

        retry_cases.pop()
        run, _, _ = self.run_screens(tests, retry_json=retry_json, expected=expected)
        self.assertNotEqual(run.returncode, 0)
        self.assertIn("Outer/PlayTests/zero()", run.stdout)

        # A synthetic failure alone cannot select a test that already passed.
        cases.pop(1)
        run, _, commands = self.run_screens(tests, expected=expected[:1])
        self.assertNotEqual(run.returncode, 0)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 1)

    def test_a_retry_that_leaves_a_test_without_a_result_fails(self):
        tests = case_tree("Failed", ["Early unexpected exit, operation never finished bootstrapping"])
        expected = ("PlayTests/testPlay", "PlayTests/testOther")
        run, _, _ = self.run_screens(tests, expected=expected)
        self.assertNotEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertIn("PlayTests/testOther", run.stdout)

    def test_no_list_of_requested_tests_means_no_retry_and_a_failure(self):
        tests = case_tree("Failed", ["Early unexpected exit, operation never finished bootstrapping"])
        run, _, commands = self.run_screens(tests, expected=None)
        self.assertEqual(run.returncode, 65, run.stdout + run.stderr)
        self.assertEqual(sum(c.startswith("test-without-building") for c in commands), 1)

    def test_an_error_of_the_assertion_check_fails_the_run(self):
        # The first bundle is unreadable as JSON: the retry plan fails, so the run stays failed.
        run, _, _ = self.run_screens("{ not json")
        self.assertNotEqual(run.returncode, 0, run.stdout + run.stderr)

    def test_report_commands_exit_2_on_an_error_and_0_otherwise(self):
        script = str(screen_report.ROOT / "scripts" / "screen_report.py")
        with tempfile.TemporaryDirectory() as directory:
            bad = pathlib.Path(directory) / "bad.json"
            bad.write_text("{ not json")
            for command in ("assertion-failures", "retry-plan", "expected-tests"):
                run = subprocess.run(["python3", script, command, str(bad)], capture_output=True, text=True)
                self.assertEqual(run.returncode, 2, command)
            good = pathlib.Path(directory) / "good.json"
            good.write_text(json.dumps(case_tree("Failed", ["XCTAssertEqual failed"])))
            run = subprocess.run(["python3", script, "assertion-failures", str(good)], capture_output=True, text=True)
            self.assertEqual((run.returncode, run.stdout.strip()), (0, "KlassikTests/PlayTests/testPlay"))

    def test_unfinished_and_unrun_tests(self):
        failed, passed = case_tree("Failed", ["XCTAssertEqual failed"]), case_tree("Passed", [])
        expected = ["PlayTests/testOther", "PlayTests/testPlay"]
        self.assertEqual(screen_report.unfinished_tests(expected, [failed, passed]), ["PlayTests/testOther"])
        self.assertEqual(
            screen_report.unfinished_tests(["PlayTests/testPlay"], [passed, failed]), ["PlayTests/testPlay"]
        )
        self.assertEqual(
            screen_report.retry_selection(expected, "KlassikTests", passed, []), ["KlassikTests/PlayTests/testOther"]
        )
        enumeration = {
            "values": [
                {
                    "enabledTests": [{"identifier": "KlassikTests/PlayTests/testPlay()"}],
                    "disabledTests": [{"identifier": "A/b"}],
                }
            ]
        }
        self.assertEqual(screen_report.enumerated_tests(enumeration), ["KlassikTests/PlayTests/testPlay()"])

    def test_the_pr_unit_run_skips_the_measurement_suite_and_the_measure_phase_runs_it(self):
        tests = case_tree("Failed", ["XCTAssertEqual failed"])
        _, _, commands = self.run_screens(tests)
        unit = next(c for c in commands if c.startswith("test-without-building"))
        self.assertIn("-skip-testing:KlassikTests/EarlyPlaybackMeasurementTests", unit)
        run, out, commands = self.run_screens(case_tree("Failed", ["XCTAssertEqual failed"]), phase="measure")
        measure = next(c for c in commands if c.startswith("test-without-building"))
        self.assertIn("-only-testing:KlassikTests/EarlyPlaybackMeasurementTests", measure)
        self.assertIn("-only-testing:KlassikTests/EarlyPlaybackTests", measure)
        self.assertIn("measure=failed", (out / "results.txt").read_text())

    def test_full_run_boots_the_simulator_after_the_build(self):
        tests = case_tree("Failed", ["XCTAssertEqual failed"])
        _, out, commands = self.run_screens(tests, phase="all")
        build = next(i for i, c in enumerate(commands) if c.startswith("build-for-testing"))
        self.assertLess(build, commands.index("bootstatus"))
        timings = (out / "timings.txt").read_text()
        self.assertIn("build-first-output", timings)
        self.assertIn("build-first-compile", timings)

    def test_retry_plan_commands(self):
        crash = case_tree("Failed", ["Early unexpected exit, operation never finished bootstrapping"])
        self.assertEqual(screen_report.retry_plan(crash), ["KlassikTests/PlayTests/testPlay"])
        self.assertIsNone(screen_report.retry_plan(case_tree("Failed", ["XCTAssertEqual failed"])))
        self.assertIsNone(screen_report.retry_plan(case_tree("Failed", [])))
        self.assertEqual(screen_report.retry_plan({"testNodes": []}), ["ALL"])
        self.assertEqual(screen_report.assertion_failures(crash), [])

    def test_clean_run_has_no_failed_attempts(self):
        text = screen_report.retry_report("Test Case '-[Tests testPlay]' passed (1.0 seconds).")
        self.assertIn("No failed test attempts", text)
        self.assertNotIn("recovered", text)

    def test_recovered_xctest_keeps_first_failure_and_attempt_count(self):
        text = screen_report.retry_report(
            "Test Case '-[Tests testPlay]' started.\n"
            "Tests.swift:9: error: -[Tests testPlay] : XCTAssertTrue failed\n"
            "Test Case '-[Tests testPlay]' failed (1.0 seconds).\n"
            "Test Case '-[Tests testPlay]' started.\n"
            "Test Case '-[Tests testPlay]' passed (1.0 seconds).\n"
        )
        self.assertIn("-[Tests testPlay] | 2 | recovered | line 3:", text)
        self.assertIn("XCTAssertTrue failed", text)

    def test_named_runner_errors_have_reasons_and_are_retried(self):
        for message, reason in (
            ("Failed to terminate de.whnr.klassik", "could not terminate"),
            ("Application 'de.whnr.klassik' does not have a process ID", "lost the app process"),
        ):
            self.assertTrue(screen_report.infrastructure_failure([message]))
            self.assertIn(reason, screen_report.runner_error_reason([message]))
        self.assertIsNone(screen_report.runner_error_reason(["XCTAssertTrue failed"]))
        self.assertIsNone(screen_report.runner_error_reason(["Application 'de.whnr.klassik' crashed"]))

    def test_recovered_runner_error_is_not_a_failed_test(self):
        text = screen_report.retry_report(
            "Test Case '-[Tests testPlay]' started.\n"
            "Tests.swift:9: error: -[Tests testPlay] : Failed to terminate de.whnr.klassik\n"
            "Test Case '-[Tests testPlay]' failed (1.0 seconds).\n"
            "Test Case '-[Tests testPlay]' started.\n"
            "Test Case '-[Tests testPlay]' passed (1.0 seconds).\n"
        )
        self.assertIn("**Runner error, retried**", text)
        self.assertIn("could not terminate the app", text)
        self.assertNotIn("**Flaky**", text)

    def test_recovered_check_failure_stays_flaky(self):
        text = screen_report.retry_report(
            "Test Case '-[Tests testPlay]' started.\n"
            "Tests.swift:9: error: -[Tests testPlay] : XCTAssertTrue failed\n"
            "Test Case '-[Tests testPlay]' failed (1.0 seconds).\n"
            "Test Case '-[Tests testPlay]' passed (1.0 seconds).\n"
        )
        self.assertIn("**Flaky**", text)
        self.assertNotIn("Runner error", text)

    def test_assertion_with_runner_error_in_one_attempt_stays_flaky(self):
        text = screen_report.retry_report(
            "Test Case '-[Tests testPlay]' started.\n"
            "Tests.swift:9: error: -[Tests testPlay] : XCTAssertTrue failed\n"
            "Tests.swift:9: error: -[Tests testPlay] : Failed to terminate de.whnr.klassik\n"
            "Test Case '-[Tests testPlay]' failed (1.0 seconds).\n"
            "Test Case '-[Tests testPlay]' passed (1.0 seconds).\n"
        )
        self.assertIn("**Flaky**", text)
        self.assertNotIn("Runner error", text)
        self.assertIsNone(
            screen_report.runner_error_reason(["XCTAssertTrue failed", "Failed to terminate de.whnr.klassik"])
        )

    def test_manual_rerun_is_flagged(self):
        log = "Test Case '-[Tests testPlay]' failed (1.0 seconds).\n"
        self.assertIn("Manual rerun: run attempt 2", screen_report.retry_report(log, 2))
        self.assertNotIn("Manual rerun", screen_report.retry_report(log))

    def test_exhausted_xctest_reports_failure(self):
        text = screen_report.retry_report("Test Case '-[Tests testPlay]' failed (1.0 seconds).\n" * 2)
        self.assertIn("-[Tests testPlay] | 2 | failed | line 1:", text)

    def test_interleaved_swift_tests_keep_their_issues(self):
        text = screen_report.retry_report(
            "✘ Test play() recorded an issue at Tests.swift:9: Expectation failed: ready\n"
            "✔ Test stop() passed after 0.001 seconds.\n"
            "✘ Test play() failed after 0.002 seconds with 1 issue.\n"
            "✔ Test play() passed after 0.001 seconds.\n"
        )
        self.assertIn("play() | 2 | recovered | line 3:", text)
        self.assertIn("Expectation failed: ready", text)
        self.assertNotIn("stop()", text)

    def test_swift_parameterized_failure_is_one_attempt(self):
        text = screen_report.retry_report(
            "✘ Test play(mode:) recorded an issue at Tests.swift:9: Expectation failed\n"
            "✘ Test play(mode:) with 3 test cases failed after 0.002 seconds with 1 issue.\n"
            "✘ Test play(mode:) recorded an issue at Tests.swift:9: Expectation failed again\n"
            "✘ Test play(mode:) with 3 test cases failed after 0.002 seconds with 1 issue.\n"
        )
        self.assertIn("play(mode:) | 2 | failed", text)
        self.assertNotIn("failed again", text)

    def test_unretried_failure_and_markdown_escaping(self):
        text = screen_report.retry_report(
            "Test Case '-[Tests testPlay]' started.\n"
            "Tests.swift:9: error: Expected a | b\n"
            "Test Case '-[Tests testPlay]' failed (1.0 seconds).\n"
        )
        self.assertIn("| 1 | failed |", text)
        self.assertIn("a \\| b", text)


class SummaryTests(unittest.TestCase):
    def results(self, **changes):
        text = "ui_areas=all\nui_required=false\nbuild=failed\nunit=not run\nui=not run\n"
        text += "".join(f"{key}={value}\n" for key, value in changes.items())
        return screen_report.read_results(text)

    def test_last_value_wins(self):
        self.assertEqual(self.results(build="passed")["build"], "passed")
        self.assertEqual(self.results()["build"], "failed")

    def test_tolerated_failure_reads_as_failure(self):
        results = self.results(build="passed", unit="passed", ui="failed")
        text, missing = screen_report.summary(results, ["02-home"], ["02-home", "09-filter"])
        self.assertIn("| UI tests | **FAILED, tolerated**", text)
        self.assertIn("| UI tests required | no |", text)
        self.assertIn("| Screenshots captured | 1 of 2 |", text)
        self.assertIn("| Screenshots missing | 09-filter |", text)
        self.assertEqual(missing, ["09-filter"])

    def test_required_failure_blocks(self):
        results = self.results(build="passed", unit="passed", ui="failed", ui_required="true")
        text, _ = screen_report.summary(results, [], ["02-home"])
        self.assertIn("blocks the run", text)
        self.assertIn("| UI tests required | yes |", text)
        self.assertIn("the comparison does not run", text)

    def test_failed_build_runs_no_test(self):
        text, _ = screen_report.summary(self.results(), [], [])
        self.assertIn("| Build | failed |", text)
        self.assertIn("| Unit tests | not run |", text)
        self.assertIn("| UI tests | not run |", text)

    def test_all_passed(self):
        results = self.results(build="passed", unit="passed", ui="passed")
        text, missing = screen_report.summary(results, ["02-home"], ["02-home"], "https://example.org/run#artifacts")
        self.assertIn("| UI tests | passed |", text)
        self.assertIn("| Screenshots missing | none |", text)
        self.assertIn("https://example.org/run#artifacts", text)
        self.assertEqual(missing, [])


class MatrixTests(unittest.TestCase):
    def test_area_names_ignore_case_and_spaces(self):
        self.assertEqual(screen_report.selected_areas("Browse, Settings", "places,browse"), "browse")
        self.assertEqual(screen_report.selected_areas("Browse, Settings", "settings,timeline"), "settings")
        self.assertEqual(screen_report.selected_areas("Browse, Settings", "playback"), "false")

    def test_unknown_area_is_rejected_even_with_known_area(self):
        for request in ("unknown", "browse,unknown", "browse,"):
            with self.subTest(request=request), self.assertRaises(ValueError):
                screen_report.selected_areas(request, "playback")

    def test_all_and_disabled(self):
        for request in ("", "all", "true"):
            self.assertEqual(screen_report.selected_areas(request, "places,browse"), "places,browse")
        self.assertEqual(screen_report.selected_areas("false", "places,browse"), "false")

    def test_aggregation_requires_completed_selected_groups(self):
        with tempfile.TemporaryDirectory() as directory:
            reports = pathlib.Path(directory)
            for group in screen_report.UI_GROUPS:
                path = reports / f"walk-{group}"
                path.mkdir()
                (path / "results.txt").write_text("build=passed\nui=not run\nui=passed\n")
            self.assertEqual(screen_report.aggregate_ui(reports, "all", ""), "passed")
            path = reports / "walk-playback-queue" / "results.txt"
            path.unlink()
            self.assertEqual(screen_report.aggregate_ui(reports, "all", ""), "incomplete")
            self.assertEqual(screen_report.aggregate_ui(reports, "Browse,Settings", ""), "passed")
            for text in ("", "build=passed\n", "build=passed\nui=not run\n", "build=failed\nui=passed\n"):
                path.write_text(text)
                self.assertEqual(screen_report.aggregate_ui(reports, "all", ""), "incomplete")
            path.write_text("build=passed\nui=not run\nui=failed\n")
            self.assertEqual(screen_report.aggregate_ui(reports, "all", ""), "failed")
            self.assertEqual(screen_report.aggregate_ui(reports, "false", ""), "not run")

    def walk_reports(self, directory, shots, browse="passed"):
        reports = pathlib.Path(directory)
        for group in screen_report.UI_GROUPS:
            path = reports / f"walk-{group}"
            path.mkdir()
            state = browse if "browse" in screen_report.UI_GROUPS[group] else "passed"
            (path / "results.txt").write_text(f"build=passed\nui={state}\n")
        for group, name in shots:
            (reports / f"walk-{group}" / f"{name}.png").write_bytes(b"")
        return reports

    def test_a_passed_walk_must_keep_every_screenshot(self):
        every = [
            ("places-search", "01-connect"),
            ("browse-pages", "02-home"),
            ("settings-timeline", "09-filter"),
            ("settings-timeline", "10-albums"),
        ]
        with tempfile.TemporaryDirectory() as directory:
            reports = self.walk_reports(directory, every)
            self.assertEqual(screen_report.aggregate_ui(reports, "all", WALK), "passed")
            self.assertEqual(screen_report.unexplained_gaps(reports, "all", WALK), {})
        with tempfile.TemporaryDirectory() as directory:
            reports = self.walk_reports(directory, every[:3])
            self.assertEqual(screen_report.aggregate_ui(reports, "all", WALK), "incomplete")
            self.assertEqual(screen_report.unexplained_gaps(reports, "all", WALK), {"settings-timeline": ["10-albums"]})
            # A walk that skips the settings area expects none of its screenshots.
            self.assertEqual(screen_report.aggregate_ui(reports, "browse", WALK), "passed")

    def test_a_failed_walk_explains_its_own_gaps(self):
        with tempfile.TemporaryDirectory() as directory:
            reports = self.walk_reports(
                directory, [("settings-timeline", "09-filter"), ("settings-timeline", "10-albums")], browse="failed"
            )
            self.assertEqual(screen_report.unexplained_gaps(reports, "all", WALK), {})
            self.assertEqual(screen_report.aggregate_ui(reports, "all", WALK), "failed")

    def test_the_connect_snap_belongs_to_places(self):
        self.assertEqual(screen_report.expected(WALK, "all"), ["01-connect", "02-home", "09-filter", "10-albums"])
        self.assertEqual(screen_report.expected(WALK, "places"), ["01-connect"])
        self.assertNotIn("01-connect", screen_report.expected(WALK, "settings"))

    def test_a_passed_walk_must_keep_the_connect_screenshot(self):
        shots = [("browse-pages", "02-home"), ("settings-timeline", "09-filter"), ("settings-timeline", "10-albums")]
        with tempfile.TemporaryDirectory() as directory:
            reports = self.walk_reports(directory, shots)
            self.assertEqual(screen_report.unexplained_gaps(reports, "all", WALK), {"places-search": ["01-connect"]})
            self.assertEqual(screen_report.aggregate_ui(reports, "all", WALK), "incomplete")
            self.assertEqual(screen_report.aggregate_ui(reports, "settings", WALK), "passed")

    def test_the_command_names_the_gaps(self):
        with tempfile.TemporaryDirectory() as directory:
            self.walk_reports(directory, [])
            result = subprocess.run(
                [sys.executable, str(pathlib.Path(screen_report.__file__)), "aggregate-ui", directory, "all"],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout, "ui=incomplete\n")
            self.assertIn("walk-settings-timeline passed without screenshots: ", result.stderr)
            self.assertIn("15g-timeline-setting", result.stderr)

    def test_incomplete_aggregation_command_fails_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(
                [sys.executable, str(pathlib.Path(screen_report.__file__)), "aggregate-ui", directory, "all"],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout, "ui=incomplete\n")

    def test_incomplete_results_block_without_required_policy(self):
        text = screen_report.ui_result({"ui": "incomplete", "ui_required": "false"})
        self.assertIn("**FAILED**", text)
        self.assertNotIn("tolerated", text)


class PlanTests(unittest.TestCase):
    def test_queue_group_request_runs_only_its_required_tests(self):
        with contextlib.redirect_stderr(io.StringIO()) as warnings:
            ui, matrix = screen_report.plan("pull_request", "", "[ui: playback-queue]")
        self.assertEqual(ui, "playback-queue")
        self.assertEqual(warnings.getvalue(), "")
        self.assertEqual([entry["group"] for entry in matrix["include"]], ["playback-queue"])
        self.assertEqual(matrix["include"][0]["required"], "true")
        self.assertIn("PlaybackScreens/testNextEndsAtTheLastMovement", matrix["include"][0]["tests"])
        self.assertEqual(screen_report.selected_areas(ui, "playback"), "playback")

    def test_queue_group_aggregate_needs_no_other_playback_group(self):
        with tempfile.TemporaryDirectory() as directory:
            reports = pathlib.Path(directory)
            report = reports / "walk-playback-queue"
            report.mkdir()
            (report / "results.txt").write_text("build=passed\nui=passed\n")
            self.assertEqual(screen_report.aggregate_ui(reports, "playback-queue", ""), "passed")
            self.assertEqual(screen_report.aggregate_ui(reports, "playback", ""), "incomplete")

    def test_group_and_area_requests_keep_both(self):
        _, matrix = screen_report.plan("pull_request", "", "[ui: playback-queue,settings]")
        self.assertEqual([entry["group"] for entry in matrix["include"]], ["playback-queue", "settings-timeline"])
        self.assertEqual({entry["required"] for entry in matrix["include"]}, {"true"})

    def groups(self, event, dispatch_input="", messages=""):
        ui, matrix = screen_report.plan(event, dispatch_input, messages)
        return ui, [entry["group"] for entry in matrix["include"]]

    def test_pull_request_without_request_runs_only_unit_tests(self):
        self.assertEqual(self.groups("pull_request", messages="Fix parsing\n\nui: is not a request"), ("false", []))

    def test_head_commit_walks_the_union_of_its_request_lines(self):
        messages = "Fix the player\n\n[ui: browse]\n[UI: Playback, browse]\n"
        self.assertEqual(
            self.groups("pull_request", messages=messages),
            (
                "playback,browse",
                [
                    "playback-queue",
                    "playback-overlay",
                    "playback-controls",
                    "places-search",
                    "browse-pages",
                    "onboarding-language",
                ],
            ),
        )

    def test_pull_request_can_request_everything(self):
        ui, groups = self.groups("pull_request", messages="[ui: browse]\n[ui: all]")
        self.assertEqual((ui, groups), ("all", list(screen_report.UI_GROUPS)))

    def test_pull_request_warns_and_keeps_valid_requests(self):
        for messages, expected in (
            ("[ui: brwse]", ("false", [])),
            (
                "[ui: places,library]\n[ui: performers]",
                ("places", ["places-search", "browse-pages", "onboarding-language"]),
            ),
            ("[ui: all]\n[ui: brwse]", ("all", list(screen_report.UI_GROUPS))),
        ):
            with self.subTest(messages=messages), contextlib.redirect_stderr(io.StringIO()) as warnings:
                self.assertEqual(self.groups("pull_request", messages=messages), expected)
                self.assertIn("::warning::Ignoring unknown UI areas:", warnings.getvalue())
                for group in screen_report.UI_GROUPS:
                    self.assertIn(group, warnings.getvalue())
                self.assertIn("Valid UI areas: playback, places, browse, settings, timeline", warnings.getvalue())

    def test_only_the_head_commit_message_requests_the_walk(self):
        workflow = (pathlib.Path(screen_report.ROOT) / ".github/workflows/test.yml").read_text()
        self.assertIn("repos/$GITHUB_REPOSITORY/commits/$HEAD_SHA\" --jq '.commit.message'", workflow)
        self.assertNotIn('/commits" --jq', workflow)

    def test_only_requested_areas_block(self):
        _, matrix = screen_report.plan("pull_request", "", "Fix\n\n[ui: browse]\n")
        self.assertEqual(
            {e["group"]: e["required"] for e in matrix["include"]},
            {"places-search": "true", "browse-pages": "true", "onboarding-language": "true"},
        )

    def test_feature_release_requests_every_area_and_blocks(self):
        for title in ("Release Klassik 0.15.0", "[sz-123] Release Klassik 0.15.0", "Release Klassik 1.0"):
            for message in ("", "[ui: playback]"):
                with self.subTest(title=title, message=message):
                    _, matrix = screen_report.plan("pull_request", "", message, title)
                    required = {e["group"]: e["required"] for e in matrix["include"]}
                    self.assertEqual(len(required), len(screen_report.UI_GROUPS))
                    self.assertEqual(set(required.values()), {"true"})

    def test_patch_release_blocks_only_requested_areas(self):
        _, matrix = screen_report.plan(
            "pull_request", "", "[ui: browse]", "Release Klassik 0.16.1", project=self.project('"0.16.1"')
        )
        required = {e["group"]: e["required"] for e in matrix["include"]}
        self.assertEqual(required, {"places-search": "true", "browse-pages": "true", "onboarding-language": "true"})

    def test_nightly_and_dispatch_walks_only_report(self):
        for args in (
            ("schedule", "", ""),
            ("workflow_dispatch", "all", ""),
        ):
            _, matrix = screen_report.plan(*args)
            self.assertTrue(matrix["include"])
            self.assertEqual({e["required"] for e in matrix["include"]}, {"false"}, args)

    def test_main_push_runs_no_walk(self):
        self.assertEqual(self.groups("push"), ("false", []))

    def test_nightly_and_ci_push_walk_everything(self):
        for event, ref in (("schedule", "refs/heads/main"), ("push", "refs/heads/ci")):
            ui, matrix = screen_report.plan(event, "", "", ref=ref)
            self.assertEqual(ui, "all")
            self.assertEqual(len(matrix["include"]), len(screen_report.UI_GROUPS))

    def test_release_title_walks_everything(self):
        for title in ("Release Klassik 0.15.0", "[sz-123] Release Klassik 0.15.0"):
            ui, matrix = screen_report.plan("pull_request", "", "", title)
            self.assertEqual(ui, "all")
            self.assertEqual(len(matrix["include"]), len(screen_report.UI_GROUPS))

    def test_unclear_release_versions_walk_everything(self):
        for title in ("Release Klassik 1.0", "Release Klassik 0.16.x", "Release Klassik ", "Release Klassik 0.16.00"):
            with self.subTest(title=title):
                self.assertEqual(screen_report.plan("pull_request", "", "[ui: browse]", title)[0], "all")

    @staticmethod
    def project(version):
        return (
            f'name: Klassik\nsettings:\n  base:\n    MARKETING_VERSION: {version}\n    CURRENT_PROJECT_VERSION: "1"\n'
        )

    def test_patch_release_walks_only_requested_areas(self):
        for title, version in (("Release Klassik 0.16.1", "0.16.1"), ("[sz-123] Release Klassik 0.16.10", "0.16.10")):
            with self.subTest(title=title), contextlib.redirect_stderr(io.StringIO()) as warnings:
                project = self.project(f'"{version}"')
                ui, matrix = screen_report.plan("pull_request", "", "Fix\n\n[ui: browse]\n", title, project=project)
                self.assertEqual(
                    (ui, [entry["group"] for entry in matrix["include"]]),
                    ("browse", ["places-search", "browse-pages", "onboarding-language"]),
                )
                self.assertEqual(warnings.getvalue(), "")

    def test_patch_release_without_request_warns(self):
        with contextlib.redirect_stderr(io.StringIO()) as warnings:
            project = self.project('"0.16.1"')
            self.assertEqual(
                screen_report.plan("pull_request", "", "", "Release Klassik 0.16.1", project=project)[0], "false"
            )
        self.assertIn("::warning::Patch release requests no walk areas.", warnings.getvalue())

    def test_patch_title_that_project_yml_does_not_prove_walks_everything(self):
        for project in (
            self.project('"0.17.0"'),
            self.project("0.16.1"),
            self.project('"0.16.1"') + '    MARKETING_VERSION: "0.17.0"\n',
            "",
        ):
            with self.subTest(project=project), contextlib.redirect_stderr(io.StringIO()) as warnings:
                ui, matrix = screen_report.plan(
                    "pull_request", "", "[ui: browse]", "Release Klassik 0.16.1", project=project
                )
                self.assertEqual((ui, len(matrix["include"])), ("all", len(screen_report.UI_GROUPS)))
                self.assertIn("::warning::Release title version 0.16.1 is not MARKETING_VERSION", warnings.getvalue())

    def test_plan_command_reads_project_yml_of_the_head(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory, "project.yml")
            path.write_text(self.project('"0.17.0"'))
            result = subprocess.run(
                [
                    sys.executable,
                    str(pathlib.Path(screen_report.__file__)),
                    "plan",
                    "pull_request",
                    "",
                    "Release Klassik 0.17.1",
                    "refs/pull/1/merge",
                    str(path),
                ],
                input="[ui: browse]\n",
                capture_output=True,
                text=True,
                check=True,
            )
        self.assertIn("ui=all\n", result.stdout)

    def test_release_launch_runs_on_nightly_manual_and_release_pull_requests_only(self):
        for event in ("schedule", "workflow_dispatch"):
            self.assertTrue(screen_report.release_launch(event))
        # A main push runs no Release launch: the release PR head run proves it for TestFlight.
        self.assertFalse(screen_report.release_launch("push"))
        self.assertFalse(screen_report.release_launch("push", "Release Klassik 0.22.0"))
        self.assertTrue(screen_report.release_launch("pull_request", "Release Klassik 0.21.0"))
        self.assertTrue(screen_report.release_launch("pull_request", "[sz-1] Release Klassik 0.21.1"))
        self.assertFalse(screen_report.release_launch("pull_request", "Fix the Release Klassik 0.21.0 notes"))
        self.assertFalse(screen_report.release_launch("pull_request", ""))

    def test_plan_command_prints_the_release_launch_flag(self):
        script = str(pathlib.Path(screen_report.__file__))
        for args, flag in ((["pull_request", "", "Fix"], "false"), (["push", ""], "false"), (["schedule", ""], "true")):
            result = subprocess.run(
                [sys.executable, script, "plan", *args], input="", capture_output=True, text=True, check=True
            )
            self.assertIn(f"release_launch={flag}\n", result.stdout)

    def test_other_titles_are_not_releases(self):
        self.assertEqual(screen_report.plan("pull_request", "", "", "Fix the Release Klassik 0.16.0 notes")[0], "false")

    def test_shards_of_a_class_cover_every_method_and_screenshot_once(self):
        source = screen_report.WALK.read_text()
        for area in {area for areas in screen_report.SHARDS.values() for area in areas}:
            name = screen_report.area_class(area)
            groups = [group for group, areas in screen_report.UI_GROUPS.items() if area in areas.split(",")]
            entries = [screen_report.group_tests(group, area) for group in groups]
            with self.subTest(area=area):
                flat = [entry for shard in entries for entry in shard]
                self.assertEqual(len(flat), len(set(flat)))
                methods = screen_report.class_methods(source, name)
                self.assertEqual(set(flat), {f"{name}/{method}" for method in methods})
                shots = [set(screen_report.expected(source, area, shard)) for shard in entries]
                self.assertTrue(all(shots))
                self.assertEqual(sum(len(shard) for shard in shots), len(set().union(*shots)))
                self.assertEqual(set().union(*shots), set(screen_report.expected(source, area)))

    def test_places_shard_owns_screenshots_from_helpers(self):
        source = screen_report.WALK.read_text()
        places = screen_report.expected(source, "places", screen_report.group_tests("places-search", "places"))
        moved = screen_report.expected(source, "places", screen_report.group_tests("browse-pages", "places"))
        self.assertIn("01-connect", places)
        self.assertIn("02o-tabs-after-enter", places)
        self.assertIn("02p-tabs-after-recent", places)
        self.assertIn("02q-tabs-after-recent-playing", places)
        self.assertIn("02w-library-edit-links-ax5", moved)
        self.assertIn("02z-library-edit-sheet-end", moved)

    def test_every_listed_shard_method_exists(self):
        source = screen_report.WALK.read_text()
        for group, areas in screen_report.SHARDS.items():
            for area, methods in areas.items():
                with self.subTest(group=group, area=area):
                    self.assertLessEqual(methods, screen_report.class_methods(source, screen_report.area_class(area)))

    def test_a_shard_runs_only_the_requested_areas(self):
        places = screen_report.group_tests("places-search", "places")
        self.assertIn("PlacesScreens/testLibrary", places)
        self.assertTrue(all(entry.startswith("PlacesScreens/") for entry in places))
        browse = screen_report.group_tests("places-search", "browse")
        self.assertTrue(browse)
        self.assertTrue(all(entry.startswith("BrowseScreens/") for entry in browse))
        moved = screen_report.group_tests("browse-pages", "places")
        self.assertIn("PlacesScreens/testLibraryEditReachesTheLastRow", moved)
        self.assertTrue(all(entry.startswith("PlacesScreens/") for entry in moved))
        self.assertNotIn("PlacesScreens/testLibrary", moved)
        self.assertEqual(screen_report.group_tests("settings-timeline", "settings"), ["SettingsScreens"])
        timeline = screen_report.group_tests("settings-timeline", "timeline")
        self.assertIn("TimelineScreens/testTimelineOnTheLeft", timeline)
        self.assertNotIn("TimelineScreens/testTimelineEntry", timeline)

    def test_onboarding_language_tips_and_chronology_share_a_walk(self):
        self.assertEqual(
            screen_report.group_tests("onboarding-language"),
            [
                "LanguageScreens",
                "OnboardingScreens",
                "PlacesScreens/testPerformerListPage",
                "PlacesScreens/testRecordingListPage",
                "PlacesScreens/testTipsAtTheLargestTextInTheDark",
                "PlacesScreens/testTipsOfTheMusic",
                "PlacesScreens/testTipsOfThePages",
                "BrowseScreens/testChronology",
                "BrowseScreens/testSwipeDownClosesTheChronologyWorks",
                "TimelineScreens/testBackSwipeHalfWay",
                "TimelineScreens/testTimelineEntry",
            ],
        )
        self.assertEqual(
            self.groups("pull_request", messages="[ui: settings-timeline,onboarding-language]"),
            ("settings-timeline,onboarding-language", ["settings-timeline", "onboarding-language"]),
        )

    def test_each_shard_requires_only_its_own_screenshots(self):
        source = screen_report.WALK.read_text()
        with tempfile.TemporaryDirectory() as directory:
            reports = pathlib.Path(directory)
            for group in screen_report.UI_GROUPS:
                report = reports / f"walk-{group}"
                report.mkdir()
                (report / "results.txt").write_text("build=passed\nui=passed\n")
                for name in screen_report.expected(source, "all", screen_report.group_tests(group)):
                    (report / f"{name}.png").touch()
            self.assertEqual(screen_report.aggregate_ui(reports, "all", source), "passed")
            missing = next((reports / "walk-browse-pages").glob("*.png"))
            missing.unlink()
            self.assertEqual(screen_report.unexplained_gaps(reports, "all", source), {"browse-pages": [missing.stem]})

    def test_run_by_hand_takes_the_input(self):
        self.assertEqual(
            self.groups("workflow_dispatch"),
            ("all", list(screen_report.UI_GROUPS)),
        )
        self.assertEqual(self.groups("workflow_dispatch", "Settings"), ("settings", ["settings-timeline"]))
        self.assertEqual(self.groups("workflow_dispatch", "false"), ("false", []))
        with self.assertRaises(ValueError):
            screen_report.plan("workflow_dispatch", "brwse", "")


class WarningReportTests(unittest.TestCase):
    def test_counts_each_warning_once_across_logs(self):
        a = "/Users/r/Klassik/A.swift:12:3: warning: 'x' is deprecated\nBuild ok\n"
        b = a + "/Users/r/Klassik/B.swift:7:1: warning: unused\nnote: not: warning: here\n"
        with tempfile.TemporaryDirectory() as tmp:
            one, two = pathlib.Path(tmp) / "build.log", pathlib.Path(tmp) / "unit.log"
            one.write_text(a)
            two.write_text(b)
            text, count = screen_report.warning_report([one, two, pathlib.Path(tmp) / "none.log"])
        self.assertEqual(count, 2)
        self.assertIn("2 compiler warnings", text)
        self.assertIn("No build log: none.log", text)

    def test_clean_log_counts_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = pathlib.Path(tmp) / "build.log"
            log.write_text("** BUILD SUCCEEDED **\n")
            self.assertEqual(screen_report.warning_report([log])[1], 0)

    def test_command_reports_and_exits_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = pathlib.Path(tmp) / "build.log"
            log.write_text("/a/B.swift:1:2: warning: w\n")
            run = subprocess.run(
                [sys.executable, str(pathlib.Path(screen_report.__file__)), "warnings", str(log)],
                capture_output=True,
                text=True,
            )
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("::notice::Build warnings: 1", run.stdout)


class ConsoleReportTests(unittest.TestCase):
    def test_counts_signs_and_skips_missing_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "unit-console.txt"
            path.write_text("ok\nFatal error: x\nThread 1 crashed\nSwift runtime: bad\nfine\n")
            text = screen_report.console_report([path, pathlib.Path(tmp) / "none-console.txt"])
        self.assertIn("`unit-console.txt`: 3 lines", text)
        self.assertNotIn("none-console", text)

    def test_no_file(self):
        self.assertIn("No console file", screen_report.console_report([]))


class DiffSummaryTests(unittest.TestCase):
    def test_counts(self):
        report = {
            "a.png": {"band": "new"},
            "b.png": {"band": "large"},
            "c.png": {"band": "small"},
            "d.png": {"band": "same"},
            "e.png": {"band": "same"},
        }
        sources = {"b.png": "run 7, abcdef1, topic", "c.png": "run 7, abcdef1, topic", "d.png": "run 3, 1234567, ci"}
        text = screen_report.diff_summary(report, ["f"], sources)
        self.assertIn("| 1 | 2 (1 large) | 2 | 1 |", text)
        self.assertIn("Baseline: run 3, 1234567, ci; run 7, abcdef1, topic.", text)
        self.assertIn("Missing in this run: f.", text)

    def test_no_report_is_skipped_not_passed(self):
        self.assertIn("Skipped", screen_report.diff_summary(None, [], {}))

    def test_no_baseline(self):
        text = screen_report.diff_summary({"a.png": {"band": "new"}}, [], {})
        self.assertIn("none found", text)


class BaselineTests(unittest.TestCase):
    def test_branch_runs_come_before_the_fallback(self):
        order = screen_baseline.candidates([run(9, "topic"), run(7, "topic")], [run(8), run(5)], this_run=10)
        self.assertEqual([r["id"] for r in order], [9, 7, 8, 5])

    def test_a_run_is_never_its_own_baseline(self):
        order = screen_baseline.candidates([run(9, "topic"), run(7, "topic")], [run(9), run(5)], this_run=9)
        self.assertEqual([r["id"] for r in order], [7, 5])

    def test_no_branch_run_falls_back(self):
        order = screen_baseline.candidates([], [run(8), run(5)], this_run=10)
        self.assertEqual([r["id"] for r in order], [8, 5])

    def test_branch_name_is_url_encoded(self):
        query = screen_baseline.runs_query("o/r", "fix&x=1#a b", "completed")
        self.assertIn("branch=fix%26x%3D1%23a%20b&status=completed", query)

    def test_the_fallback_is_the_nightly_walk_on_main(self):
        query = screen_baseline.runs_query("o/r", screen_baseline.FALLBACK, "success", screen_baseline.FALLBACK_EVENT)
        self.assertIn("branch=main&status=success", query)
        self.assertTrue(query.endswith("&event=schedule"))
        self.assertNotIn("event=", screen_baseline.runs_query("o/r", "topic", "completed"))

    def test_usable_needs_screenshots(self):
        screens = {"name": "screens", "expired": False, "size_in_bytes": 2_000_000}
        self.assertTrue(screen_baseline.usable([screens]))
        self.assertFalse(screen_baseline.usable([{**screens, "size_in_bytes": 1_300}]))
        self.assertFalse(screen_baseline.usable([{**screens, "expired": True}]))
        self.assertFalse(screen_baseline.usable([{**screens, "name": "screens-diff"}]))
        self.assertFalse(screen_baseline.usable([]))


if __name__ == "__main__":
    unittest.main()
