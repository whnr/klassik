// The pull to refresh of the Library tab, and the words of the status pill of Library and Chronology. The system refresh
// control turns above the large title while the finger pulls. At lift-off it goes, and the pill takes over under the
// title. In the app the refreshable action returns at once and the sync runs on by itself, or iOS would keep its own
// spinner on top.
// The page has one pill for all that Klassik does or waits for. It keeps its place and its height, and only its words
// and its mark change. The first of these that applies has the pill:
// 1. Offline: the cause and the switch.
// 2. A sync that a pull started: each step while it runs, then its result for five seconds. A failed sync keeps its
//    words until the next sync.
// 3. The first lookups, until they are done. A later pass runs without the pill.
// With none of them the pill goes.
// Every text is one line with its button on a 375 pt phone at the standard text size, and leaves room for a translation
// that is a third longer. It says what happens now. The detail explains it. Only larger text sizes wrap.
// A state shows only after it has lasted: offline five seconds, the first lookups ten. So the pill never shows one state
// after another while the app opens. What the listener asked for shows at once: a pull and Stay Offline.
// LibrarySync.pill() returns the pill. LibrarySync.mount(scroll, pill) adds the pull and the specimen states.
// `?sync=` opens a review state: pull, tracks, rules, saving, done or failed; run plays a whole sync.
// `?opening=` plays the start of the app in real time: drop loses the network for a moment and then starts the first
// lookups, and offline finds no network.

