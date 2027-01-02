"""Reports the result of a test run and of the screenshot comparison, for the job summary.

Usage:
    python3 scripts/screen_report.py plan <event> <dispatch-input> [<pr-title> <ref> [<project.yml>]] < <message>
        Prints the UI areas of the run, the matrix of the walk job and whether the Release launch check runs, for
        GITHUB_OUTPUT. <message> is the commit message of the PR head, and <project.yml> is the file at the PR head.
    python3 scripts/screen_report.py select <requested-areas> <group-areas>
        Prints the selected areas and rejects unknown names.
    python3 scripts/screen_report.py aggregate-ui <reports-dir> <requested-areas>
        Prints the UI result. Fails if a selected group has no completed result, or passed without all its
        screenshots.
    python3 scripts/screen_report.py summary <screens-dir>
        Prints the results of scripts/screens.sh as Markdown and writes <screens-dir>/missing.txt.
    python3 scripts/screen_report.py retries <raw-log>
        Prints failed test names, attempt counts, outcomes, and first failures before log formatting.
    python3 scripts/screen_report.py retry-plan <tests.json> [<attachments>]
        Reads `xcresulttool get test-results tests`. Prints the failed tests that the simulator or runner failed, one
        Target/Class/method per line, or ALL when the bundle holds no test. Prints nothing when nothing may be retried.
        Any error exits 2. <attachments> is the `xcresulttool export attachments` folder of the bundle: a crash report
        there can name a crash a runner error.
    python3 scripts/screen_report.py assertion-failures <tests.json> [<attachments>]
        Prints the failed tests that are not an infrastructure failure. Any error exits 2, so a caller fails closed.
    python3 scripts/screen_report.py runner-errors <tests.json> [<attachments>]
        Prints a Markdown line with the reason for each failed test that only a runner error in its crash report failed.
    python3 scripts/screen_report.py launch-failure <expected.txt> <tests.json>
        Prints "yes" when the simulator could not launch the UI test runner, so no expected test ran. Else nothing.
    python3 scripts/screen_report.py expected-tests <enumeration.json>
        Prints the test identifiers of `xcodebuild -enumerate-tests` output.
    python3 scripts/screen_report.py retry-selection <expected.txt> <target> <tests.json> <plan.txt>
        Prints the enumerated identifiers of the failed tests eligible for retry and the tests without a result.
    python3 scripts/screen_report.py unfinished <expected.txt> <tests.json>...
        Prints the expected tests with no passed result. A later bundle replaces an earlier one. Exits 2 on any error.
    python3 scripts/screen_report.py console <console-file>...
        Prints, for each console of a test process, the count of lines that point to a crash or a runtime warning.
    python3 scripts/screen_report.py warnings <build-log>...
        Prints the number of distinct compiler warnings in xcodebuild logs as Markdown, and a ::notice:: line. It never
        fails on a count: the number reports, it does not gate. A missing log is reported, not an error.
    python3 scripts/screen_report.py diff <screens-dir> <diff-dir> [<baseline-dir>]
        Prints the counts of scripts/screen_diff.py as Markdown.
"""

import json
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
WALK = ROOT / "KlassikUITests" / "ScreensTests.swift"


# A snap in a shared helper belongs to the test that requests it.
SHARED_SNAPS = {
    "01-connect": ("places", "testLibrary"),
    "02o-tabs-after-enter": ("places", "testTabsStayAfterTheSearchKeyboard"),
    "02p-tabs-after-recent": ("places", "testTabsStayAfterTheSearchKeyboard"),
    "02q-tabs-after-recent-playing": ("places", "testTabsStayAfterTheSearchKeyboardWhilePlaying"),
}


def expected(source, ui, tests=None):
    """The screenshots that a walk of the areas in `ui` takes, from the snap calls of each area class.
    `tests` holds the -only-testing entries of a shard (see group_tests), or None for whole classes."""
    if ui in ("", "false"):
        return []
    areas = None if ui in ("true", "all") else {a.strip().lower() for a in ui.split(",") if a.strip()}
    names, area, name, method = [], None, None, None
    for line in source.splitlines():
        if match := re.match(r"\s*(?:final )?class (\w+)", line):
            name = match.group(1)
            area = name[: -len("Screens")].lower() if name.endswith("Screens") else None
            method = None
        elif match := re.match(r"    (?:private )?func (\w+)\(", line):
            method = match.group(1)
        else:
            for shot in re.findall(r'\bsnap\(app, "([\w-]+)"\)', line):
                owner, shot_method = SHARED_SNAPS.get(shot, (area, method))
                if not owner or (areas is not None and owner not in areas):
                    continue
                shot_class = area_class(owner)
                entries = {shot_class, f"{shot_class}/{shot_method}"}
                if tests is None or entries & set(tests):
                    names.append(shot)
    return sorted(set(names))


def read_results(text):
    """The last value of each key in results.txt."""
    return dict(line.split("=", 1) for line in text.splitlines() if "=" in line)


