// The Classical Filter page body, which Onboarding and Settings share. It is the chip paragraph and the picker of
// Search, with the terms of the classical filter.
// ClassicalFilter.mount(scroll, { onboarding, state, onContinue }) draws it into a page and keeps the filter for the
// browser session. A ?state= view draws its own filter and keeps nothing.
window.ClassicalFilter = (() => {
  const { el, M } = K;
  const { fold, label, kindOf } = Filters;

  // Specimen only: invented albums of other genres, so the filter has music to keep out. The specimen library itself
  // is classical. Klassik is the German genre name; Classical Crossover holds the word Classical.
  const OTHER = [
    { genre: "Rock", albums: 71, tracks: 11 },
    { genre: "Jazz", albums: 46, tracks: 8 },
    { genre: "Pop", albums: 38, tracks: 12 },
    { genre: "Soundtrack", albums: 17, tracks: 18, composer: true },
    { genre: "Klassik", albums: 9, tracks: 6, composer: true, work: true },
    { genre: "Classical Crossover", albums: 6, tracks: 12, composer: true },
    { genre: "Audiobook", albums: 4, tracks: 20 },
  ];
  const KINDS = { genre: "Genres", tag: "Tags" };
  const TAGS = ["tag:has a work", "tag:has a movement", "tag:has a composer"];
  const DEFAULT = [["contains:Classical", "contains:Klassik"], ["tag:has a work"]];
  // Review states. Each draws its filter and keeps nothing.
  const STATES = {
    // A library without WORK tags: has a work keeps few albums, and the page says why at the condition.
    nowork: { conds: DEFAULT },
    // Nothing passes, so Continue is off.
    zero: { conds: [["genre:Jazz"], ["tag:has a work"]] },
    // No condition is left, so nothing passes and Continue is off. The line asks for a condition.
    empty: { conds: [] },
    // Typed text offers contains first, then does not contain, then the genres that hold it.
    typing: { conds: DEFAULT, narrow: "orch" },
    // A free does not contain keeps out the crossover albums that contains Classical lets in.
    lacks: { conds: [["contains:Classical", "contains:Klassik"], ["lacks:Crossover"]] },
  };
  const STORE = "filter.conds";

  // Each track carries its genres, whether it has a work, a movement and a composer, and its album.
  // The specimen counts a track of a work with several tracks on its album as a movement; the app reads the movement
  // tags.
  function tracks(noWork) {
    const out = [];
    const albums = [...M.albums.values()];
    // Specimen only: in the no-work state, five albums keep their WORK tags.
    const keep = new Set(albums.slice(0, 5).map((a) => a.id));
    for (const a of albums) {
      const perWork = new Map();
      for (const s of a.song) {
        const w = s.works?.[0]?.name;
        if (w) perWork.set(w, (perWork.get(w) || 0) + 1);
      }
      for (const s of a.song) {
        const w = noWork && !keep.has(a.id) ? null : s.works?.[0]?.name || null;
        const composer = (s.contributors || []).find((c) => c.role === "composer")?.artist.name || null;
        out.push({
          album: a.id,
          genres: (s.genres || []).map((g) => g.name),
          work: w ? `${composer}|${w}` : null,
          movement: Boolean(w && perWork.get(w) > 1),
          composer,
        });
      }
    }
    OTHER.forEach((o, gi) => {
      for (let i = 0; i < o.albums; i++)
        for (let j = 0; j < o.tracks; j++)
          out.push({
            album: `other-${gi}-${i}`,
            genres: [o.genre],
            work: o.work && !noWork ? `other-${gi}-${i}|${j % 3}` : null,
            movement: Boolean(o.work && !noWork),
            composer: o.composer ? `Composer ${gi}-${i % 7}` : null,
          });
    });
    return out;
  }

  // Text ignores case and diacritics.
  const has = (x, t) => {
    const k = kindOf(t);
    const v = fold(label(t));
    if (k === "genre") return x.genres.some((g) => fold(g) === v);
    if (k === "contains") return x.genres.some((g) => fold(g).includes(v));
    if (k === "lacks") return !x.genres.some((g) => fold(g).includes(v));
    if (t === "tag:has a work") return Boolean(x.work);
    if (t === "tag:has a movement") return x.movement;
    if (t === "tag:has a composer") return Boolean(x.composer);
    return false;
  };
  const name = (t) =>
    ({ contains: `contains ${label(t)}`, lacks: `does not contain ${label(t)}` })[kindOf(t)] || label(t);

  function mount(scroll, { onboarding = false, onContinue = null } = {}) {
    const state = STATES[K.params.get("state")] ? K.params.get("state") : null;
    K.states([
      {
        label: "Review state",
        param: "state",
        options: {
          "": "Kept filter",
          nowork: "Few work tags",
          zero: "Zero albums",
          empty: "No condition",
          typing: "Typed text",
          lacks: "Does not contain",
        },
      },
    ]);
    const items = tracks(state === "nowork");
    const byAlbum = new Map();
    for (const x of items) (byAlbum.get(x.album) || byAlbum.set(x.album, []).get(x.album)).push(x);
    const allAlbums = byAlbum.size;
    const meets = (x, list) => list.every((c) => c.some((t) => has(x, t)));
    // An album counts when more than half of its tracks match; then all its tracks count. No condition matches nothing.
    const passing = (list) =>
      list.length ? [...byAlbum.values()].filter((ts) => ts.filter((x) => meets(x, list)).length * 2 > ts.length) : [];
    const count = (list) => passing(list).length;

    const allTerms = new Map();
    for (const x of items)
      for (const g of new Set(x.genres)) allTerms.set(`genre:${g}`, (allTerms.get(`genre:${g}`) || 0) + 1);
    for (const t of TAGS) allTerms.set(t, items.filter((x) => has(x, t)).length);
    const typed = (q, kind) => (kind === "genre" ? [`contains:${q}`, `lacks:${q}`] : []);

    const saved = state ? null : K.store(STORE);
    const start = (STATES[state]?.conds || saved || DEFAULT).map((c) => [...c]);
    const number = (n) => n.toLocaleString("en");
    const upTo = (i) => fx.conds.slice(0, i + 1);
    // Each or term in the paragraph shows the albums that it adds. The totals at the top hold what remains.
    const added = (i, j) => {
      if (!j) return null;
      const before = fx.conds.slice(0, i);
      const without = fx.conds[i].filter((_, k) => k !== j);
      return `+${number(count([...before, fx.conds[i]]) - count([...before, without]))}`;
    };
    const fx = Filters.make({
      conds: start,
      kind: "genre",
      count,
      terms: { recs: items, allTerms },
      kinds: KINDS,
      has,
      name,
      typed,
      added,
      switches: [],
      narrow: STATES[state]?.narrow || "",
      formatNumber: number,
      onChange: () => {
        if (!state) K.store(STORE, fx.conds);
        draw();
      },
    });

    // The totals at the top change with every term. VoiceOver reads the new totals.
    const totals = el("p", { class: "cf-totals t-title3", "aria-live": "polite" });
    const server = el("p", { class: "cf-server t-footnote secondary" });
    // A condition that keeps less than half of what the conditions before it leave names its loss.
    const loss = el("div", { class: "cf-loss" });
    // Onboarding: Continue stands between the chips and the picker, so the genre list never pushes it down. The line
    // under it says why it is off.
    const why = el("span", { class: "cf-zero", "aria-live": "polite" });
    const next = onboarding
      ? K.stepActions({ main: { label: "Continue", onclick: () => onContinue?.() }, foot: why })
      : null;
    const restore = K.form.button("Restore Default Filter");
    restore.addEventListener("click", () => {
      fx.conds = DEFAULT.map((c) => [...c]);
      fx.marked = null;
      if (!state) K.store(STORE, fx.conds);
      draw();
    });
    const [condsBox, picker, list] = fx.body();
    const guide = () =>
      el(
        "a",
        {
          class: "link",
          href: "#",
          onclick: (e) => {
            e.preventDefault();
            stub("The tagging guide is drawn with the tips");
          },
        },
        "How to Tag",
      );

    function draw() {
      const kept = passing(fx.conds);
      const composers = new Set(
        kept
          .flat()
          .map((x) => x.composer)
          .filter(Boolean),
      );
      const works = new Set(
        kept
          .flat()
          .map((x) => x.work)
          .filter(Boolean),
      );
      const total = (n, word, end) => [el("span", {}, K.count(n, word).replace("\u00a0", " ") + end), " "];
      totals.replaceChildren(
        ...total(composers.size, "composer", ","),
        ...total(works.size, "work", ","),
        ...total(kept.length, "album", ""),
      );
      server.textContent = `of ${number(allAlbums)} albums on the server`;
      const lost = fx.conds.findIndex((c, i) => {
        const before = i ? count(upTo(i - 1)) : allAlbums;
        return c.includes("tag:has a work") && before > 0 && count(upTo(i)) * 2 < before;
      });
      loss.replaceChildren();
      if (lost >= 0) {
        const before = lost ? count(upTo(lost - 1)) : allAlbums;
        const remove = el(
          "button",
          {
            class: "link",
            onclick: () => {
              fx.conds[lost] = fx.conds[lost].filter((t) => t !== "tag:has a work");
              if (!fx.conds[lost].length) fx.conds.splice(lost, 1);
              fx.marked = null;
              if (!state) K.store(STORE, fx.conds);
              draw();
            },
          },
          "Remove has a work",
        );
        loss.append(
          el(
            "p",
            { class: "t-footnote" },
            `Has a work keeps ${number(count(upTo(lost)))} of ${K.count(before, "album")}. Klassik finds works ` +
              "through the WORK tag of your files. ",
            remove,
            " or read ",
            guide(),
            ".",
          ),
        );
      }
      if (next) next.main.disabled = kept.length === 0;
      if (kept.length) why.textContent = "";
      else
        why.textContent = fx.conds.length
          ? "No album passes the filter. Remove a condition to continue."
          : "The filter has no condition, so no album passes. Add a condition to continue.";
      restore.disabled = JSON.stringify(fx.conds) === JSON.stringify(DEFAULT);
      fx.draw();
    }

    scroll.append(
      el(
        "div",
        { class: "page-head" },
        el("h1", { class: "t-largeTitle" }, "Classical Filter"),
        onboarding
          ? el(
              "p",
              { class: "t-subheadline secondary meta" },
              "Choose the music that Klassik shows. You can change it later in Settings.",
            )
          : null,
      ),
      el("div", { class: "cf-head" }, totals, server),
      el("div", { class: "cf-body" }, condsBox, loss),
      ...(next ? [next.box] : []),
      // The scope strip and the find field are rows of the page: they scroll with the term list.
      el("div", { class: "cf-body" }, picker, list),
      el(
        "p",
        { class: "section-foot t-footnote cf-foot" },
        "Terms in one condition join with or; conditions join with and. An album counts when more than half of its " +
          "tracks match; then all of its tracks count. Klassik keeps the filter on this iPhone, for this server and " +
          "user.",
      ),
      ...(onboarding ? [] : [el("section", { class: "section" }, el("div", { class: "list" }, restore))]),
    );
    draw();
    return fx;
  }

  const stub = (text) => {
    document.querySelector(".toast")?.remove();
    const t = K.toast(text);
    document.body.append(t);
    setTimeout(() => K.leaveInPlace(t), 1600);
  };

  return { mount, DEFAULT, STATES };
})();
