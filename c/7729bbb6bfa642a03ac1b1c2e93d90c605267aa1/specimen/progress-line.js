// What the status pill of Library and Chronology says about the first lookups, and the detail behind it. K.lookups reads
// the state of the jobs and starts nothing.
// - The words tell a new listener that the music plays now and that dates and pictures take time. They name no job and no
//   count: those stand in the detail.
// - The pill comes only for lookups that last longer than ten seconds, so a short pass moves no page.
// - When every job that is left waits, the pill says what for, with a pause mark in the place of the spinner.
// - A tap anywhere on the pill opens the detail. It lists each job under the source that it asks, because the two counts
//   of the works differ: MusicBrainz knows the work, and Wikidata adds a missing date. It stays open until Done.
// ?progress=composers, performers, works, dates, covers, paused or waiting opens a state; links carry it on. paused is a
// metered connection: people wait, the other jobs go on. waiting is the same connection when only people are left.
// ?detail=open opens the detail on load.
(() => {
  const { el, params } = K;
  const WORDS = {
    first: "You can listen now. Dates and pictures arrive bit by bit.",
    arrive: "Dates and pictures arrive bit by bit.",
  };
  const REASONS = {
    metered: "Composer and performer info waits for unmetered data.",
    wikidata: "Wikidata asked for a pause.",
    musicBrainz: "Works wait for MusicBrainz.",
    dates: "Work dates wait for Wikidata.",
    lowData: "Covers wait in Low Data Mode.",
    server: "Covers wait for the server.",
  };
  const JOBS = [
    { label: "Composers", source: "Wikidata", total: 112 },
    { label: "Performers", source: "Wikidata", total: 428 },
    { label: "Work dates", source: "Wikidata", total: 1384 },
    { label: "Works", source: "MusicBrainz", total: 1384 },
    { label: "Album covers", source: "Your Server", total: 391 },
  ];
  // Specimen only: made-up counts of the jobs above for each state.
  const COUNTS = {
    composers: [34, 0, 64, 210, 96],
    performers: [112, 57, 240, 602, 214],
    works: [112, 428, 806, 1130, 371],
    dates: [112, 428, 1102, 1384, 380],
    covers: [112, 428, 1384, 1384, 380],
    paused: [34, 0, 64, 210, 96],
    waiting: [34, 0, 1384, 1384, 391],
  };
  const state = () => (COUNTS[params.get("progress")] ? params.get("progress") : null);
  const metered = () => ["paused", "waiting"].includes(state());
  /** Null when the first lookups are done, else what the pill waits for while nothing runs. */
  const now = () => state() && { why: state() === "waiting" ? REASONS.metered : null };
  const number = (n) => n.toLocaleString("en");
  const of = ({ done, total }) => `${number(done)} of ${number(total)}`;

  function open() {
    // After the first lookups only the jobs of the last sync are left.
    const counts = COUNTS[state() ?? "covers"];
    const jobs = JOBS.map((job, i) => ({ ...job, done: counts[i], waits: metered() && i < 2 }));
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
          job.done === job.total ? "Done" : job.waits ? `Waiting, ${of(job)}` : of(job),
        ),
      );
    const works = jobs.find((job) => job.label === "Works");
    // Specimen only: three of four works that MusicBrainz knows have a year.
    const dated = Math.round(works.done * 0.75);
    const FOOT = {
      Wikidata: metered() ? REASONS.metered : null,
      MusicBrainz:
        `${number(dated)} of ${number(works.total)} works have a composition year so far. ` +
        "Composition years come from MusicBrainz, missing ones from Wikidata.",
    };
    K.sheet(
      "In the Background",
      el(
        "div",
        {},
        ...[...new Set(JOBS.map((job) => job.source))].map((source) =>
          K.form.group(source, jobs.filter((job) => job.source === source).map(row), FOOT[source]),
        ),
      ),
    );
  }

  const STATES = [
    {
      label: "First lookups",
      param: "progress",
      options: {
        "": "Done",
        composers: "Composers",
        performers: "Performers",
        works: "Works",
        dates: "Work dates",
        covers: "Album covers",
        paused: "People wait",
        waiting: "Only people wait",
      },
    },
    { label: "Details open", param: "detail", on: "open" },
  ];

  K.lookups = {
    WORDS,
    REASONS,
    STATES,
    now,
    open,
    details: () => el("button", { class: "status-details tint", type: "button", onclick: open }, "Details"),
  };
})();