UI_GROUPS = {
    "playback-queue": "playback",
    "playback-overlay": "playback",
    "playback-controls": "playback",
    "places-search": "places,browse",
    "browse-pages": "places,browse",
    "settings-timeline": "settings,timeline",
    "onboarding-language": "language,onboarding,places,browse,timeline",
}


# Shards share a class by measured duration, because method counts hide the longer navigation tests.
# A group that lists no methods for an area runs the methods that no other group lists, so a new or renamed test
# always runs. scripts/test_screens.py refuses a listed method that ScreensTests.swift does not have.
SHARDS = {
    "playback-queue": {
        "playback": {
            "testEditAndDeleteListeningNote",
            "testFavouriteRecordingOrderIgnoresDrag",
            "testMovementNumbersOfALongWork",
            "testMovementNumbersOfAShortWork",
            "testQueue",
            "testRecording",
            "testTagsAtALargeTextInTheDark",
            "testTagsFoldTheTracks",
            "testTagsOfASingleTrackAreOpen",
            "testSeekPopupAtTimelineEdgesAndMiddle",
            "testWorkPlayUsesTheContentInsetsOnEitherSide",
            "testNextEndsAtTheLastMovement",
            "testNotesFileDialogs",
        }
    },
    "playback-overlay": {
        "playback": {
            "testAlbumWorkHasOneDisclosureOnThePageAndOverlay",
            "testDownload",
            "testOfflineQueueStopLine",
            "testOverlayLeavesThroughChronology",
            "testOverlayLeavesThroughLibraryAndSearch",
            "testOverlayLinkUsesTheUnderlyingStack",
            "testOverlayOnTheLeft",
            "testOverlayOpensAndSlidesDown",
            "testPageMenus",
            "testPlayerFollowsAfterQuietSpell",
            "testPlayOnTheWorkPage",
            "testPlayWholeAlbumOnTheRecordingPage",
            "testPlayingRowNamesLinkFromTheOverlay",
            "testSlowConnectionLine",
            "testStopClosesThePlayer",
        }
    },
    "browse-pages": {
        "places": {
            "testEveryRowTitleOpensItsPageAndBackKeepsTheRow",
            "testForwardAfterASwipeAndAJumpOpensFreshPages",
            "testForwardOpensThePageThatBackLeft",
            "testLibraryEditReachesTheLastRow",
            "testLibraryStripsAtAccessibilitySizes",
            "testLinkListSettingsAtTheLargestText",
            "testLinkTilesReopenTheStandardPages",
        }
    },
    "places-search": {
        "browse": {
            "testRecentSearches",
            "testSearch",
            "testSearchFilterChipBreaksAtLargeText",
            "testSearchFilters",
            "testSearchFiltersByFavouritesAndNeverHeard",
            "testSearchRolesScope",
            "testSearchRowActions",
            "testSearchSections",
            "testSearchSheetDimming",
        }
    },
    "onboarding-language": {
        "browse": {
            "testChronology",
            "testSwipeDownClosesTheChronologyWorks",
        },
        "places": {
            "testPerformerListPage",
            "testRecordingListPage",
            "testTipsAtTheLargestTextInTheDark",
            "testTipsOfTheMusic",
            "testTipsOfThePages",
        },
        "timeline": {
            "testBackSwipeHalfWay",
            "testTimelineEntry",
        },
    },
}


def area_class(area):
    return area[:1].upper() + area[1:] + "Screens"


def class_methods(source, name):
    body = re.search(rf"class {name}:.*?(?=\n(?:final )?class |\Z)", source, re.DOTALL)
    return set(re.findall(r"func (test\w+)\(", body.group())) if body else set()


def group_tests(group, request="all", source=None):
    """The -only-testing entries of `group` for the requested areas: a whole class, or Class/method where groups
    share the class."""
    selected = selected_areas(request, UI_GROUPS[group], group)
    if selected == "false":
        return []
    source = WALK.read_text() if source is None else source
    entries = []
    for area in selected.split(","):
        name = area_class(area)
        shards = [areas[area] for areas in SHARDS.values() if area in areas]
        if not shards:
            entries.append(name)
            continue
        methods = class_methods(source, name)
        own = SHARDS.get(group, {}).get(area)
        wanted = methods & own if own is not None else methods - set().union(*shards)
        entries += [f"{name}/{method}" for method in sorted(wanted)]
    return entries


def selected_areas(request, available, group=None):
    request = request.replace(" ", "").lower() or "all"
    known = {area for areas in UI_GROUPS.values() for area in areas.split(",")}
    if request in ("all", "true"):
        return available
    if request == "false":
        return "false"
    requested = set(request.split(","))
    if unknown := requested - known - set(UI_GROUPS):
        raise ValueError("Unknown UI areas: " + ", ".join(sorted(unknown)))
    for name in requested & set(UI_GROUPS):
        if group is None or group == name:
            requested = requested | set(UI_GROUPS[name].split(","))
    return ",".join(area for area in available.split(",") if area in requested) or "false"


UI_REQUEST = re.compile(r"^\s*\[ui:([^\]]*)\]\s*$", re.IGNORECASE | re.MULTILINE)


