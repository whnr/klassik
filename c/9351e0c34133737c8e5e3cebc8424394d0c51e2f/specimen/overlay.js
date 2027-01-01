// The player overlay of player.html. The pill's cover opens it. A drag down on its handle, or a tap on another tab, closes it.
// The overlay shows player.html in a frame; the frame follows the clock of the tab under it.

(() => {
  const { el, chrome, params } = K;
  const root = document.documentElement;
  let sheet = null;
  let frame = null;
  let closing = false;

  function build() {
    if (sheet) return;
    closing = false;
    frame = el("iframe", {
      title: "Player",
      src: K.href("player.html", {
        embed: "player",
        note: params.get("note"),
        cover: params.get("cover"),
        lang: params.get("lang"),
      }),
    });
    const grab = el("div", { class: "grab", role: "button", "aria-label": "Close the player" });
    sheet = el("div", { class: "player-overlay", role: "dialog", "aria-label": "Player" }, frame, grab);
    // A pull of 120 points, a fast flick or a tap closes the player; a shorter pull returns it.
    K.pullDown(grab, sheet, {
      fling: 240,
      leave: (speed) => close(null, speed),
      tap: () => close(),
      starts: () => !closing,
    });
    document.body.append(sheet);
    root.classList.add("player-open");
    K.setPlayerOpen(true);
  }

  function open() {
    if (!K.current() || sheet) return;
    build();
    K.rise(sheet);
  }

  function close(then, speed = 0) {
    if (!sheet || closing) return then?.();
    closing = true;
    K.sink(sheet, speed, () => {
      sheet.remove();
      sheet = null;
      frame = null;
      root.classList.remove("player-open");
      K.setPlayerOpen(false);
      then?.();
    });
  }

  // ?overlay=open opens the player with the page, without the slide, once the tab bar and the timeline stand.
  function init() {
    if (!K.current() || params.get("overlay") !== "open") return;
    build();
  }

  // The player shows what plays: when the queue ends, it closes and leaves no end message.
  K.onPlay(() => {
    if (sheet && !K.current()) close();
  });

  chrome.overlay = { open, close, init, isOpen: () => Boolean(sheet) };
})();
