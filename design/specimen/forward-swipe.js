// The forward swipe. A drag to the left from the right screen edge does what the forward button does.
// - No page follows the finger. The page opens when the finger lifts, with the push of the system.
// - Past half the width, or with a fling, it opens. A shorter drag changes nothing.
// - The edge is the edge zone of iOS, which has no documented width. The 20 points here only draw it.
// - It starts only while the forward button shows. At any other time the edge belongs to the rows.
// - A timeline on the right owns that edge, and the chart of the Chronology owns its sideways drags. There the
//   forward button does the work.
// - From this edge the swipe wins over the row actions (Play Next, Add to Queue). They open from the rest of the row.
// - It does not start on the tab bar, the mini player, the open player or a sheet. A sheet or the player that opens
//   during the drag ends it.
(() => {
  const { way, chrome } = K;
  const EDGE = 20;
  const START = 10;
  let drag = null;
  let lifted = false;

  const free = () => {
    const { classList, dataset } = document.documentElement;
    const timeline = classList.contains("has-timeline") && dataset.side !== "left";
    // The player and every sheet are dialogs.
    const covered = document.querySelector('[role="dialog"]');
    return way.next() && !timeline && !covered && !chrome.app.querySelector(".chart");
  };

  const listen = (type, f) => addEventListener(type, f, { capture: true });
  listen("pointerdown", (e) => {
    if ((drag && drag.id !== e.pointerId) || e.button || e.clientX < innerWidth - EDGE) return;
    if (!e.target.closest(".app") || !free()) return;
    drag = { id: e.pointerId, target: e.target, x: e.clientX, y: e.clientY, dx: 0, speed: 0, at: e.timeStamp };
  });
  listen("pointermove", (e) => {
    if (drag?.id !== e.pointerId) return;
    const dx = Math.max(0, drag.x - e.clientX);
    const dy = Math.abs(e.clientY - drag.y);
    if (!drag.sideways) {
      if (Math.max(dx, dy) < START) return;
      if (dy >= dx || !free()) {
        drag = null;
        return;
      }
      drag.sideways = true;
      // The row under the finger lets go of the touch.
      drag.target.dispatchEvent(new PointerEvent("pointercancel", { bubbles: true, pointerId: e.pointerId }));
    }
    e.stopPropagation();
    drag.speed = ((dx - drag.dx) / Math.max(1, e.timeStamp - drag.at)) * 1000;
    Object.assign(drag, { dx, at: e.timeStamp });
  });
  const end = (e) => {
    // The cancel that this file sends to the row is not the end of the drag.
    if (!e.isTrusted || drag?.id !== e.pointerId) return;
    if (drag.sideways) {
      e.stopPropagation();
      lifted = true;
      setTimeout(() => (lifted = false));
      const rested = e.timeStamp - drag.at > 50;
      const reach = drag.dx + (rested ? 0 : drag.speed / 4);
      if (e.type === "pointerup" && reach > innerWidth / 2 && free()) way.forward();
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
})();