def requested_areas(message):
    """The union of the "[ui: <areas>]" lines in the commit message of the PR head, or "false".
    Earlier commits do not count, so only the push that asks for the walk runs it."""
    known = list(dict.fromkeys(area for areas in UI_GROUPS.values() for area in areas.split(",")))
    known += list(UI_GROUPS)
    wanted, everything = set(), False
    for match in UI_REQUEST.finditer(message):
        request = match.group(1).replace(" ", "").lower()
        if request in ("", "false"):
            continue
        if request not in ("all", "true"):
            areas = set(request.split(","))
            if unknown := areas - set(known):
                print(
                    "::warning::Ignoring unknown UI areas: "
                    + ", ".join(sorted(unknown))
                    + ". Valid UI areas: "
                    + ", ".join(known)
                    + ". UI_GROUPS: "
                    + ", ".join(UI_GROUPS),
                    file=sys.stderr,
                )
            wanted |= areas & set(known)
        else:
            wanted |= set(known)
        if request in ("all", "true"):
            everything = True
    if everything:
        return "all"
    return ",".join(area for area in known if area in wanted) or "false"


RELEASE_TITLE = re.compile(r"^(?:\[[^]]+\] )?Release Klassik (\S*)")
PATCH_VERSION = re.compile(r"[0-9]+\.[0-9]+\.0*[1-9][0-9]*")
PROJECT_VERSION = re.compile(r"^ *MARKETING_VERSION:(.*)$", re.MULTILINE)


def project_version(project):
    """The one MARKETING_VERSION in the text of project.yml, or None if it is not exactly one quoted value."""
    values = {value.strip() for value in PROJECT_VERSION.findall(project)}
    if len(values) != 1 or not re.fullmatch(r'"[^"]+"', value := values.pop()):
        return None
    return value[1:-1]


def release_walk(title, project=""):
    """ "all" if a pull request with `title` walks every group: a feature release. "patch" if it walks only the
    areas that its head commit requests. None if it is no release.

    A patch release has the version x.y.z (z > 0) in its title and as MARKETING_VERSION in `project`, the
    project.yml of the PR head. Every other release title walks everything, because the title alone does
    not prove what the release builds.
    """
    match = RELEASE_TITLE.match(title)
    if not match:
        return None
    version = match.group(1)
    if not PATCH_VERSION.fullmatch(version):
        return "all"
    if (built := project_version(project)) != version:
        print(
            f"::warning::Release title version {version} is not MARKETING_VERSION {built} of project.yml. "
            "Walking everything.",
            file=sys.stderr,
        )
        return "all"
    return "patch"


def release_launch(event, title=""):
    """The Release launch check runs on nightly and manual runs and on a pull request that is a release. A push to
    main does not run it: the release PR head run proves it for the TestFlight gate (scripts/green_test_gate.py)."""
    if event == "pull_request":
        return RELEASE_TITLE.match(title) is not None
    return event in ("schedule", "workflow_dispatch")


def plan(event, dispatch_input, message, title="", ref="refs/heads/main", project=""):
    """Feature release requests and nightly runs walk everything. Main pushes run no walk.
    `message` is the commit message of the PR head, and `project` is the text of project.yml at the PR head."""
    asked = "false"
    if event == "pull_request":
        ui = asked = requested_areas(message)
        release = release_walk(title, project)
        if release == "all":
            ui = asked = "all"
        elif release == "patch" and ui == "false":
            print("::warning::Patch release requests no walk areas. Add a [ui: <areas>] line.", file=sys.stderr)
    elif event == "workflow_dispatch":
        ui = dispatch_input.replace(" ", "").lower() or "all"
        selected_areas(ui, "")
    elif event == "push" and ref == "refs/heads/main":
        ui = "false"
    else:
        ui = "all"
    include = []
    for group, areas in UI_GROUPS.items():
        if tests := group_tests(group, ui):
            # A group blocks the run when the PR asked for one of its areas: the head commit, or a release title that
            # walks everything. A walk that the nightly run or a manual run starts reports only.
            required = selected_areas(asked, areas, group) != "false"
            include.append(
                {"group": group, "areas": areas, "tests": ",".join(tests), "required": "true" if required else "false"}
            )
    return ui, {"include": include}


def unexplained_gaps(reports, request, source):
    """The screenshots that each passed group did not take, by group.

    A failed group explains its own gaps: the summary lists them, and UI_TESTS_REQUIRED decides if they block.
    A passed group has no such explanation, for example when the export of its attachments failed.
    """
    gaps = {}
    for group, areas in UI_GROUPS.items():
        selected = selected_areas(request, areas, group)
        if selected == "false":
            continue
        report = reports / f"walk-{group}"
        path = report / "results.txt"
        if not path.exists() or read_results(path.read_text()).get("ui") != "passed":
            continue
        captured = {p.stem for p in report.glob("*.png")}
        if missing := sorted(set(expected(source, selected, group_tests(group, request, source))) - captured):
            gaps[group] = missing
    return gaps


