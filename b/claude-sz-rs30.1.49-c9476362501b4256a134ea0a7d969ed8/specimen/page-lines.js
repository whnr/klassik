// The rich page lines that list pages and Search share. One item draws one line, so a person, an album or a
// recording reads the same on every page. The page gives its words: `text` for its language, `plural` for counts.
(() => {
  const { el, ICON, M } = K;
  const ENGLISH = { text: (value) => value, locale: "en", plural: (n, word) => K.count(n, word) };

  function lifeYears({ born, died } = {}, text = ENGLISH.text) {
    return born ? (died ? `${born}–${died}` : `${text("born")}${K.NB}${born}`) : null;
  }
  // The roles that the tags give this name, the role of most recordings first. Composer is a role too.
  // Every recording that tags the name counts: a person may compose on recordings they do not perform on.
  // A performer role reads as tagged; the app words the other roles, such as Composer and Conductor.
  function taggedRoles(name, { text, locale }) {
    const roles = new Map();
    for (const r of M.recordings.values())
      for (const song of r.songs)
        for (const c of song.contributors || []) {
          if (c.artist.name !== name) continue;
          const label =
            c.role === "performer" ? c.subRole : text(c.role[0].toLocaleUpperCase(locale) + c.role.slice(1));
          if (!label) continue;
          const key = label.toLocaleLowerCase(locale);
          if (!roles.has(key)) roles.set(key, { label, on: new Set() });
          roles.get(key).on.add(r);
        }
    return [...roles.values()].sort((a, b) => b.on.size - a.on.size).map((role) => role.label);
  }
  // A person reads life years, then roles for a performer, then the count of the page's unit. An album reads lead
  // performer and year. A recording reads composer and lead performer. A work reads composer and recordings.
  // `count` replaces the count of a line, such as Search's "3 of 12 recordings match". A missing fact leaves no gap.
  function facts(x, words, count) {
    switch (x.type) {
      case "composer":
      case "performer":
        return [
          lifeYears(M.people[x.name], words.text),
          ...(x.type === "performer" ? taggedRoles(x.name, words) : []),
          count ?? words.plural(x.n, x.unit),
        ];
      case "album":
        return [x.fact, x.album.year];
      case "recording":
        return [x.rec.composer, x.rec.composer === x.fact ? null : x.fact];
      default:
        return [x.fact, count ?? words.plural(x.recs.length, "recording")];
    }
  }
  // The text that a list page's find field matches in a rich line or a cover cell: the name or title and its facts.
  // The count of the line does not match, so "works" does not find every composer. Search matches more.
  const findText = (x, words) => [x.name, ...facts(x, { ...ENGLISH, ...words }, "")].filter(Boolean).join(" ");
  // A word joiner glues the favourite mark to the last word, yet a title word wider than its column still breaks.
  // A name keeps its last word whole with the mark.
  const marked = (x) =>
    !x.fav
      ? x.name
      : x.type === "composer" || x.type === "performer"
        ? K.titled(x.name, K.fermata(true, true))
        : [x.name + "⁠", K.fermata(true, true)];
  function picture(x) {
    if (x.type === "work") return null;
    if (x.type === "album" || x.type === "recording") return K.coverImage(x.album, "cover", 250);
    const url = M.people[x.name]?.picture?.url;
    return url
      ? el("img", { class: "face", src: Library.sized(url, 250), alt: "", loading: "lazy" })
      : el("span", { class: "face t-footnote" }, Library.initials(x.name));
  }
  // A rich line: the picture, the name and one line of facts. `note` is a further line that the page adds, such as
  // the track title that found a Search result. The whole line is one VoiceOver element.
  function rich(x, { href = x.href, count = null, note = null, ...given } = {}) {
    const words = { ...ENGLISH, ...given };
    const line = facts(x, words, count).filter(Boolean).join(", ");
    const shown = picture(x);
    const node = el(
      "a",
      {
        class: "row",
        href,
        "aria-label": [x.name, words.text(x.fav ? "Favourite" : "Not a favourite"), line, note]
          .filter(Boolean)
          .join(", "),
      },
      shown ? el("span", { "aria-hidden": "true" }, shown) : null,
      el(
        "div",
        { class: "main", "aria-hidden": "true" },
        el("div", { class: "t-body" }, marked(x)),
        el("div", { class: "t-subheadline secondary" }, line),
        note ? el("div", { class: "t-subheadline secondary" }, note) : null,
      ),
      el("span", { html: ICON.chevron, "aria-hidden": "true" }),
    );
    // ADR 0061: offline, a line with nothing on this iPhone dims; VoiceOver adds why.
    return K.swipe(K.dim(node, x.recs || []), { ...swipes(x), text: words.text });
  }
  // The swipe actions of a line, from the shared swipe mock.
  const swipes = (x) =>
    K.SWIPE_EDGES[
      x.type === "composer" || x.type === "performer"
        ? "person"
        : x.type === "album" || x.type === "recording"
          ? "item"
          : "work"
    ];

  window.PageLines = { lifeYears, taggedRoles, facts, findText, marked, rich, swipes };
})();
