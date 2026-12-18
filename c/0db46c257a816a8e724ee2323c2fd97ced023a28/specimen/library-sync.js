// The pull to refresh of the Library tab. The system refresh control turns above the large title, and one status line,
// centered under the control and above the title, names each step of the full sync while it runs. The pull ends when
// the library is saved; the line then goes on with the background passes that run, one at a time, and closes when
// the last one ends.
// LibrarySync.mount(scroll) adds both parts to the top of the page. `?sync=` opens a review state: pull, tracks,
// rules, saving, covers, people, works or failed. `?lang=de` shows the German texts of the line.

(() => {
  const { el } = K;

  // The texts of the line, one whole string for each step. The app takes them from its catalog.
  const TEXT = {
    en: {
      tracks: (n) => `Syncing… ${n} tracks`,
      rules: "Applying the classical rules…",
      saving: "Saving the library on this iPhone…",
      done: "Synced just now.",
      // The passes of the background sync, in the order they run. The line names the running pass and shows no count.
      covers: "In the background: loading covers…",
      people: "In the background: looking up people on Wikidata…",
      works: "In the background: looking up works on MusicBrainz…",
      failed: (error) => `Sync failed: ${error}`,
      kept: "The library on this iPhone stays as it was.",
    },
    de: {
      tracks: (n) => `Synchronisiere … ${n} Titel`,
      rules: "Wende die Klassik-Regeln an …",
      saving: "Speichere die Bibliothek auf diesem iPhone …",
      done: "Gerade synchronisiert.",
      covers: "Im Hintergrund: lade Cover …",
      people: "Im Hintergrund: suche Personen bei Wikidata …",
      works: "Im Hintergrund: suche Werke bei MusicBrainz …",
      failed: (error) => `Synchronisierung fehlgeschlagen: ${error}`,
      kept: "Die Bibliothek auf diesem iPhone bleibt, wie sie war.",
    },
  };
  // Specimen only: the error text is the system's description of a timeout. The app shows the text of the real error.
  const ERROR = {
    en: "The request timed out.",
    de: "Zeitüberschreitung bei der Anforderung.",
  };
  // Specimen only: the track count of the sample server, as the Server Connection page counts it (18,204 classical
  // and 6,931 outside the filter). The server sends tracks in pages of 500 and tells no total, so the line counts up.
  const TOTAL = 25135;
  const PAGE = 500;

  // The system control: eight bars around a centre. iOS draws them; the specimen approximates them.
  const BARS = 8;
  // Points of pull, after the rubber band, at which the sync starts. iOS sets it; the specimen approximates it.
  const THRESHOLD = 80;
  // The height of the control while the sync runs. iOS sets it.
  const HOLD = 56;
  // Specimen only: each background pass takes this long. The app shows a pass as long as it runs, and the last
  // pass closes the line when it ends. The specimen has no live counts, so the line names the pass only.
  const PASS_FOR = 1800;
  const PASSES = ["covers", "people", "works"];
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

  function mount(scroll) {
    const lang = K.params.get("lang") === "de" ? "de" : "en";
    const t = TEXT[lang];
    const number = (n) => n.toLocaleString(lang);

    // The control opens as far as the page is pulled. The line stands under it, centered, above the large title.
    const spin = el("div", { class: "lib-spin" }, spinner());
    // VoiceOver reads the first line of each step, the finished line and the failed line; it does not read each count.
    const line = el("p", { class: "lib-sync t-footnote", role: "status", lang });
    const control = el("div", { class: "lib-refresh" }, spin, line);
    scroll.prepend(control);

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
      spin.classList.toggle("turning", SYNC.includes(next));
      if (SYNC.includes(next)) pull(HOLD);
      else if (next !== "pull") pull(0);
      const lines = {
        idle: [],
        pull: [],
        tracks: [t.tracks(number(value ?? 0))],
        rules: [t.rules],
        saving: [t.saving],
        covers: [t.done, t.covers],
        people: [t.done, t.people],
        works: [t.done, t.works],
        failed: [t.failed(ERROR[lang]), t.kept],
      }[next];
      line.replaceChildren(...lines.map((text) => el("span", {}, text)));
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
          timer = setTimeout(() => background(0), 600);
        }, 700);
      };
      timer = setTimeout(count, 90);
    }

    // The pull has ended. The line goes on with each background pass, then closes. A new pull ends it at once.
    function background(i) {
      if (i === PASSES.length) return close();
      show(PASSES[i]);
      closing = setTimeout(() => background(i + 1), PASS_FOR);
    }

    // The line closes on its own, with the in-place fade, when the last pass ends. A failed line stays until the next sync.
    function close() {
      line.classList.add("closing");
      setTimeout(() => {
        line.classList.remove("closing");
        show("idle");
      }, 150);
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
    scroll.addEventListener("touchstart", (e) => begin(e.touches[0].clientX, e.touches[0].clientY), { passive: true });
    scroll.addEventListener("touchmove", (e) => move(e.touches[0].clientX, e.touches[0].clientY, e), {
      passive: false,
    });
    scroll.addEventListener("touchend", end);
    scroll.addEventListener("touchcancel", end);
    scroll.addEventListener("mousedown", (e) => begin(e.clientX, e.clientY));
    addEventListener("mousemove", (e) => move(e.clientX, e.clientY, e));
    addEventListener("mouseup", end);

    // Specimen only: the review state of the link, and the controls of the specimen bar.
    const state = K.params.get("sync");
    if (state === "pull") pull(THRESHOLD * 0.6);
    else if (state === "tracks") show("tracks", 6500);
    else if (["rules", "saving", "covers", "people", "works", "failed"].includes(state)) show(state);
    else show("idle");

    const bar = document.querySelector(".specimen-bar");
    bar?.append(
      el(
        "button",
        {
          onclick: () => {
            failNext = false;
            run();
          },
        },
        "Pull",
      ),
      el(
        "button",
        {
          onclick: () => {
            failNext = true;
            run({ fails: true });
          },
        },
        "Pull, fails",
      ),
      el(
        "select",
        {
          "aria-label": "Sync state",
          onchange: (e) =>
            (location.href = K.href("library.html", {
              sync: e.target.value === "idle" ? null : e.target.value,
              lang: K.params.get("lang"),
              rows: K.params.get("rows"),
            })),
        },
        ...["idle", "pull", "tracks", "rules", "saving", "covers", "people", "works", "failed"].map((value) =>
          el("option", { value, selected: (state || "idle") === value }, value),
        ),
      ),
      el(
        "select",
        {
          "aria-label": "Language",
          onchange: (e) =>
            (location.href = K.href("library.html", {
              sync: state,
              lang: e.target.value === "en" ? null : e.target.value,
              rows: K.params.get("rows"),
            })),
        },
        el("option", { value: "en", selected: lang === "en" }, "English"),
        el("option", { value: "de", selected: lang === "de" }, "Deutsch"),
      ),
    );

    const api = {
      run,
      step: () => step,
      text: () => line.textContent,
      height: () => spin.offsetHeight,
      top: () => control.getBoundingClientRect().top,
    };
    window.LibrarySync.live = api;
    return api;
  }

  window.LibrarySync = { mount, live: null };
})();