def aggregate_ui(reports, request, source=None):
    source = WALK.read_text() if source is None else source
    states = []
    for group, areas in UI_GROUPS.items():
        if selected_areas(request, areas, group) == "false":
            continue
        path = reports / f"walk-{group}" / "results.txt"
        results = read_results(path.read_text()) if path.exists() else {}
        state = results.get("ui")
        if results.get("build") != "passed" or state not in ("passed", "failed"):
            return "incomplete"
        states.append(state)
    if unexplained_gaps(reports, request, source):
        return "incomplete"
    return "failed" if "failed" in states else "passed" if states else "not run"


def ui_result(results):
    """The UI line of the summary. A tolerated failure must read as a failure."""
    state = results.get("ui", "not run")
    if state == "incomplete":
        return "**FAILED** (incomplete UI results)"
    if state != "failed":
        return state
    if results.get("ui_required") == "true":
        return "**FAILED** (blocks the run: `UI_TESTS_REQUIRED=true`)"
    return "**FAILED, tolerated** (`UI_TESTS_REQUIRED` is not `true`)"


# A message that proves the simulator or the test runner failed, not the code under test. A crash of the app under
# test is a real fault: it must not match, or a crash that does not repeat passes on the retry.
INFRASTRUCTURE = re.compile(
    r"Early unexpected exit|never finished bootstrapping|lost connection"
    r"|connection (?:was )?(?:interrupted|invalid)"
    r"|failed to (?:launch|boot|terminate|connect)|unable to (?:boot|launch|connect)"
    r"|test runner (?:hung|failed|exited|crashed)"
    r"|Application '[^']+' does not have a process ID"
    r"|CoreSimulator|simulator (?:device )?(?:failed|crashed|disconnected)|Mach error"
    r"|(?:testmanagerd|XCTRunner) .*crashed"
    r"|Simulator audio service deadlock|Simulator missing dyld cache",
    re.IGNORECASE,
)

# The name of a crash that the simulator audio service causes. AudioToolbox aborts the app when the audio service
# gives no answer to an RPC: the frame that calls abort is AudioToolbox's report of the RPC timeout, below the audio
# call of the app. The app holds no part of the deadlock, so only the crash report can tell it from a fault of the app.
AUDIO_DEADLOCK = "Simulator audio service deadlock"
DYLD_CACHE = "Simulator missing dyld cache"
APP_CRASH = "Crash: app crash without runner-error proof"
# These are consequences of a failed launch, and only the independent dyld proof can explain them.
LOST_APP = re.compile(
    r"^(?:<unknown>:0: error: (?:-\[[^]]+\] : )?)?"
    r"(?:Failed to (?:resolve query: Application|application) de\.whnr\.klassik is not running"
    r"|Application de\.whnr\.klassik is not running|Application 'de\.whnr\.klassik' does not have a process ID)$"
)


# Failures that count as a runner error, not a failed test: the simulator or runner broke, and no check inside the app
# failed. Each has a reason for the report. Every pattern here must also match INFRASTRUCTURE,
# so the failed test is retried. A failed check in the app never belongs here.
RUNNER_ERRORS = (
    (re.compile(re.escape(DYLD_CACHE)), "dyld could not load a system library because the simulator cache was missing"),
    (re.compile(r"Failed to terminate \S+", re.IGNORECASE), "the simulator could not terminate the app"),
    (
        re.compile(r"Application '[^']+' does not have a process ID", re.IGNORECASE),
        "the runner lost the app process, on a starved simulator",
    ),
    (
        re.compile(re.escape(AUDIO_DEADLOCK)),
        "the simulator audio service gave no answer to an RPC, so AudioToolbox aborted the app",
    ),
)


# FrontBoard must identify the missing host app. A generic app launch failure can be a fault of the app.
LAUNCH_FAILURE = re.compile(
    r"Simulator device failed to launch \S+\.xctrunner\b"
    r"|Simulator device failed to launch de\.whnr\.klassik\. .*?"
    r'NotFound \("Application "de\.whnr\.klassik" is unknown to FrontBoard"\)'
)


def crash_causes(raw):
    """Class/method to a cause for each test with a named runner error or app crash in its .ips reports."""
    causes = {}
    try:
        manifest = json.loads((pathlib.Path(raw) / "manifest.json").read_text())
    except (OSError, ValueError):
        return causes
    for test in manifest:
        reports = []
        for attachment in test.get("attachments", []):
            name = attachment.get("exportedFileName", "")
            if not name.endswith(".ips"):
                continue
            try:
                report = pathlib.Path(raw, name).read_text()
                cause = dyld_crash(report) or audio_deadlock(report)
                if not cause and app_frame(json.loads(report.split("\n", 1)[1])):
                    cause = APP_CRASH
            except (OSError, ValueError, LookupError, TypeError, AttributeError):
                cause = None
            reports.append(cause)
        # A second crash without the named proof is a fault of the app.
        key = test_key(test.get("testIdentifier", ""))
        if APP_CRASH in reports or (DYLD_CACHE in reports and not all(reports)):
            causes[key] = APP_CRASH
        elif reports and all(reports):
            causes[key] = reports[0]
    return causes


