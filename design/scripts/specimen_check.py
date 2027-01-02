#!/usr/bin/env python3
# /// script
# requires-python = ">=3.12"
# dependencies = ["playwright==1.64.1"]
# ///
"""Opens every specimen page in headless Chromium, in each room, contrast mode and accent, and fails on a script error.

Usage: uv run --with playwright==1.64.1 design/scripts/specimen_check.py [--shard K/N] [page.html ...]
Page names limit the run to those pages and their URL variants.
A shard runs every Nth page and mode, and its share of the area checks. All N shards together are the full run.
(once: uv run --with playwright==1.64.1 playwright install chromium)
It also fails when a page draws nothing, the timeline is missing or a tapped movement row does not open.
It checks the open note and the Undo toast of the notes page:
tint on the playing row only, one button size, no wrapped word, a field of the rendered note's size, stacked marks,
the toast directly above the tab bar.
It checks the player overlay of the player page: open on load, the tab bar and the pill above it,
a tap on the cover that opens it, and a tap on another tab that closes it.
It checks the Genres and Roles lists in English and German: A to Z, merged case variants, subRoles under Performers,
the empty states, a line that opens its page with its count, the Results page on the Library stack, Back, and the
empty Roles scope.
It checks the Favourites list: a sentence that names no empty result type, and hairlines that span only the works.
It checks the sentence of Search, the Results page and the Today people pages: the count of each section after the
total, and a count that unfolds its section and scrolls it to the top.
It checks the specimen island: centred with its cog beside it, above the app bar and above an open sheet, and its
menu: prototypes, a divider and the states, each kept in the URL and carried on by links. A state that needs a reload
waits for Apply, and every control fits its longest value at every text size. Filters, Closed closes the Search sheet.
It checks the page menu: always on the work, recording, album and person pages and in the player, each with its items.
It checks the notes file of the recording page: the share sheet, the file dialog and both results.
It checks the Composers and Performers lists: one flat list for each sort, Today from a random Library row, facts
without a gap for a missing one, Composer among the roles of a performer, the three forms, the grid columns of each text
size category, names and initials that fit at the largest text size, and the person page behind a line.
It checks the Albums and Recordings lists in English and German: one flat list for each sort and form, the order of
each sort with missing dates last, facts without a gap, lead performer and year of each album, the grid columns of each
text size category, the empty states, the Library ways in, the album or recording page behind a line, and Favourites
reached from a sorted cover page.
It checks that the Library row that opens a list page sets its form, through the Page line of its settings.
It checks the Library strips and tiles in English and German: card widths up to xxxLarge, cards across and the peek
from AX1, and names that stay in their card.
It checks the Library pull to refresh: each sync step in order in the status pill under the large title, the control
closed after the sync, the pill gone after the result, and a failed result that stays.
It checks Onboarding: each step opens the next up to a composer page, a failed sign-in keeps its reason and entries,
and the Classical Filter counts live, keeps Continue off at zero albums, offers contains first and names a lost
work tag.
It checks the tips in both looks: each opens by its link in every theme, at AX5 and with the timeline on the left,
stands at its control without covering it, stands out from the page, and shows once. The route of Onboarding shows
them in turn.
It checks the status pill of Library, Chronology and Search: one pill with one place and one height for a sync, the
first lookups and an offline state, at each text size, and the detail with the jobs under their sources. Each text is
one line on a narrow and a normal phone, and no state shows before it has lasted while the app opens.
It checks the tagging guide with and without counts.
It checks Chronology: playing tint during scrubbing, picked dots at focus size, layers, and rows without swipe actions.
It checks Chronology favourites: the default favourite works, the accent and the top place in their year, on focus
and contemporary lines, while scrubbing, after cancel and release, under the playing mark, in English and German and at
AX5, the favourite dots of the overview, and a favourite set on a work page that shows after Back and from a frame.
It checks the motion of Chronology between composers, frame by frame on a clock that the check moves: no mark is
replaced, axis, lines and dots agree in each frame, the works fade in place, text keeps its size, and a new target keeps
the speed. While a finger drags, only the picked line, its dots and the label change. Reduce Motion shows the new place
at once.
It checks the way of a Chronology drag on a narrow and a wide phone: equal ways to the left and to the right pick
equally many composers from any start, the last composer on each side comes well before the edge of the screen, and the
label stands over the picked line.
It checks the forward button: it stands beside Back on every page, dimmed without a page ahead. It brings the page that
Back left, survives a change of tab, and dims when another page opens. It checks the states of both buttons in the
specimen menu and the menu of Back.
It checks the timeline: a vertical brush of less than 24 pt plays the movement as a tap does, and a longer drag scrubs.
It measures -apple-system text in Liberation Sans (fonts.conf) on Linux, and fails when that font is missing.
It cannot judge looks or Safari.
"""

import contextlib
import datetime
import functools
import http.server
import itertools
import json
import os
import re
import sys
import threading
import time
from pathlib import Path
from urllib.parse import quote, urlsplit

DESIGN = Path(__file__).resolve().parents[1]
FONTS = Path(__file__).with_name("fonts.conf")
PHONE = {"viewport": {"width": 393, "height": 852}, "device_scale_factor": 3, "is_mobile": True, "has_touch": True}
PAGES = (
    "index.html",
    "library.html",
    "library.html?rows=all",
    "library.html?rows=all&size=AX1",
    "library.html?rows=all&size=AX5",
    "library.html?edit=1",
    "library.html?edit=row",
    "library.html?edit=links",
    "library.html?edit=links&size=AX5",
    "library.html?edit=empty",
    "library.html?sync=pull",
    "library.html?sync=tracks",
    "library.html?sync=done&progress=composers",
    "library.html?sync=done&size=AX5",
    "library.html?sync=failed",
    "library.html?progress=paused&detail=open",
    "library.html?offline=network",
    "library.html?progress=composers&size=AX5",
    "work.html",
    "work.html?tab=about",
    "work.html?tab=about&about=pending",
    "work.html?tab=about&about=pending&size=AX5",
    "work.html?tab=about&about=service",
    "work.html?tab=about&about=offline",
    "work.html?tab=about&about=stay",
    "work.html?tab=about&about=none",
    "work.html?tab=about&about=uncertain",
    "work.html?tab=about&work=Igor%20Stravinsky%7CThe%20Rite%20of%20Spring&size=AX5",
    "work.html?tab=about&work=Ralph%20Vaughan%20Williams%7CFantasia%20on%20Greensleeves",
    "player.html",
    "player.html?notes=export",
    "player.html?notes=import&size=AX5",
    "player.html?notes=imported",
    "player.html?notes=refused",
    "player.html?album=3Is4qK0IBSlUYtEHMhh8YH",
    "player.html?album=4PYXmm1vLt0jIG465BRRWP",
    "player.html?playing=rite&overlay=open&size=AX5",
    "player.html?playing=recording&overlay=open&note=create",
    "player.html?playing=recording&overlay=open&note=edit",
    "tags.html?show=passion",
    "tags.html?show=odd&track=10",
    "tags.html?show=odd&tagrows=all&track=10&size=AX5",
    "tags.html?show=single",
    "tags.html?show=untagged",
    "player.html?cover=open",
    "player.html?playing=recording&overlay=open&cover=open",
    "person.html?name=Ludwig%20van%20Beethoven&picture=open",
    "person.html?personLookup=pending",
    "person.html?personLookup=pending&size=AX5",
    "person.html?personLookup=ready",
    "person.html?personLookup=portrait",
    "person.html?personLookup=service",
    "person.html?personLookup=offline",
    "person.html?personLookup=stay",
    "notes.html",
    "notes.html?lang=de",
    "notes.html?state=toast",
    "notes.html?state=toast&lang=de",
    "chronology.html",
    "chronology.html?level=overview",
    "chronology.html?progress=composers",
    "search.html",
    "list.html?state=default",
    "list.html?state=filtered",
    "list.html?state=favourites",
    'list.html?kind=performers&conds=[["role:Soprano"]]',
    "list.html?kind=composers&sort=best",
    "list.html?kind=composers&sort=heard",
    "list.html?kind=composers&state=today",
    "list.html?kind=performers",
    "list.html?kind=performers&sort=best",
    "list.html?kind=performers&sort=heard",
    "list.html?kind=performers&state=today",
    "list.html?kind=performers&find=orchestra&size=AX5",
    "list.html?kind=composers&form=compact",
    "list.html?kind=composers&form=grid",
    "list.html?kind=performers&form=compact&state=today",
    "list.html?kind=performers&form=grid&state=today&size=AX5",
    "list.html?state=empty",
    "list.html?state=no-match",
    "list.html?state=keyboard",
    "list.html?state=long",
    "list.html?state=accessibility",
    "list.html?sheet=settings",
    "list.html?sheet=filter",
    "list.html?sheet=filter&size=AX1",
    "list.html?sheet=filter&size=AX3",
    "list.html?sheet=filter&size=AX5",
    "list.html?sheet=sort",
    "list.html?sheet=form",
    "list.html?kind=albums",
    "list.html?kind=albums&form=rich&lang=de",
    "list.html?kind=albums&state=missing&sort=year",
    "list.html?kind=albums&sheet=form&lang=de",
    "list.html?kind=recordings",
    "list.html?kind=recordings&form=grid&sort=az&lang=de",
    "list.html?kind=recordings&state=empty&lang=de",
    "list.html?kind=recordings&sheet=sort",
    "search.html?offline=network",
    "search.html?offline=network&offlinelook=line",
    "search.html?filters=example",
    "search.html?filters=example&size=AX5",
    "person.html?name=Ludwig%20van%20Beethoven",
    "person.html?name=Karl%20B%C3%B6hm",
    "person.html?name=Fr%C3%A9d%C3%A9ric%20Chopin&set=open",
    "person.html?name=Kurt%20Bauer&match=open&offline=network",
    "values.html?kind=genres",
    "values.html?kind=genres&lang=de&state=filtered",
    "values.html?kind=genres&library=case",
    "values.html?kind=genres&state=no-match",
    "values.html?kind=roles",
    "values.html?kind=roles&lang=de",
    "values.html?kind=roles&library=plain",
    "values.html?kind=roles&state=empty&size=AX5",
    "search.html?term=genre:Piano&back=Genres",
    "search.html?term=genre:Piano&lang=de&back=Genres",
    "search.html?library=plain&filters=roles",
    "tokens.html",
    "settings.html",
    "filter.html",
    "filter.html?state=nowork",
    "filter.html?state=zero",
    "filter.html?state=typing",
    "filter.html?state=lacks&size=AX5",
    "onboarding.html",
    "onboarding.html?step=connect",
    "onboarding.html?step=connect&state=failed",
    "onboarding.html?step=filter",
    "onboarding.html?step=filter&state=zero",
    "onboarding.html?step=filter&state=empty",
    "onboarding.html?step=composer",
    "onboarding.html?step=composer&server=sample&size=AX5",
    "guide.html",
    "guide.html?missing=work",
    "lookup.html",
    "lookup.html?state=running",
    "lookup.html?state=slowDown",
    "storage.html",
    "server.html",
    "server.html?state=offline",
    "server.html?state=signedout",
    "server.html?confirm=signout",
    "menu.html",
    "sheet.html",
    "menu.html?for=recording&state=downloading",
    "menu.html?for=recording&size=AX5",
    "menu.html?for=work",
    "swipe.html",
    "index.html?overlay=open",
    "work.html?overlay=open",
    "chronology.html?overlay=open",
)
# Each mode: room, contrast, accent, what plays, timeline edge.
MODES = (
    ("light", "normal", "claret", "passion", "right"),
    ("dark", "high", "green", "sonatas", "left"),
    ("dark", "normal", "plum", "album", "right"),
    ("light", "high", "claret", "recording", "left"),
)


def select_pages(names):
    """No name selects every page; a name selects its page with all URL variants."""
    known = {page.split("?")[0] for page in PAGES}
    unknown = [name for name in names if name not in known]
    if unknown:
        raise SystemExit(f"unknown page: {', '.join(unknown)}. Known pages: {', '.join(sorted(known))}")
    if not names:
        return PAGES
    return tuple(page for page in PAGES if page.split("?")[0] in names)


def parse_shard(argv):
    """Split `--shard K/N` from the page names. Without it, the run is the only shard."""
    if argv[:1] != ["--shard"]:
        return 1, 1, argv
    match = re.fullmatch(r"([1-9]\d*)/([1-9]\d*)", argv[1] if len(argv) > 1 else "")
    if not match or int(match[1]) > int(match[2]):
        raise SystemExit("--shard needs K/N with 1 <= K <= N")
    return int(match[1]), int(match[2]), argv[2:]


def shard_runs(pages, index, count):
    return [(page, mode) for page in pages for mode in MODES][index - 1 :: count]


def area_names(pages, shard, index, count):
    """The page names whose area checks belong to `shard`, empty in every other run. The last run takes the shards
    above the count."""
    return {page.split("?")[0] for page in pages} if index == min(shard, count) else set()


def serve():
    handler = functools.partial(QuietHandler, directory=str(DESIGN))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def fixture_images(context):
    """Keep the browser checks independent of remote image servers."""

    def image(route):
        request = route.request
        if request.resource_type == "image" and urlsplit(request.url).hostname not in ("127.0.0.1", "localhost", "::1"):
            route.fulfill(
                content_type="image/svg+xml",
                headers={"Access-Control-Allow-Origin": "*"},
                body='<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">'
                '<rect width="32" height="32" fill="#987654"/></svg>',
            )
        else:
            route.fallback()

    context.route("**/*", image)


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):  # noqa: A002 - the base class names it format
        del format, args


def check_font(context, failures):
    """Without Liberation Sans, fontconfig falls back to a wider font and the width checks measure the wrong text."""
    page = context.new_page()
    fonts = ("-apple-system, system-ui, sans-serif", "Liberation Sans")
    page.set_content("".join(f'<span style="font: 20px {font}">Beethoven</span>' for font in fonts))
    widths = page.evaluate("() => [...document.querySelectorAll('span')].map(e => e.getBoundingClientRect().width)")
    if widths[0] != widths[1]:
        failures.append(f"fonts: -apple-system is not Liberation Sans {widths}: install it (playwright install-deps)")
    page.close()


def rest(page):
    """Waits until every motion of the page rests. An endless loop does not count."""
    page.evaluate("""() => new Promise((done) => {
        const moves = () => document.querySelector('.chart.moving') || document.getAnimations().some(
            (run) => run.playState === 'running' && run.effect.getComputedTiming().endTime !== Infinity);
        const look = () => moves() ? setTimeout(look, 30) : done();
        setTimeout(look, 100);
    })""")


def check_overlay(page, where, failures):
    """Dismissal restores the page under the player and each tab's last page."""
    before = page.locator(".edge-pill").bounding_box()
    url = page.url

    def open_player():
        page.locator(".edge-pill .cover-link").tap()
        rest(page)

    open_player()
    overlay = page.locator(".player-overlay")
    if not overlay.count():
        failures.append(f"{where}: a tap on the cover did not open the player overlay")
        return
    if not page.locator(".edge-pill .cover-link").count():
        failures.append(f"{where}: the pill lost its cover while the player is open")
    if page.locator(".edge-pill").bounding_box() != before:
        failures.append(f"{where}: opening the player moved the pill")
    bounds = overlay.bounding_box()
    if bounds != {"x": 0, "y": 0, "width": 393, "height": 852}:
        failures.append(f"{where}: the overlay does not fill the display: {bounds}")
    if not page.frame_locator(".player-overlay iframe").locator(".is-player .hero").count():
        failures.append(f"{where}: the overlay shows no player")
    grab = page.locator(".player-overlay .grab").bounding_box()
    page.mouse.move(grab["x"] + grab["width"] / 2, grab["y"] + grab["height"] - 8)
    page.mouse.down()
    page.mouse.move(190, 500, steps=10)
    page.mouse.up()
    rest(page)
    if overlay.count() or page.url != url:
        failures.append(f"{where}: sliding down did not restore the underlying page")
    open_player()
    page.locator(".tabs a.on").tap()
    rest(page)
    if overlay.count() or page.url != url:
        failures.append(f"{where}: the underlying tab did not keep its page")
    base = url.split("/specimen/")[0] + "/specimen/"
    for tab in ("library", "chronology", "search"):
        destination = base + f"person.html?name=Karl%20B%C3%B6hm&tab={tab}"
        page.evaluate(
            "([tab, url]) => sessionStorage.setItem('specimen.stack.' + tab, JSON.stringify(url))",
            [tab, destination],
        )
        current = page.locator(".tabs a.on").get_attribute("aria-label").lower()
        open_player()
        page.locator(f".tabbar a[aria-label='{tab.title()}']").tap()
        page.wait_for_timeout(1500)
        if tab == current:
            if page.url != url:
                failures.append(f"{where}: {tab} reset its underlying page")
        elif "person.html" not in page.url or f"tab={tab}" not in page.url:
            failures.append(f"{where}: {tab} did not restore its last page")
        url = page.url


VALUES = """() => ({
    title: document.querySelector('.page-head h1').textContent,
    sentence: document.querySelector('.conditions').textContent,
    heads: [...document.querySelectorAll('.scroll .section-head')].map(e => e.textContent),
    lines: [...document.querySelectorAll('.scroll .row.value')].map(row => {
        const before = getComputedStyle(row, '::before'), text = row.querySelector('.name');
        return {
            name: text.textContent,
            n: Number(row.querySelector('.count').textContent.replace(/\\D/g, '')),
            sub: row.matches('.sub'),
            href: row.getAttribute('href'),
            label: row.getAttribute('aria-label'),
            text: text.getBoundingClientRect().left - row.getBoundingClientRect().left,
            rule: before.content === 'none' ? null : parseFloat(before.left),
        };
    }),
    empty: document.querySelector('.empty')?.textContent ?? null,
    wide: [...document.querySelectorAll('.scroll .row, .page-head > *')]
        .filter(e => e.scrollWidth > e.clientWidth + 1 || e.getBoundingClientRect().right > innerWidth + 1)
        .map(e => e.textContent),
})"""
ROLE_HEADS = {
    "en": ["Arrangers", "Composers", "Conductors", "Lyricists", "Performers"],
    "de": ["Arrangeure", "Dirigenten", "Interpreten", "Komponisten", "Textdichter"],
}


FIND_COPY = {
    "en": ("Find", "Change the find text or filters."),
    "de": ("Suchen", "Ändere den Suchtext oder die Filter."),
}


def find_copy(page, url, lang, where, failures):
    """Every list page shares one find placeholder and one no-match hint."""
    page.goto(f"{url}&lang={lang}&find=zzzz", wait_until="load")
    page.wait_for_selector(".empty")
    placeholder = page.locator(".fieldrow input").get_attribute("placeholder")
    hint = page.locator(".empty p.secondary").text_content()
    if (placeholder, hint) != FIND_COPY[lang]:
        failures.append(f"{where} {lang}: find must read {FIND_COPY[lang]}, not {(placeholder, hint)}")


