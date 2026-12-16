// Offline prototype: how the library reads while Klassik cannot reach the server. Four looks of one rule:
// offline-dim dims each row that has nothing on this iPhone; offline-after and offline-before put a glyph after or
// before its title; offline-mark puts a glyph on what is on this iPhone instead. Online, rows carry no mark.
// The specimen bar sets the state: online, no network, server not answering, offline by choice, or nothing stored.
(() => {
  const { el, params, store, M } = K;
  const look = params.get("variant");
  document.documentElement.dataset.offline = look;

  const STATES = {
    online: "Online",
    network: "No network",
    server: "Server not answering",
    stay: "Offline by choice",
    empty: "No network, nothing stored",
  };
  const state = () => store("offline.state") || "network";
  const offline = () => state() !== "online";

  const GLYPH = {
    // Not on this iPhone: a cloud with a slash, as SF Symbols draws icloud.slash.
    off: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M7 18.5h9.5a4 4 0 0 0 .7-7.9A5.5 5.5 0 0 0 7.1 9 4.8 4.8 0 0 0 7 18.5z"/><path d="M4 4l16 16"/></svg>',
    // On this iPhone: a filled circle with an arrow down, as the system marks a download.
    on: '<svg viewBox="0 0 24 24" fill="currentColor"><path fill-rule="evenodd" d="M12 2.5a9.5 9.5 0 1 1 0 19 9.5 9.5 0 0 1 0-19zm.9 5.2a.9.9 0 0 0-1.8 0v6.1l-2.4-2.4a.9.9 0 1 0-1.3 1.3l3.9 3.9c.4.4.9.4 1.3 0l3.9-3.9a.9.9 0 1 0-1.3-1.3l-2.3 2.4z"/></svg>',
    network:
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M2.5 9a14 14 0 0 1 19 0M5.5 12.3a9.5 9.5 0 0 1 13 0M8.6 15.5a5 5 0 0 1 6.8 0"/><circle cx="12" cy="19" r="1.2" fill="currentColor"/><path d="M4 3.5l16 17"/></svg>',
  };

  // What is on this iPhone: whole downloaded or cached albums, and single cached recordings of two more albums.
  const WHOLE = [
    "0GVgnodpdATL1x3AGQIPqI",
    "1jh6ywbdsyJ6PfOURkSyOW",
    "5AhAJ4t6Q9HLhP3fjYHHhh",
    "4PYXmm1vLt0jIG465BRRWP",
    "5bjzP2Fi7OW10yXq9Kr3I0",
    "0rKpOKFRzHdNA0AgJ2K5CU",
    "6MbFGUFnJLoswdnWRoGffX",
  ];
  const SOME = { "64HbQV0X1HES4YXv4Z2nCJ": 3, "48AK227YutuHSSq3DlZ7Ad": 2 };
  let on = null;
  function stored() {
    if (on) return on;
    on = new Set();
    if (state() === "empty") return on;
    for (const id of WHOLE) for (const r of M.albums.get(id)?.recordings || []) on.add(r.id);
    for (const [id, n] of Object.entries(SOME))
      for (const r of (M.albums.get(id)?.recordings || []).slice(0, n)) on.add(r.id);
    return on;
  }
  const recOn = (r) => stored().has(r.id);
  const albumWhole = (a) => a.recordings.every(recOn);
  // A row dims at the highest level that has nothing on this iPhone inside it.
  function playable(url) {
    const file = url.pathname.split("/").pop();
    const q = url.searchParams;
    if (file === "player.html" && q.get("recording")) return recOn(M.recordings.get(q.get("recording")) || {});
    if (file === "player.html" && q.get("album")) return (M.albums.get(q.get("album"))?.recordings || []).some(recOn);
    if (file === "work.html" && q.get("work")) return (M.works.get(q.get("work"))?.recordings || []).some(recOn);
    if (file === "person.html" && q.get("name")) {
      const name = q.get("name");
      for (const r of M.recordings.values())
        if (r.composer === name || r.performers.some((p) => p.name === name)) if (recOn(r)) return true;
      return false;
    }
    return null;
  }

  // Offline, a work plays its first recording that is on this iPhone.
  const reference = K.referenceRecording;
  K.referenceRecording = (work) => {
    if (!offline()) return reference(work);
    const lists = K.recordingLists(work);
    return lists.recordings.find(recOn) || lists.partial.find(recOn) || reference(work);
  };

  const title = (a) => a.querySelector(".lib-name, .main > .t-body, .dp-text") || a;
  function glyph(kind) {
    return el("span", { class: `offline-glyph ${kind}`, "aria-hidden": "true", html: GLYPH[kind] });
  }
  function decorate(a) {
    const key = `${state()}|${look}`;
    if (a.dataset.offline === key) return;
    a.dataset.offline = key;
    a.classList.remove("off");
    for (const g of a.querySelectorAll(".offline-glyph")) g.remove();
    if (!offline()) return;
    const can = playable(new URL(a.href, location.href));
    if (can === null) return;
    if (look === "offline-dim" && !can) a.classList.add("off");
    if (look === "offline-after" && !can) title(a).append(glyph("off"));
    if (look === "offline-before" && !can) title(a).prepend(glyph("off"));
    if (look === "offline-mark" && can) title(a).append(glyph("on"));
  }

  // The Play buttons of a page whose item has nothing on this iPhone, with the reason under them.
  function pageButtons() {
    if (!offline()) return;
    const q = params;
    const file = location.pathname.split("/").pop();
    let can = null;
    let albumOn = null;
    if (file === "work.html")
      can = playable(
        new URL(
          `work.html?work=${encodeURIComponent(q.get("work") || "Ludwig van Beethoven|Symphony No. 5 in C minor, Op. 67")}`,
          location.href,
        ),
      );
    if (file === "player.html" && (q.get("recording") || q.get("album"))) {
      can = playable(new URL(location.href));
      const album = q.get("album") ? M.albums.get(q.get("album")) : M.recordings.get(q.get("recording"))?.album;
      albumOn = album ? albumWhole(album) : null;
    }
    if (can === null) return;
    for (const row of document.querySelectorAll(".page-head ~ .button-row, .button-row")) {
      if (row.dataset.offline) continue;
      row.dataset.offline = "1";
      const buttons = [...row.querySelectorAll("button.capsule")];
      buttons.forEach((b, i) => {
        const playsAlbum = /Play Album/.test(b.textContent);
        if (!can || (playsAlbum && !albumOn)) b.disabled = true;
        if (i === 0 && !can) b.setAttribute("aria-describedby", "offline-why");
      });
      if (!can)
        row.after(el("p", { id: "offline-why", class: "offline-why t-footnote secondary" }, "Not on this iPhone"));
    }
  }

  // The quiet line under the Library title. It names the cause and holds the switch.
  const LINE = {
    network: "This iPhone has no network. Music on this iPhone plays.",
    server: "The server does not answer. Music on this iPhone plays.",
    stay: "Offline, as you chose. Music on this iPhone plays.",
    empty: "This iPhone has no network. Music on this iPhone plays.",
  };
  function libraryLine() {
    const head = document.querySelector(".page-head");
    if (!head || !document.querySelector(".lib-row") || document.querySelector(".offline-line")) return;
    if (!offline()) return;
    const choose = (next) => {
      store("offline.state", next);
      location.reload();
    };
    const button =
      state() === "stay"
        ? el("button", { class: "link", onclick: () => choose("network") }, "Go Online")
        : el("button", { class: "link", onclick: () => choose("stay") }, "Stay Offline");
    head.after(
      el(
        "p",
        { class: "offline-line t-footnote secondary", role: "status" },
        el("span", { class: "offline-glyph network", "aria-hidden": "true", html: GLYPH.network }),
        el("span", {}, LINE[state()], " ", button),
      ),
    );
  }

  // The last default row of the Library: what is on this iPhone, whole albums as albums, the rest as recordings.
  function iphoneRow() {
    const first = document.querySelector(".lib-row");
    const host = first?.parentElement;
    if (!host || host.closest(".sheet, .frame") || document.querySelector(".offline-row")) return;
    const lead = (r) => r.performers[0]?.name || r.album.displayArtist || r.album.artist || "Various artists";
    const items = [];
    const seen = new Set();
    for (const r of M.recordings.values()) {
      if (!recOn(r) || seen.has(r.album.id)) continue;
      if (r.album.recordings.length > 1 && albumWhole(r.album)) {
        seen.add(r.album.id);
        items.push({
          name: r.album.name,
          fact: lead(r),
          album: r.album,
          href: K.href("player.html", { album: r.album.id, back: "Library" }),
        });
      } else {
        items.push({
          name: r.work || r.album.name,
          fact: lead(r),
          album: r.album,
          href: K.href("player.html", { recording: r.id, back: "Library" }),
        });
      }
    }
    const card = (x) =>
      el(
        "a",
        { class: "lib-card covers", href: x.href },
        el("div", { class: "lib-img" }, K.coverImage(x.album, "cover", 500)),
        el(
          "div",
          { class: "lib-cap" },
          el("div", { class: "lib-name t-subheadline" }, x.name),
          el("div", { class: "lib-fact t-footnote secondary" }, x.fact),
        ),
      );
    const head = el(
      "a",
      { class: "section-head lib-head t-footnote", href: "#" },
      el("span", {}, "On this iPhone"),
      el("span", { class: "link", html: K.ICON.chevron }),
    );
    head.addEventListener("click", (e) => {
      e.preventDefault();
      const t = K.toast("The list page of this row comes in a later round");
      document.body.append(t);
      setTimeout(() => t.remove(), 1600);
    });
    const body = items.length
      ? el("div", { class: "lib-strip covers" }, ...items.slice(0, 12).map(card))
      : el("p", { class: "offline-hint t-subheadline secondary" }, "Music you download or play shows here.");
    host.after(el("div", { class: "lib-row offline-row" }, el("div", {}, head, body)));
  }

  function barControl() {
    const bar = document.querySelector(".specimen-bar");
    if (!bar || bar.querySelector(".offline-state")) return;
    bar.append(
      el(
        "select",
        {
          class: "offline-state",
          "aria-label": "Offline state",
          onchange: (e) => {
            store("offline.state", e.target.value);
            location.reload();
          },
        },
        ...Object.entries(STATES).map(([k, label]) => el("option", { value: k, selected: state() === k }, label)),
      ),
    );
  }

  let queued = false;
  function scan() {
    queued = false;
    if (!M.recordings.size) return;
    barControl();
    libraryLine();
    iphoneRow();
    pageButtons();
    for (const a of document.querySelectorAll("a.row, a.lib-card, .lib-pick a.title")) decorate(a);
  }
  new MutationObserver(() => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(scan);
  }).observe(document.documentElement, { childList: true, subtree: true });
})();
