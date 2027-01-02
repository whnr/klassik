"""Collect completed jobs and gate new warnings against the latest green main run.

Usage: uv run --script scripts/ci_summary.py [ci-summary.json]
Requires GH_TOKEN, GITHUB_REPOSITORY, GITHUB_RUN_ID and GITHUB_EVENT_NAME.
"""
# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///

import datetime
import io
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import zipfile
from collections import Counter
from functools import cached_property

STAMP = re.compile(r"^\d{4}-\d\d-\d\dT\S+Z ")
ANSI = re.compile(r"\x1b\[[0-9;]*m")
COMPILER = re.compile(r"^(.+?):(\d+(?::\d+)?): warning: (.+)")
ERROR = re.compile(r"error:|##\[error\]|::error|Test .+ failed|Assertion|FAILED|^FAIL:|^ERROR:", re.I)
SELF = "new-warnings-vs-main"
COMPILER_BASELINE = "compiler-baseline"
# scripts/build_plan.py prints this line when a pull request skips the app build. Its run has no compiler output.
UNBUILT = "No file that the Klassik build reads changed, so build and unit tests do not run."
# actions/cache reports a failed restore or save as a warning. It is GitHub infrastructure, not code.
INFRASTRUCTURE = re.compile(r"^Failed to (?:restore|save): ")
# scripts/screens.sh prints this error only when a required walk fails. GitHub raw logs show ::error:: as ##[error].
REQUIRED_WALK = "##[error]UI tests failed, and UI_TESTS_REQUIRED is true."
RUNNER_RETRY = re.compile(r"Simulator or runner failure in (\S+)\. Running these tests once more:")
RUNNER_RECOVERED = re.compile(
    r"^##\[notice\]Runner error in (\S+), retried: the simulator or runner failed, not a test\. Not a failed test\.$",
    re.M,
)
# scripts/screens.sh prints this notice when the test runner did not launch. No test ran, so no retry record names one.
LAUNCH_RECOVERED = re.compile(
    r"^##\[notice\]Runner launch failure in (\S+), retried: "
    r"no test ran before it, and the retry passed every requested test\.$",
    re.M,
)
# scripts/screen_report.py prints the run attempt that ran the job. A copy of the job in a later attempt keeps this log.
MANUAL_RERUN = re.compile(r"\*\*Manual rerun: run attempt (\d+)\.")
UIKIT_GRAVITY_HIERARCHY = re.compile(
    r"-\[[^]\n]+\] : Adding '_UIGravityWellEffectAnchorView' as a subview of "
    r"UIHostingController\.view is not supported and may result in a broken view hierarchy\. "
    r"Add your view above UIHostingController\.view in a common superview or insert it into your SwiftUI content "
    r"in a UIViewRepresentable instead\."
)
# Each warning list in ci-summary.json keeps this many entries. The counts stay whole.
WARNING_LIST_LIMIT = 50
# The waits for a job without a conclusion add up to one minute.
JOB_REREADS = 6
JOB_WAIT_SECONDS = 10


def clean(line):
    return ANSI.sub("", STAMP.sub("", line)).strip()


def ran_no_step(job):
    """True only when the record of GitHub proves it. A missing field proves nothing."""
    return (
        job.get("conclusion") in ("cancelled", "skipped")
        and job.get("steps") == []
        and "runner_id" in job
        and not job["runner_id"]
    )


def first_try(client, job, log):
    """True if the job ran in a rerun, and no earlier attempt of it got a runner or ran a step."""
    ran = set(MANUAL_RERUN.findall(log))
    if not RUNNER_RETRY.search(log) or len(ran) != 1 or not job.get("run_id"):
        return False
    # GitHub lists a matrix job under its bare name while the jobs that it needs did not pass.
    names = (job["name"], job["name"].split(" (")[0])
    for attempt in range(1, int(ran.pop())):
        jobs = client.pages(f"actions/runs/{job['run_id']}/attempts/{attempt}/jobs?per_page=100", "jobs")
        earlier = [other for other in jobs if other["name"] in names]
        if not earlier or not all(ran_no_step(other) for other in earlier):
            return False
    return True


