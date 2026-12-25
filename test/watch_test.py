"""Eilik runs itself, the app only looks, recognizes what it's doing and tells Eilik's Minecraft player.
A pretend Eilik shows official faces read from the installed EnergizeLab app. No robot and no game needed.
Usage: python3 test/watch_test.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom" """
import base64, bz2, http.server, json, os, pty, select, struct, subprocess, sys, threading, time, tty
E = "/Applications/EnergizeLab.app/Contents/Frameworks/resource/EL/format_bz/e/"
if not os.path.isdir(E): print("SKIP needs the EnergizeLab app"); sys.exit(0)
ck = lambda b: 255 - sum(b) % 256
def frame(c, d): b = struct.pack("<H", len(d) + 4) + bytes([c]) + d; return b"\xaa\xaa\xaa" + b + bytes([ck(b)])
def faces(i):
    d = bz2.decompress(open(E + i, "rb").read()); p, out = 9, []
    for _ in range(struct.unpack("<I", d[5:9])[0]):
        s = struct.unpack("<H", d[p:p + 2])[0]; q = d[p + 2:p + 2 + s]; out.append(b"".join(bytes([q[k + 1]]) * q[k] for k in range(0, s - 3, 2))); p += 2 + s
    return out
def group(g):       # all animations of one group that use the known picture format
    files = [os.path.relpath(os.path.join(r, f), E) for r, _, fs in sorted(os.walk(E + g)) for f in sorted(fs)]
    return [x for i in files if bz2.decompress(open(E + i, "rb").read())[4] == 0 for x in faces(i)]
