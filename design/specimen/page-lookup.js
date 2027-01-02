// A lookup occupies the place of its answer. Keep known facts, the scroll anchor and the controls above it.
(() => {
  const { el } = K;
  const notes = {
    service: "Waiting for the information service.",
    offline: "Waiting for an internet connection.",
    stay: "Lookup paused while Stay Offline is on.",
  };
  function line(text, article = false) {
    return el(
      "div",
      { class: "page-lookup t-subheadline secondary", role: "status" },
      text,
      article
        ? el("div", { class: "page-lookup-redacted t-body", "aria-hidden": "true" }, el("span"), el("span"))
        : null,
    );
  }
  function factSlot(answer, message) {
    // Reserve room for the longest wait message so an answer keeps the name and tabs anchored.
    const room = (node) => el("div", { class: "lookup-facts-room", "aria-hidden": "true" }, node);
    return el(
      "div",
      { class: "lookup-facts" },
      room(el("span", {}, answer)),
      room(line("Looking up dates…")),
      ...Object.values(notes).map((text) => room(line(text))),
      message ? line(message) : el("span", {}, answer),
    );
  }
  K.pageLookup = { line, notes, factSlot };
})();
