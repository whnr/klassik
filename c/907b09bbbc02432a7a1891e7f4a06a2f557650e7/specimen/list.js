if (K.params.get("state") === "accessibility" && !K.params.has("size")) K.params.set("size", "AX3");

K.start(async () => {
  const { el, ICON, M } = K;
  const locale = "en";
  const text = (value) => value;
  const number = (value) => value.toLocaleString(locale);
  const peopleKinds = ["composers", "performers"];
  const isPerson = (x) => x.type === "composer" || x.type === "performer";
  const resultsCount = (n) =>
    K.count(n, pageKind === "composers" ? "composer" : pageKind === "performers" ? "performer" : "result");
  await Library.load();
  const pageKind = K.params.get("state") === "favourites" ? "favourites" : K.params.get("kind") || "composers";
  const pageTitle = Library.LINKS[pageKind] || (pageKind === "recordings" ? "Recordings" : "Composers");
  const sample = await fetch("data/library.json").then((r) => r.json());
  const state = K.params.get("state") || "default";
  document.documentElement.lang = locale;
  document.title = pageTitle;
  document.body.classList.add("list-page");
  const { scroll } = K.page({
    title: pageTitle,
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
    href: isPerson(x) ? K.personHref(x.name, { back: pageTitle }) : x.href,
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
  let sort = K.params.get("sort") || "az";
  // People pages offer three forms, Rich list first. Favourites has its Grouped list only.
  const forms = peopleKinds.includes(pageKind) ? { rich: "Rich list", compact: "Compact list", grid: "Grid" } : null;
  let form = forms?.[K.params.get("form")] ? K.params.get("form") : "rich";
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
                ? Filters.ONE[Filters.kindOf(t)] + " is "
                : "") + Filters.label(t),
          )
          .join(" or "),
      )
      .join(", and ");
  }
  const {
    input,
    clear,
    badge,
    filtersBtn: filters,
    fieldrow,
  } = FindRow.make({
    query,
    placeholder: "Find by name",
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
    el("div", { class: "page-head" }, el("h1", { class: "t-largeTitle" }, pageTitle), fieldrow, summary),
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

  function renderResults() {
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
  const sorts = { az: "A to Z", best: "Best known", heard: "Last heard" };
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
      body = SheetSettings.choices(forms, form, (value) => {
        form = value;
        setLevel("settings");
        update();
      });
    } else
      body = K.form.group(null, [
        SheetSettings.filter(fx.conds, () => setLevel("filter")),
        SheetSettings.line("Sort", sorts[sort], () => setLevel("sort")),
        forms ? SheetSettings.line("Form", forms[form], () => setLevel("form")) : null,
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
    const order = { az: "name", best: "best known", heard: "last heard" }[sort];
    const noun = n === 1 && peopleKinds.includes(pageKind) ? pageTitle.slice(0, -1) : pageTitle;
    if (pageKind !== "favourites")
      summary.replaceChildren(
        `${number(n)}\u00a0${noun}; sorted by ${order}${fx.conds.length ? "; filtered by " + conditionsLine() : ""}`,
      );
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
          "reset filters",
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
    "today",
    "filtered",
    "empty",
    "no-match",
    "keyboard",
    "long",
    "accessibility",
    "favourites",
  ];
  const select = el(
    "select",
    {
      "aria-label": "Review state",
      onchange: () => {
        location.href = K.href("list.html", {
          state: select.value,
          kind: pageKind,
          size: select.value === "accessibility" ? "AX3" : K.params.get("size"),
        });
      },
    },
    ...states.map((value) => el("option", { value, selected: state === value }, value)),
  );
  bar?.append(select);
  update();
  resize();
  if (K.params.has("sheet")) openSheet(K.params.get("sheet"));
  if (state === "keyboard") input.focus();
});