def runner_retry_notices(log, first=False):
    text = "\n".join(clean(line).replace("::notice::", "##[notice]") for line in log.splitlines())
    attempts = retry_details(text, required=False)
    # A retry announcement precedes classification. Only confirmed runner errors earn this exception.
    if any(r["kind"] != "runner_error" or r["outcome"] != "recovered" for r in attempts):
        return set()
    if "**Manual rerun:" in text and not first:
        return set()
    recovered = LAUNCH_RECOVERED.findall(text) + (RUNNER_RECOVERED.findall(text) if attempts else [])
    return {f"Simulator or runner failure in {bundle}. Running these tests once more:" for bundle in recovered}


def ignored_warning(file, message, retry_notices):
    # GitHub keeps Xcode's <unknown> path for diagnostics without a source file.
    if file not in ("", "<unknown>"):
        return False
    return bool(UIKIT_GRAVITY_HIERARCHY.fullmatch(message)) or (
        bool(RUNNER_RETRY.fullmatch(message)) and message in retry_notices
    )


def warnings(log, first=False):
    found = set()
    retry_notices = runner_retry_notices(log, first)
    for raw in log.splitlines():
        line = clean(raw)
        annotation = line.startswith(("##[warning]", "::warning"))
        if line.startswith("- `") and line.endswith("`"):
            line = line[3:-1]
        diagnostic = re.sub(r"^(?:##\[warning\]|::warning(?: [^:]*)?::)", "", line)
        if match := COMPILER.match(diagnostic):
            file, location, message = match.groups()
            # UIKit reports this hierarchy message at <unknown>:0, without an app source location.
            if file == "<unknown>" and location == "0" and UIKIT_GRAVITY_HIERARCHY.fullmatch(message):
                continue
            file = re.sub(r"^.*?/work/[^/]+/[^/]+/", "", file)
            found.add((file, message, location))
        elif match := re.match(r"::warning ([^:]+)::(.+)", line):
            properties = dict(item.split("=", 1) for item in match[1].split(",") if "=" in item)
            file = properties.get("file", "")
            if not ignored_warning(file, match[2], retry_notices) and (file or not INFRASTRUCTURE.match(match[2])):
                found.add((file, match[2], properties.get("line", "")))
        elif match := re.match(
            r"(?:##\[warning\]|::warning(?: [^:]*)?::|\S+: WARNING:|WARNING:|warning:)\s*(.+)", line
        ):
            # actions/cache writes its own failures as annotations. Only those lose the source-free exception.
            if not ignored_warning("", match[1], retry_notices) and not (annotation and INFRASTRUCTURE.match(match[1])):
                found.add(("", match[1], ""))
    # xcbeautify emits the message alone; the compiler report gives its source file.
    compiler_messages = {message for file, message, _ in found if file}
    found = {(file, message, location) for file, message, location in found if file or message not in compiler_messages}
    return [{"file": file, "message": message} for file, message, _ in sorted(found)]


def counts(found):
    return Counter((w["file"], w["message"]) for w in found)


def records(counted):
    return [{"file": file, "message": message} for file, message in sorted(counted.elements())]


def combine(groups):
    # Debug and Release can compile the same source. Count each diagnostic's greatest occurrence count once.
    found = Counter()
    for group in groups:
        found |= counts(group)
    return records(found)


def source_warning(warning):
    return pathlib.PurePosixPath(warning["file"]).suffix in (".swift", ".c", ".h", ".m", ".mm", ".cpp")


def compare(current, previous):
    added = records(counts(current) - counts(previous))
    return {"result": "failure" if added else "success", "added": added, "added_count": len(added)}