def check_values(context, base, failures):
    """Genres and Roles read A to Z with merged case variants, and each line opens a page that its count names."""
    page = context.new_page()

    def read(query):
        page.goto(f"{base}values.html?{query}", wait_until="load")
        page.wait_for_selector(".conditions")
        return page.evaluate(VALUES)

    def by_name(names, lang="en"):
        return page.evaluate("([names, lang]) => [...names].sort((a, b) => a.localeCompare(b, lang))", [names, lang])

    for lang, order in (("en", "sorted by name"), ("de", "sortiert nach Name")):
        shown = read(f"kind=genres&lang={lang}")
        names = [line["name"] for line in shown["lines"]]
        if shown["title"] != "Genres" or names != by_name(names, lang) or shown["heads"]:
            failures.append(f"genres {lang}: one flat list A to Z expected: {names[:4]}")
        if shown["sentence"] != f"{len(names)}\xa0Genres; {order}.":
            failures.append(f"genres {lang}: the sentence reads '{shown['sentence']}'")
    for kind in ("genres", "roles"):
        shown = read(f"kind={kind}&library=case")
        names = [line["name"] for line in shown["lines"]]
        folded = [name.lower() for name in names]
        if len(set(folded)) != len(folded) or any(name[0].islower() for name in names):
            failures.append(f"{kind} case: case variants must merge to the common spelling: {names}")
        variants = page.evaluate("""() => [...K.M.recordings.values()].flatMap(r => r.songs).some(s =>
            (s.genres || []).some(g => g.name === 'baroque') && (s.contributors || []).length) &&
            [...K.M.recordings.values()].flatMap(r => r.songs).some(s =>
            (s.contributors || []).some(c => c.subRole === 'piano'))""")
        if not variants:
            failures.append(f"{kind} case: the specimen library holds no case variants to merge")
        wide = read(f"kind={kind}&size=AX5&lang=de")["wide"]
        if wide:
            failures.append(f"{kind} AX5: text leaves its box: {wide[:3]}")
    for lang in ("en", "de"):
        shown = read(f"kind=roles&lang={lang}")
        lines = shown["lines"]
        heads = [line["name"] for line in lines if not line["sub"]]
        subs = [line["name"] for line in lines if line["sub"]]
        performers = "Performers" if lang == "en" else "Interpreten"
        at = heads.index(performers) if performers in heads else -1
        first_sub = next((i for i, line in enumerate(lines) if line["sub"]), None)
        if heads != ROLE_HEADS[lang] or first_sub is None or lines[first_sub - 1]["name"] != performers:
            failures.append(f"roles {lang}: the five roles A to Z with subRoles under Performers expected: {heads}")
        if (
            at < 0
            or subs != by_name(subs, lang)
            or any(not line["sub"] for line in lines[first_sub : first_sub + len(subs)])
        ):
            failures.append(f"roles {lang}: subRoles must follow Performers A to Z: {subs[:4]}")
        words = "Roles; sorted by name" if lang == "en" else "Rollen; sortiert nach Name"
        if shown["sentence"] != f"{len(lines)}\xa0{words}.":
            failures.append(f"roles {lang}: the sentence reads '{shown['sentence']}'")
        head, sub = lines[first_sub - 1], lines[first_sub]
        if sub["text"] <= head["text"] or sub["rule"] is not None or lines[first_sub + 1]["rule"] != sub["text"]:
            failures.append(
                f"roles {lang}: a subRole must stand indented, its hairline at its text, none under Performers"
            )
    if any(line["sub"] for line in read("kind=roles&library=plain")["lines"]):
        failures.append("roles plain: a library without subRoles shows no indented line")
    for kind, none in (("genres", "No genres yet"), ("roles", "No roles yet")):
        if not (read(f"kind={kind}&state=empty")["empty"] or "").startswith(none):
            failures.append(f"{kind}: the empty state must read {none}")
        if not (read(f"kind={kind}&find=zzzz")["empty"] or "").startswith("No matches"):
            failures.append(f"{kind}: the no-match state must read No matches")
    for kind in ("genres", "roles"):
        for lang in ("en", "de"):
            find_copy(page, f"{base}values.html?kind={kind}", lang, kind, failures)
    # Find keeps Performers as the heading of a matching subRole and counts the matches only.
    shown = read("kind=roles&find=piano")
    if [(line["name"], line["sub"]) for line in shown["lines"]] != [("Performers", False), ("Piano", True)]:
        failures.append(f"roles find: Performers must head a matching subRole: {shown['lines']}")
    if not shown["sentence"].startswith("1\xa0Role;"):
        failures.append(f"roles find: the sentence must count the matches: {shown['sentence']}")

    # A role opens its people page, whose count equals the line's count; Back returns to Roles.
    for name, kind in (
        ("Composers", "composers"),
        ("Conductors", "performers"),
        ("Lyricists", "performers"),
        ("Piano", "performers"),
    ):
        line = next(line for line in read("kind=roles")["lines"] if line["name"] == name)
        exact = page.locator(".name", has_text=re.compile(f"^{name}$"))
        page.locator(".scroll .row.value").filter(has=exact).first.tap()
        page.wait_for_url("**/list.html?**")
        page.wait_for_selector(".conditions")
        sentence = page.locator(".conditions").text_content()
        if f"kind={kind}" not in page.url or not sentence.startswith(f"{line['n']}\xa0"):
            failures.append(f"roles {name}: must open {kind} with {line['n']} people: {sentence}")
        if name not in ("Composers",) and "filtered by Role is" not in sentence:
            failures.append(f"roles {name}: Performers must be filtered by the role: {sentence}")
        page.go_back()
        page.wait_for_selector(".conditions")
        if "kind=roles" not in page.url:
            failures.append(f"roles {name}: Back must return to Roles: {page.url}")

    # A link tile of the Library counts the lines of the page that it opens.
    for tile in ("Genres", "Roles"):
        page.goto(f"{base}library.html?rows=links", wait_until="load")
        link = page.locator(".lib-links a", has_text=tile)
        count = link.locator(".num").text_content()
        link.tap()
        page.wait_for_url("**/values.html?**")
        page.wait_for_selector(".conditions")
        sentence = page.locator(".conditions").text_content()
        if not sentence.startswith(f"{count}\xa0"):
            failures.append(f"{tile} tile: counts {count}, its page reads '{sentence}'")

    # A person on the Results page opens the person page with Back to the term.
    page.goto(f"{base}search.html?term=genre:Piano", wait_until="load")
    page.locator(".scroll .row[href^='person.html']").first.tap()
    page.wait_for_url("**/person.html?**")
    page.wait_for_selector(".person-head h1")
    back = page.locator(".nav .back").get_attribute("aria-label")
    if back != "Piano":
        failures.append(f"results: Back from a person must name the term, not '{back}'")

    # A genre opens the Results page on the Library stack: its title, its works, nothing saved, Back to Genres.
    for lang, works, back in (("en", "Works", "Genres"), ("de", "Werke", "Genres")):
        shown = read(f"kind=genres&lang={lang}")
        line = next(line for line in shown["lines"] if line["name"] == "Piano")
        page.evaluate("() => sessionStorage.clear()")
        exact = page.locator(".name", has_text=re.compile("^Piano$"))
        page.locator(".scroll .row.value").filter(has=exact).first.tap()
        page.wait_for_url("**/search.html?**")
        page.wait_for_selector(".conditions")
        result = page.evaluate("""() => ({
            title: document.querySelector('.page-head h1').textContent,
            heads: [...document.querySelectorAll('.section-head')].map(e => e.textContent),
            tab: document.querySelector('.tabs a.on')?.getAttribute('aria-label'),
            back: document.querySelector('.nav .back')?.getAttribute('aria-label'),
        })""")
        if result["title"] != "Piano" or f"{works}({line['n']})" not in result["heads"]:
            failures.append(f"results {lang}: title Piano and {line['n']} works expected: {result}")
        if result["tab"] not in ("Library", "Bibliothek") or result["back"] != back:
            failures.append(f"results {lang}: must open on the Library stack with Back to Genres: {result}")
        # Conditions change, the title stays.
        page.locator(".conditions button").click()
        if page.locator(".page-head h1").text_content() != "Piano":
            failures.append(f"results {lang}: the title must stay when the conditions change")
        page.go_back()
        page.wait_for_selector(".conditions")
        if "kind=genres" not in page.url:
            failures.append(f"results {lang}: Back must return to Genres: {page.url}")
        if page.evaluate("() => sessionStorage.getItem('specimen.search.recent')") not in (None, "null", "[]"):
            failures.append(f"results {lang}: the Results page must save no recent search")
    # The Roles scope of a library without subRoles says so.
    page.goto(f"{base}search.html?library=plain&filters=roles", wait_until="load")
    page.wait_for_selector(".hsheet .list .row")
    text = page.locator(".hsheet .list .row").first.text_content()
    if text != "No recording tags the role of a performer.":
        failures.append(f"roles scope plain: the empty scope reads '{text}'")
    page.close()


def check_work_capsules(context, base, failures):
    """A work offers its reference recording without album playback or a page cover."""
    page = context.new_page()
    page.goto(f"{base}work.html", wait_until="load")
    page.wait_for_selector(".button-row .capsule")
    cases = page.evaluate(
        """() => {
            const works = [...K.M.works.values()].map(work => {
                const recording = K.orderedRecordings(work)[0];
                return {id: work.id, extra: recording.album.song.length > recording.songs.length,
                    partial: K.recordingLists(work).partial.length > 0};
            });
            return [works.find(work => !work.extra), works.find(work => work.extra),
                works.find(work => !work.partial), works.find(work => work.partial)];
        }"""
    )
    for case in cases:
        if case is None:
            failures.append(
                "work capsules: fixtures need whole-album and part-album references, with and without partials"
            )
            continue
        page.goto(f"{base}work.html?work=" + page.evaluate("encodeURIComponent", case["id"]), wait_until="load")
        page.wait_for_selector(".button-row .capsule")
        if page.locator(".button-row .capsule").count() != 1:
            failures.append(f"{case['id']}: work must offer only its reference recording")
        if page.locator(".work-cover").count() != 0:
            failures.append(f"{case['id']}: work must have no album art")
        if re.search(r"\bnull\b", page.locator(".app").inner_text()):
            failures.append(f"{case['id']}: work shows null text")
        partial = page.get_by_text("Partial recordings", exact=True).count() > 0
        if partial != case["partial"]:
            failures.append(f"{case['id']}: partial section must appear only for partial recordings")
    page.close()


def open_menu(page):
    page.locator(".specimen-cog").tap()
    page.locator("#specimen-menu").wait_for(state="visible")


def apply_states(page):
    """A state that needs a reload waits for Apply."""
    with page.expect_navigation(wait_until="load"):
        page.locator("#specimen-menu").get_by_role("button", name="Apply", exact=True).tap()
    page.wait_for_selector(".specimen-cog")


MENU = """() => {
    const menu = document.querySelector('#specimen-menu');
    return [...menu.querySelectorAll('section, hr')]
        .map(c => c.tagName === 'HR' ? '---' : c.querySelector('h2').textContent);
}"""
ISLAND = """() => {
    const box = (s) => document.querySelector(s)?.getBoundingClientRect().toJSON();
    return { pill: box('.specimen-pill'), cog: box('.specimen-cog'), nav: box('.nav'),
             back: box('.nav .back, .nav > span'), text: document.querySelector('.specimen-pill')?.textContent };
}"""


def check_menu(context, base, failures):
    """The island and its cog stand on top; the menu holds prototypes, a divider and the states, all in the URL."""
    page = context.new_page()
    page.goto(f"{base}index.html", wait_until="load")
    page.wait_for_selector(".specimen-cog")
    shown = page.evaluate(ISLAND)
    pill, cog = shown["pill"], shown["cog"]
    if shown["text"] != "Specimen" or abs(pill["x"] + pill["width"] / 2 - 393 / 2) > 1:
        failures.append(f"island: a centred island must read Specimen: {shown}")
    if not (cog["x"] > pill["x"] + pill["width"] and abs(cog["y"] - pill["y"]) < 1):
        failures.append(f"island: the cog must stand beside the island: {shown}")
    if shown["back"]["y"] < pill["y"] + pill["height"]:
        failures.append(f"island: the app bar must start below the island: {shown}")
    if page.locator("#specimen-menu").is_visible():
        failures.append("island: the menu must start closed")
    open_menu(page)
    # A prototype without pages shows on every page. Without one, this page has no prototypes and no divider.
    registry = json.loads((DESIGN / "specimen/variants/prototypes.json").read_text())
    everywhere = any("pages" not in prototype for prototype in registry.values())
    if page.evaluate(MENU) != (["Prototypes", "---"] if everywhere else []) + ["Every page"]:
        failures.append(f"menu on index: wrong sections: {page.evaluate(MENU)}")
    # A live state keeps the menu open and lands in the URL.
    page.locator("#specimen-menu").get_by_label("Dark", exact=True).tap()
    if page.evaluate("document.documentElement.dataset.theme") != "dark" or "theme=dark" not in page.url:
        failures.append(f"menu: Dark must switch the room and keep it in the URL: {page.url}")
    if not page.locator("#specimen-menu").is_visible():
        failures.append("menu: a live state must keep the menu open")
    # The large title holds no link, so the tap only closes the menu.
    page.touchscreen.tap(20, 120)
    if page.locator("#specimen-menu").is_visible():
        failures.append("menu: a tap beside the menu must close it")
    # The registry can be empty, so a sample prototype checks how the menu shows one.
    page.route(
        "**/variants/prototypes.json",
        lambda route: route.fulfill(json={"sample": {"label": "Sample prototype", "pages": ["work"]}}),
    )
    page.goto(f"{base}work.html?theme=dark", wait_until="load")
    page.wait_for_selector(".specimen-cog")
    open_menu(page)
    sections = page.evaluate(MENU)
    if sections != ["Prototypes on this page", "---", "This page", "Every page"]:
        failures.append(f"menu on work: prototypes, then a divider, then the states: {sections}")
    page.locator("#specimen-menu").get_by_label("Sample prototype", exact=True).tap()
    apply_states(page)
    marked = page.evaluate("document.documentElement.dataset.sample") == "on"
    if not marked or "sample=on" not in page.url or "theme=dark" not in page.url:
        failures.append(f"menu: a prototype must load and keep the other states: {page.url}")
    # A live page state keeps the prototype on the links.
    open_menu(page)
    page.locator("#specimen-menu").get_by_label("About state", exact=True).select_option("pending")
    page.wait_for_url("**about=pending**")
    page.wait_for_selector(".segmented")
    if "Looking up this work…" not in page.locator(".scroll").inner_text():
        failures.append(f"menu: About state must open that state: {page.url}")
    link = page.locator(".scroll a[href*='person.html']").first.get_attribute("href")
    if "sample=on" not in link:
        failures.append(f"menu: links must carry the prototype on: {link}")
    # The placeholder keeps the name and picture frame in place, without a scrim.
    page.goto(f"{base}person.html?personLookup=pending&theme=light", wait_until="load")
    page.wait_for_selector(".person-head")
    top = page.locator("h1").bounding_box()["y"]
    height = page.locator(".hero .pic").bounding_box()["height"]
    for state in ("portrait", "ready"):
        open_menu(page)
        page.locator("#specimen-menu").get_by_label("Person lookup", exact=True).select_option(state)
        page.wait_for_url(f"**personLookup={state}**")
        page.evaluate("document.querySelector('#specimen-menu').hidePopover()")
        page.wait_for_timeout(200)
        if state == "portrait":
            if page.locator(".hero .pic").evaluate("(pic) => getComputedStyle(pic, '::after').content") != "none":
                failures.append("menu: the picture placeholder must have no scrim")
            if "1770–1827" not in page.locator(".person-head").inner_text():
                failures.append("menu: the known dates must stay while the picture loads")
        if abs(page.locator("h1").bounding_box()["y"] - top) > 1:
            failures.append(f"menu: the person state {state} must not move the name")
        if abs(page.locator(".hero .pic").bounding_box()["height"] - height) > 1:
            failures.append(f"menu: the person state {state} must not resize the picture")
    page.goto(f"{base}list.html", wait_until="load")
    page.wait_for_selector(".specimen-cog")
    open_menu(page)
    page.locator("#specimen-menu").get_by_label("Review state", exact=True).select_option("empty")
    apply_states(page)
    page.wait_for_url("**state=empty**")
    # The island stays above an open sheet, so the menu can always change the state.
    page.goto(f"{base}list.html?sheet=filter", wait_until="load")
    page.wait_for_timeout(800)
    on_top = page.evaluate(
        "() => { const b = document.querySelector('.specimen-cog').getBoundingClientRect();"
        " return document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2).closest('.specimen-cog') !== null; }"
    )
    if not on_top:
        failures.append("menu: an open sheet must not cover the cog")
    page.close()


def check_menu_apply(context, base, failures):
    """States that need a reload wait for Apply and then land together; live states apply at once."""
    page = context.new_page()
    menu = page.locator("#specimen-menu")
    apply_button = menu.get_by_role("button", name="Apply", exact=True)
    page.goto(f"{base}index.html", wait_until="load")
    page.wait_for_selector(".specimen-cog")
    open_menu(page)
    if not apply_button.is_disabled():
        failures.append("apply: without a change, Apply must be disabled")
    labels = menu.locator("[data-section=every] label").all_inner_texts()
    if {"Player look", "Sample tags"} & set(labels) or "Player open" not in labels:
        failures.append(f"menu: one Player open switch, no player look and no sample tags: {labels}")
    page.evaluate("window.sameLoad = true")
    menu.get_by_label("Accent", exact=True).select_option("green")
    menu.get_by_label("Player open", exact=True).tap()
    menu.get_by_label("What plays", exact=True).select_option("album")
    menu.get_by_label("What plays", exact=True).select_option("")
    # A live state applies at once and leaves the waiting ones alone.
    menu.get_by_label("Dark", exact=True).tap()
    page.wait_for_timeout(300)
    if not page.evaluate("window.sameLoad === true") or "accent=" in page.url or "theme=dark" not in page.url:
        failures.append(f"apply: a state that needs a reload must wait for Apply: {page.url}")
    # A closed menu keeps the waiting changes.
    page.keyboard.press("Escape")
    open_menu(page)
    if menu.get_by_label("Accent", exact=True).input_value() != "green" or apply_button.is_disabled():
        failures.append("apply: a waiting change must survive a closed menu")
    apply_states(page)
    if not all(part in page.url for part in ("accent=green", "overlay=open", "theme=dark")) or "playing=" in page.url:
        failures.append(f"apply: every waiting change must land in the URL: {page.url}")
    page.locator(".player-overlay iframe").wait_for()
    # The chosen value wins over the value that another row brings along, in either order.
    page.goto(f"{base}list.html?kind=performers", wait_until="load")
    page.wait_for_selector(".specimen-cog")
    open_menu(page)
    menu.get_by_label("Review state", exact=True).select_option("empty")
    menu.get_by_label("Page", exact=True).select_option("")
    apply_states(page)
    if "state=empty" not in page.url or "kind=" in page.url:
        failures.append(f"apply: Page must not undo a chosen Review state: {page.url}")
    # A change taken back leaves nothing to apply.
    open_menu(page)
    menu.get_by_label("Page", exact=True).select_option("albums")
    menu.get_by_label("Page", exact=True).select_option("")
    if not apply_button.is_disabled():
        failures.append("apply: a change taken back must leave nothing to apply")
    page.close()


# The text of the widest option, measured in the font of the picker, against the room inside the picker.
MENU_FIT = """() => {
    const menu = document.querySelector('#specimen-menu');
    const edge = menu.getBoundingClientRect(), ctx = document.createElement('canvas').getContext('2d');
    const rows = menu.querySelector('.specimen-rows');
    const bad = rows.scrollWidth > rows.clientWidth ? ['the menu scrolls sideways'] : [];
    for (const node of menu.querySelectorAll('label, select, input, button')) {
        const box = node.getBoundingClientRect(), name = node.getAttribute('aria-label') || node.textContent;
        if (box.left < edge.left || box.right > edge.right || node.scrollWidth > node.clientWidth + 1)
            bad.push(name.trim());
        if (node.tagName !== 'SELECT') continue;
        const s = getComputedStyle(node);
        ctx.font = `${s.fontWeight} ${s.fontSize} ${s.fontFamily}`;
        const room = node.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight);
        for (const o of node.options) if (ctx.measureText(o.text).width > room + 1) bad.push(o.text);
    }
    return bad;
}"""


def check_menu_fit(context, base, failures):
    """Every control of the menu shows its label and its longest value whole, on every page and at every text size."""
    page = context.new_page()
    urls = [f"index.html?size={size}" for size in ("xSmall", "large", "xxxLarge", "AX1", "AX3", "AX5")]
    urls += sorted({path.split("?")[0] for path in PAGES})
    urls += [f"onboarding.html?step={step}" for step in ("connect", "filter", "composer")]
    urls += ["list.html?kind=albums", "library.html?size=AX5", "lookup.html?size=AX5", "person.html?size=AX5"]
    for width in (393, 320):
        page.set_viewport_size({"width": width, "height": 852})
        for url in urls:
            page.goto(f"{base}{url}", wait_until="load")
            page.wait_for_selector(".specimen-cog")
            page.wait_for_timeout(300)
            open_menu(page)
            bad = page.evaluate(MENU_FIT)
            if bad:
                failures.append(f"menu fit {url} at {width}: {bad}")
    page.close()


PAGE_MENUS = {
    "work.html": ["Play Next", "Add to Queue"],
    "player.html?playing=recording": [
        "Play Next",
        "Add to Queue",
        "Download",
        "Tags and Grouping",
        "Export Notes",
        "Import Notes",
    ],
    "player.html?album=3Is4qK0IBSlUYtEHMhh8YH": ["Play Next", "Add to Queue", "Download", "Tags and Grouping"],
    "person.html?name=Kurt%20Bauer": ["Choose Another Person"],
    "index.html?overlay=open": ["Download", "Tags and Grouping"],
    "index.html?overlay=open&side=left": ["Download", "Tags and Grouping"],
}


