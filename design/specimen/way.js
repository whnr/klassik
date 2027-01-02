// The way through the pages of a tab: the pages behind this one, this page, and the pages that Back left. It draws the
// forward button beside the back button.
// - Back, a swipe back and a tap on the current tab keep the pages that they leave. Forward brings them again, one
//   page at a time, in their order.
// - Opening any other page ends that: the pages that Back left go.
// - Each tab has its own way, and a change of tab changes none of them.
// - Back and Forward always stand side by side, as in Safari. The one that has no page to go to shows dimmed, and a tap
//   on it does nothing. So each has one place on all pages, and no button comes or goes while a page moves.
// - iOS still blurs Back for a moment on the step to or from the first page of a tab. That is no part of the design.
// - VoiceOver reads "Forward", then the title of the page: "Forward, Symphony No. 5, button". It comes after Back. With
//   no page ahead it reads "Forward, dimmed, button".
// - Touch and hold on Back lists the pages behind, the nearest first. MOCK: iOS draws the real menu, on pushed pages
//   only. Forward and the Back of a first page have none.
// - The page opens at its top, as every opened page does. It is a new copy, not the old one kept in memory.
// - The way ends with the app. A new start shows no Forward.
// - The player and the sheets have no Forward. A page that opens from the player ends the pages that Back left.
(() => {
  const { el, store, ICON } = K;
  // The browser has one history for all tabs, so each tab keeps its way in the session. history.state holds the
  // place of an entry on its way, so the browser's own Back and Forward move along it too.
  let tab = null;
  let nav = null;
  let way = null;
  let left = false;
  // The touch that opens the menu of Back.
  const HOLD_MS = 500;

  const clean = (link) => {
    const url = new URL(link, location.href);
    url.searchParams.delete("overlay");
    // A state of the specimen menu belongs to the link that names it, not to the page on the way.
    url.searchParams.delete("way");
    return url.href;
  };
  const save = () => store("way." + tab, way);
  const next = () => (left ? null : way?.pages[way.at + 1]) || null;

  function arrive() {
    left = false;
    way = store("way." + tab) || { at: -1, pages: [] };
    const kept = store("way.kept") === tab && way.pages[way.at];
    const known = history.state?.way;
    // Back can use the browser's history only when the entry before this one is the page before it on this way.
    let direct = history.state?.direct || false;
    if (known != null && way.pages[known]) way.at = known;
    else if (!kept) {
      way.pages = [...way.pages.slice(0, way.at + 1), {}];
      way.at = way.pages.length - 1;
      direct = store("way.last") === tab;
    }
    way.pages[way.at] = { ...way.pages[way.at], href: clean(location.href) };
    // The state of the specimen menu sets the pages ahead once. From then on, taps change them as on every page.
    const posed = K.params.get("way");
    if (posed !== (history.state?.posed ?? null)) {
      // A first page that no page led to starts a new way.
      if (!nav.querySelector(".back:not(.dimmed)")) way = { at: 0, pages: [way.pages[way.at]] };
      way.pages = [...way.pages.slice(0, way.at + 1), ...(posed === "ahead" ? [sample()] : [])];
    }
    history.replaceState({ ...history.state, way: way.at, direct, posed }, "");
    store("way.kept", null);
    store("way.last", tab);
    save();
    draw();
  }

  /** The page that the menu state "A page ahead" puts there. */
  function sample() {
    const onWork = document.documentElement.dataset.page === "work";
    const link = K.href(onWork ? "person.html" : "work.html", { tab, back: K.chrome.title });
    return {
      href: new URL(link, location.href).href,
      title: onWork ? "Ludwig van Beethoven" : "Symphony No. 5 in C minor, Op. 67",
    };
  }

  // The title that the forward button of the page behind this one reads out.
  function name() {
    const title = document.querySelector(".page-head h1")?.textContent.trim() || K.chrome.title;
    if (title) way.pages[way.at].title = title;
    save();
  }

  // Moves along the way without ending it. The caller opens the page.
  function move(change) {
    name();
    change();
    left = true;
    store("way.kept", tab);
    save();
  }

  function forward() {
    const page = next();
    if (!page) return;
    move(() => way.at++);
    // The browser goes forward itself when it can. Its own swipes then stay in step with the button.
    const entries = window.navigation?.entries() || [];
    const entry = entries[(window.navigation?.currentEntry?.index ?? -2) + 1];
    if (entry?.url && clean(entry.url) === page.href) history.forward();
    else location.href = page.href;
  }

  /** Opens the page before this one when the browser's history does not hold it next. Returns false otherwise. */
  function back() {
    if (left || way.at < 1 || history.state?.direct) return false;
    move(() => way.at--);
    location.href = way.pages[way.at].href;
    return true;
  }

  /** The caller opens the first page of the tab; the pages after it stay on the way. */
  function toRoot(link) {
    move(() => {
      const root = clean(link);
      const path = (href) => new URL(href).pathname;
      if (path(way.pages[0].href) !== path(root)) way.pages.unshift({ href: root });
      way.at = 0;
    });
  }

  function draw() {
    nav.querySelector(".forward")?.remove();
    nav.querySelector(".back.dimmed")?.remove();
    const page = next();
    let back = nav.querySelector(".back");
    // The prototype: a first page with nothing behind or ahead shows no buttons.
    if (!back && !page && K.params.get("firstpage") === "none") return;
    if (!back) {
      back = el("button", { class: "back dimmed", disabled: true, "aria-label": "Back", html: ICON.back });
      nav.prepend(back);
    }
    back.after(
      el("button", {
        class: page ? "forward" : "forward dimmed",
        disabled: !page,
        onclick: forward,
        "aria-label": page?.title ? `Forward, ${page.title}` : "Forward",
        html: ICON.back,
      }),
    );
  }

  /** The pages behind this one, the nearest first. A page that a link opened knows only the label of its Back. */
  function behind(back) {
    if (way.at < 1) return [{ title: back.getAttribute("aria-label"), go: () => back.click() }];
    const to = (at) => () => {
      move(() => (way.at = at));
      location.href = way.pages[at].href;
    };
    return way.pages
      .slice(0, way.at)
      .map((page, at) => ({ title: page.title || "Back", go: to(at) }))
      .reverse();
  }

  // The menu has the look of the page menu and hangs under Back.
  function openMenu(back) {
    const box = back.getBoundingClientRect();
    const close = () => {
      scrim.remove();
      panel.remove();
    };
    const scrim = el("div", { class: "menu-scrim", onclick: close });
    const panel = el(
      "div",
      { class: "menu-panel leading glass", role: "menu", "aria-label": "Back" },
      ...behind(back).map(({ title, go }) =>
        el(
          "button",
          {
            class: "menu-item",
            role: "menuitem",
            onclick: () => {
              close();
              go();
            },
          },
          el("span", { class: "menu-text t-body" }, title),
        ),
      ),
    );
    panel.style.top = `${box.bottom + 8}px`;
    panel.style.left = `${Math.max(8, box.left)}px`;
    panel.style.maxHeight = `${innerHeight - box.bottom - 16}px`;
    document.body.append(scrim, panel);
  }

  function holdable(back) {
    let timer = 0;
    let held = false;
    back.addEventListener("pointerdown", () => {
      held = false;
      timer = setTimeout(() => {
        held = true;
        openMenu(back);
      }, HOLD_MS);
    });
    for (const end of ["pointerup", "pointercancel", "pointerleave"])
      back.addEventListener(end, () => clearTimeout(timer));
    back.addEventListener("contextmenu", (e) => e.preventDefault());
    // The finger that lifts after the hold is no tap on Back.
    nav.addEventListener(
      "click",
      (e) => {
        if (!held || !back.contains(e.target)) return;
        held = false;
        e.stopPropagation();
      },
      { capture: true },
    );
  }

  /** Draws the buttons in the bar of a page and keeps the way of its tab. */
  function mount(bar, place, first) {
    nav = bar;
    tab = place;
    const back = nav.querySelector(".back");
    if (back && !first) holdable(back);
    arrive();
    addEventListener("pagehide", () => left || name());
    addEventListener("pageshow", (e) => e.persisted && arrive());
  }

  /** The number of pages behind this one. */
  const depth = () => way?.at ?? 0;

  K.way = { mount, next, forward, back, toRoot, depth };
})();
