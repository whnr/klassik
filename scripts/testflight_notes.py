"""Sets the "What to Test" text of a TestFlight build from docs/what-to-test.md.

Usage: testflight_notes.py --check            validates version, length, style, and staleness
       testflight_notes.py --release-summary  prints the text for the Summary of the GitHub release
       testflight_notes.py <build-number>     waits for the build, then sets the text
Env for the second form: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8.
The file starts with the line "Klassik X.Y.Z". Apple allows 4000 characters.
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

# This backstop detects development terms; the release review checks app meaning.
DEVELOPMENT_TERMS = re.compile(
    r"\b(?:CI|workflows?|GitHub|tokens?|secrets?|AGENTS\.md|README|"
    r"repositories|repository|repos?|branches|branch|pull\s+requests?|Xcode)\b",
    re.IGNORECASE,
)

BEAD_ID = re.compile(r"\bsz-[a-z0-9]")
NUMBERED_CHECK = re.compile(r"^\s*\d+[.)]\s", re.MULTILINE)
# The text is a feature summary: about 100 words. The cap leaves room and still stops a checklist.
MAX_WORDS = 150
MAX_BULLET_WORDS = 25
# Apple needs about 32 minutes to process a build, so a 30 minute window ended just before it was ready.
POLLS = 120
POLL_SECONDS = 30
# A build in one of these states never becomes VALID; waiting longer cannot help.
FAILED_STATES = {"INVALID", "FAILED"}
# Apple answers a valid token with 401 now and then; the same token works on the next call.
TRANSIENT_CODES = {401, 429, 500, 502, 503, 504}
RETRIES = 5
NEWEST = 10
# A build is in the API a few minutes after altool; 30 polls without it, beside a later listed build, end the wait.
GRACE_POLLS = 30
REPORT_POLLS = 20


class AscError(Exception):
    def __init__(self, code, text):
        super().__init__(f"App Store Connect answered HTTP {code}: {text}")
        self.code = code


def retrying(call, sleep=time.sleep):
    """Wraps call so that a transient API error is tried again after a pause, and any other error is raised."""

    def wrapped(*args, **params):
        for attempt in range(RETRIES + 1):
            try:
                return call(*args, **params)
            except AscError as error:
                if error.code not in TRANSIENT_CODES or attempt == RETRIES:
                    raise
                print(f"{error}; retry {attempt + 1} of {RETRIES}", flush=True)
                sleep(POLL_SECONDS)

    return wrapped


def newest_builds(call, app):
    """The newest builds of the app as Apple lists them, with the version string of each.

    It sorts by upload date and uses no version filter, so it shows what the filtered lookup cannot.
    """
    answer = call(
        "GET",
        "/v1/builds",
        **{
            "filter[app]": app,
            "sort": "-uploadedDate",
            "limit": NEWEST,
            "include": "preReleaseVersion",
            "fields[builds]": "version,uploadedDate,processingState,expired,preReleaseVersion",
            "fields[preReleaseVersions]": "version",
        },
    )
    versions = {
        item["id"]: item["attributes"].get("version")
        for item in answer.get("included", [])
        if item["type"] == "preReleaseVersions"
    }
    builds = []
    for item in answer["data"]:
        attributes = item["attributes"]
        pre = ((item.get("relationships") or {}).get("preReleaseVersion") or {}).get("data") or {}
        builds.append(
            {
                "id": item["id"],
                "build": attributes.get("version"),
                "version": versions.get(pre.get("id")),
                "state": attributes.get("processingState"),
                "uploaded": attributes.get("uploadedDate"),
                "expired": attributes.get("expired"),
            }
        )
    return builds


def describe(builds):
    """One line for each build. It holds build facts only: no id, key or tester data."""
    if not builds:
        return "Apple lists no build for this app."
    lines = [
        f"  build {b['build']}  version {b['version']}  {b['state']}  uploaded {b['uploaded']}  expired {b['expired']}"
        for b in builds
    ]
    return f"Newest {len(builds)} builds that Apple lists for this app:\n" + "\n".join(lines)


def number(value):
    return int(value) if str(value).isdigit() else None


def wait_for_build(call, app, build_number, version, sleep=time.sleep):
    """Returns the id of the VALID build. A build is in the API a few minutes after altool finishes."""
    state = "not listed"
    diagnosis_available = True
    for poll in range(1, POLLS + 1):
        found = call("GET", "/v1/builds", **{"filter[app]": app, "filter[version]": build_number, "limit": 1})["data"]
        newest = None
        if found:
            build = found[0]["id"]
            state = found[0]["attributes"]["processingState"]
        else:
            state = "not listed"
            build = None
            if diagnosis_available:
                newest = diagnose(call, app)
                diagnosis_available = newest is not None
            match = next((b for b in newest or [] if b["build"] == build_number and b["version"] == version), None)
            if match:
                print(f"Build {build_number} is in the newest-builds list but filter[version] did not return it.")
                build, state = match["id"], match["state"]
        print(f"Build {build_number}: {state}", flush=True)
        if state == "VALID":
            return build
        if state in FAILED_STATES:
            raise ValueError(f"Build {build_number} has processing state {state}; it will not become usable.")
        if build and next((b["expired"] for b in newest or [] if b["id"] == build), False):
            raise ValueError(f"Build {build_number} is expired; it will not become VALID.\n{describe(newest)}")
        if not build and poll >= GRACE_POLLS and newest and listed_later(newest, build_number):
            raise ValueError(
                f"Build {build_number} is not listed, but Apple lists a later build. "
                f"Its upload did not become a build of this app.\n{describe(newest)}"
            )
        if poll % REPORT_POLLS == 0 and not build and newest is not None:
            print(describe(newest), flush=True)
        sleep(POLL_SECONDS)
    detail = ""
    if state == "not listed":
        newest = diagnose(call, app) if diagnosis_available else None
        detail = f"\n{describe(newest)}" if newest is not None else "\nNewest-builds list unavailable."
    raise ValueError(f"Build {build_number} was not ready after {POLLS * POLL_SECONDS // 60} minutes: {state}.{detail}")


def diagnose(call, app):
    """The newest builds, or None when Apple refuses the list. The refusal never hides the lookup result."""
    try:
        return newest_builds(call, app)
    except AscError as error:
        print(f"Cannot list the newest builds: {error}", flush=True)
        return None


def listed_later(builds, build_number):
    ours = number(build_number)
    return ours is not None and any((number(b["build"]) or 0) > ours for b in builds)


def validate(notes, version, previous=None):
    if notes.split("\n", 1)[0] != f"Klassik {version}":
        raise ValueError(
            f"docs/what-to-test.md must start with the line 'Klassik {version}'. Write the notes for this release."
        )
    if len(notes) > 4000:
        raise ValueError(f"docs/what-to-test.md has {len(notes)} characters; TestFlight allows 4000.")
    if BEAD_ID.search(notes):
        raise ValueError("docs/what-to-test.md names a bead ID. Testers cannot read the ledger.")
    match = DEVELOPMENT_TERMS.search(notes)
    if match:
        raise ValueError(f"Development term in docs/what-to-test.md: {match.group()}. Use words a tester sees.")
    body = notes.partition("\n")[2]
    if not body.strip():
        raise ValueError("docs/what-to-test.md has no summary. Write one short bullet per change.")
    words = len(body.split())
    if words > MAX_WORDS:
        raise ValueError(
            f"docs/what-to-test.md has {words} words; the feature summary allows {MAX_WORDS}. "
            "Write one short bullet per change."
        )
    for line in body.splitlines():
        if line.strip() == "-":
            raise ValueError("docs/what-to-test.md has an empty bullet. Write a change or remove the line.")
        count = len(line.split()) - 1
        if line.startswith("- ") and count > MAX_BULLET_WORDS:
            raise ValueError(f"A bullet has {count} words; the limit is {MAX_BULLET_WORDS}: {line[:60]!r}.")
    if NUMBERED_CHECK.search(body):
        raise ValueError(
            "docs/what-to-test.md has numbered checks. Write one bullet per feature change, not a regression checklist."
        )
    if previous:
        old = {line.strip() for line in previous.splitlines()[1:] if line.strip()}
        repeated = [line.strip() for line in body.splitlines() if line.strip() in old]
        if repeated:
            raise ValueError(
                f"docs/what-to-test.md repeats a line of the last release's notes: {repeated[0]!r}. "
                "Write this release's changes."
            )
    return notes


def previous_notes(root, version):
    """The notes of the newest release tag, or None when this version is already tagged.

    A missing tag list, a git failure or an unreadable file raises: a skipped staleness check passes on no data.
    """
    git = ["git", "-C", str(root)]
    tag = subprocess.run(git + ["tag", "--list", "v*", "--sort=-v:refname"], capture_output=True, text=True)
    if tag.returncode:
        raise ValueError(f"Cannot list release tags to check for stale notes: {tag.stderr.strip()}")
    tags = tag.stdout.split()
    if f"v{version}" in tags:
        return None
    if not tags:
        raise ValueError(
            "No v* release tag in this checkout, so stale notes cannot be checked. Fetch the full history and tags."
        )
    old = subprocess.run(git + ["show", f"{tags[0]}:docs/what-to-test.md"], capture_output=True, text=True)
    if old.returncode:
        raise ValueError(f"Cannot read docs/what-to-test.md at {tags[0]}: {old.stderr.strip()}")
    return old.stdout


def main():
    root = pathlib.Path(__file__).resolve().parent.parent
    notes = (root / "docs/what-to-test.md").read_text().strip()
    version = re.search(r'^ *MARKETING_VERSION: "(.*)"', (root / "project.yml").read_text(), re.M).group(1)
    try:
        validate(notes, version, previous_notes(root, version))
    except ValueError as error:
        sys.exit(str(error))
    if sys.argv[1:] == ["--check"]:
        return
    if sys.argv[1:] == ["--release-summary"]:
        print("## Summary\n\n" + notes.split("\n", 1)[1].strip())
        return

    import jwt  # pyjwt[crypto]

    API = "https://api.appstoreconnect.apple.com"

    def call(method, path, body=None, **params):
        now = int(time.time())
        token = jwt.encode(
            {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
            os.environ["ASC_KEY_P8"],
            algorithm="ES256",
            headers={"kid": os.environ["ASC_KEY_ID"]},
        )
        query = f"?{urllib.parse.urlencode(params)}" if params else ""
        request = urllib.request.Request(
            f"{API}{path}{query}",
            method=method,
            data=json.dumps(body).encode() if body else None,
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            raise AscError(error.code, f"{method} {path}: {error.read().decode()[:400]}") from None

    build_number = sys.argv[1]
    call = retrying(call)
    try:
        apps = call("GET", "/v1/apps", **{"filter[bundleId]": "de.whnr.klassik"})["data"]
        app = next((a["id"] for a in apps if a["attributes"]["bundleId"] == "de.whnr.klassik"), None)
        if app is None:
            raise ValueError("No app with bundle ID de.whnr.klassik in App Store Connect.")
        build = wait_for_build(call, app, build_number, version)
    except (AscError, ValueError) as error:
        sys.exit(str(error))

    existing = call("GET", f"/v1/builds/{build}/betaBuildLocalizations")["data"]
    current = next((item for item in existing if item["attributes"]["locale"] == "en-US"), None)
    if current:
        call(
            "PATCH",
            f"/v1/betaBuildLocalizations/{current['id']}",
            {"data": {"type": "betaBuildLocalizations", "id": current["id"], "attributes": {"whatsNew": notes}}},
        )
    else:
        call(
            "POST",
            "/v1/betaBuildLocalizations",
            {
                "data": {
                    "type": "betaBuildLocalizations",
                    "attributes": {"locale": "en-US", "whatsNew": notes},
                    "relationships": {"build": {"data": {"type": "builds", "id": build}}},
                }
            },
        )
    print(f"What to Test set for build {build_number} ({version}).")


if __name__ == "__main__":
    main()
