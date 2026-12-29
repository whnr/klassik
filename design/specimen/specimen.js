// The specimen frame: data model, specimen look, app chrome, timeline, mini player and sheet.
// Pages call K.start(render). Looks come from tokens.css and the decided drawn views.

const K = (() => {
  const params = new URLSearchParams(location.search);
  // Links made before the tab key had this name still open the right tab.
  if (params.has("place")) {
    if (!params.has("tab")) params.set("tab", params.get("place"));
    params.delete("place");
  }
  // The page name lets the CSS keep inset grouped lists in Settings (the token sheet) only.
  document.documentElement.dataset.page = location.pathname.split("/").pop().replace(".html", "") || "index";
  // Variant files carry the stamp of specimen.js, so Safari loads new copies with it.
  const STAMP = document.currentScript ? new URL(document.currentScript.src).searchParams.get("v") || "" : "";
  // The player overlay shows its page in a frame over the tab; the frame has no chrome of its own.
  const embedded = params.get("embed") === "player";
  // The specimen states that every link carries on. The names of the prototypes under review join them.
  const CARRIED = [
    "theme",
    "paper",
    "contrast",
    "size",
    "playing",
    "side",
    "edge",
    "tab",
    "quality",
    "library",
    "offline",
    "iphone",
    "tips",
    "progress",
  ];
  const SIZES = [
    "xSmall",
    "small",
    "medium",
    "large",
    "xLarge",
    "xxLarge",
    "xxxLarge",
    "AX1",
    "AX2",
    "AX3",
    "AX4",
    "AX5",
  ];
  const ROMAN = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV", "XVI"];
  const ENSEMBLE = new Set(["Orchestra", "Choir", "Ensemble", "Trio", "Quartet"]);

  function store(key, value) {
    try {
      if (value === undefined) return JSON.parse(sessionStorage.getItem("specimen." + key) || "null");
      sessionStorage.setItem("specimen." + key, JSON.stringify(value));
    } catch {
      return null;
    }
  }

  // Settings come from the link only, so a page opened without parameters shows the defaults. Links carry them on.
  function setting(name, fallback) {
    return params.get(name) || fallback;
  }

  function href(path, extra = {}) {
    const p = new URLSearchParams();
    for (const name of CARRIED) if (params.get(name)) p.set(name, params.get(name));
    for (const [k, v] of Object.entries(extra)) if (v != null) p.set(k, v);
    const q = p.toString();
    return path + (q ? "?" + q : "");
  }

  function el(tag, attrs = {}, ...children) {
    const node = document.createElement(tag);
    // Safari fetches an image as soon as src is set: crossorigin must come first, or a canvas cannot read it.
    if ("crossorigin" in attrs) node.setAttribute("crossorigin", attrs.crossorigin);
    for (const [k, v] of Object.entries(attrs)) {
      if (v == null || v === false) continue;
      if (k.startsWith("on")) node.addEventListener(k.slice(2), v);
      else if (k === "html") node.innerHTML = v;
      else node.setAttribute(k, v === true ? "" : v);
    }
    for (const c of children.flat())
      if (c != null && c !== false) node.append(c.nodeType ? c : document.createTextNode(c));
    return node;
  }

  const ICON = {
    waiting:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="12" r="9.5"/><path d="M9.5 8.5v7M14.5 8.5v7"/></svg>',
    offline:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M2.5 9a14 14 0 0 1 19 0M5.5 12.3a9.5 9.5 0 0 1 13 0M8.6 15.5a5 5 0 0 1 6.8 0"/><circle cx="12" cy="19" r="1.2" fill="currentColor"/><path d="M4 3.5l16 17"/></svg>',
    back: '<svg viewBox="0 0 13 21" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M11 2 2.5 10.5 11 19"/></svg>',
    chevron:
      '<svg class="chevron" viewBox="0 0 8 14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m1.5 1.5 5 5.5-5 5.5"/></svg>',
    play: '<svg viewBox="0 0 14 14" fill="currentColor"><path d="M3 1.6v10.8c0 .6.6.9 1.1.6l8.6-5.4c.5-.3.5-.9 0-1.2L4.1 1C3.6.7 3 1 3 1.6z"/></svg>',
    pause:
      '<svg viewBox="0 0 14 14" fill="currentColor"><rect x="2.5" y="1.5" width="3.2" height="11" rx="1"/><rect x="8.3" y="1.5" width="3.2" height="11" rx="1"/></svg>',
    prev: '<svg viewBox="0 0 14 14" fill="currentColor"><rect x="1.5" y="2" width="2" height="10" rx="1"/><path d="M12.5 2.6v8.8c0 .5-.6.8-1 .5L4.4 7.5c-.4-.3-.4-.8 0-1L11.5 2c.4-.3 1 0 1 .6z"/></svg>',
    next: '<svg viewBox="0 0 14 14" fill="currentColor"><rect x="10.5" y="2" width="2" height="10" rx="1"/><path d="M1.5 2.6v8.8c0 .5.6.8 1 .5l7.1-4.4c.4-.3.4-.8 0-1L2.5 2c-.4-.3-1 0-1 .6z"/></svg>',
    library:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M5 4v16M10 4v16M15 5l4 15"/></svg>',
    chronology:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M7 3v18M12 6v12M17 2v15"/><circle cx="7" cy="9" r="1.6" fill="currentColor"/><circle cx="12" cy="13" r="1.6" fill="currentColor"/><circle cx="17" cy="7" r="1.6" fill="currentColor"/></svg>',
    settings:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="12" cy="12" r="3.2"/><path d="M12 2.8v3M12 18.2v3M2.8 12h3M18.2 12h3M5.5 5.5l2.1 2.1M16.4 16.4l2.1 2.1M5.5 18.5l2.1-2.1M16.4 7.6l2.1-2.1"/></svg>',
    search:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="10.5" cy="10.5" r="6.5"/><path d="m15.5 15.5 5 5"/></svg>',
    updown:
      '<svg class="updown" viewBox="0 0 10 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="m1.5 5.5 3.5-4 3.5 4M1.5 10.5l3.5 4 3.5-4"/></svg>',
    check:
      '<svg class="check" viewBox="0 0 14 12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m1.5 6.5 3.5 3.5 7.5-8.5"/></svg>',
    note: '<svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor"><path d="M9 17.5a3 3 0 1 1-2-2.8V5l11-2v11.5a3 3 0 1 1-2-2.8V6.3L9 7.6z"/></svg>',
  };

  // The favourite mark of design/marks/fermata.svg: the engraved arc, the accent at full strength when set and a quiet grey when not.
  const FERMATA =
    "M0 14.5A8.5 10.5 0 0 1 17 14.5H16.3A7.8 7.9 0 0 0 0.7 14.5Z M10.9 11.9A2.4 2.4 0 1 1 6.1 11.9A2.4 2.4 0 1 1 10.9 11.9Z";
  function fermata(on, small = false) {
    const colour = on ? "var(--color-favourite)" : "var(--color-favourite-off, var(--color-text-secondary))";
    const span = el("span", {
      class: "fermata" + (small ? " small" : ""),
      role: "img",
      "aria-label": on ? "Favourite" : "Not a favourite",
    });
    span.innerHTML = `<svg viewBox="0 4 17 10.5" width="100%" height="100%"><path d="${FERMATA}" fill="${colour}"/></svg>`;
    return span;
  }

  function time(seconds) {
    const s = Math.max(0, Math.round(seconds));
    const h = Math.floor(s / 3600),
      m = Math.floor((s % 3600) / 60),
      r = String(s % 60).padStart(2, "0");
    return h ? `${h}:${String(m).padStart(2, "0")}:${r}` : `${m}:${r}`;
  }

  // ---------- Data model ----------
  const M = {
    albums: new Map(),
    recordings: new Map(),
    works: new Map(),
    composers: new Map(),
    artists: new Map(),
    covers: {},
    chronology: null,
  };

  // Under its work, a track shows its movement name. Without one it shows its title, less the work name in front.
  function movementTitle(song, work) {
    const name = work ? song.movements?.[0]?.name : null;
    if (name) return name;
    if (work && song.title.startsWith(work + ": ")) return song.title.slice(work.length + 2);
    return song.title;
  }

  const OWN_NUMBER = /^[([]?(?:(?:[IVXL]+|\d+)[a-z]?(?:[.):\]]|\s[-–—])|(?:No\.|Nos\.|Nr\.|N°|Nº)\s*\d)/;
  // The movement numbers of one work, one for each of its tracks: Roman up to 10 movements, Arabic above. A work
  // whose names bring their own numbers in at least half of the movements gets none.
  function movementNumbers(songs) {
    const tags = songs.map((s) => (s.works?.[0] && s.movements?.[0]?.name ? s.movements[0] : null));
    const named = tags.filter(Boolean);
    if (named.filter((m) => OWN_NUMBER.test(m.name)).length * 2 >= named.length) return songs.map(() => null);
    const total = Math.max(0, ...named.map((m) => m.count || 0)) || named.length;
    return tags.map((m) => (m?.number ? (total > 10 ? String(m.number) : ROMAN[m.number - 1]) : null));
  }

  // A movement row: the number right-aligned in a column of its own, then the name. The hidden numbers make the
  // column as wide as the widest number of the work. Without any number there is no column.
  function numbered(name, number, numbers) {
    const all = [...new Set(numbers.filter(Boolean))];
    if (!all.length) return el("div", { class: "mv-title" }, el("span", { class: "mv-name" }, name));
    const hold = all.map((n) => el("span", { class: "hold", "aria-hidden": "true" }, n));
    return el(
      "div",
      { class: "mv-title" },
      el("span", { class: "mv-number nums" }, ...hold, el("span", {}, number)),
      el("span", { class: "mv-name" }, name),
    );
  }

  // One line of text, as the timeline label and the lock screen show it: "III. Adagio".
  function movementLine(song, item) {
    const work = song.works?.[0]?.name;
    const songs = item.songs.filter((s) => work && s.works?.[0]?.name === work);
    const number = work ? movementNumbers(songs)[songs.indexOf(song)] : null;
    return (number ? number + ". " : "") + movementTitle(song, work);
  }

  // A title with the favourite mark glued to its last word, so the mark never wraps alone.
  function titled(text, mark) {
    const cut = text.lastIndexOf(" ");
    const frag = document.createDocumentFragment();
    frag.append(text.slice(0, cut + 1), el("span", { style: "white-space: nowrap" }, text.slice(cut + 1), mark));
    return frag;
  }

  const personHref = (name, extra = {}) => href("person.html", { name, ...extra });

  function performersOf(songs, album) {
    const seen = new Map();
    for (const s of songs)
      for (const c of s.contributors || []) {
        if (c.role === "composer" || seen.has(c.artist.id)) continue;
        seen.set(c.artist.id, { id: c.artist.id, name: c.artist.name, role: c.role, subRole: c.subRole || null });
      }
    let list = [...seen.values()];
    if (!list.length) {
      list = (album.displayArtist || album.artist || "")
        .split(/,\s*|\s•\s/)
        .filter(Boolean)
        .map((name) => ({ id: null, name, role: "artist", subRole: null }));
    }
    const rank = (p) => (p.role === "conductor" ? 0 : p.role === "artist" ? 1 : ENSEMBLE.has(p.subRole) ? 3 : 2);
    return list.sort((a, b) => rank(a) - rank(b));
  }

  // ---------- Words: prose and plain words carry facts; no separator glyph ----------
  const NB = " ";
  // A number never wraps away from its word: "4 movements", "1 movement".
  function count(n, one, many = one + "s") {
    return `${n}${NB}${n === 1 ? one : many}`;
  }
  // Rounded to the minute, never under one: 41:58 is "42 minutes"; an hour and more reads "1 hour 14 minutes".
  function duration(seconds) {
    const m = Math.max(1, Math.round(seconds / 60)),
      h = Math.floor(m / 60),
      r = m % 60;
    return h ? [count(h, "hour"), r ? count(r, "minute") : null].filter(Boolean).join(" ") : count(m, "minute");
  }
  const LIST = new Intl.ListFormat("en-GB", { style: "long", type: "conjunction" });
  const joinNames = (names) => LIST.format(names);

  // The label of a role, in lowercase: CSS sets it as small caps.
  function roleLabel(p) {
    if (p.role === "artist") return null;
    if (p.role === "performer") return (p.subRole || "performer").toLowerCase();
    return p.role.toLowerCase();
  }
  // One line per role, in the order of the list; names without a role go last, unlabelled.
  function roleGroups(people) {
    const groups = new Map();
    for (const p of people) {
      const label = roleLabel(p);
      if (!groups.has(label)) groups.set(label, []);
      groups.get(label).push(p);
    }
    const out = [...groups].filter(([l]) => l !== null).map(([label, list]) => ({ label, list }));
    if (groups.has(null)) out.push({ label: null, list: groups.get(null) });
    return out;
  }
  const accessibilitySize = () => /^AX/.test(document.documentElement.dataset.typeSize || "");
  // One line per role: the small-cap label before its names, tied by a no-break space.
  // At accessibility sizes the label stands above its names, so a long label never takes half a line.
  function roleBlock(people, { link = (p) => p.name, extra = [] } = {}) {
    // ?edge=sort shows every name in the sort form some libraries tag ("Kubelík, Rafael").
    if (params.get("edge") === "sort") people = people.map((p) => ({ ...p, name: sortForm(p.name) }));
    const stacked = accessibilitySize();
    const line = (label, nameNodes) => {
      const names = el("span", { class: "names" }, ...nameNodes);
      if (!label) return el("div", { class: "role" }, names);
      const lab = el("span", { class: "label" }, label);
      return stacked
        ? el("div", { class: "role stacked" }, lab, names)
        : el("div", { class: "role" }, lab, NB + " ", names);
    };
    const nodes = (list) =>
      list.flatMap((p, i) => [i ? (i === list.length - 1 ? " and " : ", ") : null, link(p)]).filter(Boolean);
    const lines = [];
    for (const g of [...roleGroups(people), ...extra]) {
      // A name that holds a comma (a sort form) would make a comma list unreadable: each name of its role takes a line.
      if (g.list.length > 1 && g.list.some((p) => p.name.includes(",")))
        g.list.forEach((p) => {
          lines.push(line(g.label, [link(p)]));
        });
      else lines.push(line(g.label, nodes(g.list)));
    }
    return lines.length ? el("div", { class: "roles" }, ...lines) : null;
  }
  function sortForm(name) {
    const artist = [...M.artists.values()].find((a) => a.name === name);
    if (artist?.sortName?.includes(",")) return artist.sortName;
    const words = name.split(" ");
    return words.length > 1 && !ENSEMBLE_WORDS.test(name) ? `${words.at(-1)}, ${words.slice(0, -1).join(" ")}` : name;
  }
  const ENSEMBLE_WORDS =
    /orchest|choir|chor|ensemble|quartet|trio|philharm|consort|academy|sinfonia|kammer|soloists|singers|players|band|baroque|musica|collegium|concert/i;

  // The specimen library tags no lyricist or arranger, and no tag differs only in letter case. ?library=tagged adds
  // the real lyricists of three works and the arranger of one Requiem album. ?library=case also writes one genre and
  // one subRole in lower case on one album. ?library=plain removes every subRole. Every link carries the setting.
  function sampleTags(data, kind) {
    const credits = {
      "Matthäus-Passion, BWV 244": ["lyricist", "Picander"],
      "Die Schöpfung, Hob. XXI:2": ["lyricist", "Gottfried van Swieten"],
      "Schuberts Winterreise": ["lyricist", "Wilhelm Müller"],
    };
    const songs = data.albums.flatMap((a) => a.song.map((song) => ({ album: a, song })));
    if (kind === "plain") for (const { song } of songs) for (const c of song.contributors || []) delete c.subRole;
    if (kind !== "tagged" && kind !== "case") return;
    for (const { album, song } of songs) {
      const work = song.works?.[0]?.name;
      const credit =
        credits[work] ||
        (work === "Requiem in D minor, K. 626" && album.name === "Requiem"
          ? ["arranger", "Franz Xaver Süssmayr"]
          : null);
      if (credit)
        song.contributors = [
          ...(song.contributors || []),
          { role: credit[0], artist: { id: "sample-" + credit[1], name: credit[1] } },
        ];
    }
    if (kind !== "case") return;
    const lower = (test, change) => {
      const album = data.albums.find((a) => a.song.some(test));
      for (const song of album.song) if (test(song)) change(song);
    };
    lower(
      (s) => (s.genres || []).some((g) => g.name === "Baroque"),
      (s) => {
        for (const g of s.genres) if (g.name === "Baroque") g.name = "baroque";
      },
    );
    lower(
      (s) => (s.contributors || []).some((c) => c.subRole === "Piano"),
      (s) => {
        for (const c of s.contributors) if (c.subRole === "Piano") c.subRole = "piano";
      },
    );
  }

  function build(data, chronology) {
    if (params.get("library")) sampleTags(data, params.get("library"));
    M.covers = data.covers;
    M.chronology = chronology;
    for (const a of data.artists) M.artists.set(a.id, a);
    for (const album of data.albums) {
      M.albums.set(album.id, album);
      const groups = new Map();
      for (const song of album.song) {
        const work = song.works?.[0] ? song.works[0].name : null;
        const composer = song.displayComposer || null;
        const key = work ? `${album.id}|${composer}|${work}` : `${album.id}|album`;
        if (!groups.has(key)) groups.set(key, { id: key, album, work, composer, songs: [] });
        groups.get(key).songs.push(song);
      }
      album.recordings = [];
      for (const r of groups.values()) {
        r.performers = performersOf(r.songs, album);
        r.year = r.songs[0].year || album.year || null;
        r.duration = r.songs.reduce((t, s) => t + s.duration, 0);
        r.genres = [...new Set(r.songs.flatMap((s) => (s.genres || []).map((g) => g.name)))];
        r.grouping = (r.songs[0].groupings || [])[0] || null;
        M.recordings.set(r.id, r);
        album.recordings.push(r);
        if (r.work) {
          const wk = `${r.composer}|${r.work}`;
          if (!M.works.has(wk)) {
            const year = chronology.workYears[r.composer] ? chronology.workYears[r.composer][r.work] : null;
            M.works.set(wk, {
              id: wk,
              name: r.work,
              composer: r.composer,
              recordings: [],
              year: year ?? null,
              grouping: r.grouping,
              genres: new Set(),
            });
          }
          const w = M.works.get(wk);
          w.recordings.push(r);
          r.genres.forEach((g) => {
            w.genres.add(g);
          });
          r.workRef = w;
        }
        if (r.composer) {
          if (!M.composers.has(r.composer))
            M.composers.set(r.composer, {
              name: r.composer,
              works: new Set(),
              facts: chronology.composers[r.composer] || null,
            });
          if (r.workRef) M.composers.get(r.composer).works.add(r.workRef);
        }
      }
    }
  }

  // ---------- Favourites: specimen state on this device (ADR 0013 stores some on the server). ----------
  // Some works start as favourites, so Chronology shows accent dots on its first visit, also in a crowded year.
  const DEFAULT_FAVOURITES = [
    "work:Ludwig van Beethoven|Symphony No. 5 in C minor, Op. 67",
    "work:Ludwig van Beethoven|Symphony No. 9 in D minor, Op. 125",
    "work:Frédéric Chopin|Mazurka in A minor, KK IIb/4",
    "work:Frédéric Chopin|Piano Concerto No. 2 in F minor, Op. 21",
    "work:Wolfgang Amadeus Mozart|Clarinet Concerto in A major, K. 622",
    'work:Antonio Vivaldi|Violin Concerto in E major, Op. 8 No. 1, RV 269 "Spring"',
    "work:Antonín Dvořák|Symphony No. 9 in E minor, Op. 95",
    "composer:Frédéric Chopin",
  ];
  const favourites = new Set();
  const favouriteWatchers = [];
  function loadFavourites() {
    favourites.clear();
    for (const key of store("favourites") || DEFAULT_FAVOURITES) favourites.add(key);
  }
  loadFavourites();
  const isFavourite = (key) => favourites.has(key);
  function toggleFavourite(key) {
    favourites.has(key) ? favourites.delete(key) : favourites.add(key);
    store("favourites", [...favourites]);
    for (const f of favouriteWatchers) f();
  }
  // The session holds the favourites of all pages. A page shown again by Back, or under a frame that favourites,
  // reads them again, so a favourite set on another page shows at once.
  function onFavourites(f) {
    favouriteWatchers.push(f);
  }
  function reloadFavourites() {
    loadFavourites();
    for (const f of favouriteWatchers) f();
  }
  addEventListener("pageshow", (e) => e.persisted && reloadFavourites());
  addEventListener("storage", (e) => e.key === "specimen.favourites" && reloadFavourites());

  // A recording is partial when its tags prove a movement missing: they give a movement total, and a number from
  // 1 to the total is absent (CONTEXT.md, Partial). Without a total the recording is not partial.
  function partOf(r) {
    if (!r.work) return null;
    const total = Math.max(0, ...r.songs.map((s) => s.movements?.[0]?.count || 0));
    const numbers = new Set(r.songs.map((s) => s.movements?.[0]?.number));
    let present = 0;
    for (let n = 1; n <= total; n++) if (numbers.has(n)) present++;
    return total > 0 && present < total ? { present, total } : null;
  }
  const completeness = (r) => {
    const part = partOf(r);
    return part ? `${part.present} of ${part.total} movements` : null;
  };

  // Tiers: favourite recordings, favourite performers, favourite albums, the rest newest first (ADR 0013).
  function orderedRecordings(work) {
    const tier = (r) => {
      if (isFavourite("rec:" + r.id)) return 0;
      if (r.performers.some((p) => isFavourite("performer:" + p.name))) return 1;
      return isFavourite("album:" + r.album.id) ? 2 : 3;
    };
    return [...work.recordings].sort((a, b) => tier(a) - tier(b) || (b.year || 0) - (a.year || 0));
  }

  // Why a recording rose above the newest ones. A favourite recording needs no reason.
  function recordingReason(r) {
    if (isFavourite("rec:" + r.id)) return null;
    const person = r.performers.find((p) => isFavourite("performer:" + p.name));
    if (person) return `Favourite performer: ${person.name}`;
    return isFavourite("album:" + r.album.id) ? `Favourite album: ${r.album.name}` : null;
  }

  // The work page shows two lists, each in tier order.
  // The reference recording is the first of the main list, else the first partial one.
  function recordingLists(work) {
    const all = orderedRecordings(work);
    return { recordings: all.filter((r) => !partOf(r)), partial: all.filter((r) => partOf(r)) };
  }
  function referenceRecording(work) {
    const lists = recordingLists(work);
    // ADR 0061: offline, the reference is the first recording on this iPhone.
    if (offline()) {
      const local = lists.recordings.find(onIPhone) || lists.partial.find(onIPhone);
      if (local) return local;
    }
    return lists.recordings[0] || lists.partial[0];
  }

  // ---------- Offline (ADR 0061): Klassik cannot reach the server. ----------
  // ?offline=network or server picks the cause; Stay Offline holds the third cause on the device.
  const CAUSES = ["network", "server"];
  function offline() {
    if (store("offline.stay")) return "stay";
    return CAUSES.includes(params.get("offline")) ? params.get("offline") : null;
  }
  function stayOffline(on) {
    store("offline.stay", on || null);
    location.reload();
  }
  // Sample state: whole albums that are downloaded or cached, and single cached recordings of two more albums.
  // ?iphone=empty shows an iPhone with no music.
  const WHOLE_ALBUMS = [
    "0GVgnodpdATL1x3AGQIPqI",
    "1jh6ywbdsyJ6PfOURkSyOW",
    "5AhAJ4t6Q9HLhP3fjYHHhh",
    "4PYXmm1vLt0jIG465BRRWP",
    "5bjzP2Fi7OW10yXq9Kr3I0",
    "0rKpOKFRzHdNA0AgJ2K5CU",
    "6MbFGUFnJLoswdnWRoGffX",
  ];
  const SOME_OF = { "64HbQV0X1HES4YXv4Z2nCJ": 3, "48AK227YutuHSSq3DlZ7Ad": 2 };
  let local = null;
  function localSet() {
    if (local) return local;
    local = new Set();
    if (params.get("iphone") === "empty") return local;
    for (const id of WHOLE_ALBUMS) for (const r of M.albums.get(id)?.recordings || []) local.add(r.id);
    for (const [id, n] of Object.entries(SOME_OF))
      for (const r of (M.albums.get(id)?.recordings || []).slice(0, n)) local.add(r.id);
    return local;
  }
  // A recording is on this iPhone when every track is complete on the device; the sample keeps whole recordings.
  const onIPhone = (r) => Boolean(r && localSet().has(r.id));
  // Offline, a row dims at the highest level with nothing on this iPhone inside it.
  const dims = (recordings) => Boolean(offline()) && !recordings.some(onIPhone);
  const recordingsOf = (name) =>
    [...M.recordings.values()].filter((r) => r.composer === name || r.performers.some((p) => p.name === name));
  // Marks a row that has nothing on this iPhone. It stays tappable; VoiceOver reads why it is dim.
  function dim(node, recordings) {
    if (!dims(recordings)) return node;
    node.classList.add("off");
    const label = node.getAttribute("aria-label");
    if (label) node.setAttribute("aria-label", `${label}, Not on this iPhone`);
    else node.append(el("span", { class: "vh" }, "Not on this iPhone"));
    return node;
  }
  // MOCK: the swipe actions of a list row. iOS draws the real ones: the system List swipe, with its drag, widths,
  // spring and full swipe. This one mock serves every list page. It shows only which actions sit on which edge, in
  // which order and colour; its gesture and sizes are no design rule. `leading` and `trailing` list the actions as
  // the open row shows them, from left to right. A drag past the actions runs the outermost one, as a full swipe
  // does. A tap outside the open row closes it. `open` draws the row open; `?swipe=lead` or `trail` opens the first
  // row of the page that has that edge.
  const SWIPE_WIDTH = 78;
  const SWIPE = {
    download: { label: "Download", glyph: "↓", colour: "var(--color-swipe-download)" },
    favourite: { label: "Favourite", glyph: null, colour: "var(--color-swipe-favourite)" },
    playNext: { label: "Play Next", glyph: "⤒", colour: "var(--color-swipe-playNext)" },
    addToQueue: { label: "Add to Queue", glyph: "⤓", colour: "var(--color-swipe-addToQueue)" },
    delete: { label: "Delete", glyph: null, colour: "var(--swipe-destructive)" },
  };
  // The default edges of the Swipe Actions page. A person row has Favourite only; a work never downloads.
  const SWIPE_EDGES = {
    item: { leading: ["download", "favourite"], trailing: ["playNext", "addToQueue"] },
    work: { leading: ["favourite"], trailing: ["playNext", "addToQueue"] },
    person: { leading: ["favourite"], trailing: [] },
  };
  const TRASH =
    '<svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true"><path fill="currentColor" d="M6 1h4l.5 1.5H14V4H2V2.5h3.5zM3 5h10l-.7 9.2a1 1 0 0 1-1 .8H4.7a1 1 0 0 1-1-.8z"/></svg>';
  let swipeClose = null;
  const swipeAsked = params.get("swipe");
  document.addEventListener(
    "pointerdown",
    (e) => {
      if (swipeClose && !swipeClose.row.contains(e.target)) swipeClose();
    },
    true,
  );
  // An action is a key of SWIPE, or { key, label, run } to word it or make it do something.
  function swipe(row, { leading = [], trailing = [], open = null, text = (value) => value } = {}) {
    if (!leading.length && !trailing.length) return row;
    const action = (a) => {
      const spec = typeof a === "string" ? { key: a } : a;
      return { ...SWIPE[spec.key], ...spec };
    };
    const lead = leading.map(action);
    const trail = trailing.map(action);
    const panel = (acts, edge) =>
      el(
        "span",
        { class: "swipe-actions swipe-" + edge, "aria-hidden": "true" },
        ...acts.map((a) =>
          el(
            "span",
            {
              class: "swipe-action t-caption1",
              style: `background: ${a.colour}`,
              onclick: (e) => {
                e.preventDefault();
                e.stopPropagation();
                if (a.run) a.run();
                set(0);
              },
            },
            a.key === "favourite"
              ? fermata(true)
              : a.key === "delete"
                ? el("span", { html: TRASH })
                : el("span", { class: "t-body" }, a.glyph),
            text(a.label),
          ),
        ),
      );
    const leadBox = panel(lead, "lead");
    const trailBox = panel(trail, "trail");
    row.classList.add("swipe-row");
    row.setAttribute("draggable", "false");
    // The actions go first, so the row's own last element stays its trailing part.
    row.prepend(leadBox, trailBox);
    let x = 0;
    let start = null;
    let moved = false;
    const max = (side) => (side > 0 ? lead : trail).length * SWIPE_WIDTH;
    const full = () => Math.abs(x) > Math.max(max(x) + SWIPE_WIDTH, row.offsetWidth * 0.6);
    function close() {
      set(0);
    }
    close.row = row;
    function set(nx, dragging = false) {
      x = nx;
      row.classList.toggle("swipe-dragging", dragging);
      row.classList.toggle("swipe-full", dragging && full());
      row.dataset.swipe = x > 0 ? "lead" : x < 0 ? "trail" : "";
      row.style.setProperty("--swipe-x", x + "px");
      row.style.setProperty("--swipe-w", Math.abs(x) + "px");
      if (x && swipeClose !== close) {
        if (swipeClose) swipeClose();
        swipeClose = close;
      } else if (!x && swipeClose === close) swipeClose = null;
    }
    row.addEventListener("dragstart", (e) => e.preventDefault());
    row.addEventListener("pointerdown", (e) => {
      if (e.button || e.target.closest(".swipe-actions")) return;
      start = { x: e.clientX, y: e.clientY, from: x };
      moved = false;
    });
    row.addEventListener("pointermove", (e) => {
      if (!start) return;
      const dx = e.clientX - start.x;
      const dy = e.clientY - start.y;
      if (!moved) {
        if (Math.abs(dy) > 10 && Math.abs(dy) > Math.abs(dx)) start = null;
        if (!start || Math.abs(dx) < 10) return;
        moved = true;
        row.setPointerCapture(e.pointerId);
        row.classList.remove("pressed");
      }
      let nx = start.from + dx;
      if ((nx > 0 && !lead.length) || (nx < 0 && !trail.length)) nx = 0;
      set(Math.max(-row.offsetWidth, Math.min(row.offsetWidth, nx)), true);
    });
    const end = () => {
      if (!start) return;
      start = null;
      if (!moved) return;
      const acts = x > 0 ? lead : trail;
      if (x && full()) {
        const outer = x > 0 ? acts[0] : acts[acts.length - 1];
        if (outer.run) outer.run();
        set(0);
      } else set(Math.abs(x) > max(x) / 2 ? Math.sign(x) * max(x) : 0);
    };
    row.addEventListener("pointerup", end);
    row.addEventListener("pointercancel", end);
    // A drag or a tap on the open row only closes it: the row does not open its page.
    row.addEventListener(
      "click",
      (e) => {
        if (e.target.closest(".swipe-actions")) return;
        if (!moved && !x) return;
        e.preventDefault();
        e.stopPropagation();
        if (moved) moved = false;
        else set(0);
      },
      true,
    );
    const opened = (edge) => set(edge === "lead" ? max(1) : -max(-1));
    if (open === "lead" || open === "trail") opened(open);
    else if ((swipeAsked === "lead" && lead.length) || (swipeAsked === "trail" && trail.length)) {
      // A page that draws its rows again opens its new first row again.
      row.dataset.swipeAsked = "";
      requestAnimationFrame(() => {
        if (document.querySelector("[data-swipe-asked]") === row && !swipeClose?.row.isConnected) opened(swipeAsked);
      });
    }
    return row;
  }
  // The words of the status pill while Klassik is offline, the same on Library, Chronology and Search: the cause, then
  // the switch; never an alert. The dimmed rows show what plays, so it says nothing more. Its button and the Stay
  // Offline switch of Server Connection are one setting.
  const OFFLINE_LINE = {
    network: "This iPhone has no network.",
    server: "The server does not answer.",
    stay: "Offline, as you chose.",
  };
  // The player's line, in the place of the times, when what plays runs out of music on this iPhone.
  const OFFLINE_STOP = {
    network: "No network. The rest of the queue is not on this iPhone.",
    server: "The server does not answer. The rest of the queue is not on this iPhone.",
    stay: "Offline, as you chose. The rest of the queue is not on this iPhone.",
  };
  const offlineSwitch = (cause) => (cause === "stay" ? "Go Online" : "Stay Offline");
  function offlineWords(cause, text = (value) => value) {
    return [
      text(OFFLINE_LINE[cause]),
      " ",
      el(
        "button",
        { class: "tint", type: "button", onclick: () => stayOffline(cause !== "stay") },
        text(offlineSwitch(cause)),
      ),
    ];
  }
  /** The pill of a page that has no other status than offline. */
  function offlinePill(text) {
    const cause = offline();
    if (!cause) return null;
    const pill = statusPill();
    pill.say("offline", "offline", ...offlineWords(cause, text));
    return pill;
  }
  // A quiet line without a ground and without a switch, for a sheet that cannot load something.
  function offlineHint(...words) {
    return el(
      "p",
      { class: "offline-line t-footnote secondary", "data-id": "offline-line" },
      el("span", { class: "offline-icon", "aria-hidden": "true", html: ICON.offline }),
      el("span", {}, ...words),
    );
  }

  // ---------- The status pill ----------
  // One quiet ground under the title, as wide as the page: a mark, then the words. The page keeps one pill, and only
  // its words and its mark change. The words fade into the next ones, but a count that goes up does not fade.
  // The pill never truncates. It grows to AX1 and no further, so that the page below keeps its room.

  // The system spinner: eight bars around a centre. iOS draws it; the specimen approximates it.
  const BARS = 8;
  function spinner() {
    const ns = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(ns, "svg");
    svg.setAttribute("viewBox", "0 0 28 28");
    svg.setAttribute("aria-hidden", "true");
    for (let i = 0; i < BARS; i++) {
      const bar = document.createElementNS(ns, "rect");
      for (const [k, v] of Object.entries({ x: 12.6, y: 1.5, width: 2.8, height: 7.5, rx: 1.4 }))
        bar.setAttribute(k, v);
      bar.setAttribute("transform", `rotate(${(360 / BARS) * i} 14 14)`);
      // Turning, each bar trails the one ahead of it.
      bar.style.setProperty("--trail", String(1 - i * 0.1));
      svg.append(bar);
    }
    return svg;
  }

  function capStatus(node) {
    if (accessibilitySize()) node.dataset.typeSize = "AX1";
    else delete node.dataset.typeSize;
  }

  /** The pill. `room` lists every text that it can show, so that it is as tall as the tallest one from the start.
      `say(kind, mark, ...words)` changes it in place; the mark is spinner, waiting, offline or null. */
  function statusPill(room = []) {
    const mark = el("span", { class: "status-mark", "aria-hidden": "true" });
    // VoiceOver reads the new words of a kind; it does not read each count.
    const words = el("span", { class: "status-words", role: "status" });
    const text = el(
      "span",
      { class: "status-text" },
      ...room.map((line) => el("span", { class: "status-room", "aria-hidden": "true" }, line)),
      words,
    );
    const node = el("div", { class: "status-line t-footnote secondary", "data-id": "status-line" }, mark, text);
    capStatus(node);
    let shown = null;
    let sign = null;
    node.say = (kind, next, ...content) => {
      if (shown && shown !== kind && !node.hidden) {
        const gone = el("span", { class: "status-gone", "aria-hidden": "true" });
        gone.append(...words.childNodes);
        text.append(gone);
        leaveInPlace(gone);
        words.animate({ opacity: [0, 1] }, motion("inPlace"));
      }
      shown = kind;
      words.replaceChildren(...content);
      if (sign === next) return;
      sign = next;
      mark.classList.toggle("turning", next === "spinner");
      mark.replaceChildren();
      if (next === "spinner") mark.append(spinner());
      else if (next) mark.innerHTML = ICON[next];
    };
    return node;
  }

  // ---------- Playback: a pretend queue that ticks, so the timeline and the player move. ----------
  const QUEUES = {
    recording: {
      label: "Beethoven 5",
      items: [
        ["recording", "640qawSbxRzx7BX6z3M2wM", "Symphony No. 5 in C minor, Op. 67"],
        ["recording", null, "Symphony No. 9 in E minor, Op. 95"],
      ],
      start: [1, 95],
    },
    album: {
      label: "Chopin album",
      items: [
        ["album", "64HbQV0X1HES4YXv4Z2nCJ"],
        ["recording", "640qawSbxRzx7BX6z3M2wM", "Symphony No. 5 in C minor, Op. 67"],
      ],
      start: [1, 40],
    },
    // Round 25: a long work, and an album of three works, for the timeline's gaps.
    passion: { label: "Matthäus-Passion", items: [["album", "0E6R5t8dsTf408V87Y7Lct"]], start: [20, 60] },
    // More than ten movements: Arabic movement numbers.
    rite: {
      label: "The Rite of Spring",
      items: [["recording", "4PYXmm1vLt0jIG465BRRWP", "The Rite of Spring"]],
      start: [9, 60],
    },
    sonatas: { label: "Chopin sonatas", items: [["album", "3Is4qK0IBSlUYtEHMhh8YH"]], start: [4, 60] },
    weak: {
      label: "Weak tags",
      items: [
        ["album", "1KhEMYqfQA2bpiPvD5lSqV"],
        ["album", "6MbFGUFnJLoswdnWRoGffX"],
      ],
      start: [0, 200],
    },
    none: { label: "Nothing", items: [], start: [0, 0] },
  };
  const P = { queue: [], item: 0, index: 0, pos: 0, paused: false, net: null, listeners: new Set() };

  function resolveItem(spec) {
    const [kind, id, work] = spec;
    if (kind === "album") {
      const album = M.albums.get(id);
      return {
        spec,
        kind,
        id: "album:" + id,
        title: album.name,
        album,
        songs: album.song,
        recordings: album.recordings,
      };
    }
    let rec = null;
    for (const r of M.recordings.values())
      if (r.work === work && (!id || r.album.id === id)) {
        rec = r;
        break;
      }
    return {
      spec,
      kind,
      id: "rec:" + rec.id,
      title: rec.work,
      album: rec.album,
      songs: rec.songs,
      recordings: [rec],
      recording: rec,
    };
  }

  function startPlayback() {
    const name = setting("playing", "recording");
    const q = QUEUES[name] || QUEUES.recording;
    P.queue = q.items.map(resolveItem);
    const saved = store("play");
    if (saved && saved.name === name) {
      if (saved.queue) P.queue = saved.queue.map(resolveItem);
      Object.assign(P, {
        item: saved.item,
        index: saved.index,
        pos: saved.pos + (saved.paused ? 0 : (Date.now() - saved.at) / 1000),
        paused: saved.paused,
      });
    } else Object.assign(P, { item: 0, index: q.start[0], pos: q.start[1], paused: false });
    P.name = name;
    normalise();
    // The tab under the overlay owns the clock. Each page follows what the other writes to the shared session,
    // so a seek in the overlay frame moves the clock and the next tick does not undo it.
    addEventListener("storage", follow);
    if (!embedded)
      setInterval(() => {
        if (!P.paused && current()) {
          if (offlineSkip()) return emit();
          if (P.net) slowStep(0.5);
          else P.pos += 0.5;
          normalise();
          emit();
        }
      }, 500);
    addEventListener("pagehide", save);
  }

  function follow(event) {
    // A finger on the playback bar owns the position until it lifts.
    if (event.key !== "specimen.play" || !event.newValue || P.holding) return;
    const saved = JSON.parse(event.newValue);
    const ended = saved.item > P.item;
    if (saved.queue) P.queue = saved.queue.map(resolveItem);
    Object.assign(P, { item: saved.item, index: saved.index, pos: saved.pos, paused: saved.paused, net: saved.net });
    P.listeners.forEach((f) => {
      f();
    });
    if (ended) P.onItemEnd?.();
  }

  function save() {
    store("play", {
      name: P.name,
      queue: P.queue.map((q) => q.spec),
      item: P.item,
      index: P.index,
      pos: P.pos,
      paused: P.paused,
      net: P.net,
      at: Date.now(),
    });
  }
  const current = () => P.queue[P.item] || null;
  const song = () => (current() ? current().songs[P.index] : null);
  const songOn = (item, index) => onIPhone(item.recordings.find((r) => r.songs.includes(item.songs[index])));
  // ADR 0061: offline, the queue skips what is not on this iPhone. With nothing left, it pauses where it stands,
  // and the player shows the offline line in the place of the times.
  function offlineSkip() {
    if (!offline() || songOn(current(), P.index)) return false;
    for (let item = P.item; item < P.queue.length; item++)
      for (let index = item === P.item ? P.index : 0; index < P.queue[item].songs.length; index++)
        if (songOn(P.queue[item], index)) {
          Object.assign(P, { item, index, pos: 0 });
          return true;
        }
    P.paused = true;
    return true;
  }

  function normalise() {
    let item = current();
    while (item && P.pos >= item.songs[P.index].duration) {
      P.pos -= item.songs[P.index].duration;
      P.index++;
      if (P.index >= item.songs.length) {
        P.item++;
        P.index = 0;
        item = current();
        P.onItemEnd?.();
      }
    }
  }

  function emit() {
    save();
    P.listeners.forEach((f) => {
      f();
    });
  }
  // The slow connection of ADR 0060, faked: the buffer gains playable seconds slower than playback uses them.
  // `need` is the start target in seconds; the line shows after one second without sound.
  const SLOW = { fill: 2.5, play: 0.4, need: 8, line: 1, after: 4 };
  const SLOW_TEXT = {
    start: "Slow connection. Playback will start shortly.",
    stall: "Slow connection. Playback will continue shortly.",
  };
  function slowStart() {
    if (!current()) return;
    seek(P.index, 0);
    P.paused = false;
    P.net = { mode: "start", index: P.index, since: 0, buffered: 0, stalls: 0, line: null };
    emit();
  }
  function slowStep(dt) {
    const n = P.net;
    const length = current().songs[P.index].duration;
    if (n.index !== P.index) P.net = null;
    else if (n.mode === "play") {
      n.since += dt;
      // After the recovery the connection is fast again, and nothing shows.
      if (n.stalls && n.since >= SLOW.after) P.net = null;
      else if (P.pos + dt > n.buffered && n.buffered < length) Object.assign(n, { mode: "stall", since: 0, stalls: 1 });
      else {
        P.pos += dt;
        n.buffered = Math.min(length, n.buffered + SLOW.play * dt);
      }
    } else {
      n.buffered = Math.min(length, n.buffered + SLOW.fill * dt);
      n.since += dt;
      if (n.since >= SLOW.line) n.line = SLOW_TEXT[n.mode];
      if (n.buffered - P.pos >= SLOW.need || n.buffered >= length)
        Object.assign(n, { mode: "play", since: 0, line: null });
    }
  }
  // A seek lands at most on the last second of its movement; the end itself would end the queue item.
  function seek(index, pos = 0) {
    P.net = null;
    P.index = index;
    P.pos = Math.min(pos, current().songs[index].duration - 1);
    normalise();
    emit();
  }
  function playItem(item, index = 0) {
    P.queue = [item, ...P.queue.filter((q) => q.id !== item.id).slice(0, 1)];
    P.item = 0;
    P.paused = false;
    seek(index);
  }
  function togglePause() {
    P.paused = !P.paused;
    P.net = null;
    emit();
  }
  function onPlay(f) {
    P.listeners.add(f);
  }

  // ---------- Covers and the wash ----------
  function cover(album, width = 250) {
    const c = M.covers[album.id];
    if (!c) return null;
    return {
      url: c.url.replace(/\/\d+px-/, `/${width}px-`).split("?")[0],
      credit: `${c.title}, ${c.painter}, ${c.year}. ${c.licence}.`,
      page: c.page,
    };
  }

  function coverImage(album, cls = "cover", width = 250) {
    const c = cover(album, width);
    if (!c) {
      const none = el("div", { class: cls + " none", role: "img", "aria-label": "No cover" });
      none.innerHTML = ICON.note;
      return none;
    }
    return el("img", { class: cls, src: c.url, alt: "", loading: "lazy", crossorigin: "anonymous" });
  }

  // ---------- Motion ----------
  // Every motion runs on one of the four types of the token file, all on the standard iOS spring without bounce.
  // A motion that a finger starts goes on at the speed of the finger at lift-off. A motion that a tap starts begins at
  // rest. iOS moves its own parts (sheets, menus, row swipes, page push); their mocks here run on the types too.
  const motionToken = (name) =>
    getComputedStyle(document.documentElement)
      .getPropertyValue("--motion-" + name)
      .trim();
  const reducesMotion = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
  /** The duration in ms and the curve of a motion type. With Reduce Motion, those of the short cross-fade. */
  const motion = (type) => ({
    duration: parseFloat(motionToken(`transition-${type}-duration`)),
    easing: motionToken(`transition-${type}-easing`),
  });

  // How quickly the spring closes a gap, per second.
  const pace = () => (2 * Math.PI * 1000) / parseFloat(motionToken("duration-spring"));
  /** The spring from one number to another, from a speed per second: the place and the speed after some ms. */
  function spring(from, to, speed = 0) {
    const w = pace();
    const gap = from - to;
    // A higher speed towards the rest point would carry the view past it. The baseline has no overshoot.
    const push = Math.sign(gap) * Math.max(Math.sign(gap) * speed, -w * Math.abs(gap)) + w * gap;
    return {
      at: (ms) => to + (gap + (push * ms) / 1000) * Math.exp((-w * ms) / 1000),
      speedAt: (ms) => (push - w * (gap + (push * ms) / 1000)) * Math.exp((-w * ms) / 1000),
    };
  }

  // The distance in points of a view below its place, also while it moves.
  const below = (node) => new DOMMatrix(getComputedStyle(node).transform).f;
  function put(node, y) {
    for (const run of node.getAnimations()) if (run.id === "slide") run.cancel();
    node.style.transform = y ? `translateY(${y}px)` : "none";
  }
  // Moves a view on the spring to a distance below its place, from where it is and at a speed in points per second.
  function slide(node, to, speed = 0, done = () => {}) {
    const from = below(node);
    const gap = from - to;
    put(node, to);
    if (Math.abs(gap) < 0.5) return done();
    const animate = (timing) => {
      const run = node.animate({ transform: [`translateY(${from}px)`, `translateY(${to}px)`] }, timing);
      run.id = "slide";
      run.onfinish = done;
    };
    if (reducesMotion()) return animate(motion("rise"));
    const { at } = spring(from, to, speed);
    const way = [];
    for (let t = 0; !t || Math.abs(at(t) - to) > 0.5; t += 1000 / 60) way.push((from - at(t)) / gap);
    animate({ duration: (way.length * 1000) / 60, easing: `linear(${way.map((p) => p.toFixed(4)).join(", ")}, 1)` });
  }
  /** Slides a full-screen view up from the bottom edge. Reduce Motion fades it in at its place. */
  function rise(node) {
    if (reducesMotion()) return node.animate({ opacity: [0, 1] }, motion("rise"));
    put(node, innerHeight);
    slide(node, 0);
  }
  /** Slides a full-screen view out at the bottom edge. Reduce Motion fades it out where it is. */
  function sink(node, speed, done) {
    if (!reducesMotion()) return slide(node, innerHeight, speed, done);
    node.animate({ opacity: [1, 0] }, { ...motion("rise"), fill: "forwards" }).onfinish = done;
  }

  // Only the last moment before the lift counts, so a swipe that speeds up hands over its final speed, not its mean.
  const LIFT_WINDOW = 50;
  /** The view follows a finger on the grip down, and a finger can catch it while it moves. A pull of 120 points or a
      fling past `fling` points runs `leave` with the speed of the finger; less returns the view at that speed. */
  function pullDown(grip, node, { fling, leave, tap = () => {}, starts = () => true }) {
    let pull = null;
    grip.addEventListener("pointerdown", (e) => {
      if (!starts(e)) return;
      e.preventDefault();
      grip.setPointerCapture(e.pointerId);
      const from = below(node);
      put(node, from);
      pull = { y: e.clientY - from, from, dy: from, trail: [{ y: e.clientY, at: e.timeStamp }] };
    });
    grip.addEventListener("pointermove", (e) => {
      if (!pull) return;
      pull.dy = Math.max(0, e.clientY - pull.y);
      put(node, pull.dy);
      pull.trail.push({ y: e.clientY, at: e.timeStamp });
      while (pull.trail.length > 2 && e.timeStamp - pull.trail[1].at >= LIFT_WINDOW) pull.trail.shift();
    });
    const end = (e) => {
      if (!pull) return;
      const { from, dy, trail } = pull;
      pull = null;
      const first = trail[0];
      const last = trail.at(-1);
      // A finger that rested before it lifted has no speed.
      const rested = e.type === "pointercancel" || e.timeStamp - last.at > LIFT_WINDOW;
      const speed = rested ? 0 : ((last.y - first.y) / Math.max(1, last.at - first.at)) * 1000;
      if (e.type === "pointerup") {
        if (!from && dy < 6) {
          put(node, 0);
          return tap();
        }
        // A finger that moves up again as it lifts keeps the view. A fling carries a view for a quarter of a second.
        if (speed > -100 && (dy > 120 || dy + speed / 4 > fling)) return leave(speed);
      }
      slide(node, 0, speed);
    };
    grip.addEventListener("pointerup", end);
    grip.addEventListener("pointercancel", end);
  }

  // Runs rows between nothing and their full height. Reduce Motion only fades them. A run that turns round starts from
  // where the rows are, and the promise of the run that it replaces never resolves.
  function foldRows(nodes, folds) {
    const pose = (node) => {
      const { height, minHeight, paddingTop, paddingBottom, opacity } = getComputedStyle(node);
      return reducesMotion() ? { opacity } : { height, minHeight, paddingTop, paddingBottom, opacity };
    };
    const shut = { height: "0px", minHeight: "0px", paddingTop: "0px", paddingBottom: "0px", opacity: 0 };
    const none = reducesMotion() ? { opacity: 0 } : shut;
    return Promise.all(
      nodes.map(async (node) => {
        const running = node.getAnimations().filter((run) => run.id === "fold");
        const now = pose(node);
        for (const run of running) run.cancel();
        const full = pose(node);
        const from = running.length ? now : folds ? full : none;
        node.style.overflow = "hidden";
        const run = node.animate([from, folds ? none : full], motion("open"));
        run.id = "fold";
        await run.finished.catch(() => new Promise(() => {}));
        node.style.overflow = "";
      }),
    );
  }
  const unfold = (nodes) => foldRows(nodes, false);
  /** Folds rows away. The caller removes or hides them when the promise resolves. */
  const fold = (nodes) => foldRows(nodes, true);

  // The rows of a set. They slide out from under the title, the last one first, and back under it. The title stays, and
  // the rows below move with the edge.
  // - The edge has a speed limit: the top speed of the spring on a way of two rows with a title of one line. Each longer
  //   way runs at the limit and then slows down in the same way, so a long set opens as calmly as a short one.
  // - Only the rows that fill the screen below the title move. The others join out of sight at the end.
  // - A tap on the way turns the edge round from its present place and speed.
  // - Reduce Motion fades the rows in their place.
  const SET_ROWS = 2;
  /** Opens or closes the rows of a set under its title row. `make` draws the rows, `shown` holds those that show. */
  function setRows(head, make, shown = []) {
    let opens = shown.length > 0;
    let run = null;
    const height = (node) => node.getBoundingClientRect().height;
    const away = () => {
      for (const row of shown) row.remove();
      shown = [];
    };
    /** The title row, without the lines that a long title adds. */
    function oneLine() {
      const title = head.querySelector(".t-body");
      return height(head) - height(title) + parseFloat(getComputedStyle(title).lineHeight);
    }
    function begin() {
      const room = innerHeight - head.getBoundingClientRect().bottom;
      const moving = [];
      let way = 0;
      for (const row of shown) {
        if (moving.length && way >= room) {
          row.style.display = "none";
          continue;
        }
        moving.push({ row, top: way });
        way += height(row);
      }
      const limit = (SET_ROWS * oneLine() * pace()) / Math.E;
      run = { moving, way, limit, place: opens ? 0 : way, speed: 0, last: null };
      draw();
      requestAnimationFrame(step);
    }
    function draw() {
      const under = run.way - run.place;
      run.moving[0].row.style.marginTop = `${-under}px`;
      for (const { row, top } of run.moving) row.style.clipPath = `inset(${Math.max(0, under - top)}px 0 0)`;
    }
    function step(now) {
      const target = opens ? run.way : 0;
      let left = Math.min(1000 / 30, now - (run.last ?? now));
      run.last = now;
      // Small steps meet the limit at the same place at each frame rate.
      for (; left > 0; left -= 4) {
        const ms = Math.min(4, left);
        const { at, speedAt } = spring(run.place, target, run.speed);
        const reach = (run.limit * ms) / 1000;
        run.place += Math.max(-reach, Math.min(reach, at(ms) - run.place));
        run.speed = Math.max(-run.limit, Math.min(run.limit, speedAt(ms)));
      }
      if (Math.abs(target - run.place) >= 0.5 || Math.abs(run.speed) >= run.limit / 10) {
        draw();
        requestAnimationFrame(step);
        return;
      }
      for (const row of shown) row.style.marginTop = row.style.clipPath = row.style.display = "";
      run = null;
      if (!opens) away();
    }
    return () => {
      opens = !opens;
      if (run) return opens;
      if (opens && !shown.length) {
        shown = make();
        head.after(...shown);
      }
      if (!reducesMotion()) begin();
      else if (opens) unfold(shown);
      else fold(shown).then(away);
      return opens;
    };
  }

  /** Glides a page to a scroll position. A touch or a wheel stops it. Reduce Motion goes there at once. */
  function glideTo(scroll, top) {
    if (reducesMotion()) {
      scroll.scrollTop = top;
      return;
    }
    const from = scroll.scrollTop;
    const { duration } = motion("glide");
    const { at } = spring(from, top);
    const stopper = new AbortController();
    for (const type of ["pointerdown", "wheel"])
      scroll.addEventListener(type, () => stopper.abort(), { passive: true, signal: stopper.signal });
    let start = null;
    const step = (now) => {
      if (stopper.signal.aborted) return;
      start ??= now;
      const t = now - start;
      scroll.scrollTop = t < duration ? at(t) : top;
      if (t < duration) requestAnimationFrame(step);
      else stopper.abort();
    };
    requestAnimationFrame(step);
  }

  // ---------- A picture, full screen ----------
  // The one picture viewer of the app, for album art and person pictures alike: a system full-screen cover over every
  // tab, the tab bar, the mini player and the timeline, on the page ground. It rises from the bottom edge and goes down
  // again, as any full-screen cover; there is no zoom. The credit is a list of texts and nodes under the picture. The system close button or a swipe down closes it; a swipe moves
  // the picture and its credit with the finger. Playback goes on.
  function viewPicture({ src, label, credit }) {
    // In the player overlay the picture also covers the chrome outside the overlay, so the top page draws it.
    // The page's K is a script constant, so the top page reaches this function through window.viewPicture.
    if (embedded && window.parent !== window && window.parent.viewPicture)
      return window.parent.viewPicture({ src, label, credit });
    const img = el("img", {
      class: "picture-full-image",
      src,
      alt: label,
      crossorigin: "anonymous",
      draggable: "false",
    });
    const body = el(
      "div",
      { class: "picture-full-body" },
      img,
      credit ? el("p", { class: "t-footnote" }, ...credit) : null,
    );
    const shut = el("button", {
      class: "glass picture-full-close",
      "aria-label": "Close",
      html: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M7 7l10 10M17 7 7 17"/></svg>',
      onclick: () => close(),
    });
    const box = el("div", { class: "picture-full", role: "dialog", "aria-label": label, tabindex: "-1" }, body, shut);
    const onKey = (event) => {
      if (event.key === "Escape") close();
    };
    let closing = false;
    // The ground, the picture and the close button leave together.
    function close(speed = 0) {
      if (closing) return;
      closing = true;
      document.removeEventListener("keydown", onKey);
      box.classList.remove("on");
      sink(box, speed, () => box.remove());
    }
    // A swipe down moves the picture with the finger; the ground and the close button stay until the picture leaves.
    // A link in the credit keeps its tap.
    pullDown(box, body, {
      fling: 120,
      leave: close,
      starts: (e) => !closing && !shut.contains(e.target) && !e.target.closest("a"),
    });
    document.addEventListener("keydown", onKey);
    document.body.append(box);
    box.focus({ preventScroll: true });
    box.classList.add("on");
    rise(box);
    return { close };
  }
  window.viewPicture = viewPicture;

  // The cover of an album, full screen, in the picture viewer.
  function viewCover(album) {
    const c = cover(album, 1280);
    return c ? viewPicture({ src: c.url, label: "Cover" }) : null;
  }

  // The average colour of a cover, or null when the image cannot be read.
  function coverColour(album) {
    const c = cover(album, 250);
    if (!c) return Promise.resolve(null);
    const cached = store("colour." + album.id);
    if (cached) return Promise.resolve(cached);
    return new Promise((resolve) => {
      const img = new Image();
      img.crossOrigin = "anonymous";
      img.onload = () => {
        try {
          const canvas = document.createElement("canvas");
          canvas.width = canvas.height = 16;
          const ctx = canvas.getContext("2d");
          ctx.drawImage(img, 0, 0, 16, 16);
          const px = ctx.getImageData(0, 0, 16, 16).data;
          let r = 0,
            g = 0,
            b = 0;
          for (let i = 0; i < px.length; i += 4) {
            r += px[i];
            g += px[i + 1];
            b += px[i + 2];
          }
          const n = px.length / 4,
            rgb = [r / n, g / n, b / n].map(Math.round);
          store("colour." + album.id, rgb);
          resolve(rgb);
        } catch {
          resolve(null);
        }
      };
      img.onerror = () => resolve(null);
      img.src = c.url;
    });
  }

  // The tabs of a person page and a work page. ?tab=<label> opens a tab; update() marks the chosen one.
  function tabParam(tabs) {
    return tabs.find((t) => t.toLowerCase() === (params.get("tab") || "").toLowerCase()) || tabs[0];
  }
  function segmented(tabs, chosen, pick) {
    const seg = el(
      "div",
      { class: "segmented t-subheadline", role: "tablist" },
      ...tabs.map((t) => el("button", { role: "tab", onclick: () => pick(t) }, t)),
    );
    seg.update = () =>
      seg.querySelectorAll("button").forEach((b) => {
        b.classList.toggle("on", b.textContent === chosen());
        b.setAttribute("aria-selected", String(b.textContent === chosen()));
      });
    seg.update();
    return seg;
  }
  // Search and list pages use the same counted, collapsible result section.
  function resultSection(title, n, rows, inset = null, { folded = false, onFold = () => {} } = {}) {
    const list = el("div", { class: "list", hidden: folded, style: inset ? "--sep-inset: " + inset : null }, ...rows);
    const head = el(
      "button",
      {
        class: "section-head t-footnote fold",
        "aria-expanded": String(!folded),
        onclick: async () => {
          const folds = head.getAttribute("aria-expanded") === "true";
          head.setAttribute("aria-expanded", String(!folds));
          onFold(folds);
          list.hidden = false;
          await (folds ? fold([list]) : unfold([list]));
          // A second tap can turn it round on the way.
          list.hidden = head.getAttribute("aria-expanded") === "false";
        },
      },
      el("span", {}, title),
      el("span", { class: "count" }, "(" + n + ")"),
    );
    return el("section", { class: "section" }, head, list);
  }
  // The counts of a sectioned page, in section order, after its total: "24 results: 3 Composers, 12 Works".
  // Each count with its own section is a link that opens the section and glides its heading under the find field.
  function sectionLinks(entries, scroll) {
    const open = (section) => (event) => {
      event.preventDefault();
      const head = section.querySelector(".fold");
      if (head?.getAttribute("aria-expanded") === "false") head.click();
      const top = section.getBoundingClientRect().top - scroll.getBoundingClientRect().top;
      glideTo(scroll, scroll.scrollTop + top - parseFloat(getComputedStyle(scroll).paddingTop));
    };
    return entries.flatMap(({ label, section }, i) => [
      i ? ", " : ": ",
      section ? el("a", { href: "#", class: "link", onclick: open(section) }, label) : label,
    ]);
  }

  // ---------- Names ----------
  // A surname comes from the artist's sort name; without a sort name, the full name shows.
  function surname(name) {
    const artist = [...M.artists.values()].find((a) => a.name === name);
    const sort = artist?.sortName;
    if (sort?.includes(",")) {
      const head = sort.split(",")[0].trim().toLowerCase();
      const words = name.split(/\s+/);
      const hit = words.findIndex((w) => w.toLowerCase() === head.split(/\s+/)[0]);
      return hit >= 0 ? words.slice(hit).join(" ") : name;
    }
    return name;
  }

  function peopleLine(item, s) {
    const composer = s.displayComposer;
    const conductor = (s.contributors || []).find((c) => c.role === "conductor");
    const lead = conductor || (s.contributors || []).find((c) => c.role === "performer");
    const names = [composer && surname(composer), lead && surname(lead.artist.name)].filter(Boolean);
    return names.length ? joinNames(names) : item.album.displayArtist;
  }

  // ---------- Specimen look ----------
  function applyLook() {
    const root = document.documentElement;
    // Only the switch sets the room, so each prototype is judged in the room that Flo picks.
    root.dataset.theme = setting("theme", "light") === "dark" ? "dark" : "light";
    // Claret is the default accent: tokens.css writes it without an attribute.
    const accent = setting("accent", "claret");
    if (accent === "claret") delete root.dataset.accent;
    else root.dataset.accent = accent;
    root.dataset.contrast = setting("contrast", "normal") === "high" ? "high" : "normal";
    root.dataset.typeSize = setting("size", "large");
    document.querySelectorAll(".status-line").forEach(capStatus);
    root.dataset.side = setting("side", "right");
  }

  // A prototype under review is one URL parameter, named as in the prototype registry. Its value marks the root as
  // data-<name>, so one file can serve several options. A page prototype loads only on its pages.
  async function loadPrototypes() {
    let prototypes = {};
    try {
      prototypes = await (await fetch("variants/prototypes.json", { cache: "no-store" })).json();
    } catch {
      /* none under review */
    }
    const here = document.documentElement.dataset.page;
    for (const [name, p] of Object.entries(prototypes)) {
      CARRIED.push(name);
      const value = params.get(name);
      if (!value || (p.pages && !p.pages.includes(here))) continue;
      document.documentElement.setAttribute("data-" + name, value);
      if (p.css) document.head.append(el("link", { rel: "stylesheet", href: "variants/" + p.css + "?v=" + STAMP }));
      if (p.js) await script("variants/" + p.js);
    }
    return prototypes;
  }
  const script = (src) =>
    new Promise((ok) => document.head.append(el("script", { src: src + "?v=" + STAMP, onload: ok, onerror: ok })));

  async function loadDrawnViews() {
    // The decided mini player loads before any prototype, so a prototype can still replace it through K.setMini.
    document.head.append(el("link", { rel: "stylesheet", href: "pill.css?v=" + STAMP }));
    await script("pill.js");
    // The player overlay opens from the pill's cover; the frame inside it needs none of this.
    if (!embedded) {
      document.head.append(el("link", { rel: "stylesheet", href: "overlay.css?v=" + STAMP }));
      await script("overlay.js");
      await script("way.js");
    }
    // The decided drawn views load on every page: the timeline shape, the player page and the person picture.
    document.head.append(el("link", { rel: "stylesheet", href: "timeline.css?v=" + STAMP }));
    document.head.append(el("link", { rel: "stylesheet", href: "cover.css?v=" + STAMP }));
    document.head.append(el("link", { rel: "stylesheet", href: "picture.css?v=" + STAMP }));
    await script("cover.js");
    await script("picture.js");
    // The tips.
    document.head.append(el("link", { rel: "stylesheet", href: "tips.css?v=" + STAMP }));
    await script("tips.js");
    // The specimen island and its menu.
    document.head.append(el("link", { rel: "stylesheet", href: "island.css?v=" + STAMP }));
    await script("island.js");
  }

  // ---------- App chrome ----------
  const chrome = {};

  function tabbar(tab) {
    const roots = { library: "index.html", chronology: "chronology.html", search: "search.html" };
    const item = (id, name) => {
      const link = el("a", {
        href: href(roots[id], { tab: id }),
        class: tab === id ? "on" : null,
        "aria-label": name,
        "aria-current": tab === id ? "page" : null,
        onclick: (event) => {
          event.preventDefault();
          const leavingPlayer = chrome.overlay?.isOpen();
          if (tab === id && !leavingPlayer && chrome.tabAgain) return chrome.tabAgain();
          const go = () => {
            if (leavingPlayer && tab === id) return;
            const current = new URL(location.href);
            current.searchParams.delete("overlay");
            store("stack." + tab, current.href);
            if (tab === id && !leavingPlayer) K.way.toRoot(href(roots[id]));
            else store("way.kept", id);
            const destination = new URL(
              tab === id && !leavingPlayer
                ? href(roots[id], { tab: id, back: params.get("back") })
                : store("stack." + id) || href(roots[id], { tab: id, back: chrome.title || tab }),
              location.href,
            );
            destination.searchParams.delete("overlay");
            for (const name of CARRIED) {
              if (name === "tab") continue;
              if (params.has(name)) destination.searchParams.set(name, params.get(name));
              else destination.searchParams.delete(name);
            }
            location.href = destination.href;
          };
          if (leavingPlayer) chrome.overlay.close(go);
          else go();
        },
        html: ICON[id] + `<span class="t-caption2">${name}</span>`,
      });
      return link;
    };
    return el(
      "nav",
      { class: "tabbar" },
      el(
        "div",
        { class: "tabs glass" },
        item("library", "Library"),
        item("chronology", "Chronology"),
        item("search", "Search"),
      ),
    );
  }

  function page({
    tab = "library",
    title = "",
    back = null,
    plain = false,
    player = false,
    actions = [],
    tabs = true,
    // What a tap on the tab of this page does. Without it, the tap loads the root page of the tab.
    tabAgain = null,
    grouped = false,
  }) {
    // Settings and its pages keep inset grouped lists; content pages use plain lists.
    document.documentElement.classList.toggle("grouped", grouped);
    const filename = location.pathname.split("/").pop();
    if (!["index.html", "chronology.html", "search.html", ""].includes(filename)) tab = params.get("tab") || tab;
    params.set("tab", tab);
    const app = el("div", { class: "app" + (plain ? " plain" : "") });
    const backLabel = embedded ? null : params.get("back") || back?.label;
    // The accessibility label keeps the destination name.
    const nav = el(
      "header",
      { class: "nav" },
      backLabel
        ? el("button", {
            class: "back",
            onclick: () => {
              // A step of Onboarding goes back to the step before it, also when a link opened it.
              if (!back?.fixed && tabs && K.way.back()) return;
              if (!back?.fixed && history.length > 1 && document.referrer) history.back();
              else {
                const before = href(back ? back.href : "index.html");
                if (tabs && tab === "library") K.way.toRoot(before);
                else store("way.kept", "library");
                location.href = before;
              }
            },
            "aria-label": backLabel,
            html: ICON.back,
          })
        : el("span"),
      el(
        "div",
        { class: "actions" },
        ...actions.map((a) => el("button", { class: "t-body", onclick: a.onClick }, a.label)),
      ),
    );
    if (filename === "index.html" || filename === "") {
      nav.querySelector(".actions").append(
        el("a", {
          class: "settings-link",
          href: href("settings.html", { tab: "library", back: "Library" }),
          "aria-label": "Settings",
          html: ICON.settings,
        }),
      );
    }
    const scroll = el("main", { class: "scroll" });
    scroll.addEventListener("scroll", () => nav.classList.toggle("scrolled", scroll.scrollTop > 8), { passive: true });
    indicator(scroll);
    app.append(nav, scroll);
    document.body.append(app);
    chrome.player = player;
    chrome.app = app;
    chrome.title = title;
    chrome.tabAgain = tabAgain;
    if (embedded) {
      // The tab under the overlay draws the timeline, the tab bar and the pill; the page keeps clear of them.
      chrome.player = true;
      document.documentElement.classList.add("has-timeline");
      scroll.style.setProperty("--bottom-space", "150px");
      return { app, nav, scroll };
    }
    if (tabs) {
      chrome.tabbar = tabbar(tab);
      document.body.append(chrome.tabbar);
      K.way.mount(nav, tab);
    }
    buildPlayingChrome();
    return { app, nav, scroll };
  }

  // Drawn by hand so it can keep clear of the timeline; it shows while the page moves, as on iOS.
  function indicator(scroll) {
    const bar = el("div", { class: "scroll-indicator" });
    document.body.append(bar);
    let hide = 0;
    const draw = () => {
      const r = scroll.getBoundingClientRect();
      const top = r.top + (parseFloat(getComputedStyle(scroll).paddingTop) || 0) - 40;
      const view = r.bottom - top - 8;
      if (scroll.scrollHeight <= scroll.clientHeight + 1) return;
      const h = Math.max(36, view * (scroll.clientHeight / scroll.scrollHeight));
      const y = top + (view - h) * (scroll.scrollTop / (scroll.scrollHeight - scroll.clientHeight));
      bar.style.top = y + "px";
      bar.style.height = h + "px";
      bar.classList.add("on");
      clearTimeout(hide);
      hide = setTimeout(() => bar.classList.remove("on"), 700);
    };
    scroll.addEventListener("scroll", draw, { passive: true });
  }

  // A page can open with nothing playing; the first item that starts then draws the timeline and the mini player.
  function buildPlayingChrome() {
    addEventListener("resize", layoutChrome);
    onPlay(updatePlayingChrome);
    if (!current()) return;
    drawPlayingChrome();
    requestAnimationFrame(() => {
      layoutChrome();
      updatePlayingChrome();
    });
  }

  function drawPlayingChrome() {
    const tl = el("div", { class: "timeline", role: "slider", "aria-label": "Timeline" }, el("div", { class: "bar" }));
    document.documentElement.classList.add("has-timeline");
    const label = el("div", { class: "scrub-label t-body" });
    document.body.append(tl, label);
    chrome.timeline = tl;
    chrome.scrubLabel = label;
    MINI.build();
    timelineGestures(tl);
  }

  // The complete pill stays in place above the player overlay.
  function setPlayerOpen(open) {
    chrome.player = open;
    layoutChrome();
    updatePlayingChrome();
  }

  function layoutChrome() {
    const tabTop = chrome.tabbar ? chrome.tabbar.getBoundingClientRect().top : innerHeight - 8;
    const gap = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--space-s")) || 8;
    const room = MINI.place(tabTop - gap, gap);
    if (chrome.timeline)
      chrome.timeline.style.height =
        Math.max(40, room.timelineBottom - chrome.timeline.getBoundingClientRect().top) + "px";
    if (chrome.app)
      chrome.app
        .querySelector(".scroll")
        .style.setProperty("--bottom-space", innerHeight - tabTop + room.reserve + 32 + "px");
    drawTimeline();
  }

  let shownItem = null;
  function updatePlayingChrome() {
    const next = current()?.id;
    if (shownItem && next && next !== shownItem) {
      // The timeline of the next item takes the place of the last one.
      drawTimeline();
      chrome.timeline?.querySelector(".bar").animate({ opacity: [0, 1] }, motion("inPlace"));
    } else drawTimelineProgress();
    shownItem = next;
    if (!current()) {
      // When nothing plays, the mini player and the timeline go. The open player closes first.
      if (!chrome.player) {
        MINI.remove();
        chrome.timeline?.remove();
        chrome.scrubLabel?.remove();
        chrome.timeline = null;
        document.documentElement.classList.remove("has-timeline");
      }
      return;
    }
    if (!chrome.timeline) {
      drawPlayingChrome();
      layoutChrome();
    }
    MINI.update();
  }

  // ---------- Mini player ----------
  // The mini player. A mini player prototype replaces any of these steps through K.setMini.
  let lastMini = "";
  const cardMini = {
    build() {
      if (chrome.player || chrome.mini) return;
      const mini = el(
        "a",
        { class: "mini glass", href: href("player.html", { back: chrome.title || null }) },
        el("span", { class: "mini-cover" }),
        el(
          "div",
          { class: "lines" },
          el("div", { class: "marquee t-subheadline" }, el("span")),
          el("div", { class: "t-footnote secondary w" }),
          el("div", { class: "t-footnote secondary p" }),
        ),
      );
      document.body.append(mini);
      chrome.mini = mini;
      lastMini = "";
    },
    remove() {
      if (chrome.mini) {
        chrome.mini.remove();
        chrome.mini = null;
      }
    },
    // Gets the bottom edge free above the tab bar; returns where the timeline ends and the room the content keeps free.
    place(bottom, gap) {
      if (!chrome.mini) return { timelineBottom: bottom, reserve: 0 };
      chrome.mini.style.bottom = innerHeight - bottom + "px";
      return { timelineBottom: bottom, reserve: chrome.mini.offsetHeight + gap };
    },
    update() {
      if (!chrome.mini) return;
      const item = current(),
        s = song();
      const key = item.id + "|" + P.index;
      if (key === lastMini) return;
      lastMini = key;
      chrome.mini.querySelector(".mini-cover").replaceChildren(coverImage(item.album));
      const work = s.works?.[0] ? s.works[0].name : item.title;
      const m = chrome.mini.querySelector(".marquee");
      const text = movementLine(s, item);
      m.firstChild.textContent = text;
      m.classList.remove("run");
      requestAnimationFrame(() => {
        if (m.scrollWidth > m.clientWidth + 1) {
          m.firstChild.textContent = text;
          m.append(m.firstChild.cloneNode(true));
          m.classList.add("run");
          m.style.setProperty("--marquee-time", Math.max(8, text.length / 4) + "s");
        }
        while (m.children.length > 2) m.lastChild.remove();
      });
      chrome.mini.querySelector(".w").textContent = work;
      chrome.mini.querySelector(".p").textContent = peopleLine(item, s);
    },
    // The Search page's bottom row: what goes before the field and after the Filters button.
    searchItems() {
      const cur = current();
      const pill = cur
        ? el(
            "a",
            {
              class: "roundglass glass pill fold",
              href: href("player.html", { back: "Search" }),
              "aria-label": "Now playing",
            },
            coverImage(cur.album),
          )
        : null;
      return { lead: [], trail: [pill], hideCard: true };
    },
  };
  let MINI = cardMini;
  function setMini(provider) {
    MINI = { ...cardMini, ...provider };
  }

  // A timeline look sets the gap between two segments through K.setTimeline.
  // The gap is space-xxs between every segment.
  let TL = { gap: () => 2 };
  function setTimeline(provider) {
    TL = { ...TL, ...provider };
  }
  const workOf = (s) => (s.works?.[0] ? s.works[0].name : "");

  function segments() {
    const item = current(),
      n = item.songs.length;
    const H = chrome.timeline.clientHeight;
    const total = item.songs.reduce((t, s) => t + s.duration, 0);
    const gaps = item.songs.map((s, i) => (i ? TL.gap(n, workOf(s) === workOf(item.songs[i - 1])) : 0));
    const usable = H - gaps.reduce((a, b) => a + b, 0);
    let y = 0;
    return item.songs.map((s, i) => {
      y += gaps[i];
      const h = Math.max(1, (s.duration / total) * usable);
      const seg = {
        y,
        h,
        s,
        first: i === 0,
        workStart: i === 0 || workOf(s) !== workOf(item.songs[i - 1]),
        workEnd: i === n - 1 || workOf(s) !== workOf(item.songs[i + 1]),
      };
      y += h;
      return seg;
    });
  }

  function drawTimeline() {
    if (!chrome.timeline || !current()) return;
    const bar = chrome.timeline.querySelector(".bar");
    bar.replaceChildren(
      ...segments().map((g) => {
        const cls = ["seg", g.first && "first", g.workStart && "work-start", g.workEnd && "work-end"]
          .filter(Boolean)
          .join(" ");
        const seg = el("div", { class: cls }, el("div", { class: "done" }));
        seg.style.top = g.y + "px";
        seg.style.height = g.h + "px";
        return seg;
      }),
    );
    drawTimelineProgress();
  }

  function drawTimelineProgress() {
    if (!chrome.timeline || !current()) return;
    const segs = chrome.timeline.querySelectorAll(".seg .done");
    if (segs.length !== current().songs.length) return drawTimeline();
    segs.forEach((d, i) => {
      const f = i < P.index ? 1 : i > P.index ? 0 : P.pos / current().songs[i].duration;
      d.style.height = f * 100 + "%";
    });
  }

  // How far a finger moves down or up before the touch scrubs, in points. A shorter brush of the edge stays a tap.
  const SCRUB_START = 24;

  function timelineGestures(tl) {
    let start = null;
    const at = (clientY) => {
      const y = clientY - tl.getBoundingClientRect().top;
      const segs = segments();
      let i = segs.findIndex((g) => y < g.y + g.h);
      if (i < 0) i = segs.length - 1;
      const g = segs[i];
      return { index: i, pos: Math.min(1, Math.max(0, (y - g.y) / g.h)) * g.s.duration };
    };
    const show = (y, t) => {
      const s = current().songs[t.index];
      // Two lines keep the movement above its elapsed time and total duration.
      chrome.scrubLabel.replaceChildren(
        el("span", {}, movementLine(s, current())),
        el("span", { class: "at nums" }, `${time(t.pos)} / ${time(s.duration)}`),
      );
      // The label follows the finger but stays whole on screen: from the top of the timeline down to the tab bar.
      const half = chrome.scrubLabel.offsetHeight / 2,
        top = Math.max(8, chrome.timeline.getBoundingClientRect().top);
      const floor = (chrome.tabbar ? chrome.tabbar.getBoundingClientRect().top : innerHeight) - 8;
      chrome.scrubLabel.style.top = Math.min(Math.max(y, top + half), floor - half) + "px";
      chrome.scrubLabel.classList.add("on");
    };
    tl.addEventListener("pointerdown", (e) => {
      e.preventDefault();
      start = { x: e.clientX, y: e.clientY, scrub: false };
      tl.setPointerCapture(e.pointerId);
    });
    tl.addEventListener("pointermove", (e) => {
      if (!start) return;
      if (
        !start.scrub &&
        Math.abs(e.clientY - start.y) > SCRUB_START &&
        Math.abs(e.clientY - start.y) > Math.abs(e.clientX - start.x)
      )
        start.scrub = true;
      // P.scrubbing tells the player page to hold its rows still until the finger lifts.
      if (start.scrub) {
        const t = at(e.clientY);
        show(e.clientY, t);
        P.scrubbing = true;
        seek(t.index, t.pos);
      }
    });
    const end = (e) => {
      if (!start) return;
      const sideways = Math.abs(e.clientX - start.x) > 12;
      if (!start.scrub && !sideways && e.type === "pointerup") seek(at(e.clientY).index, 0);
      chrome.scrubLabel.classList.remove("on");
      start = null;
      if (P.scrubbing) {
        P.scrubbing = false;
        emit();
      }
    };
    tl.addEventListener("pointerup", end);
    tl.addEventListener("pointercancel", end);
  }

  // ---------- Sheet ----------
  function sheet(title, body) {
    const scrim = el("div", { class: "scrim" });
    const done = el("button", { class: "t-body tint", onclick: () => close() }, "Done");
    const box = el(
      "div",
      { class: "sheet", role: "dialog", "aria-label": title },
      el("div", { class: "grabber" }),
      el("div", { class: "sheet-head" }, el("h2", { class: "t-headline" }, title), done),
      el("div", { class: "sheet-body" }, body),
    );
    const close = () => {
      scrim.classList.remove("on");
      box.classList.remove("on");
      setTimeout(() => {
        scrim.remove();
        box.remove();
      }, motion("rise").duration);
    };
    scrim.addEventListener("click", close);
    document.body.append(scrim, box);
    requestAnimationFrame(() => {
      scrim.classList.add("on");
      box.classList.add("on");
    });
    return close;
  }

  // Invented role tags, added before the model is built so that every page sees the same tags.
  function addContributors(data, extra = []) {
    for (const c of extra) {
      const song = data.albums.find((a) => a.id === c.album)?.song.find((s) => s.id === c.song);
      if (!song) continue;
      const tag = { role: c.role, ...(c.subRole ? { subRole: c.subRole } : {}), artist: { id: c.id, name: c.name } };
      song.contributors = [...(song.contributors || []), tag];
    }
  }

  async function start(render) {
    applyLook();
    await loadDrawnViews();
    const prototypes = await loadPrototypes();
    const [data, chronology, people, library, works] = await Promise.all(
      ["specimen", "chronology", "people", "library", "works"].map((n) =>
        fetch(`data/${n}.json`).then((r) => r.json()),
      ),
    );
    addContributors(data, library.contributors);
    build(data, chronology);
    M.people = people.people;
    M.about = works.works;
    M.matches = library.matches || {};
    startPlayback();
    if (embedded) document.head.append(el("base", { target: "_top" }));
    else K.island.mount(prototypes);
    render();
    chrome.overlay?.init();
  }

  // The controls of an inset grouped page, drawn as SwiftUI draws them in a Form: a menu picker with
  // the value in the accent, a switch, a stepper, a link row and a destructive button.
  const form = {
    group: (head, rows, foot) =>
      el(
        "section",
        { class: "section" },
        head ? el("div", { class: "section-head t-footnote" }, head) : null,
        el("div", { class: "list" }, ...rows),
        foot ? el("p", { class: "section-foot t-footnote" }, foot) : null,
      ),
    value: (label, value) =>
      el("div", { class: "row" }, el("span", { class: "main" }, label), el("span", { class: "trail" }, value)),
    link: (label, target, value, back = "Settings") =>
      el(
        "a",
        { class: "row", href: target ? href(target, { back }) : "#" },
        el("span", { class: "main" }, label),
        el("span", { class: "trail" }, value ? el("span", {}, value) : null, el("span", { html: ICON.chevron })),
      ),
    toggle: (label, on, onchange) =>
      el(
        "label",
        { class: "row" },
        el("span", { class: "main" }, label),
        el("input", { class: "switch", type: "checkbox", role: "switch", checked: on, onchange }),
      ),
    // A tap opens the menu under the value; the current choice carries a check.
    menu: (label, options, current, pick) => {
      const shown = el("span", {}, options[current] ?? "");
      const row = el(
        "button",
        { class: "row menu-row", type: "button", "aria-haspopup": "menu", "aria-label": label },
        el("span", { class: "main" }, label),
        el("span", { class: "trail menu-value" }, shown, el("span", { html: ICON.updown })),
      );
      row.addEventListener("click", () => {
        if (row.closest(".section").querySelector(".menu-pop")) return;
        const close = () => {
          pop.remove();
          document.removeEventListener("pointerdown", outside, true);
        };
        const outside = (event) => {
          if (!pop.contains(event.target)) close();
        };
        const pop = el(
          "div",
          { class: "menu-pop", role: "menu" },
          ...Object.entries(options).map(([value, title]) =>
            el(
              "button",
              {
                class: "menu-item",
                type: "button",
                role: "menuitemradio",
                "aria-checked": String(value === current),
                onclick: () => {
                  current = value;
                  shown.textContent = title;
                  close();
                  pick?.(value);
                },
              },
              el("span", { class: "menu-mark", html: value === current ? ICON.check : "" }),
              title,
            ),
          ),
        );
        // The list clips its rows, so the menu hangs from the section.
        const section = row.closest(".section");
        section.append(pop);
        pop.style.top = `${row.getBoundingClientRect().bottom - section.getBoundingClientRect().top}px`;
        document.addEventListener("pointerdown", outside, true);
      });
      return row;
    },
    stepper: (label, value) =>
      el(
        "div",
        { class: "row" },
        el("span", { class: "main" }, label),
        el("span", { class: "trail" }, value),
        el(
          "span",
          { class: "stepper" },
          el("button", { type: "button", "aria-label": "Decrement" }, "−"),
          el("button", { type: "button", "aria-label": "Increment" }, "+"),
        ),
      ),
    button: (label, { destructive = false, disabled = false } = {}) =>
      el("button", { class: "row form-button" + (destructive ? " destructive" : ""), type: "button", disabled }, label),
  };

  // The buttons of a step, such as those of Onboarding. `main` is the way forward: the big accent button. `other` is
  // the other choice of the step: the same button on the quiet fill. Each is { label, onclick }. No step has a third
  // style. `foot` is one centred footnote. Returns the box and its buttons.
  function stepActions({ main = null, other = null, foot = null }) {
    const button = (action, filled) =>
      action &&
      el(
        "button",
        { class: `capsule t-headline${filled ? " filled" : ""}`, type: "button", onclick: action.onclick },
        action.label,
      );
    const buttons = { main: button(main, true), other: button(other, false) };
    const box = el(
      "div",
      { class: "step-actions" },
      buttons.main,
      buttons.other,
      foot ? el("p", { class: "section-foot t-footnote" }, foot) : null,
    );
    return { box, ...buttons };
  }

  // The Undo banner and the Library's unopened links use one toast. It fades in; leaveInPlace() fades it out.
  function toast(message, action) {
    return el(
      "div",
      { class: "toast" },
      el(
        "div",
        { class: "box t-subheadline", role: "status" },
        el("span", { class: "message" }, message),
        action ? el("button", { class: "action", onclick: action.onclick }, action.label) : null,
      ),
    );
  }

  function leaveInPlace(node) {
    node.animate({ opacity: 0 }, { ...motion("inPlace"), fill: "forwards" }).onfinish = () => node.remove();
  }

  return {
    motion,
    reducesMotion,
    spring,
    rise,
    sink,
    pullDown,
    unfold,
    fold,
    setRows,
    glideTo,
    leaveInPlace,
    start,
    applyLook,
    SIZES,
    QUEUES,
    slowStart,
    toast,
    page,
    form,
    stepActions,
    el,
    ICON,
    href,
    params,
    store,
    fermata,
    time,
    sheet,
    cover,
    coverImage,
    coverColour,
    viewCover,
    viewPicture,
    surname,
    resultSection,
    segmented,
    tabParam,
    sectionLinks,
    M,
    P,
    current,
    song,
    seek,
    playItem,
    togglePause,
    onPlay,
    resolveItem,
    movementTitle,
    movementNumbers,
    numbered,
    isFavourite,
    toggleFavourite,
    onFavourites,
    orderedRecordings,
    recordingLists,
    recordingReason,
    referenceRecording,
    offline,
    stayOffline,
    onIPhone,
    dims,
    dim,
    swipe,
    SWIPE_EDGES,
    recordingsOf,
    OFFLINE_LINE,
    offlineSwitch,
    offlineWords,
    offlinePill,
    offlineHint,
    statusPill,
    spinner,
    OFFLINE_STOP,
    songOn,
    completeness,
    partOf,
    layoutChrome,
    emit,
    setPlayerOpen,
    embedded,
    performersOf,
    ROMAN,
    titled,
    personHref,
    setMini,
    cardMini,
    setTimeline,
    chrome,
    peopleLine,
    count,
    duration,
    joinNames,
    roleBlock,
    NB,
    searchItems: () => MINI.searchItems(),
  };
})();
