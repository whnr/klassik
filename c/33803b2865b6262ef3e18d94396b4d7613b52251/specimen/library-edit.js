// The Library edit sheet, built on the shared sheet frame over the live tab.
// LibraryEdit.open({ rows, tab, onChange, onClose, start }) returns { select, close }.
// Every change edits `rows` in place and redraws the tab at once. Done closes the sheet.
// Levels: the list of rows, Add row, the settings of one row, a choice, and the filter sheet of Search.
window.LibraryEdit = (() => {
  const { el, ICON } = K;

  // The reorder handle of a system List in edit mode (SF Symbol line.3.horizontal). It is always visible, so a line
  // shows that it moves without a touch and hold.
  const HANDLE =
    '<svg width="18" height="12" viewBox="0 0 18 12" aria-hidden="true"><path d="M1 1h16M1 6h16M1 11h16" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/></svg>';
  // The previews of Add row. They draw the shape of a row, never real content.
  const dot = (cx, cy, r, o) => `<circle cx="${cx}" cy="${cy}" r="${r}" fill="currentColor" opacity="${o}"/>`;
  const bar = (x, y, w, o, h = 2.5) =>
    `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="1" fill="currentColor" opacity="${o}"/>`;
  const box = (x, y, s, o) =>
    `<rect x="${x}" y="${y}" width="${s}" height="${s}" rx="2" fill="currentColor" opacity="${o}"/>`;
  const svg = (inner) => `<svg width="60" height="36" viewBox="0 0 60 36" aria-hidden="true">${inner}</svg>`;
  const PREVIEW = {
    pick: svg(bar(10, 10, 40, 1, 3) + bar(10, 17, 30, 0.6, 3) + bar(10, 24, 36, 0.4, 3)),
    faces: svg([11, 24, 37, 50].map((x) => dot(x, 15, 6, 0.7) + bar(x - 5, 25, 10, 0.4)).join("")),
    covers: svg([4, 22, 40].map((x) => box(x, 4, 16, 0.7) + bar(x, 24, 12, 0.4)).join("")),
    mixed: svg(
      dot(11, 12, 7, 0.7) + box(23, 5, 14, 0.7) + box(41, 5, 14, 0.7) + bar(5, 24, 12, 0.4) + bar(23, 24, 12, 0.4),
    ),
    links: svg(
      [4, 22, 40]
        .map(
          (x) =>
            `<rect x="${x}" y="8" width="16" height="20" rx="3" fill="currentColor" opacity="0.18"/>` +
            bar(x + 3, 12, 8, 0.7, 3) +
            bar(x + 3, 19, 10, 0.4),
        )
        .join(""),
    ),
  };
  const KIND_LINES = {
    pick: ["One recording a day, as a sentence", "pick"],
    composers: ["Faces, with their number of works", "faces"],
    performers: ["Faces, with their number of recordings", "faces"],
    recordings: ["Covers, with their lead performer", "covers"],
    albums: ["Covers, newest first", "covers"],
    favourites: ["Faces and covers, mixed", "mixed"],
    added: ["Covers of what you added last", "covers"],
    heard: ["Covers of what you played last", "covers"],
    saved: ["Recordings that a saved search finds", "covers"],
    links: ["Tiles with counts, a way into each page", "links"],
  };

  function open({ rows, tab, onChange = null, onClose = null, start = null }) {
    let sel = null;
    // The level on show: list, add, row (id), choice (id, field) or filter (id).
    let level = { t: "list" };
    const byId = (id) => rows.find((r) => r.id === id);
    // A change can make rows above the edited row taller or shorter. The page scrolls the selected row back to the
    // top, as on select. Without a selection the changed row comes into view.
    const changed = (id = null) => {
      tab.update(rows);
      if (sel) tab.select(sel, { scroll: true });
      else if (id) tab.reveal(id);
      onChange?.(rows);
    };
    const go = (next) => {
      level = next;
      show();
    };
    const toList = () => go({ t: "list" });

    const frame = Frame.make({ title: "Edit Library" });
    frame.box.classList.add("le-sheet", "settings-sheet");

    // ---------- Level 1: the rows ----------
    function listBody() {
      const add = el(
        "button",
        { class: "row le-add t-body", type: "button", onclick: () => go({ t: "add" }) },
        "Add row",
      );
      const list = el("div", { class: "list" }, ...rows.map(line));
      reorder(
        list,
        (ids) => {
          rows.splice(0, rows.length, ...ids.map(byId));
          changed();
        },
        (id) => {
          // The selected row returns to the top, as on select. Without a selection the moved row comes into view.
          if (sel) tab.select(sel, { scroll: true });
          else tab.reveal(id);
        },
      );
      return [
        el("section", { class: "section" }, el("div", { class: "list" }, add)),
        el("section", { class: "section" }, list),
      ];
    }

    // A line: title, subtitle and the reorder handle. The app uses a system List in edit mode with onMove.
    // Delete is the system List delete; the specimen does not draw it.
    function line(row) {
      const empty = Library.empty(row);
      const front = el(
        "div",
        {
          class: "le-front" + (sel === row.id ? " cur" : ""),
          onclick: (e) => {
            if (!e.target.closest(".le-handle")) select(row.id);
          },
        },
        el(
          "div",
          { class: "le-main" },
          el("div", { class: "le-title t-body" }, Library.title(row)),
          el("div", { class: "le-sub t-footnote secondary" }, empty ? "Nothing to show yet" : Library.facts(row)),
        ),
        grip(),
      );
      return el("div", { class: "le-line", "data-id": row.id }, front);
    }
    const grip = () => el("span", { class: "le-handle", "aria-label": "Reorder", role: "img", html: HANDLE });

    // MOCK of the system List reorder. iOS draws the real one: a drag on the handle lifts the line with a shadow,
    // and the other lines make room. This mock only swaps a line with its neighbour at half its height.
    function reorder(container, onSwap, onDrop = null) {
      container.addEventListener("pointerdown", (e) => {
        const hold = e.target.closest(".le-handle");
        if (!hold) return;
        const node = hold.closest(".le-line");
        e.preventDefault();
        hold.setPointerCapture(e.pointerId);
        let startY = e.clientY;
        let dragged = false;
        node.classList.add("moving");
        const ids = () => [...container.querySelectorAll(".le-line")].map((n) => n.dataset.id);
        const move = (ev) => {
          let dy = ev.clientY - startY;
          const prev = node.previousElementSibling;
          const next = node.nextElementSibling;
          if (next && dy > next.offsetHeight / 2) {
            const size = next.offsetHeight;
            next.after(node);
            startY += size;
            dy -= size;
            dragged = true;
            onSwap(ids());
          } else if (prev && dy < -prev.offsetHeight / 2) {
            const size = prev.offsetHeight;
            prev.before(node);
            startY -= size;
            dy += size;
            dragged = true;
            onSwap(ids());
          }
          node.style.transform = `translateY(${dy}px)`;
        };
        const release = () => {
          node.style.transform = "";
          node.classList.remove("moving");
          hold.removeEventListener("pointermove", move);
          if (dragged) onDrop?.(node.dataset.id);
        };
        hold.addEventListener("pointermove", move);
        hold.addEventListener("pointerup", release, { once: true });
        hold.addEventListener("pointercancel", release, { once: true });
      });
    }

    // ---------- Add row ----------
    function addBody() {
      const hasPick = rows.some((r) => r.kind === "pick");
      return K.form.group(
        null,
        Object.entries(Library.KINDS).map(([kind, { label }]) => {
          const [text, shape] = KIND_LINES[kind];
          const off = kind === "pick" && hasPick;
          return el(
            "button",
            { class: "row le-kind" + (off ? " off" : ""), type: "button", disabled: off, onclick: () => add(kind) },
            el("span", { class: "le-preview", html: PREVIEW[shape] }),
            el(
              "span",
              { class: "main" },
              el("div", { class: "t-body" }, label),
              el("div", { class: "t-footnote secondary" }, off ? "Already on the tab" : text),
            ),
          );
        }),
      );
    }
    // The new row goes below the selected row, or to the top of the tab when none is selected.
    function add(kind) {
      const row = Library.make(kind);
      const at = sel ? rows.findIndex((r) => r.id === sel) + 1 : 0;
      rows.splice(at, 0, row);
      changed();
      select(row.id);
    }

    // ---------- Level 2: the settings of one row ----------
    const FIELDS = {
      source: { label: "Source", options: Library.sourceOptions, value: Library.sourceValue },
      sort: { label: "Sort", options: Library.sortOptions, value: (r) => r.sort },
      form: { label: "Form", options: Library.formOptions, value: (r) => r.form },
      count: { label: "Count", options: Library.countOptions, value: (r) => String(r.count) },
      page: { label: "Page", options: Library.pageOptions, value: (r) => r.page },
    };
    function settingLine(row, field) {
      const f = FIELDS[field];
      const options = f.options(row);
      return SheetSettings.line(
        f.label,
        options[f.value(row)] ?? "",
        () => go({ t: "choice", id: row.id, field }),
        Object.keys(options).length < 2,
      );
    }
    const filterLine = (row) => SheetSettings.filter(row.conds, () => go({ t: "filter", id: row.id }));
    function rowBody(row) {
      if (row.kind === "links") return linksBody(row);
      if (row.kind === "pick")
        return K.form.group(
          null,
          [settingLine(row, "source")],
          "One complete recording or album a day. The title and the cover open its page. Nothing starts playback.",
        );
      const lines = K.form.group(
        null,
        [
          settingLine(row, "source"),
          filterLine(row),
          settingLine(row, "sort"),
          settingLine(row, "form"),
          settingLine(row, "count"),
        ],
        `The title follows these settings: ${Library.title(row)}.`,
      );
      if (!Object.keys(Library.pageOptions(row)).length) return lines;
      return [
        lines,
        K.form.group(
          null,
          [settingLine(row, "page")],
          "The title opens its page in this form, with the sort and filter of the row.",
        ),
      ];
    }
    // Level 3: one choice, checked, then back to the row.
    function choiceBody(row, field) {
      const f = FIELDS[field];
      return SheetSettings.choices(f.options(row), f.value(row), (value) => {
        Library.apply(row, field, value);
        changed(row.id);
        go({ t: "row", id: row.id });
      });
    }

    // The links of a link list: check to show, drag the handle to reorder. An unchecked link keeps its place.
    // The app uses a system List in edit mode with onMove, as for the rows. A tap on a line checks or unchecks it.
    function linksBody(row) {
      const list = el("div", { class: "list" });
      const sync = () => {
        row.links = row.order.filter((k) => row.links.includes(k));
        frame.set({ count: Library.empty(row) ? "Nothing to show yet" : "" });
        changed(row.id);
      };
      const entry = (key) =>
        el(
          "div",
          { class: "le-line", "data-id": key },
          el(
            "div",
            { class: "le-front le-link" },
            el("span", { class: "le-check", "aria-hidden": "true", html: row.links.includes(key) ? ICON.check : "" }),
            el(
              "button",
              {
                class: "le-main t-body",
                type: "button",
                role: "checkbox",
                "aria-checked": String(row.links.includes(key)),
              },
              Library.LINKS[key],
            ),
            grip(),
          ),
        );
      list.append(...row.order.map(entry));
      list.addEventListener("click", (e) => {
        const node = e.target.closest(".le-line");
        if (!node || e.target.closest(".le-handle")) return;
        const key = node.dataset.id;
        row.links = row.links.includes(key) ? row.links.filter((k) => k !== key) : [...row.links, key];
        const on = row.links.includes(key);
        node.querySelector(".le-check").innerHTML = on ? ICON.check : "";
        node.querySelector("[role=checkbox]").setAttribute("aria-checked", String(on));
        sync();
      });
      reorder(list, (ids) => {
        row.order = ids;
        sync();
      });
      return el(
        "section",
        { class: "section" },
        list,
        el("p", { class: "section-foot t-footnote" }, "Check a link to show it. Drag the handle to reorder."),
      );
    }

    // ---------- The filter level: the sheet of Search, over the items of the row ----------
    function filterBody(row) {
      let scope = null;
      const conds = row.conds;
      const results = (list) => Library.matching(row, list);
      const fx = Filters.make({
        conds,
        kind: "genre",
        count: results,
        // The reach of the row is computed once for each time the level opens.
        scope: () => (scope ??= Library.scopeOf(row)),
        // A switch that every item of the row meets, or none, filters nothing, so the row does not offer it.
        switches: [
          Filters.IPHONE,
          ...(row.kind === "favourites" ? [] : [Filters.FAV]),
          ...(row.kind === "heard" ? [] : [Filters.UNHEARD]),
        ],
        onChange: () => {
          changed(row.id);
          frame.set({ count: K.count(results(conds), "result") });
          fx.draw();
        },
      });
      frame.set({ count: K.count(results(conds), "result") });
      return { parts: fx.body(), after: () => fx.draw() };
    }

    // ---------- The frame ----------
    function show() {
      const row = level.id ? byId(level.id) : null;
      if (level.id && !row) return toList();
      if (level.t === "list")
        return frame.set({ title: "Edit Library", count: K.count(rows.length, "row"), onBack: null, body: listBody() });
      if (level.t === "add") return frame.set({ title: "Add row", count: "", onBack: toList, body: addBody() });
      if (level.t === "row")
        return frame.set({
          // A whole title with a long filter would fill several lines of the head.
          title: Library.heading(row),
          count: Library.empty(row) ? "Nothing to show yet" : "",
          onBack: toList,
          body: rowBody(row),
        });
      if (level.t === "choice")
        return frame.set({
          title: FIELDS[level.field].label,
          count: "",
          onBack: () => go({ t: "row", id: row.id }),
          body: choiceBody(row, level.field),
        });
      const filter = filterBody(row);
      frame.set({ title: "Filter", onBack: () => go({ t: "row", id: row.id }), body: filter.parts });
      filter.after();
    }

    // A tap in the list or on the tab selects a row: it is tinted on the tab, scrolled to the top, and opens its settings.
    function select(id) {
      sel = id;
      tab.select(id, { scroll: true });
      go({ t: "row", id });
    }

    tab.selecting(true);
    const handle = Frame.open(frame, {
      live: true,
      onClose: () => {
        tab.selecting(false);
        tab.select(null);
        onClose?.();
      },
    });
    show();
    if (start) {
      const first = rows.find((r) => r.kind === start) || rows[0];
      if (first) select(first.id);
    }
    return { select, close: handle.close };
  }

  return { open };
})();
