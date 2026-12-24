// Checks that motor music keeps a melody's notes. Run: node test/tune_test.js
const fs = require("fs"), path = require("path");
const page = fs.readFileSync(path.join(__dirname, "../web/index.html"), "utf8");
const code = page.slice(page.indexOf("const HOP="), page.indexOf("const tuneSpeed="));
global.OfflineAudioContext = class {            // stands in for the browser: the test sound is already 11025 Hz mono
  createBufferSource() { return { connect() {}, start() {}, set buffer(b) { OfflineAudioContext.b = b; } }; }
  async startRendering() { return OfflineAudioContext.b; }
};
const findTune = new Function("TAU", code + ";return findTune")(Math.PI * 2);
const R = 11025, LEN = 0.5;
async function check(name, notes) {
  const d = new Float32Array(R * (LEN * notes.length + 1));
  notes.forEach((n, i) => {
    const f = 261.63 * 2 ** (n / 12);
    for (let k = 0; k < R * LEN; k++) { const t = k / R; d[Math.floor(i * R * LEN) + k] = 0.4 * Math.exp(-2 * t) * [1, 0.4, 0.2].reduce((s, a, h) => s + a * Math.sin(2 * Math.PI * f * (h + 1) * t), 0); }
  });
  const tune = await findTune({ duration: d.length / R, getChannelData: () => d });
  const got = notes.map((_, i) => tune[Math.floor((i + 0.5) * LEN / 0.04)]), low = Math.min(...notes);
  const ok = got.every((g, i) => g === notes[i] - low) && tune[tune.length - 4] === -1 && [...tune].every(v => v >= -1 && v <= 19);
  console.log(ok ? "PASS" : "FAIL", name, got.join(" "));
  return ok;
}
(async () => {
  const all = [await check("arpeggio", [0, 4, 7, 12, 7, 4, 2, 5, 9, 14]), await check("ode to joy", [4, 4, 5, 7, 7, 5, 4, 2, 0, 0, 2, 4, 4, 2, 2]), await check("low scale", [-3, -1, 0, 2, 4, 5, 7, 9])];
  process.exit(all.every(Boolean) ? 0 : 1);
})();