dance, fish = faces("6/07/05/01"), group("4/09")[60:]
got, keys = [], set()
START = 6                         # the pretend Minecraft opens its world this many seconds in
class Game(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        m = json.loads(self.rfile.read(int(self.headers["Content-Length"]))); a = m["params"]["arguments"]; keys.add(self.headers["Authorization"])
        bad_ = m["params"]["name"] == "eilik_update" and (t0 is None or time.time() - t0 < START)
        if m["params"]["name"] == "eilik_update" and not bad_: got.append({**a, "t": time.time() - t0})
        d = json.dumps({"jsonrpc": "2.0", "id": m["id"], "result": {"content": [{"type": "text", "text": "Waiting for you to join the world." if bad_ else a.get("action", "left")}], "isError": bad_, **({"structuredContent": {"scared": True}} if not bad_ and 20 < time.time() - t0 < 22 else {})}}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)
g = http.server.HTTPServer(("127.0.0.1", 0), Game); threading.Thread(target=g.serve_forever, daemon=True).start()
m, s = pty.openpty(); tty.setraw(m); tty.setraw(s)
p = subprocess.Popen([sys.argv[1], "--watchtest", os.ttyname(s), str(g.server_port)], stdout=subprocess.PIPE, text=True)
cmds, buf, t0, bad, looks = {}, b"", None, [], []
times = []; free, shown = True, None          # like the real robot: looking holds the face until it is let go again
while p.poll() is None:
    if not select.select([m], [], [], 0.05)[0]: continue
    buf += os.read(m, 4096)
    while len(buf) >= 5 and len(buf) >= (n := struct.unpack("<H", buf[3:5])[0] + 3):
        f, buf = buf[:n], buf[n:]; c = f[5]; cmds[c] = cmds.get(c, 0) + 1; t0 = t0 or time.time(); t = time.time() - t0
        k = int(t / 0.04); times.append((t, c, f[6:-1]))
        if c == 0xA3: looks.append(t)
        if free or shown is None: shown = dance[k % len(dance)] if t < 18 else fish[k % len(fish)] if t < 26 else fish[0] if t < 46 else dance[k % len(dance)]      # Eilik really stands still for 20 seconds
        if c in (0xA1, 0xA3): free = False
        if c == 0xA6: free = True
        last = c
        if c == 1: r = frame(1, b"\x94\xda4424\x0e\0H090" + struct.pack("<IIIB", 0x1925B, 13, 0, 0xFE) + bytes(9))
        elif c == 0xA1: r = frame(c, bytes([4]) + b"".join(bytes([i]) + struct.pack("<H", v) for i, v in ((1, 2400 if int(t) % 3 == 0 else 2260), (2, 808), (3, 1510), (4, 1600))))
        elif c == 0xA3: r = frame(c, b"\x04" + shown)
        else: r = frame(c, b"\x01")
        if c == 0xA6 and f[6:-1] != b"\0": bad.append("A6 with another value")
        os.write(m, r)
out = p.stdout.read(); crashed = p.returncode != 0; acts = [a["action"] for a in got if a["t"] < 28]; order = [a for i, a in enumerate(acts) if i == 0 or acts[i - 1] != a]
def check(n, ok, info=""):
    print("PASS" if ok else "FAIL", n, "" if ok else info)
    if not ok: bad.append(n)
check("doesn't crash while still learning the faces", not crashed, f"ended with {p.returncode}")
joining = [t for t, c, d in times if c == 0xA4 and t < 15]
afraid = [t for t, c, d in times if c == 0xA4 and t >= 15]
check("leaves Eilik alone while waiting for Minecraft", joining and not [c for t, c, d in times if .7 < t < min(joining) - .05], [(round(t, 1), hex(c)) for t, c, d in times if .7 < t < 5][:6])
check("holds a calm face while joining", joining and START - .1 < min(joining) and 1.5 < max(joining) - min(joining) < 4 and {d for t, c, d in times if c == 0xA4} == {b"\x3c" * 1024}, joining and (min(joining), max(joining)))
check("then only looks, and lets go after every look", not [c for t, c, d in times if t > max(joining) + .3 and not (afraid and min(afraid) - .3 < t < max(afraid) + .3) and c not in (0xA1, 0xA3, 0xA6)] and cmds[0xA6] >= cmds[0xA3] + 2, {hex(k): v for k, v in cmds.items()})
check("panics together with its player, then is itself again", afraid and 19.9 < min(afraid) < 22 and 2 < max(afraid) - min(afraid) < 6, afraid and (min(afraid), max(afraid)))
check("uses only safe commands", set(cmds) <= {1, 0xA1, 0xA2, 0xA3, 0xA4, 0xA6}, cmds)
check("lets go at the very end", last == 0xA6, hex(last))
gaps = [b - a for a, b in zip(looks, looks[1:])] or [0]
check("looks calmly", min(gaps) > 0.4, min(gaps))
check("leaves a motionless Eilik alone for a while", max(gaps) > 1.9, max(gaps))
news = [a["t"] for a in got if a["t"] > 25]
check("stays in the world while Eilik holds one face", news and max(news) > 51 and max(b - a for a, b in zip(news, news[1:])) < 2.5 and " off " not in out.rsplit("\n", 2)[0], out[-600:])
check("its player just follows meanwhile", {a["action"] for a in got if 37 < a["t"] < 45} == {"walk"}, {a["action"] for a in got if 37 < a["t"] < 45})
check("says so", "holding the same face" in out)
check("and does what Eilik does again when it moves", "dance" in {a["action"] for a in got if a["t"] > 47}, {a["action"] for a in got if a["t"] > 47})
check("knows a dance from fishing", "dance" in order and "fish" in order and order.index("dance") < order.index("fish"), order)
check("doesn't flicker", len(order) <= 6, order)
check("notices the arms", any(a["swing"] for a in got) and not all(a["swing"] for a in got))
check("passes the head and the real screen on", len({a["screen"] for a in got if "screen" in a}) > 5 and all(abs(a["head"] - .5) < .01 and len(base64.b64decode(a["screen"])) == 1024 for a in got if "screen" in a))
check("uses a long key", len(keys) == 1 and len(next(iter(keys))) > 40)
print("  ", " / ".join(out.strip().split("\n")), "| actions:", order, "| updates:", len(got))
print("ALL PASS" if not bad else "FAILED"); sys.exit(bool(bad))