def job_warnings(client, job, log):
    first = first_try(client, job, log)
    found = warnings(log, first)
    retry_notices = runner_retry_notices(log, first)
    if job.get("check_run_url"):
        check = job["check_run_url"].rsplit("/", 1)[1]
        annotations = client.pages(f"check-runs/{check}/annotations?per_page=100", None)
        annotated = set()
        for item in annotations:
            if item["annotation_level"] != "warning":
                continue
            message = item["message"].strip()
            file = item["path"] if item["path"] != ".github" else ""
            if ignored_warning(file, message, retry_notices) or (not file and INFRASTRUCTURE.match(message)):
                continue
            for warning in warnings(message) or [{"file": file, "message": message}]:
                annotated.add((warning["file"] or file, warning["message"], item["start_line"]))
        found = combine([found, [{"file": file, "message": message} for file, message, _ in sorted(annotated)]])
        sourced = {w["message"] for w in found if w["file"]}
        found = [w for w in found if w["file"] or w["message"] not in sourced]
    return found


def instant(value):
    return datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))


def job_summary(job, log):
    failed = []
    for step in job.get("steps", []):
        if step.get("conclusion") != "failure":
            continue
        lines = []
        output = []
        command = False
        for raw in log.splitlines():
            if not STAMP.match(raw):
                continue
            when = instant(raw.split(" ", 1)[0])
            if not instant(step["started_at"]) <= when < instant(step["completed_at"]) + datetime.timedelta(seconds=1):
                continue
            line = clean(raw)
            if line.startswith("##[group]Run "):
                command = True
            if line == "##[endgroup]":
                command = False
                continue
            if command:
                continue
            if line:
                output.append(line[:500])
            if ERROR.search(line):
                lines.append(line[:500])
        failed.append({"name": step["name"], "lines": list(dict.fromkeys(lines))[:4] or output[-4:]})
    found = warnings(log)
    return {
        "name": job["name"],
        "run_attempt": job.get("run_attempt", 1),
        "result": job["conclusion"],
        "failed_steps": failed,
        "warning_count": len(found),
        "warnings": found,
    }


def retry_details(text, required):
    reasons = dict(re.findall(r"^- `([^`]+)`: (.+)$", text, re.M))
    records = []
    for match in re.finditer(r"^\| (.+?) \| (\d+) \| (recovered|failed) \| (.+) \|$", text, re.M):
        name, attempts, outcome, first = match.groups()
        kind = "runner_error" if name in reasons else "flaky" if outcome == "recovered" else "failed"
        records.append(
            {
                "test": name,
                "attempts": int(attempts),
                "outcome": outcome,
                "kind": kind,
                "required": required,
                "first_failure": first[:500],
                "reason": reasons.get(name),
            }
        )
    return records


class GitHub:
    def __init__(self, repo):
        self.repo = repo

    def call(self, *args):
        result = subprocess.run(["gh", *args], capture_output=True)
        if result.returncode:
            raise RuntimeError(result.stderr.decode(errors="replace")[:500])
        return result.stdout

    def json(self, path):
        return json.loads(self.call("api", f"repos/{self.repo}/{path}"))

    def pages(self, path, key):
        found = []
        page = 1
        while True:
            response = self.json(f"{path}&page={page}")
            items = response[key] if key else response
            found.extend(items)
            if len(items) < 100:
                return found
            page += 1

    @cached_property
    def raw_flags(self):
        # Raw logs and ZIP bytes go to the parser, not a terminal. Older box CLIs lack this output flag.
        return ["--allow-escape-sequences"] if b"--allow-escape-sequences" in self.call("api", "--help") else []

    def raw(self, path):
        return self.call("api", *self.raw_flags, f"repos/{self.repo}/{path}")

    def log(self, job):
        return self.raw(f"actions/jobs/{job}/logs").decode(errors="replace")

    def summary(self, run):
        """The report of the newest attempt that is complete, or None if the run stores no report."""
        artifacts = self.pages(f"actions/runs/{run}/artifacts?per_page=100", "artifacts")
        # A rerun adds a second ci-summary. Neither the list order nor the artifact ID follows the attempts.
        stored = [a for a in artifacts if a["name"] == "ci-summary" and not a["expired"]]
        refused = []
        for artifact in sorted(stored, key=lambda a: instant(a["created_at"]), reverse=True):
            data = self.raw(f"actions/artifacts/{artifact['id']}/zip")
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                report = json.loads(archive.read("ci-summary.json"))
            if not report.get("errors") and "warnings" in report:
                return report
            reason = (report.get("errors") or ["no warning list"])[0]
            refused.append(f"Attempt {report.get('run_attempt', 'unknown')}: {reason}.")
        if refused:
            raise RuntimeError(f"Baseline run {run} has no complete ci-summary. {' '.join(refused)}")
        return None


