"""Stop xcodebuild when a walk reaches its deadline or loses its dyld cache."""

import datetime
import json
import os
import pathlib
import queue
import re
import signal
import subprocess
import sys
import threading
import time

from screen_report import (
    APP_CRASH,
    DYLD_CACHE,
    LOST_APP,
    app_frame,
    dyld_report_proof,
    failed_cases,
    missing_dyld_cache,
    recorded_results,
    test_key,
)

START = re.compile(r"Test Case '(-\[([^ ]+) (\w+)\])' started\.")
END = re.compile(r"Test Case '(-\[([^ ]+) (\w+)\])' (passed|failed|skipped) \(")
LAUNCH = re.compile(r"Standard output and standard error from de\.whnr\.klassik with process ID \d+ beginning at (.+)")


def launch_proof(text, started):
    """The launch output is cumulative. Only a launch during this test can explain its failure."""
    matches = list(LAUNCH.finditer(text))
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        try:
            launch = datetime.datetime.strptime(match[1], "%Y-%m-%d %H:%M:%S %z")
        except ValueError:
            continue
        if launch >= started and missing_dyld_cache(text[match.end() : end]):
            return text[match.start() : end].strip()
    return None


def live_proof(result, text, started, udid):
    if proof := launch_proof(text, started):
        return proof
    staging = result / "Staging"
    for path in staging.rglob("StandardOutputAndStandardError-de.whnr.klassik.txt"):
        try:
            if proof := launch_proof(path.read_text(errors="replace"), started):
                return proof
        except OSError:
            continue
    for body in crash_reports(result, started, udid):
        try:
            if proof := dyld_report_proof(body):
                return proof
        except (LookupError, TypeError, AttributeError):
            continue
    return None


def crash_reports(result, started, udid):
    """The crash reports of the app since `started`. The host can write one while XCTest still waits for it."""
    staging = result / "Staging"
    diagnostics = pathlib.Path.home() / "Library/Logs/DiagnosticReports"
    device_logs = pathlib.Path.home() / "Library/Developer/CoreSimulator/Devices" / udid / "data/Library/Logs"
    for folder in (staging, diagnostics, device_logs):
        for path in folder.rglob("*.ips" if folder == staging else "Klassik*.ips"):
            try:
                body = json.loads(path.read_text().split("\n", 1)[1])
                if folder != staging and udid not in body.get("procPath", ""):
                    continue
                # Apple writes "2026-12-28 23:55:41.1234 +0000", and Python takes no space before the zone.
                captured = datetime.datetime.fromisoformat(re.sub(r" ([+-]\d{4})$", r"\1", body["captureTime"]))
                if body.get("procName") == "Klassik" and captured >= started and body["threads"] and body["usedImages"]:
                    yield body
            except (OSError, ValueError, LookupError, TypeError, AttributeError):
                continue


def app_crashed(result, started, udid):
    """True when the app itself crashed in this test. A report that cannot be read in full counts as a crash."""
    for body in crash_reports(result, started, udid):
        try:
            if app_frame(body):
                return True
        except (LookupError, TypeError, AttributeError):
            return True
    return False


def interrupted_results(log, broken, bundle, crashed=False):
    """Use explicit XCTest completions when interruption leaves an unfinished result bundle."""
    cases = {}
    earlier_failures = set()
    active = None
    for line in log.splitlines():
        if match := START.match(line):
            active = match[1]
            if active in cases and cases[active][0] == "Failed":
                earlier_failures.add(active)
            cases[active] = ("Failed", cases.get(active, (None, []))[1])
        if active and "error:" in line:
            cases[active][1].append(line.strip())
        if match := END.match(line):
            name = match[1]
            messages = cases.get(name, (None, []))[1]
            state = "Failed" if name in earlier_failures or messages else match[4].capitalize()
            cases[name] = (state, messages)
            active = None
    # A prior crash or assertion remains a failure, even if a later launch proves the cache is missing.
    _, messages = cases[broken]
    messages = [message for message in messages if not LOST_APP.search(message)]
    cases[broken] = ("Failed", [*messages, *([APP_CRASH] if crashed else []), DYLD_CACHE])

    def key(name):
        match = re.fullmatch(r"-\[([^ ]+) (\w+)\]", name)
        return f"{match[1].rsplit('.', 1)[-1]}/{match[2]}"

    records = {key(name): (state, messages) for name, (state, messages) in cases.items()}
    # The bundle can contain a failure that xcodebuild did not print before it was interrupted.
    for name, state in recorded_results(bundle).items():
        # Xcode can mark tests it cancelled before launch as skipped. Run those on the new simulator.
        if state in ("Passed", "Expected Failure", "Failed"):
            records.setdefault(name, (state, []))
    for name, messages in failed_cases(bundle):
        name = test_key(name)
        if name == key(broken):
            messages = [message for message in messages if not LOST_APP.search(message)]
        records[name] = ("Failed", records.get(name, (None, []))[1] + messages)
    nodes = [
        {
            "nodeType": "Test Case",
            "nodeIdentifier": name,
            "result": state,
            "children": [{"nodeType": "Failure Message", "name": message} for message in messages],
        }
        for name, (state, messages) in records.items()
    ]
    return {"testNodes": [{"nodeType": "UI test bundle", "name": "KlassikUITests", "children": nodes}]}


