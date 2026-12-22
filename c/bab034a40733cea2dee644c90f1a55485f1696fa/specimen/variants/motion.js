// Motion looks: three ways for Klassik's own drawn views to move. Each look sets the four motion transitions and
// what moves when a row opens and when the next item takes the timeline. A spring is written as SwiftUI names it,
// spring(response, dampingFraction), and drawn in CSS as a linear() curve of its step response, so the phone shows
// the curve that the app would run. System sheets, menus and row swipes keep one motion in every look.
// A finger that lifts hands its speed to the spring (K.handOff), so the view goes on from there. A tap has no speed.
(() => {
  const root = document.documentElement;
  const LOOKS = {
    // Crisp: short and exact, no overshoot. A row's content fades in at once; the next timeline fades in.
    crisp: {
      inPlace: { response: 0.2, damping: 1 },
      open: { response: 0.3, damping: 1 },
      rise: { response: 0.35, damping: 1 },
      glide: { response: 0.35, damping: 1 },
      rowOpen: "fade",
      timeline: "fade",
      distance: 24,
    },
    // Smooth: the SwiftUI default spring, with no bounce. A row grows to its height; the next timeline grows
    // from the top as one piece.
    smooth: {
      inPlace: { response: 0.3, damping: 1 },
      open: { response: 0.45, damping: 1 },
      rise: { response: 0.5, damping: 1 },
      glide: { response: 0.55, damping: 1 },
      rowOpen: "grow",
      timeline: "grow",
      distance: 120,
    },
    // Rubato: slower, with a small settle. A row grows, then its content follows; the next timeline grows
    // segment by segment, as the movements will play.
    rubato: {
      inPlace: { response: 0.4, damping: 1 },
      open: { response: 0.55, damping: 0.85 },
      rise: { response: 0.65, damping: 0.85 },
      glide: { response: 0.75, damping: 0.8 },
      rowOpen: "follow",
      timeline: "sequence",
      distance: 160,
    },
  };
  const look = LOOKS[root.dataset.motion];
  if (!look) return;
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // The step response of a spring, sampled until it stays within 0.4 % of rest.
  function spring({ response, damping }) {
    const w = (2 * Math.PI) / response;
    const wd = w * Math.sqrt(Math.max(0, 1 - damping * damping));
    const x = (t) =>
      damping >= 1
        ? 1 - (1 + w * t) * Math.exp(-w * t)
        : 1 - Math.exp(-damping * w * t) * (Math.cos(wd * t) + ((damping * w) / wd) * Math.sin(wd * t));
    let settle = 0;
    for (let t = 0; t < 3; t += 0.001) if (Math.abs(1 - x(t)) > 0.004) settle = t;
    const steps = 40;
    const points = Array.from({ length: steps + 1 }, (_, i) => (i === steps ? 1 : +x((settle * i) / steps).toFixed(4)));
    return { ms: Math.round(settle * 1000), easing: `linear(${points.join(", ")})` };
  }

  const ms = {};
  for (const kind of ["inPlace", "open", "rise", "glide"]) {
    const p = look[kind];
    // ADR 0021: Reduce Motion replaces each transition with a cross-fade of motion.duration.quick.
    const s = reduce ? { ms: 150, easing: "linear" } : spring(p);
    ms[kind] = s.ms;
    const name = `--motion-transition-${kind}`;
    root.style.setProperty(name + "-duration", s.ms + "ms");
    root.style.setProperty(name + "-easing", s.easing);
    root.style.setProperty(name + "-label", `"spring(${p.response}, ${p.damping}) ${s.ms} ms"`);
  }
  root.style.setProperty("--motion-rise-distance", (reduce ? 0 : look.distance) + "px");
  if (reduce) return;

  // ---------- The hand-over from the finger to the spring ----------
  // iOS draws the swipe of a list row with its own spring, whatever the look.
  const SYSTEM = { response: 0.4, damping: 1 };
  // Only the last moment before the lift counts, so a swipe that speeds up hands over its final speed, not its mean.
  const LIFT_WINDOW = 50;
  let trail = [];
  let lifted = 0;
  const point = (e) => ({ x: e.clientX, y: e.clientY, at: e.timeStamp });
  const listen = (type, f) => document.addEventListener(type, f, { capture: true, passive: true });
  listen("pointerdown", (e) => {
    trail = [point(e)];
  });
  listen("pointermove", (e) => {
    trail.push(point(e));
    while (trail.length > 2 && e.timeStamp - trail[1].at >= LIFT_WINDOW) trail.shift();
  });
  listen("pointerup", (e) => {
    lifted = e.timeStamp;
  });
  listen("pointercancel", () => {
    trail = [];
  });

  /** The speed of the finger at lift-off on an axis, in points per second. A finger that rested first has none. */
  function speed(axis) {
    const first = trail[0];
    const last = trail.at(-1);
    if (trail.length < 2 || lifted - last.at > LIFT_WINDOW) return 0;
    return ((last[axis] - first[axis]) / Math.max(1, last.at - first.at)) * 1000;
  }

  /** Runs a value to its rest point on the spring of a transition, from the speed of the finger at lift-off.
      step gets each value; done runs at rest. Returns the function that stops it, so a finger can catch the view. */
  function settle({ kind, axis, from, to, step, done }) {
    const { response, damping } = look[kind] || SYSTEM;
    const w = (2 * Math.PI) / response;
    const wd = w * Math.sqrt(Math.max(0, 1 - damping * damping));
    const y0 = from - to;
    const v0 = speed(axis);
    const b = v0 + damping * w * y0;
    const offset = (t) =>
      Math.exp(-damping * w * t) * (wd ? y0 * Math.cos(wd * t) + (b / wd) * Math.sin(wd * t) : y0 + b * t);
    let frame = 0;
    let start = null;
    const run = (now) => {
      // The frame after the lift already moves, so the view does not stand still for one frame.
      start ??= now - 1000 / 60;
      const t = (now - start) / 1000;
      const y = offset(t);
      if (Math.abs(y) < 0.5 && Math.abs(offset(t + 0.02) - y) < 0.5) {
        step(to);
        done?.();
        return;
      }
      step(to + y);
      frame = requestAnimationFrame(run);
    };
    frame = requestAnimationFrame(run);
    return () => cancelAnimationFrame(frame);
  }

  // The distance that a fling carries a view, in seconds of its speed. The app uses the same share.
  K.handOff = { speed, settle, ahead: (axis) => speed(axis) * 0.25 };

  const easing = (kind) => getComputedStyle(root).getPropertyValue(`--motion-transition-${kind}-easing`);

  // A row that opens: its head keeps its place, and the content below it fades in, grows, or grows and then follows.
  function openRow(box) {
    const height = box.getBoundingClientRect().height;
    const t = { duration: ms.open, easing: easing("open") };
    if (look.rowOpen === "fade") {
      box.animate({ opacity: [0, 1] }, { duration: ms.inPlace, easing: easing("inPlace") });
      return;
    }
    box.style.overflow = "hidden";
    const grow = box.animate({ height: ["0px", height + "px"] }, t);
    grow.onfinish = grow.oncancel = () => box.style.removeProperty("overflow");
    const fade = look.rowOpen === "follow" ? { ...t, delay: ms.open * 0.25 } : t;
    box.animate({ opacity: [0, 1] }, { ...fade, fill: "backwards" });
  }

  // The page redraws a row when it opens, so the row is found again by its head's text.
  let opening = null;
  document.addEventListener(
    "click",
    (e) => {
      const head = e.target.closest?.('[aria-expanded="false"]');
      opening = head ? head.textContent : null;
      if (!head) return;
      requestAnimationFrame(() => {
        const now = [...document.querySelectorAll('[aria-expanded="true"]')].find((h) => h.textContent === opening);
        opening = null;
        const box = now?.nextElementSibling;
        if (box && !box.hidden) openRow(box);
      });
    },
    true,
  );

  // The next item takes the timeline: its segments fade in, grow from the top as one, or grow one after another.
  let shown = null;
  function newTimeline(bar) {
    const item = K.current?.();
    if (!item || item.id === shown) return;
    const first = shown === null;
    shown = item.id;
    if (first) return;
    const segs = [...bar.querySelectorAll(".seg")];
    const t = { duration: ms.rise, easing: easing("rise"), fill: "backwards" };
    if (look.timeline === "fade") {
      bar.animate({ opacity: [0, 1] }, { duration: ms.inPlace, easing: easing("inPlace") });
    } else if (look.timeline === "grow") {
      bar.animate({ transform: ["scaleY(0)", "scaleY(1)"], transformOrigin: ["top", "top"] }, t);
    } else {
      const step = Math.min(60, ms.rise / Math.max(1, segs.length));
      for (const [i, seg] of segs.entries())
        seg.animate(
          { transform: ["scaleY(0)", "scaleY(1)"], transformOrigin: ["top", "top"] },
          { ...t, delay: i * step },
        );
    }
  }
  new MutationObserver((records) => {
    for (const r of records) if (r.target.classList?.contains("bar")) newTimeline(r.target);
  }).observe(document, { childList: true, subtree: true });
})();
