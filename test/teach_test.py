"""Teaching: a pretend Eilik shows one face, then another. The app is taught both and must tell them apart, also after a restart.
No robot, no game and no EnergizeLab app needed.
Usage: python3 test/teach_test.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom" """
import json, os, pty, select, struct, subprocess, sys, tempfile, time, tty
ck = lambda b: 255 - sum(b) % 256
def frame(c, d): b = struct.pack("<H", len(d) + 4) + bytes([c]) + d; return b"\xaa\xaa\xaa" + b + bytes([ck(b)])
A, B = b"\xff" * 512 + bytes(512), bytes(512) + b"\xff" * 512         # top half lit, bottom half lit
save = os.path.join(tempfile.mkdtemp(), "faces.json")
m, s = pty.openpty(); tty.setraw(m); tty.setraw(s)
p = subprocess.Popen([sys.argv[1], "--teachtest", os.ttyname(s), save], stdout=subprocess.PIPE, text=True)
cmds, buf, t0, bad = {}, b"", None, []
while p.poll() is None:
    if not select.select([m], [], [], 0.05)[0]: continue
    buf += os.read(m, 4096)
    while len(buf) >= 5 and len(buf) >= (n := struct.unpack("<H", buf[3:5])[0] + 3):
        f, buf = buf[:n], buf[n:]; c = f[5]; cmds[c] = cmds.get(c, 0) + 1; t0 = t0 or time.time(); t = time.time() - t0
        if c == 1: r = frame(1, b"\x94\xda4424\x0e\0H090" + struct.pack("<IIIB", 0x1925B, 13, 0, 0xFE) + bytes(9))
        elif c == 0xA1: r = frame(c, bytes([4]) + b"".join(bytes([i]) + struct.pack("<H", 1500) for i in (1, 2, 3, 4)))
        elif c == 0xA3: r = frame(c, b"\x04" + (B if 5.5 < t < 10.5 else A))
        else: r = frame(c, b"\x01")
        if c == 0xA6 and f[6:-1] != b"\0": bad.append("A6 with another value")
        os.write(m, r)
out = p.stdout.read(); lines = out.strip().split("\n")
def check(n, ok, info=""):
    print("PASS" if ok else "FAIL", n, "" if ok else info)
    if not ok: bad.append(n)
check("doesn't crash", p.returncode == 0, p.returncode)
check("refuses to teach while the switch is off", "Turn on the switch" in lines[0], lines[:1])
check("says it is watching", any("teach busy" in l and "Watching Eilik" in l for l in lines), lines)
check("learns the first face as a dance", any("dance=1 | Learned 1 picture for dance" in l for l in lines), lines)
check("learns the second face as sleep", any("dance=1,sleep=1 | Learned 1 picture for sleep" in l for l in lines), lines)
try: saved = json.load(open(save))
except Exception as e: saved = {"error": str(e)}
check("saves what it learned", sorted(saved) == ["dance", "sleep"] and all(len(v) == 1 and len(v[0]) == 128 for v in saved.values()), saved)
check("knows the first face again after a restart", lines[-1] == "seen dance", lines[-1:])
check("only looks while teaching, never draws or moves", set(cmds) <= {1, 0xA1, 0xA3, 0xA6}, {hex(k): v for k, v in cmds.items()})
check("looks calmly", cmds.get(0xA3, 0) < 40, cmds)
print("  ", " / ".join(lines))
print("ALL PASS" if not bad else "FAILED"); sys.exit(bool(bad))
