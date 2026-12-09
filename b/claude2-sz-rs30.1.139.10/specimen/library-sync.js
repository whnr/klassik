// The pull to refresh of the Library tab. The system refresh control turns above the large title, and one status line
// under the title names each step of the full sync while it runs. The pull ends when the library is saved; the line
// then says what runs on in the background.
// LibrarySync.mount(scroll, head) adds both parts to the page. `?sync=` opens a review state: pull, tracks, rules,
// saving, done or failed. `?lang=de` shows the German texts of the line.

(() => {
  const { el } = K;

  // The texts of the line, one whole string for each step. The app takes them from its catalog.
  const TEXT = {
    en: {
      tracks: (n) => `Syncing… ${n} tracks`,
      rules: "Applying the classical rules…",
      saving: "Saving the library on this iPhone…",
      done: "Synced just now.",
      // The app joins the names of the passes with its list format, so English adds the serial comma.
      later: (names) => `In the background: ${names}.`,
      // Specimen only: all three passes have work to do.
      passes: ["covers", "people from Wikidata", "works from MusicBrainz"],
      failed: (error) => `Sync failed: ${error}`,
      kept: "The library on this iPhone stays as it was.",
    },
    de: {
      tracks: (n) => `Synchronisiere … ${n} Titel`,
      rules: "Wende die Klassik-Regeln an …",
      saving: "Speichere die Bibliothek auf diesem iPhone …",
      done: "Gerade synchronisiert.",
      later: (names) => `Im Hintergrund: ${names}.`,
      passes: ["Cover", "Personen aus Wikidata", "Werke aus MusicBrainz"],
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
  // The finished line stays this long, then closes.
  const DONE_FOR = 5000;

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

  function mount(scroll, head) {
    const lang = K.params.get("lang") === "de" ? "de" : "en";
    const t = TEXT[lang];
    const number = (n) => n.toLocaleString(lang);
    const list = (names) => new Intl.ListFormat(lang, { type: "conjunction" }).format(names);

    const control = el("div", { class: "lib-refresh" }, spinner());
    // VoiceOver reads the finished and the failed line when they come; it does not read each count.
    const line = el("p", { class: "lib-sync t-footnote", role: "status" });
    scroll.prepend(control);
    head.after(line);

    let step = "idle";
    let timer = 0;
    let closing = 0;
    // Specimen only: the bar can make the next pull fail.
    let failNext = false;

    // Shows the pull as a share of the threshold: the bars come one by one.
    function pull(distance) {
      control.style.setProperty("--pull", `${distance}px`);
      const shown = Math.min(BARS, Math.floor((distance / THRESHOLD) * BARS));
      control.querySelectorAll("rect").forEach((bar, i) => {
        bar.classList.toggle("on", i < shown);
      });
    }

    function show(next, value) {
      step = next;
      clearTimeout(closing);
      control.classList.toggle("turning", ["tracks", "rules", "saving"].includes(next));
      control.classList.toggle("held", ["tracks", "rules", "saving"].includes(next));
      if (control.classList.contains("held")) pull(HOLD);
      else if (next !== "pull") pull(0);
      const lines = {
        idle: [],
        pull: [],
        tracks: [t.tracks(number(value ?? 0))],
        rules: [t.rules],
        saving: [t.saving],
        done: [t.done, t.later(list(t.passes))],
        failed: [t.failed(ERROR[lang]), t.kept],
      }[next];
      line.replaceChildren(...lines.map((text) => el("span", {}, text)));
      line.hidden = !lines.length;
    }

    // A pull runs the whole sync. Specimen only: the steps take made-up times.
    function run({ fails = false } = {}) {
      if (["tracks", "rules", "saving"].includes(step)) return;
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
          timer = setTimeout(() => {
            show("done");
            closing = setTimeout(close, DONE_FOR);
          }, 600);
        }, 700);
      };
      timer = setTimeout(count, 90);
    }

    // The finished line closes on its own, with the in-place fade. A failed line stays until the next sync.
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
    const begin = (x, y) => {
      if (scroll.scrollTop > 0 || ["tracks", "rules", "saving"].includes(step)) return;
      start = { x, y };
      distance = 0;
      vertical = false;
      control.classList.add("dragging");
    };
    const move = (x, y, event) => {
      if (start === null) return;
      const dx = x - start.x;
      const dy = y - start.y;
      if (!vertical) {
        if (dx === 0 && dy === 0) return;
        if (Math.abs(dx) >= Math.abs(dy)) {
          start = null;
          control.classList.remove("dragging");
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
      control.classList.remove("dragging");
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
    else if (["rules", "saving", "done", "failed"].includes(state)) show(state);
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
        ...["idle", "pull", "tracks", "rules", "saving", "done", "failed"].map((value) =>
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

    const api = { run, step: () => step, text: () => line.textContent, height: () => control.offsetHeight };
    window.LibrarySync.live = api;
    return api;
  }

  window.LibrarySync = { mount, live: null };
})();
