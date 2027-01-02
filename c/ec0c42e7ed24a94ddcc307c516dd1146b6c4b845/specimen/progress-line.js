// What the status pill of Library and Chronology says about the first lookups, and the detail behind it. K.lookups reads
// the state of the jobs and starts nothing.
// - The words say in one line what happens now. They name no job, no count and no reason: those stand in the detail.
// - The pill comes only for lookups that last longer than ten seconds, so a short pass moves no page.
// - When every job that is left waits, the pill says what for, with a pause mark in the place of the spinner. The detail
//   explains it under the source.
// - A tap anywhere on the pill opens the detail. It lists each job under the source that it asks, because the two counts
//   of the works differ: MusicBrainz knows the work, and Wikidata adds a missing date. It stays open until Done.
// ?progress=composers, performers, works, dates, covers, paused, waiting, wikidata, musicBrainz, lowData or server opens a
// state; links carry it on. paused is a metered connection: people wait, the other jobs go on. waiting is the same
// connection when only people are left. In the last four only the jobs of that source are left, and they wait.
// ?detail=open opens the detail on load.
(() => {
  const { el, params } = K;
  const WORDS = "Adding dates and pictures…";
  // What the last jobs wait for: the line of the pill, the jobs that wait, and the text under their source in the detail.
  const PEOPLE = ["Composers", "Performers"];
  const WAITS = {
    waiting: {
      line: "Waiting for Wi-Fi.",
      jobs: PEOPLE,
      source: "Wikidata",
      why: "Composer and performer info waits for Wi-Fi or other unmetered data.",
    },
    wikidata: {
      line: "Waiting for Wikidata.",
      jobs: [...PEOPLE, "Work dates"],
      source: "Wikidata",
      why: "Wikidata asked for a pause. Klassik goes on by itself.",
    },
    musicBrainz: {
      line: "Waiting for MusicBrainz.",
      jobs: ["Works"],
      source: "MusicBrainz",
      why: "MusicBrainz does not answer. Klassik tries again by itself.",
    },
    lowData: {
      line: "Paused in Low Data Mode.",
      jobs: ["Album covers"],
      source: "Your Server",
      why: "Album covers wait until Low Data Mode is off.",
    },
    server: {
      line: "Waiting for your server.",
      jobs: ["Album covers"],
      source: "Your Server",
      why: "The server sends no covers now. Klassik tries again by itself.",
    },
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
    wikidata: [34, 0, 64, 1384, 391],
    musicBrainz: [112, 428, 1384, 1130, 391],
    lowData: [112, 428, 1384, 1384, 96],
    server: [112, 428, 1384, 1384, 96],
  };
  const state = () => (COUNTS[params.get("progress")] ? params.get("progress") : null);
  const wait = () => WAITS[state() === "paused" ? "waiting" : state()];
  /** Null when the first lookups are done, else the line of the pill and whether every job that is left waits. */
  const now = () => state() && { line: WAITS[state()]?.line ?? WORDS, waits: state() in WAITS };
  const number = (n) => n.toLocaleString("en");
  const of = ({ done, total }) => `${number(done)} of ${number(total)}`;

  /** `trouble` is the text under Your Server after a failed sync. */
  function open(trouble = null) {
    // After the first lookups only the jobs of the last sync are left.
    const counts = COUNTS[state() ?? "covers"];
    const jobs = JOBS.map((job, i) => ({ ...job, done: counts[i], waits: Boolean(wait()?.jobs.includes(job.label)) }));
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
      MusicBrainz:
        `${number(dated)} of ${number(works.total)} works have a composition year so far. ` +
        "Composition years come from MusicBrainz, missing ones from Wikidata.",
      "Your Server": trouble,
    };
    if (wait()) FOOT[wait().source] = [wait().why, FOOT[wait().source]].filter(Boolean).join(" ");
    // The source that the pill speaks of stands first, so its explanation shows without a scroll.
    const first = trouble ? "Your Server" : WAITS[state()]?.source;
    const sources = [...new Set([first, ...JOBS.map((job) => job.source)])].filter(Boolean);
    K.sheet(
      "In the Background",
      el(
        "div",
        {},
        ...sources.map((source) =>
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
        waiting: "Wait for Wi-Fi",
        wikidata: "Wait for Wikidata",
        musicBrainz: "Wait for MusicBrainz",
        lowData: "Low Data Mode",
        server: "Wait for the server",
      },
    },
    { label: "Details open", param: "detail", on: "open" },
  ];

  K.lookups = {
    WORDS,
    WAITS,
    STATES,
    now,
    open,
    details: (trouble) =>
      el("button", { class: "status-details tint", type: "button", onclick: () => open(trouble) }, "Details"),
  };
})();
