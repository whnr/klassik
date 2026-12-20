// The specimen island: a fake Dynamic Island labelled Specimen, and a cog beside it that opens the specimen menu.
// It belongs to the specimen, not to the app. The menu holds, top to bottom: the prototypes under review, the
// prototypes of this page, a divider, the states of this page and the states of every page.
// Every state lives in the URL, so a link opens the same state. A page adds its states with K.states(rows).
// When Flo decides a prototype, its entry leaves the prototype registry; a state that stays moves to the states.
(() => {
  const { el, params, store } = K;

  /* A row is one of:
     { label, param, options: { value: text } }   a menu; "" is the default and removes the parameter
     { label, param, on: value }                  a switch that sets param=value or removes it
     { label, get, set, options? }                a menu or a switch that keeps its state elsewhere
     { label, run }                               a button
     Optional: also(value) returns more parameters, null removes one; live(value) applies the change without a
     reload; disabled() greys the row out. */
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
    { label: "Player look", param: "player", options: { "": "Cover room", hall: "Hall" } },
    {
      label: "What plays",
      param: "playing",
      options: Object.fromEntries(Object.entries(K.QUEUES).map(([k, q]) => [k === "recording" ? "" : k, q.label])),
      also: () => {
        store("play", null);
        return {};
      },
    },
    // The overlay poses of the player, for review without a finger.
    {
      label: "Player",
      param: "overlay",
      options: { "": "Closed", opening: "Sliding up", open: "Open", closing: "Sliding down" },
    },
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
    // The Library pages tag the real lyricists and the arranger of four works when the link names no sample.
    {
      label: "Sample tags",
      param: "library",
      options: { "": "Page default", tagged: "Lyricists added", case: "Lower-case variants", plain: "No subRoles" },
    },
  ];

  const sections = { protos: [], pageProtos: [], page: [], every: [] };
  let menu = null;

  // The URL, not K.params: a page may change K.params for its links, and the menu shows what the link says.
  const linked = (name) => new URLSearchParams(location.search).get(name) || "";

  function change(row, value) {
    const set = row.set ? row.set(value) : { [row.param]: value };
    Object.assign(set, row.also?.(value));
    const url = new URL(location.href);
    for (const [k, v] of Object.entries(set)) {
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
    history.replaceState(null, "", url.href);
    if (row.live) row.live(value);
    else location.reload();
  }

  function control(row) {
    const id = "specimen-" + Math.random().toString(36).slice(2);
    const label = el("label", { for: id }, row.label);
    if (row.run)
      return el("div", { class: "specimen-row" }, el("button", { id, type: "button", onclick: row.run }, row.label));
    const value = () => (row.get ? row.get() : linked(row.param));
    let input;
    if (row.options) {
      input = el("select", { id, autocomplete: "off", onchange: () => change(row, input.value) });
      const options = { ...row.options };
      // A link can name a value that the menu does not list; it shows as it is.
      if (!(value() in options)) options[value()] = value();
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
      if (row.options) input.value = value();
      else input.checked = row.get ? Boolean(value()) : value() === row.on;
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
    menu.replaceChildren(...[...above, above.length ? el("hr") : null, part("page"), part("every")].filter(Boolean));
    refresh();
  }
  function refresh() {
    for (const row of menu?.querySelectorAll(".specimen-row") || []) row.refresh?.();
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
    menu = el("div", { id: "specimen-menu", class: "specimen-menu", popover: "auto", "aria-label": "Specimen" });
    const cog = el("button", {
      class: "specimen-cog",
      type: "button",
      popovertarget: "specimen-menu",
      "aria-label": "Specimen",
      html: K.ICON.settings,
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