def run(result, interrupted, udid, seconds, command):
    group_deadline = time.monotonic() + seconds
    process = subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", start_new_session=True
    )
    lines = queue.Queue()

    def read():
        for line in process.stdout:
            lines.put(line)
        lines.put(None)

    threading.Thread(target=read, daemon=True).start()
    log = []
    active, started, broken = None, None, None
    begin = 0
    crashed = False
    deadline = None
    timed_out = False
    active_since = None
    next_check = 0
    output_closed = False
    try:
        while True:
            try:
                line = lines.get(timeout=0.25)
            except queue.Empty:
                line = ""
            if line is None:
                output_closed = True
            if output_closed and process.poll() is not None:
                break
            if line:
                print(line, end="", flush=True)
                log.append(line)
                if match := START.match(line):
                    active, started = match[1], None
                    active_since = time.monotonic()
                    begin = len(log) - 1
                if active and "Start Test at " in line:
                    try:
                        started = datetime.datetime.fromisoformat(
                            line.split("Start Test at ", 1)[1].strip()
                        ).astimezone()
                    except ValueError:
                        pass
                if END.match(line):
                    active, started = None, None
                    active_since = None
            now = time.monotonic()
            if not timed_out and now >= group_deadline:
                timed_out = True
                detail = (
                    f"{active} running for {now - active_since:.1f} s" if active_since is not None else "no active test"
                )
                print(f"::error::Walk group deadline exceeded: {detail}", flush=True)
                try:
                    os.killpg(process.pid, signal.SIGINT)
                except ProcessLookupError:
                    pass
                deadline = min(deadline, now + 10) if deadline is not None else now + 10
            if active and started and not broken and not timed_out and now >= next_check:
                next_check = now + 0.5
                if proof := live_proof(result, "".join(log[begin:]), started, udid):
                    broken = active
                    # The interruption can leave no readable bundle, so the crash of this test is looked up now.
                    crashed = app_crashed(result, started, udid)
                    print(f"Walk stopped: {DYLD_CACHE} in {broken}\n{proof}", flush=True)
                    try:
                        os.killpg(process.pid, signal.SIGINT)
                    except ProcessLookupError:
                        pass
                    deadline = now + 10
            if deadline and now >= deadline:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                deadline = None
                if timed_out:
                    break
            # A process that xcodebuild left behind can hold the output open.
            if broken and not line and process.poll() is not None:
                break
        try:
            status = process.wait(timeout=10 if broken or timed_out else None)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            status = process.wait()
    finally:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
    if timed_out:
        return 124
    if broken:
        try:
            bundle = json.loads(
                subprocess.check_output(
                    ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(result)],
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                )
            )
        except (OSError, ValueError, subprocess.SubprocessError):
            bundle = {}
        interrupted.write_text(json.dumps(interrupted_results("".join(log), broken, bundle, crashed)))
        # The interruption has no XCTest completion record when xcodebuild cannot finalize the bundle.
        if not any((match := END.match(line)) and match[1] == broken for line in log):
            print(f"error: {DYLD_CACHE}\nTest Case '{broken}' failed (interrupted).", flush=True)
        return 65
    return status if status >= 0 else 128 - status


def fresh_simulator(udid):
    devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "-j"], timeout=30))
    for runtime, entries in devices["devices"].items():
        for device in entries:
            if device["udid"] == udid:
                return subprocess.check_output(
                    ["xcrun", "simctl", "create", "Klassik walk retry", device["deviceTypeIdentifier"], runtime],
                    text=True,
                    timeout=30,
                ).strip()
    raise ValueError(f"Simulator {udid} is unknown")


if __name__ == "__main__":
    if sys.argv[1] == "fresh":
        print(fresh_simulator(sys.argv[2]))
    else:
        sys.exit(
            run(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], float(sys.argv[4]), sys.argv[5:])
        )
