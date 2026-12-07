# /// script
# requires-python = ">=3.12"
# dependencies = ["pyjwt[crypto]"]
# ///
"""Prints the TestFlight feedback (screenshots + crashes) for Klassik that no earlier run saw.

Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (key text). Screenshots and full crash logs land in ./feedback/.
The seen IDs of the previous run come from ./previous/seen.json; feedback/seen.json and feedback/new.json are written.
The run log shows only the head of each crash log; symbolication needs the crashing thread and binary images.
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
# An agent filed every note up to this time into beads by hand (sz-rs30.1.170.39).
FILED_BY_HAND = datetime.datetime(2026, 12, 7, 11, 4, 51, tzinfo=datetime.UTC)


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


def device(attributes):
    return f"{attributes.get('deviceModel')} iOS {attributes.get('osVersion')}"


def header(note):
    a = note["attributes"]
    print(f"\n=== {note['kind'].upper()} {a.get('createdDate')} build {note['build']} {device(a)}")
    print(f"comment: {a.get('comment')!r}")
    print("attributes: " + json.dumps({k: v for k, v in a.items() if k not in ("comment", "screenshots")}))


def export_crash(item, out):
    try:
        log = get(f"/v1/betaFeedbackCrashSubmissions/{item['id']}/crashLog")["data"]["attributes"].get("logText")
    except Exception as error:  # Apple can defer processing a crash log.
        print(f"crash log unavailable: {error}")
        return
    if not isinstance(log, str) or not log.strip():
        print("crash log unavailable: empty logText")
        return
    print("crash log (head):\n" + "\n".join(log.splitlines()[:120]))
    name = out / f"{item['attributes']['createdDate'][:19].replace(':', '')}-{item['id']}.crash"
    # An export failure must fail the run: a missing artifact cannot support crash diagnosis.
    name.write_text(log, encoding="utf-8")
    print(f"crash log: {name}")
    return name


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


def export(note, out):
    header(note)
    if note["kind"] == "crash":
        name = export_crash(note, out)
        return [name.name] if name else []
    names = []
    for i, shot in enumerate(note["attributes"].get("screenshots") or []):
        name = out / f"{note['attributes']['createdDate'][:19].replace(':', '')}-{note['id']}-{i}.png"
        urllib.request.urlretrieve(shot["url"], name)
        print(f"screenshot: {name}")
        names.append(name.name)
    return names


def main(state=pathlib.Path("previous/seen.json"), out=pathlib.Path("feedback")):
    """Prints and exports only the notes that no earlier run saw.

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
    report = []
    for note in new:
        a = note["attributes"]
        files = export(note, out)
        report.append(
            {
                "id": note["id"],
                "kind": note["kind"],
                "created": a.get("createdDate"),
                "build": note["build"],
                "device": device(a),
                "comment": a.get("comment"),
                "files": files,
            }
        )
    if not new:
        print("no new TestFlight note")
    (out / "new.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    (out / "seen.json").write_text(json.dumps(sorted(seen), indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
