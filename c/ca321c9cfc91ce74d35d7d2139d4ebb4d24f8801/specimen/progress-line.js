// The lookup line of Library and Chronology, in the style of the sync line, until the first background pass is done. K.progressLine() returns it, or
// null when nothing runs. It reads the state of the passes and starts nothing.
// - The spinner stands on the left of the words, as on the sync line. While a sync runs, the sync line takes the place;
//   the lookup line comes back when it goes.
// - The line names the first job that runs, in the order of the detail: composers, performers, works, covers.
// - On a metered connection people wait. When only they are left, nothing runs: the line says what they wait for, and a
//   pause mark stands in for the spinner.
// - A tap anywhere on the line opens the detail. After the first pass the line goes and does not come back: a later
//   pass, such as the one after a sync, runs without it.
// - Offline, the offline line takes its place, because the passes wait then. A page never shows both.
// - VoiceOver reads the line as one button. It does not read each count as it changes.
// ?progress=composers, performers, works, covers, paused or waiting opens a state; links carry it on. paused is a metered
// connection: people wait, works and covers go on. waiting is the same connection when only people are left.
(() => {
  const { el, params } = K;
  // Specimen only: made-up counts, [done, total], for each state.
  const COUNTS = {
    composers: [34, 0, 210, 96],
    performers: [112, 57, 602, 214],
    works: [112, 428, 1130, 371],
    covers: [112, 428, 1384, 380],
    paused: [34, 0, 210, 96],
    waiting: [34, 0, 1384, 391],
  };
  const PAUSE =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="12" r="9.5"/><path d="M9.5 8.5v7M14.5 8.5v7"/></svg>';
  const JOBS = [
    { label: "Composers", total: 112, line: "Still looking up composers" },
    { label: "Performers", total: 428, line: "Still looking up performers" },
    { label: "Works", total: 1384, line: "Still looking up works" },
    { label: "Covers", total: 391, line: "Still loading covers" },
  ];
  const state = () => (COUNTS[params.get("progress")] ? params.get("progress") : null);
  const metered = () => ["paused", "waiting"].includes(state());
  const jobs = () => JOBS.map((job, i) => ({ ...job, done: COUNTS[state()][i], paused: metered() && i < 2 }));
  const of = ({ done, total }) => `${done.toLocaleString("en")} of ${total.toLocaleString("en")}`;

  function detail() {
    const row = (job) =>
      el(
        "div",
        { class: "row" },
        el(
          "span",
          { class: "main" },
          el("span", { class: "t-body" }, job.label),
          el("progress", { class: "bar", value: job.done, max: job.total, "aria-label": job.label }),
        ),
        el(
          "span",
          { class: "trail t-subheadline nums" },
          job.done === job.total ? "Done" : job.paused ? `Waiting, ${of(job)}` : of(job),
        ),
      );
    K.sheet(
      "In the Background",
      K.form.group(
        null,
        jobs().map(row),
        "Klassik looks up dates, biographies and pictures, and loads your covers. Pages fill in as they arrive." +
          (metered() ? " Composers and performers wait for a connection that is not metered." : ""),
      ),
    );
  }

  const STATES = [
    {
      label: "Background lookups",
      param: "progress",
      options: {
        "": "Done",
        composers: "Composers",
        performers: "Performers",
        works: "Works",
        covers: "Covers",
        paused: "People wait",
        waiting: "Only people wait",
      },
    },
  ];

  K.progressLine = () => {
    K.states(STATES);
    if (!state() || K.offline()) return null;
    const left = jobs().filter((job) => job.done < job.total);
    const job = left.find((j) => !j.paused);
    const [first] = left;
    const words = job
      ? `${job.line}: ${of(job)}. `
      : `${first.label} wait for a connection that is not metered: ${of(first)}. `;
    return el(
      "button",
      { class: "progress-line t-footnote secondary status-line", type: "button", onclick: detail },
      job ? LibrarySync.mark() : el("span", { class: "status-mark", "aria-hidden": "true", html: PAUSE }),
      el("span", { class: "status-words" }, words, el("span", { class: "tint" }, "Details")),
    );
  };
})();
