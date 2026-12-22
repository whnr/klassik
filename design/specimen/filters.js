// The filter sheet that Search and the Library edit sheet share.
// Filters.make({ conds, kind, count, scope, onChange }) returns a controller. Its body() gives the parts of the
// sheet: the conditions as one paragraph of chips, the kind picker with the find field, and the term list.
// A condition is a list of terms joined by "or"; conditions are joined by "and". A term reads "kind:Name".
// The page owns the meaning of a result: count(conds) returns the number of results that the conditions leave,
// and scope() returns the set of recordings that the page may reach, or null for every recording.
// The Classical Filter page brings its own terms through the same parts: terms (an index of items and terms),
// kinds, has(item, term), name(term), typed(text) for the terms that typed text offers first, notes for the counts
// in the paragraph, and no switches, because On this iPhone is no classical term.
window.Filters = (() => {
  const { el, ICON } = K;
  const KINDS = {
    composer: "Composers",
    conductor: "Conductors",
    genre: "Genres",
    performer: "Performers",
    role: "Roles",
  };
  const ONE = { genre: "Genre", composer: "Composer", conductor: "Conductor", performer: "Performer", role: "Role" };
  // ADR 0061: On this iPhone is one term with no kind word and no picker list. A button after the scopes adds it.
  const IPHONE = "iphone:On this iPhone";
  // Favourites and Never heard ask about the line itself (a composer, an album), not about one of its recordings.
  // They join On this iPhone after the scopes where each line is one item of one kind: a list page and a Library row.
  // A page passes them in `switches` and tests them with itemHit.
  const FAV = "fav:Favourites";
  const UNHEARD = "unheard:Never heard";
  const ITEM_SWITCHES = [FAV, UNHEARD];
  // The switch terms inside a sentence or a subtitle.
  const SAY = { [FAV]: "favourites", [UNHEARD]: "never heard" };
  // ---------- Matching: diacritics fold away; "Op. 67" meets "op67", "K. 626" meets "KV 626". ----------
  const fold = (s) =>
    (s || "")
      .normalize("NFD")
      .replace(/[̀-ͯ]/g, "")
      .toLowerCase()
      .replace(/ø/g, "o")
      .replace(/ł/g, "l")
      .replace(/ß/g, "ss")
      .replace(/æ/g, "ae")
      .replace(/[^a-z0-9]+/g, " ")
      .trim();
  const CATALOGUE = /^(op|k|kv|bwv|d|hob|rv|hwv|kk|swv|wq|sz|l)$/;
  function words(s) {
    const w = fold(s).split(" ").filter(Boolean);
    const out = new Set(w);
    for (let i = 0; i + 1 < w.length; i++)
      if (CATALOGUE.test(w[i]) && /^\d/.test(w[i + 1])) {
        out.add(w[i] + w[i + 1]);
        if (w[i] === "k") out.add("kv" + w[i + 1]);
        if (w[i] === "kv") out.add("k" + w[i + 1]);
      }
    return [...out];
  }
  function queryTokens(q) {
    const w = fold(q).split(" ").filter(Boolean);
    const out = [];
    for (let i = 0; i < w.length; i++) {
      if (CATALOGUE.test(w[i]) && w[i + 1] && /^\d/.test(w[i + 1])) {
        out.push(w[i] + w[i + 1]);
        i++;
      } else out.push(w[i]);
    }
    return out;
  }
  const matches = (tokens, hay) => tokens.every((t) => hay.some((h) => h.startsWith(t)));

  // ---------- The index: every recording with its terms, read from the songs. ----------
  const label = (t) => t.slice(t.indexOf(":") + 1);
  const kindOf = (t) => t.slice(0, t.indexOf(":"));
  let built = null;
  function index() {
    if (built) return built;
    // Tags that differ only in letter case are one term, spelled as most songs spell it.
    const spelling = () => {
      const all = new Map();
      const add = (name) => {
        const key = name.toLocaleLowerCase("en");
        if (!all.has(key)) all.set(key, new Map());
        all.get(key).set(name, (all.get(key).get(name) || 0) + 1);
      };
      const best = (name) => [...all.get(name.toLocaleLowerCase("en"))].sort((a, b) => b[1] - a[1])[0][0];
      return { add, best };
    };
    const roleNames = spelling();
    const genreNames = spelling();
    for (const r of K.M.recordings.values())
      for (const song of r.songs) {
        for (const g of song.genres || []) genreNames.add(g.name);
        for (const c of song.contributors || []) if (c.role === "performer" && c.subRole) roleNames.add(c.subRole);
      }
    const recs = [...K.M.recordings.values()].map((r) => {
      const terms = new Set(r.genres.map((g) => "genre:" + genreNames.best(g)));
      for (const s of r.songs)
        for (const c of s.contributors || []) {
          if (c.role === "performer" && c.subRole) terms.add("role:" + roleNames.best(c.subRole));
          terms.add(
            `${c.role === "composer" ? "composer" : c.role === "conductor" ? "conductor" : "performer"}:${c.artist.name}`,
          );
        }
      if (r.composer) terms.add("composer:" + r.composer);
      if (K.onIPhone(r)) terms.add(IPHONE);
      r.performers
        .filter((p) => p.role === "artist")
        .forEach((p) => {
          terms.add("performer:" + p.name);
        });
      return { r, terms };
    });
    const allTerms = new Map();
    for (const { terms } of recs) for (const t of terms) allTerms.set(t, (allTerms.get(t) || 0) + 1);
    // A genre that every recording carries filters nothing, so the picker hides it (as on the composer page).
    // Weak tags leave some recordings without a genre, so the test counts only the recordings that carry one.
    const withGenre = recs.filter((x) => x.r.genres.length).length;
    for (const [t, n] of allTerms) if (t.startsWith("genre:") && n === withGenre) allTerms.delete(t);
    built = { recs, allTerms, byRec: new Map(recs.map((x) => [x.r, x])) };
    return built;
  }

  const passes = (x, list) => list.every((c) => c.some((t) => x.terms.has(t)));
  // A page row passes when one of its recordings meets the conditions.
  const hit = (recordings, list) => {
    const { byRec } = index();
    return recordings.some((r) => byRec.has(r) && passes(byRec.get(r), list));
  };
  // A role on a people page belongs to that person, not to another contributor on the recording.
  const personHit = (name, recordings, list) =>
    recordings.some((r) => {
      const indexed = index().byRec.get(r);
      return (
        indexed &&
        list.every((c) =>
          c.some((t) =>
            kindOf(t) !== "role"
              ? indexed.terms.has(t)
              : r.songs.some((s) =>
                  (s.contributors || []).some(
                    (p) =>
                      p.artist.name === name &&
                      (p.subRole || p.role).toLocaleLowerCase("en") === label(t).toLocaleLowerCase("en"),
                  ),
                ),
          ),
        )
      );
    });
  // A line of a page passes when its own favourite and heard state meet the switch terms, and one of its recordings
  // meets the other terms: recHit(conds) tests those. A condition holds when any one of its terms holds.
  function itemHit(item, list, recHit) {
    const rest = [];
    for (const c of list) {
      const own = c.filter((t) => ITEM_SWITCHES.includes(t));
      if (own.some((t) => (t === FAV ? item.fav : !item.heard))) continue;
      const terms = c.filter((t) => !ITEM_SWITCHES.includes(t));
      if (!terms.length) return false;
      rest.push(terms);
    }
    return recHit(rest);
  }
  const word = (t) => SAY[t] ?? label(t);
  // The conditions read as they work: terms of one condition joined with "or", conditions with "and".
  const line = (list) =>
    list
      .map((c) => c.map((t) => (ONE[kindOf(t)] ? `${ONE[kindOf(t)]} ${label(t)}` : word(t))).join(" or "))
      .join(" and ");
  // The same without the kind words, for a subtitle.
  const short = (list) => list.map((c) => c.map(word).join(" or ")).join(" and ");

  function make({
    conds = [],
    kind = "composer",
    count,
    scope = () => null,
    onChange = () => {},
    text = (value) => value,
    formatNumber = (value) => String(value),
    terms = null,
    kinds = KINDS,
    has = (x, t) => x.terms.has(t),
    name = label,
    typed = () => [],
    notes = null,
    narrow: narrowQ = "",
    switches = [IPHONE],
  }) {
    const { recs, allTerms } = terms || index();
    const meets = (x, list) => list.every((c) => c.some((t) => has(x, t)));
    const fx = { conds, marked: null, kind, narrowQ, clearNarrow: () => {}, condsBox: null, redraw: () => {} };

    // A chip is one button for assistive technology: it names the term and "remove", and the x belongs to it.
    // It is a span with role="button", because a native button cannot break across lines.
    const press = (run) => ({
      role: "button",
      tabindex: "0",
      onclick: run,
      onkeydown: (e) => {
        if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          run();
        }
      },
    });
    function chip(t, ci) {
      return el(
        "span",
        {
          class: "tchip t-subheadline",
          "aria-label": `${text(name(t))}, ${text("remove")}`,
          ...press(() => removeTerm(ci, t)),
        },
        el("span", { class: "in" }, text(name(t)), el("span", { class: "x", "aria-hidden": "true" }, "×")),
      );
    }
    function removeTerm(ci, t) {
      fx.conds[ci] = fx.conds[ci].filter((x) => x !== t);
      if (!fx.conds[ci].length) {
        fx.conds.splice(ci, 1);
        if (fx.marked === ci) fx.marked = null;
        else if (fx.marked > ci) fx.marked--;
      }
      onChange();
    }
    // The conditions as one paragraph: "or" inside a condition, "and" between conditions.
    // Each condition ends with its "+ or" button, which marks it so the next term joins it.
    function condParagraph() {
      const box = el("div", { class: "cond", role: "group", "aria-label": text("Conditions") });
      fx.conds.forEach((c, i) => {
        if (i) box.append(el("span", { class: "w and t-subheadline" }, text("and")), " ");
        c.forEach((t, j) => {
          if (j) box.append(el("span", { class: "w t-subheadline" }, text("or")), " ");
          box.append(chip(t, i), " ");
          const added = notes?.term?.(i, j);
          if (added) box.append(el("span", { class: "w n t-footnote nums" }, added), " ");
        });
        box.append(
          el(
            "span",
            {
              class: "plus t-subheadline" + (fx.marked === i ? " on" : ""),
              "aria-label": text("Add an or term"),
              "aria-pressed": String(fx.marked === i),
              ...press(() => {
                fx.marked = fx.marked === i ? null : i;
                onChange();
              }),
            },
            text("+ or"),
          ),
          " ",
        );
        const left = notes?.cond?.(i);
        if (left) box.append(el("span", { class: "w n t-footnote nums" }, left), " ");
      });
      return box;
    }
    // A term in use shows a check mark, and a second tap removes it. A free term joins the marked
    // condition with "or", else it starts a condition with "and".
    function termRows(into) {
      const q = queryTokens(fx.narrowQ);
      const first = fx.narrowQ.trim() ? typed(fx.narrowQ.trim(), fx.kind) : [];
      const list = [
        ...first,
        ...[...allTerms.keys()].filter(
          (t) => kindOf(t) === fx.kind && !first.includes(t) && (!q.length || matches(q, words(name(t)))),
        ),
      ]
        .map((t) => ({ t, at: fx.conds.findIndex((c) => c.includes(t)) }))
        .filter(({ t, at }) => {
          if (at >= 0 || into == null) return true;
          const f = scope();
          // The recording index holds no item switch, so a condition with one does not narrow this test.
          const others = fx.conds.filter((c, i) => i !== into && !c.some((x) => ITEM_SWITCHES.includes(x)));
          return recs.some((x) => (!f || f.has(x.r)) && meets(x, others) && has(x, t));
        })
        .map(({ t, at }) => ({
          t,
          at,
          lead: first.includes(t) ? first.length - first.indexOf(t) : 0,
          n: count(
            at >= 0
              ? fx.conds
              : into != null
                ? fx.conds.map((c, i) => (i === into ? [...c, t] : c))
                : [...fx.conds, [t]],
          ),
        }))
        .filter((x) => x.n > 0 || x.at >= 0)
        .sort(
          (x, y) =>
            Number(y.lead) - Number(x.lead) ||
            Number(y.at >= 0) - Number(x.at >= 0) ||
            y.n - x.n ||
            name(x.t).localeCompare(name(y.t)),
        );
      // The Roles scope holds subRoles only. A library may tag none; the scope says so and stays, so the scopes
      // never move. Another kind can be empty because the picker hides a term, so it makes no claim about the library.
      const untagged = fx.kind === "role" && ![...allTerms.keys()].some((t) => kindOf(t) === "role");
      if (!list.length)
        return [
          el(
            "div",
            { class: "row t-subheadline secondary" },
            text(untagged ? "No recording tags the role of a performer." : "No term of this kind is left."),
          ),
        ];
      // A pick clears the narrowing text, so the next term can be typed at once.
      return list.map(({ t, at, n }) =>
        el(
          "button",
          {
            class: "row term",
            "aria-pressed": String(at >= 0),
            onclick: () => {
              fx.clearNarrow();
              if (at >= 0) return removeTerm(at, t);
              if (into != null) fx.conds[into].push(t);
              else {
                fx.conds.push([t]);
                fx.marked = null;
              }
              onChange();
            },
          },
          el("div", { class: "main t-body" }, name(t)),
          el(
            "div",
            { class: "trail" },
            at >= 0 ? el("span", { class: "check", html: ICON.check }) : null,
            el("span", { class: "what t-subheadline nums" }, formatNumber(n)),
          ),
        ),
      );
    }
    function kindSeg(onKind) {
      const seg = el("div", { class: "seg", role: "group", "aria-label": text("Filter type") });
      const buttons = Object.keys(kinds).map((k) =>
        el(
          "button",
          {
            class: "t-footnote" + (k === fx.kind ? " on" : ""),
            "aria-pressed": String(k === fx.kind),
            onclick: () => {
              fx.kind = k;
              for (const [i, button] of buttons.entries()) {
                const selected = Object.keys(kinds)[i] === k;
                button.classList.toggle("on", selected);
                button.setAttribute("aria-pressed", String(selected));
              }
              const button = buttons[Object.keys(kinds).indexOf(k)];
              seg.scrollTo({ left: button.offsetLeft - seg.offsetLeft, behavior: "instant" });
              onKind();
            },
          },
          text(kinds[k]),
        ),
      );
      // The switches close the strip. A switch adds its term as a chip, which joins the marked condition
      // with "or", else starts one with "and". While the term is in use the button shows a check; a tap removes it.
      const at = (t) => fx.conds.findIndex((c) => c.includes(t));
      const toggles = switches.map((t) =>
        el(
          "button",
          {
            class: "toggle-term t-footnote",
            "aria-pressed": String(at(t) >= 0),
            onclick: () => {
              if (at(t) >= 0) return removeTerm(at(t), t);
              if (fx.marked != null) fx.conds[fx.marked].push(t);
              else fx.conds.push([t]);
              onChange();
            },
          },
          el("span", { class: "check-mark", "aria-hidden": "true", html: ICON.check }),
          text(label(t)),
        ),
      );
      fx.switches = () => {
        for (const [i, b] of toggles.entries()) b.setAttribute("aria-pressed", String(at(switches[i]) >= 0));
      };
      seg.append(...buttons);
      if (toggles.length) seg.append(el("span", { class: "seg-rule", "aria-hidden": "true" }), ...toggles);
      const strip = el("div", { class: "scope-strip" }, seg);
      const edge = () => strip.classList.toggle("at-end", seg.scrollLeft + seg.clientWidth >= seg.scrollWidth - 1);
      seg.addEventListener("scroll", edge, { passive: true });
      new ResizeObserver(edge).observe(seg);
      requestAnimationFrame(() => {
        const selected = buttons[Object.keys(kinds).indexOf(fx.kind)];
        seg.scrollLeft = selected.offsetLeft - seg.offsetLeft;
      });
      return strip;
    }
    function narrowField(onNarrow) {
      const i = el("input", {
        type: "search",
        enterkeyhint: "done",
        autocomplete: "off",
        autocorrect: "off",
        spellcheck: "false",
      });
      const setPh = () => (i.placeholder = text("Find in " + kinds[fx.kind].toLowerCase()));
      setPh();
      i.value = fx.narrowQ;
      i.addEventListener("input", () => {
        fx.narrowQ = i.value;
        onNarrow();
      });
      i.addEventListener("keydown", (e) => {
        if (e.key === "Enter") i.blur();
      });
      const box = el("label", { class: "narrow" }, el("span", { html: ICON.search }), i);
      box.reset = () => {
        i.value = "";
        fx.narrowQ = "";
        setPh();
      };
      return box;
    }

    // The parts of the sheet body, for Frame.make or Frame.set.
    fx.body = () => {
      const condsBox = el("div");
      const list = el("div", { class: "list" });
      fx.redraw = () => list.replaceChildren(...termRows(fx.marked));
      const narrow = narrowField(fx.redraw);
      fx.clearNarrow = narrow.reset;
      const seg = kindSeg(() => {
        narrow.reset();
        fx.redraw();
      });
      fx.condsBox = condsBox;
      return [condsBox, el("div", { class: "hs-stick" }, seg, narrow), list];
    };
    // Redraws the paragraph and the term list after the conditions changed.
    fx.draw = () => {
      if (!fx.condsBox) return;
      const next = condParagraph();
      fx.condsBox.replaceWith(next);
      fx.condsBox = next;
      fx.switches?.();
      fx.redraw();
    };
    return fx;
  }

  return {
    KINDS,
    ONE,
    IPHONE,
    FAV,
    UNHEARD,
    ITEM_SWITCHES,
    SAY,
    itemHit,
    fold,
    words,
    queryTokens,
    matches,
    index,
    label,
    kindOf,
    passes,
    hit,
    personHit,
    line,
    short,
    make,
  };
})();
