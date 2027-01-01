// The tips. A tip belongs to a control, not to a page: it shows the first time that its control is on the screen, and it
// stands at that control. K.tip(name, { anchor }) offers a tip; `anchor` returns the control, or null while it is away.
// The timeline offers its own tip on every page. An offer waits until the control stands still in full view.
// ?tip=<name> opens one tip, also after it was closed. ?tips=on turns the tips on and links carry it on, as Onboarding
// does. ?tips=new also forgets the tips that have shown; K.newTips() does the same for a page that starts the route.
//
// The standard iOS popover uses its own glass, text colours, arrow and round corners.
// A tap outside the bubble closes it and reaches nothing else. The bubble leaves Back and Forward clear.
// The Chronology tip keeps the full line and heading clear. It stands beside the line if neither end has room.
// If no side holds the full text, the text scrolls.
//
// TipKit decides when a tip shows; the specimen only mocks its rules:
// - Each tip counts one display (MaxDisplayCount 1). After that it never comes back, closed or not.
// - The screen shows one tip at a time (TipGroup). The timeline goes first; the tip of the page then waits for the next
//   opening. When music starts under an open tip, the timeline tip follows it.
// - The tip on the back button waits for a page without another tip, from the third page of a tab on. The page keeps its
//   place: the bubble lies over it, under Back, and moves no row. iOS gives no anchor for its own back button, and a
//   popover of a toolbar button can cover that button. So the page below the bar holds the popover at the place of Back.
// - A tip never covers its control. At the largest text sizes its text scrolls.
// - VoiceOver reads the title and the text as one element, then the button Close Tip.
(() => {
  const { el, params, store, chrome } = K;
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
      title: "Put Your Recording First",
      text: "Touch and hold a recording to make it a favourite. Favourites lead the list.",
    },
    timeline: {
      side: "beside",
      title: "The Music at Your Fingertips",
      text: "The timeline runs along the edge while you listen. Tap a movement to play it, or drag to find a moment.",
    },
    note: {
      side: "below",
      title: "Add a Listening Note",
      text: "Put this moment into your own words. Tap its time later to hear it again.",
    },
    lines: {
      side: "above",
      title: "Each Line Is a Life",
      text: "Glide a finger across, and the names appear. Let go to stay with that composer.",
    },
    rows: {
      side: "below",
      title: "Make the Library Your Own",
      text: "Tap Edit to choose what you see here, and in which order.",
    },
    filters: {
      side: "below",
      title: "Find the One You Have in Mind",
      text: "Open Filters to join a composer, a conductor or a genre. Each one brings you closer.",
    },
    back: {
      side: "below",
      title: "Hold Back to Go Further",
      text: "Touch and hold the back button to jump to any page behind this one.",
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
    const timeline = chrome.timeline?.querySelector(".bar")?.getBoundingClientRect();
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

  // Back comes last. The tip of the page holds it back also while its control is still out of view.
  const rank = ({ name }) => (name === "timeline" ? 0 : name === "back" ? 2 : 1);
  const heldBack = () =>
    offers.some((o) => o.name !== "back" && !o.frame && !(o.name in seen()) && (o.name !== "timeline" || boxOf(o)));

  function look() {
    if (open || params.get("tips") !== "on") return;
    const order = [...offers].sort((a, b) => rank(a) - rank(b));
    for (const offer of order) {
      if (named ? offer.name !== named : offer.name in seen()) continue;
      if (!named && offer.name === "back" && heldBack()) continue;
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
    const { title, text } = TIPS[name];
    store("tips", { ...seen(), [name]: true });
    // The timeline goes first; the other tips of this opening wait for the next one. Back waits after any tip.
    offers = named || name === "timeline" ? [] : offers.filter((o) => o !== offer && o.name !== "back");
    named = null;
    const node = el(
      "div",
      { class: "tip bubble", role: "note", "data-tip": name },
      el("span", { class: "tip-arrow", "aria-hidden": "true" }),
      el(
        "div",
        { class: "tip-body" },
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
    const hold = el("div", { class: "tip-hold", onclick: close });
    document.body.append(hold);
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
    const nav = document.querySelector(".nav");
    if (nav?.querySelector(".back, .forward") && offer.name !== "rows") {
      area.top = Math.max(area.top, nav.getBoundingClientRect().bottom);
    }
    if (offer.name === "lines") area.top = Math.max(area.top, box.node.closest(".chart").getBoundingClientRect().top);
    // The bubble starts at the edge of Back, so that its arrow reaches the button.
    if (offer.name === "back") area.left = Math.min(area.left, box.left);
    const style = node.style;
    const set = (values) => {
      for (const [k, v] of Object.entries(values)) style.setProperty(k, typeof v === "number" ? `${v}px` : v);
    };
    const arrow = 10;
    let side = TIPS[offer.name].side;
    if (side === "beside") {
      // The playing movement, which the arrow points at.
      const now = [...box.node.querySelectorAll(".seg")][K.P.index]?.getBoundingClientRect() || box;
      const left = params.get("side") === "left";
      // The bubble leaves room for its arrow between itself and the timeline.
      area[left ? "left" : "right"] += left ? arrow : -arrow;
      const width = Math.min(320, area.right - area.left);
      set({ width, "max-height": area.bottom - area.top });
      const height = node.offsetHeight;
      const y = Math.min(Math.max((now.top + now.bottom) / 2, area.top + 28), area.bottom - 28);
      const top = Math.min(Math.max(area.top, y - height / 2), area.bottom - height);
      set({ left: left ? area.left : area.right - width, top, "--arrow": y - top });
      node.dataset.side = left ? "left" : "right";
      return;
    }
    const width = Math.min(350, area.right - area.left);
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
    set({ "max-height": Math.floor(room[side]) });
    const x = (Math.max(box.left, area.left) + Math.min(box.right, area.right)) / 2;
    const left = Math.min(Math.max(area.left, x - width / 2), area.right - width);
    const top = side === "above" ? Math.max(area.top, box.top - arrow - node.offsetHeight) : box.bottom + arrow;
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
  if (params.get("tips") === "on") {
    K.tip("timeline", { anchor: () => chrome.timeline });
    // The second page of a tab has one page behind it, and a tap reaches that. A link that names the tip opens it anyway.
    const reachesFurther = () => only === "back" || K.way.depth() > 1;
    K.tip("back", { anchor: () => (reachesFurther() ? document.querySelector(".nav .back:not(.dimmed)") : null) });
  }
})();
