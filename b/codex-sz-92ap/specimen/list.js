if (K.params.get("state") === "accessibility" && !K.params.has("size")) K.params.set("size", "AX3");

// German texts of the Albums and Recordings pages. `?lang=de` picks German, as the iPhone's per-app language does.
const LIST_DE = {
  Albums: "Alben",
  Recordings: "Aufnahmen",
  Album: "Album",
  Recording: "Aufnahme",
  recording: "Aufnahme",
  recordings: "Aufnahmen",
  Library: "Bibliothek",
  Chronology: "Chronologie",
  Search: "Suche",
  Filters: "Filter",
  Filter: "Filter",
  Sort: "Sortierung",
  Form: "Darstellung",
  Done: "Fertig",
  Back: "Zurück",
  Clear: "Löschen",
  None: "Keine",
  terms: "Begriffe",
  Favourite: "Favorit",
  "Not a favourite": "Kein Favorit",
  "Find by title": "Nach Titel suchen",
  "Newest added": "Zuletzt hinzugefügt",
  "A to Z": "A bis Z",
  Year: "Jahr",
  "Last heard": "Zuletzt gehört",
  Grid: "Raster",
  "Rich list": "Liste mit Details",
  "date added": "Hinzufügedatum",
  title: "Titel",
  year: "Jahr",
  "last heard": "zuletzt gehört",
  work: "Werk",
  "sorted by": "sortiert nach",
  "filtered by": "gefiltert nach",
  "reset filters": "Filter zurücksetzen",
  " is ": " ist ",
  " or ": " oder ",
  ", and ": ", und ",
  Genre: "Genre",
  Composer: "Komponist",
  Conductor: "Dirigent",
  Performer: "Interpret",
  Role: "Rolle",
  Composers: "Komponisten",
  Conductors: "Dirigenten",
  Genres: "Genres",
  Performers: "Interpreten",
  Roles: "Rollen",
  "Find in composers": "In Komponisten suchen",
  "Find in conductors": "In Dirigenten suchen",
  "Find in genres": "In Genres suchen",
  "Find in performers": "In Interpreten suchen",
  "Find in roles": "In Rollen suchen",
  remove: "entfernen",
  Conditions: "Bedingungen",
  and: "und",
  or: "oder",
  "+ or": "+ oder",
  "Add an or term": "Oder-Begriff hinzufügen",
  "No term of this kind is left.": "Kein Begriff dieser Art ist übrig.",
  "Filter type": "Filterart",
  "No matches": "Keine Treffer",
  "Change the title or filters.": "Ändere den Titel oder die Filter.",
  "No albums yet": "Noch keine Alben",
  "Albums in your library appear here.": "Alben aus deiner Bibliothek erscheinen hier.",
  "No recordings yet": "Noch keine Aufnahmen",
  "Recordings in your library appear here.": "Aufnahmen aus deiner Bibliothek erscheinen hier.",
};