def missing_dyld_cache(output):
    """Require the missing system library and the cache diagnostic for that same path."""
    for match in re.finditer(r"Library not loaded: (/System/Library/[^\s]+|/usr/lib/[^\s]+)", output):
        path = match[1]
        if re.search(rf"{re.escape(path)}['\"]? \(no such file, no dyld cache\)", output[match.end() :]):
            return True
    return False


def dyld_crash(report):
    body = json.loads(report.split("\n", 1)[1])
    return DYLD_CACHE if dyld_report_proof(body) else None


def dyld_report_proof(body):
    termination = body.get("termination", {})
    proof = "\n".join(termination.get("details", []) + termination.get("reasons", []))
    if termination.get("namespace") == "DYLD" and missing_dyld_cache(proof) and not app_frame(body):
        return proof
    return None


def app_frame(body):
    images = body["usedImages"]
    return any(
        images[frame["imageIndex"]].get("name", "").startswith("Klassik")
        for thread in body["threads"]
        for frame in thread["frames"]
    )


def audio_deadlock(report):
    """The runner-error message when the crashed thread of an .ips report aborted from AudioToolbox's RPC timeout
    report, else None. An .ips report is a JSON header line, then the JSON report."""
    body = json.loads(report.split("\n", 1)[1])
    images = body["usedImages"]
    thread = next((thread for thread in body["threads"] if thread.get("triggered")), None)
    if thread is None:
        return None
    frames = [(images[frame["imageIndex"]].get("name", ""), frame.get("symbol", "")) for frame in thread["frames"]]
    aborted = next((index for index, (_, symbol) in enumerate(frames) if symbol == "abort"), None)
    if aborted is None or aborted + 1 >= len(frames):
        return None
    image, caller = frames[aborted + 1]
    if not (image.startswith("AudioToolbox") and caller.startswith("_ReportRPCTimeout")):
        return None
    call = next(
        (symbol for _, symbol in frames[aborted + 1 :] if not symbol.startswith(("_ReportRPC", "_CheckRPC"))),
        "an audio RPC",
    )
    return f"{AUDIO_DEADLOCK}: {call} got no answer, so AudioToolbox aborted the app"


def runner_error_reason(messages):
    """The named reason when every message is a known runner error, else None. One other failure message, such as an
    assertion before the teardown error, makes the attempt a failed test."""
    reasons = []
    for message in messages:
        found = next((reason for pattern, reason in RUNNER_ERRORS if pattern.search(message)), None)
        if not found:
            return None
        reasons.append(found)
    return reasons[0] if reasons else None


def failed_cases(tests, causes=None):
    """The failed test cases of `xcresulttool get test-results tests` JSON: (identifier, messages) pairs, where the
    identifier is Target/Class/method for -only-testing. `causes` from crash_causes replaces the crash message of a
    test whose crash report names a runner error."""
    causes = causes or {}
    found = []

    def walk(node, bundle):
        kind = node.get("nodeType", "")
        if kind in ("Unit test bundle", "UI test bundle"):
            bundle = node.get("name", "")
        if kind == "Test Case":
            if node.get("result") == "Failed":
                name = node.get("nodeIdentifier") or node.get("name", "")
                # XCTest methods are named test*; xcodebuild accepts them without the parentheses.
                if name.endswith("()") and name.rsplit("/", 1)[-1].startswith("test"):
                    name = name[:-2]
                messages = []

                def collect(child):
                    if child.get("nodeType") == "Failure Message":
                        messages.append(child.get("name", ""))
                    for grandchild in child.get("children", []):
                        collect(grandchild)

                collect(node)
                cause = causes.get(test_key(name))
                # A check failure next to the crash is a failed test, so the cause replaces only a lone crash.
                if cause == APP_CRASH:
                    messages.append(cause)
                elif cause and messages and all(message.startswith("Crash: ") for message in messages):
                    messages = [cause]
                elif (
                    cause == DYLD_CACHE
                    and messages
                    and all(
                        message == DYLD_CACHE or message.startswith("Crash: ") or LOST_APP.search(message)
                        for message in messages
                    )
                ):
                    messages = [cause]
                found.append((f"{bundle}/{name}" if bundle else name, messages))
            return
        for child in node.get("children", []):
            walk(child, bundle)

    for node in tests.get("testNodes", []):
        walk(node, "")
    return found


def has_cases(tests):
    def count(node):
        return (node.get("nodeType") == "Test Case") + sum(count(c) for c in node.get("children", []))

    return any(count(node) for node in tests.get("testNodes", []))


def infrastructure_failure(messages):
    """Only a message that names the simulator or runner earns a retry. A failure without a message does not."""
    # A crash or failed check alongside dyld proof remains a failed test.
    if any(message.startswith("Crash: ") for message in messages):
        return False
    if any(DYLD_CACHE in message for message in messages):
        return runner_error_reason(messages) is not None
    return bool(messages) and all(INFRASTRUCTURE.search(message) for message in messages)


def retry_plan(tests, causes=None):
    """The tests to run once more, or None when no failed test may be retried. ["ALL"] if the bundle holds no test."""
    if not has_cases(tests):
        return ["ALL"]
    return [name for name, messages in failed_cases(tests, causes) if infrastructure_failure(messages)] or None


