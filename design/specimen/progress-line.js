// The quiet line on Library and Chronology until the first background pass is done. K.progressLine() returns it, or
// null when nothing runs. It reads the state of the passes and starts nothing.
// - The line names the first job that runs, in the order of the detail: composers, performers, works, covers.
// - A tap anywhere on the line opens the detail. After the first pass the line goes and does not come back: a later
//   pass, such as the one after a sync, runs without it.
// - Offline, the offline line takes its place, because the passes wait then. A page never shows both.
// - VoiceOver reads the line as one button. It does not read each count as it changes.
// ?progress=composers, performers, works, covers or paused opens a state; links carry it on. paused is a metered
// connection: people wait, works and covers go on.
(() => {
  const { el, params } = K;
  // Specimen only: made-up counts, [done, total], for each state.
  const COUNTS = {
    composers: [34, 0, 210, 96],
    performers: [112, 57, 602, 214],
    works: [112, 428, 1130, 371],
    covers: [112, 428, 1384, 380],
    paused: [34, 0, 210, 96],
  };
  const JOBS = [
    { label: "Composers", total: 112, line: "Still looking up composers" },
    { label: "Performers", total: 428, line: "Still looking up performers" },
    { label: "Works", total: 1384, line: "Still looking up works" },
    { label: "Covers", total: 391, line: "Still loading covers" },
  ];
  const state = () => (COUNTS[params.get("progress")] ? params.get("progress") : null);
  const jobs = () =>
    JOBS.map((job, i) => ({ ...job, done: COUNTS[state()][i], paused: state() === "paused" && i < 2 }));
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
          (state() === "paused" ? " Composers and performers wait for a connection that is not metered." : ""),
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
      },
    },
  ];

  K.progressLine = () => {
    K.states(STATES);
    if (!state() || K.offline()) return null;
    const job = jobs().find((j) => !j.paused && j.done < j.total);
    return el(
      "button",
      { class: "offline-line progress-line t-footnote secondary", type: "button", onclick: detail },
      el("span", {}, `${job.line}: ${of(job)}. `, el("span", { class: "tint" }, "Details")),
    );
  };
})();
