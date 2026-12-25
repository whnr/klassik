// The page tips. A page shows one tip the first time it opens; the close button closes it for good.
// K.tip(page, { key }) returns the tip of a page, or null when that page has shown it already. `key` names
// what the page shows, such as the composer: another composer page shows no second tip.
// ?tips=on shows the tips and links carry it on, as Onboarding does. ?tips=new also forgets every closed tip, so a
// review link always opens its tip. K.newTips() does the same for a page that starts the route.
//
// TipKit decides when a tip shows; the specimen only mocks its rules:
// - Each tip counts one display (MaxDisplayCount 1). It stays while its page stays open, and it never comes back.
// - The style is the page tip of the app: the symbol in the tint, the title in ink, the text one level quieter, and
//   the close button. It is a row of the page under the title, never a popover, and it blocks nothing.
// - A page has one tip at most. The tip on the back button waits for a page without a tip of its own.
// - VoiceOver reads the title and the text as one element, then the button Close Tip. The symbol is silent.
// The symbols stand for SF Symbols, except the fermata, which is the favourite mark of the app.
(() => {
  const { el, params, store, ICON } = K;
  const glyph = (body) =>
    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;
  const CLOSE =
    '<svg viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="m1.5 1.5 9 9M10.5 1.5l-9 9"/></svg>';

  const TIPS = {
    composer: {
      title: "The Fermata Marks a Favourite",
      text: "Tap it beside a name or a title. Your favourites gather in a row of the Library.",
    },
    work: {
      symbol: glyph('<path d="M12 19V5M6 11l6-6 6 6"/>'),
      title: "Put Your Recording on Top",
      text: "Touch and hold a recording to make it a favourite. Favourites lead the list, and the top one plays.",
    },
    recording: {
      symbol: glyph('<rect x="5.5" y="2.5" width="13" height="19" rx="3"/><path d="M15.2 6.5v5M15.2 14.5v3"/>'),
      title: "The Screen Edge Is a Timeline",
      text: "It shows the whole work while music plays. Tap a part to play that movement, or drag to find a moment.",
    },
    player: {
      symbol: glyph('<path d="M4 5h16v11H11l-4 4v-4H4zM8 9h8M8 12h5"/>'),
      title: "Keep a Moment as a Note",
      text: "Tap “Add a note here” while you listen. Later, tap the time of the note to hear the moment again.",
    },
    chronology: {
      symbol: ICON.chronology,
      title: "Each Line Is a Life",
      text: "Drag sideways across the lines to see the names. Let go on a name to open that composer.",
    },
    library: {
      symbol: ICON.library,
      title: "Choose Your Own Rows",
      text: "Tap Edit to add, remove and move the rows of this page, and to pick what each one shows.",
    },
    search: {
      symbol: glyph('<path d="M4 7h16M7 12h10M10 17h4"/>'),
      title: "Combine Terms in Filters",
      text: "Each new term narrows the results. Tap “+ or” first, and the next term widens them.",
    },
    settings: {
      symbol: glyph('<path d="M4 8h15M15 4l4 4-4 4M20 16H5M9 12l-4 4 4 4"/>'),
      title: "Swipe a Row in a List",
      text: "A swipe queues, downloads or favourites a recording. Swipe Actions sets what each side does.",
    },
  };

  const forget = () => store("tips", null);
  if (params.get("tips") === "new") {
    forget();
    params.set("tips", "on");
    // A reload must keep a closed tip closed, so the URL forgets that the link asked for new tips.
    const url = new URL(location.href);
    url.searchParams.set("tips", "on");
    history.replaceState(history.state, "", url.href);
  }

  K.newTips = () => {
    forget();
    params.set("tips", "on");
  };

  // The session keeps, for each page, the key of the page that showed the tip, or null after a close.
  K.tip = (page, { key = page } = {}) => {
    if (params.get("tips") !== "on") return null;
    const shown = store("tips") || {};
    if (page in shown && shown[page] !== key) return null;
    store("tips", { ...shown, [page]: key });
    const { symbol, title, text } = TIPS[page];
    const mark = el("span", { class: "tip-mark t-headline", "aria-hidden": "true", html: symbol });
    if (!symbol) mark.append(K.fermata(true));
    const node = el(
      "div",
      { class: "tip", role: "note", "data-tip": page },
      mark,
      el(
        "div",
        { class: "tip-text" },
        el("p", { class: "t-headline" }, title),
        el("p", { class: "t-subheadline secondary" }, text),
      ),
      el("button", {
        class: "tip-close t-footnote",
        type: "button",
        "aria-label": "Close Tip",
        html: CLOSE,
        onclick: () => {
          store("tips", { ...store("tips"), [page]: null });
          node.closed = true;
          node.remove();
        },
      }),
    );
    return node;
  };
})();
