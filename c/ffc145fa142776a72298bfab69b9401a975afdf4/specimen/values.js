// German texts of the Genres and Roles pages. `?lang=de` picks German, as the iPhone's per-app language does.
const VALUES_DE = {
  Genres: "Genres",
  Roles: "Rollen",
  Genre: "Genre",
  Role: "Rolle",
  Library: "Bibliothek",
  Chronology: "Chronologie",
  Search: "Suche",
  Filters: "Filter",
  Filter: "Filter",
  Done: "Fertig",
  Back: "Zurück",
  Clear: "Löschen",
  Favourite: "Favorit",
  "Not a favourite": "Kein Favorit",
  arranger: "Arrangeure",
  composer: "Komponisten",
  conductor: "Dirigenten",
  lyricist: "Textdichter",
  performer: "Interpreten",
  "Find by genre": "Nach Genre suchen",
  "Find by role": "Nach Rolle suchen",
  "sorted by name": "sortiert nach Name",
  "filtered by": "gefiltert nach",
  "reset filters": "Filter zurücksetzen",
  " is ": " ist ",
  " or ": " oder ",
  ", and ": ", und ",
  Composer: "Komponist",
  Conductor: "Dirigent",
  Performer: "Interpret",
  Composers: "Komponisten",
  Conductors: "Dirigenten",
  Performers: "Interpreten",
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
  "No recording tags the role of a performer.": "Keine Aufnahme nennt die Rolle eines Interpreten.",
  "Filter type": "Filterart",
  "No matches": "Keine Treffer",
  "Change the name or filters.": "Ändere den Namen oder die Filter.",
  "No genres yet": "Noch keine Genres",
  "Genres in your library appear here.": "Genres aus deiner Bibliothek erscheinen hier.",
  "No roles yet": "Noch keine Rollen",
  "Roles in your library appear here.": "Rollen aus deiner Bibliothek erscheinen hier.",
};

