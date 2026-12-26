// Plays the arm games without a screen, to check their rules. Run: node test/games_test.js
const fs = require("fs"), path = require("path");
const page = fs.readFileSync(path.join(__dirname, "../web/index.html"), "utf8");
const code = page.slice(page.indexOf("const GAMES={"), page.indexOf("const armsUp="));
const best = { climb: 0, catch: 0, balance: 0 }; let saved = 0;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const GAMES = new Function("W", "H", "TAU", "clamp", "note1", "scream", "store", "best", "SFX", code + ";return GAMES")(128, 64, Math.PI * 2, clamp, () => {}, () => {}, () => saved++, best, {});
let bad = 0;
const check = (what, ok, got = "") => { console.log((ok ? "PASS " : "FAIL ") + what + (ok ? "" : ": " + got)); if (!ok) bad++; };
const DT = 0.04, quiet = { pull: 0, live: false, arms: [0, 0], push: [0, 0] };
/** Runs a game for some seconds. play(g) returns the input for each step. */
function run(G, g, seconds, play = () => quiet) { for (let t = 0; t < seconds && !g.over && !g.won; t += DT) G.run(g, DT, { ...quiet, ...play(g) }); return g; }

// Star Catcher: a player who follows the nearest star and dodges rings keeps every life.
let G = GAMES.catch, g = G.make();
run(G, g, 60, g => { const s = g.things.filter(s => s.x > 16).sort((a, b) => a.x - b.x)[0]; if (!s) return {};
  const want = s.rock ? (s.y > 32 ? s.y - 24 : s.y + 24) : s.y; return { push: [0, Math.abs(want - g.y) < 2 ? 0 : Math.sign(want - g.y)] }; });
check("catcher: a careful player catches stars", g.n >= 20 && g.lives >= 2, `${g.n} stars, ${g.lives} lives`);
g = run(G, G.make(), 120);
check("catcher: doing nothing ends the game", g.over > 0 && g.lives === 0, JSON.stringify({ over: g.over, lives: g.lives }));
g = G.make(); g.wait = 0; g.things = [{ x: 17, y: 32, v: 40, rock: 1 }]; G.run(g, DT, quiet);
check("catcher: a ring in the net costs a life", g.lives === 2 && g.n === 0, g.lives);
g = G.make(); g.wait = 0; g.t = 1; g.next = 9; g.things = [{ x: 17, y: 60, v: 40, rock: 1 }]; run(G, g, 2);
check("catcher: a ring that flies past is fine", g.lives === 3, g.lives);
best.catch = 0; saved = 0; g = G.make(); g.wait = 0; g.lives = 1; g.n = 9; g.next = 9; g.things = [{ x: 0, y: 60, v: 40 }]; run(G, g, 1);
check("catcher: the best score is kept", best.catch === 9 && saved === 1 && g.record, best.catch);
for (const y of [-1, 1]) { g = G.make(); run(G, g, 3, () => ({ push: [y, y] })); check("catcher: the net stays on the screen", g.y >= 9 && g.y <= 55, g.y); }
g = G.make(); G.run(g, DT, { ...quiet, live: true, arms: [0, 1] });
check("catcher: a raised arm lifts the net", g.y === 9, g.y);

// Balance: the ball rolls toward the lower arm, falls off if left alone, and can be kept on.
G = GAMES.balance; g = G.make(); g.wait = 0; g.ph = 0;
run(G, g, 1, () => ({ live: true, arms: [1, -1] }));
check("balance: the ball rolls toward the lower arm", g.u > 0.2, g.u);
g = G.make(); g.ph = 1; run(G, g, 300);
check("balance: left alone, the ball falls off", g.over > 0, g.t);
check("balance: the time is kept as the best", best.balance === Math.floor(g.t) && g.record, best.balance);
let worst = 1e9;
for (const ph of [0, 1, 2, 3, 4, 5]) { g = G.make(); g.ph = ph; run(G, g, 90, g => { const want = clamp(-(g.u * 3 + g.v * 2.5 + g.wind) / 2.4, -1, 1); return { live: true, arms: [want, -want] }; }); worst = Math.min(worst, g.t); }
check("balance: a steady player lasts over a minute", worst > 60, worst);

// Quick Draw: the first arm up after GO scores, an early one gives the point away, 3 points win.
G = GAMES.quick; g = G.make();
run(G, g, 1.6); check("quick: it waits before GO", g.phase === "wait", g.phase);
G.run(g, DT, { ...quiet, push: [-1, 0] });
check("quick: too soon gives the other side a point", g.s[0] === 0 && g.s[1] === 1 && g.foul === 1, g.s);
const toGo = g => { for (let i = 0; i < 400 && g.phase !== "go"; i++) G.run(g, DT, quiet); };
toGo(g); G.run(g, DT, { ...quiet, push: [-1, 0] });
check("quick: first up after GO scores", g.s[0] === 1 && g.s[1] === 1 && g.foul === 0, g.s);
toGo(g); G.run(g, DT, { ...quiet, push: [0, -1] }); toGo(g); G.run(g, DT, { ...quiet, push: [0, -1] }); run(G, g, 3);
check("quick: three points win", g.won === 2 && g.s[1] === 3, JSON.stringify(g));
g = G.make(); run(G, g, 3, () => ({ push: [-1, 0] }));
check("quick: it won't start while an arm is up", g.phase === "ready", g.phase);
g = G.make(); run(G, g, 1.6, () => ({ live: true, arms: [0.8, -0.2] })); for (let i = 0; i < 400 && g.phase !== "go"; i++) G.run(g, DT, { ...quiet, live: true, arms: [0.8, -0.2] });
check("quick: an arm that rests high is not a start", g.phase === "go" && g.s[0] + g.s[1] === 0, g.phase);
G.run(g, DT, { ...quiet, live: true, arms: [0.8, 0.3] });
check("quick: a real arm that rises scores", g.s[1] === 1, g.s);

// Every game can draw its preview and its other screens without failing.
const ctx = new Proxy({}, { get: (o, k) => k in o ? o[k] : () => ({ width: 8 }), set: (o, k, v) => { o[k] = v; return true; } });
const draw = new Function("W", "H", "TAU", "clamp", "note1", "scream", "store", "best", "SFX", "put", "line", "rr", "ghoul", "EYES", code + ";return GAMES")(128, 64, Math.PI * 2, clamp, () => {}, () => {}, () => {}, best, {}, () => {}, () => {}, () => {}, () => {}, { star: [0, () => {}] });
for (const [id, D] of Object.entries(draw)) { let err = ""; try { for (const more of [D.demo, {}, { over: 1, dead: 3, won: 1 }, { phase: "show", foul: 1 }, { phase: "wait" }]) D.draw(ctx, { ...D.make(), ...more }); } catch (e) { err = String(e); } check(id + ": draws", !err, err); }
process.exit(bad ? 1 : 0);