def assertion_failures(tests, causes=None):
    return [name for name, messages in failed_cases(tests, causes) if not infrastructure_failure(messages)]


def runner_errors(tests, causes):
    """A Markdown line with the reason for each failed test whose crash report names a runner error, when no other
    failure message accompanies it. The log report names every other runner error."""
    found = [(name, runner_error_reason(messages)) for name, messages in failed_cases(tests, causes)]
    return [f"- `{name}`: {reason}" for name, reason in found if reason and test_key(name) in causes]


def dyld_failures(tests, causes):
    return {
        test_key(name)
        for name, messages in failed_cases(tests, causes)
        if DYLD_CACHE in messages and runner_error_reason(messages)
    }


def launch_failure(expected, tests):
    """True when the simulator could not launch the test runner or host, and no expected test has a result."""
    failures = [messages for _, messages in failed_cases(tests)]
    launches = [
        infrastructure_failure(messages) and any(LAUNCH_FAILURE.search(message) for message in messages)
        for messages in failures
    ]
    return (
        bool(launches) and all(launches) and not recorded_results(tests).keys() & {test_key(name) for name in expected}
    )


def test_key(identifier):
    """Compare enumeration and bundle identifiers without the test target or empty parentheses."""
    target, _, name = identifier.partition("/")
    if target in ("KlassikTests", "KlassikUITests"):
        identifier = name
    return identifier.removesuffix("()")


def enumerated_tests(enumeration):
    """The leaf test identifiers of `xcodebuild -enumerate-tests -test-enumeration-format json` output."""
    found = []

    def walk(node, enabled):
        if isinstance(node, dict):
            children = node.get("children") or []
            if enabled and isinstance(node.get("identifier"), str) and not children:
                found.append(node["identifier"])
            for key, child in node.items():
                walk(child, enabled or key == "enabledTests")
        elif isinstance(node, list):
            for child in node:
                walk(child, enabled)

    walk(enumeration, False)
    return sorted(set(found))


def recorded_results(tests):
    """Class/method to result for every test case of a result bundle."""
    found = {}

    def walk(node):
        if node.get("nodeType") == "Test Case":
            found[test_key(node.get("nodeIdentifier") or node.get("name", ""))] = node.get("result", "")
        for child in node.get("children", []):
            walk(child)

    for node in tests.get("testNodes", []):
        walk(node)
    return found


def retry_selection(expected, target, tests, failed):
    """Use enumeration identifiers for failed and unrun tests, excluding synthetic failure records."""
    recorded = recorded_results(tests)
    retry = {test_key(name) for name in failed}
    return [
        name if name.startswith(f"{target}/") else f"{target}/{name}"
        for name in expected
        if test_key(name) in retry or test_key(name) not in recorded
    ]


# Results that need no further run. Failed and anything unknown do not count.
FINISHED = {"Passed", "Skipped", "Expected Failure"}


def unfinished_tests(expected, bundles):
    """Expected tests without a passed result once the bundles are laid over each other, the last bundle winning."""
    results = {}
    for tests in bundles:
        results.update(recorded_results(tests))
    return [name for name in expected if results.get(test_key(name)) not in FINISHED]


def retry_report(log, run_attempt=1, dyld_cases=None):
    """Read completion records before xcbeautify hides failed attempts. A manual job rerun (run_attempt above 1)
    counts as a retry, so the report says so. scripts/ci_summary.py reads the attempt number and decides if the job
    ran a step before."""
    attempts, issues = {}, {}
    active = None
    for number, line in enumerate(log.splitlines(), 1):
        if match := re.match(r"Test Case '(.+)' started\.", line):
            active = match[1]
        if "error:" in line and active:
            issues.setdefault(active, []).append(line.strip())
        if match := re.search(r"[✘] Test (.+?) recorded an issue (.+)", line):
            issues.setdefault(match[1], []).append(match[2])
        match = re.match(r"Test Case '(.+)' (passed|failed) \(", line)
        if not match:
            match = re.search(r"[✔✘] Test (.+?)(?: with \d+ test cases)? (passed|failed) after ", line)
        if match:
            name, state = match.groups()
            attempts.setdefault(name, []).append((state, number, issues.pop(name, []), line.strip()))
            if name == active:
                active = None
    lines = ["### Failed-test attempts", ""]
    if run_attempt > 1:
        lines += [
            f"**Manual rerun: run attempt {run_attempt}.** A manual rerun counts as a retry, "
            "unless no earlier attempt of the job ran a step.",
            "",
        ]
    deadline_failure = next(
        (
            line.removeprefix("::error::")
            for line in log.splitlines()
            if line.startswith("::error::Walk group deadline exceeded:")
        ),
        None,
    )
    failed = {name: runs for name, runs in attempts.items() if any(run[0] == "failed" for run in runs)}
    if not attempts and not deadline_failure:
        return "\n".join(lines + ["No completed test attempts recorded. Inspect the raw log and result bundle.", ""])
    if not failed and not deadline_failure:
        return "\n".join(lines + ["No failed test attempts recorded.", ""])
    lines += ["| Test | Attempts | Outcome | First failure |", "|---|---|---|---|"]
    if deadline_failure:
        walk_attempts = 2 if "Walk attempt 2" in log.splitlines() else 1
        lines.append(f"| Walk group deadline exceeded | {walk_attempts} | failed | {deadline_failure} |")
    for name, runs in failed.items():
        first = next(run for run in runs if run[0] == "failed")
        detail = "; ".join(first[2]) or first[3]
        outcome = "recovered" if runs[-1][0] == "passed" else "failed"
        cells = [name, str(len(runs)), outcome, f"line {first[1]}: {detail}"]
        lines.append("| " + " | ".join(cell.replace("|", "\\|") for cell in cells) + " |")
    recovered = {name: runs for name, runs in failed.items() if runs[-1][0] == "passed"}
    reasons = {}
    for name, runs in recovered.items():
        messages = next(run for run in runs if run[0] == "failed")[2]
        reason = runner_error_reason(messages)
        match = re.fullmatch(r"-\[([^ ]+) (\w+)\]", name)
        if match and dyld_cases:
            key = f"{match[1].rsplit('.', 1)[-1]}/{match[2]}"
            if key in dyld_cases and all(LOST_APP.search(message) or DYLD_CACHE in message for message in messages):
                reason = runner_error_reason([DYLD_CACHE])
        if reason:
            reasons[name] = reason
    flaky = [name for name in recovered if name not in reasons]
    if reasons:
        lines += [
            "",
            "**Runner error, retried** (not a failed test; the retry passed). A reviewer does not block on these:",
        ]
        lines += [f"- `{name}`: {reason}" for name, reason in reasons.items()]
    if flaky:
        lines += [
            "",
            "**Flaky** (failed once, passed on the retry after a simulator or runner failure). File a bead for each:",
        ]
        lines += [f"- `{name}`" for name in flaky]
    return "\n".join(lines) + "\n"


