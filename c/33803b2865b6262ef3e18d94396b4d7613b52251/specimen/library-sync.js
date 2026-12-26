// The pull to refresh of the Library tab, and the sync line of Library and Chronology. The system refresh control turns
// above the large title while the finger pulls. At lift-off it goes, and the sync line takes over: under the title, at
// the left edge, the small spinner on the left of its words. In the app the refreshable action returns at once and the
// sync runs on by itself, or iOS would keep its own spinner on top. The line names each step of the full sync while it
// runs. When the library is saved, a short background notice stays for five seconds.
// The sync line and the lookup line are one place: while the sync line shows, the lookup line stands back.
// LibrarySync.line() returns the line. LibrarySync.mount(scroll, line) adds the pull and the specimen states.
// `?sync=` opens a review state: pull, tracks, rules, saving, covers, people, works or failed; run plays a whole sync.
// `?lang=de` shows the German texts of the line.

(() => {
  const { el } = K;

  // The texts of the line, one whole string for each step. The app takes them from its catalog.
  const TEXT = {
    en: {
      tracks: (n) => `Syncing… ${n} tracks`,
      rules: "Applying the classical filter…",
      saving: "Saving the library on this iPhone…",
      done: "Synced just now.",
      background: "Other info syncs in the background…",
      failed: (error) => `Sync failed: ${error}`,
      kept: "The library on this iPhone stays as it was.",
    },
    de: {
      tracks: (n) => `Synchronisiere … ${n} Titel`,
      rules: "Wende die Klassik-Regeln an …",
      saving: "Speichere die Bibliothek auf diesem iPhone …",
      done: "Gerade synchronisiert.",
      background: "Weitere Informationen werden im Hintergrund synchronisiert …",
      failed: (error) => `Synchronisierung fehlgeschlagen: ${error}`,
      kept: "Die Bibliothek auf diesem iPhone bleibt, wie sie war.",
    },
  };
  // Specimen only: the error text is the system's description of a timeout. The app shows the text of the real error.
  const ERROR = {
    en: "The request timed out.",
    de: "Zeitüberschreitung bei der Anforderung.",
  };
  // Specimen only: the track count of the specimen server, as the Server Connection page counts it (18,204 classical
  // and 6,931 outside the filter). The server sends tracks in pages of 500 and tells no total, so the line counts up.
  const TOTAL = 25135;
  const PAGE = 500;

  // The system control: eight bars around a centre. iOS draws them; the specimen approximates them.
  const BARS = 8;
  // Points of pull, after the rubber band, at which the sync starts. iOS sets it; the specimen approximates it.
  const THRESHOLD = 80;
  const BACKGROUND_FOR = 5000;
  const SYNC = ["tracks", "rules", "saving"];

  function spinner() {
    const ns = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(ns, "svg");
    svg.setAttribute("viewBox", "0 0 28 28");
    svg.setAttribute("aria-hidden", "true");
    for (let i = 0; i < BARS; i++) {
      const bar = document.createElementNS(ns, "rect");
      for (const [k, v] of Object.entries({ x: 12.6, y: 1.5, width: 2.8, height: 7.5, rx: 1.4 }))
        bar.setAttribute(k, v);
      bar.setAttribute("transform", `rotate(${(360 / BARS) * i} 14 14)`);
      // Turning, each bar trails the one ahead of it.
      bar.style.setProperty("--trail", String(1 - i * 0.1));
      svg.append(bar);
    }
    return svg;
  }

  // The small spinner on the left of a status line. It turns while work runs.
  const mark = () => el("span", { class: "status-mark turning", "aria-hidden": "true" }, spinner());

  // The parts of the line that the page has placed. Library places one, Chronology one.
  function statusLine() {
    // VoiceOver reads the first line of each step, the finished line and the failed line; it does not read each count.
    const words = el("span", { class: "status-words", role: "status" });
    const turning = mark();
    const node = el("div", { class: "lib-sync t-footnote secondary status-line" }, turning, words);
    node.hidden = true;
    return Object.assign(node, { words, turning });
  }

  function mount(scroll, line, { pulls = true } = {}) {
    const lang = K.params.get("lang") === "de" ? "de" : "en";
    const t = TEXT[lang];
    const number = (n) => n.toLocaleString(lang);

    // The control opens as far as the page is pulled.
    const spin = el("div", { class: "lib-spin" }, spinner());
    if (pulls) scroll.prepend(el("div", { class: "lib-refresh" }, spin));
    line.words.lang = lang;

    let step = "idle";
    let timer = 0;
    let closing = 0;
    // Specimen only: the bar can make the next pull fail.
    let failNext = false;

    // Shows the pull as a share of the threshold: the bars come one by one.
    function pull(distance) {
      spin.style.setProperty("--pull", `${distance}px`);
      const shown = Math.min(BARS, Math.floor((distance / THRESHOLD) * BARS));
      spin.querySelectorAll("rect").forEach((bar, i) => {
        bar.classList.toggle("on", i < shown);
      });
    }

    function show(next, value) {
      step = next;
      clearTimeout(closing);
      line.classList.remove("closing");
      if (next !== "pull") pull(0);
      const lines = {
        idle: [],
        pull: [],
        tracks: [t.tracks(number(value ?? 0))],
        rules: [t.rules],
        saving: [t.saving],
        covers: [t.done, t.background],
        people: [t.done, t.background],
        works: [t.done, t.background],
        failed: [t.failed(ERROR[lang]), t.kept],
      }[next];
      line.words.replaceChildren(...lines.map((text) => el("span", {}, text)));
      // Nothing runs after a failure, so the line has no spinner then.
      line.turning.hidden = next === "failed";
      line.hidden = !lines.length;
    }

    // A pull runs the whole sync. Specimen only: the steps take made-up times.
    function run({ fails = false } = {}) {
      if (busy()) return;
      clearTimeout(timer);
      let received = 0;
      show("tracks", received);
      const count = () => {
        received = Math.min(TOTAL, received + PAGE);
        if (fails && received >= PAGE * 12) return show("failed");
        show("tracks", received);
        timer = setTimeout(received < TOTAL ? count : rules, 90);
      };
      const rules = () => {
        show("rules");
        timer = setTimeout(() => {
          show("saving");
          timer = setTimeout(() => background(), 600);
        }, 700);
      };
      timer = setTimeout(count, 90);
    }

    // Background work must not hold the notice open for its full duration.
    function background() {
      show("covers");
      closing = setTimeout(close, BACKGROUND_FOR);
    }

    // A failed line stays until the next sync.
    function close() {
      line.classList.add("closing");
      closing = setTimeout(() => {
        line.classList.remove("closing");
        show("idle");
      }, K.motion("inPlace").duration);
    }

    // The pull: only from the top of the page, with the rubber band of iOS. Touch and mouse both pull.
    // As on iOS, the refresh control takes only a vertical pan. The first move decides the axis: a sideways move
    // leaves the touch to the strip under it, so the strip scrolls.
    let start = null;
    let distance = 0;
    let vertical = false;
    const busy = () => SYNC.includes(step);
    const begin = (x, y) => {
      if (scroll.scrollTop > 0 || busy()) return;
      start = { x, y };
      distance = 0;
      vertical = false;
      spin.classList.add("dragging");
    };
    const move = (x, y, event) => {
      if (start === null) return;
      const dx = x - start.x;
      const dy = y - start.y;
      if (!vertical) {
        if (dx === 0 && dy === 0) return;
        if (Math.abs(dx) >= Math.abs(dy)) {
          start = null;
          spin.classList.remove("dragging");
          return;
        }
        vertical = true;
      }
      if (dy <= 0) {
        pull(0);
        return;
      }
      event.preventDefault();
      distance = dy * 0.5;
      pull(distance);
    };
    const end = () => {
      if (start === null) return;
      start = null;
      spin.classList.remove("dragging");
      // A pull opens no card that it started on.
      if (distance > 4) scroll.addEventListener("click", (e) => e.preventDefault(), { capture: true, once: true });
      if (distance >= THRESHOLD) run({ fails: failNext });
      else pull(0);
    };
    if (pulls) listen();
    function listen() {
      scroll.addEventListener("touchstart", (e) => begin(e.touches[0].clientX, e.touches[0].clientY), {
        passive: true,
      });
      scroll.addEventListener("touchmove", (e) => move(e.touches[0].clientX, e.touches[0].clientY, e), {
        passive: false,
      });
      scroll.addEventListener("touchend", end);
      scroll.addEventListener("touchcancel", end);
      scroll.addEventListener("mousedown", (e) => begin(e.clientX, e.clientY));
      addEventListener("mousemove", (e) => move(e.clientX, e.clientY, e));
      addEventListener("mouseup", end);
    }

    // Specimen only: the review state of the link, and its states in the specimen menu.
    const state = K.params.get("sync");
    if (state === "pull") pull(THRESHOLD * 0.6);
    else if (state === "tracks") show("tracks", 6500);
    else if (["rules", "saving", "covers", "people", "works", "failed"].includes(state)) show(state);
    else if (state === "run") run();
    else show("idle");

    const states = ["pull", "tracks", "rules", "saving", "covers", "people", "works", "failed"];
    const pullRows = [
      {
        label: "Pull",
        run: () => {
          failNext = false;
          run();
        },
      },
      {
        label: "Pull, fails",
        run: () => {
          failNext = true;
          run({ fails: true });
        },
      },
    ];
    K.states([
      ...(pulls ? pullRows : []),
      {
        label: "Sync line",
        param: "sync",
        options: { "": "Idle", run: "A whole sync", ...Object.fromEntries(states.map((v) => [v, v])) },
      },
      { label: "Language", param: "lang", options: { "": "English", de: "Deutsch" } },
    ]);

    const api = {
      run,
      step: () => step,
      height: () => spin.offsetHeight,
    };
    window.LibrarySync.live = api;
    return api;
  }

  window.LibrarySync = { mount, line: statusLine, mark, live: null };
})();