def check_page_menu(context, base, failures):
    """The page menu needs no parameter. A tap on its button opens the items of the page, also in the open player."""
    for url, items in PAGE_MENUS.items():
        page = context.new_page()
        page.goto(f"{base}{url}", wait_until="load")
        page.wait_for_selector(".specimen-cog")
        top = page.frame_locator(".player-overlay iframe") if "overlay=" in url else page
        button = top.locator(".nav .menu-button")
        button.first.wait_for()
        page.wait_for_timeout(300)
        # A tap at a point of the screen reaches what lies on top there, such as the handle of the player.
        box = button.first.bounding_box()
        page.touchscreen.tap(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
        page.wait_for_timeout(300)
        shown = top.locator(".menu-panel .menu-item .t-body").all_text_contents()
        if button.count() != 1 or shown != items:
            failures.append(f"page menu {url}: one button with {items} expected: {button.count()}, {shown}")
        page.close()


def check_notes_file(context, base, failures):
    """The recording page menu exports and imports the notes: each item opens its step, and a picked file its result."""
    page = context.new_page()
    page.goto(f"{base}player.html", wait_until="load")
    sheet = page.locator(".sheet.on")

    def step(item, title):
        page.locator(".nav .menu-button").tap()
        page.locator(".menu-item", has_text=item).tap()
        expect_title(title)

    def expect_title(title):
        page.wait_for_timeout(1000)
        shown = sheet.locator("h2").all_text_contents()
        if shown != [title]:
            failures.append(f"notes file: the sheet {title!r} expected: {shown}")

    def done():
        sheet.get_by_role("button", name="Done", exact=True).tap()
        page.wait_for_timeout(600)

    step("Export Notes", "Export Notes")
    name = sheet.locator(".row").first.text_content()
    if not name.startswith("Notes – Ludwig van Beethoven – Symphony No. 5 in C minor, Op. 67 – "):
        failures.append(f"notes file: the file must have the name of the recording: {name!r}")
    done()
    for index, title in enumerate(("Notes Imported", "Notes Not Imported")):
        step("Import Notes", "Files")
        sheet.locator(".row").nth(index).tap()
        expect_title(title)
        done()
    page.close()


SHEET_HEAD = """() => {
    const at = e => e.getBoundingClientRect(), sheet = document.querySelector(':is(.sheet, .hsheet).on');
    const box = at(sheet), middle = e => at(e).top + at(e).height / 2 - box.top;
    const done = sheet.querySelector('.sheet-done'), grab = at(sheet.querySelector('.sheet-grab'));
    return [at(done).top - box.top, at(done).height, box.right - at(done).right, middle(done),
        middle(sheet.querySelector('.sheet-heading')), grab.top - box.top, grab.height].map(Math.round);
}"""


def check_sheet_heads(context, base, failures):
    """Every sheet has the head of a system sheet, also when its content is taller than the sheet or the text large."""
    for url in (
        "library.html?edit=1",
        "library.html?edit=row&size=AX5",
        "player.html?notes=imported",
        "library.html?progress=paused&detail=open",
        "library.html?progress=paused&detail=open&size=AX5",
    ):
        page = context.new_page()
        page.goto(base + url, wait_until="load")
        page.locator(":is(.sheet, .hsheet).on").wait_for()
        rest(page)
        head = page.evaluate(SHEET_HEAD)
        if head != [16, 44, 16, 38, 38, 5, 5]:
            failures.append(f"sheet head {url}: top, height, side, two middles, grabber are {head}")
        page.close()


def check_tags(context, base, failures):
    """The tracks start closed, the odd ones stand on top, and a tap opens the tags that a track does not share."""
    page = context.new_page()
    page.goto(f"{base}tags.html?show=odd", wait_until="load")
    page.locator(".section").first.wait_for()
    heads = page.locator(".section-head").all_text_contents()
    wanted = [
        "Grouping (derived by Klassik)",
        "Different or Missing Tags(2)",
        "Shared Tags",
        "Disc 1(29)",
        "Disc 2(39)",
    ]
    rows = page.locator("button.row[aria-expanded]")
    if heads != wanted or rows.count() != 70 or page.locator("button.row[aria-expanded=true]").count():
        failures.append(f"tags: {heads} with {rows.count()} closed rows")
    if "Missing: MusicBrainz work" not in rows.first.inner_text():
        failures.append("tags: a missing work ID must be marked as missing")
    rows.first.tap()
    rest(page)
    names = page.locator(".tag-own .tag-name").all_text_contents()
    if "Own work key (derived)" not in names or "MusicBrainz work" not in names or "Album" in names:
        failures.append(f"tags: the odd track shows {names}")
    rows.first.tap()
    rest(page)
    if page.locator(".tag-own").count():
        failures.append("tags: a second tap must close the track")
    page.goto(f"{base}player.html?tags=open", wait_until="load")
    page.wait_for_url("**/tags.html?recording=**")
    page.locator(".nav .back").tap()
    page.wait_for_url("**/player.html?**recording=**")
    page.locator(".page-body").first.wait_for()
    page.goto(f"{base}player.html?album=3Is4qK0IBSlUYtEHMhh8YH", wait_until="load")
    page.locator(".nav .menu-button").tap()
    page.locator(".menu-item", has_text="Tags and Grouping").tap()
    page.wait_for_url("**/tags.html?**album=3Is4qK0IBSlUYtEHMhh8YH**")
    page.close()


def check_search_closed(context, base, failures):
    """Filters, Closed in the specimen menu closes the Search sheet that Example conditions opened."""
    page = context.new_page()
    page.goto(f"{base}search.html?filters=example", wait_until="load")
    page.wait_for_selector("body.sheet-open .hsheet")
    open_menu(page)
    page.locator("#specimen-menu").get_by_label("Filters", exact=True).select_option("")
    apply_states(page)
    page.wait_for_timeout(800)
    if "filters=" in page.url or page.evaluate("document.body.classList.contains('sheet-open')"):
        failures.append(f"search: Filters, Closed must close the sheet: {page.url}")
    page.close()


def check_slow_start(context, base, failures):
    """The waiting messages share stable space with the times, including when they wrap."""
    for size in ("large", "AX5"):
        page = context.new_page()
        page.goto(f"{base}player.html?size={size}&playing=recording", wait_until="load")
        page.clock.install()
        open_menu(page)
        page.locator("#specimen-menu").get_by_label("Slow start", exact=True).tap()
        page.clock.run_for(900)
        frame = page.frame_locator(".player-overlay iframe")
        status = frame.locator(".mv-state [role=status]")
        box = frame.locator(".bar-box")
        # The player scrolls to the playing row after a quiet spell. Compare positions inside that row.
        geometry = """box => [
            box.nextElementSibling.getBoundingClientRect().top - box.getBoundingClientRect().top,
            box.querySelector('.mv-under').getBoundingClientRect().height
        ]"""
        offset, height = box.evaluate(geometry)
        seen = set()
        for _ in range(52):
            page.clock.run_for(500)
            seen.add(status.text_content())
            current_offset, row_height = box.evaluate(geometry)
            if abs(current_offset - offset) > 0.1 or row_height != height:
                failures.append(
                    f"slow start {size}: controls offset {offset} -> {current_offset}; "
                    f"status height {height} -> {row_height}"
                )
                break
        expected = {
            "",
            "Slow connection. Playback will start shortly.",
            "Slow connection. Playback will continue shortly.",
        }
        if seen != expected:
            failures.append(f"slow start {size}: missing startup, recovery or restored times: {seen}")
        page.close()


def check_notes(context, base, failures):
    """Tint only on the playing row, one button size and no wrapped word, a field that keeps the note's place,
    stacked marks, and the toast directly above the tab bar."""
    for lang in ("en", "de"):
        for theme in ("light", "dark"):
            page = context.new_page()
            page.goto(f"{base}notes.html?lang={lang}&theme={theme}", wait_until="load")
            page.wait_for_selector(".note-edit")
            where = f"notes {lang}/{theme}"
            for form in page.locator(".note-edit").all():
                buttons = form.locator(".note-actions button").all()
                sizes = {b.evaluate("e => getComputedStyle(e).fontSize") for b in buttons}
                if len(sizes) != 1:
                    failures.append(f"{where}: the note buttons differ in size: {sizes}")
                if len({round(b.bounding_box()["y"], 1) for b in buttons}) != 1:
                    failures.append(f"{where}: the note actions use more than one row")
                for b in buttons:
                    box = b.bounding_box()
                    line = float(b.evaluate("e => parseFloat(getComputedStyle(e).lineHeight) || 0"))
                    if line and box["height"] > line * 1.5:
                        failures.append(f"{where}: '{b.text_content()}' wraps")
                    if box["x"] < 0 or box["x"] + box["width"] > 393:
                        failures.append(f"{where}: '{b.text_content()}' leaves the screen")
                ground = form.evaluate("e => getComputedStyle(e).backgroundColor")
                if ground not in ("rgba(0, 0, 0, 0)", "transparent"):
                    failures.append(f"{where}: the open note has a ground of its own: {ground}")
                field = form.locator(".note-input").evaluate(
                    "e => { const s = getComputedStyle(e); return [s.fontSize, s.lineHeight, s.fontFamily]; }"
                )
                rendered = page.locator(".note .text").first.evaluate(
                    "e => { const s = getComputedStyle(e); return [s.fontSize, s.lineHeight, s.fontFamily]; }"
                )
                if field != rendered:
                    failures.append(f"{where}: the field differs from the rendered note: {field} vs {rendered}")
            labels = {"en": ["Start here", "End here"], "de": ["Start hier", "Ende hier"]}[lang]
            marks = page.locator(".note-actions .group:first-child button").all_text_contents()
            if marks[:2] != labels or any(m not in labels for m in marks):
                failures.append(f"{where}: the marks read {marks}, not {labels}")
            tinted = page.locator(".row-block.playing")
            if tinted.count() < 1:
                failures.append(f"{where}: no playing row")
            if tinted.locator(".round").count() != tinted.count():
                failures.append(f"{where}: a tinted row has no pause button")
            if tinted.locator(".add-note").count() or tinted.locator(".note-actions .group:first-child button").count():
                failures.append(f"{where}: a tinted row adds a note or marks a time")
            for plain in page.locator(".row-block:not(.playing)").all():
                if plain.evaluate("e => getComputedStyle(e).boxShadow") != "none":
                    failures.append(f"{where}: a row that does not play is tinted")
            swiped = page.locator('.row-block.playing .note-row[data-swipe="trail"]')
            if swiped.count() != 1 or not swiped.locator(".swipe-actions.swipe-trail").is_visible():
                failures.append(f"{where}: the swiped note shows no Delete in the tinted row")
            else:
                ground = page.locator(".row-block.playing").first.evaluate("e => getComputedStyle(e).backgroundColor")
                if ground in ("rgba(0, 0, 0, 0)", "transparent"):
                    failures.append(f"{where}: the playing row has no tint under Delete")
            page.close()
            page = context.new_page()
            side = "left" if theme == "dark" else "right"
            page.goto(f"{base}notes.html?state=toast&lang={lang}&theme={theme}&side={side}", wait_until="load")
            page.wait_for_selector(".toast .box")
            box = page.locator(".toast .box").bounding_box()
            tabs = page.locator(".tabbar").bounding_box()
            if box["y"] + box["height"] > tabs["y"] + 1:
                failures.append(f"{where}: the toast covers the tab bar")
            if page.locator(".toast .message").bounding_box()["height"] > 48:
                failures.append(f"{where}: the toast text wraps")
            styles = page.locator(".toast .box").evaluate("""e => {
                const box = e.getBoundingClientRect();
                const css = getComputedStyle(e);
                const luminance = color => {
                    const rgb = color.match(/[0-9.]+/g).slice(0, 3).map(Number).map(v => {
                        v /= 255;
                        return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
                    });
                    return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
                };
                const bg = luminance(css.backgroundColor), fg = luminance(css.color);
                return {
                    contrast: (Math.max(bg, fg) + 0.05) / (Math.min(bg, fg) + 0.05),
                    size: getComputedStyle(e.querySelector('.message')).fontSize,
                    action: getComputedStyle(e.querySelector('.action')).fontSize,
                    radius: parseFloat(css.borderRadius), height: box.height,
                    center: box.x + box.width / 2,
                };
            }""")
            timeline = page.locator(".timeline .bar").bounding_box()
            center = (timeline["x"] + timeline["width"] + 393) / 2 if side == "left" else timeline["x"] / 2
            if abs(styles["center"] - center) > 1:
                failures.append(f"{where}: the toast is not centered on the content")
            if styles["size"] != styles["action"]:
                failures.append(f"{where}: the toast font sizes differ")
            if styles["contrast"] < 7 or styles["radius"] < styles["height"] / 2:
                failures.append(f"{where}: the toast lacks a contrasting pill")
            page.close()
    page = context.new_page()
    page.goto(f"{base}player.html?playing=recording&overlay=open&note=create", wait_until="load")
    page.wait_for_timeout(1200)
    frame = page.frame_locator(".player-overlay iframe")
    frame.locator(".mv-bar .draft").wait_for()
    pitches = frame.locator(".page-body").evaluate("""body => {
        const credits = [...body.querySelectorAll('.hero .role')].slice(0, 2);
        const notes = [...body.querySelectorAll('.note')].slice(0, 2);
        notes.forEach((note, i) => { note.querySelector('.text').textContent = ['Horns', 'Oboe'][i]; });
        const pitch = rows => rows[1].getBoundingClientRect().top - rows[0].getBoundingClientRect().top;
        return { credits: pitch(credits), notes: pitch(notes) };
    }""")
    if abs(pitches["notes"] - pitches["credits"]) > 0.1:
        failures.append(f"notes: note pitch differs from measured credit pitch: {pitches}")
    boxes = [m.bounding_box() for m in frame.locator(".mv-bar .note-dot, .mv-bar .note-span").all()]
    for i, one in enumerate(boxes):
        for two in boxes[i + 1 :]:
            if (
                one["x"] < two["x"] + two["width"]
                and two["x"] < one["x"] + one["width"]
                and one["y"] < two["y"] + two["height"]
                and two["y"] < one["y"] + one["height"]
            ):
                failures.append("notes: two marks on the bar overlap, they do not stack")
    if len({round(b["y"]) for b in boxes}) < 2:
        failures.append("notes: the overlapping notes share one lane")
    player = page.frames[1]
    player.evaluate("K.seek(K.P.index, 144)")
    frame.get_by_role("button", name="Start here", exact=True).click()
    player.evaluate("K.seek(K.P.index, 145)")
    frame.get_by_role("button", name="End here", exact=True).click()
    geometry = frame.locator(".mv-bar .draft").evaluate("""e => {
        const bar = e.parentElement.getBoundingClientRect(), mark = e.getBoundingClientRect();
        const duration = K.current().songs[K.P.index].duration;
        return { width: mark.width, expected: bar.width / duration + 4,
            start: mark.x + 2, expectedStart: bar.x + bar.width * 144 / duration };
    }""")
    if abs(geometry["width"] - geometry["expected"]) > 0.1 or abs(geometry["start"] - geometry["expectedStart"]) > 0.1:
        failures.append("notes: a short range does not center its times on the rounded caps")
    page.close()


# Each strip: its look, the cards that show and the card widths. A card counts by the part of it inside the strip.
STRIPS = """() => [...document.querySelectorAll('.lib-strip, .lib-tiles')].map(strip => {
    const style = getComputedStyle(strip);
    const box = strip.getBoundingClientRect();
    const left = box.left + parseFloat(style.paddingLeft);
    const right = box.left + strip.clientWidth - parseFloat(style.paddingRight);
    const cards = [...strip.querySelectorAll('.lib-card')].map(c => c.getBoundingClientRect());
    return {
        tiles: strip.classList.contains('lib-tiles'),
        look: ['faces', 'covers', 'mixed'].find(k => strip.classList.contains(k)) || 'tiles',
        shown: cards.reduce((n, c) => n + Math.max(0, Math.min(c.right, right) - Math.max(c.left, left)) / c.width, 0),
        columns: new Set(cards.map(c => Math.round(c.left))).size,
        widths: [...new Set(cards.map(c => Math.round(c.width)))],
        wide: [...strip.querySelectorAll('.lib-name')]
            .filter(e => e.scrollWidth > e.clientWidth + 1)
            .map(e => e.textContent),
    };
})"""


def check_row_page_form(context, base, failures):
    """The row that opens a list page sets its form. Two Composers rows keep two forms, the Page line of the row
    settings changes it, and a link tile opens the page in its standard form."""
    page = context.new_page()
    shown_form = """() => document.querySelector('.scroll .grid') ? 'grid'
        : document.querySelector('.scroll .row.compact') ? 'compact' : 'rich'"""

    def opened(head):
        page.locator(".lib-head", has_text=head).first.tap()
        page.wait_for_url("**/list.html?**")
        page.wait_for_selector(".conditions")
        return page.evaluate(shown_form)

    page.goto(f"{base}library.html", wait_until="load")
    page.evaluate("""() => Library.keep([
        Library.make('composers', { id: 'g', sort: 'az', page: 'grid' }),
        Library.make('composers', { id: 'c', sort: 'best', page: 'compact' }),
        Library.make('albums', { id: 'a', sort: 'az', page: 'rich' }),
    ])""")
    for head, form in (("Composers A to Z", "grid"), ("Best known composers", "compact"), ("Albums A to Z", "rich")):
        page.goto(f"{base}library.html", wait_until="load")
        if (got := opened(head)) != form:
            failures.append(f"row page form: {head} must open its page as {form}, not {got}")
    # The Page line of the row settings changes the form, and the page opens in it.
    page.goto(f"{base}library.html?edit=row", wait_until="load")
    page.wait_for_selector(".le-sheet .row")
    line = page.locator(".le-sheet .row", has_text="Page")
    if not line.count():
        failures.append("row page form: the settings of a Composers row must have a Page line")
    else:
        line.first.tap()
        page.locator(".le-sheet .row", has_text="Compact list").first.tap()
        page.goto(f"{base}library.html", wait_until="load")
        if (got := opened("Composers")) != "compact":
            failures.append(f"row page form: the Page line set Compact list, the page opened as {got}")
        # The checked source, chosen again, keeps the form of the row.
        page.goto(f"{base}library.html?edit=row", wait_until="load")
        page.wait_for_selector(".le-sheet .row")
        page.locator(".le-sheet .row", has_text="Source").first.tap()
        page.locator(".le-sheet .row", has_text=re.compile(r"^\s*Composers\s*$")).first.tap()
        page.wait_for_selector(".le-sheet .row:has-text('Page')")
        if (kept := page.evaluate("() => Library.stored().find((r) => r.kind === 'composers').page")) != "compact":
            failures.append(f"row page form: the same source again must keep Compact list, the row keeps {kept}")
        page.goto(f"{base}library.html", wait_until="load")
        if (got := opened("Composers")) != "compact":
            failures.append(f"row page form: after the same source again, the page opened as {got}, not compact")
    # A link tile opens Performers in its standard form.
    page.goto(f"{base}library.html?rows=links", wait_until="load")
    page.locator(".lib-links a", has_text="Performers").tap()
    page.wait_for_url("**/list.html?**")
    page.wait_for_selector(".conditions")
    if (got := page.evaluate(shown_form)) != "rich":
        failures.append(f"row page form: a link tile must open Performers as rich, not {got}")
    page.evaluate("() => Library.keep(null)")
    page.close()


def check_link_list(context, base, failures):
    """The settings of a link list check, uncheck and reorder its links. The tiles follow at once."""
    page = context.new_page()

    def expect(what, tiles, checked, order):
        shown = page.evaluate("""() => ({
            tiles: [...document.querySelectorAll('.lib-links a > :last-child')].map(e => e.textContent),
            checked: [...document.querySelectorAll('.le-sheet [aria-checked=true]')].map(e => e.textContent),
            order: [...document.querySelectorAll('.le-sheet [role=checkbox]')].map(e => e.textContent),
        })""")
        if shown != (wanted := {"tiles": tiles, "checked": checked, "order": order}):
            failures.append(f"link list {what}: {shown}, not {wanted}")

    def tap(name):
        page.locator(".le-sheet [role=checkbox]", has_text=name).tap()

    # At the largest text size every name ends before its handle.
    page.goto(f"{base}library.html?edit=links&size=AX5", wait_until="load")
    page.wait_for_selector(".le-sheet [role=checkbox]")
    wide = page.evaluate("""() => [...document.querySelectorAll('.le-sheet [role=checkbox]')]
        .filter(e => e.scrollWidth > e.clientWidth).map(e => e.textContent)""")
    if wide:
        failures.append(f"link list AX5: names run under the handle: {wide}")
    page.goto(f"{base}library.html?edit=links", wait_until="load")
    page.wait_for_selector(".le-sheet [role=checkbox]")
    default = ["Performers", "Albums", "Genres", "Roles"]
    every = [*default, "Composers", "Favourites"]
    expect("start", default, default, every)
    tap("Albums")
    tap("Favourites")
    chosen = ["Performers", "Genres", "Roles", "Favourites"]
    expect("check and uncheck", chosen, chosen, every)
    # The sheet slides in, so the handle has its place only when the slide ends.
    page.evaluate("() => Promise.all(document.getAnimations().map(a => a.finished.catch(() => {})))")
    line = page.locator(".le-sheet .le-line", has_text="Roles")
    box, height = line.locator(".le-handle").bounding_box(), line.bounding_box()["height"]
    x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
    page.mouse.move(x, y)
    page.mouse.down()
    page.mouse.move(x, y - 3 * height, steps=30)
    page.mouse.up()
    moved = ["Roles", "Performers", "Genres", "Favourites"]
    expect("reorder", moved, moved, ["Roles", "Performers", "Albums", "Genres", "Composers", "Favourites"])
    for name in moved:
        tap(name)
    if page.locator(".lib-links").count() or "Nothing to show yet" not in page.locator(".le-sheet").inner_text():
        failures.append("link list: without a checked link the row must hide and the sheet must say so")
    page.evaluate("() => Library.keep(null)")
    page.close()


# The random strips draw with the date as the seed. A fixed day gives every run the same cards. On this day the
# strips hold Ludwig van Beethoven, the widest name at AX1.
LIBRARY_DAY = datetime.datetime(2026, 12, 13, 12, tzinfo=datetime.UTC)


def check_library(context, base, failures):
    """The Library strips keep one card width, 100 pt, up to xxxLarge. From AX1 strips and tiles take the face columns
    of the list grid, and a strip adds a peek of the next card."""
    page = context.new_page()
    context.clock.set_fixed_time(LIBRARY_DAY)
    # Card width up to xxxLarge; from AX1 the cards across, for strips and tiles.
    widths = {"faces": 100, "covers": 100, "mixed": 100}
    across = {"large": None, "xxxLarge": None, "AX1": 2, "AX2": 2, "AX3": 1, "AX5": 1}
    # The Library has no German texts yet; the German run proves that the language does not change the counts.
    for lang in ("en", "de"):
        for size, count in across.items():
            where = f"library {lang} {size}"
            page.goto(f"{base}library.html?size={size}&lang={lang}", wait_until="load")
            page.evaluate("""() => Library.keep([
                Library.make('composers', { id: 'c' }),
                Library.make('albums', { id: 'a' }),
                Library.make('favourites', { id: 'f' }),
                Library.make('albums', { id: 't', form: 'tiles' }),
            ])""")
            page.reload(wait_until="load")
            page.wait_for_selector(".lib-card")
            page.wait_for_timeout(300)
            strips = page.evaluate(STRIPS)
            looks = {strip["look"] for strip in strips}
            if looks != {"faces", "covers", "mixed", "tiles"}:
                failures.append(f"{where}: a strip of faces, of covers, of both and tiles expected: {looks}")
            for strip in strips:
                if strip["tiles"]:
                    if strip["columns"] != (count or 3):
                        failures.append(f"{where}: {count or 3} tiles across expected, {strip['columns']} shown")
                    continue
                fixed = [widths[strip["look"]]] if count is None else strip["widths"][:1]
                if strip["widths"] != fixed:
                    failures.append(f"{where}: {strip['look']} cards of one width expected: {strip['widths']}")
                if count is not None and abs(strip["shown"] - (count + 0.6)) > 0.05:
                    failures.append(
                        f"{where}: {strip['look']} strip shows {strip['shown']:.2f} cards, {count + 0.6} expected"
                    )
                if strip["wide"]:
                    failures.append(f"{where}: a name leaves its card: {strip['wide'][:3]}")
    page.evaluate("() => Library.keep(null)")
    page.close()


SYNC_STEPS = (
    "Syncing…",
    "Finding classical music…",
    "Saving library…",
    "Synced just now. Details",
)


def check_library_sync(context, base, failures):
    """A pull names each sync step in order, and the refresh control closes when the library is saved. The result stays
    for five seconds, a failed one until the next sync."""
    page = context.new_page()
    where = "library sync"
    page.goto(f"{base}library.html", wait_until="load")
    page.wait_for_selector(".lib-card")
    pill = page.locator(".status-line")
    if pill.is_visible():
        failures.append(f"{where}: the pill shows with nothing to say")
    seen = page.evaluate("""() => new Promise((done) => {
        const texts = [];
        const line = document.querySelector('.status-words');
        const note = () => { if (texts.at(-1) !== line.textContent) texts.push(line.textContent); };
        new MutationObserver(note).observe(line, { childList: true, subtree: true });
        LibrarySync.live.run();
        const wait = () => LibrarySync.live.step() === 'done' ? done(texts) : setTimeout(wait, 50);
        wait();
    })""")
    order = [next((i for i, text in enumerate(seen) if text.startswith(step)), -1) for step in SYNC_STEPS]
    if -1 in order or order != sorted(order):
        failures.append(f"{where}: steps out of order or missing: {seen[:2]} … {seen[-3:]}")
    rest(page)
    if page.evaluate("() => LibrarySync.live.height()") != 0:
        failures.append(f"{where}: the refresh control stays open after the sync")
    page.wait_for_timeout(3500)
    if not pill.is_visible():
        failures.append(f"{where}: the result goes before five seconds")
    page.wait_for_function("() => LibrarySync.live.step() === 'idle'", timeout=3000)
    if pill.is_visible():
        failures.append(f"{where}: the result stays beyond five seconds")
    page.evaluate("() => LibrarySync.live.run({ fails: true })")
    page.wait_for_function("() => LibrarySync.live.step() === 'failed'", timeout=10000)
    page.wait_for_timeout(5500)
    if not pill.is_visible():
        failures.append(f"{where}: the failed result goes on its own")
    check_library_swipe(context, base, failures)
    page.close()


# The pull distance that the refresh control shows.
PULL = "() => parseFloat(getComputedStyle(document.querySelector('.lib-refresh')).getPropertyValue('--pull')) || 0"


def check_library_swipe(context, base, failures):
    """As on iOS, the refresh control takes only a vertical pan. A sideways swipe on a strip with a small downward
    drift scrolls the strip and does not pull."""
    page = context.new_page()
    page.goto(f"{base}library.html", wait_until="load")
    page.wait_for_selector(".lib-card")
    box = page.locator(".lib-strip").first.bounding_box()
    cdp = context.new_cdp_session(page)
    x, y = box["x"] + box["width"] * 0.8, box["y"] + box["height"] / 2

    def touch(kind, points):
        cdp.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": points})

    touch("touchStart", [{"x": x, "y": y}])
    pulled = 0
    for i in range(1, 16):
        touch("touchMove", [{"x": x - i * 15, "y": y + i * 1.5}])
        pulled = max(pulled, page.evaluate(PULL))
        page.wait_for_timeout(16)
    touch("touchEnd", [])
    page.wait_for_timeout(600)
    if page.evaluate("() => document.querySelector('.lib-strip').scrollLeft") == 0:
        failures.append("library sync: a sideways swipe with a downward drift does not scroll the strip")
    if pulled or page.evaluate("() => LibrarySync.live.step()") != "idle":
        failures.append("library sync: a sideways swipe on a strip pulls to refresh")
    page.close()


def check_favourites(context, base, failures):
    """The sentence counts only types with results. Composers and their works are rows of one list with the
    same spacing. The hairline above a composer spans the page, and the hairline above a work spans only the works."""
    views = (
        "kind=favourites",
        "state=favourites",
        'kind=favourites&conds=[["role:Soprano"]]',
        "kind=favourites&find=zzzz",
    )
    for view in views:
        for side in ("right", "left"):
            where = f"favourites {view} {side}"
            query, _, find = view.partition("&find=")
            page = context.new_page()
            page.goto(f"{base}list.html?{query}&side={side}", wait_until="load")
            page.wait_for_selector("#favorites-composers .row")
            if find:
                page.get_by_placeholder("Find").fill(find)
            sentence = page.locator(".conditions").text_content()
            total, _, counts = sentence.partition(";")[0].partition(" favorites shown")
            named = [int(n) for n in re.findall(r"(\d+)\xa0(?:Composer|Work|Recording|Album|Performer)s?", sentence)]
            if 0 in named or sum(named) != int(total) or bool(named) != counts.startswith(": "):
                failures.append(f"{where}: the sentence reads '{sentence}'")
            if find and named:
                failures.append(f"{where}: the find text leaves results, so the empty sentence stays unchecked")
            lines = page.evaluate("""() => {
                const list = document.querySelector('#favorites-composers .list');
                if (!list) return [];
                const page = list.getBoundingClientRect();
                let above = page.top;
                return [...list.querySelectorAll('.row')].map((row, i) => {
                    const css = getComputedStyle(row), line = getComputedStyle(row, '::before');
                    const box = row.getBoundingClientRect(), gap = box.top - above;
                    const work = row.matches('.favorite-work');
                    const start = work ? row.querySelector('.main').getBoundingClientRect().left : page.left;
                    above = box.bottom;
                    return {
                        first: i === 0,
                        work,
                        indent: start - page.left,
                        gap,
                        padding: [css.paddingTop, css.paddingBottom].join(' '),
                        drawn: line.content !== 'none',
                        start: box.left + parseFloat(line.left) - start,
                        end: box.right - parseFloat(line.right) - page.right,
                    };
                });
            }""")
            pairs = {(a["work"], b["work"]) for a, b in zip(lines, lines[1:])}
            if not find and "conds" not in view and not {(False, True), (True, True), (True, False)} <= pairs:
                failures.append(f"{where}: the list does not show each pair of rows, so the spacing stays unchecked")
            if any((line["indent"] > 0) != line["work"] for line in lines):
                failures.append(f"{where}: only the works must be indented")
            if len({line["padding"] for line in lines}) > 1:
                failures.append(f"{where}: composers and works have different row padding")
            for line in lines:
                if abs(line["gap"]) > 0.1:
                    failures.append(f"{where}: a margin separates two rows of one list: {line}")
                if line["drawn"] == line["first"]:
                    failures.append(f"{where}: a hairline must separate every two rows: {line}")
                elif line["drawn"] and (abs(line["start"]) > 0.1 or abs(line["end"]) > 0.1):
                    failures.append(f"{where}: a hairline does not span the column of its row: {line}")
            page.close()


SECTIONS = """() => {
    const scroll = document.querySelector('.scroll'), sentence = document.querySelector('.conditions');
    return {
        hidden: sentence.hidden,
        sentence: sentence.textContent,
        links: [...sentence.querySelectorAll('a.link')].map(a => a.textContent),
        sections: [...scroll.querySelectorAll('section.section:not(.recent)')].map(s => ({
            title: s.querySelector('.section-head > span').textContent,
            n: s.querySelectorAll('.list > .row').length,
        })),
        wide: sentence.scrollWidth > sentence.clientWidth + 1
            || sentence.getBoundingClientRect().right > innerWidth + 1,
    };
}"""
LANDED = """() => {
    const scroll = document.querySelector('.scroll');
    const section = [...scroll.querySelectorAll('section.section:not(.recent)')].at(-1);
    const top = scroll.getBoundingClientRect().top + parseFloat(getComputedStyle(scroll).paddingTop);
    return {
        open: section.querySelector('.fold').getAttribute('aria-expanded') === 'true',
        offset: section.getBoundingClientRect().top - top,
        end: scroll.scrollTop + scroll.clientHeight >= scroll.scrollHeight - 1,
    };
}"""


def check_section_links(context, base, failures):
    """A sectioned page counts each section after its total, and each count opens its section."""
    views = (
        ("search.html", "piano"),
        ("search.html?lang=de", "piano"),
        ("search.html", "bach"),
        ("search.html?lang=de", "bach"),
        ("search.html?term=genre:Piano&back=Genres", None),
        ("search.html?term=genre:Piano&lang=de&back=Genres", None),
        ("list.html?kind=composers&state=today", None),
        ("list.html?kind=performers&state=today", None),
    )
    for view, find in views:
        for size in ("large", "AX5"):
            where = f"section links {view} {size}"
            page = context.new_page()
            page.goto(f"{base}{view}{'&' if '?' in view else '?'}size={size}", wait_until="load")
            page.wait_for_selector(".conditions", state="attached")
            if find:
                if not page.evaluate(SECTIONS)["hidden"]:
                    failures.append(f"{where}: Search without a text shows no sentence")
                page.locator(".fieldrow input").fill(find)
            shown = page.evaluate(SECTIONS)
            sections, links = shown["sections"], shown["links"]
            # A section of one result reads in the singular, so only its number is fixed.
            labels = [f"{s['n']}\xa0{s['title']}" for s in sections]
            total, _, rest = shown["sentence"].partition(": ")
            if len(sections) < 2:
                failures.append(f"{where}: two sections or more expected, so no link is checked: {sections}")
            elif (
                len(links) != len(labels)
                or any(
                    link != label if s["n"] != 1 else not link.startswith("1\xa0") or link == label
                    for link, label, s in zip(links, labels, sections, strict=False)
                )
                or not rest.startswith(", ".join(links))
                or rest[len(", ".join(links)) :][:1] not in (".", ";")
                or int(re.match(r"\d+", total)[0]) != sum(s["n"] for s in sections)
            ):
                failures.append(f"{where}: the sentence must count {labels}: '{shown['sentence']}'")
            if shown["wide"]:
                failures.append(f"{where}: the sentence leaves its box")
            if len(sections) > 1:
                page.locator(".scroll section.section:not(.recent) .fold").last.click()
                page.locator(".conditions a.link").last.click()
                # The section unfolds while the page glides to it.
                page.wait_for_timeout(900)
                landed = page.evaluate(LANDED)
                if not landed["open"] or landed["offset"] < -1 or (landed["offset"] > 1 and not landed["end"]):
                    failures.append(f"{where}: a count must unfold its section and scroll it to the top: {landed}")
            page.close()


PEOPLE = """() => ({
    heads: [...document.querySelectorAll('.section-head.fold > span:first-child')].map(e => e.textContent),
    sections: [...document.querySelectorAll('.scroll .section')].map(section =>
        [...section.querySelectorAll('.row')].map(row => ({
            name: row.querySelector('.main > :first-child').textContent,
            facts: row.querySelector('.main > :last-child').textContent,
        }))),
    sentence: document.querySelector('.conditions').textContent,
    wide: [...document.querySelectorAll('.scroll .row, .scroll .page-head > *, .scroll .row span.face, .section-head')]
        .filter(e => e.scrollWidth > e.clientWidth + 1 || e.getBoundingClientRect().right > innerWidth + 1)
        .map(e => e.textContent),
})"""
FORM = """() => ({
    heads: [...document.querySelectorAll('.section-head.fold > span:first-child')].map(e => e.textContent),
    lines: [...document.querySelectorAll('.scroll .row.compact, .scroll .cell')].map(e => ({
        label: e.getAttribute('aria-label'),
        text: e.textContent,
        faces: e.querySelectorAll('.face').length,
        columns: new Set([...e.parentElement.children].map(c => Math.round(c.getBoundingClientRect().left))).size,
        cells: e.parentElement.children.length,
    })),
    rich: document.querySelectorAll('.scroll .row:not(.compact)').length,
    wide: [...document.querySelectorAll('.scroll .row, .scroll .cell, .scroll .cell .name, .scroll span.face')]
        .filter(e => e.scrollWidth > e.clientWidth + 1 || e.getBoundingClientRect().right > innerWidth + 1)
        .map(e => e.textContent),
})"""


def check_compact_alignment(context, base, failures):
    """The count and caret share the row centre beside single-line and wrapped names."""
    page = context.new_page()
    for kind in ("composers", "performers"):
        page.goto(f"{base}list.html?kind={kind}&form=compact", wait_until="load")
        page.wait_for_selector(".row.compact")
        for name in ("Robert Wolf", "Berlin Radio Symphony Orchestra and the Fixture Choir"):
            boxes = page.locator(".row.compact").first.evaluate(
                """(row, name) => {
                    row.querySelector('.name').textContent = name;
                    row.querySelector('.count').textContent = '6\\u00a0recordings';
                    const box = e => {
                        const r = e.getBoundingClientRect();
                        return { mid: r.top + r.height / 2, height: r.height };
                    };
                    return {
                        row: box(row), name: box(row.querySelector('.name')),
                        count: box(row.querySelector('.count')), caret: box(row.lastElementChild),
                    };
                }""",
                name,
            )
            if name.startswith("Berlin") and boxes["name"]["height"] <= boxes["count"]["height"]:
                failures.append(f"{kind} compact: the long test name does not wrap")
            for part in ("count", "caret"):
                if abs(boxes[part]["mid"] - boxes["row"]["mid"]) > 1:
                    failures.append(f"{kind} compact {name}: {part} is not vertically centred: {boxes}")
    page.close()


def check_people(context, base, failures):
    """Each sort sets its sections, Today holds the row's people once, and a line opens the person page."""
    for kind, noun in (("composers", "works?"), ("performers", "recordings?")):
        # A no-break space holds each number to its word.
        facts = re.compile(rf"((born\xa0)?\d{{3,4}}(–\d{{3,4}})?, )?(.+, )?\d+\xa0{noun}")
        page = context.new_page()

        def read(query, kind=kind, page=page):
            page.goto(f"{base}list.html?kind={kind}{query}", wait_until="load")
            page.wait_for_selector(".scroll .row")
            return page.evaluate(PEOPLE)

        everyone = None
        for sort in ("az", "best", "heard"):
            for today in (False, True):
                where = f"{kind} {sort}{' today' if today else ''}"
                shown = read(f"&sort={sort}" + ("&state=today" if today else ""))
                rows = [row for section in shown["sections"] for row in section]
                names = [row["name"] for row in rows]
                everyone = everyone or set(names)
                if len(names) != len(set(names)) or set(names) != everyone:
                    failures.append(f"{where}: the sections must hold each person once")
                counts = (
                    f": {len(shown['sections'][0])}\xa0Today, {len(shown['sections'][1])}\xa0All others"
                    if today
                    else ""
                )
                if not shown["sentence"].startswith(f"{len(names)}\xa0{kind.title()}{counts}; sorted by "):
                    failures.append(f"{where}: the sentence reads '{shown['sentence']}'")
                bad = [row for row in rows if not facts.fullmatch(row["facts"])]
                if bad:
                    failures.append(f"{where}: a facts line is wrong: {bad[:3]}")
                heads = shown["heads"]
                if today and heads[:1] != ["Today"]:
                    failures.append(f"{where}: Today must lead: {heads}")
                # Every sort is one flat list: only Today splits the page.
                if heads != (["Today", "All others"] if today else []):
                    failures.append(f"{where}: one flat list expected, with Today and All others only: {heads}")
                if today and len(shown["sections"][0]) != 9:
                    failures.append(f"{where}: Today holds as many people as the row: {len(shown['sections'][0])}")
        if kind == "performers":
            # Composer is a role. Hans Zender composes on one recording and conducts another, and the count
            # names only the recording that he performs on.
            lines = {row["name"]: row["facts"] for section in read("&find=zender")["sections"] for row in section}
            if lines.get("Hans Zender") != "1936–2019, Composer, Conductor, 1\xa0recording":
                failures.append(f"{kind}: Hans Zender must read Composer, Conductor and 1 recording: {lines}")
            # A rich line matches its facts line too: a role finds every person who shows it.
            rows = [row for section in read("&find=conductor")["sections"] for row in section]
            if not rows or any("Conductor" not in row["facts"] for row in rows):
                failures.append(f"{kind}: find 'conductor' must show the people whose line reads Conductor: {rows[:3]}")
            # A compact line and a face show the name only, so a role finds nobody there, and a name still matches.
            for form in ("compact", "grid"):
                for find, expected in (("conductor", 0), ("zender", 1)):
                    page.goto(f"{base}list.html?kind={kind}&form={form}&find={find}", wait_until="load")
                    page.wait_for_selector(".conditions")
                    shown = page.locator(".scroll .row.compact, .scroll .cell").count()
                    if shown != expected:
                        failures.append(f"{kind} {form}: find '{find}' must show {expected} people, not {shown}")
        find_copy(page, f"{base}list.html?kind={kind}", "en", kind, failures)
        # The count of a line does not match.
        page.goto(f"{base}list.html?kind={kind}&find={noun[:-1]}", wait_until="load")
        page.wait_for_selector(".conditions")
        if page.locator(".scroll .row").count():
            failures.append(f"{kind}: find '{noun[:-1]}' must not match the count of a line")
        for form in ("compact", "grid"):
            for today in (False, True):
                where = f"{kind} {form}{' today' if today else ''}"
                page.goto(f"{base}list.html?kind={kind}&form={form}" + ("&state=today" if today else ""))
                page.wait_for_selector(".scroll .row.compact, .scroll .cell")
                shown = page.evaluate(FORM)
                lines = shown["lines"]
                if shown["rich"] or not lines or len({line["label"] for line in lines}) != len(lines):
                    failures.append(f"{where}: each person must show once, in this form only")
                if shown["heads"] != (["Today", "All others"] if today else []):
                    failures.append(
                        f"{where}: one flat list expected, with Today and All others only: {shown['heads']}"
                    )
                if form == "compact" and any(
                    line["faces"] or not re.search(r"\d+\xa0\w+$", line["text"]) for line in lines
                ):
                    failures.append(f"{where}: a compact line holds the name and the count only")
                if form == "grid" and any(line["faces"] != 1 for line in lines):
                    failures.append(f"{where}: a grid shows one face per name")
            # The text size category sets the grid columns: three up to xxxLarge, two at AX1 and AX2, one from AX3.
            for size, columns in (("large", 3), ("xxxLarge", 3), ("AX1", 2), ("AX5", 1)):
                page.goto(f"{base}list.html?kind={kind}&form={form}&state=today&size={size}")
                page.wait_for_selector(".scroll .row.compact, .scroll .cell")
                shown = page.evaluate(FORM)
                if shown["wide"]:
                    failures.append(f"{kind} {form} {size}: text leaves its box: {shown['wide'][:3]}")
                if form == "grid" and any(line["columns"] != min(columns, line["cells"]) for line in shown["lines"]):
                    failures.append(f"{kind} grid {size}: {columns} faces across expected")
        # The title of a random Library row carries the row's people; a link tile carries none.
        page.goto(f"{base}library.html?rows={kind},links", wait_until="load")
        page.wait_for_selector(".lib-card")
        row_names = page.locator(".lib-name").all_text_contents()
        page.locator(".lib-head").tap()
        page.wait_for_url("**/list.html?**")
        page.wait_for_selector(".section-head.fold")
        shown = page.evaluate(PEOPLE)
        first = [row["name"] for row in shown["sections"][0]]
        if shown["heads"][:1] != ["Today"] or first != row_names or "sorted by name" not in shown["sentence"]:
            failures.append(f"{kind}: the row title must open Today with the row's people: {first} for {row_names}")
        if kind == "performers":
            page.goto(f"{base}library.html?rows=links", wait_until="load")
            page.locator(".lib-links a", has_text="Performers").tap()
            page.wait_for_url("**/list.html?**")
            page.wait_for_selector(".scroll .row")
            if page.evaluate(PEOPLE)["heads"]:
                failures.append(f"{kind}: a link tile must open the page whole, without Today")
        # A line opens the person page, and Back returns to the list.
        read("")
        url = page.url
        line = page.locator(".scroll .row").first
        name = line.locator(".main > :first-child").text_content()
        line.tap()
        page.wait_for_url("**/person.html?**")
        page.wait_for_selector(".person-head h1")
        back = page.locator(".nav .back")
        if page.locator(".person-head h1").text_content() != name or back.get_attribute("aria-label") != kind.title():
            failures.append(f"{kind}: a line must open the page of {name} with Back to {kind.title()}")
        back.tap()
        page.wait_for_url(url)
        for size, view in ((size, view) for size in ("large", "AX3", "AX5") for view in ("state=today", "sort=heard")):
            wide = read(f"&{view}&size={size}")["wide"]
            if wide:
                failures.append(f"{kind} {view} {size}: text leaves its box: {wide[:3]}")
        page.close()


MEDIA = """() => ({
    heads: [...document.querySelectorAll('.scroll .section-head')].map(e => e.textContent),
    items: [...document.querySelectorAll('.scroll .list > .row, .scroll .cover-cell')].map(e => {
        const url = new URL(e.href);
        return {
            id: url.searchParams.get('album') || url.searchParams.get('recording'),
            name: e.getAttribute('aria-label').split(/, (?:Favourite|Not a favourite|Favorit|Kein Favorit), /)[0],
            cell: e.matches('.cover-cell'),
            facts: e.querySelector('.main > :last-child, .fact').textContent,
            none: e.querySelectorAll('.cover.none').length,
            columns: new Set([...e.parentElement.children].map(c => Math.round(c.getBoundingClientRect().left))).size,
        };
    }),
    sentence: document.querySelector('.conditions').textContent,
    empty: document.querySelector('.empty')?.textContent ?? null,
    wide: [...document.querySelectorAll('.scroll .row, .scroll .cover-cell, .scroll .cover-cell > *, .page-head > *')]
        .filter(e => e.scrollWidth > e.clientWidth + 1 || e.getBoundingClientRect().right > innerWidth + 1)
        .map(e => e.textContent),
})"""
BY_NAME = "([names, locale]) => [...names].sort((a, b) => a.localeCompare(b, locale))"
# Each page: its noun in English and German, its forms (default first) and its sorts with the sentence words.
MEDIA_PAGES = {
    "albums": {
        "noun": {"en": "Albums", "de": "Alben"},
        "forms": ("grid", "rich"),
        "sorts": {
            "newest": ("date added", "Hinzufügedatum"),
            "az": ("title", "Titel"),
            "year": ("year", "Jahr"),
            "heard": ("last heard", "zuletzt gehört"),
        },
    },
    "recordings": {
        "noun": {"en": "Recordings", "de": "Aufnahmen"},
        "forms": ("rich", "grid"),
        "sorts": {"heard": ("last heard", "zuletzt gehört"), "az": ("work", "Werk")},
    },
}
# The missing state takes the year, the added day and the cover from these albums.
MISSING = {"year": "5KSrHyV4oXTeaRyFx2ysNy", "added": "3sRXU81FuGy6l7QAgVMWan", "cover": "5AhAJ4t6Q9HLhP3fjYHHhh"}


def media_keys():
    """The date of each album and recording that a sort reads, from the sample data."""
    data = json.loads((DESIGN / "specimen/data/specimen.json").read_text())
    sample = json.loads((DESIGN / "specimen/data/library.json").read_text())
    heard = {key: date for key, date in sample["heard"].items()}
    albums = {
        a["id"]: {
            "newest": sample["added"].get(a["id"]),
            "year": a.get("year"),
            "heard": max((d for k, d in heard.items() if k.startswith(a["id"] + "|")), default=None),
        }
        for a in data["albums"]
    }
    return albums, heard


def album_facts(items, albums, facts, where):
    """An album reads lead performer and year, the same in every sort, form, language and text size.

    `facts` keeps the first line read for each album.
    """
    bad = []
    for item in items:
        year, line = albums[item["id"]]["year"], item["facts"]
        wrong_year = year and not (line.endswith(f", {year}") and line != f", {year}")
        if wrong_year or facts.setdefault(item["id"], line) != line:
            bad.append(line)
    return [f"{where}: an album must read lead performer and year: {bad[:3]}"] if bad else []


def check_media(context, base, failures):
    """Each sort and form is one flat list in its order, dates missing last, and the Library ways in reach it.

    An album reads its lead performer and year.
    """
    albums, heard = media_keys()
    facts = {}
    page = context.new_page()

    def read(query):
        page.goto(f"{base}list.html?{query}", wait_until="load")
        page.wait_for_selector(".conditions")
        return page.evaluate(MEDIA)

    for kind, spec in MEDIA_PAGES.items():
        total = None
        for lang in ("en", "de"):
            sorted_by = {"en": "sorted by", "de": "sortiert nach"}[lang]
            for sort, words in spec["sorts"].items():
                for form in spec["forms"]:
                    where = f"{kind} {lang} {sort} {form}"
                    shown = read(f"kind={kind}&lang={lang}&sort={sort}&form={form}")
                    items = shown["items"]
                    ids = [item["id"] for item in items]
                    total = total or len(ids)
                    if shown["heads"]:
                        failures.append(f"{where}: one flat list expected, without headings: {shown['heads']}")
                    if len(set(ids)) != len(ids) or len(ids) != total:
                        failures.append(f"{where}: each item must show once")
                    order = words[0 if lang == "en" else 1]
                    if shown["sentence"] != f"{total}\xa0{spec['noun'][lang]}; {sorted_by} {order}.":
                        failures.append(f"{where}: the sentence reads '{shown['sentence']}'")
                    if any(item["cell"] != (form == "grid") for item in items):
                        failures.append(f"{where}: every item must use the {form} form")
                    bad = [i["facts"] for i in items if not i["facts"] or re.search(r"^, |, $|, ,", i["facts"])]
                    if bad:
                        failures.append(f"{where}: a facts line leaves a gap: {bad[:3]}")
                    if kind == "albums":
                        failures += album_facts(items, albums, facts, where)
                    undated = items
                    if sort != "az":
                        keys = [albums[i][sort] if kind == "albums" else heard.get(i) for i in ids]
                        dated = [k for k in keys if k]
                        undated = items[len(dated) :]
                        if dated != sorted(dated, reverse=True) or keys[len(dated) :] != [None] * len(undated):
                            failures.append(f"{where}: the newest must lead and missing dates must follow")
                    names = [item["name"] for item in undated]
                    if names != page.evaluate(BY_NAME, [names, lang]):
                        failures.append(f"{where}: A to Z expected: {names[:3]}")
        # The text size category sets the columns: two covers up to AX2, one from AX3. No text leaves its box.
        for size, columns in (("large", 2), ("AX2", 2), ("AX3", 1), ("AX5", 1)):
            for form, lang in ((form, lang) for form in spec["forms"] for lang in ("en", "de")):
                where = f"{kind} {lang} {form} {size}"
                shown = read(f"kind={kind}&form={form}&size={size}&lang={lang}")
                if shown["wide"]:
                    failures.append(f"{where}: text leaves its box: {shown['wide'][:3]}")
                if form == "grid" and {item["columns"] for item in shown["items"]} != {columns}:
                    failures.append(f"{where}: {columns} covers across expected")
                if kind == "albums":
                    failures += album_facts(shown["items"], albums, facts, where)
        for lang, empty, none in (("en", "No matches", f"No {kind} yet"), ("de", "Keine Treffer", "Noch keine")):
            if not (read(f"kind={kind}&lang={lang}&find=zzzz")["empty"] or "").startswith(empty):
                failures.append(f"{kind} {lang}: no-match state must read {empty}")
            if not (read(f"kind={kind}&lang={lang}&state=empty")["empty"] or "").startswith(none):
                failures.append(f"{kind} {lang}: empty state must read {none}")
        for lang in ("en", "de"):
            find_copy(page, f"{base}list.html?kind={kind}", lang, kind, failures)
        # A rich line and a cover cell both show the facts line, so find matches it in both forms: the last word of
        # the first name in a line finds an item without it in its title.
        items = read(f"kind={kind}&form=rich&sort=az")["items"]
        first = next((i for i in items if i["facts"].split(", ")[0].split()[-1].lower() not in i["name"].lower()), None)
        if first is None:
            failures.append(f"{kind}: no item has a facts word outside its title, so find on facts is unchecked")
            continue
        word = first["facts"].split(", ")[0].split()[-1]
        for form in spec["forms"]:
            found = [i["id"] for i in read(f"kind={kind}&form={form}&find={quote(word)}")["items"]]
            if first["id"] not in found:
                failures.append(f"{kind} {form}: find '{word}' must show '{first['name']}', whose line reads it")
    # Missing dates leave no gap and sort last; a missing cover shows the empty cover.
    lead = facts[MISSING["year"]].removesuffix(f", {albums[MISSING['year']]['year']}")
    for form, lang in (("grid", "en"), ("grid", "de"), ("rich", "de"), ("rich", "en")):
        shown = read(f"kind=albums&state=missing&sort=year&form={form}&lang={lang}")
        by_id = {item["id"]: item for item in shown["items"]}
        if shown["items"][-1]["id"] != MISSING["year"] or by_id[MISSING["year"]]["facts"] != lead:
            failures.append(f"albums missing {lang} {form}: an album without a year must sort last and read '{lead}'")
    if shown["items"][0]["none"] or not by_id[MISSING["cover"]]["none"]:
        failures.append("albums missing: only an album without a cover shows the empty cover")
    if read("kind=albums&state=missing")["items"][-1]["id"] != MISSING["added"]:
        failures.append("albums missing: an album without an added day must sort last under Newest added")
    # Recently added opens Albums, Recently heard opens Recordings, and the Albums tile opens Albums whole.
    for title, kind, sentence in (
        ("Recently added", "albums", "sorted by date added"),
        ("Recently heard", "recordings", "sorted by last heard"),
        ("Albums", "albums", "sorted by date added"),
    ):
        page.goto(f"{base}library.html?rows=added,heard,links", wait_until="load")
        page.wait_for_selector(".lib-card")
        link = (
            page.locator(".lib-links a", has_text=title)
            if title == "Albums"
            else page.locator(".lib-head", has_text=title)
        )
        link.first.tap()
        page.wait_for_url("**/list.html?**")
        page.wait_for_selector(".conditions")
        shown = page.evaluate(MEDIA)
        if (
            f"kind={kind}" not in page.url
            or sentence not in shown["sentence"]
            or shown["heads"]
            or shown["items"][0]["cell"] != (kind == "albums")
        ):
            failures.append(f"{title}: must open {kind} in its standard settings: {shown['sentence']}")
    # Favourites has its own sorts, so a cover sort stays behind, also one that both pages name.
    read("kind=albums&sort=heard&form=rich")
    open_menu(page)
    page.locator("#specimen-menu").get_by_label("Review state", exact=True).select_option("favourites")
    apply_states(page)
    page.wait_for_url("**state=favourites**")
    page.wait_for_selector(".conditions a")
    sentence = page.locator(".conditions").text_content()
    if not sentence.endswith("sorted by name."):
        failures.append(f"favourites from albums: the sentence reads '{sentence}'")
    # A line opens its album or recording page.
    for kind, param in (("albums", "album"), ("recordings", "recording")):
        read(f"kind={kind}")
        page.locator(".scroll .list > .row, .scroll .cover-cell").first.tap()
        page.wait_for_url("**/player.html?**")
        if f"{param}=" not in page.url:
            failures.append(f"{kind}: a line must open its {param} page: {page.url}")
    page.close()


def chronology_scrub(page, name, failures, start=None):
    """Drags sideways until the pick label names `name`, and holds the finger down.

    The drag begins at the composer in the middle, or in the overview at the line nearest to the finger."""
    box = page.locator(".chart").bounding_box()
    x, y = start or (box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
    side = page.evaluate(
        """([name, x]) => {
            const lines = [...document.querySelectorAll('.chart .line[data-key^="line:"]')];
            const at = name => lines.findIndex(n => n.dataset.key === 'line:' + name);
            const off = n => Math.abs(n.getBoundingClientRect().x + n.offsetWidth / 2 - x);
            const focus = at(document.querySelector('.chrono-head h1').textContent);
            const near = lines.indexOf(lines.toSorted((a, b) => off(a) - off(b))[0]);
            return Math.sign(at(name) - (focus < 0 ? near : focus));
        }""",
        [name, x],
    )
    label = page.locator(".pick-label.on")
    page.mouse.move(x, y)
    page.mouse.down()
    if not side:
        # Out and back again: the drag is on, and the way is zero.
        page.mouse.move(x + 30, y, steps=4)
        page.mouse.move(x, y, steps=4)
    for way in range(3, 400, 3) if side else ():
        page.mouse.move(x + side * way, y)
        if label.count() and label.text_content() == name:
            break
    page.wait_for_timeout(200)
    if label.text_content() != name:
        failures.append(f"chronology: scrub did not pick {name}")


def chronology_cancel(page):
    page.locator(".chart").dispatch_event("pointercancel")
    page.mouse.up()
    rest(page)


def check_chronology(context, base, failures):
    """A scrub keeps playing tint, enlarges picked dots, and preserves the chart's layer order."""
    page = context.new_page()
    focus, playing, picked = "Felix Mendelssohn", "Ludwig van Beethoven", "Frédéric Chopin"

    # Favourite dots keep their accent and layer; check_chronology_favourites checks them.
    def marks(name):
        return page.locator(".chart .line, .chart .dot").evaluate_all(
            """(nodes, name) => nodes.filter(n => !n.matches('.favourite, .unseen:not(.line.picked)') &&
                (n.dataset.key === 'line:' + name ||
                n.dataset.key === 'linea:' + name || n.dataset.key.startsWith('dot:' + name + '|'))).map(n => {
                    const s = getComputedStyle(n);
                    return {dot: n.matches('.dot'), marked: n.matches('.marked'), width: s.width,
                        colour: s.backgroundColor, ring: s.boxShadow, opacity: s.opacity, layer: +s.zIndex};
                })""",
            name,
        )

    def scrub(name, start=None):
        chronology_scrub(page, name, failures, start)

    def cancel():
        chronology_cancel(page)

    for theme, contrast, accent, _, side in MODES:
        settings = f"theme={theme}&contrast={contrast}&accent={accent}&side={side}"
        for level in ("composer", "overview"):
            page.goto(
                f"{base}chronology.html?composer={focus}&level={level}&playing=recording&{settings}",
                wait_until="load",
            )
            page.wait_for_selector(".chart .line.playing")
            rest(page)
            # The overview marks the last opened composer, independently of what plays.
            if level == "overview":
                page.evaluate("name => K.store('chronology', name)", focus)
                page.reload(wait_until="load")
                page.wait_for_selector(".chart .line.last")
                rest(page)
            where = f"chronology {level} {theme}/{contrast}/{accent}/{side}"
            before = marks(picked)
            selected = marks(focus)
            tint = marks(playing)[0]["colour"]
            if not all(m["layer"] == 1 for m in selected):
                failures.append(f"{where}: focus or last opened must lie over other composers")
            if not all(m["layer"] == 0 for m in before):
                failures.append(f"{where}: an unselected contemporary must use the lowest layer")
            scrub(picked)
            for m in marks(picked):
                reference = next(s for s in selected if s["dot"] == m["dot"] and not s["marked"])
                if m["layer"] != 2 or m["colour"] != reference["colour"]:
                    failures.append(f"{where}: picked marks must lie over focus and use its ink")
                if m["dot"] and (m["width"], m["ring"]) != (reference["width"], reference["ring"]):
                    failures.append(f"{where}: picked dots must have focus size and ring")
                if not m["dot"] and (m["width"] != "6px" or m["opacity"] != "1"):
                    failures.append(f"{where}: the picked line must be bold and undimmed")
            if not all(m["layer"] == 3 for m in marks(playing)):
                failures.append(f"{where}: playing marks must lie above the picked marks")
            cancel()
            if marks(picked) != before:
                failures.append(f"{where}: cancelling a scrub must restore the contemporary's marks")
            scrub(playing)
            for m in marks(playing):
                if m["layer"] != 3 or (not m["marked"] and m["colour"] != tint):
                    failures.append(f"{where}: scrubbing the playing composer must keep its tint and top layer")
                if m["dot"] and not m["marked"]:
                    reference = next(s for s in selected if s["dot"] and not s["marked"])
                    if (m["width"], m["ring"]) != (reference["width"], reference["ring"]):
                        failures.append(f"{where}: picked playing dots must have focus size and ring")
            cancel()
            if level == "composer":
                row = page.locator(".wrow").nth(
                    page.locator(".wrow").evaluate_all("nodes => nodes.findIndex(n => n._spec.works.length === 1)")
                )
                row_box = row.bounding_box()
                content = row.inner_html()
                scrub(focus, (row_box["x"] + row_box["width"] / 2, row_box["y"] + row_box["height"] / 2))
                if row.inner_html() != content or page.locator(".chart button").count():
                    failures.append(f"{where}: a sideways drag over a single work must scrub without swipe actions")
                if not page.evaluate("""() => {
                    const layer = part => +getComputedStyle(document.querySelector('.chart ' + part)).zIndex;
                    return layer('.rows') > layer('.lanes');
                }"""):
                    failures.append(f"{where}: work rows must lie above all marks")
                page.mouse.up()
                rest(page)
                if page.locator(".chrono-head h1").text_content() != focus or page.locator(".picked").count():
                    failures.append(f"{where}: release must focus the picked composer and clear its scrub state")
    page.close()


# Whether the dot of a key shows in the favourite accent.
OVERVIEW_DOT = """key => {
    const n = document.querySelector(`.chart .dot[data-key="${CSS.escape(key)}"]`);
    if (!n) return false;
    const probe = document.createElement('div');
    probe.style.background = 'var(--color-favourite)';
    document.body.append(probe);
    const favourite = getComputedStyle(probe).backgroundColor;
    probe.remove();
    return getComputedStyle(n).backgroundColor === favourite;
}"""


def check_chronology_favourites(context, base, failures):
    """A favourite dot keeps its accent and lies over the dots of its year, unless a playing mark covers it."""
    chopin, beethoven, mendelssohn = "Frédéric Chopin", "Ludwig van Beethoven", "Felix Mendelssohn"
    # The first of seven works of 1841 in library order: without the stacking rule, six dots would cover it.
    mazurka = f"{chopin}|Mazurka in A minor, KK IIb/4"
    ninth, fifth = f"{beethoven}|Symphony No. 9 in D minor, Op. 125", f"{beethoven}|Symphony No. 5 in C minor, Op. 67"
    vivaldi = 'Antonio Vivaldi|Violin Concerto in E major, Op. 8 No. 1, RV 269 "Spring"'
    # Not a default favourite: the shared-state check favourites it on its work page.
    creation = "Joseph Haydn|Die Schöpfung, Hob. XXI:2"

    def dot(page, work):
        """The dot's colour and whether it is the topmost dot at its centre, with the colours of the dots under it."""
        return page.evaluate(
            """key => {
                const n = document.querySelector(`.chart .dot[data-key="${CSS.escape(key)}"]`);
                if (!n) return null;
                const r = n.getBoundingClientRect();
                const under = document.elementsFromPoint(r.x + r.width / 2, r.y + r.height / 2)
                    .filter(e => e.matches('.chart .dot'));
                const probe = document.createElement('div');
                probe.style.background = 'var(--color-favourite)';
                document.body.append(probe);
                const favourite = getComputedStyle(probe).backgroundColor;
                probe.remove();
                return {colour: getComputedStyle(n).backgroundColor, favourite, top: under[0] === n,
                    others: under.slice(1).map(e => getComputedStyle(e).backgroundColor)};
            }""",
            "dot:" + work,
        )

    def accent(page, where, work):
        d = dot(page, work)
        if d is None:
            failures.append(f"{where}: the favourite dot of {work} is missing")
            return
        if d["colour"] != d["favourite"]:
            failures.append(f"{where}: a favourite dot must use the favourite accent, not {d['colour']}")
        if not d["top"]:
            failures.append(f"{where}: a favourite dot must lie over the other dots of its year")
        if not d["others"] or d["favourite"] in d["others"]:
            failures.append(f"{where}: the other works of 1841 must lie under the favourite in their own ink")

    def open_chart(page, composer, settings, level="composer"):
        page.goto(f"{base}chronology.html?composer={quote(composer)}&level={level}&{settings}", wait_until="load")
        page.wait_for_selector(".chart .wrow" if level == "composer" else ".chart.overview")
        rest(page)

    for theme, contrast, accent_name, _, side in MODES:
        for lang, size in (("en", "large"), ("de", "AX5")):
            settings = (
                f"theme={theme}&contrast={contrast}&accent={accent_name}&side={side}"
                f"&lang={lang}&size={size}&playing=recording"
            )
            mode = f"{theme}/{contrast}/{accent_name}/{side}/{lang}/{size}"
            # Each page starts with the default favourites: they live in the page's session storage.
            page = context.new_page()

            open_chart(page, chopin, settings)
            where = f"chronology favourite focus {mode}"
            accent(page, where, mazurka)
            chronology_scrub(page, chopin, failures)
            accent(page, f"{where} scrubbing", mazurka)
            chronology_cancel(page)
            accent(page, f"{where} after cancel", mazurka)

            open_chart(page, mendelssohn, settings)
            where = f"chronology favourite contemporary {mode}"
            accent(page, where, mazurka)
            chronology_scrub(page, chopin, failures)
            accent(page, f"{where} scrubbing", mazurka)
            chronology_cancel(page)
            accent(page, f"{where} after cancel", mazurka)
            chronology_scrub(page, chopin, failures)
            page.mouse.up()
            rest(page)
            accent(page, f"{where} after release", mazurka)

            # Beethoven plays: the favourite accent covers his tint, and only the playing work's mark covers the accent.
            open_chart(page, beethoven, settings)
            for phase in ("", " scrubbing"):
                where = f"chronology favourite playing{phase} {mode}"
                if phase:
                    chronology_scrub(page, beethoven, failures)
                d = dot(page, ninth)
                if d is None or d["colour"] != d["favourite"]:
                    failures.append(f"{where}: a favourite dot on the playing line must use the favourite accent")
                d = dot(page, fifth)
                if d is None or d["colour"] == d["favourite"]:
                    failures.append(f"{where}: the playing work's mark must cover its favourite accent")
            chronology_cancel(page)

            # Chopin plays: his tinted dots of 1841 stay under the favourite one.
            open_chart(page, chopin, settings.replace("playing=recording", "playing=album"))
            for phase in ("", " scrubbing"):
                where = f"chronology favourite of the playing composer{phase} {mode}"
                if phase:
                    chronology_scrub(page, chopin, failures)
                if not page.locator(f'.chart .line.playing[data-key="line:{chopin}"]').count():
                    failures.append(f"{where}: Chopin does not play")
                accent(page, where, mazurka)
            chronology_cancel(page)

            # The overview draws the favourite dots only, in the accent, on their composer's line at their year.
            open_chart(page, chopin, settings, "overview")
            where = f"chronology favourite overview {mode}"
            for work in (mazurka, ninth, vivaldi):
                if not page.evaluate(OVERVIEW_DOT, "dot:" + work):
                    failures.append(f"{where}: the favourite dot of {work} is missing or not in the accent")
            if page.locator(".chart .dot:not(.favourite, .unseen)").count():
                failures.append(f"{where}: the overview draws only favourite dots")
            page.close()

    # A favourite set on a work page shows on Chronology at once: after Back, and from a frame over the chart.
    page = context.new_page()
    open_chart(page, "Joseph Haydn", "lang=en")
    page.locator(".chart .wrow", has_text="Die Schöpfung").click()
    page.wait_for_url("**/work.html**")
    page.click("button[aria-label='Favourite work']")
    page.click("button.back")
    page.wait_for_url("**/chronology.html**")
    page.wait_for_selector(".chart .wrow")
    rest(page)
    if not page.evaluate(OVERVIEW_DOT, "dot:" + creation):
        failures.append("chronology favourite shared: a work favourited on its work page has no accent dot after Back")
    # The timeline of the frame lies over the nav bar of a headless page.
    page.evaluate("() => document.querySelector('.nav .actions button').click()")
    rest(page)
    if not page.evaluate(OVERVIEW_DOT, "dot:" + creation):
        failures.append("chronology favourite shared: a work favourited on its work page has no accent dot in All")
    page.evaluate(
        """work => {
            const frame = document.createElement('iframe');
            frame.id = 'favourite-frame';
            frame.src = 'work.html?work=' + encodeURIComponent(work);
            document.body.append(frame);
        }""",
        creation,
    )
    page.frame_locator("#favourite-frame").locator("button[aria-label='Favourite work']").dispatch_event("click")
    rest(page)
    if page.evaluate(OVERVIEW_DOT, "dot:" + creation):
        failures.append("chronology favourite shared: a favourite removed in a frame still shows its accent dot")
    page.close()


# Measures the chart in one frame. The first look remembers every mark, so that a later one finds a mark that is gone.
# The axis gives the place of each year, and every line and dot must stand where the axis puts it.
# The rows stand there at rest only: they fade at their final place.
CHART = """() => {
    const box = n => n.getBoundingClientRect();
    const all = s => [...document.querySelectorAll('.chart ' + s)];
    const middle = n => box(n).y + box(n).height / 2;
    const composers = [...K.M.composers.values()].filter(c => c.facts?.born);
    const marks = all('.tick, .line, .dot, .band, .band-label');
    window.known ??= new Set(marks);
    const ticks = all('.tick').map(n => [+n.textContent, middle(n)]);
    const [a, b] = [ticks[0], ticks.at(-1)];
    const Y = year => a[1] + (year - a[0]) * (b[1] - a[1]) / (b[0] - a[0]);
    const off = ticks.map(([year, y]) => Math.abs(y - Y(year)));
    const lanes = [];
    const at = key => document.querySelector(`.chart [data-key="${CSS.escape(key)}"]`);
    composers.sort((a, b) => a.facts.born - b.facts.born || a.name.localeCompare(b.name));
    for (const c of composers) {
        const line = at('line:' + c.name), active = at('linea:' + c.name), r = box(line), x = r.x + r.width / 2;
        lanes.push(x);
        off.push(Math.abs(r.y - Y(c.facts.born)), Math.abs(r.bottom - Y(c.facts.died || 2025)));
        if (active) off.push(Math.abs(box(active).y - Y(c.facts.activeFrom)), Math.abs(box(active).bottom - r.bottom));
        for (const w of c.works) {
            if (!w.year) continue;
            const dot = at('dot:' + w.id), d = box(dot);
            off.push(Math.abs(middle(dot) - Y(w.year)), Math.abs(d.x + d.width / 2 - x));
        }
    }
    const pitch = (lanes.at(-1) - lanes[0]) / (lanes.length - 1);
    lanes.forEach((x, i) => off.push(Math.abs(x - lanes[0] - i * pitch)));
    const rows = all('.wrow'), late = [0];
    for (const row of rows) {
        const { works, pushed } = row._spec;
        const c = works[0].year && composers.find(c => c.name === works[0].composer);
        // A row that no other row pushes stands at the height of its dot. A date outside the life stands at its edge.
        const { year } = works[0];
        if (c && works.length === 1 && !pushed && year >= c.facts.born && year <= (c.facts.died || 2025))
            late.push(Math.abs(middle(row) - Y(year)));
    }
    const chart = box(document.querySelector('.chart'));
    return {
        edges: [chart.y, chart.bottom],
        off: Math.max(...off), late: Math.max(...late), lane: lanes[0], pitch, top: Y(1800), decade: Y(1810) - Y(1800),
        moving: !!document.querySelector('.chart.moving'),
        lost: [...window.known].filter(n => !n.isConnected).length,
        added: marks.filter(n => !window.known.has(n)).length,
        text: [...new Set([...rows, ...all('.tick')].map(n => n.classList[0] + box(n).height.toFixed(2)))].sort(),
        works: [...new Set(rows.map(n => n._spec.works[0].composer))],
        seen: +getComputedStyle(document.querySelector('.chart .rows')).opacity,
        faint: rows.filter(n => getComputedStyle(n).opacity !== '1').length,
        rows: rows.map(n => [n.textContent, box(n).x, box(n).y]),
        name: document.querySelector('.chrono-head h1').textContent,
        label: document.querySelector('.pick-label.on')?.textContent,
    };
}"""
# Everything that shows in the chart and its head, in document order: the place, the ink and the text of each node, and
# the composer whose line or dot it is.
STILL = """() => [document.querySelector('.pick-label.on')?.textContent, [...document.querySelectorAll(
    '.chrono-head, .chrono-head *, .chart, .chart *')].map(n => {
    const r = n.getBoundingClientRect(), s = getComputedStyle(n), [, kind, name] =
        /^(line|linea|dot):([^|]*)/.exec(n.dataset.key || '') || [];
    const round = sizes => sizes.map(size => +size.toFixed(2));
    return {
        of: name || null,
        // A picked line grows wider and a picked dot larger around the same middle.
        place: round([r.x + r.width / 2, r.y + r.height / 2, ...(kind === 'dot' ? [] : [r.height])]),
        look: [...round([r.width, r.height]), s.opacity, s.color, s.backgroundColor, s.boxShadow, s.zIndex],
        text: n.children.length ? null : n.textContent,
    };
})]"""
AGAIN = "() => document.querySelector('.tabbar a.on').click()"
FRAME = 16


def check_chronology_motion(context, base, failures):
    """The chart moves between composers as one picture. The check moves the clock, so every run has the same frames."""
    page = context.new_page()
    page.clock.install()

    def open_chart(query):
        page.goto(f"{base}chronology.html?playing=recording&{query}", wait_until="load")
        for _ in range(100):
            page.clock.run_for(100)
            if page.locator(".chart .line.focus, .chart .line.playing").count():
                break
        # The clock stands still from here on; only run_for moves it.
        page.clock.pause_at(page.evaluate("() => Date.now() / 1000") + 5)
        page.clock.run_for(1000)
        return page.evaluate(CHART)

    def frames(count):
        looks = []
        for _ in range(count):
            page.clock.run_for(FRAME)
            looks.append(page.evaluate(CHART))
        return looks

    def one_picture(where, before, looks):
        """No mark is replaced, and axis, lanes and dots agree in each frame."""
        sizes = {*before["text"], *looks[-1]["text"]}
        for at, look in enumerate(looks):
            if look["off"] > 0.6:
                failures.append(f"{where}: the marks are {look['off']:.1f} pt apart in frame {at}")
            if look["lost"]:
                failures.append(f"{where}: {look['lost']} marks are gone in frame {at}")
            if look["added"] > looks[0]["added"]:
                failures.append(f"{where}: a mark appears in frame {at}")
            if not set(look["text"]) <= sizes:
                failures.append(f"{where}: text changes its size: {look['text']}")
            if abs(look["pitch"] - before["pitch"]) > 0.01:
                failures.append(f"{where}: the lanes zoom in frame {at}")

    def works_fade(where, looks):
        """The works of one composer leave before those of the next come, and no row moves."""
        for at, (a, b) in enumerate(itertools.pairwise(looks)):
            if len(b["works"]) > 1 or b["faint"]:
                failures.append(f"{where}: the works of {b['works']} show together in frame {at + 1}")
            if a["works"] == b["works"]:
                if a["rows"] != b["rows"]:
                    failures.append(f"{where}: a row moves in frame {at + 1}")
            # The works change where they do not show. Near there the fade runs up to 0.16 in a frame.
            elif (a["works"] and a["seen"] > 0.2) or (b["works"] and b["seen"] > 0.2):
                failures.append(f"{where}: the works change at {a['seen']:.2f} and {b['seen']:.2f}")
        seen = [look["seen"] for look in looks]
        low = seen.index(min(seen))
        if any(b > a for a, b in itertools.pairwise(seen[: low + 1])) or any(
            b < a for a, b in itertools.pairwise(seen[low:])
        ):
            failures.append(f"{where}: the works do not fade out once and in once: {[round(n, 2) for n in seen]}")
        if seen[-1] != 1 or looks[-1]["late"] > 0.6:
            failures.append(f"{where}: the works do not rest at their years")

    def runs_to(where, places):
        """A place only comes closer to its rest and never passes it."""
        end = places[-1]
        gaps = [abs(place - end) for place in places]
        sides = {(place > end) for place in places if abs(place - end) > 0.5}
        if len(sides) > 1 or any(b > a + 0.1 for a, b in itertools.pairwise(gaps)):
            failures.append(f"{where}: does not run straight to its rest: {[round(p) for p in places[::6]]}")

    def until_rest():
        """The frames up to and with the first one at rest."""
        looks = []
        while len(looks) < 90 and (not looks or looks[-1]["moving"]):
            looks += frames(1)
        return looks

    def years_moved(a, b):
        """How far the years at the edges of the window moved from one look to the next, in points."""
        return max(
            abs(a["top"] + (edge - b["top"]) / b["decade"] * a["decade"] - edge) for edge in (*b["edges"], *a["edges"])
        )

    def comes_to_rest(where, looks):
        """The last frames grow slower and slower: the picture never creeps to its rest and then jumps there."""
        if looks[-1]["moving"]:
            failures.append(f"{where}: the chart does not come to rest")
        last = looks[-12:]
        for what, steps in (
            ("years", [years_moved(a, b) for a, b in itertools.pairwise(last)]),
            ("lanes", [abs(b["lane"] - a["lane"]) for a, b in itertools.pairwise(last)]),
        ):
            if any(b > a + 0.5 for a, b in itertools.pairwise(steps)):
                failures.append(f"{where}: the {what} jump at the end: {[round(step, 1) for step in steps]}")

    duration = 735
    pairs = (
        ("a near composer", "Pyotr Ilyich Tchaikovsky", "Antonín Dvořák"),
        ("a far composer", "Giovanni Gabrieli", "Dmitri Shostakovich"),
        ("few to many rows", "Felix Mendelssohn", "Frédéric Chopin"),
        ("a longer life", "Franz Schubert", "Johannes Brahms"),
    )
    for name, start, end in pairs:
        rested = open_chart(f"composer={quote(start)}&to={quote(end)}")
        for way, focus in (("there", end), ("back", start)):
            where = f"chronology motion, {name}, {way}"
            page.evaluate("() => { window.known = null; }")
            before = page.evaluate(CHART)
            page.evaluate(AGAIN)
            first = page.evaluate(CHART)
            # Half time, then the frames after it, then the rest.
            looks = [first, *frames(duration // 2 // FRAME)]
            half = looks[-1]
            looks += until_rest()
            one_picture(where, before, looks)
            works_fade(where, [before, *looks])
            comes_to_rest(where, looks)
            after = looks[-1]
            if after["name"] != focus or page.locator(".chart.moving").count():
                failures.append(f"{where}: the chart does not rest on {focus}")
            if after["off"] > 0.6:
                failures.append(f"{where}: the marks are apart at rest")
            low, high = sorted((before["lane"], after["lane"]))
            if not low < half["lane"] < high:
                failures.append(f"{where}: the chart does not move at half time")
            for part in ("lane", "decade"):
                runs_to(f"{where}, {part}", [look[part] for look in looks])
            if way == "back" and any(abs(after[part] - rested[part]) > 0.5 for part in ("lane", "top", "decade")):
                failures.append(f"{where}: the chart does not return to its place")

    # All to one composer and back: the years travel furthest here.
    def tap_line(name):
        box = page.locator(f'.chart [data-key="line:{name}"]').bounding_box()
        page.mouse.click(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)

    for name in ("Franz Schubert", "Giovanni Gabrieli"):
        open_chart("level=overview")
        for way in ("from All", "to All"):
            where = f"chronology motion, {name}, {way}"
            before = page.evaluate(CHART)
            if way == "from All":
                tap_line(name)
            else:
                page.evaluate("() => document.querySelector('.nav .actions button').click()")
            looks = until_rest()
            works_fade(where, looks)
            comes_to_rest(where, looks)
            # The slide and the zoom have made the same part of their way in each frame.
            ways = [
                [(look[part] - before[part]) / (looks[-1][part] - before[part]) for part in ("lane", "pitch", "decade")]
                for look in looks
            ]
            apart = max(max(way) - min(way) for way in ways)
            if apart > 0.01:
                failures.append(f"{where}: the slide and the zoom are {apart:.0%} of the way apart")
            if max(look["off"] for look in looks) > 0.6:
                failures.append(f"{where}: the marks are apart")
            if looks[-1]["name"] != (name if way == "from All" else "All composers"):
                failures.append(f"{where}: the chart rests on {looks[-1]['name']}")

    # A new target during a motion: the next frame goes on in the old direction, no faster than before.
    before = open_chart(f"composer={quote('Giovanni Gabrieli')}&to={quote('Dmitri Shostakovich')}")
    page.evaluate(AGAIN)
    looks = frames(6)
    page.evaluate(AGAIN)
    looks += frames(60)
    one_picture("chronology motion, a new target", before, looks)
    works_fade("chronology motion, a new target", looks[6:])
    for part in ("lane", "top"):
        steps = [b[part] - a[part] for a, b in itertools.pairwise(looks)]
        if not 0 < steps[5] / steps[4] < 1.1:
            failures.append(f"chronology motion, a new target: {part} loses its speed: {steps[4]:.1f}, {steps[5]:.1f}")
    if looks[-1]["name"] != "Giovanni Gabrieli" or abs(looks[-1]["lane"] - before["lane"]) > 0.5:
        failures.append("chronology motion, a new target: the chart does not rest on it")

    def drag(stops):
        """Drags a finger to each stop, as parts of the chart width, in the frames of the stopped clock.

        It gives back a look at everything after each step, with the label, and the lift."""
        cdp = context.new_cdp_session(page)
        box = page.locator(".chart").bounding_box()
        y = box["y"] + box["height"] / 2
        page.evaluate("""() => {
            window.finger = null;
            addEventListener('pointermove', e => window.finger = e.clientX, { capture: true });
        }""")

        def touch(kind, *places):
            points = [{"x": box["x"] + box["width"] * place, "y": y} for place in places]
            cdp.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": points})

        looks = []
        touch("touchStart", stops[0])
        for stop in stops[1:]:
            page.clock.run_for(FRAME)
            touch("touchMove", stop)
            # The browser hands a move to the page with its own next frame.
            for _ in range(100):
                if abs((page.evaluate("() => window.finger") or 0) - box["x"] - box["width"] * stop) < 1:
                    break
                page.wait_for_timeout(10)
            looks.append(page.evaluate(STILL))
        # The finger rests: nothing goes on by itself.
        page.clock.run_for(FRAME * 30)
        page.wait_for_timeout(100)
        looks.append(page.evaluate(STILL))
        return looks, lambda kind="touchEnd": touch(kind)

    def stands_still(where, looks, before=None):
        """While a finger drags, only the marks of the composer on the label change, and those only their ink."""
        name, rested = before or looks[0]
        held = page.evaluate(CHART)
        picked = {label for label, _ in looks}
        if len(picked) < 3 or None in picked:
            failures.append(f"{where}: the label names {picked}")
        for at, (label, look) in enumerate(looks):
            if len(look) != len(rested):
                failures.append(f"{where}: marks come or go in step {at}")
                continue
            for a, b in zip(rested, look, strict=True):
                own = b["of"] and b["of"] in (label, name)
                if a["place"] != b["place"] or a["text"] != b["text"] or (a["look"] != b["look"] and not own):
                    failures.append(f"{where}: more than the line of {label} changes in step {at}: {a} {b}")
                    break
            bold = [node for node in look if node["of"] == label and node["look"][0] == 6 and node["look"][2] == "1"]
            top, bottom = held["edges"]
            if not any(y - height / 2 < bottom and y + height / 2 > top for _, y, height in (n["place"] for n in bold)):
                failures.append(f"{where}: no bold line of {label} shows in step {at}")

    # A drag across the whole chart, slow and then fast, changes only the highlight and the label. The chart moves on
    # release, in one motion, to the composer of the label. A cancel moves nothing.
    sweep = [0.5, *(0.46 - 0.02 * step for step in range(20)), 0.5, 0.98, 0.3]
    for query, name in ((f"composer={quote('Frédéric Chopin')}", "Frédéric Chopin"), ("level=overview", "All")):
        for lift in ("touchEnd", "touchCancel"):
            where = f"chronology drag, {name}, {lift}"
            before = open_chart(query)
            still = page.evaluate(STILL)
            looks, up = drag(sweep)
            stands_still(where, looks, still)
            held = page.evaluate(CHART)
            if held["moving"]:
                failures.append(f"{where}: the chart moves under the finger")
            up(lift)
            after = [page.evaluate(CHART), *until_rest()]
            if lift == "touchCancel":
                # The ink goes back on the clock of the browser, which the check does not stop.
                page.wait_for_timeout(1000)
                if page.evaluate(STILL) != still:
                    failures.append(f"{where}: a cancel must leave the chart as it was")
                continue
            if name != "All":
                one_picture(where, before, after)
            works_fade(where, after)
            comes_to_rest(where, after)
            runs_to(f"{where}, lane", [look["lane"] for look in after])
            if after[-1]["name"] != held["label"]:
                failures.append(f"{where}: the label says {held['label']}, the chart rests on {after[-1]['name']}")

    # A drag stops a chart that still moves. On release the chart goes on from there.
    for name, query in (
        ("far", f"composer={quote('Giovanni Gabrieli')}&to={quote('Dmitri Shostakovich')}"),
        ("All", "level=overview"),
    ):
        where = f"chronology drag, caught on the way, {name}"
        open_chart(query)
        if name == "All":
            tap_line("Franz Schubert")
        else:
            page.evaluate(AGAIN)
        frames(5)
        # A chart on its way from All has its first lines in the middle, so only a drag to the right finds more.
        way = 1 if name == "All" else -1
        looks, up = drag([0.5, *(0.5 + way * (0.04 + 0.03 * step) for step in range(12))])
        stands_still(where, looks)
        held = page.evaluate(CHART)
        up()
        after = [held, *until_rest()]
        works_fade(where, after)
        comes_to_rest(where, after)
        if after[-1]["name"] != held["label"]:
            failures.append(f"{where}: the label says {held['label']}, the chart rests on {after[-1]['name']}")

    # Reduce Motion: the new place shows at once and fades in, and the chart stands still under the finger.
    page.emulate_media(reduced_motion="reduce")
    before = open_chart(f"composer={quote('Felix Mendelssohn')}&to={quote('Frédéric Chopin')}")
    still = page.evaluate(STILL)
    looks, up = drag(sweep)
    stands_still("chronology Reduce Motion", looks, still)
    up("touchCancel")
    page.evaluate("() => { window.known = null; }")
    page.evaluate(AGAIN)
    at_once = page.evaluate(CHART)
    fades = page.evaluate("() => document.querySelector('.chart').getAnimations().length")
    looks = frames(5)
    if not fades or any(look["lane"] != at_once["lane"] or look["top"] != at_once["top"] for look in looks):
        failures.append("chronology Reduce Motion: the new place must show at once with a fade")
    page.close()


# Moves a finger that is down point by point to a place, and notes what the label names after each move that shows it.
# The label stands over the bold line, on the screen.
WAY = """([from, to, y]) => {
    const chart = document.querySelector('.chart'), looks = [], side = Math.sign(to - from);
    for (let x = from + side; x !== to + side; x += side) {
        chart.dispatchEvent(new PointerEvent('pointermove', { pointerId: window.finger, clientX: x, clientY: y }));
        const label = document.querySelector('.pick-label.on');
        if (!label) continue;
        const r = label.getBoundingClientRect(), line = chart.querySelector('.line.picked').getBoundingClientRect();
        const middle = line.x + line.width / 2, edge = Math.min(r.left, innerWidth - r.right);
        const over = Math.abs(r.x + r.width / 2 - middle) < 1 || (edge < 12 && r.left < middle && middle < r.right);
        looks.push([x, label.textContent, edge >= 0 && over]);
    }
    return looks;
}"""
# The composers whose lines show in the chart, from left to right, with the place of each line.
SHOWN = """() => {
    const chart = document.querySelector('.chart').getBoundingClientRect();
    const clip = getComputedStyle(document.querySelector('.chart .lanes')).clipPath.match(/[\\d.]+/g);
    const right = +(clip[1] ?? 0), left = +(clip[3] ?? right);
    return [...document.querySelectorAll('.chart .line[data-key^="line:"]')].map(n => {
        const r = n.getBoundingClientRect();
        return [n.dataset.key.slice(5), r.x + r.width / 2, r.bottom > chart.top && r.top < chart.bottom];
    }).filter(([, x, shows]) => shows && x > chart.left + left && x < chart.right - right);
}"""


def check_chronology_way(browser, base, failures):
    """The way of the finger picks the composer: the same to both sides, and the last one comes before the edge."""
    # A name, the query, and the starts of the drag as parts of the screen width.
    cases = [
        (name, f"composer={quote(name)}", (0.5, 0.35, 0.65))
        for name in ("Frédéric Chopin", "Giovanni Gabrieli", "Hans Zender", "Heinrich Schütz", "Igor Stravinsky")
    ]
    cases += [("All", "level=overview", (0.5, 0.65)), ("All, left", "level=overview&side=left", (0.5, 0.65))]
    for width, height in ((375, 812), (440, 956)):
        context = browser.new_context(**{**PHONE, "viewport": {"width": width, "height": height}})
        fixture_images(context)
        page = context.new_page()
        for name, query, starts in cases:
            page.goto(f"{base}chronology.html?playing=recording&{query}", wait_until="load")
            page.wait_for_selector(".chart .line.focus, .chart .line.playing")
            rest(page)
            shown = page.evaluate(SHOWN)
            names = [line[0] for line in shown]
            box = page.locator(".chart").bounding_box()
            y = box["y"] + box["height"] / 2
            page.evaluate(
                "() => addEventListener('pointerdown', e => { window.finger = e.pointerId; }, { capture: true })"
            )
            for part in starts:
                x = round(width * part)
                where = f"chronology way, {name}, {width} pt, from {x}"
                near = min(range(len(shown)), key=lambda i: abs(shown[i][1] - x))
                begin = near if name.startswith("All") else names.index(name)
                # The points of the way at which each next composer is picked, on each side.
                turns = {}
                for side, last in ((-1, begin), (1, len(names) - 1 - begin)):
                    page.mouse.move(x, y)
                    page.mouse.down()
                    end = 1 if side < 0 else width - 1
                    looks = page.evaluate(WAY, [x, end, y])
                    chronology_cancel(page)
                    if not all(good for _, _, good in looks):
                        failures.append(f"{where}: the label must stand over the picked line, on the screen")
                    turns[side] = first = {}
                    for at, label, _ in looks:
                        count = (names.index(label) - begin) * side
                        first.setdefault(count, abs(at - x))
                    # Where the lines are close, the first is picked in the moment in which the drag begins.
                    if first.keys() - {0} != set(range(1, last + 1)):
                        failures.append(f"{where}: side {side} picks {sorted(first)}, not each of {last} composers")
                        continue
                    if not last:
                        continue
                    edge = (x if side < 0 else width - x) - first[last]
                    # From the middle a thumb fits between the last one and the edge. From nearer to an edge it is less.
                    if edge < (44 if part == 0.5 else 24):
                        failures.append(
                            f"{where}: the last composer on side {side} is only {edge:.0f} pt from the edge"
                        )
                    steps = [first[i + 1] - first[i] for i in range(2, last)]
                    if steps and (max(steps) - min(steps) > 1 or min(steps) < 7):
                        failures.append(f"{where}: a composer takes {steps} pt on side {side}")
                both = turns[-1].keys() & turns[1].keys() - {0}
                if any(turns[-1][count] != turns[1][count] for count in both):
                    failures.append(f"{where}: equal ways pick different numbers of composers: {turns}")
        context.close()


# Records the distance of a view below its place in each frame.
FOLLOW = """(selector) => {
    window.way = [];
    const step = (at) => {
        const node = document.querySelector(selector);
        if (!node) return window.way.push(null);
        window.way.push([at, new DOMMatrix(getComputedStyle(node).transform).f]);
        requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
}"""


def check_finger_speed(context, base, failures):
    """The player and the picture go on at the speed of the finger, never pass their place, and rest after a tap."""
    views = (
        ("player", "work.html?playing=recording&overlay=open", ".player-overlay", ".player-overlay .grab", None),
        ("picture", "person.html?picture=open", ".picture-full-body", ".picture-full-image", ".picture-full"),
    )
    # The pull in points, its steps of 16 ms, a last move up, and whether the view leaves.
    pulls = (
        ("a fast short pull", 110, 5, 0, True),
        ("a slow short pull", 60, 30, 0, False),
        ("a throw back", 200, 12, 60, False),
    )
    for name, path, view, grip, ground in views:
        for pull, distance, steps, back, leaves in pulls:
            page = context.new_page()
            page.goto(f"{base}{path}", wait_until="load")
            page.locator(view).wait_for()
            page.evaluate(
                "() => Promise.all(document.getAnimations().filter(a => a.id === 'slide').map(a => a.finished))"
            )
            box = page.locator(grip).bounding_box()
            cdp = context.new_cdp_session(page)
            x, y = box["x"] + box["width"] / 2, box["y"] + min(box["height"] - 8, 200)
            moves = [distance * i / steps for i in range(1, steps + 1)] + [
                distance - back * i / 3 for i in range(1, 4) if back
            ]
            # Fixed event times, so a slow runner does not change the speed of the finger.
            start = time.time()

            def touch(kind, frame, points, *, cdp=cdp, start=start):
                event = {"type": kind, "touchPoints": points, "timestamp": start + frame * 0.016}
                cdp.send("Input.dispatchTouchEvent", event)

            touch("touchStart", 0, [{"x": x, "y": y}])
            for frame, moved in enumerate(moves, 1):
                touch("touchMove", frame, [{"x": x, "y": y + moved}])
            page.evaluate(FOLLOW, ground if leaves and ground else view)
            touch("touchEnd", len(moves), [])
            page.wait_for_timeout(1200)
            where = f"{name}, {pull}"
            if (page.locator(ground or view).count() == 0) != leaves:
                failures.append(f"{where}: {'stays' if leaves else 'leaves'}")
                page.close()
                continue
            way = [step for step in page.evaluate("() => window.way") if step]
            if min(place for _, place in way) < -0.5:
                failures.append(f"{where}: passes its place")
            if leaves:
                # A view that starts from rest has hardly moved after two frames.
                # The clock starts at the last still frame, because a slow runner delivers the lift of the finger late.
                still = next((i for i, (_, place) in enumerate(way) if place != way[0][1]), 1) - 1
                early = next((place for at, place in way if at - way[still][0] >= 40), None)
                if early is None or early - way[0][1] < 15:
                    failures.append(f"{where}: does not go on at the speed of the finger: {way[:5]}")
            elif abs(way[-1][1]) > 0.5:
                failures.append(f"{where}: does not return: {way[-1]}")
            page.close()


# What a step button looks like. Every main button of Onboarding must read the same, and every other button too.
BUTTON_LOOK = """button => {
    const css = getComputedStyle(button);
    const { width, height } = button.getBoundingClientRect();
    return [css.backgroundColor, css.color, css.borderRadius, css.fontSize, css.fontWeight, width, height].join(' ');
}"""


def check_onboarding_buttons(context, base, failures):
    """Every step has one style for the way forward and one for the other choice, and Back after the first step.
    Continue follows the chips, and Settings draws no Onboarding button. The buttons fit every theme and text size."""
    page = context.new_page()
    steps = (
        ("step=welcome", "Connect to Your Server", "Try the Sample Server", None),
        ("step=connect", "Sign In", None, "step=welcome"),
        ("step=filter", "Continue", None, "step=connect"),
        ("step=composer", None, "Or go to Library", "step=filter"),
        ("step=composer&server=sample", None, "Or go to Library", "step=welcome"),
    )
    for look in ("theme=light", "theme=dark", "theme=light&size=AX5", "theme=dark&size=AX5"):
        styles = {"main": set(), "other": set()}
        for step, main, other, back in steps:
            where = f"onboarding {step} {look}"
            page.goto(f"{base}onboarding.html?{step}&{look}", wait_until="load")
            page.wait_for_selector(".step-actions")
            for kind, selector, label in (
                ("main", ".step-actions .capsule.filled", main),
                ("other", ".step-actions .capsule:not(.filled)", other),
            ):
                buttons = page.locator(selector)
                if buttons.all_inner_texts() != ([label] if label else []):
                    failures.append(f"{where}: the {kind} buttons read {buttons.all_inner_texts()}, not {label}")
                elif label:
                    # A long label wraps at the largest text, so only its height may differ there.
                    style = buttons.evaluate(BUTTON_LOOK)
                    styles[kind].add(style.rsplit(" ", 1)[0] if "AX5" in look else style)
            if page.locator(".form-button, .nav .actions button").count():
                failures.append(f"{where}: a button has another style than the step buttons")
            if page.evaluate("""() => {
                const scroll = document.querySelector('.scroll');
                const buttons = [...document.querySelectorAll('.step-actions .capsule')];
                return scroll.scrollWidth > scroll.clientWidth ||
                    buttons.some(b => b.scrollWidth > b.clientWidth || b.scrollHeight > b.clientHeight);
            }"""):
                failures.append(f"{where}: a button or the page overflows")
            if page.evaluate("""() => [...document.querySelectorAll('.ob-row')].some(row => {
                const label = document.createRange();
                label.selectNodeContents(row.querySelector('.main'));
                const [a, b] = [label, row.querySelector('input')].map(part => part.getBoundingClientRect());
                return a.right > b.left && a.bottom > b.top;
            })"""):
                failures.append(f"{where}: a label runs into its field")
            arrow = page.locator(".nav .back")
            if arrow.count() != (1 if back else 0):
                failures.append(f"{where}: {arrow.count()} back buttons")
            elif back:
                arrow.tap()
                page.wait_for_url(f"**{back}**", timeout=10000)
                if "server=sample" in page.url:
                    failures.append(f"{where}: Back keeps the sample server")
        for kind, found in styles.items():
            if len(found) != 1:
                failures.append(f"onboarding {look}: the {kind} button has {len(found)} styles: {sorted(found)}")

    page.goto(f"{base}onboarding.html?step=composer", wait_until="load")
    page.wait_for_selector(".step-actions")
    if "Select a composer to continue learning about the app." not in page.locator(".scroll").inner_text():
        failures.append("onboarding composer: the page does not say why to select a composer")

    for url, onboarding in (("onboarding.html?step=filter", True), ("filter.html", False)):
        page.goto(f"{base}{url}", wait_until="load")
        page.wait_for_selector(".row.term")
        if page.locator(".step-actions").count() != (1 if onboarding else 0):
            failures.append(f"{url}: the Onboarding button must show in Onboarding only")
        # The or terms keep the albums that they add; no condition names the albums that remain.
        counts = page.locator(".cond .w.n").all_inner_texts()
        if not counts or any(not re.fullmatch(r"\+[\d,]+", text) for text in counts):
            failures.append(f"{url}: the counts in the paragraph read {counts}")
        tops = page.evaluate("""() => ['.cond', '.step-actions', '.narrow']
            .map(s => document.querySelector(s)?.getBoundingClientRect())
            .filter(Boolean).flatMap(box => [box.top, box.bottom])""")
        if tops != sorted(tops):
            failures.append(f"{url}: Continue must stand between the chips and the picker: {tops}")
        # The scope strip and the find field move with the term list.
        moved = page.evaluate("""async () => {
            const scroll = document.querySelector('.scroll');
            const top = s => document.querySelector(s).getBoundingClientRect().top;
            const parts = ['.seg', '.narrow', '.row.term'];
            const before = parts.map(top);
            scroll.scrollTop = scroll.scrollHeight;
            await new Promise(requestAnimationFrame);
            return [scroll.scrollTop, ...parts.map((s, i) => before[i] - top(s))].map(Math.round);
        }""")
        if moved[0] < 100 or len(set(moved)) != 1:
            failures.append(f"{url}: the picker does not scroll with the page: {moved}")
    page.close()


def close_tip(page, name):
    """Waits for a tip of the route and closes it."""
    page.locator(f".tip[data-tip={name}]").wait_for()
    page.get_by_role("button", name="Close Tip").tap()
    rest(page)


def check_onboarding(context, base, failures):
    """Each step of onboarding opens the next one up to the open player. The filter counts live, keeps Continue off at
    zero albums and without a condition, offers contains first for typed text and names the loss of has a work."""

    def playing_chrome(where):
        page.wait_for_timeout(600)
        for part in (".timeline .seg", ".edge-pill .pp"):
            if not page.locator(part).count():
                failures.append(f"onboarding {where}: no {part} after playback starts")

    def open_player(where, button):
        if not button.count():
            return
        button.tap()
        page.wait_for_selector(".player-overlay iframe")
        page.wait_for_timeout(600)
        pause = page.locator(".edge-pill .pp")
        if not page.locator(".timeline .seg").count() or not pause.count():
            failures.append(f"onboarding {where}: the open player has no timeline or no pill")
            return
        pause.tap()
        if pause.get_attribute("aria-label") != "Play":
            failures.append(f"onboarding {where}: the pill does not pause the open player")

    page = context.new_page()
    page.goto(f"{base}onboarding.html", wait_until="load")
    page.wait_for_selector(".capsule.filled")
    if page.locator(".tabbar, .timeline").count():
        failures.append("onboarding: the welcome step shows the tab bar or the timeline")
    text = page.locator(".scroll").inner_text()
    for word in ("Composer", "Work", "Genre", "How to Tag", "Connect to Your Server", "Try the Sample Server"):
        if word not in text:
            failures.append(f"onboarding welcome: {word} is missing")
    page.locator(".capsule.filled").tap()
    page.wait_for_selector("input[type=password]")
    page.get_by_role("button", name="Sign In").tap()
    page.wait_for_url("**step=filter**", timeout=10000)
    page.wait_for_selector(".cond .tchip")
    totals = page.locator(".cf-totals").inner_text()
    if not re.fullmatch(r"\d+\scomposers, \d+\sworks, \d+\salbums", totals):
        failures.append(f"onboarding filter: totals read {totals!r}")
    page.locator(".cond .tchip").last.tap()
    if page.locator(".cf-totals").inner_text() == totals:
        failures.append("onboarding filter: removing a term leaves the totals as they were")
    page.get_by_role("button", name="Continue").tap()
    page.wait_for_url("**step=composer**", timeout=10000)
    page.wait_for_selector(".lib-strip .lib-card")
    cards = page.locator(".lib-strip .lib-card")
    if cards.count() != 10:
        failures.append(f"onboarding composer: {cards.count()} composers, not 10")
    cards.first.tap()
    page.wait_for_url("**person.html**", timeout=10000)
    close_tip(page, "favourite")
    page.locator("a[href*='work.html']").first.tap()
    page.wait_for_url("**work.html**", timeout=10000)
    close_tip(page, "recordings")
    recording = page.locator("a.row[href*='recording=']").first
    recording.wait_for()
    recording_url = recording.evaluate("a => a.href")
    if page.locator(".timeline, .edge-pill").count():
        failures.append("onboarding work: the timeline or the pill shows before anything plays")
    page.get_by_role("button", name="Play top recording").tap()
    close_tip(page, "timeline")
    playing_chrome("work")
    open_player("work", page.locator(".edge-pill .cover-link"))
    page.close()
    # A new page has its own session, so nothing plays when the recording page opens.
    page = context.new_page()
    page.goto(recording_url, wait_until="load")
    page.get_by_role("button", name="Play", exact=True).tap()
    close_tip(page, "timeline")
    playing_chrome("recording")
    open_player("recording", page.get_by_role("button", name="Show the player"))
    page.goto(f"{base}onboarding.html?step=connect&state=failed", wait_until="load")
    page.wait_for_selector("input[type=password]")
    if "Sign-in failed" not in page.locator(".scroll").inner_text() or not page.locator("input").first.input_value():
        failures.append("onboarding connect: a failed sign-in lost its reason or the entries")
    page.goto(f"{base}onboarding.html?step=filter&state=zero", wait_until="load")
    page.wait_for_selector(".step-actions")
    if not page.get_by_role("button", name="Continue").is_disabled():
        failures.append("onboarding filter: Continue is on at zero albums")
    if "Remove a condition" not in page.locator(".cf-zero").inner_text():
        failures.append("onboarding filter: zero albums do not say to remove a condition")
    page.goto(f"{base}onboarding.html?step=filter", wait_until="load")
    chips = page.locator(".cond .tchip")
    chips.first.wait_for()
    while chips.count():
        chips.first.dispatch_event("click")
    if not page.get_by_role("button", name="Continue").is_disabled():
        failures.append("onboarding filter: Continue is on without a condition")
    note = page.locator(".cf-zero").inner_text()
    if "Add a condition" not in note or "Remove" in note:
        failures.append(f"onboarding filter: without a condition the line reads {note!r}")
    page.goto(f"{base}filter.html?state=typing", wait_until="load")
    page.wait_for_selector(".row.term")
    first = page.locator(".row.term .main").first.inner_text()
    if not first.startswith("contains "):
        failures.append(f"classical filter typing: the first term is {first!r}, not contains")
    page.goto(f"{base}filter.html?state=nowork", wait_until="load")
    page.wait_for_selector(".cond .tchip")
    if "Has a work keeps" not in page.locator(".cf-loss").inner_text():
        failures.append("classical filter: has a work names no loss in a library without work tags")
    # The specimen menu opens each step and its states. A new step drops the state of the step before.
    page.goto(f"{base}onboarding.html", wait_until="load")
    for picks, want in (
        ({"Step": "connect"}, "step=connect"),
        ({"Sign-in fails": None}, "step=connect&state=failed"),
        ({"Step": "filter"}, "step=filter"),
        ({"Review state": "zero"}, "step=filter&state=zero"),
        ({"Step": "composer"}, "step=composer"),
        ({"Sample server": None}, "step=composer&server=sample"),
    ):
        page.wait_for_selector(".specimen-cog")
        open_menu(page)
        for label, value in picks.items():
            row = page.locator("#specimen-menu").get_by_label(label, exact=True)
            if value:
                row.select_option(value)
            else:
                row.tap()
        apply_states(page)
        if page.url.split("?")[-1] != want:
            failures.append(f"onboarding menu: {picks} must open {want}: {page.url}")
    page.close()


# A page that holds the control of each tip, and the control, on that page or in the player over it.
TIPS = {
    "favourite": ("person.html?name=Ludwig%20van%20Beethoven", ".person-head button"),
    "recordings": ("work.html?", "a.row[href*='recording=']"),
    "timeline": ("work.html?", ".timeline .seg:nth-child(2)"),
    "note": ("work.html?overlay=open", ".add-note"),
    "lines": ("chronology.html?", ".chart .line.playing"),
    "rows": ("library.html?", ".nav .actions button"),
    "filters": ("search.html?", ".fieldrow .roundglass"),
    "back": ("work.html?", ".nav .back"),
}

# The faults of the open tip against its control. A tall row counts with its first 140 points.
# The full visible line and the timeline stay clear.
TIP_FAULTS = """({ tip, control, whole }) => {
    const box = (n) => n.getBoundingClientRect();
    const t = box(tip), c = box(control), close = box(tip.querySelector('.tip-close'));
    const faults = [];
    const chart = tip.dataset.tip === 'lines' ? box(document.querySelector('.chart')) : null;
    const top = chart ? Math.max(c.top, chart.top) : c.top;
    const bottom = chart ? Math.min(c.bottom, chart.bottom) : whole ? c.bottom : Math.min(c.bottom, c.top + 140);
    if (chart && t.top < chart.top) faults.push('covers the heading');
    if (t.left < 0 || t.right > innerWidth || t.top < 0 || t.bottom > box(document.querySelector('.tabbar')).top)
        faults.push('leaves the page');
    if (t.left < c.right - 1 && t.right > c.left + 1 && t.top < bottom - 1 && t.bottom > top + 1)
        faults.push('covers its control');
    if (Math.max(whole ? 0 : Math.max(c.top - t.bottom, t.top - c.bottom), whole ? 0 : c.left - t.right) > 60)
        faults.push('stands far from its control');
    const a = box(tip.querySelector('.tip-arrow'));
    const bodyStyle = getComputedStyle(tip.querySelector('.tip-body'));
    if (!a.width || !a.height || bodyStyle.backdropFilter === 'none' ||
        parseFloat(bodyStyle.borderRadius) <= 0 || bodyStyle.boxShadow === 'none')
        faults.push('missing glass, rounded corners, rim or arrow');
    const x = Math.max(c.left - a.right, a.left - c.right, 0);
    const y = Math.max(top - a.bottom, a.top - bottom, 0);
    const middle = (a.left + a.right) / 2;
    if (tip.dataset.tip === 'back' && (middle < c.left || middle > c.right)) faults.push('its arrow misses Back');
    if (Math.max(x, y) > 14) faults.push(`its arrow misses the control by ${x} and ${y}`);
    for (const p of tip.querySelectorAll('p')) {
        if (p.scrollWidth > p.clientWidth) faults.push('a text runs out');
        if (box(p).right > close.left && box(p).top < close.bottom) faults.push('a text runs under the close button');
    }
    const rgb = (n) => getComputedStyle(n).backgroundColor;
    const canvas = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d');
    const light = (...colours) => {
        for (const colour of colours) { canvas.fillStyle = colour; canvas.fillRect(0, 0, 1, 1); }
        const [r, g, b] = [...canvas.getImageData(0, 0, 1, 1).data].map((v) => v / 255)
            .map((v) => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    };
    const ratio = (a, b) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
    const body = tip.querySelector('.tip-body'), root = document.documentElement;
    const page = getComputedStyle(root).getPropertyValue('--color-background-page');
    const ground = light(page, rgb(body)), ink = getComputedStyle(tip).color;
    if (ratio(light(ink), ground) < 4.5) faults.push('its text has too little contrast');
    for (const button of document.querySelectorAll('.nav .back, .nav .forward')) {
        const b = box(button);
        if (t.left < b.right && t.right > b.left && t.top < b.bottom && t.bottom > b.top)
            faults.push('covers Back or Forward');
    }
    return faults;
}"""


def check_tips(context, base, failures):
    """Each tip opens by its link as a bubble, stands at its control and leaves it free, and one tap closes it."""
    from playwright.sync_api import TimeoutError as PlaywrightTimeout

    page = context.new_page()
    for name, (path, control) in TIPS.items():
        for mode in ("theme=light", "theme=dark&contrast=high", "theme=dark", "size=AX5", "side=left"):
            where = f"tip {name} {mode}"
            page.goto(f"{base}{path}&tip={name}&{mode}", wait_until="load")
            with contextlib.suppress(PlaywrightTimeout):
                page.locator(".tip").first.wait_for(timeout=8000)
            rest(page)
            tip = page.locator(".tip")
            if tip.count() != 1 or tip.get_attribute("data-tip") != name:
                failures.append(f"{where}: {tip.count()} tips, not this one")
                continue
            if tip.locator("p").count() != 2 or tip.get_by_role("button", name="Close Tip").count() != 1:
                failures.append(f"{where}: a tip holds a title, a text and Close Tip")
            faults = tip_faults(page, name, control)
            if faults:
                failures.append(f"{where}: {', '.join(faults)}")
        page.get_by_role("button", name="Close Tip").tap()
        rest(page)
        if page.locator(".tip, .tip-hold").count():
            failures.append(f"tip {name}: Close Tip leaves the tip")
        # A tip that has shown does not come back; without the parameter there is no tip.
        for query in ("tips=on", ""):
            page.goto(f"{base}{path}&{query}", wait_until="load")
            page.wait_for_timeout(700)
            if page.locator(f".tip[data-tip={name}]").count():
                failures.append(f"tip {name}: a tip shows with {query!r}")
    page.close()


def tip_faults(page, name, control):
    """The faults of the open tip. The control of the note stands in the frame of the player, which fills the page."""
    scope = page.frame_locator(".player-overlay iframe") if name == "note" else page
    box = scope.locator(control).first.bounding_box()
    return page.evaluate(
        """([faults, box, whole]) => {
            const { x: left, y: top, width, height } = box;
            const rect = { left, top, right: left + width, bottom: top + height };
            const tip = document.querySelector('.tip');
            return (0, eval)(faults)({ tip, control: { getBoundingClientRect: () => rect }, whole });
        }""",
        [TIP_FAULTS, box, name in ("timeline", "lines")],
    )


def check_tip_places(context, base, failures):
    """The timeline tip shows wherever music plays, one tip shows at a time, a bubble holds the page,
    and the route shows each tip in turn."""
    page = context.new_page()

    def expect(name, where):
        page.locator(f".tip[data-tip={name}]").wait_for()
        rest(page)
        if page.locator(".tip").count() != 1:
            failures.append(f"{where}: more than one tip")

    def none(where, path):
        # A new page has its own session, so no page lies behind this one and Back has no tip.
        fresh = context.new_page()
        fresh.goto(f"{base}{path}?tips=new&playing=none", wait_until="load")
        fresh.wait_for_selector(".scroll > *", state="attached")
        fresh.wait_for_timeout(700)
        if fresh.locator(".tip").count():
            failures.append(f"{where}: a tip shows: {fresh.locator('.tip').first.get_attribute('data-tip')}")
        fresh.close()

    # The timeline tip comes first, on any page and over the player, and it shows once.
    for path in ("library.html?", "list.html?", "player.html?", "work.html?overlay=open"):
        page.goto(f"{base}{path}&tips=new", wait_until="load")
        expect("timeline", f"tip timeline {path}")
    page.goto(f"{base}library.html?tips=on", wait_until="load")
    expect("rows", "tip rows after the timeline tip")
    # The recording page without music has no timeline and no tip.
    none("a recording page without music", "player.html")
    # Settings has no tip.
    none("Settings", "settings.html")

    # A tap outside a bubble closes it and reaches nothing else.
    page.goto(f"{base}work.html?tip=recordings", wait_until="load")
    expect("recordings", "tip recordings")
    place = page.locator("a.row[href*='recording=']").nth(1).bounding_box()
    url = page.url
    page.touchscreen.tap(place["x"] + 100, place["y"] + 60)
    rest(page)
    if page.locator(".tip").count() or page.url != url:
        failures.append("tip bubble: a tap outside must close the bubble and open nothing")

    # The route: a new listener meets the tips in turn, and a new start brings them back.
    def first_composer():
        page.goto(f"{base}onboarding.html", wait_until="load")
        page.wait_for_selector(".step-actions")
        page.goto(f"{base}onboarding.html?step=composer", wait_until="load")
        page.locator(".lib-strip .lib-card").first.tap()
        expect("favourite", "route")

    first_composer()
    close_tip(page, "favourite")
    page.locator("a[href*='work.html']").first.tap()
    expect("recordings", "route")
    close_tip(page, "recordings")
    page.locator("a.row[href*='recording=']").first.tap()
    page.wait_for_selector(".hero")
    # The recording page has no tip of its own, so Back has its turn. The tip takes no room on the page.
    expect("back", "route")
    button = page.locator(".hero .capsule.filled").first
    place = button.bounding_box()
    close_tip(page, "back")
    if button.bounding_box() != place:
        failures.append("tip back: the tip moves the page")
    page.locator(".hero .capsule.filled").first.tap()
    expect("timeline", "route")
    close_tip(page, "timeline")
    page.get_by_role("button", name="Show the player").tap()
    frame = page.frame_locator(".player-overlay iframe")
    frame.locator(".add-note").wait_for()
    frame.locator(".add-note").evaluate("n => n.scrollIntoView({ block: 'center' })")
    expect("note", "route")
    close_tip(page, "note")
    first_composer()
    page.close()


PILL = """() => {
    const pills = [...document.querySelectorAll('.status-line')].filter(n => n.offsetHeight);
    if (pills.length !== 1) return { count: pills.length };
    const box = s => (s.nodeType ? s : document.querySelector(s)).getBoundingClientRect(), [pill] = pills;
    const head = box('.page-head h1, .chrono-head h1, .fieldrow, .scroll'), r = box(pill);
    const words = pill.querySelector('.status-words'), mark = pill.querySelector('.status-mark');
    return {
        count: 1, text: words.textContent, place: [r.left, r.top, r.width, r.height].map(n => +n.toFixed(1)),
        mark: mark.classList.contains('turning') ? 'spinner' : mark.children.length ? 'still' : null,
        fits: words.scrollWidth <= words.clientWidth + 1 && box(words).bottom <= r.bottom &&
            box(mark).right <= box(words).left,
        inside: r.left >= 0 && r.right <= innerWidth && r.bottom < innerHeight, below: r.top >= head.top,
    };
}"""
FIRST = "Adding dates and pictures… Details"
PILL_STATES = (
    ("progress=composers", FIRST, "spinner"),
    ("progress=paused", FIRST, "spinner"),
    ("progress=waiting", "Waiting for Wi-Fi. Details", "still"),
    ("progress=wikidata", "Waiting for Wikidata. Details", "still"),
    ("progress=musicBrainz", "Waiting for MusicBrainz. Details", "still"),
    ("progress=lowData", "Paused in Low Data Mode. Details", "still"),
    ("progress=server", "Waiting for your server. Details", "still"),
    ("sync=tracks&progress=composers", "Syncing… 6,500 tracks", "spinner"),
    ("sync=rules", "Finding classical music…", "spinner"),
    ("sync=saving", "Saving library…", "spinner"),
    ("sync=done&progress=composers", "Synced just now. Details", None),
    ("sync=failed", "Sync failed. Details", None),
    ("progress=composers&offline=network", "No network. Stay Offline", "still"),
    ("sync=failed&progress=composers&offline=server", "Server not answering. Stay Offline", "still"),
    ("progress=composers&offline=stay", "Offline. Go Online", "still"),
)
# The lines of the pill, and the share of its width that the longest text takes on one line.
ONE_LINE = """() => {
    const pill = document.querySelector('.status-line'), words = pill.querySelector('.status-words');
    const line = parseFloat(getComputedStyle(words).lineHeight), text = pill.querySelector('.status-text');
    const probe = text.appendChild(document.createElement('span'));
    probe.style.cssText = 'position:absolute;white-space:nowrap';
    const share = [...pill.querySelectorAll('.status-room, .status-words')].map(n => {
        probe.textContent = n.textContent;
        return probe.getBoundingClientRect().width / text.clientWidth;
    });
    probe.remove();
    return { lines: Math.round(text.getBoundingClientRect().height / line), share: Math.max(...share) };
}"""


def check_opening(browser, base, failures):
    """While the app opens, no pill shows and no card dims until the state has lasted. Then one state shows.
    The clock of the page stands still while the page loads, and only run_for moves it. So a slow load takes nothing
    from the wait."""
    dimmed = "() => document.querySelectorAll('.lib-row .off').length"
    for opening, text, lasts in (("offline", "No network. Stay Offline", 5000), ("drop", FIRST, 10000)):
        # A page clock holds for its whole context, so each opening gets its own.
        stopped = browser.new_context(**PHONE)
        fixture_images(stopped)
        page = stopped.new_page()
        page.clock.install(time=LIBRARY_DAY)
        page.clock.pause_at(LIBRARY_DAY + datetime.timedelta(seconds=1))
        page.goto(f"{base}library.html?opening={opening}", wait_until="load")
        page.wait_for_selector(".lib-card")
        page.clock.run_for(lasts - 100)
        early, dim = page.evaluate(PILL), page.evaluate(dimmed)
        page.clock.run_for(200)
        pill = page.evaluate(PILL)
        if early["count"] or dim or pill.get("text") != text or bool(page.evaluate(dimmed)) != (opening == "offline"):
            failures.append(f"status pill opening={opening}: {early} with {dim} dimmed cards, then {pill}")
        stopped.close()


def check_status_pill(context, base, failures):
    """One pill says what Klassik does or waits for. Only its words and its mark change, never its place or its height.
    A tap anywhere on it opens the jobs under their sources."""
    page = context.new_page()

    def look(url):
        page.goto(f"{base}{url}", wait_until="load")
        page.wait_for_selector(".chart .line, .lib-card, .scroll")
        page.wait_for_timeout(200)
        return page.evaluate(PILL)

    for name in ("library.html", "chronology.html"):
        for size in ("large", "AX1", "AX5"):
            places = []
            for query, text, mark in PILL_STATES:
                where = f"status pill {name}?{query}&size={size}"
                pill = look(f"{name}?{query}&size={size}")
                if pill["count"] != 1:
                    failures.append(f"{where}: {pill['count']} pills show, not one")
                    continue
                if (pill["text"], pill["mark"]) != (text, mark):
                    failures.append(f"{where}: the pill says {pill['text']!r} with the mark {pill['mark']}")
                if not (pill["fits"] and pill["inside"] and pill["below"]):
                    failures.append(f"{where}: the words leave the pill or the pill leaves the page: {pill}")
                places.append(pill["place"])
            if any(place != places[0] for place in places):
                failures.append(f"status pill {name} {size}: the pill moves or changes its height: {places}")
        if look(f"{name}?")["count"]:
            failures.append(f"status pill {name}: a pill shows with nothing to say")
        look(f"{name}?progress=paused")
        x, y, _, height = page.evaluate(PILL)["place"]
        page.touchscreen.tap(x + 6, y + height - 6)
        page.locator(".sheet.on").wait_for()
        groups = page.evaluate("""() => [...document.querySelectorAll('.sheet .section')].map(s =>
            [...s.querySelectorAll('.section-head, .row .t-body')].map(n => n.textContent))""")
        if groups != [
            ["Wikidata", "Composers", "Performers", "Work dates"],
            ["MusicBrainz", "Works"],
            ["Your Server", "Album covers"],
        ]:
            failures.append(f"status pill {name}: the detail lists {groups}")
    # One line on a narrow and a normal phone, with room for a translation that is a third longer.
    for width in (375, 402):
        page.set_viewport_size({"width": width, "height": 852})
        for url in (
            *(f"{name}?{query}" for name in ("library.html", "chronology.html") for query, _, _ in PILL_STATES),
            *(
                f"search.html?offline={cause}{lang}"
                for cause in ("network", "server", "stay")
                for lang in ("", "&lang=de")
            ),
        ):
            look(url)
            line = page.evaluate(ONE_LINE)
            if line["lines"] != 1 or ("lang=de" not in url and line["share"] * 4 / 3 > 1):
                failures.append(f"status pill {url} at {width} pt: not one line with room for a translation: {line}")
    page.set_viewport_size(PHONE["viewport"])
    check_opening(context.browser, base, failures)
    # Offline, Search has the pill of Library. Chronology needs it only while the first lookups wait.
    offline = look("library.html?offline=network")
    search = look("search.html?offline=network")
    if search["count"] != 1 or search["text"] != offline["text"] or search["place"][0] != offline["place"][0]:
        failures.append(f"status pill search.html: not the pill of Library: {search} {offline}")
    if look("chronology.html?offline=network")["count"]:
        failures.append("status pill chronology.html: a pill shows offline after the first lookups")
    page.close()


def check_guide(context, base, failures):
    """The guide names the tags, before sign-in without counts. A count opens the albums that lack the tag."""
    page = context.new_page()
    for size in ("large", "AX5"):
        page.goto(f"{base}onboarding.html?size={size}", wait_until="load")
        page.get_by_role("link", name="How to Tag").tap()
        page.wait_for_url("**guide.html**")
        page.wait_for_selector(".guide-name")
        names = page.locator(".guide-name").all_inner_texts()
        if names != ["Composer", "Work", "Genre", "Movement name", "Movement number and total"]:
            failures.append(f"guide {size}: the tags are {names}")
        if page.locator(".guide-row, .tabbar").count():
            failures.append(f"guide {size}: the guide before sign-in shows counts or the tab bar")
        if page.evaluate(
            "() => { const s = document.querySelector('.scroll'); return s.scrollWidth > s.clientWidth; }"
        ):
            failures.append(f"guide {size}: the page overflows")
        page.locator(".nav .back").tap()
        page.wait_for_url("**onboarding.html**")
    page.goto(f"{base}filter.html?state=nowork", wait_until="load")
    page.get_by_role("link", name="How to Tag").tap()
    page.wait_for_url("**guide.html**")
    page.wait_for_selector(".guide-row")
    rows = page.locator("a.guide-row")
    for i in range(rows.count()):
        have, among = map(int, re.search(r"(\d+) of (\d+)", rows.nth(i).inner_text()).groups())
        rows.nth(i).tap()
        page.wait_for_url("**missing=**")
        page.wait_for_selector(".scroll .list .row")
        if page.locator(".scroll .list .row").count() != among - have:
            failures.append(f"guide: {page.url} does not list {among - have} albums")
        page.go_back(wait_until="load")
        page.wait_for_selector(".guide-row")
    page.close()


def check_timeline_scrub(context, base, failures):
    """A brush of the timeline stays a tap. Only a vertical drag of more than 24 pt scrubs."""
    page = context.new_page()
    page.goto(f"{base}player.html?playing=recording", wait_until="load")
    page.wait_for_selector(".timeline .seg")
    page.wait_for_timeout(600)
    # The tallest movement that does not play, so the whole brush stays on it.
    index, x, y = page.evaluate("""() => {
        const boxes = [...document.querySelectorAll('.timeline .seg')].map((n, i) => [i, n.getBoundingClientRect()]);
        const [i, box] = boxes.filter(([i]) => i !== K.P.index).sort((a, b) => b[1].height - a[1].height)[0];
        return [i, box.x + box.width / 2, box.y + box.height / 2];
    }""")

    for travel, scrubs in ((0, False), (20, False), (28, True)):
        page.evaluate("index => K.seek(index, 0)", 0 if index else 1)
        page.mouse.move(x, y - travel / 2)
        page.mouse.down()
        page.mouse.move(x, y + travel / 2, steps=7)
        if bool(page.locator(".scrub-label.on").count()) != scrubs:
            failures.append(f"timeline: a drag of {travel} pt must {'scrub' if scrubs else 'not scrub'}")
        page.mouse.up()
        played, position = page.evaluate("() => [K.P.index, K.P.pos]")
        # The clock may tick once or twice between the lift and the reading.
        if played != index or (position > 3) != scrubs:
            failures.append(f"timeline: a drag of {travel} pt ended in movement {played} at {position:.0f} s")
    page.close()


def check_forward(context, base, failures):
    """Forward always stands beside Back. After Back the pages come again in order, until another page opens."""
    from playwright.sync_api import TimeoutError as PlaywrightTimeout

    page = context.new_page()
    label = """() => {
        const button = document.querySelector('.nav .back + .forward');
        return button && (button.disabled ? 'dimmed' : button.getAttribute('aria-label'));
    }"""

    def expect(step, file, forward):
        page.wait_for_function(
            f"([file, forward]) => location.pathname.endsWith(file) && document.querySelector('.tabbar') &&"
            f" ({label})() === forward",
            arg=[file, forward],
            timeout=5000,
        )
        page.wait_for_selector(".scroll > *", state="attached", timeout=5000)
        print(f"  forward: {step}", flush=True)

    def row(text):
        page.locator(".scroll a.row", has_text=text).first.click()

    def tab(name):
        page.locator(f".tabbar a[aria-label='{name}']").click()

    back = page.locator(".nav .back")
    ahead = page.locator(".nav .forward")
    beethoven, work = "Forward, Ludwig van Beethoven", "Forward, Symphony No. 5 in C minor, Op. 67"
    try:
        page.goto(f"{base}index.html", wait_until="load")
        expect("a first page has nothing ahead", "index.html", "dimmed")
        if not back.is_disabled():
            failures.append("forward: Back must show dimmed on the first page of a new way")
        start = ahead.bounding_box()
        row("Work page")
        expect("nor has an opened page", "work.html", "dimmed")
        page.locator(".scroll a[href*='person.html']", has_text="Beethoven").first.click()
        expect("nor the page after it", "person.html", "dimmed")
        back.click()
        expect("Back keeps the page", "work.html", beethoven)
        back.click()
        expect("a second Back keeps both, the nearest first", "index.html", work)
        if not back.is_disabled():
            failures.append("forward: Back must show dimmed on the first page")
        first = ahead.bounding_box()
        if first != start:
            failures.append(f"forward: the button moved from {start} to {first}")
        tab("Search")
        expect("another tab has its own way", "search.html", "dimmed")
        tab("Library")
        expect("the first tab kept its way", "index.html", work)
        ahead.click()
        expect("Forward goes one page", "work.html", beethoven)
        if ahead.bounding_box() != first:
            failures.append(f"forward: the button moved from {first} to {ahead.bounding_box()}")
        ahead.click()
        expect("and one more", "person.html", "dimmed")
        tab("Library")
        expect("a tap on the current tab keeps the pages", "index.html", work)
        ahead.click()
        expect("in their order", "work.html", beethoven)
        back.click()
        expect("Back after that", "index.html", work)
        row("Kurt Masur")
        expect("another page ends it", "person.html", "dimmed")
        back.click()
        expect("only the new page is ahead", "index.html", "Forward, Kurt Masur")
        page.reload()
        expect("a reload changes nothing", "index.html", "Forward, Kurt Masur")

        # Touch and hold on Back lists the pages behind, the nearest first, and keeps the pages that the jump leaves.
        row("Work page")
        expect("a page to hold Back on", "work.html", "dimmed")
        page.locator(".scroll a[href*='person.html']", has_text="Beethoven").first.click()
        expect("with two pages behind", "person.html", "dimmed")
        back.click(delay=700)
        items = page.locator(".menu-panel .menu-item")
        if items.all_inner_texts() != ["Symphony No. 5 in C minor, Op. 67", "Specimen"]:
            failures.append(f"forward: the menu of Back lists {items.all_inner_texts()}")
        items.last.click()
        expect("the menu of Back goes to the page", "index.html", work)

        # Each state of the specimen menu opens by its link, and taps go on from it.
        both, back_only, ahead_only, neither = (False, False), (False, True), (True, False), (True, True)
        for path, state in (
            ("work.html?way=ahead", both),
            ("work.html?way=none", back_only),
            ("person.html?way=none&size=AX5&theme=dark", back_only),
            ("library.html?way=none", neither),
            ("library.html?way=ahead", ahead_only),
            ("library.html?way=behind", back_only),
            ("chronology.html?way=none", neither),
            ("search.html?way=none", neither),
        ):
            page.goto(f"{base}{path}", wait_until="load")
            page.wait_for_selector(".nav .forward")
            if (back.is_disabled(), ahead.is_disabled()) != state:
                failures.append(f"forward: {path} must dim Back, Forward: {state}")
            if state[0] and page.evaluate("() => K.way.depth()"):
                failures.append(f"forward: {path} must have no page behind it")
        page.goto(f"{base}library.html?way=none&firstpage=none", wait_until="load")
        page.wait_for_selector(".tabbar")
        if back.count() or ahead.count():
            failures.append("forward: the prototype shows buttons on a first page with nowhere to go")
        page.goto(f"{base}work.html?way=ahead", wait_until="load")
        page.wait_for_selector(".nav .forward")
        ahead.click()
        expect("Forward goes on from a state", "person.html", "dimmed")
        back.click()
        expect("and Back returns", "work.html", beethoven)
        page.locator(".scroll a[href*='player.html']").first.click()
        expect("another page ends the state", "player.html", "dimmed")
        back.click()
        page.wait_for_function("() => location.pathname.endsWith('work.html')")
        page.wait_for_selector(".nav .forward:not([disabled])")
        if ahead.get_attribute("aria-label") == beethoven:
            failures.append("forward: the state puts its page ahead again after a tap")
    except PlaywrightTimeout:
        failures.append(f"forward: at {page.url} the button reads {page.evaluate(label)}")
    page.close()


def main(argv):
    # Imported here so the page selection runs without Playwright installed.
    from playwright.sync_api import TimeoutError as PlaywrightTimeout
    from playwright.sync_api import sync_playwright

    index, count, page_names = parse_shard(argv)
    pages = select_pages(page_names)
    server = serve()
    base = f"http://127.0.0.1:{server.server_address[1]}/specimen/"
    failures, runs = [], 0
    with sync_playwright() as p:
        browser = p.chromium.launch(env={**os.environ, "FONTCONFIG_FILE": str(FONTS)})
        context = browser.new_context(**PHONE)
        fixture_images(context)
        if sys.platform == "linux":
            check_font(context, failures)
        # Each extra check belongs to the page it opens. The shards share the checks by measured time, about three
        # minutes each, because all of them on one shard reach the time limit of its job.
        names, chronology_names, tips_names = (area_names(pages, shard, index, count) for shard in (1, 2, 3))
        if "library.html" in names:
            print("library strips", flush=True)
            # The fixed day holds for every page of a context, so the strip check gets its own.
            fixed_day = browser.new_context(**PHONE)
            fixture_images(fixed_day)
            check_library(fixed_day, base, failures)
            fixed_day.close()
            print("library sync", flush=True)
            check_library_sync(context, base, failures)
            print("row page form", flush=True)
            check_row_page_form(context, base, failures)
            print("link list", flush=True)
            check_link_list(context, base, failures)
        if "chronology.html" in chronology_names:
            print("chronology", flush=True)
            check_chronology(context, base, failures)
            print("chronology favourites", flush=True)
            check_chronology_favourites(context, base, failures)
            print("chronology motion", flush=True)
            # A page clock holds for its whole context, so this check gets its own.
            stopped = browser.new_context(**PHONE)
            fixture_images(stopped)
            check_chronology_motion(stopped, base, failures)
            stopped.close()
            print("chronology way", flush=True)
            check_chronology_way(browser, base, failures)
        if names & {"index.html", "work.html", "list.html"}:
            print("specimen menu", flush=True)
            check_menu(context, base, failures)
            check_menu_apply(context, base, failures)
            check_menu_fit(context, base, failures)
        if names & {"work.html", "player.html", "person.html"}:
            print("page menu", flush=True)
            check_page_menu(context, base, failures)
            check_notes_file(context, base, failures)
        if "tags.html" in tips_names:
            print("tags and sheet heads", flush=True)
            check_tags(context, base, failures)
            check_sheet_heads(context, base, failures)
        if "work.html" in names:
            print("work capsules", flush=True)
            check_work_capsules(context, base, failures)
        if "list.html" in names:
            print("compact alignment", flush=True)
            check_compact_alignment(context, base, failures)
            print("favourites", flush=True)
            check_favourites(context, base, failures)
            print("people", flush=True)
            check_people(context, base, failures)
            print("albums and recordings", flush=True)
            check_media(context, base, failures)
        if names & {"search.html", "list.html"}:
            print("section links", flush=True)
            check_section_links(context, base, failures)
        if "notes.html" in names:
            print("notes", flush=True)
            check_notes(context, base, failures)
        if "search.html" in names:
            print("search filters closed", flush=True)
            check_search_closed(context, base, failures)
        if "index.html" in names:
            print("forward", flush=True)
            check_forward(context, base, failures)
        if "values.html" in names:
            print("genres and roles", flush=True)
            check_values(context, base, failures)
        if tips_names & {"onboarding.html", "filter.html"}:
            print("onboarding", flush=True)
            check_onboarding_buttons(context, base, failures)
            check_onboarding(context, base, failures)
        if tips_names & {path.split("?")[0] for path, _ in TIPS.values()}:
            print("tips", flush=True)
            check_tips(context, base, failures)
            check_tip_places(context, base, failures)
        if names & {"library.html", "chronology.html"}:
            print("status pill", flush=True)
            check_status_pill(context, base, failures)
        if "guide.html" in tips_names:
            print("guide", flush=True)
            check_guide(context, base, failures)
        if "player.html" in tips_names:
            print("slow start", flush=True)
            check_slow_start(context, base, failures)
            print("timeline scrub", flush=True)
            check_timeline_scrub(context, base, failures)
            print("finger speed", flush=True)
            check_finger_speed(context, base, failures)
        for page_path, (theme, contrast, accent, playing, side) in shard_runs(pages, index, count):
            sep = "&" if "?" in page_path else "?"
            settings = f"theme={theme}&contrast={contrast}&accent={accent}&playing={playing}&side={side}"
            url = f"{base}{page_path}{sep}{settings}"
            before = len(failures)
            page = context.new_page()
            errors = []
            page.on("pageerror", lambda e, errors=errors: errors.append(str(e)))
            page.goto(url, wait_until="load")
            page.wait_for_timeout(1200)
            where = f"{page_path} {theme}/{contrast}/{accent}/{side}"
            if errors:
                failures.append(f"{where}: {' | '.join(errors)}")
            if not page.locator(".app").count():
                failures.append(f"{where}: no app frame")
            if page.locator(".specimen-island .specimen-cog").count() != 1:
                failures.append(f"{where}: no specimen island with its cog")
            elif re.search(r"\bnull\b", page.locator(".app").inner_text()):
                failures.append(f"{where}: app frame shows null text")
            # Nothing plays during onboarding, so its steps draw no timeline.
            if page.locator(".timeline .seg").count() == 0 and not page_path.startswith("onboarding.html"):
                failures.append(f"{where}: no timeline")
            if "overlay=" in page_path:
                for part in (".player-overlay iframe", ".tabbar", ".edge-pill", ".timeline"):
                    if page.locator(part).count() != 1:
                        failures.append(f"{where}: overlay pose lacks {part}")
                if not page.locator(".tabbar").is_visible() or not page.locator(".edge-pill .pp").is_visible():
                    failures.append(f"{where}: the tab bar or the play button is hidden by the overlay")
            elif page_path in ("index.html", "work.html") and page.locator(".edge-pill .cover-link").count():
                check_overlay(page, where, failures)
            # The picture viewer stands on the top page, also from the player, and its close button closes it.
            if "cover=open" in page_path or "picture=open" in page_path:
                # The viewer opens when the remote cover has loaded, which a slow image server delays.
                with contextlib.suppress(PlaywrightTimeout):
                    page.locator(".picture-full.on").wait_for(timeout=15000)
                if page.locator(".picture-full.on").count() != 1:
                    failures.append(f"{where}: the full picture is not open on the top page")
                else:
                    page.locator(".picture-full-close").click()
                    rest(page)
                    if page.locator(".picture-full").count():
                        failures.append(f"{where}: the close button did not close the full picture")
            # A movement row that holds something opens in place on a tap. The sheet of the notes file covers the rows.
            rows = page.locator(".row-block.track button.row")
            if rows.count() and "overlay=" not in page_path and "notes=" not in page_path:
                rows.first.tap()
                page.wait_for_timeout(200)
                if not page.locator(".track .open-body").count():
                    failures.append(f"{where}: a tapped row did not open")
            if errors:
                failures.append(f"{where} after a tap: {' | '.join(errors)}")
            runs += 1
            page.close()
            print(f"{'FAIL' if len(failures) > before else 'ok'} {where}", flush=True)
        browser.close()
    server.shutdown()
    for line in failures:
        print(f"FAIL {line}")
    print(f"specimen: {runs} pages, {len(failures)} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
