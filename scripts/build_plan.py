"""Decides if a Test run of a pull request builds the app on macOS: the build, its compiler baseline and the walk.

The macOS jobs read only the paths below. A pull request that changes none of them skips those jobs, and the
`test` job still reports. A release title or a requested walk always builds. Any doubt builds.
Only pull requests use this plan. Main pushes, nightly and manual runs build as before.

Usage: python3 scripts/build_plan.py <base> <head> <ui> <release_launch>
Prints `build=true` or `build=false`, and writes the same line to GITHUB_OUTPUT.
"""

import fnmatch
import os
import sys

import green_test_gate as gate

# The app targets of project.yml, and the workflow and scripts that the macOS jobs of test.yml run.
BUILD_PATHS = ("Klassik/", "Config/", "KlassikTests/", "KlassikUITests/", "KlassikEngine/", "TaskRegistry/")
BUILD_FILES = (
    "project.yml",
    ".github/workflows/test.yml",
    ".github/workflows/ci-summary.yml",
    "scripts/build_plan.py",
    "scripts/bar_probe_record.py",
    "scripts/ci_summary.py",
    "scripts/fixture-server.sh",
    "scripts/fixtures.py",
    "scripts/gapless_scope.py",
    "scripts/install-xcodegen.sh",
    "scripts/name_screenshots.py",
    "scripts/release-launch.sh",
    "scripts/sample_server.py",
    "scripts/screen_report.py",
    "scripts/screens.sh",
    "scripts/walk_runner.py",
    "scripts/simulator.sh",
    "scripts/start-simulator.sh",
)
# TokensTests reads the token files from the checkout at test time, so a token edit runs the unit tests.
BUILD_PATTERNS = ("design/*.tokens.json", "design/klassik.resolver.json")
ZERO = "0" * 40
# ci_summary.py reads this line in the plan log: a run that prints it has no compiler output to compare.
SKIPPED = "No file that the Klassik build reads changed, so build and unit tests do not run."


def needs_build(paths):
    return any(
        path.startswith(BUILD_PATHS)
        or path in BUILD_FILES
        or any(fnmatch.fnmatchcase(path, pattern) for pattern in BUILD_PATTERNS)
        for path in paths
    )


def plan(base, head, ui="false", release_launch="false", cwd=None):
    """'true' or 'false'. A missing base or a failed git call builds."""
    if release_launch != "false" or ui != "false" or not base or base == ZERO:
        return "true"
    try:
        paths = gate.parse_paths(gate.git("diff", "--name-only", "--no-renames", base, head, cwd=cwd))
    except Exception:  # noqa: BLE001 - any doubt builds
        return "true"
    return "true" if needs_build(paths) else "false"


# Decoder implementation and the measurement harness determine the rendered format results.
AUDIO_PATHS = ("KlassikEngine/",)
AUDIO_FILES = (
    "KlassikTests/GaplessScopeTests.swift",
    "scripts/gapless_scope.py",
    "scripts/build_plan.py",
    "scripts/test_build_plan.py",
    ".github/workflows/test.yml",
)


def audio_plan(base, head, cwd=None):
    """Enable format measurements only for changed audio paths or their CI harness."""
    paths = gate.parse_paths(gate.git("diff", "--name-only", "--no-renames", base, head, cwd=cwd))
    return "1" if any(path.startswith(AUDIO_PATHS) or path in AUDIO_FILES for path in paths) else "0"


def main(args):
    if args[0] == "audio":
        line = f"audio={audio_plan(*args[1:3])}"
        print(line)
        if os.environ.get("GITHUB_OUTPUT"):
            with open(os.environ["GITHUB_OUTPUT"], "a") as output:
                output.write(line + "\n")
        return 0
    build = plan(*args[:4])
    line = f"build={build}"
    print(line)
    if build == "false":
        print(SKIPPED)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            output.write(line + "\n")
    if build == "false" and os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(SKIPPED + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
