// A lookup occupies the place of its answer. The system progress mark is decorative; VoiceOver reads the words once.
// A completed answer grows down from that place. Keep known facts, the scroll anchor and the controls above it.
(() => {
  const { el, params } = K;
  const proposal = () => params.get("pageLookup") || "a";
  const notes = {
    service: "Waiting for the information service.",
    offline: "Waiting for an internet connection.",
    stay: "Lookup paused while Stay Offline is on.",
  };
  // `lines` is the size of the missing answer: 2 for an article, 1 for a fact, 0 for a picture with its own frame.
  function line(text, active = false, lines = 2) {
    const kind = proposal();
    const redacted = active && kind === "b";
    const mark =
      active && kind === "a" ? el("span", { class: "status-mark turning", "aria-hidden": "true" }, K.spinner()) : null;
    return el(
      "div",
      { class: "page-lookup t-subheadline secondary", role: "status" },
      el(
        "div",
        { class: "page-lookup-line" },
        mark,
        el(
          "span",
          {},
          text,
          redacted && lines === 1 ? el("span", { class: "page-lookup-fact", "aria-hidden": "true" }) : null,
        ),
      ),
      redacted && lines === 2
        ? el("div", { class: "page-lookup-redacted", "aria-hidden": "true" }, el("span"), el("span"))
        : null,
    );
  }
  function factSlot(answer, message, active) {
    // Keep room for the same proposal and all wait messages at each text size, including after the answer arrives.
    const room = (node) => el("div", { class: "lookup-facts-room", "aria-hidden": "true" }, node);
    const display = message ? line(message, active, 1) : el("span", {}, answer);
    return el(
      "div",
      { class: "lookup-facts" },
      room(el("span", {}, answer)),
      room(line("Looking up dates…", true, 1)),
      ...Object.values(notes).map((text) => room(line(text))),
      display,
    );
  }
  K.pageLookup = { line, notes, factSlot };
})();