CONSOLE_SIGNS = re.compile(r"Fatal error|Thread|assert|runtime:")


def console_report(files):
    """One line for each console file: how many lines hold a sign of a crash or a runtime warning."""
    lines = ["### Test console", ""]
    files = [path for path in files if pathlib.Path(path).is_file()]
    for path in files:
        text = pathlib.Path(path).read_text(errors="replace")
        count = sum(1 for line in text.splitlines() if CONSOLE_SIGNS.search(line))
        lines.append(
            f"- `{pathlib.Path(path).name}`: {count} lines with `Fatal error`, `Thread`, `assert` or `runtime:`"
        )
    if not files:
        lines.append("No console file was exported.")
    return "\n".join(lines) + "\n"


# xcodebuild prints each warning in the build output and again in its summary, so the lines are counted once each.
COMPILER_WARNING = re.compile(r"^(?:/\S.*?|\S+\.\w+):\d+(?::\d+)?: warning: .+", re.MULTILINE)


def warning_report(files):
    """The number of distinct compiler warnings in the build logs. It reports and never gates."""
    found, missing = set(), []
    for path in files:
        if not pathlib.Path(path).is_file():
            missing.append(pathlib.Path(path).name)
            continue
        found.update(m.group(0) for m in COMPILER_WARNING.finditer(pathlib.Path(path).read_text(errors="replace")))
    lines = ["### Build warnings", "", f"{len(found)} compiler warnings."]
    if missing:
        lines.append(f"No build log: {', '.join(missing)}. The count is incomplete.")
    lines += ["", *(f"- `{w}`" for w in sorted(found)[:20])]
    if len(found) > 20:
        lines.append(f"- and {len(found) - 20} more in the log")
    return "\n".join(lines) + "\n", len(found)


def summary(results, captured, wanted, artifacts_url=""):
    missing = sorted(set(wanted) - set(captured))
    lines = [
        "## Test results",
        "",
        "| Check | Result |",
        "|---|---|",
        f"| Build | {results.get('build', 'not run')} |",
        f"| Unit tests | {results.get('unit', 'not run')} |",
        f"| UI tests | {ui_result(results)} |",
        f"| UI tests required | {'yes' if results.get('ui_required') == 'true' else 'no'} |",
        f"| UI areas | {results.get('ui_areas', 'false')} |",
        f"| Screenshots captured | {len(set(captured) & set(wanted))} of {len(wanted)} |",
        f"| Screenshots missing | {', '.join(missing) or 'none'} |",
    ]
    if wanted and not captured:
        lines += ["", "No screenshot exists, so the comparison does not run."]
    if artifacts_url:
        lines += ["", f"[Artifacts]({artifacts_url}): `screens`, and `screens-diff` after a comparison."]
    return "\n".join(lines) + "\n", missing


def diff_summary(report, missing, sources):
    """The counts of one comparison. `report` is diff.json, or None when the comparison did not run."""
    if report is None:
        return "## Screenshot comparison\n\nSkipped: the comparison wrote no report.\n"
    bands = [r["band"] for r in report.values()]
    changed = bands.count("large") + bands.count("small")
    used = sorted(set(sources.values()))
    lines = [
        "## Screenshot comparison",
        "",
        f"Baseline: {'; '.join(used) if used else 'none found, so every screen is new'}.",
        "",
        "| Added | Changed | Unchanged | Missing |",
        "|---|---|---|---|",
        f"| {bands.count('new')} | {changed} ({bands.count('large')} large) | {bands.count('same')} | {len(missing)} |",
    ]
    if missing:
        lines += ["", "Missing in this run: " + ", ".join(missing) + "."]
    return "\n".join(lines) + "\n"


