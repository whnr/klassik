// The Tags page of a recording or an album: why its tracks are together, which track is odd, and every raw tag.
// Klassik shows each tag as the server sends it and changes none.
(() => {
  const { el } = K;

  // The rows of one track, in this order. The app shows each tag as the server sends it. An empty tag has no row.
  // A movement is always three rows (name, number, count). An absent one of them is an empty row.
  function tagRows(s) {
    const rows = [];
    const add = (k, v, keepEmpty) => {
      if (v != null && v !== "") rows.push([k, String(v)]);
      else if (keepEmpty) rows.push([k, ""]);
    };
    add("Title", s.title);
    add("Disc", s.discNumber);
    add("Track", s.track);
    add("Album", s.album);
    add("Artist", s.artist);
    add("Year", s.year);
    add("Genre", s.genre);
    for (const g of s.genres || []) add("Genres", g.name);
    add("Composer", s.displayComposer);
    for (const c of s.contributors || []) add([c.role, c.subRole].filter(Boolean).join("/"), c.artist.name);
    for (const w of s.works || []) {
      add("Work", w.name);
      add("MusicBrainz work", w.musicBrainzId);
    }
    for (const g of s.groupings || []) add("Grouping", g);
    for (const m of s.movements || []) {
      add("Movement name", m.name, true);
      add("Movement number", m.number, true);
      add("Movement count", m.count, true);
    }
    add("Suffix", s.suffix);
    add("Track gain (dB)", s.replayGain?.trackGain);
    add("Album gain (dB)", s.replayGain?.albumGain);
    add("Starred", s.starred);
    add("ID", s.id);
    return rows;
  }

  /** The work key as WorkIndex.workKey and WorkIndex.album form it. An album page is one work. Else the key comes
   * from the first track's MusicBrainz work, then from composer and WORK tag. */
  function workKey(item) {
    if (item.kind === "album")
      return {
        key: "album|" + item.album.id,
        why: "A whole album played as one work.",
      };
    return trackKey(item.songs[0], item.album.id);
  }
  // The composer as the app names it: the composer tag, else the composer contributors, else "Unknown Composer".
  function composerName(s) {
    if (s.displayComposer) return s.displayComposer;
    const names = (s.contributors || []).filter((c) => c.role === "composer").map((c) => c.artist.name);
    return names.length ? names.join(", ") : "Unknown Composer";
  }
  function trackKey(s, albumId) {
    const w = s.works?.[0];
    if (w?.musicBrainzId)
      return { key: "mbid:" + w.musicBrainzId, why: "Grouped by the MusicBrainz work ID in the tags." };
    if (w)
      return {
        key: `work:${composerName(s)}|${w.name}`,
        why: "Grouped by composer and the WORK tag. No MusicBrainz work ID is tagged.",
      };
    return {
      key: `album:${composerName(s)}|${albumId}`,
      why: "The tracks have no WORK tag. Klassik shows the album as one work.",
    };
  }

  // ---------- What the tracks share ----------
  // A tag is shared when all tracks have it, or all but a few: at most a quarter of them, and at most three. A track
  // that lacks a shared tag differs, and its row says in which tag. More exceptions than that are no exception: the tag
  // then shows at each track.
  const FEW = 3;
  const same = ([k, v]) => `${k}\n${v}`;

  function compare(item) {
    const tracks = item.songs.map((song) => ({
      song,
      rows: [
        ...(item.kind === "album" ? [["Own work key (derived)", trackKey(song, item.album.id).key]] : []),
        ...tagRows(song),
      ],
    }));
    const seen = new Map();
    for (const { rows } of tracks) for (const key of new Set(rows.map(same))) seen.set(key, (seen.get(key) || 0) + 1);
    const few = Math.min(FEW, Math.floor(tracks.length / 4));
    const discs = new Set(item.songs.map((s) => s.discNumber));
    // The sections name the discs, so the disc is never a difference.
    const isShared = (row) =>
      tracks.length > 1 && seen.get(same(row)) >= tracks.length - few && (row[0] !== "Disc" || discs.size === 1);
    const shared = new Map();
    for (const { rows } of tracks)
      for (const row of rows) if (isShared(row)) shared.set(same(row), { row, count: seen.get(same(row)) });
    for (const track of tracks) {
      const has = new Set(track.rows.map(same));
      const lacks = [...shared].filter(([key]) => !has.has(key)).map(([, { row }]) => row[0]);
      track.differs = [...new Set(lacks)];
      track.own = track.rows.filter((row) => !shared.has(same(row)));
      // A shared tag that the track does not have at all shows as None.
      for (const name of track.differs) if (!track.rows.some(([k]) => k === name)) track.own.push([name, "None"]);
      // What is odd about the track stands first.
      const odd = ([k]) => track.differs.includes(k);
      track.own = [...track.own.filter(odd), ...track.own.filter((row) => !odd(row))];
    }
    return { tracks, shared: [...shared.values()], discs: [...discs] };
  }

  // ---------- The page ----------
  // The name and the value stand on one line. A value that does not fit starts on a line of its own.
  const value = (name, text, note = null) =>
    el(
      "div",
      { class: "row tag-row" },
      name ? el("span", { class: "tag-name" }, name) : null,
      el("span", { class: name ? "tag-value secondary" : "tag-value" }, text),
      note ? el("span", { class: "tag-note t-footnote secondary" }, note) : null,
    );
  const section = (title, rows, count = null) =>
    el(
      "section",
      { class: "section" },
      el(
        "div",
        { class: "section-head t-footnote" },
        el("span", {}, title),
        count == null ? null : el("span", { class: "count" }, `(${count})`),
      ),
      el("div", { class: "list" }, ...rows),
    );

  /** The parts of the page. all: an opened track shows all its tags, and no tag stands above the tracks. */
  function draw(item, { all = false, open = null } = {}) {
    const grouping = workKey(item);
    const { tracks, shared, discs } = compare(item);
    const work = item.songs.every((s) => s.works?.[0]) ? shared.find(({ row }) => row[0] === "Work")?.row[1] : null;
    const title = ({ song }) => K.movementTitle(song, song.works?.[0]?.name === work ? work : null);
    const numbers = tracks.map(({ song }) => String(song.track ?? ""));

    // ?track= opens the first row with that number.
    let toOpen = open;
    // One system disclosure for each track: number and title, and what is odd about it. All start closed.
    const disclosure = (track) => {
      const content = () => (all ? track.rows : track.own).map(([k, v]) => value(k, v));
      let shown = [];
      const head = el(
        "button",
        {
          class: "row",
          "aria-expanded": "false",
          onclick: () => {
            const opening = head.getAttribute("aria-expanded") !== "true";
            head.setAttribute("aria-expanded", String(opening));
            if (opening) {
              shown = content();
              for (const row of shown) row.classList.add("tag-own");
              head.after(...shown);
              K.unfold(shown);
            } else {
              const leaving = shown;
              K.fold(leaving).then(() => {
                for (const row of leaving) row.remove();
              });
            }
          },
        },
        el(
          "div",
          { class: "main" },
          el("div", { class: "t-body" }, K.numbered(title(track), String(track.song.track ?? ""), numbers)),
          track.differs.length
            ? el(
                "div",
                { class: "t-footnote secondary" },
                `${discs.length > 1 ? `Disc ${track.song.discNumber}. ` : ""}Differs in: ${track.differs.join(", ")}`,
              )
            : null,
        ),
        el("span", { class: "set-arrow", "aria-hidden": "true", html: K.ICON.chevron }),
      );
      const asked = String(track.song.track) === toOpen;
      if (asked) toOpen = null;
      if (asked || tracks.length === 1)
        requestAnimationFrame(() => {
          head.click();
          if (asked) head.scrollIntoView({ block: "center" });
        });
      return head;
    };

    const odd = tracks.filter((track) => track.differs.length);
    return [
      section("Grouping (derived by Klassik)", [
        value(null, grouping.why),
        value("Work key (derived)", grouping.key),
        value("Album ID", item.album.id),
      ]),
      odd.length ? section("Tracks That Differ", odd.map(disclosure), odd.length) : null,
      shared.length && !all
        ? section(
            "Shared Tags",
            shared.map(({ row: [k, v], count }) =>
              value(k, v, count < tracks.length ? `${count} of ${tracks.length} tracks` : null),
            ),
          )
        : null,
      ...discs.map((disc) => {
        const on = tracks.filter(({ song }) => song.discNumber === disc);
        return section(discs.length > 1 ? `Disc ${disc ?? "None"}` : "Tracks", on.map(disclosure), on.length);
      }),
    ].filter(Boolean);
  }

  // Specimen only: the album of the long Passion with invented tags. Its two parts are two discs, one aria carries a
  // work tag of its own, and one chorus another year.
  function sampleAlbum(item) {
    const PART_ONE = 29;
    const songs = item.songs.map((song, i) => {
      const second = i >= PART_ONE;
      const copy = { ...song, discNumber: second ? 2 : 1, track: second ? i + 1 - PART_ONE : i + 1 };
      if (i === 38) copy.works = [{ name: "Erbarme dich, mein Gott" }];
      if (i === 53) copy.year = 2011;
      return copy;
    });
    return { ...item, songs };
  }

  K.tags = { draw, sampleAlbum };
})();
