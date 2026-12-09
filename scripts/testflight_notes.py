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


def wait_for_build(call, app, build_number, sleep=time.sleep):
    """Returns the id of the VALID build. A build is in the API a few minutes after altool finishes."""
    state = "not listed"
    for _ in range(POLLS):
        found = call("GET", "/v1/builds", **{"filter[app]": app, "filter[version]": build_number, "limit": 1})["data"]
        state = found[0]["attributes"]["processingState"] if found else "not listed"
        print(f"Build {build_number}: {state}", flush=True)
        if state == "VALID":
            return found[0]["id"]
        if state in FAILED_STATES:
            raise ValueError(f"Build {build_number} has processing state {state}; it will not become usable.")
        sleep(POLL_SECONDS)
    raise ValueError(f"Build {build_number} was not ready after {POLLS * POLL_SECONDS // 60} minutes: {state}.")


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
        app = call("GET", "/v1/apps", **{"filter[bundleId]": "de.whnr.klassik"})["data"][0]["id"]
        build = wait_for_build(call, app, build_number)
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