def read_lines(path):
    return path.read_text().split() if path.exists() else []


def main(args):
    command = args[0]
    if command == "retries":
        attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "1")
        dyld_cases = set()
        if len(args) > 2 and pathlib.Path(args[2]).is_file():
            try:
                dyld_cases = dyld_failures(json.loads(pathlib.Path(args[2]).read_text()), crash_causes(args[3]))
            except (OSError, ValueError):
                pass
        print(retry_report(pathlib.Path(args[1]).read_text(), int(attempt) if attempt.isdigit() else 1, dyld_cases))
        return
    if command in (
        "retry-plan",
        "assertion-failures",
        "runner-errors",
        "dyld-failures",
        "launch-failure",
        "expected-tests",
        "retry-selection",
        "unfinished",
    ):
        # Exit 0 whatever the answer, and 2 on any error: a traceback exits 1, which a caller could read as "none".
        try:

            def read(path):
                return json.loads(pathlib.Path(path).read_text() or "{}")

            def lines(path):
                return pathlib.Path(path).read_text().splitlines()

            def causes():
                return crash_causes(args[2]) if len(args) > 2 else {}

            if command == "retry-plan":
                found = retry_plan(read(args[1]), causes()) or []
            elif command == "assertion-failures":
                found = assertion_failures(read(args[1]), causes())
            elif command == "runner-errors":
                found = runner_errors(read(args[1]), causes())
            elif command == "dyld-failures":
                found = dyld_failures(read(args[1]), causes())
            elif command == "launch-failure":
                found = ["yes"] if launch_failure(lines(args[1]), read(args[2])) else []
            elif command == "expected-tests":
                found = enumerated_tests(read(args[1]))
                if not found:
                    raise ValueError("the enumeration holds no test")
            elif command == "retry-selection":
                found = retry_selection(lines(args[1]), args[2], read(args[3]), lines(args[4]))
            else:
                found = unfinished_tests(lines(args[1]), [read(path) for path in args[2:]])
        except Exception as error:
            print(f"{command}: {error}", file=sys.stderr)
            sys.exit(2)
        if found:
            print("\n".join(found))
        return
    if command == "console":
        print(console_report(args[1:]))
        return
    if command == "warnings":
        text, count = warning_report(args[1:])
        print(f"::notice::Build warnings: {count}")
        print(text)
        return
    if command == "plan":
        project = pathlib.Path(args[5]).read_text() if len(args) > 5 else ""
        ui, matrix = plan(args[1], args[2], sys.stdin.read(), *args[3:5], project=project)
        print(f"ui={ui}")
        print("matrix=" + json.dumps(matrix, separators=(",", ":")))
        print("ui_required=" + str(any(g["required"] == "true" for g in matrix["include"])).lower())
        print("release_launch=" + str(release_launch(args[1], args[3] if len(args) > 3 else "")).lower())
        return
    if command == "select":
        print(selected_areas(args[1], args[2]))
        return
    if command == "aggregate-ui":
        reports = pathlib.Path(args[1])
        state = aggregate_ui(reports, args[2])
        for group, missing in unexplained_gaps(reports, args[2], WALK.read_text()).items():
            print(f"::error::walk-{group} passed without screenshots: {', '.join(missing)}", file=sys.stderr)
        print(f"ui={state}")
        sys.exit(1 if state == "incomplete" else 0)
    screens = pathlib.Path(args[1])
    if command == "summary":
        results_file = screens / "results.txt"
        results = read_results(results_file.read_text()) if results_file.exists() else {}
        methods = results.get("ui_methods", "")
        wanted = expected(WALK.read_text(), results.get("ui_areas", "false"), methods.split(",") if methods else None)
        captured = [p.stem for p in screens.glob("*.png")]
        run = "{GITHUB_SERVER_URL}/{GITHUB_REPOSITORY}/actions/runs/{GITHUB_RUN_ID}#artifacts"
        url = run.format(**os.environ) if "GITHUB_RUN_ID" in os.environ else ""
        text, missing = summary(results, captured, wanted, url)
        (screens / "missing.txt").write_text("".join(name + "\n" for name in missing))
        print(text)
        for report in sorted(screens.glob("*-retries.txt")):
            print(f"\n#### {report.stem}\n")
            print(report.read_text())
    elif command == "diff":
        diff_dir = pathlib.Path(args[2])
        report_file = diff_dir / "diff.json"
        sources_file = pathlib.Path(args[3]) / "sources.json" if len(args) > 3 else None
        sources = json.loads(sources_file.read_text()) if sources_file and sources_file.exists() else {}
        report = json.loads(report_file.read_text()) if report_file.exists() else None
        print(diff_summary(report, read_lines(screens / "missing.txt"), sources))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
