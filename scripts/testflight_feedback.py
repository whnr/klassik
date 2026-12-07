# /// script
# requires-python = ">=3.12"
# dependencies = ["pyjwt[crypto]"]
# ///
"""Lists the TestFlight notes (screenshot and crash submissions) for Klassik that no earlier run saw.

Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (key text).
The seen IDs of the previous run come from ./previous/seen.json; feedback/seen.json and feedback/new.json are written.
The log and the artifacts of this public repository are readable by others, so they hold no tester data:
no email, name, note text, screenshot or crash log. new.json keeps the submission ID, counts and generic device data.
The box-side filer fetches the text, screenshots and crash log by that ID from App Store Connect.
"""

import datetime
import json
import os
import pathlib
import time
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "de.whnr.klassik"
# Notes up to this time are already filed. Without a seen state they count as seen.
FILED_BY_HAND = datetime.datetime(2026, 12, 7, 11, 4, 51, tzinfo=datetime.UTC)
# Submission attributes that describe the device, not the tester. Every other attribute stays out of the output:
# an attribute that Apple adds later can hold tester data.
DEVICE_ATTRIBUTES = (
    "deviceModel",
    "deviceFamily",
    "devicePlatform",
    "osVersion",
    "appPlatform",
    "architecture",
    "connectionType",
    "batteryPercentage",
    "appUptimeInMilliseconds",
    "diskBytesAvailable",
    "diskBytesTotal",
    "screenWidthInPoints",
    "screenHeightInPoints",
)


def token():
    import jwt

    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
        os.environ["ASC_KEY_P8"],
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"]},
    )


def get(path, **params):
    url = path if path.startswith("http") else API + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {TOKEN}"})
    with urllib.request.urlopen(req) as r:
        return json.load(r)


def pages(path, **params):
    doc = get(path, **params)
    while True:
        yield doc
        nxt = doc.get("links", {}).get("next")
        if not nxt:
            return
        doc = get(nxt)


def builds(doc):
    return {b["id"]: b["attributes"].get("version") for b in doc.get("included", []) if b["type"] == "builds"}


def crash_log_present(note):
    """True when App Store Connect holds a crash log with text. The text itself is dropped here."""
    if note["kind"] != "crash":
        return False
    try:
        log = get(f"/v1/betaFeedbackCrashSubmissions/{note['id']}/crashLog")["data"]["attributes"].get("logText")
    except Exception:  # Apple can defer processing a crash log. The error text can quote the request.
        return False
    return isinstance(log, str) and bool(log.strip())


def summary(note):
    a = note["attributes"]
    return {
        "id": note["id"],
        "kind": note["kind"],
        "created": a.get("createdDate"),
        "build": note["build"],
        "words": len((a.get("comment") or "").split()),
        "screenshots": len(a.get("screenshots") or []),
        "crash_log": crash_log_present(note),
        "device": {key: a[key] for key in DEVICE_ATTRIBUTES if a.get(key) is not None},
    }


def log_line(entry):
    d = entry["device"]
    crash = f", crash log {'yes' if entry['crash_log'] else 'no'}" if entry["kind"] == "crash" else ""
    return (
        f"=== {entry['kind'].upper()} {entry['id']} {entry['created']} build {entry['build']} "
        f"{d.get('deviceModel')} iOS {d.get('osVersion')}: "
        f"{entry['words']} words, {entry['screenshots']} screenshots{crash}"
    )


def created(note):
    return datetime.datetime.fromisoformat(note["attributes"]["createdDate"])


def select_new(notes, seen):
    """Returns the notes whose ID is not in seen, and the seen IDs after this run.

    seen is None when no earlier run left a state. Then a note counts as new only after FILED_BY_HAND:
    a lost state can file a note twice, never lose one.
    """
    if seen is None:
        new = [n for n in notes if created(n) > FILED_BY_HAND]
        seen = set()
    else:
        new = [n for n in notes if n["id"] not in seen]
    return new, seen | {n["id"] for n in notes}


def app_id():
    apps = get("/v1/apps", **{"filter[bundleId]": BUNDLE_ID})["data"]
    # The filter also returns de.whnr.klassik.lab, in no fixed order.
    match = next((a["id"] for a in apps if a["attributes"]["bundleId"] == BUNDLE_ID), None)
    if match is None:
        raise SystemExit(f"no App Store Connect app with bundle ID {BUNDLE_ID}")
    return match


def submissions(app, kind, path):
    for doc in pages(f"/v1/apps/{app}/{path}", include="build", limit=50):
        versions = builds(doc)
        for item in doc["data"]:
            build = (item.get("relationships", {}).get("build", {}).get("data") or {}).get("id")
            yield {"id": item["id"], "kind": kind, "build": versions.get(build, "?"), "attributes": item["attributes"]}


def main(state=pathlib.Path("previous/seen.json"), out=pathlib.Path("feedback")):
    """Lists only the notes that no earlier run saw.

    out/new.json lists them for the box-side filer; out/seen.json is the state of the next run.
    """
    global TOKEN
    TOKEN = token()
    app = app_id()
    out.mkdir(parents=True, exist_ok=True)
    notes = [
        *submissions(app, "screenshot", "betaFeedbackScreenshotSubmissions"),
        *submissions(app, "crash", "betaFeedbackCrashSubmissions"),
    ]
    seen = set(json.loads(state.read_text())) if state.exists() else None
    if seen is None:
        print(f"no earlier state: notes before {FILED_BY_HAND.isoformat()} count as seen")
    new, seen = select_new(notes, seen)
    report = [summary(note) for note in new]
    for entry in report:
        print(log_line(entry))
    if not new:
        print("no new TestFlight note")
    (out / "new.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    (out / "seen.json").write_text(json.dumps(sorted(seen), indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