def main_push(client, run):
    # A fork's pull request can use the branch name main. Its run is no baseline for this repository.
    trusted = (
        run.get("event") == "push"
        and run.get("head_branch") == "main"
        and run.get("head_repository", {}).get("full_name") == client.repo
    )
    if not trusted:
        raise RuntimeError("The warning baseline is not a push to main of this repository")
    return run


def baseline(client, workflow_id):
    query = "branch=main&event=push&status=success&per_page=1"
    runs = client.json(f"actions/workflows/{workflow_id}/runs?{query}")["workflow_runs"]
    if not runs:
        raise RuntimeError("No green main run is available for the warning baseline")
    run = main_push(client, runs[0])["id"]
    return run, baseline_warnings(client, run, workflow_id)


def unbuilt(jobs, logs):
    """True if the plan skipped the app build of a pull request, so the run has no compiler output."""
    compiling = [j for j in jobs if j["name"] in ("build", COMPILER_BASELINE)]
    return any(UNBUILT in log for log in logs) and all(j["conclusion"] == "skipped" for j in compiling)


def covered_run(client, run, workflow_id, jobs, logs):
    if any(j["conclusion"] not in ("success", "skipped") for j in jobs if SELF not in j["name"]):
        return None
    if unbuilt(jobs, logs):
        return None
    covered = None
    for log in logs:
        if match := re.search(r"The green Test run of PR head ([a-f0-9]{40}) covers", log):
            covered = match[1]
    if covered is None and any(j["name"] == "build" and j["conclusion"] == "skipped" for j in jobs):
        # Legacy Test plans write their covering SHA only to the step summary, which the logs API omits.
        metadata = client.json(f"actions/runs/{run}")
        commit = client.json(f"commits/{metadata['head_sha']}")
        if len(commit["parents"]) != 2:
            raise RuntimeError("The skipped main build has no covering merge parent")
        covered = commit["parents"][1]["sha"]
    if covered:
        runs = client.json(f"actions/workflows/{workflow_id}/runs?head_sha={covered}&status=success&per_page=1")
        if not runs["workflow_runs"]:
            raise RuntimeError("The skipped build has no readable green covering run")
        return runs["workflow_runs"][0]["id"]
    if any(j["name"] == "lab" and j["conclusion"] == "skipped" for j in jobs):
        # A version-only Lab plan carries no compiler output. Keep the preceding main run's warning baseline.
        metadata = client.json(f"actions/runs/{run}")
        runs = client.json(
            f"actions/workflows/{workflow_id}/runs?branch=main&event=push&status=success"
            f"&created=<{metadata['created_at']}&per_page=1"
        )
        if not runs["workflow_runs"]:
            raise RuntimeError("The skipped build has no readable green covering run")
        return main_push(client, runs["workflow_runs"][0])["id"]
    return None


def baseline_warnings(client, run, workflow_id, seen=None):
    seen = set() if seen is None else seen
    if run in seen:
        raise RuntimeError("Circular covered-run warning baseline")
    seen.add(run)
    if report := client.summary(run):
        stored = report["warnings"]
        if len(stored) >= report.get("warning_count", len(stored)):
            return stored
        # A stored list keeps WARNING_LIST_LIMIT entries. The logs hold the full set, covered runs included.
    jobs = client.pages(f"actions/runs/{run}/jobs?per_page=100", "jobs")
    found = []
    logs = []
    for job in jobs:
        if SELF in job["name"] or job["conclusion"] == "skipped":
            continue
        log = client.log(job["id"])
        logs.append(log)
        found.append(
            [w for w in job_warnings(client, job, log) if job["name"] != COMPILER_BASELINE or not source_warning(w)]
        )
    if covered := covered_run(client, run, workflow_id, jobs, logs):
        found.append(baseline_warnings(client, covered, workflow_id, seen))
    return combine(found)


