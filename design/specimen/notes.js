// The listening notes of a playing row, shared by the player and the notes page. The texts come in English and
// German: `?lang=de` picks German, as the iPhone's per-app language does.
(() => {
  const { el } = K;
  const lang = new URLSearchParams(location.search).get("lang") === "de" ? "de" : "en";
  const TEXT = {
    en: {
      add: "Add a note here",
      write: "Write the note",
      start: "Start here",
      end: "End here",
      cancel: "Cancel",
      save: "Save",
      deleted: "Note deleted",
      undo: "Undo",
      delete: "Delete",
    },
    de: {
      add: "Hier eine Notiz hinzufügen",
      write: "Notiz schreiben",
      start: "Start",
      end: "Ende",
      cancel: "Abbrechen",
      save: "Speichern",
      deleted: "Notiz gelöscht",
      undo: "Rückgängig",
      delete: "Löschen",
    },
  };
  const t = (key) => TEXT[lang][key];

  // A note is { at, span?, text }. The time reads "1:32" for a moment and "1:32–2:12" for a span.
  const when = (n) => K.time(n.at) + (n.span ? `–${K.time(n.at + n.span)}` : "");

  // A mark sets one end to the playing time. The earlier of the two is the start, so a scrub back still gives a span.
  function mark(n, which, now) {
    const other = which === "start" ? (n.span ? n.at + n.span : null) : n.at;
    const from = Math.min(now, other ?? now);
    const to = Math.max(now, other ?? now);
    n.at = from;
    n.span = to - from || undefined;
  }

  const TRASH =
    '<svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true"><path fill="currentColor" d="M6 1h4l.5 1.5H14V4H2V2.5h3.5zM3 5h10l-.7 9.2a1 1 0 0 1-1 .8H4.7a1 1 0 0 1-1-.8z"/></svg>';

  // A note in the list: its time plays from there, its text opens the note for editing. A swipe reveals Delete under
  // the row. The row's own tint stays in place and only the note slides over it.
  function row(n, { play, edit, swiped = false }) {
    const note = el(
      "div",
      { class: "note t-subheadline" },
      el("button", { class: "at nums", onclick: play }, when(n)),
      el("button", { class: "text", onclick: edit }, n.text),
    );
    return el(
      "div",
      { class: "note-swipe" + (swiped ? " swiped" : "") },
      note,
      el("button", { class: "delete-action destructive t-subheadline", html: TRASH + `<span>${t("delete")}</span>` }),
    );
  }

  // The open note, for a new note and an edited note alike. Start and End show wherever a time can be set: the
  // player, where the listener scrubs to the place and taps. A row that does not play has neither.
  function editor(n, { canMark, now, onSave, onCancel, onText, onMark }) {
    const at = el("span", { class: "at nums t-subheadline" }, when(n));
    const input = el("textarea", {
      class: "note-input t-subheadline",
      placeholder: t("write"),
      enterkeyhint: "done",
      rows: 1,
    });
    input.value = n.text;
    input.addEventListener("input", () => {
      n.text = input.value;
      if (onText) onText();
    });
    input.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        onSave();
      }
    });
    const marker = (which) =>
      el(
        "button",
        {
          class: "t-subheadline",
          onclick: () => {
            mark(n, which, Math.floor(now()));
            at.textContent = when(n);
            onMark?.();
          },
        },
        t(which),
      );
    const marks = [];
    if (canMark) marks.push(marker("start"), marker("end"));
    return {
      input,
      node: el(
        "div",
        { class: "note-edit" },
        el("div", { class: "note-line" }, at, input),
        el(
          "div",
          { class: "note-actions" },
          el("div", { class: "group" }, ...marks),
          el(
            "div",
            { class: "group" },
            el("button", { class: "cancel-note t-subheadline", onclick: onCancel }, t("cancel")),
            el("button", { class: "save-note t-subheadline", onclick: onSave }, t("save")),
          ),
        ),
      ),
    };
  }

  function addButton(onclick) {
    return el("button", { class: "add-note t-subheadline", onclick }, t("add"));
  }

  // The toast that follows a delete, as the app draws it today: a capsule of material, the text in the subheadline
  // and Undo in the headline, in the tint.
  function toast(onUndo) {
    return el(
      "div",
      { class: "undo-toast" },
      el(
        "div",
        { class: "box", role: "status" },
        el("span", { class: "message t-subheadline" }, t("deleted")),
        el("button", { class: "undo t-headline", onclick: onUndo }, t("undo")),
      ),
    );
  }

  K.notes = { lang, t, when, row, editor, addButton, toast };
})();
