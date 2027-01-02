// The Library tab as a list of row configs: {id, kind, source, filter, sort, form, count}.
// Library.mount draws the list into a host and redraws it when the list changes, so the edit sheet can edit it live.
// An empty row hides on the tab.

(() => {
  // The Library, its list pages and the Roles page show the real lyricists and arranger of four works, which the
  // specimen library leaves untagged. One default for all of them keeps each tile and line equal to the page it opens.
  if (!K.params.has("library")) K.params.set("library", "tagged");

  const { el, M } = K;
  const NB = K.NB;

  const KINDS = {
    pick: { label: "Daily pick" },
    composers: { label: "Composers", unit: "composers" },
    performers: { label: "Performers", unit: "performers" },
    recordings: { label: "Recordings", unit: "recordings" },
    albums: { label: "Albums", unit: "albums" },
    favourites: { label: "Favourites", unit: "mixed" },
    added: { label: "Recently added", unit: "albums" },
    heard: { label: "Recently heard", unit: "heard" },
    saved: { label: "Saved search", unit: "recordings" },
    links: { label: "Link list" },
    iphone: { label: "On this iPhone", unit: "iphone" },
  };
  // A row of one of these kinds takes its kind from Source. The other kinds have a fixed source.
  const UNIT_KINDS = ["composers", "performers", "recordings", "albums"];
  const PEOPLE = ["composers", "performers"];
  const SOURCE_NAME = { favourites: "Favourites", added: "Albums", heard: "Recordings", iphone: "On this iPhone" };
  // What each kind starts with. Strips hold 6, 9 or 12 cards, tiles 3, 6 or 9.
  const START = {
    pick: { sort: "random" },
    composers: { sort: "random" },
    performers: { sort: "random" },
    recordings: { sort: "random" },
    albums: { sort: "newest" },
    favourites: { filter: "favourites", sort: "random" },
    added: { sort: "newest" },
    heard: { sort: "heard" },
    saved: { source: "Baroque", sort: "random" },
    links: {},
    iphone: { sort: "newest" },
  };
  // Lower case, for titles and subtitles. Code never changes letter case, so the settings list has its own labels.
  const SORTS = {
    random: "random",
    best: "best known",
    newest: "newest first",
    heard: "last heard first",
    az: "A to Z",
  };
  const SORT_LABELS = {
    random: "Random",
    best: "Best known",
    newest: "Newest first",
    heard: "Last heard first",
    az: "A to Z",
  };
  // Best known shows for people only. People without data sort last and the score never shows.
  const SORT_KINDS = {
    composers: ["random", "best", "az", "heard"],
    performers: ["random", "best", "az", "heard"],
    recordings: ["random", "az", "newest", "heard"],
    albums: ["newest", "random", "az", "heard"],
    favourites: ["random", "az", "newest"],
    added: ["newest", "random", "az"],
    heard: ["heard", "random", "az"],
    saved: ["random", "az", "newest", "heard"],
    iphone: ["newest", "random", "az"],
  };
  const COUNTS = { strip: [6, 9, 12], tiles: [3, 6, 9] };
  // The list page that the title of a row opens, and the forms of that page, its default first.
  const pageOf = (kind) =>
    ({ added: "albums", heard: "recordings", saved: "recordings", iphone: "recordings" })[kind] || kind;
  // ADR 0061: the On this iPhone row opens Recordings with the On this iPhone term.
  const IPHONE = "iphone:On this iPhone";
  const PAGE_FORMS = {
    composers: { rich: "Rich list", compact: "Compact list", grid: "Grid" },
    performers: { rich: "Rich list", compact: "Compact list", grid: "Grid" },
    albums: { grid: "Grid", rich: "Rich list" },
    recordings: { rich: "Rich list", grid: "Grid" },
  };
  const FILTERS = { favourites: "favourites" };
  // A link opens a list page. Works, Recordings and Playlists have no link.
  const LINKS = {
    composers: "Composers",
    performers: "Performers",
    albums: "Albums",
    genres: "Genres",
    roles: "Roles",
    favourites: "Favourites",
  };
  // Composers and Favourites are rows of the default Library, so a new link list leaves them unchecked.
  const DEFAULT_LINKS = ["performers", "albums", "genres", "roles"];
  // The order of all links of a link list, the checked ones first, as the edit sheet shows them.
  const linkOrder = (checked) => [...checked, ...Object.keys(LINKS).filter((k) => !checked.includes(k))];
  // Saved searches of the specimen library: a name and the recordings that match it.
  const SAVED = {
    Baroque: (r) => (M.people[r.composer]?.born || 9999) < 1750,
    Symphonies: (r) => /symphon/i.test(r.work || ""),
  };

  let sample = { favourites: [], added: {}, heard: {}, known: {} };
  let data = null;

  const load = async () => {
    sample = await fetch("data/library.json").then((r) => r.json());
  };

  const make = (kind, extra = {}) =>
    fit({
      id: `${kind}-${Math.random().toString(36).slice(2, 7)}`,
      kind,
      source: "library",
      filter: "all",
      sort: "random",
      form: "strip",
      count: 9,
      conds: [],
      ...(kind === "links" ? { links: [...DEFAULT_LINKS], order: linkOrder(DEFAULT_LINKS) } : {}),
      ...START[kind],
      ...extra,
    });
  const defaults = () =>
    ["pick", "composers", "favourites", "links", "added", "heard", "iphone"].map((kind) =>
      make(kind, { id: `d-${kind}` }),
    );

  // ?rows=composers,albums, or ?rows=all for every kind.
  function fromParam(text) {
    if (!text) return defaults();
    const kinds = text === "all" ? Object.keys(KINDS) : text.split(",").filter((k) => KINDS[k]);
    return kinds.map((kind) => make(kind, { id: `p-${kind}` }));
  }

  // ---------- Titles ----------
  // A natural title is one whole string per kind and sort. A combination without one reads "Kind, qualifier".
  // The qualifier slot goes to the filter first; a sort that the title leaves out shows in the subtitle.
  const NATURAL = {
    "composers/best": "Best known composers",
    "composers/az": "Composers A to Z",
    "performers/best": "Best known performers",
    "performers/az": "Performers A to Z",
    "recordings/az": "Recordings A to Z",
    "recordings/newest": "Newest recordings",
    "albums/random": "Random albums",
    "albums/az": "Albums A to Z",
    "favourites/az": "Favourites A to Z",
    "favourites/newest": "Newest favourites",
  };
  // The Favourites term alone names the row as one whole string. Never heard is a qualifier: "Composers, never heard".
  const FAVOURITE_TITLE = {
    composers: "Favourite composers",
    performers: "Favourite performers",
    recordings: "Favourite recordings",
    albums: "Favourite albums",
  };
  function titleParts(row) {
    const base = KINDS[row.kind].label;
    if (row.kind === "pick" || row.kind === "links") return { head: base, namesSort: false };
    const sorted = row.kind !== "saved" && row.sort !== START[row.kind].sort;
    const terms = row.conds?.flat() ?? [];
    const favourite = terms.length === 1 && terms[0] === Filters.FAV ? FAVOURITE_TITLE[row.kind] : null;
    const natural = favourite || (sorted ? NATURAL[`${row.kind}/${row.sort}`] : null);
    const parts = { head: natural || base, namesSort: Boolean(natural) && !favourite };
    // One term names itself. Two or more terms make the row "filtered".
    if (row.kind === "saved") parts.qualifier = row.source;
    else if (favourite) {
      if (sorted) Object.assign(parts, { qualifier: SORTS[row.sort], namesSort: true });
    } else if (terms.length)
      parts.qualifier = terms.length === 1 ? Filters.SAY[terms[0]] || Filters.label(terms[0]) : "filtered";
    else if (FILTERS[row.filter] && row.kind !== "favourites") parts.qualifier = FILTERS[row.filter];
    else if (sorted && !natural) Object.assign(parts, { qualifier: SORTS[row.sort], namesSort: true });
    return parts;
  }
  function title(row) {
    const { head, qualifier } = titleParts(row);
    return qualifier ? `${head}, ${qualifier}` : head;
  }
  // The name of the kind, for a sheet heading: one short line at every text size. The settings under the heading
  // name the filter and the sort.
  const heading = (row) => KINDS[row.kind].label;

  // ---------- The specimen library as items ----------
  const today = () => new Date().toISOString().slice(0, 10);
  const day = (s) => (s ? Date.parse(s) : 0);
  const hash = (s) => [...s].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 2147483647, 7) || 7;
  // The same seed gives the same order all day.
  function shuffle(list, seed) {
    let s = hash(seed);
    const next = () => {
      s = (s * 16807) % 2147483647;
      return s / 2147483647;
    };
    return list
      .map((x) => [next(), x])
      .sort((a, b) => a[0] - b[0])
      .map((p) => p[1]);
  }

  const albumComplete = (album) => {
    const discs = new Map();
    for (const s of album.song)
      (discs.get(s.discNumber) || discs.set(s.discNumber, []).get(s.discNumber)).push(s.track);
    return [...discs.values()].every((t) => t.sort((a, b) => a - b).every((n, i) => n === i + 1));
  };
  const lead = (r) => r.performers[0]?.name || r.album.displayArtist || r.album.artist || "Various artists";
  const sized = (url, width) => url.replace(/\/\d+px-/, `/${width}px-`).split("?")[0];
  const fav = (key) => K.isFavourite(key) || sample.favourites.includes(key);

  function build() {
    const addedOf = (album) => day(sample.added[album.id]);
    const albums = [...M.albums.values()].map((a) => ({
      type: "album",
      id: a.id,
      name: a.name,
      fact: lead(a.recordings[0]),
      href: K.href("player.html", { album: a.id, back: "Library" }),
      album: a,
      fav: fav("album:" + a.id),
      added: addedOf(a),
      heard: Math.max(0, ...a.recordings.map((r) => day(sample.heard[r.id]))),
      complete: albumComplete(a),
      recs: a.recordings,
    }));
    const recordings = [...M.recordings.values()].map((r) => ({
      type: "recording",
      id: r.id,
      name: r.work || r.album.name,
      fact: lead(r),
      href: K.href("player.html", { recording: r.id, back: "Library" }),
      album: r.album,
      rec: r,
      fav: fav("rec:" + r.id),
      added: addedOf(r.album),
      heard: day(sample.heard[r.id]),
      complete: !K.partOf(r),
      recs: [r],
    }));
    const works = [...M.works.values()].map((w) => ({
      type: "work",
      id: w.id,
      name: w.name,
      // A work has no cover and no lead performer, so its fact line is the composer.
      fact: w.composer,
      href: K.href("work.html", { work: w.id, back: "Library" }),
      album: K.referenceRecording(w).album,
      fav: fav("work:" + w.id),
      added: Math.max(...w.recordings.map((r) => addedOf(r.album))),
      heard: Math.max(0, ...w.recordings.map((r) => day(sample.heard[r.id]))),
      complete: K.recordingLists(w).recordings.length > 0,
      recs: w.recordings,
    }));
    const byPerson = new Map();
    for (const r of M.recordings.values()) {
      for (const p of r.performers) {
        if (!p.name) continue;
        if (!byPerson.has(p.name)) byPerson.set(p.name, []);
        byPerson.get(p.name).push(r);
      }
    }
    // A page line counts `n` of `unit` in the words of its page; a card shows `fact`.
    const person = (name, type, n, unit, recs) => ({
      type,
      id: type + ":" + name,
      name,
      fact: K.count(n, unit),
      n,
      unit,
      href: K.personHref(name, { back: "Library" }),
      fav: fav((type === "composer" ? "composer:" : "performer:") + name),
      added: Math.max(0, ...recs.map((r) => addedOf(r.album))),
      heard: Math.max(0, ...recs.map((r) => day(sample.heard[r.id]))),
      complete: true,
      recs,
      // Sample data. The server has no such value; the app derives it from Wikidata sitelinks and page views.
      known: sample.known[name] ?? null,
    });
    // A composer is listed through a work. Missing person data never hides one. A composer who performs is a performer too.
    const composers = [...M.composers.values()]
      .filter((c) => c.works.size)
      .map((c) =>
        person(
          c.name,
          "composer",
          c.works.size,
          "work",
          [...c.works].flatMap((w) => w.recordings),
        ),
      );
    const performers = [...byPerson].map(([name, recs]) => person(name, "performer", recs.length, "recording", recs));
    const mixed = [
      ...composers.filter((x) => x.fav).map((x) => ({ ...x, fact: "Composer" })),
      ...albums.filter((x) => x.fav).map((x) => ({ ...x, fact: "Album" })),
      ...recordings.filter((x) => x.fav).map((x) => ({ ...x, fact: "Recording" })),
    ];
    // Recently heard shows what the player shows: the album when the listener heard the album, else the recording.
    // An album of several recordings counts as heard when more than half of them were; its recordings then
    // never show alone. The server keeps no record of how a play began, so the plays decide.
    const albumHeard = (album) =>
      album.recordings.length > 1 &&
      album.recordings.filter((r) => sample.heard[r.id]).length * 2 > album.recordings.length;
    const heard = [...albums.filter((x) => albumHeard(x.album)), ...recordings.filter((x) => !albumHeard(x.album))];
    // On this iPhone: an album of several recordings when all of it is on this iPhone, else each recording.
    const whole = (album) => album.recordings.length > 1 && album.recordings.every(K.onIPhone);
    const iphone = [
      ...albums.filter((x) => whole(x.album)),
      ...recordings.filter((x) => K.onIPhone(x.rec) && !whole(x.album)),
    ];
    const counts = {
      composers: composers.length,
      performers: performers.length,
      albums: albums.length,
      favourites: mixed.length,
    };
    return { composers, performers, works, recordings, albums, mixed, heard, iphone, counts };
  }
  const library = () => {
    if (data) return data;
    data = build();
    // A link tile counts the lines of its page.
    data.counts.genres = values("genres").length;
    data.counts.roles = values("roles").length;
    return data;
  };

  // The items of a row before the count cuts them: the source, the saved search and the conditions.
  function pool(row, conds = row.conds) {
    let list = library()[KINDS[row.kind].unit];
    if (row.kind === "saved") list = list.filter((x) => SAVED[row.source]?.(x.rec));
    if (row.filter === "favourites") list = list.filter((x) => x.fav);
    if (row.sort === "heard") list = list.filter((x) => x.heard);
    if (conds?.length)
      list = list.filter((x) =>
        Filters.itemHit(x, conds, (rest) =>
          x.type === "performer" ? Filters.personHit(x.name, x.recs, rest) : Filters.hit(x.recs, rest),
        ),
      );
    return list;
  }
  // The recordings that the conditions of a row may reach: those of its source before any condition.
  const scopeOf = (row) => new Set(pool(row, []).flatMap((x) => x.recs));
  const matching = (row, conds) => pool(row, conds).length;

  function items(row) {
    const list = pool(row);
    const order = {
      random: () => shuffle(list, today() + row.id),
      // People without a value sort last, and the value itself never shows.
      best: () => [...list].sort((a, b) => (b.known ?? -1) - (a.known ?? -1) || a.name.localeCompare(b.name)),
      newest: () => [...list].sort((a, b) => b.added - a.added),
      heard: () => [...list].sort((a, b) => b.heard - a.heard),
      az: () => [...list].sort((a, b) => a.name.localeCompare(b.name)),
    };
    return order[row.sort]().slice(0, row.count);
  }
  // A row with nothing to show hides on the tab.
  function empty(row) {
    if (row.kind === "pick") return !pickOf(row);
    if (row.kind === "links") return !row.links.length;
    if (row.kind === "iphone") return false;
    return !pool(row).length;
  }

  // ---------- Settings: what each row kind offers ----------
  const savedNames = () => Object.fromEntries(Object.keys(SAVED).map((k) => [k, k]));
  function sourceOptions(row) {
    if (UNIT_KINDS.includes(row.kind)) return Object.fromEntries(UNIT_KINDS.map((k) => [k, KINDS[k].label]));
    if (row.kind === "saved") return savedNames();
    if (row.kind === "pick") return { library: "Whole library", ...savedNames() };
    return { [row.kind]: SOURCE_NAME[row.kind] };
  }
  const sourceValue = (row) =>
    UNIT_KINDS.includes(row.kind) ? row.kind : ["saved", "pick"].includes(row.kind) ? row.source : row.kind;
  const sortOptions = (row) => Object.fromEntries((SORT_KINDS[row.kind] || []).map((k) => [k, SORT_LABELS[k]]));
  // Faces for people, covers or tiles for the rest. Favourites mix faces and covers, so they stay a strip.
  function formOptions(row) {
    if (PEOPLE.includes(row.kind)) return { strip: "Strip of faces" };
    if (row.kind === "favourites") return { strip: "Strip of faces and covers" };
    return { strip: "Strip of covers", tiles: "Tiles of covers" };
  }
  // The forms of the page that the title opens. Favourites has one form, so its row has no Page line.
  const pageOptions = (row) => PAGE_FORMS[pageOf(row.kind)] || {};
  const countOptions = (row) => Object.fromEntries(COUNTS[row.form].map((n) => [n, String(n)]));
  // Keeps sort, form, count, page form and links valid for the kind after any change.
  function fit(row) {
    if (row.kind === "links") {
      row.links = row.links.filter((k) => LINKS[k]);
      row.order = row.order.filter((k) => LINKS[k]);
    }
    if (SORT_KINDS[row.kind] && !SORT_KINDS[row.kind].includes(row.sort)) row.sort = START[row.kind].sort;
    if (!formOptions(row)[row.form]) row.form = "strip";
    if (!COUNTS[row.form].includes(row.count)) row.count = 9;
    if (!pageOptions(row)[row.page]) row.page = Object.keys(pageOptions(row))[0] ?? null;
    return row;
  }
  function apply(row, field, value) {
    if (field === "source") {
      // Another page opens in its own default form. The same source keeps the chosen form.
      if (value !== sourceValue(row)) row.page = null;
      if (UNIT_KINDS.includes(row.kind)) row.kind = value;
      else row.source = value;
    } else if (field === "count") row.count = Number(value);
    else row[field] = value;
    fit(row);
  }
  // The subtitle: what the row shows, minus what the title already says. Parts join with commas.
  // Sort names have a lower case form for the middle of a line and a sentence case form for the start.
  function facts(row) {
    if (row.kind === "pick") return `Sentence, from ${row.source === "library" ? "the whole library" : row.source}`;
    if (row.kind === "links") return row.links.map((k) => LINKS[k]).join(", ") || "No links";
    const noun =
      row.form === "tiles"
        ? "tiles"
        : PEOPLE.includes(row.kind)
          ? "faces"
          : row.kind === "favourites"
            ? "faces and covers"
            : "covers";
    const named = titleParts(row).namesSort;
    const terms = row.conds?.flat() ?? [];
    // The title names the source of these kinds. The other kinds name it only here.
    const parts = [];
    if (!["favourites", "saved", ...UNIT_KINDS].includes(row.kind)) parts.push(sourceOptions(row)[sourceValue(row)]);
    if (terms.length > 1) parts.push(Filters.short(row.conds));
    if (!named) parts.push(parts.length ? SORTS[row.sort] : SORT_LABELS[row.sort]);
    parts.push(`${row.count} ${noun}`);
    return parts.join(", ");
  }

  // The row setup stays on the device. A page with ?rows= is a specimen view and keeps nothing.
  const STORE = "library.rows";
  const stored = () => {
    const rows = K.store(STORE);
    return Array.isArray(rows) ? rows.filter((row) => KINDS[row.kind]).map(fit) : null;
  };
  const keep = (rows) => K.store(STORE, rows);

  // ---------- Drawing ----------
  const toast = (text) => {
    document.querySelector(".toast")?.remove();
    const t = K.toast(text);
    document.body.append(t);
    setTimeout(() => K.leaveInPlace(t), 1600);
  };
  const stub = (a, text) =>
    a.addEventListener("click", (e) => {
      e.preventDefault();
      toast(text);
    });

  const initials = (name) =>
    name
      .split(/\s+/)
      .filter((w) => /^\p{Lu}/u.test(w))
      .map((w) => w[0])
      .slice(0, 2)
      .join("");

  // A card is up to a full strip wide from AX3, so the image is fetched at that width.
  function face(x) {
    const url = M.people[x.name]?.picture?.url;
    if (url) return el("img", { class: "lib-face", src: sized(url, 500), alt: "", loading: "lazy" });
    return el("div", { class: "lib-face t-footnote" }, initials(x.name));
  }
  const picture = (x) =>
    x.type === "composer" || x.type === "performer" ? face(x) : K.coverImage(x.album, "cover", 500);

  // One shape per row: faces, covers or both. Faces are round and centred; covers are square.
  function shape(list) {
    const faces = list.filter((x) => x.type === "composer" || x.type === "performer").length;
    return faces === list.length ? "faces" : faces ? "mixed" : "covers";
  }
  function card(x, look) {
    const node = el(
      "a",
      { class: `lib-card ${look}`, href: x.href },
      el("div", { class: "lib-img" }, picture(x)),
      el(
        "div",
        { class: "lib-cap" },
        el("div", { class: "lib-name t-subheadline" }, x.name),
        el("div", { class: "lib-fact t-footnote secondary" }, x.fact),
      ),
    );
    return K.dim(node, x.recs);
  }
  // A row opens its page in the sort, conditions and page form of the row. A link tile opens the standard page.
  function destination(kind, row = null) {
    const page = pageOf(kind);
    // Genres and Roles are plain value lists with their own page.
    if (page === "genres" || page === "roles") return K.href("values.html", { kind: page });
    if (!["composers", "performers", "albums", "recordings", "favourites"].includes(page)) return null;
    // A random people row hands its people to the page, which shows them first.
    const today = row?.sort === "random" && PEOPLE.includes(page);
    return K.href("list.html", {
      kind: page,
      conds:
        kind === "iphone"
          ? JSON.stringify([[IPHONE], ...(row?.conds || [])])
          : row?.conds.length
            ? JSON.stringify(row.conds)
            : null,
      sort: row && ["az", "best", "heard"].includes(row.sort) ? row.sort : null,
      form: row?.page ?? null,
      today: today ? JSON.stringify(items(row).map((x) => x.name)) : null,
    });
  }
  function frameItems(kind) {
    return library()[kind === "favourites" ? "mixed" : kind] || library().composers;
  }
  // The value lines of the Genres and Roles pages under the conditions, A to Z. A line names its term and counts
  // what its tap opens. A genre counts works; a recording without a work tag counts as one work.
  // A role counts the people of the page that it opens, so the count always equals that page's count.
  const ROLES = ["arranger", "composer", "conductor", "lyricist", "performer"];
  // The app words a role, so roles sort by their worded name in the app language.
  function values(kind, conds = [], locale = "en", word = (role) => role) {
    const { recs } = Filters.index();
    const name = (a, b) => a.name.localeCompare(b.name, locale);
    if (kind === "genres") {
      const works = new Map();
      for (const x of recs) {
        if (!Filters.passes(x, conds)) continue;
        for (const t of x.terms) {
          if (!t.startsWith("genre:")) continue;
          if (!works.has(t)) works.set(t, new Set());
          works.get(t).add(x.r.work ? `${x.r.composer}|${x.r.work}` : x.r.id);
        }
      }
      return [...works].map(([term, set]) => ({ name: Filters.label(term), term, n: set.size, sub: false })).sort(name);
    }
    const { composers, performers } = library();
    const people = (role) =>
      role === "composer"
        ? composers.filter((c) => Filters.hit(c.recs, conds)).length
        : performers.filter((p) => Filters.personHit(p.name, p.recs, role ? [...conds, [role]] : conds)).length;
    const tagged = new Set();
    for (const r of M.recordings.values())
      for (const song of r.songs) for (const c of song.contributors || []) tagged.add(c.role);
    const groups = [];
    for (const role of ROLES.filter((r) => tagged.has(r))) {
      const term = role === "composer" || role === "performer" ? null : `role:${role[0].toUpperCase()}${role.slice(1)}`;
      const n = role === "composer" ? people("composer") : people(term);
      if (!n) continue;
      const head = { role, name: word(role), term, n, sub: false };
      // The subRoles stand under Performers, indented.
      const subs =
        role !== "performer"
          ? []
          : [...Filters.index().allTerms.keys()]
              .filter((t) => t.startsWith("role:"))
              .map((t) => ({ role, name: Filters.label(t), term: t, n: people(t), sub: true }))
              .filter((x) => x.n)
              .sort(name);
      groups.push([head, ...subs]);
    }
    return groups.sort((a, b) => name(a[0], b[0])).flat();
  }
  function head(row) {
    const a = el(
      "a",
      { class: "section-head lib-head t-footnote", href: destination(row.kind, row) || "#" },
      el("span", {}, title(row)),
      el("span", { class: "link", html: K.ICON.chevron }),
    );
    if (!destination(row.kind, row)) stub(a, "This page has no frame yet");
    return a;
  }
  function strip(row) {
    const list = items(row);
    // The On this iPhone row stays when it is empty, with one hint line.
    if (!list.length && row.kind === "iphone")
      return el(
        "div",
        {},
        head(row),
        el("p", { class: "lib-hint t-subheadline secondary" }, "Recordings that you download or play show here."),
      );
    if (!list.length) return null;
    const look = shape(list);
    const body =
      row.form === "tiles"
        ? el("div", { class: "lib-tiles" }, ...list.map((x) => card(x, look)))
        : el("div", { class: `lib-strip ${look}` }, ...list.map((x) => card(x, look)));
    return el("div", {}, head(row), body);
  }
  function links(row) {
    const counts = library().counts;
    if (!row.links.length) return null;
    return el(
      "div",
      { class: "lib-links" },
      ...row.links.map((k) =>
        el(
          "a",
          { href: destination(k) },
          el("span", { class: "num t-headline" }, String(counts[k])),
          el("span", { class: "t-footnote secondary" }, LINKS[k]),
        ),
      ),
    );
  }

  // The Daily pick: only complete recordings and albums, drawn with the date as the seed. No history.
  function pickOf(row) {
    const lib = library();
    let pool = [...lib.recordings.filter((x) => x.rec.work), ...lib.albums].filter(
      (x) => x.complete && K.cover(x.album),
    );
    if (row.source !== "library" && SAVED[row.source]) pool = pool.filter((x) => x.rec && SAVED[row.source](x.rec));
    pool.sort((a, b) => a.id.localeCompare(b.id));
    return pool.length ? pool[hash(today()) % pool.length] : null;
  }
  function pick(row) {
    const x = pickOf(row);
    if (!x) return null;
    // The title and the cover open the recording or the album that the sentence names, never its work.
    const open = x.href;
    const who = (name) => el("a", { class: "who link", href: K.personHref(name, { back: "Library" }) }, name);
    const composer = x.rec?.composer && M.people[x.rec.composer] ? x.rec.composer : null;
    const l = x.rec ? lead(x.rec) : x.fact;
    const leadLink = l && M.people[l] ? who(l) : null;
    const title = K.dim(el("a", { class: "title link", href: open }, x.name), x.recs);
    // The app localises one whole string for each case (title only, with composer, with lead, with both), never parts.
    const sentence = el(
      "p",
      { class: "dp-text t-title2", lang: "en" },
      "Today from your library:" + NB,
      title,
      composer ? [" by ", who(composer)] : null,
      leadLink ? [", with ", leadLink] : null,
      ".",
    );
    const art = K.dim(
      el("a", { class: "art", href: open, "aria-label": x.name }, K.coverImage(x.album, "cover", 250)),
      x.recs,
    );
    return el("div", { class: "lib-pick" }, art, sentence);
  }

  // Onboarding: the ten composers with the most works, as a Composers row of faces. The people pass looks up these
  // ten first, so their pictures are there when the row shows.
  function firstComposers(count = 10) {
    const list = [...library().composers].sort((a, b) => b.n - a.n || a.name.localeCompare(b.name)).slice(0, count);
    // The title opens the Composers page, as the title of a Composers row does.
    const title = el(
      "a",
      { class: "section-head lib-head t-footnote", href: K.href("list.html", { kind: "composers", back: "Library" }) },
      el("span", {}, KINDS.composers.label),
      el("span", { class: "link", html: K.ICON.chevron }),
    );
    return el("div", {}, title, el("div", { class: "lib-strip faces" }, ...list.map((x) => card(x, "faces"))));
  }

  // The node of a row, or null when it has nothing to show.
  function render(row) {
    if (row.kind === "pick") return pick(row);
    if (row.kind === "links") return links(row);
    return strip(row);
  }

  // Draws the rows into the host. update(rows) redraws only rows that changed, so the tab changes live.
  function mount(host, rows, opts = {}) {
    const state = { selected: opts.selected || null, selecting: !!opts.selecting, onSelect: opts.onSelect };
    const wraps = new Map();
    host.addEventListener(
      "click",
      (e) => {
        const wrap = e.target.closest(".lib-row");
        if (!state.selecting || !wrap) return;
        e.preventDefault();
        e.stopPropagation();
        state.onSelect?.(wrap.dataset.row);
      },
      true,
    );
    const paint = (list) => {
      const live = new Set(list.map((r) => r.id));
      for (const id of [...wraps.keys()]) if (!live.has(id)) wraps.delete(id);
      host.replaceChildren(
        ...list.map((row) => {
          const sig = JSON.stringify(row);
          let entry = wraps.get(row.id);
          if (!entry || entry.sig !== sig) {
            const wrap = entry ? entry.wrap : el("div", { class: "lib-row", "data-row": row.id });
            const node = render(row);
            wrap.replaceChildren(...(node ? [node] : []));
            wrap.hidden = !node;
            entry = { sig, wrap };
            wraps.set(row.id, entry);
          }
          entry.wrap.classList.toggle("sel", state.selected === row.id);
          return entry.wrap;
        }),
      );
    };
    host.classList.toggle("lib-selecting", state.selecting);
    paint(rows);
    return {
      update(list) {
        rows = list;
        paint(list);
      },
      // Offline came or went: every card asks again whether it dims.
      repaint() {
        wraps.clear();
        paint(rows);
      },
      // Tints one row. With scroll, the row moves to the top of the page.
      select(id, { scroll = false } = {}) {
        state.selected = id;
        for (const [rid, { wrap }] of wraps) wrap.classList.toggle("sel", rid === id);
        const wrap = wraps.get(id)?.wrap;
        const page = host.closest(".scroll");
        if (scroll && wrap && page) {
          // The page pads its top for the status bar and the navigation bar. The row stops below that.
          const chrome = parseFloat(getComputedStyle(page).paddingTop) || 0;
          const top = wrap.getBoundingClientRect().top - page.getBoundingClientRect().top + page.scrollTop - chrome;
          K.glideTo(page, top);
        }
      },
      // Brings a row into view with the smallest move, clear of the top chrome and of the sheet.
      reveal(id) {
        const wrap = wraps.get(id)?.wrap;
        const page = host.closest(".scroll");
        if (!wrap || !page) return;
        const chrome = parseFloat(getComputedStyle(page).paddingTop) || 0;
        const view = page.getBoundingClientRect();
        const box = wrap.getBoundingClientRect();
        const sheet = window.Frame && state.selecting ? Frame.height() : 0;
        const above = box.top - view.top - chrome;
        const below = box.bottom - (view.bottom - sheet);
        if (above < 0) K.glideTo(page, page.scrollTop + above);
        else if (below > 0) K.glideTo(page, page.scrollTop + below);
      },
      // In select mode a tap on a row selects it and opens nothing.
      selecting(on) {
        state.selecting = on;
        host.classList.toggle("lib-selecting", on);
        // Room under the rows, so the last row can scroll to the top above the sheet.
        host.style.paddingBottom = on && window.Frame ? `${Frame.height()}px` : "";
      },
    };
  }

  window.Library = {
    firstComposers,
    frameItems,
    values,
    initials,
    sized,
    KINDS,
    LINKS,
    UNIT_KINDS,
    defaults,
    make,
    fromParam,
    title,
    heading,
    items,
    render,
    mount,
    load,
    empty,
    matching,
    scopeOf,
    sourceOptions,
    sourceValue,
    sortOptions,
    formOptions,
    pageOptions,
    countOptions,
    apply,
    facts,
    linkOrder,
    stored,
    keep,
  };
})();