def finished_jobs(client, run_id):
    """The jobs of the run. GitHub can list a job as running for some seconds after the next job starts."""
    for reread in range(JOB_REREADS + 1):
        if reread:
            time.sleep(JOB_WAIT_SECONDS)
        jobs = client.pages(f"actions/runs/{run_id}/jobs?per_page=100", "jobs")
        if all(job["conclusion"] is not None for job in jobs if SELF not in job["name"]):
            break
    return jobs


def collect(client, run_id):
    run = client.json(f"actions/runs/{run_id}")
    report = {
        "schema_version": 1,
        "run_id": run_id,
        "head_sha": run["head_sha"],
        "run_attempt": run["run_attempt"],
        "jobs": [],
        "screens_artifact": None,
        "walk": [],
        "errors": [],
    }
    jobs = finished_jobs(client, run_id)
    if not jobs:
        # Zero jobs would otherwise give zero warnings and a passing gate.
        report["errors"].append(f"No jobs read for run {run_id}")
    logs = []
    for job in jobs:
        if SELF in job["name"]:
            report["summary_job_name"] = job["name"]
            continue
        entry = job_summary(job, "")
        report["jobs"].append(entry)
        try:
            if job["conclusion"] is None:
                raise RuntimeError(f"Job {job['name']} is not complete")
            if job["conclusion"] == "cancelled" and job.get("steps") == [] and job.get("check_run_url"):
                check = job["check_run_url"].rsplit("/", 1)[1]
                annotations = client.pages(f"check-runs/{check}/annotations?per_page=100", None)
                if any(
                    annotation["message"].strip()
                    == "The job was not acquired by Runner of type hosted even after multiple attempts"
                    for annotation in annotations
                ):
                    # GitHub creates no log when the hosted runner never acquires the job.
                    raise RuntimeError("no Mac runner, GitHub cancelled the job")
            log = "" if job["conclusion"] == "skipped" else client.log(job["id"])
            if job["conclusion"] != "skipped" and not log.strip():
                # An empty log would otherwise count as zero warnings.
                raise RuntimeError("the log is empty")
            logs.append(log)
            entry.update(job_summary(job, log))
            if job["name"] == COMPILER_BASELINE:
                # Each configuration needs its own count before line numbers lose their identity.
                sections = re.split(
                    r"^Compiler baseline configuration: (?:Debug|Release)$",
                    "\n".join(clean(line) for line in log.splitlines()),
                    flags=re.M,
                )
                entry["warnings"] = combine([warnings(section) for section in sections])
            else:
                entry["warnings"] = job_warnings(client, job, log)
            entry["warning_count"] = len(entry["warnings"])
            # The walk prints its retry report before uploading the result bundles.
            text = "\n".join(clean(line) for line in log.splitlines())
            required = REQUIRED_WALK in text
            for record in retry_details(text, required):
                report["walk"].append({"area": job["name"], **record})
        except (subprocess.CalledProcessError, RuntimeError) as error:
            report["errors"].append(f"Cannot read job {job['name']}: {error}")
    report["unbuilt"] = unbuilt(jobs, logs)
    try:
        if covered := covered_run(client, run_id, run.get("workflow_id"), jobs, logs):
            report["covered_run_id"] = covered
            report["covered_warnings"] = baseline_warnings(client, covered, run["workflow_id"])
    except (subprocess.CalledProcessError, RuntimeError) as error:
        report["errors"].append(f"Cannot read covered compiler warnings: {error}")
    artifacts = client.pages(f"actions/runs/{run_id}/artifacts?per_page=100", "artifacts")
    for artifact in artifacts:
        if artifact["name"] == "screens" and not artifact["expired"]:
            report["screens_artifact"] = artifact["name"]
    reference = next((job for job in report["jobs"] if job["name"] == COMPILER_BASELINE), None)
    if reference and reference["result"] != "skipped":
        if reference["result"] != "success":
            report["errors"].append("The fresh compiler baseline did not pass")
        report["compiler_baseline"] = reference["warnings"]
    report["warnings"] = combine(
        [job["warnings"] for job in report["jobs"] if job["name"] != COMPILER_BASELINE]
        + [report.pop("covered_warnings", [])]
    )
    report["warning_count"] = len(report["warnings"])
    return run, report