K.start(async () => {
  const { el, ICON } = K;
  await Library.load();
  const pageKind = K.params.get("kind") === "roles" ? "roles" : "genres";
  const pageTitle = pageKind === "roles" ? "Roles" : "Genres";
  const locale = K.params.get("lang") === "de" ? "de" : "en";
  const lang = locale === "de" ? "de" : null;
  const text = (value) => (locale === "de" && VALUES_DE[value]) || value;
  const number = (value) => value.toLocaleString(locale);
  // The app words the five roles; the page shows them in the plural, as the heads of their pages.
  const ROLE_WORDS = {
    arranger: "Arrangers",
    composer: "Composers",
    conductor: "Conductors",
    lyricist: "Lyricists",
    performer: "Performers",
  };
  const word = (role) => (locale === "de" ? text(role) : ROLE_WORDS[role]);
  // "1 Genre", "13 Genres", "1 Rolle", "28 Rollen".
  const noun = (n) => text(n === 1 ? pageTitle.slice(0, -1) : pageTitle);
  const counted = (n) => `${number(n)} ${noun(n)}`;
  // A genre counts works, a role counts people.
  const unit = (n) =>
    pageKind === "genres"
      ? locale === "de"
        ? n === 1
          ? "Werk"
          : "Werke"
        : n === 1
          ? "work"
          : "works"
      : locale === "de"
        ? n === 1
          ? "Person"
          : "Personen"
        : n === 1
          ? "person"
          : "people";
  const state = K.params.get("state") || "default";
  document.documentElement.lang = locale;
  document.title = text(pageTitle);
  document.body.classList.add("list-page");
  const { scroll } = K.page({ title: text(pageTitle), back: { label: text("Library"), href: "library.html" } });
  document.querySelectorAll(".tabs a").forEach((tab) => {
    const label = tab.querySelector("span");
    tab.setAttribute("aria-label", text(label.textContent));
    label.textContent = text(label.textContent);
  });

  let query = K.params.get("find") || (state === "no-match" ? "zzzz" : "");
  const example = pageKind === "genres" ? [["composer:Johann Sebastian Bach"]] : [["genre:Baroque"]];
  let handle = null;
  let frame = null;
  const fx = Filters.make({
    conds: K.params.has("conds") ? JSON.parse(K.params.get("conds")) : state === "filtered" ? example : [],
    kind: "composer",
    count: (conds) => shown(conds).matches,
    text,
    formatNumber: number,
    onChange: update,
  });
  const all = (conds = fx.conds) => (state === "empty" ? [] : Library.values(pageKind, conds, locale, word));
  // A line shows when its name matches. Under a matching subRole, Performers stays as its heading.
  function shown(conds = fx.conds) {
    const tokens = Filters.queryTokens(query);
    const hit = (x) => Filters.matches(tokens, Filters.words(x.name));
    const lines = all(conds);
    // The subRoles that follow a head belong to it.
    const group = (i) => {
      const end = lines.findIndex((x, k) => k > i && !x.sub);
      return lines.slice(i + 1, end < 0 ? lines.length : end);
    };
    const out = lines.filter((x, i) => hit(x) || (!x.sub && group(i).some(hit)));
    return { lines: out, matches: out.filter(hit).length };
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

  // A genre opens Search for that genre; a role opens the people page that it names.
  const carried = () => fx.conds.map((c) => [...c]);
  function target(x) {
    if (pageKind === "genres")
      return K.href("search.html", {
        term: x.term,
        conds: fx.conds.length ? JSON.stringify(carried()) : null,
        back: text(pageTitle),
        lang,
      });
    const conds = x.term ? [[x.term], ...carried()] : carried();
    return K.href("list.html", {
      kind: x.role === "composer" ? "composers" : "performers",
      conds: conds.length ? JSON.stringify(conds) : null,
      back: text(pageTitle),
      lang,
    });
  }
  function line(x) {
    const count = number(x.n);
    return el(
      "a",
      {
        class: "row compact value" + (x.sub ? " sub" : ""),
        href: target(x),
        "aria-label": `${x.name}, ${count} ${unit(x.n)}`,
      },
      el(
        "div",
        { class: "main t-body", "aria-hidden": "true" },
        el("span", { class: "name" }, x.name),
        el("span", { class: "count secondary" }, count),
      ),
      el("span", { html: ICON.chevron, "aria-hidden": "true" }),
    );
  }

  const { input, clear, badge, filtersBtn, fieldrow } = FindRow.make({
    query,
    placeholder: text(pageKind === "roles" ? "Find by role" : "Find by genre"),
    onClear: () => {
      query = "";
      update();
    },
    onFilters: openSheet,
  });
  clear.setAttribute("aria-label", text("Clear"));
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

  // The page and the sheet of its own field stay above the keyboard, as on the list pages.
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

  // The page has no Sort and no Form, so Filters opens the Filter level at once.
  function openSheet() {
    input.blur();
    if (handle) return;
    frame = Frame.make({ title: text("Filters"), body: fx.body(), doneLabel: text("Done"), backLabel: text("Back") });
    frame.box.classList.add("settings-sheet");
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
    filtersBtn.classList.toggle("on", !!handle);
    filtersBtn.setAttribute(
      "aria-label",
      `${text("Filters")}${fx.conds.length ? ` (${number(fx.conds.length)})` : ""}`,
    );
    const { lines, matches } = shown();
    results.replaceChildren(el("div", { class: "section" }, el("div", { class: "list" }, ...lines.map(line))));
    if (!lines.length) {
      const none = state === "empty";
      const plural = pageTitle.toLocaleLowerCase("en");
      results.append(
        el(
          "div",
          { class: "empty" },
          el("p", { class: "t-headline" }, text(none ? `No ${plural} yet` : "No matches")),
          el(
            "p",
            { class: "t-body secondary" },
            text(none ? `${pageTitle} in your library appear here.` : "Change the name or filters."),
          ),
        ),
      );
    }
    summary.replaceChildren(
      `${counted(matches)}; ${text("sorted by name")}${fx.conds.length ? `; ${text("filtered by")} ${conditionsLine()}` : ""}`,
    );
    if (fx.conds.length)
      summary.append(
        "; ",
        el(
          "button",
          {
            class: "link",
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
      frame.set({ count: counted(matches) });
      fx.draw();
    }
    resize();
  }

  new ResizeObserver(resize).observe(fieldrow);
  window.visualViewport?.addEventListener("resize", resize);
  window.visualViewport?.addEventListener("scroll", resize);
  document.addEventListener("focusin", resize);
  document.addEventListener("focusout", resize);

  const bar = document.querySelector(".specimen-bar");
  const states = { default: {}, filtered: {}, "no-match": {}, empty: {}, case: { library: "case" } };
  if (pageKind === "roles") states["no-subroles"] = { library: "plain" };
  const current =
    K.params.get("library") === "case" ? "case" : K.params.get("library") === "plain" ? "no-subroles" : state;
  const select = el(
    "select",
    {
      "aria-label": "Review state",
      onchange: () => {
        const library = states[select.value].library || (pageKind === "roles" ? "tagged" : null);
        const next = new URL(
          K.href("values.html", {
            kind: pageKind,
            lang,
            state: library === "case" || library === "plain" || select.value === "default" ? null : select.value,
          }),
          location.href,
        );
        if (library) next.searchParams.set("library", library);
        else next.searchParams.delete("library");
        location.href = next.href;
      },
    },
    ...Object.keys(states).map((value) => el("option", { value, selected: current === value }, value)),
  );
  bar?.append(select);
  update();
});
