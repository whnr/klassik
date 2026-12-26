// Under review: the forward swipe. A drag to the left from the right screen edge brings the page that Back left.
// - It starts only while the forward button shows. At any other time the edge belongs to the timeline and the rows.
// - The first 10 points decide. Sideways is the page, also on the timeline. Up or down is the timeline or the scroll,
//   and the touch stays with it. So the timeline keeps its taps and its scrub on either edge.
// - From this edge the swipe wins over the row actions (Play Next, Add to Queue). They open from the rest of the row.
// - It does not start on the tab bar, the mini player, the open player or a sheet.
// - Past half the width, or with a fling, the page opens. Less puts it back.
// MOCK: the page that follows the finger shows only its title. The app shows the page.
(() => {
  const { el, way, motion } = K;
  const EDGE = 20;
  const START = 10;
  let drag = null;
  let plane = null;
  let lifted = false;

  const place = (x) => `translateX(${x}px)`;
  // The page below moves a third of the way, as under a system push.
  const put = (x) => {
    plane.style.transform = place(x);
    K.chrome.app.style.transform = place((x - innerWidth) / 3);
  };
  function clear() {
    plane?.remove();
    plane = null;
    K.chrome.app.style.transform = "";
  }
  function settle(open) {
    const from = innerWidth - drag.dx;
    const to = open ? 0 : innerWidth;
    const done = () => (open ? way.forward() : clear());
    put(to);
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return done();
    const run = (node, a, b) => node.animate({ transform: [place(a), place(b)] }, motion("glide"));
    run(K.chrome.app, (from - innerWidth) / 3, (to - innerWidth) / 3);
    run(plane, from, to).onfinish = done;
  }

  const listen = (type, f) => addEventListener(type, f, { capture: true });
  listen("pointerdown", (e) => {
    if (plane || e.button || !way.next() || e.clientX < innerWidth - EDGE) return;
    if (!e.target.closest(".app, .timeline")) return;
    drag = { id: e.pointerId, target: e.target, x: e.clientX, y: e.clientY, dx: 0, speed: 0, at: e.timeStamp };
  });
  listen("pointermove", (e) => {
    if (drag?.id !== e.pointerId) return;
    const dx = Math.max(0, drag.x - e.clientX);
    const dy = Math.abs(e.clientY - drag.y);
    if (!plane) {
      if (Math.max(dx, dy) < START) return;
      if (dy >= dx) {
        drag = null;
        return;
      }
      // The timeline or the row under the finger lets go of the touch.
      drag.target.dispatchEvent(new PointerEvent("pointercancel", { bubbles: true, pointerId: e.pointerId }));
      plane = el(
        "div",
        { class: "forward-page", "aria-hidden": "true" },
        el("div", { class: "page-head" }, el("h1", { class: "t-largeTitle" }, way.next().title || "")),
      );
      K.chrome.app.after(plane);
    }
    e.stopPropagation();
    drag.speed = ((dx - drag.dx) / Math.max(1, e.timeStamp - drag.at)) * 1000;
    Object.assign(drag, { dx, at: e.timeStamp });
    put(innerWidth - dx);
  });
  const end = (e) => {
    // The cancel that this file sends to the timeline or the row is not the end of the drag.
    if (!e.isTrusted || drag?.id !== e.pointerId) return;
    if (plane) {
      e.stopPropagation();
      lifted = true;
      setTimeout(() => (lifted = false));
      const rested = e.timeStamp - drag.at > 50;
      const reach = drag.dx + (rested ? 0 : drag.speed / 4);
      settle(e.type === "pointerup" && reach > innerWidth / 2);
    }
    drag = null;
  };
  listen("pointerup", end);
  listen("pointercancel", end);
  // A mouse sends a click after the drag. It must not open the row under it.
  listen("click", (e) => {
    if (!lifted) return;
    e.preventDefault();
    e.stopPropagation();
  });
  listen("pageshow", (e) => e.persisted && clear());
})();
