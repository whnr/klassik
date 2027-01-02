// The specimen island: a fake Dynamic Island labelled Specimen, and a cog beside it that opens the specimen menu.
// It belongs to the specimen, not to the app. The menu holds, top to bottom: the prototypes under review, the
// prototypes of this page, a divider, the states of this page and the states of every page.
// A state that needs a reload waits for the Apply button; every other state applies at once.
// Every state lives in the URL, so a link opens the same state. A page adds its states with K.states(rows).
// When Flo decides a prototype, its entry leaves the prototype registry; a state that stays moves to the states.
(() => {
  const { el, params, store } = K;
  const COG =
    '<svg viewBox="0 0 24 24" fill="currentColor" fill-rule="evenodd"><path d="M10.0 4.7L10.4 1.7L13.6 1.7L14.0 4.7L15.8 5.4L18.1 3.6L20.4 5.9L18.6 8.2L19.3 10.0L22.3 10.4L22.3 13.6L19.3 14.0L18.6 15.8L20.4 18.1L18.1 20.4L15.8 18.6L14.0 19.3L13.6 22.3L10.4 22.3L10.0 19.3L8.2 18.6L5.9 20.4L3.6 18.1L5.4 15.8L4.7 14.0L1.7 13.6L1.7 10.4L4.7 10.0L5.4 8.2L3.6 5.9L5.9 3.6L8.2 5.4ZM15.2 12a3.2 3.2 0 1 0-6.4 0 3.2 3.2 0 0 0 6.4 0Z"/></svg>';

  /* A row is one of:
     { label, param, options: { value: text } }   a menu; "" is the default and removes the parameter
     { label, param, on: value }                  a switch that sets param=value or removes it
     { label, get, set, options? }                a menu or a switch that keeps its state elsewhere
     { label, run }                               a button
     Optional: also(value) returns more parameters, null removes one; live(value) applies the change at once,
     without a reload; disabled() greys the row out. */
  const ACCENTS = { claret: "Claret", green: "Bottle green", plum: "Plum" };
  const EVERY_PAGE = () => [
    { label: "Dark", param: "theme", on: "dark", live: K.applyLook },
    { label: "Increase Contrast", param: "contrast", on: "high", live: K.applyLook },
    { label: "Accent", param: "accent", options: { "": ACCENTS.claret, green: ACCENTS.green, plum: ACCENTS.plum } },
    {
      label: "Text size",
      param: "size",
      options: Object.fromEntries(K.SIZES.map((s) => [s === "large" ? "" : s, s])),
      live: () => {
        K.applyLook();
        K.layoutChrome();
      },
    },
    { label: "Timeline on the left", param: "side", on: "left" },
    {
      label: "What plays",
      param: "playing",
      options: Object.fromEntries(Object.entries(K.QUEUES).map(([k, q]) => [k === "recording" ? "" : k, q.label])),
      also: () => {
        store("play", null);
        return {};
      },
    },
    {
      label: "Back and Forward",
      param: "way",
      options: K.isFirstPage()
        ? { "": "As you tap", none: "Nothing behind or ahead", ahead: "A page ahead", behind: "A page behind" }
        : { "": "As you tap", none: "No page ahead", ahead: "A page ahead" },
      // Only a page with a tab bar has Forward.
      disabled: () => !K.chrome.tabbar,
    },
    { label: "Player open", param: "overlay", on: "open" },
    // ADR 0061: the offline cause. Stay Offline is a setting of the device, so it lives in the session.
    {
      label: "Network",
      options: { "": "Online", network: "No network", server: "Server not answering", stay: "Stay Offline" },
      get: () => K.offline() || "",
      set: (value) => {
        store("offline.stay", value === "stay" || null);
        return { offline: value === "stay" ? null : value };
      },
    },
    { label: "No music on this iPhone", param: "iphone", on: "empty" },
    // Off and on again shows every closed tip again, as Show Tips Again in Settings does.
    {
      label: "Tips",
      get: () => params.get("tips") === "on",
      set: (on) => ({ tips: on ? "new" : null }),
    },
  ];

  const sections = { protos: [], pageProtos: [], page: [], every: [] };
  let menu = null;

  // The URL, not K.params: a page may change K.params for its links, and the menu shows what the link says.
  const linked = (name) => new URLSearchParams(location.search).get(name) || "";

  const value = (row) => (row.get ? row.get() : linked(row.param));
  // The changes that wait for Apply: each row with its chosen value.
  const waiting = new Map();
  const chosen = (row) => (waiting.has(row) ? waiting.get(row) : value(row));

  function write(states) {
    const url = new URL(location.href);
    for (const [k, v] of Object.entries(states)) {
      if (v === undefined) continue;
      if (v == null || v === "") {
        url.searchParams.delete(k);
        params.delete(k);
      } else {
        url.searchParams.set(k, v);
        params.set(k, v);
      }
    }
    // A state change replaces the page in the history, so Back still leaves the page.
    history.replaceState(history.state, "", url.href);
  }
  const own = (row, v) => (row.set ? row.set(v) : { [row.param]: v });

  // A live state applies at once. A state that needs a reload waits for Apply, so several changes cost one reload.
  function change(row, v) {
    if (row.live) {
      write({ ...own(row, v), ...row.also?.(v) });
      row.live(v);
    } else if ((v ?? "") === value(row)) waiting.delete(row);
    else waiting.set(row, v);
    refresh();
  }

  // What the reader chose wins over what another row brings along, whatever the order of the changes.
  function apply() {
    const brought = {};
    const picked = {};
    for (const [row, v] of waiting) {
      Object.assign(brought, row.also?.(v));
      Object.assign(picked, own(row, v));
    }
    write({ ...brought, ...picked });
    location.reload();
  }

  function control(row) {
    const id = "specimen-" + Math.random().toString(36).slice(2);
    const label = el("label", { for: id }, row.label);
    if (row.run)
      return el("div", { class: "specimen-row" }, el("button", { id, type: "button", onclick: row.run }, row.label));
    let input;
    if (row.options) {
      input = el("select", { id, autocomplete: "off", onchange: () => change(row, input.value) });
      const options = { ...row.options };
      // A link can name a value that the menu does not list; it shows as it is.
      if (!(value(row) in options)) options[value(row)] = value(row);
      for (const [v, text] of Object.entries(options)) input.append(el("option", { value: v }, text));
    } else {
      input = el("input", {
        id,
        type: "checkbox",
        autocomplete: "off",
        onchange: () => change(row, input.checked ? (row.on ?? true) : row.get ? false : null),
      });
    }
    const refresh = () => {
      if (row.options) input.value = chosen(row) ?? "";
      else input.checked = row.get ? Boolean(chosen(row)) : chosen(row) === row.on;
      input.disabled = Boolean(row.disabled?.());
    };
    const node = el("div", { class: "specimen-row" }, label, input);
    node.refresh = refresh;
    return node;
  }

  function draw() {
    if (!menu) return;
    const heads = {
      protos: "Prototypes",
      pageProtos: "Prototypes on this page",
      page: "This page",
      every: "Every page",
    };
    const part = (key) =>
      sections[key].length
        ? el(
            "section",
            { "data-section": key },
            el("h2", {}, heads[key]),
            ...sections[key].map((row) => (row.node ||= control(row))),
          )
        : null;
    const above = [part("protos"), part("pageProtos")].filter(Boolean);
    menu
      .querySelector(".specimen-rows")
      .replaceChildren(...[...above, above.length ? el("hr") : null, part("page"), part("every")].filter(Boolean));
    refresh();
  }
  function refresh() {
    if (!menu) return;
    for (const row of menu.querySelectorAll(".specimen-row")) row.refresh?.();
    menu.querySelector(".specimen-apply").disabled = !waiting.size;
  }

  /** Mounts the island and the menu. prototypes is the registry of prototypes under review. */
  function mount(prototypes) {
    const here = document.documentElement.dataset.page;
    for (const [name, p] of Object.entries(prototypes)) {
      if (p.pages && !p.pages.includes(here)) continue;
      const row = {
        label: p.label,
        param: name,
        ...(p.options ? { options: { "": "Decided", ...p.options } } : { on: "on" }),
      };
      (p.pages ? sections.pageProtos : sections.protos).push(row);
    }
    sections.every = EVERY_PAGE();
    menu = el(
      "div",
      { id: "specimen-menu", class: "specimen-menu", popover: "auto", "aria-label": "Specimen" },
      el("div", { class: "specimen-rows" }),
      el("button", { class: "specimen-apply", type: "button", onclick: apply }, "Apply"),
    );
    const cog = el("button", {
      class: "specimen-cog",
      type: "button",
      popovertarget: "specimen-menu",
      "aria-label": "Specimen",
      html: COG,
    });
    // The menu hangs under the cog. Its values can change without a reload, so it reads them as it opens.
    menu.addEventListener("beforetoggle", (e) => {
      if (e.newState !== "open") return;
      refresh();
      const box = cog.getBoundingClientRect();
      menu.style.top = `${box.bottom + 8}px`;
    });
    document.body.append(
      el(
        "div",
        { class: "specimen-island", role: "group", "aria-label": "Specimen" },
        el("div", { class: "specimen-pill" }, "Specimen"),
        cog,
      ),
      menu,
    );
    draw();
  }

  /** Adds rows to the menu. A row with proto: true is a prototype of this page. */
  function states(rows) {
    if (K.embedded) return;
    for (const row of rows) (row.proto ? sections.pageProtos : sections.page).push(row);
    draw();
  }

  K.island = { mount, refresh };
  K.states = states;
})();
