// Control Hand website: the paired-dial preview. It uses no camera, plays no sound and talks to no
// app. Like the app, a hand engages after a brief hold, twisting right raises the level and left
// lowers it five points at a time within 0–100, a relaxed hand keeps its last angle, and the next
// engagement starts again from 0°. The 15° step, hold time and starting levels are illustrative,
// not the app's tuning. — Claude Opus 5.5
(() => {
  "use strict";

  document.documentElement.classList.add("js");

  const STEP_DEGREES = 15;
  const STEP_LEVEL = 5;
  const LIMIT = 90;
  const HOLD_MS = 300;       // a pointer on the dial holds briefly before it engages
  const KEY_RELAX_MS = 1500; // keyboard twists relax after a pause, like lowering your hand
  const KEY_STEPS = new Map([
    ["ArrowRight", STEP_DEGREES], ["ArrowUp", STEP_DEGREES],
    ["ArrowLeft", -STEP_DEGREES], ["ArrowDown", -STEP_DEGREES],
    ["PageUp", STEP_DEGREES * 3], ["PageDown", -STEP_DEGREES * 3],
    ["Home", -Infinity], ["End", Infinity],
  ]);
  const PHASE_LABELS = { idle: "Idle", holding: "Holding…", engaged: "Engaged" };

  const clamp = (value, low, high) => Math.min(high, Math.max(low, value));
  // Steps count outward from 0° in both directions, so the first step each way is one full 15°.
  const detent = (angle) => Math.trunc(angle / STEP_DEGREES);

  // Same wording as the app's knob: "0°", "30° right", "15° left".
  function twistLabel(angle) {
    const degrees = Math.round(angle);
    if (degrees === 0) return "0°";
    return degrees > 0 ? `${degrees}° right` : `${-degrees}° left`;
  }

  document.querySelectorAll("[data-hand]").forEach(initHand);

  function initHand(hand) {
    const dial = hand.querySelector("[data-dial]");
    const turn = hand.querySelector("[data-turn]");
    const ring = hand.querySelector("[data-ring]");
    const levelText = hand.querySelector("[data-level-value]");
    const phaseText = hand.querySelector("[data-phase-label]");
    const twistText = hand.querySelector("[data-twist-label]");
    const range = hand.querySelector("input[type='range']");
    if (!dial || !turn || !ring || !levelText || !phaseText || !twistText || !range) return;

    const target = hand.dataset.target || "";
    const state = {
      level: clamp(Number(hand.dataset.level) || 0, 0, 100),
      angle: 0,
      phase: "idle",
    };
    let drag = null;     // a pointer twisting the dial itself
    let sliding = false; // a pointer on the slider
    let holdTimer = 0;
    let relaxTimer = 0;

    function render() {
      const twist = twistLabel(state.angle);
      hand.dataset.phase = state.phase;
      turn.style.setProperty("--turn", `${state.angle.toFixed(1)}deg`);
      ring.style.strokeDasharray = `${state.level} 100`;
      levelText.textContent = String(state.level);
      phaseText.textContent = PHASE_LABELS[state.phase];
      twistText.textContent = twist;
      range.value = String(Math.round(state.angle));
      range.setAttribute("aria-valuetext", `${twist}, ${target} ${state.level}%`);
    }

    // Relative, like the app: each 15° boundary crossed moves the level one step from where it is.
    function twistTo(next) {
      const angle = clamp(next, -LIMIT, LIMIT);
      const from = detent(state.angle);
      const to = detent(angle);
      const direction = Math.sign(to - from);
      for (let step = from; step !== to; step += direction) {
        state.level = clamp(state.level + direction * STEP_LEVEL, 0, 100);
      }
      state.angle = angle;
      render();
    }

    // A fresh hand starts from 0°; the slider keeps its position so a click never jumps the level.
    function engage(fromZero) {
      window.clearTimeout(holdTimer);
      state.phase = "engaged";
      if (fromZero) state.angle = 0;
      render();
    }

    function relax() {
      window.clearTimeout(holdTimer);
      window.clearTimeout(relaxTimer);
      drag = null;
      sliding = false;
      dial.classList.remove("is-dragging");
      if (state.phase === "idle") return;
      state.phase = "idle";
      render();
    }

    function relaxSoon() {
      window.clearTimeout(relaxTimer);
      relaxTimer = window.setTimeout(relax, KEY_RELAX_MS);
    }

    // 0° at the top, clockwise positive, matching a twist right.
    function pointerAngle(event) {
      const box = dial.getBoundingClientRect();
      const x = event.clientX - (box.left + box.width / 2);
      const y = box.top + box.height / 2 - event.clientY;
      return {
        degrees: (Math.atan2(x, y) * 180) / Math.PI,
        nearCentre: Math.hypot(x, y) < box.width * 0.08,
      };
    }

    // ---------------------------------------------------------------- the dial
    dial.addEventListener("pointerdown", (event) => {
      if (drag || !event.isPrimary || event.button !== 0) return;
      event.preventDefault();
      window.clearTimeout(relaxTimer);
      if (dial.setPointerCapture) dial.setPointerCapture(event.pointerId);
      drag = { id: event.pointerId, last: pointerAngle(event).degrees, twist: 0 };
      dial.classList.remove("is-dragging");
      state.phase = "holding";
      render();
      holdTimer = window.setTimeout(() => {
        if (!drag) return;
        drag.twist = 0;
        engage(true);
      }, HOLD_MS);
    });

    dial.addEventListener("pointermove", (event) => {
      if (!drag || event.pointerId !== drag.id) return;
      const { degrees, nearCentre } = pointerAngle(event);
      let delta = degrees - drag.last;
      if (delta > 180) delta -= 360;
      if (delta < -180) delta += 360;
      drag.last = degrees;
      // While holding, the starting angle simply follows the pointer.
      if (nearCentre || state.phase !== "engaged") return;
      dial.classList.add("is-dragging");
      drag.twist = clamp(drag.twist + delta, -LIMIT, LIMIT);
      twistTo(drag.twist);
    });

    const endDrag = (event) => {
      if (drag && event.pointerId === drag.id) relax();
    };
    ["pointerup", "pointercancel", "lostpointercapture"].forEach((type) => {
      dial.addEventListener(type, endDrag);
    });

    // ---------------------------------------------------------------- the slider
    range.addEventListener("pointerdown", (event) => {
      if (!event.isPrimary) return;
      sliding = true;
      window.clearTimeout(relaxTimer);
      if (state.phase !== "engaged") engage(false);
    });
    const endSlide = () => {
      if (sliding) relax();
    };
    window.addEventListener("pointerup", endSlide);
    window.addEventListener("pointercancel", endSlide);

    // Pointer drags on the slider and assistive-technology adjustments arrive here.
    range.addEventListener("input", () => {
      if (state.phase !== "engaged") engage(false);
      twistTo(Number(range.value));
      if (!sliding) relaxSoon();
    });

    // Keys twist in 15° steps. After a pause the hand relaxes, and the next key starts from 0°,
    // so you can keep turning past the end of the slider.
    range.addEventListener("keydown", (event) => {
      if (event.altKey || event.ctrlKey || event.metaKey) return;
      if (event.key === "Escape") {
        if (state.phase === "idle") return;
        event.preventDefault();
        relax();
        return;
      }
      if (!KEY_STEPS.has(event.key)) return;
      event.preventDefault();
      if (state.phase !== "engaged") engage(true);
      twistTo(state.angle + KEY_STEPS.get(event.key));
      relaxSoon();
    });

    range.addEventListener("blur", () => {
      if (!drag && !sliding) relax();
    });

    range.disabled = false;
    render();
  }
})();
