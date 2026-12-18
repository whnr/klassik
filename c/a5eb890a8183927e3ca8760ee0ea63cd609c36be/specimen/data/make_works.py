#!/usr/bin/env python3
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Writes works.json: the Wikipedia lead of each work that its MusicBrainz work ID matches.

Usage: uv run --script make_works.py
It reads specimen.json and needs network access.
The match is strict: the work's MusicBrainz work ID (P435) names one Wikidata item, and that item links an
English Wikipedia article. A work without an ID, an item or an article has no entry.
"""

import json
from pathlib import Path

from make_chronology import sparql, value
from make_people import lead

HERE = Path(__file__).resolve().parent


def articles(ids):
    values = " ".join(json.dumps(i) for i in ids)
    rows = sparql(f"""
        SELECT ?mb ?item ?title WHERE {{
          VALUES ?mb {{ {values} }}
          ?item wdt:P435 ?mb.
          ?article schema:about ?item; schema:isPartOf <https://en.wikipedia.org/>; schema:name ?title.
        }}""")
    found = {}
    for row in rows:
        found.setdefault(value(row, "mb"), set()).add((value(row, "item").rsplit("/", 1)[-1], value(row, "title")))
    # An ID that names two items is no match.
    return {mb: next(iter(hits)) for mb, hits in found.items() if len(hits) == 1}


def main():
    data = json.loads((HERE / "specimen.json").read_text())
    works = {}
    for album in data["albums"]:
        for song in album["song"]:
            for work in song.get("works") or []:
                if work.get("musicBrainzId"):
                    works[f"{song.get('displayComposer')}|{work['name']}"] = work["musicBrainzId"]
    found = articles(sorted(set(works.values())))
    out = {}
    for key, mbid in sorted(works.items()):
        if mbid not in found:
            continue
        qid, title = found[mbid]
        text = lead(title)
        if not text:
            continue
        out[key] = {
            "musicbrainz": mbid,
            "wikidata": qid,
            "wikipedia": "https://en.wikipedia.org/wiki/" + title.replace(" ", "_"),
            "text": text,
        }
    (HERE / "works.json").write_text(
        json.dumps(
            {
                "about": "Wikipedia leads (CC BY-SA 4.0) of the works, matched through the MusicBrainz work ID "
                "(Wikidata P435). Regenerate with make_works.py.",
                "works": out,
            },
            ensure_ascii=False,
            indent=1,
        )
        + "\n"
    )
    print(f"works.json: {len(out)} of {len(works)} works with a MusicBrainz ID matched")


if __name__ == "__main__":
    main()