(() => {
  const TEXT = {
    tracks: (n) => `Syncing… ${n.toLocaleString("en")} tracks`,
    rules: "Finding classical music…",
    saving: "Saving library…",
    done: "Synced just now.",
    failed: "Sync failed.",
  };
  // The detail says what a failed sync means. The system's text of the error stands in Server Connection.
  const TROUBLE = "The last sync failed. The library on this iPhone is unchanged.";
  // Specimen only: the track count of the specimen server, as the Server Connection page counts it (18,204 classical
  // and 6,931 outside the filter). The server sends tracks in pages of 500 and tells no total, so the pill counts up.
  const TOTAL = 25135;
  const PAGE = 500;

  // Points of pull, after the rubber band, at which the sync starts. iOS sets it; the specimen approximates it.
  const THRESHOLD = 80;
  const DONE_FOR = 5000;
  // How long a state must last before it shows.
  const OFFLINE_AFTER = 5000;
  const LOOKUPS_AFTER = 10000;
  const SYNC = ["tracks", "rules", "saving"];

  /** Every text of the pill, for its height. */
  function room() {
    const { WORDS, WAITS } = K.lookups;
    const offline = Object.entries(K.OFFLINE_LINE).map(([cause, line]) => `${line} ${K.offlineSwitch(cause)}`);
    const waits = Object.values(WAITS).map(({ line }) => line);
    return [
      ...[TEXT.tracks(TOTAL), TEXT.rules, TEXT.saving],
      ...[TEXT.done, TEXT.failed, WORDS, ...waits].map((line) => `${line} Details`),
      ...offline,
    ];
  }
  const pill = () => K.statusPill(room());

  // Under review: use the same pill and its actions in the system bar or navigation subtitle.
  function place(scroll, line) {
    const choice = K.params.get("statusplace");
    const root = document.documentElement;
    if (choice === "a") {
      line.classList.add("status-placement");
      document.body.append(line);
      const position = () => {
        const bars = [...document.querySelectorAll(".edge-pill, .mini, .tabbar")].filter((bar) => bar.offsetHeight);
        const top = Math.min(...bars.map((bar) => bar.getBoundingClientRect().top));
        const gap = parseFloat(getComputedStyle(root).getPropertyValue("--space-s"));
        line.style.bottom = `${innerHeight - top + gap}px`;
        root.style.setProperty("--status-space", `${line.offsetHeight + gap}px`);
      };
      new ResizeObserver(position).observe(line);
      addEventListener("resize", position);
      K.onPlay(() => requestAnimationFrame(position));
      requestAnimationFrame(position);
    }
    if (choice !== "b") return () => {};
    const nav = scroll.parentElement.querySelector(".nav");
    const title = { library: "Library", search: "Search", chronology: "Chronology" }[root.dataset.page];
    line.classList.add("status-placement");
    const bar = K.el("div", { class: "status-navigation" }, K.el("div", { class: "t-headline" }, title), line);
    nav.append(bar);
    new ResizeObserver(() => root.style.setProperty("--status-space", `${bar.offsetHeight}px`)).observe(bar);
    const action = K.el("button", { class: "status-toolbar-action t-footnote", type: "button" });
    nav.querySelector(".actions").prepend(action);
    const capAction = () => {
      if (line.dataset.typeSize) action.dataset.typeSize = line.dataset.typeSize;
      else delete action.dataset.typeSize;
    };
    new MutationObserver(capAction).observe(line, { attributeFilter: ["data-type-size"] });
    capAction();
    return () => {
      const button = line.querySelector(".status-words button");
      action.hidden = line.hidden || !button;
      action.textContent = button?.textContent || "";
      action.onclick = () => button?.click();
    };
  }

  function mount(scroll, line, { pulls = true, onOffline, text = (value) => value } = {}) {
    const comparison = K.params.has("statusplace");
    const syncAction = place(scroll, line);
    // The control opens as far as the page is pulled.
    const spin = K.el("div", { class: "lib-spin" }, K.spinner());
    if (pulls) scroll.prepend(K.el("div", { class: "lib-refresh" }, spin));

    let step = "idle";
    let timer = 0;
    let closing = 0;
    // Specimen only: the bar can make the next pull fail.
    let failNext = false;

    // Shows the pull as a share of the threshold: the bars come one by one.
    function pull(distance) {
      spin.style.setProperty("--pull", `${distance}px`);
      const bars = spin.querySelectorAll("rect");
      const shown = Math.floor((distance / THRESHOLD) * bars.length);
      bars.forEach((bar, i) => {
        bar.classList.toggle("on", i < shown);
      });
    }

    /** What the pill says now: its kind, its mark and its words. Null: no pill. */
    function content(value) {
      const cause = K.offline();
      const lookups = K.lookups.now();
      // Chronology shows only what is on this iPhone, so offline it needs the pill only while the first lookups wait.
      if (cause) return pulls || lookups || comparison ? ["offline", "offline", ...K.offlineWords(cause, text)] : null;
      if (step === "tracks") return ["sync", "spinner", TEXT.tracks(value ?? 0)];
      if (SYNC.includes(step)) return ["sync", "spinner", TEXT[step]];
      if (step === "failed") return ["result", null, TEXT.failed, " ", K.lookups.details(TROUBLE)];
      const details = [" ", K.lookups.details()];
      if (step === "done") return ["result", null, TEXT.done, ...details];
      if (!lookups) return null;
      return lookups.waits
        ? ["waiting", "waiting", lookups.line, ...details]
        : ["lookup", "spinner", lookups.line, ...details];
    }

    function show(next, value) {
      step = next;
      clearTimeout(closing);
      line.classList.remove("closing");
      if (next !== "pull") pull(0);
      const words = content(value);
      render(words);
    }

    function render(words) {
      const wasHidden = line.hidden;
      if (words) line.say(...words);
      line.hidden = !words;
      syncAction();
      if (comparison && wasHidden && words) line.animate({ opacity: [0, 1] }, K.motion("inPlace"));
    }

    // Specimen only: a short sequence shows the arrival, change and departure of the status.
    let demo = 0;
    function playPlacement() {
      const menu = document.querySelector("#specimen-menu");
      if (menu?.matches(":popover-open")) menu.hidePopover();
      clearTimeout(timer);
      clearTimeout(closing);
      line.classList.remove("closing");
      step = "idle";
      const current = ++demo;
      const stages = [
        null,
        ["lookup", "spinner", K.lookups.WORDS, " ", K.lookups.details()],
        ["sync", "spinner", TEXT.tracks(6500)],
        ["result", null, TEXT.failed, " ", K.lookups.details(TROUBLE)],
        null,
      ];
      stages.forEach((words, index) => {
        setTimeout(() => {
          if (current === demo) {
            if (words || line.hidden) render(words);
            else {
              line.classList.add("closing");
              closing = setTimeout(() => {
                line.classList.remove("closing");
                if (current === demo) render(null);
              }, K.motion("inPlace").duration);
            }
          }
        }, index * 1600);
      });
    }

    // A pull runs the whole sync. Specimen only: the steps take made-up times.
    function run({ fails = false } = {}) {
      if (busy()) return;
      demo++;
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
          timer = setTimeout(done, 600);
        }, 700);
      };
      timer = setTimeout(count, 90);
    }

    // Work in the background does not hold the result longer.
    function done() {
      show("done");
      closing = setTimeout(close, DONE_FOR);
    }

    // The pill goes, or the lookups have it again.
    function close() {
      if (K.lookups.now()) return show("idle");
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
    const states = {
      pull: "Pulling",
      tracks: "Reading tracks",
      rules: "Classical filter",
      saving: "Saving",
      done: "Done",
      failed: "Failed",
    };
    if (state === "tracks") show("tracks", 6500);
    else if (state === "run") run();
    else show(state in states ? state : "idle");
    if (state === "pull") pull(THRESHOLD * 0.6);
    if (K.params.get("detail") === "open") K.lookups.open(step === "failed" ? TROUBLE : null);
    // Specimen only: the app opens. The page looks online until the state has lasted.
    const opening = K.params.get("opening");
    if (opening === "drop") settle(LOOKUPS_AFTER, "progress", "composers");
    if (opening === "offline") settle(OFFLINE_AFTER, "offline", "network");
    function settle(after, param, value) {
      K.params.delete("offline");
      K.params.delete("progress");
      show("idle");
      setTimeout(() => {
        K.params.set(param, value);
        if (param === "offline") onOffline?.();
        if (step === "idle") show("idle");
      }, after);
    }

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
    const statusChoice = {
      label: "Status",
      options: {
        "": "No status",
        lookup: "Lookups",
        sync: "Sync",
        done: "Synced",
        failed: "Sync failed",
        offline: "Offline",
      },
      get: () => {
        if (line.hidden) return "";
        if (K.offline()) return "offline";
        if (step === "failed" || step === "done") return step;
        if (SYNC.includes(step)) return "sync";
        return K.lookups.now() ? "lookup" : "";
      },
      set: (value) => {
        K.store("offline.stay", null);
        return {
          progress: value === "lookup" ? "composers" : null,
          sync: { sync: "tracks", done: "done", failed: "failed" }[value] ?? null,
          offline: value === "offline" ? "network" : null,
          opening: null,
          detail: null,
          statusdemo: null,
        };
      },
    };
    K.states([
      ...(comparison ? [statusChoice] : []),
      { label: "Play status coming and going", run: playPlacement },
      ...K.lookups.STATES,
      ...(pulls ? pullRows : []),
      {
        label: "Sync",
        param: "sync",
        options: { "": "Idle", run: "A whole sync", ...states },
      },
      {
        label: "App opens",
        param: "opening",
        options: { "": "Open already", drop: "Short drop", offline: "No network" },
      },
    ]);

    if (K.params.get("statusdemo") === "run") playPlacement();

    const api = {
      run,
      step: () => step,
      height: () => spin.offsetHeight,
    };
    window.LibrarySync.live = api;
    return api;
  }

  window.LibrarySync = { mount, pill, live: null };
})();