K.start(async () => {
  const { el, ICON, M } = K;
  const mediaKinds = ["albums", "recordings"];
  const peopleKinds = ["composers", "performers"];
  const isPerson = (x) => x.type === "composer" || x.type === "performer";
  await Library.load();
  const pageKind = K.params.get("state") === "favourites" ? "favourites" : K.params.get("kind") || "composers";
  // The people pages and Favourites stay English until their own pages add German.
  const locale = mediaKinds.includes(pageKind) && K.params.get("lang") === "de" ? "de" : "en";
  const text = (value) => (locale === "de" && LIST_DE[value]) || value;
  const number = (value) => value.toLocaleString(locale);
  // Albums offer Grid first, Recordings Rich list first. Each sort is one flat list.
  const MEDIA = {
    albums: {
      forms: { grid: "Grid", rich: "Rich list" },
      sorts: { newest: "Newest added", az: "A to Z", year: "Year", heard: "Last heard" },
      order: { newest: "date added", az: "title", year: "year", heard: "last heard" },
    },
    recordings: {
      forms: { rich: "Rich list", grid: "Grid" },
      sorts: { heard: "Last heard", az: "A to Z" },
      order: { heard: "last heard", az: "work" },
    },
  };
  const media = MEDIA[pageKind] || null;
  // "1 Album", "63 Albums": the noun of the page, in the singular for one.
  const noun = (n) => text(n !== 1 ? pageTitle : pageKind === "albums" ? "Album" : "Recording");
  const resultsCount = (n) =>
    media
      ? `${number(n)}\u00a0${noun(n)}`
      : K.count(n, pageKind === "composers" ? "composer" : pageKind === "performers" ? "performer" : "result");
  const pageTitle = Library.LINKS[pageKind] || (pageKind === "recordings" ? "Recordings" : "Composers");
  const sample = await fetch("data/library.json").then((r) => r.json());
  const state = K.params.get("state") || "default";
  // The missing state takes dates and a cover away from three albums, as tags without them would.
  const MISSING = { year: "5KSrHyV4oXTeaRyFx2ysNy", added: "3sRXU81FuGy6l7QAgVMWan", cover: "5AhAJ4t6Q9HLhP3fjYHHhh" };
  if (state === "missing") {
    const undated = M.albums.get(MISSING.year);
    undated.year = null;
    for (const r of undated.recordings) r.year = null;
    delete M.covers[MISSING.cover];
  }
  document.documentElement.lang = locale;
  document.title = text(pageTitle);
  document.body.classList.add("list-page");
  const { scroll } = K.page({
    title: text(pageTitle),
    back: { label: text("Library"), href: "library.html" },
  });
  document.querySelectorAll(".tabs a").forEach((tab) => {
    const label = tab.querySelector("span");
    tab.setAttribute("aria-label", text(label.textContent));
    label.textContent = text(label.textContent);
  });
  // This frame example checks mixed counts and section links; the Favourites page has its own specimen bead.
  const favoriteComposers = Library.frameItems("composers").slice(0, 6);
  const candidates = Library.frameItems("works").filter((w) => favoriteComposers.some((c) => c.name === w.fact));
  const firstWorks = favoriteComposers.map((c) => candidates.find((w) => w.fact === c.name)).filter(Boolean);
  const favoriteWorks = [...firstWorks, ...candidates.filter((w) => !firstWorks.includes(w))].slice(0, 10);
  const favoriteRecordings = favoriteWorks.slice(0, 4).map((w) => ({
    ...Library.frameItems("recordings").find((r) => r.recs.some((r) => w.recs.includes(r))),
    favoriteWork: w.id,
  }));
  const favoriteItems = [
    ...favoriteComposers,
    ...favoriteWorks,
    ...favoriteRecordings,
    ...Library.frameItems("albums").slice(0, 3),
    ...Library.frameItems("performers").slice(0, 4),
  ].map((x) => ({ ...x, fav: true }));
  const people = (pageKind === "favourites" ? favoriteItems : Library.frameItems(pageKind)).map((x) => ({
    ...x,
    recordings: x.recs,
    facts: M.people[x.name] || {},
    sortName: sample.sortNames?.[x.name] || [...M.artists.values()].find((a) => a.name === x.name)?.sortName || x.name,
    href: isPerson(x)
      ? K.personHref(x.name, { back: pageTitle })
      : media
        ? K.href("player.html", { [x.type]: x.id, back: text(pageTitle) })
        : x.href,
    ...(media ? mediaFacts(x) : {}),
  }));
  // The people of a random Library row. The review state takes those that the Library draws today.
  const todayNames = !peopleKinds.includes(pageKind)
    ? []
    : state === "today"
      ? Library.items(Library.make(pageKind, { id: `d-${pageKind}` })).map((x) => x.name)
      : JSON.parse(K.params.get("today") || "[]");
  const pool = state === "empty" ? [] : people;
  const example = [["genre:Piano"]];
  const long = [[...Filters.index().allTerms.keys()].filter((t) => t.startsWith("composer:")).slice(0, 6)];
  let query = K.params.get("find") || (state === "no-match" ? "zzzz" : state === "keyboard" ? "bach" : "");
  const sortNames = media ? media.sorts : { az: "A to Z", best: "Best known", heard: "Last heard" };
  let sort = sortNames[K.params.get("sort")] ? K.params.get("sort") : media ? Object.keys(sortNames)[0] : "az";
  // People pages offer three forms, Rich list first. Favourites has its Grouped list only.
  const forms =
    media?.forms ??
    (peopleKinds.includes(pageKind) ? { rich: "Rich list", compact: "Compact list", grid: "Grid" } : null);
  let form = forms?.[K.params.get("form")] ? K.params.get("form") : forms ? Object.keys(forms)[0] : "rich";
  let frame = null;
  let level = "settings";
  let handle = null;
  const folds = new Set();
  const fx = Filters.make({
    conds: K.params.has("conds")
      ? JSON.parse(K.params.get("conds"))
      : state === "filtered"
        ? example
        : state === "long"
          ? long
          : [],
    kind: "composer",
    count: (conds) => filtered(conds).length,
    text,
    formatNumber: number,
    onChange: update,
  });
  function filtered(conds = fx.conds) {
    return pool.filter(
      (p) =>
        Filters.matches(Filters.queryTokens(query), Filters.words(p.name)) &&
        (p.type === "performer" ? Filters.personHit(p.name, p.recordings, conds) : Filters.hit(p.recordings, conds)),
    );
  }
  function conditionsLine() {
    return fx.conds
      .map((c) =>
        c
          .map(
            (t, i) =>
              (i === 0 || Filters.kindOf(t) !== Filters.kindOf(c[i - 1])
                ? text(Filters.ONE[Filters.kindOf(t)]) + text(" is ")
                : "") + Filters.label(t),
          )
          .join(text(" or ")),
      )
      .join(text(", and "));
  }
  const {
    input,
    clear,
    badge,
    filtersBtn: filters,
    fieldrow,
  } = FindRow.make({
    query,
    placeholder: media ? text("Find by title") : "Find by name",
    onClear: () => {
      query = "";
      update();
    },
    onFilters: openSheet,
  });
  input.addEventListener("input", () => {
    query = input.value;
    update();
  });
  input.addEventListener("keydown", (event) => {
    if (event.key === "Enter") input.blur();
  });

  const summary = el("p", { class: "conditions t-body" });
  const results = el("div");
  scroll.append(
    el("div", { class: "page-head" }, el("h1", { class: "t-largeTitle" }, text(pageTitle)), fieldrow, summary),
    results,
  );

  function lifeYears({ born, died }) {
    return born ? (died ? `${born}–${died}` : `born${K.NB}${born}`) : null;
  }
  // The roles that the tags give this name, the role of most recordings first. Composer is a role too.
  // Every recording that tags the name counts: a person may compose on recordings they do not perform on.
  // A performer role reads as tagged; the app words the other roles, such as Composer and Conductor.
  function taggedRoles(p) {
    const roles = new Map();
    for (const r of M.recordings.values())
      for (const song of r.songs)
        for (const c of song.contributors || []) {
          if (c.artist.name !== p.name) continue;
          const label = c.role === "performer" ? c.subRole : c.role[0].toLocaleUpperCase(locale) + c.role.slice(1);
          if (!label) continue;
          const key = label.toLocaleLowerCase(locale);
          if (!roles.has(key)) roles.set(key, { label, on: new Set() });
          roles.get(key).on.add(r);
        }
    return [...roles.values()].sort((a, b) => b.on.size - a.on.size).map((role) => role.label);
  }
  function row(p) {
    const favourite = p.fav;
    const facts = [lifeYears(p.facts), ...(p.type === "performer" ? taggedRoles(p) : []), p.fact]
      .filter(Boolean)
      .join(", ");
    const picture = p.facts.picture?.url;
    return el(
      "a",
      {
        class: "row",
        href: p.href,
        "aria-label": `${p.name}, ${text(favourite ? "Favourite" : "Not a favourite")}, ${facts}`,
      },
      el(
        "span",
        { "aria-hidden": "true" },
        p.album
          ? K.coverImage(p.album, "face", 250)
          : picture
            ? el("img", { class: "face", src: Library.sized(picture, 250), alt: "", loading: "lazy" })
            : el("span", { class: "face t-footnote" }, Library.initials(p.name)),
      ),
      el(
        "div",
        { class: "main", "aria-hidden": "true" },
        el("div", { class: "t-body" }, favourite ? K.titled(p.name, K.fermata(true, true)) : p.name),
        el("div", { class: "t-subheadline secondary" }, facts),
      ),
      el("span", { html: ICON.chevron, "aria-hidden": "true" }),
    );
  }
  // A compact line holds the name and the count only.
  function compactRow(p) {
    const favourite = p.fav;
    return el(
      "a",
      {
        class: "row compact",
        href: p.href,
        "aria-label": `${p.name}, ${text(favourite ? "Favourite" : "Not a favourite")}, ${p.fact}`,
      },
      el(
        "div",
        { class: "main t-body", "aria-hidden": "true" },
        el("span", { class: "name" }, favourite ? K.titled(p.name, K.fermata(true, true)) : p.name),
        el("span", { class: "count secondary" }, p.fact),
      ),
      el("span", { html: ICON.chevron, "aria-hidden": "true" }),
    );
  }
  // A grid cell holds the face and the full name under it. The text size category sets the columns.
  function cell(p) {
    const picture = p.facts.picture?.url;
    return el(
      "a",
      {
        class: "cell",
        href: p.href,
        "aria-label": `${p.name}, ${text(p.fav ? "Favourite" : "Not a favourite")}`,
      },
      el(
        "span",
        { class: "picture", "aria-hidden": "true" },
        picture
          ? el("img", { class: "face", src: Library.sized(picture, 250), alt: "", loading: "lazy" })
          : el("span", { class: "face" }, Library.initials(p.name)),
      ),
      el(
        "span",
        { class: "name t-subheadline", "aria-hidden": "true" },
        p.fav ? K.titled(p.name, K.fermata(true, true)) : p.name,
      ),
    );
  }
  function lines(members) {
    if (form === "grid") return [el("div", { class: "grid t-subheadline" }, ...members.map(cell))];
    return members.map(form === "compact" ? compactRow : row);
  }
  function section(title, members) {
    const key = `${sort}:${title}`;
    return K.resultSection(title, number(members.length), lines(members), null, {
      folded: folds.has(key),
      onFold: (folded) => {
        if (folded) folds.add(key);
        else folds.delete(key);
      },
    });
  }

  // An album reads its lead performer, its year and its number of recordings. A recording reads its composer and
  // lead performer. A missing fact leaves no gap.
  function mediaFacts(x) {
    const album = x.type === "album" ? x.album : x.rec.album;
    const undated = state === "missing" && album.id === MISSING.added;
    return {
      sortName: x.name,
      year: x.type === "album" ? album.year || null : null,
      added: undated ? 0 : x.added,
      heard: undated ? 0 : x.heard,
      line:
        x.type === "album"
          ? [x.fact, album.year, countOf(album.recordings.length)]
          : [x.rec.composer, x.rec.composer === x.fact ? null : x.fact],
    };
  }
  function countOf(n) {
    return `${number(n)}\u00a0${text(n === 1 ? "recording" : "recordings")}`;
  }
  const factsOf = (p, form) =>
    (form === "grid" && p.type === "album" ? [p.line[0]] : p.line).filter(Boolean).join(", ");
  const coverLabel = (p, facts) => `${p.name}, ${text(p.fav ? "Favourite" : "Not a favourite")}, ${facts}`;
  // A rich line: the cover, the title and one line of facts. The whole line is one VoiceOver element.
  function mediaRow(p) {
    const facts = factsOf(p, "rich");
    return el(
      "a",
      { class: "row", href: p.href, "aria-label": coverLabel(p, facts) },
      el("span", { "aria-hidden": "true" }, K.coverImage(p.album, "cover", 250)),
      el(
        "div",
        { class: "main", "aria-hidden": "true" },
        el("div", { class: "t-body" }, marked(p)),
        el("div", { class: "t-subheadline secondary" }, facts),
      ),
      el("span", { html: ICON.chevron, "aria-hidden": "true" }),
    );
  }
  // A word joiner glues the favourite mark to the last word, yet a title word wider than its column still breaks.
  const marked = (p) => (p.fav ? [p.name + "\u2060", K.fermata(true, true)] : p.name);
  // A grid cell: the cover and, under it, the whole title and the lead performer, as on the person page.
  function mediaCell(p) {
    const facts = factsOf(p, "grid");
    return el(
      "a",
      { class: "cell cover-cell", href: p.href, "aria-label": coverLabel(p, facts) },
      el("span", { class: "picture", "aria-hidden": "true" }, K.coverImage(p.album, "cover", 500)),
      el("span", { class: "title t-subheadline", "aria-hidden": "true" }, marked(p)),
      el("span", { class: "fact t-footnote secondary", "aria-hidden": "true" }, facts),
    );
  }
  // Newest added, Year and Last heard put an item without the date last, then A to Z. Year puts the newest first, as
  // the Albums tab of a person page does.
  function mediaOrder(a, b) {
    const name = a.sortName.localeCompare(b.sortName, locale);
    const key = { newest: "added", year: "year", heard: "heard" }[sort];
    return key ? (b[key] || 0) - (a[key] || 0) || name : name;
  }
  // Every sort is one flat list without headings.
  function renderMedia() {
    const shown = filtered().sort(mediaOrder);
    results.replaceChildren(
      el(
        "div",
        { class: "section" },
        form === "grid"
          ? el("div", { class: "grid covers" }, ...shown.map(mediaCell))
          : el("div", { class: "list" }, ...shown.map(mediaRow)),
      ),
    );
    const plural = pageTitle.toLocaleLowerCase("en");
    if (!shown.length)
      results.append(
        el(
          "div",
          { class: "empty" },
          el("p", { class: "t-headline" }, text(pool.length ? "No matches" : `No ${plural} yet`)),
          el(
            "p",
            { class: "t-body secondary" },
            text(pool.length ? "Change the title or filters." : `${pageTitle} in your library appear here.`),
          ),
        ),
      );
    return shown.length;
  }

  function renderResults() {
    if (media) return renderMedia();
    const shown = filtered().sort((a, b) =>
      sort === "best"
        ? (sample.known[b.name] ?? -1) - (sample.known[a.name] ?? -1) || a.sortName.localeCompare(b.sortName, locale)
        : sort === "heard"
          ? (b.heard || 0) - (a.heard || 0) || a.sortName.localeCompare(b.sortName, locale)
          : a.sortName.localeCompare(b.sortName, locale),
    );
    if (pageKind === "favourites") return renderFavorites(shown);
    const todays = todayNames.map((name) => shown.find((p) => p.name === name)).filter(Boolean);
    const groups = new Map(todays.length ? [[text("Today"), todays]] : []);
    // Every sort is one flat list. Only Today splits the page, so the rest follow under All others.
    const rest = shown.filter((p) => !todays.includes(p));
    if (rest.length) groups.set(todays.length ? text("All others") : pageTitle, rest);
    results.replaceChildren(
      ...(groups.size === 1
        ? [el("div", { class: "section" }, el("div", { class: "list" }, ...lines([...groups.values()][0])))]
        : [...groups].map(([title, members]) => section(title, members))),
    );
    if (!shown.length)
      results.append(
        el(
          "div",
          { class: "empty" },
          el("p", { class: "t-headline" }, text(pool.length ? "No matches" : `No ${pageTitle.toLowerCase()} yet`)),
          el(
            "p",
            { class: "t-body secondary" },
            text(pool.length ? "Change the name or filters." : `${pageTitle} in your library appear here.`),
          ),
        ),
      );
    return shown.length;
  }
  function renderFavorites(shown) {
    const sections = [];
    const composers = shown.filter((x) => x.type === "composer");
    const works = shown.filter((x) => x.type === "work");
    const recordings = shown.filter((x) => x.type === "recording");
    const heads = [
      ...shown.filter((x) => x.type === "composer"),
      ...people.filter((x) => x.type === "composer" && !shown.includes(x)),
    ].filter(
      (x) =>
        x.type === "composer" &&
        (composers.includes(x) ||
          works.some((w) => w.fact === x.name) ||
          recordings.some((r) => favoriteWorks.some((w) => w.id === r.favoriteWork && w.fact === x.name))),
    );
    if (heads.length) {
      const groups = heads.map((c) => {
        const children = people
          .filter(
            (w) =>
              w.type === "work" &&
              w.fact === c.name &&
              (works.includes(w) || recordings.some((r) => r.favoriteWork === w.id)),
          )
          .map((w) =>
            el(
              "div",
              { class: "row favorite-work" },
              el(
                "div",
                { class: "main" },
                el(
                  "a",
                  { class: "t-body", href: w.href },
                  works.includes(w) ? K.titled(w.name, K.fermata(true, true)) : w.name,
                ),
                ...recordings
                  .filter((r) => r.favoriteWork === w.id)
                  .map((r) =>
                    el(
                      "a",
                      {
                        class: "favorite-recording t-subheadline",
                        href: r.href,
                      },
                      K.titled(r.fact, K.fermata(true, true)),
                    ),
                  ),
              ),
            ),
          );
        const head = row({ ...c, fav: composers.includes(c) });
        return el("div", { class: "favorite-group" }, head, ...children);
      });
      const s = K.resultSection("Composers", number(composers.length), groups);
      s.id = "favorites-composers";
      sections.push(s);
    }
    for (const [type, title] of [
      ["album", "Albums"],
      ["performer", "Performers"],
    ]) {
      const members = shown.filter((x) => x.type === type);
      if (!members.length) continue;
      const s = K.resultSection(title, number(members.length), members.map(row));
      s.id = "favorites-" + type + "s";
      sections.push(s);
    }
    results.replaceChildren(...sections);
    summary.replaceChildren(`${number(shown.length)} favorites shown`);
    const counts = [
      ["composer", "Composers", "favorites-composers"],
      ["work", "Works"],
      ["recording", "Recordings"],
      ["album", "Albums", "favorites-albums"],
      ["performer", "Performers", "favorites-performers"],
    ]
      .map(([type, title, target]) => ({ n: shown.filter((x) => x.type === type).length, title, target }))
      .filter(({ n }) => n);
    counts.forEach(({ n, title, target }, i) => {
      summary.append(i ? "; " : ": ");
      const label = `${number(n)} ${title}`;
      summary.append(
        target && document.getElementById(target)
          ? el(
              "a",
              {
                href: "#" + target,
                class: "link",
                onclick: (event) => {
                  event.preventDefault();
                  const section = document.getElementById(target);
                  const head = section.querySelector(".fold");
                  if (head.getAttribute("aria-expanded") === "false") head.click();
                  scroll.scrollTop +=
                    section.getBoundingClientRect().top -
                    scroll.getBoundingClientRect().top -
                    parseFloat(getComputedStyle(scroll).paddingTop);
                },
              },
              label,
            )
          : label,
      );
    });
    summary.append(
      `; sorted by ${{ az: "name", best: "best known", heard: "last heard" }[sort]}${fx.conds.length ? "; filtered by " + conditionsLine() : ""}`,
    );
    return shown.length;
  }
  const labels = (options) => Object.fromEntries(Object.entries(options).map(([k, v]) => [k, text(v)]));
  const sorts = labels(sortNames);
  function setLevel(next) {
    level = next === "form" && !forms ? "settings" : next;
    drawSheet();
  }
  function drawSheet() {
    if (!frame) return;
    let body;
    if (level === "filter") body = fx.body();
    else if (level === "sort") {
      body = SheetSettings.choices(sorts, sort, (value) => {
        sort = value;
        setLevel("settings");
        update();
      });
    } else if (level === "form") {
      body = SheetSettings.choices(labels(forms), form, (value) => {
        form = value;
        setLevel("settings");
        update();
      });
    } else
      body = K.form.group(null, [
        SheetSettings.filter(fx.conds, () => setLevel("filter"), text),
        SheetSettings.line(text("Sort"), sorts[sort], () => setLevel("sort")),
        forms ? SheetSettings.line(text("Form"), text(forms[form]), () => setLevel("form")) : null,
      ]);
    frame.set({
      title: text({ settings: "Filters", filter: "Filter", sort: "Sort", form: "Form" }[level]),
      onBack: level === "settings" ? null : () => setLevel("settings"),
      body,
      count: resultsCount(filtered().length),
    });
    if (level === "filter") fx.draw();
    resize();
  }
  function openSheet(next = "settings") {
    input.blur();
    if (handle) {
      setLevel(typeof next === "string" ? next : "settings");
      return;
    }
    frame = Frame.make({ title: text("Filters"), doneLabel: text("Done"), backLabel: text("Back") });
    frame.box.classList.add("settings-sheet");
    level = typeof next === "string" && (next !== "form" || forms) ? next : "settings";
    drawSheet();
    handle = Frame.open(frame, {
      onClose: () => {
        handle = null;
        frame = null;
        update();
      },
    });
    update();
  }
  function update() {
    clear.style.visibility = query ? "visible" : "hidden";
    badge.textContent = String(fx.conds.length);
    badge.style.display = fx.conds.length && !handle ? "" : "none";
    filters.classList.toggle("on", !!handle);
    filters.setAttribute("aria-label", `${text("Filters")}${fx.conds.length ? ` (${number(fx.conds.length)})` : ""}`);
    const n = renderResults();
    if (media)
      summary.replaceChildren(
        `${resultsCount(n)}; ${text("sorted by")} ${text(media.order[sort])}` +
          (fx.conds.length ? `; ${text("filtered by")} ${conditionsLine()}` : ""),
      );
    else if (pageKind !== "favourites") {
      const order = { az: "name", best: "best known", heard: "last heard" }[sort];
      const noun = n === 1 && peopleKinds.includes(pageKind) ? pageTitle.slice(0, -1) : pageTitle;
      summary.replaceChildren(
        `${number(n)}\u00a0${noun}; sorted by ${order}${fx.conds.length ? "; filtered by " + conditionsLine() : ""}`,
      );
    }
    if (fx.conds.length)
      summary.append(
        "; ",
        el(
          "button",
          {
            onclick: () => {
              fx.conds = [];
              fx.marked = null;
              fx.clearNarrow();
              update();
            },
          },
          text("reset filters"),
        ),
      );
    summary.append(".");
    if (frame) {
      frame.set({ count: resultsCount(n) });
      if (level === "filter") fx.draw();
      else drawSheet();
    }
  }
  function resize() {
    const vv = window.visualViewport;
    const kb = vv ? Math.max(0, innerHeight - vv.height - vv.offsetTop) : 0;
    document.body.style.setProperty("--list-keyboard", kb + "px");
    if (frame) {
      const up = kb > 40 && frame.box.contains(document.activeElement);
      frame.box.style.bottom = up ? kb + "px" : "";
      frame.box.style.height = up ? Math.min(vv.height - 70, innerHeight * 0.5) + "px" : "";
    }
    if (window.scrollY) window.scrollTo(0, 0);
    K.layoutChrome();
  }
  new ResizeObserver(resize).observe(fieldrow);
  window.visualViewport?.addEventListener("resize", resize);
  window.visualViewport?.addEventListener("scroll", resize);
  document.addEventListener("focusin", resize);
  document.addEventListener("focusout", resize);
  const bar = document.querySelector(".specimen-bar");
  const states = [
    "default",
    ...(media ? [] : ["today"]),
    "filtered",
    "empty",
    "no-match",
    "keyboard",
    "long",
    "accessibility",
    "favourites",
    ...(media ? ["missing"] : []),
  ];
  const select = el(
    "select",
    {
      "aria-label": "Review state",
      onchange: () => {
        // Favourites is another page, so the sort and form of a cover page do not follow.
        const leaves = media && select.value === "favourites";
        location.href = K.href("list.html", {
          state: select.value,
          kind: pageKind,
          lang: K.params.get("lang"),
          form: leaves ? null : K.params.get("form"),
          sort: leaves ? null : K.params.get("sort"),
          size: select.value === "accessibility" ? "AX3" : K.params.get("size"),
        });
      },
    },
    ...states.map((value) => el("option", { value, selected: state === value }, value)),
  );
  bar?.append(select);
  clear.setAttribute("aria-label", text("Clear"));
  update();
  resize();
  if (K.params.has("sheet")) openSheet(K.params.get("sheet"));
  if (state === "keyboard") input.focus();
});
