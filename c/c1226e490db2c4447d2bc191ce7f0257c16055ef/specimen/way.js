// The way through the pages of a tab: the pages behind this one, this page, and the pages that Back left. It draws the
// forward button beside the back button.
// - Back, a swipe back and a tap on the current tab keep the pages that they leave. Forward brings them again, one
//   page at a time, in their order.
// - Opening any other page ends that: the pages that Back left go.
// - Each tab has its own way, and a change of tab changes none of them.
// - The button shows only while there is a page to go forward to. It never shows dimmed.
// - The first page of a tab has no Back. While Forward shows there, a dimmed Back holds its place, as in Safari. So
//   Forward has one place on all pages, and one tap too many on Back does not go forward.
// - VoiceOver reads "Forward", then the title of the page: "Forward, Symphony No. 5, button". It comes after Back.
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

  const clean = (link) => {
    const url = new URL(link, location.href);
    url.searchParams.delete("overlay");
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
    history.replaceState({ ...history.state, way: way.at, direct }, "");
    store("way.kept", null);
    store("way.last", tab);
    save();
    draw();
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
    if (!page) return;
    const button = el("button", {
      class: "forward",
      onclick: forward,
      "aria-label": page.title ? `Forward, ${page.title}` : "Forward",
      html: ICON.back,
    });
    const back = nav.querySelector(".back");
    if (back) back.after(button);
    else
      nav.prepend(
        el("button", { class: "back dimmed", disabled: true, "aria-label": "Back", html: ICON.back }),
        button,
      );
  }

  /** Draws the button in the bar of a page and keeps the way of its tab. */
  function mount(bar, place) {
    nav = bar;
    tab = place;
    arrive();
    addEventListener("pagehide", () => left || name());
    addEventListener("pageshow", (e) => e.persisted && arrive());
  }

  /** The number of pages behind this one. */
  const depth = () => way?.at ?? 0;

  K.way = { mount, next, forward, back, toRoot, depth };
})();