def bounded(report):
    # The gate reads the full lists. The written report keeps a fixed prefix of each list, so a large
    # warning count cannot grow the JSON or the step summary.
    limit = WARNING_LIST_LIMIT
    shown = {
        **report,
        "jobs": [{**job, "warnings": job["warnings"][:limit]} if "warnings" in job else job for job in report["jobs"]],
        "new_warnings": {**report["new_warnings"], "added": report["new_warnings"]["added"][:limit]},
    }
    if "warnings" in report:
        shown["warnings"] = report["warnings"][:limit]
    if "compiler_baseline" in report:
        shown["compiler_baseline_count"] = len(report["compiler_baseline"])
        shown["compiler_baseline"] = report["compiler_baseline"][:limit]
    return shown


def main(path):
    client = GitHub(os.environ["GITHUB_REPOSITORY"])
    run_id = int(os.environ["GITHUB_RUN_ID"])
    report = {"run_id": run_id, "jobs": [], "errors": []}
    gate = {"result": "not_applicable", "added": [], "added_count": 0}
    try:
        run, report = collect(client, run_id)
        if os.environ["GITHUB_EVENT_NAME"] == "pull_request":
            base_id, previous = baseline(client, run["workflow_id"])
            # A pull request without an app build compiles nothing, so it needs no compiler baseline.
            if (
                run.get("path") == ".github/workflows/test.yml"
                and "compiler_baseline" not in report
                and not report.get("unbuilt")
            ):
                raise RuntimeError("The Test run has no fresh compiler baseline")
            if "compiler_baseline" in report:
                # Cached main logs cannot describe all source diagnostics. Compare fresh builds for those files.
                previous = [w for w in previous if not source_warning(w)] + [
                    w for w in report["compiler_baseline"] if source_warning(w)
                ]
            gate = {
                "baseline_run_id": base_id,
                "baseline_warning_count": len(previous),
                **compare(report["warnings"], previous),
            }
        if report["errors"]:
            gate["result"] = "failure"
    except (subprocess.CalledProcessError, RuntimeError, OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        report["errors"].append(str(error))
        gate["result"] = "failure"
    report["new_warnings"] = gate
    gate_lines = report["errors"] + [f"{w['file']}: new warning: {w['message']}" for w in gate["added"]]
    report["jobs"].append(
        {
            "name": report.pop("summary_job_name", SELF),
            "result": "failure" if gate["result"] == "failure" else "success",
            "failed_steps": [
                {"name": "Collect results and reject new warnings", "lines": [s[:500] for s in gate_lines[:4]]}
            ]
            if gate["result"] == "failure"
            else [],
            "warning_count": 0,
            "warnings": [],
        }
    )
    shown = bounded(report)
    path.write_text(json.dumps(shown, indent=2) + "\n")
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as summary:
        summary.write("### CI summary\n\n```json\n" + json.dumps(shown, indent=2) + "\n```\n")
    print(f"Warnings: {report.get('warning_count', 'unknown')}; new warnings: {gate['added_count']}")
    for error in report["errors"]:
        print(f"::error::{error}")
    for warning in gate["added"]:
        print(f"::error::{warning['file']}: new warning: {warning['message']}")
    return int(gate["result"] == "failure")


if __name__ == "__main__":
    sys.exit(main(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "ci-summary.json")))
