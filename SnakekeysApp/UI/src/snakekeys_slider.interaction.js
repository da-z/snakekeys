/** A slider: the value follows the pointer in tenths; letting go sends it, named, to the app. */
const PAD = 14;
const at = (s, ui) => {
  const t = Math.max(0, Math.min(1, (ui.x - PAD) / (ui.w - 2 * PAD)));
  return Math.round((s.min + t * (s.max - s.min)) * 10) / 10;
};
const step = (s, d) => Math.max(s.min, Math.min(s.max, Math.round((s.value + d) * 10) / 10));
const sent = (s, value) => ({ value, $cmd: "slider", $args: { name: s.name, value } });

export default () => ({
  press(s, ui) { if (s.disabled) return; return { value: at(s, ui) }; },
  drag(s0, dx, dy, ui) { if (s0.disabled) return; return { value: at(s0, ui) }; },
  release(s) { if (s.disabled) return; return { $cmd: "slider", $args: { name: s.name, value: s.value } }; },
  key(s, k) {
    if (s.disabled) return;
    const d = k.key === "ArrowLeft" || k.key === "ArrowDown" ? -0.1 : k.key === "ArrowRight" || k.key === "ArrowUp" ? 0.1 : 0;
    if (d) return sent(s, step(s, d));
  },
});
