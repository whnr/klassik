// The tips. A tip belongs to a control, not to a page: it shows the first time that its control is on the screen, and it
// stands at that control. K.tip(name, { anchor }) offers a tip; `anchor` returns the control, or null while it is away.
// The timeline offers its own tip on every page. An offer waits until the control stands still in full view.
// ?tip=<name> opens one tip, also after it was closed. ?tips=on turns the tips on and links carry it on, as Onboarding
// does. ?tips=new also forgets the tips that have shown; K.newTips() does the same for a page that starts the route.
//
// Two looks are under review (?tiplook=):
// - bubble: a glass bubble with an arrow that points at the control. The app uses the system popover, and the
//   system places the popover. By default iOS holds the page behind it: the first tap outside the bubble closes it and
//   reaches nothing else.
// - card: a glass card without an arrow, across the page beside the control. The app uses TipView in an overlay with
//   .glassEffect(.regular.tint(accent), in: .rect(cornerRadius:)). The page stays usable; the card goes when its control
//   leaves the screen. The symbol names the control, because no arrow points at it.
// The system bubble uses its own glass, text colours, arrow and corners. The card alone takes the accent as its tint.
// The Chronology tip keeps the full line and heading clear. It stands beside the line if neither end has room.
// If no side holds the full text, the text scrolls.
//
// TipKit decides when a tip shows; the specimen only mocks its rules:
// - Each tip counts one display (MaxDisplayCount 1). After that it never comes back, closed or not.
// - The screen shows one tip at a time (TipGroup). The timeline goes first; the tip of the page then waits for the next
//   opening. When music starts under an open tip, the timeline tip follows it.
// - The tip on the back button waits for a page without another tip.
// - A tip never covers its control. At the largest text sizes its text scrolls.
// - VoiceOver reads the title and the text as one element, then the button Close Tip. The symbol is silent.
// The symbols stand for SF Symbols, except the fermata, which is the favourite mark of the app.
(() => {
  const { el, params, store, ICON, chrome } = K;
  const glyph = (body) =>
    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;
  const CLOSE =
    '<svg viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="m1.5 1.5 9 9M10.5 1.5l-9 9"/></svg>';

  // `side` is where the tip stands when there is room: above or below its control, or beside the timeline.
  const TIPS = {
    favourite: {
      side: "below",
      title: "A Fermata for Your Favourites",
      text: "Tap it beside a name or a title. Then view your favourites in the Library.",
    },
    recordings: {
      side: "above",
      symbol: glyph('<path d="M12 19V5M6 11l6-6 6 6"/>'),
      title: "Put Your Recording First",
      text: "Touch and hold a recording to make it a favourite. Favourites lead the list.",
    },
    timeline: {
      side: "beside",
      symbol: glyph('<rect x="5.5" y="2.5" width="13" height="19" rx="3"/><path d="M15.2 6.5v5M15.2 14.5v3"/>'),
      title: "The Music at Your Fingertips",
      text: "The timeline runs along the edge while you listen. Tap a movement to play it, or drag to find a moment.",
    },
    note: {
      side: "below",
      symbol: glyph('<path d="M4 5h16v11H11l-4 4v-4H4zM8 9h8M8 12h5"/>'),
      title: "Add a Listening Note",
      text: "Put this moment into your own words. Tap its time later to hear it again.",
    },
    lines: {
      side: "above",
      symbol: ICON.chronology,
      title: "Each Line Is a Life",
      text: "Glide a finger across, and the names appear. Let go to stay with that composer.",
    },
    rows: {
      side: "below",
      symbol: ICON.library,
      title: "Make the Library Your Own",
      text: "Tap Edit to choose what you see here, and in which order.",
    },
    filters: {
      side: "below",
      symbol: glyph('<path d="M4 7h16M7 12h10M10 17h4"/>'),
      title: "Find the One You Have in Mind",
      text: "Open Filters to join a composer, a conductor or a genre. Each one brings you closer.",
    },
  };

  // The player stands in a frame over the page. Its tip stands on the page around it, so one place knows what is open.
  if (K.embedded) {
    const host = window.parent.Tips;
    K.tip = (name, { anchor }) => host?.offer(name, anchor, window.frameElement);
    K.newTips = () => {};
    K.tipOpen = () => Boolean(host?.isOpen());
    return;
  }

  const only = TIPS[params.get("tip")] ? params.get("tip") : null;
  if (params.get("tips") === "new" || only) {
    store("tips", only ? { ...store("tips"), [only]: undefined } : null);
    params.set("tips", "on");
  }
  if (params.get("tips") === "on" && !only) {
    // A reload shows no tip twice, so the URL forgets that the link asked for new tips.
    const url = new URL(location.href);
    url.searchParams.set("tips", "on");
    history.replaceState(history.state, "", url.href);
  }

  // Points of a long row that stay free of the tip.
  const KEEP = 140;
  const css = (name) => parseFloat(getComputedStyle(document.documentElement).getPropertyValue(name)) || 0;
  const card = () => params.get("tiplook") === "card";
  const seen = () => store("tips") || {};
  let offers = [];
  let open = null;
  let watching = 0;
  // A link that names a tip shows that one and no other.
  let named = only;

  /** The box of a control on the screen, or null when it is away or covered. */
  function boxOf(offer) {
    const node = offer.anchor();
    if (!node?.isConnected) return null;
    const box = node.getBoundingClientRect();
    if (!box.width) return null;
    const shift = offer.frame ? offer.frame.getBoundingClientRect().top : 0;
    const chart = offer.name === "lines" ? node.closest(".chart")?.getBoundingClientRect() : null;
    const top = (chart ? Math.max(box.top, chart.top) : box.top) + shift;
    const bottom = (chart ? Math.min(box.bottom, chart.bottom) : Math.min(box.bottom, box.top + KEEP)) + shift;
    return { left: box.left, right: box.right, top, bottom, node };
  }
  const free = () => {
    // The touch area of the timeline is wider than its bar and lies over the page, so the close button of a card stands
    // beside it. A bubble holds the page and may reach the bar.
    const timeline = (card() ? chrome.timeline : chrome.timeline?.querySelector(".bar"))?.getBoundingClientRect();
    const left = params.get("side") === "left";
    const gap = css("--space-xs");
    const tops = [".tabbar", ".edge-pill"].map((s) => document.querySelector(s)?.getBoundingClientRect().top);
    return {
      top: document.querySelector(".specimen-island")?.getBoundingClientRect().bottom || 0,
      bottom: Math.min(innerHeight, ...tops.filter(Boolean)) - css("--space-s"),
      left: timeline && left ? timeline.right + gap : css("--space-m"),
      right: timeline && !left ? timeline.left - gap : innerWidth - css("--space-m"),
    };
  };
  /** Whether the control is in full view: on the screen, and nothing lies over its middle. */
  function inView(offer, box) {
    if (box.top < 0 || box.bottom > free().bottom + 1) return false;
    const x = Math.min(innerWidth - 1, Math.max(0, (box.left + box.right) / 2));
    const y = (box.top + box.bottom) / 2;
    const hits = document.elementsFromPoint(x, y).filter((n) => !n.closest(".tip-hold, .tip, .timeline"));
    if (offer.name === "timeline") return true;
    if (!offer.frame) return hits[0] === box.node || box.node.contains(hits[0]) || sameChart(hits[0], box.node);
    const shift = offer.frame.getBoundingClientRect().top;
    const hit = offer.frame.contentDocument.elementFromPoint(x, y - shift);
    return hits[0] === offer.frame && box.node.contains(hit);
  }
  // The middle of a thin line of the chart can lie under another mark of the same chart.
  const sameChart = (hit, node) => Boolean(node.closest(".chart")?.contains(hit));

  // Specimen only: a link that names a tip brings its control into view. The app waits for the listener.
  function bringIntoView(offer, box) {
    const wanted = TIPS[offer.name].side === "above" ? free().bottom - KEEP - 8 : 120;
    const scroll = box.node.closest(".scroll");
    if (scroll) scroll.scrollTop += box.top - wanted;
  }

  function look() {
    if (open || params.get("tips") !== "on") return;
    const order = [...offers].sort((a, b) => (b.name === "timeline") - (a.name === "timeline"));
    for (const offer of order) {
      if (named ? offer.name !== named : offer.name in seen()) continue;
      const box = boxOf(offer);
      if (!box) continue;
      if (!inView(offer, box)) {
        if (named) bringIntoView(offer, box);
        continue;
      }
      // Pages, sheets and lines move in; the tip waits until its control rests.
      const place = `${box.left} ${box.top}`;
      if (offer.place !== place) {
        offer.place = place;
        continue;
      }
      show(offer);
      return;
    }
  }
  const watch = () => {
    if (watching) return;
    watching = setInterval(() => {
      offers = offers.filter((o) => (named || !(o.name in seen())) && (!o.frame || o.frame.isConnected));
      look();
    }, 150);
  };

  function close() {
    if (!open) return;
    const { node, hold } = open;
    open = null;
    hold?.remove();
    node.classList.add("closing");
    K.leaveInPlace(node);
  }

  function show(offer) {
    const { name } = offer;
    const { symbol, title, text } = TIPS[name];
    store("tips", { ...seen(), [name]: true });
    // The timeline goes first; the other tips of this opening wait for the next one.
    offers = named || name === "timeline" ? [] : offers.filter((o) => o !== offer);
    named = null;
    let mark = null;
    if (card()) {
      mark = el("span", { class: "tip-mark t-headline", "aria-hidden": "true", html: symbol || "" });
      if (!symbol) mark.append(K.fermata(true));
    }
    const node = el(
      "div",
      { class: `tip ${card() ? "card" : "bubble"}`, role: "note", "data-tip": name },
      el("span", { class: "tip-arrow", "aria-hidden": "true" }),
      el(
        "div",
        { class: "tip-body" },
        mark,
        el(
          "div",
          { class: "tip-text" },
          el("p", { class: "t-headline" }, title),
          el("p", { class: "t-subheadline" }, text),
        ),
        el("button", {
          class: "tip-close t-footnote",
          type: "button",
          "aria-label": "Close Tip",
          html: CLOSE,
          onclick: close,
        }),
      ),
    );
    // The popover holds the page: a tap outside it closes it and does nothing else.
    const hold = card() ? null : el("div", { class: "tip-hold", onclick: close });
    if (hold) document.body.append(hold);
    // A card of the page goes under the player; the tips of the timeline and the player lie over it.
    if (offer.frame || name === "timeline") node.classList.add("over");
    document.body.append(node);
    open = { node, hold, offer, under: Boolean(chrome.overlay?.isOpen()) };
    place();
    node.animate(
      reduced() ? { opacity: [0, 1] } : { opacity: [0, 1], transform: ["scale(0.9)", "none"] },
      K.motion("inPlace"),
    );
    follow();
  }
  const reduced = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

  // The tip keeps its place at the control while the page moves, and goes with it.
  function follow() {
    if (!open) return;
    const { offer, under } = open;
    const box = boxOf(offer);
    if (!box || !inView(offer, box) || under !== Boolean(chrome.overlay?.isOpen())) return close();
    place(box);
    requestAnimationFrame(follow);
  }

  function place(box = boxOf(open.offer)) {
    const { node, offer } = open;
    const area = free();
    if (offer.name === "lines") area.top = Math.max(area.top, box.node.closest(".chart").getBoundingClientRect().top);
    const style = node.style;
    const set = (values) => {
      for (const [k, v] of Object.entries(values)) style.setProperty(k, typeof v === "number" ? `${v}px` : v);
    };
    const arrow = card() ? css("--space-s") : 10;
    let side = TIPS[offer.name].side;
    if (side === "beside") {
      // The playing movement, which the arrow points at.
      const now = [...box.node.querySelectorAll(".seg")][K.P.index]?.getBoundingClientRect() || box;
      const left = params.get("side") === "left";
      // The bubble leaves room for its arrow between itself and the timeline.
      if (!card()) area[left ? "left" : "right"] += left ? arrow : -arrow;
      const width = Math.min(card() ? 1000 : 320, area.right - area.left);
      set({ width, "max-height": area.bottom - area.top });
      const height = node.offsetHeight;
      const y = Math.min(Math.max((now.top + now.bottom) / 2, area.top + 28), area.bottom - 28);
      const top = card() ? area.bottom - height : Math.min(Math.max(area.top, y - height / 2), area.bottom - height);
      set({ left: left ? area.left : area.right - width, top, "--arrow": y - top });
      node.dataset.side = left ? "left" : "right";
      return;
    }
    const width = Math.min(card() ? 1000 : 350, area.right - area.left);
    set({ width, "max-height": "none" });
    const room = { above: box.top - arrow - area.top, below: area.bottom - box.bottom - arrow };
    const other = side === "above" ? "below" : "above";
    if (offer.name === "lines" && Math.max(room.above, room.below) < node.offsetHeight) {
      const leftRoom = box.left - area.left - arrow;
      const rightRoom = area.right - box.right - arrow;
      const beside = Math.max(leftRoom, rightRoom);
      const left = leftRoom > rightRoom;
      const y = (box.top + box.bottom) / 2;
      const height = 2 * Math.min(y - area.top, area.bottom - y);
      if (beside >= Math.min(node.offsetHeight, (area.right - area.left) / 2) && height > 0) {
        set({ width: Math.min(width, beside), "max-height": height });
        const top = y - node.offsetHeight / 2;
        set({ left: left ? box.left - arrow - node.offsetWidth : box.right + arrow, top, "--arrow": y - top });
        node.dataset.side = left ? "right" : "left";
        return;
      }
    }
    if (room[side] < node.offsetHeight && room[other] > room[side]) side = other;
    set({ "max-height": room[side] });
    const x = (Math.max(box.left, area.left) + Math.min(box.right, area.right)) / 2;
    const left = Math.min(Math.max(area.left, x - width / 2), area.right - width);
    const top = side === "above" ? box.top - arrow - node.offsetHeight : box.bottom + arrow;
    set({ left, top, "--arrow": Math.min(Math.max(x - left, 34), width - 34) });
    node.dataset.side = side;
  }

  window.Tips = {
    offer(name, anchor, frame = null) {
      offers = [...offers.filter((o) => o.name !== name), { name, anchor, frame }];
      watch();
    },
    close,
    isOpen: () => Boolean(open),
  };
  K.tip = (name, { anchor }) => window.Tips.offer(name, anchor);
  K.tipOpen = window.Tips.isOpen;
  K.newTips = () => {
    store("tips", null);
    params.set("tips", "on");
  };
  if (params.get("tips") === "on") K.tip("timeline", { anchor: () => chrome.timeline });
})();
